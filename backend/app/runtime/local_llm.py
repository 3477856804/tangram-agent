"""端侧 / 本地模型真实推理后端（LocalLLMInference）。

被 ``harness/teachers.py`` 的 LocalTeacher 与 ``im/serve.py`` 的本地运行时引用。
此前仓库里只有 import 语句、没有这个模块，本地教师蒸馏与本地 GGUF 应答
全是空壳。现在按以下真实优先级探测本机推理后端：

1. ``llama_cpp``（llama-cpp-python，GGUF 原生推理）
2. ``ctransformers``（GGUF 原生推理）
3. ``transformers``（本地 HF 目录 / GGUF 转换加载，真实自回归 generate）

三者都不可用或权重不兼容时抛 RuntimeError，由调用方明确报错。
**绝不返回模板/检索式占位文本冒充模型输出**；``config.mock`` 只在
「本机确实没有任何可用后端」时为 True，调用方据此拒绝冒充。
"""

from __future__ import annotations

import inspect
import os
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterator, Optional

from .deep_infer import DeepInferPlanner, estimate_tokens

__all__ = ["LLMConfig", "LocalLLMInference", "InferenceError"]


class InferenceError(RuntimeError):
    """本地推理不可用 / 失败（明确报错，不伪造输出）。"""


@dataclass
class LLMConfig:
    gguf_path: str = ""
    max_tokens: int = 256
    context_size: int = 2048
    # 0 = 自动：由 DeepInferPlanner 按物理核数决定（实测吃满核更快）；
    # TANGRAM_LLM_THREADS 显式 >0 时才固定线程数。
    threads: int = 0
    has_native: bool = False
    mock: bool = False
    backend: str = ""
    # llama.cpp 运行参数（参考 llama.cpp server 与 DeepSeek 推理实践）：
    # * n_ubatch：物理批，配合 n_batch 让长 prompt 预填充更平稳；
    # * use_mlock：锁页避免移动端推理时权重被换出（内存紧张时关闭）；
    # * flash_attn / offload_kqv：注意力与 KV 放置，由后端能力决定；
    # * seed：固定采样可复现，-1 交给后端随机；
    # * stop：命中即停止生成，避免模型自问自答。
    n_ubatch: int = 0
    use_mlock: bool = False
    flash_attn: bool = False
    offload_kqv: bool = True
    seed: int = -1
    temperature: float = 0.7
    top_p: float = 0.9
    top_k: int = 40
    min_p: float = 0.0
    repeat_penalty: float = 1.1
    stop: tuple[str, ...] = ()
    extra: dict = field(default_factory=dict)


class LocalLLMInference:
    """真实加载权重并生成文本；单例式复用已加载模型。"""

    def __init__(self, gguf_path: str = "", max_tokens: int = 256) -> None:
        self.config = LLMConfig(
            gguf_path=os.path.abspath(gguf_path) if gguf_path else "",
            max_tokens=max_tokens,
        )
        self._lock = threading.Lock()
        # 生成串行化：llama.cpp 的 context/KV 缓存不是线程安全的，两个
        # 请求同时进入同一引擎会互相踩 KV，表现为乱码或崩溃。加载锁只管
        # 权重，这里再给生成加一把锁，真实保证并发稳定。
        self._gen_lock = threading.Lock()
        self._backend: Optional[str] = None
        self._model = None
        self._tokenizer = None
        self._loaded_path = ""
        self._loaded_signature: tuple[Any, ...] | None = None
        self._load_error: str = ""
        # 最近一次真实加载 / 生成的耗时。TTFT 只在原生流式收到首个非空
        # token 时记录；非流式调用拿不到首 token，明确为 None，不拿总耗时冒充。
        self._last_usage: tuple[int | None, int | None] = (None, None)
        self._last_timing: dict[str, Any] = {
            "load_ms": None,
            "ttft_ms": None,
            "generation_ms": None,
            "completion_tokens": 0,
            "prompt_tokens": None,
            "tokens_per_second": None,
            "token_count_source": "none",
            "model_path": "",
        }
        # DeepInfer 规划器：稳定前缀 / 分块预填充 / 起草长度 / 预算化生成。
        self._planner = DeepInferPlanner(context_size=self.config.context_size)

    def apply_env(self, environ: Optional[dict[str, str]] = None) -> "LocalLLMInference":
        """从环境变量读取 llama.cpp 调参（参考 llama.cpp server 的启动参数）。

        全部键都可缺省；解析失败保留原值，绝不让一个坏环境变量阻断推理。
        由 :meth:`load` 自动调用，也可单独调用以便诊断页覆盖。
        """
        env = os.environ if environ is None else environ
        cfg = self.config

        def _int(key: str) -> Optional[int]:
            raw = env.get(key)
            if raw is None or not raw.strip():
                return None
            try:
                return int(float(raw))
            except (ValueError, OverflowError):
                return None

        def _float(key: str) -> Optional[float]:
            raw = env.get(key)
            if raw is None or not raw.strip():
                return None
            try:
                return float(raw)
            except ValueError:
                return None

        def _bool(key: str) -> Optional[bool]:
            raw = env.get(key)
            if raw is None or not raw.strip():
                return None
            return raw.strip().lower() in ("1", "true", "yes", "on")

        threads = _int("TANGRAM_LLM_THREADS")
        if threads and threads > 0:
            cfg.threads = threads
            self._planner = DeepInferPlanner(
                context_size=self._planner.context_size, threads=threads
            )
        if (ctx := _int("TANGRAM_LLM_CTX")) and ctx >= 512:
            cfg.context_size = ctx
            self._planner = DeepInferPlanner(
                context_size=ctx, threads=self._planner.threads
            )
        if (v := _int("TANGRAM_LLM_N_UBATCH")) is not None and v >= 0:
            cfg.n_ubatch = v
        if (v := _int("TANGRAM_LLM_TOP_K")) is not None and v >= 0:
            cfg.top_k = v
        if (v := _int("TANGRAM_LLM_SEED")) is not None:
            cfg.seed = v
        for key, attr, lo, hi in (
            ("TANGRAM_LLM_TEMP", "temperature", 0.0, 3.0),
            ("TANGRAM_LLM_TOP_P", "top_p", 0.0, 1.0),
            ("TANGRAM_LLM_MIN_P", "min_p", 0.0, 1.0),
            ("TANGRAM_LLM_REPEAT", "repeat_penalty", 0.0, 4.0),
        ):
            v = _float(key)
            if v is not None and lo <= v <= hi:
                setattr(cfg, attr, v)
        for key, attr in (
            ("TANGRAM_LLM_MLOCK", "use_mlock"),
            ("TANGRAM_LLM_FLASH", "flash_attn"),
            ("TANGRAM_LLM_OFFLOAD_KQV", "offload_kqv"),
        ):
            v = _bool(key)
            if v is not None:
                setattr(cfg, attr, v)
        raw_stop = env.get("TANGRAM_LLM_STOP")
        if raw_stop:
            cfg.stop = tuple(
                s.strip() for s in raw_stop.split("|") if s.strip()
            )
        return self

    # ---- 推理指标（真实生成后累加，供状态页/诊断使用）----
    def metrics(self) -> dict:
        result = self._planner.metrics()
        result.update(self.timing())
        return result

    def timing(self) -> dict[str, Any]:
        """最近一次真实加载/流式生成耗时，不估算、不用总时延冒充 TTFT。"""
        with self._lock:
            result = dict(self._last_timing)
        result["loaded"] = self._model is not None
        result["loaded_path"] = self._loaded_path
        try:
            status = Path("/proc/self/status").read_text(encoding="ascii")
            for line in status.splitlines():
                if line.startswith("VmRSS:"):
                    result["process_rss_kib"] = int(line.split()[1])
                    break
        except (OSError, ValueError, IndexError):
            result["process_rss_kib"] = None
        return result

    def _engine_signature(self, backend: str, model_path: str) -> tuple[Any, ...]:
        cfg = self.config
        return (
            backend,
            os.path.abspath(model_path),
            cfg.context_size,
            self._planner.threads,
            cfg.n_batch if hasattr(cfg, "n_batch") else None,
            cfg.n_ubatch,
            cfg.use_mlock,
            cfg.flash_attn,
            cfg.offload_kqv,
            cfg.seed,
        )

    @staticmethod
    def _usage_tokens(out: Any) -> tuple[int | None, int | None]:
        """优先采用 llama.cpp usage，绝不用字符估算冒充真实 token 计数。"""
        if not isinstance(out, dict):
            return None, None
        usage = out.get("usage")
        if not isinstance(usage, dict):
            return None, None
        try:
            prompt = usage.get("prompt_tokens")
            completion = usage.get("completion_tokens")
            return (
                int(prompt) if prompt is not None else None,
                int(completion) if completion is not None else None,
            )
        except (TypeError, ValueError):
            return None, None

    def _record_generation_timing(
        self,
        started: float,
        completion_tokens: int,
        prompt_tokens: int | None,
        source: str,
    ) -> None:
        elapsed_ms = (time.monotonic() - started) * 1000
        self._last_timing["generation_ms"] = round(elapsed_ms, 1)
        self._last_timing["completion_tokens"] = int(completion_tokens)
        self._last_timing["prompt_tokens"] = prompt_tokens
        self._last_timing["token_count_source"] = source
        self._last_timing["tokens_per_second"] = (
            round(completion_tokens * 1000 / elapsed_ms, 2)
            if elapsed_ms > 0 and completion_tokens > 0
            else None
        )

    def _release_model_locked(self) -> None:
        """释放旧引擎及其 KV/权重；调用方必须同时持有生成锁与模型锁。"""
        old = self._model
        self._model = None
        self._tokenizer = None
        self._loaded_path = ""
        self._loaded_signature = None
        if old is not None:
            close = getattr(old, "close", None)
            if callable(close):
                try:
                    close()
                except Exception:  # noqa: BLE001 - 释放失败不应阻止新模型加载
                    pass

    def _draft_model(self):
        """llama.cpp 的 prompt-lookup 投机解码（无额外模型，纯查表起草）。"""
        try:
            from llama_cpp.llama_speculative import LlamaPromptLookupDecoding  # noqa: PLC0415

            n = self._planner.draft_length()
            if n <= 0:
                return None
            return LlamaPromptLookupDecoding(num_pred_tokens=int(n))
        except (ImportError, AttributeError, TypeError, ValueError):
            # 旧版 llama-cpp-python 没这个模块：如实退回无投机解码。
            return None

    # ---- 后端探测（惰性 import，import 阶段零副作用）----
    def _probe_native(self, force: bool = False) -> Optional[str]:
        """返回第一个真实可用的推理后端名；没有则 None。

        ``load()`` 必须强制重新探测：App 运行期间可能刚在沙箱里装好
        llama-cpp-python。旧实现把首次失败缓存成 ``""``，此后即使依赖和
        权重都已就绪，训练后重新加载仍永久报“没有推理后端”。
        """
        if not force and self._backend is not None:
            return self._backend or None
        import importlib.util

        for name in ("llama_cpp", "ctransformers", "transformers"):
            try:
                if importlib.util.find_spec(name) is not None:
                    self._backend = name
                    return name
            except (ImportError, ValueError):
                continue
        self._backend = ""
        return None

    def load(self, model_path: str = "") -> "LocalLLMInference":
        """校验权重真实存在并探测后端；不加载权重进显存（推理时惰性加载）。"""
        requested = model_path or self.config.gguf_path
        if not requested:
            raise InferenceError("未指定本地权重路径（TANGRAM_MODEL / model_path）")
        path = os.path.abspath(requested)
        p = Path(path)
        if not p.exists():
            raise InferenceError(f"本地权重不存在：{p}")
        if p.is_file() and p.stat().st_size < 1024 * 1024:
            raise InferenceError(
                f"权重文件不完整（{p.stat().st_size}B），请重新下载：{p}"
            )
        with self._gen_lock:
            # 先应用环境调参，再按最终上下文重建规划器，保证生成长度预算与
            # 实际 n_ctx 一致（否则预算按旧上下文算，可能超窗）。
            self.apply_env()
            if self._planner.context_size != self.config.context_size or (
                self.config.threads > 0
                and self._planner.threads != self.config.threads
            ):
                self._planner = DeepInferPlanner(
                    context_size=self.config.context_size,
                    threads=self.config.threads,
                )
            backend = self._probe_native(force=True)
            self.config.gguf_path = path
            self.config.backend = backend or ""
            self.config.has_native = backend is not None
            self.config.mock = backend is None
            self._load_error = (
                ""
                if backend
                else (
                    "本机没有可用的推理后端（llama_cpp / ctransformers / transformers）；"
                    "请 pip install 其中之一，或改用云端 API 路径"
                )
            )
        return self

    # ---- 真实推理 ----
    def _real_infer(
        self, backend: str, model_path: str, prompt: str, max_tokens: int = 256
    ) -> str:
        """真正调用后端生成文本；任何失败抛 InferenceError，绝不降级成假答案。"""
        if backend == "llama_cpp":
            return self._infer_llama_cpp(model_path, prompt, max_tokens)
        if backend == "ctransformers":
            return self._infer_ctransformers(model_path, prompt, max_tokens)
        if backend == "transformers":
            return self._infer_transformers(model_path, prompt, max_tokens)
        raise InferenceError(f"未知推理后端：{backend!r}")

    def _model_obj(self, backend: str, model_path: str):
        """加载并复用当前模型；路径/引擎参数变化时先释放旧权重。

        调用方持有生成锁，因此这里可以安全地关闭旧上下文。旧实现只判断
        ``_model is not None``，训练后把 active.json 指向新 GGUF 再调用
        load()，实际生成仍会命中旧模型，这是必须修掉的正确性问题。
        """
        signature = self._engine_signature(backend, model_path)
        with self._lock:
            if self._model is not None and self._loaded_signature == signature:
                return self._model, self._tokenizer
            if self._model is not None:
                self._release_model_locked()
            started = time.monotonic()
            if backend == "llama_cpp":
                from llama_cpp import Llama  # noqa: PLC0415

                kwargs = self._engine_kwargs(Llama)
                draft = self._draft_model()
                if draft is not None:
                    kwargs["draft_model"] = draft
                self._model = Llama(**kwargs)
                self.config.threads = self._planner.threads
                self._tokenizer = None
            elif backend == "ctransformers":
                from ctransformers import AutoModelForCausalLM  # noqa: PLC0415

                self._model = AutoModelForCausalLM.from_pretrained(
                    model_path,
                    model_type=self._guess_model_type(model_path),
                    context_length=self.config.context_size,
                    threads=self._planner.threads,
                )
                self.config.threads = self._planner.threads
                self._tokenizer = None
            elif backend == "transformers":
                self._model, self._tokenizer = self._load_hf(model_path)
            else:
                raise InferenceError(f"未知推理后端：{backend!r}")
            self._loaded_path = os.path.abspath(model_path)
            self._loaded_signature = signature
            self._last_timing["load_ms"] = round(
                (time.monotonic() - started) * 1000, 1
            )
            self._last_timing["model_path"] = self._loaded_path
            return self._model, self._tokenizer

    @staticmethod
    def _accepted_kwargs(factory: Any, wanted: dict[str, Any]) -> dict[str, Any]:
        """只把目标后端确实接受的参数传进去。

        不同 llama-cpp-python 版本参数集不同（例如 n_ubatch / flash_attn
        是后加的）。直接把新参数硬塞给旧版本会在 __init__ 里抛 TypeError，
        整次推理失败。这里按签名过滤：签名不可读或接受 **kwargs 时原样
        传递，否则只保留形参里存在的键。
        """
        if not wanted:
            return {}
        try:
            sig = inspect.signature(factory)
        except (TypeError, ValueError):
            return dict(wanted)
        params = sig.parameters
        if any(
            p.kind is inspect.Parameter.VAR_KEYWORD for p in params.values()
        ):
            return dict(wanted)
        out = {k: v for k, v in wanted.items() if k in params}
        # 必填参数（无默认值）即使不在 wanted 里也不额外补；model_path 必须传。
        return out

    def _engine_kwargs(self, factory: Any) -> dict[str, Any]:
        """llama.cpp 加载参数（按后端签名过滤，缺省值保持旧行为）。"""
        cfg = self.config
        threads = self._planner.threads
        n_batch = max(64, min(512, cfg.context_size))
        wanted: dict[str, Any] = {
            "model_path": cfg.gguf_path,
            "n_ctx": cfg.context_size,
            "n_threads": threads,
            "n_threads_batch": threads,
            "n_batch": n_batch,
            # 物理批不超过逻辑批；某些版本缺省为 512，长 prompt 预填时
            # 显存/内存尖峰更大。设为 0 表示交给后端默认。
            "n_ubatch": cfg.n_ubatch or min(n_batch, 256),
            "use_mmap": True,
            "use_mlock": cfg.use_mlock,
            "flash_attn": cfg.flash_attn,
            "offload_kqv": cfg.offload_kqv,
            "seed": cfg.seed,
            "verbose": False,
        }
        if cfg.stop:
            wanted["stop"] = list(cfg.stop)
        return self._accepted_kwargs(factory, wanted)

    def _sampling_kwargs(self, model: Any, max_tokens: int) -> dict[str, Any]:
        """采样参数（与后端 __call__ 签名对齐；旧版本缺的键自动丢弃）。"""
        cfg = self.config
        wanted: dict[str, Any] = {
            "max_tokens": max_tokens,
            "temperature": cfg.temperature,
            "top_p": cfg.top_p,
            "top_k": cfg.top_k,
            "min_p": cfg.min_p,
            "repeat_penalty": cfg.repeat_penalty,
            "stop": list(cfg.stop),
            # system 前缀逐字稳定时复用 KV，避免每次全量重算。
            "cache_prompt": True,
        }
        call = getattr(model, "__call__", None)
        if call is None:
            return wanted
        return self._accepted_kwargs(call, wanted)

    @staticmethod
    def _guess_model_type(path: str) -> str:
        name = os.path.basename(path).lower()
        for key in ("qwen", "llama", "mistral", "gpt2", "phi", "gemma"):
            if key in name:
                return key
        return "llama"

    @staticmethod
    def _load_hf(model_path: str):
        """加载本地 HF 目录或单个 GGUF 文件（transformers 的 gguf_file 转换）。"""
        from transformers import AutoModelForCausalLM, AutoTokenizer  # noqa: PLC0415

        p = Path(model_path)
        if p.is_dir():
            tok = AutoTokenizer.from_pretrained(str(p), local_files_only=True)
            model = AutoModelForCausalLM.from_pretrained(str(p), local_files_only=True)
            return model, tok
        # 单个 GGUF：同目录需有 config.json/tokenizer；否则如实报错
        parent = p.parent
        if not (parent / "config.json").is_file():
            raise InferenceError(
                "transformers 加载单个 GGUF 需要同目录的 config.json 与 tokenizer；"
                f"未找到 {parent / 'config.json'}。请改用 llama_cpp / ctransformers"
            )
        tok = AutoTokenizer.from_pretrained(str(parent), local_files_only=True)
        model = AutoModelForCausalLM.from_pretrained(
            str(parent), gguf_file=p.name, local_files_only=True
        )
        return model, tok

    def _infer_llama_cpp(self, model_path: str, prompt: str, max_tokens: int) -> str:
        model, _ = self._model_obj("llama_cpp", model_path)
        out = model(prompt, **self._sampling_kwargs(model, max_tokens))
        try:
            text = str(out["choices"][0]["text"]).strip()
        except (KeyError, IndexError, TypeError) as exc:
            raise InferenceError(f"llama_cpp 返回结构异常：{str(out)[:200]}") from exc
        self._last_usage = self._usage_tokens(out)
        return text

    def _infer_ctransformers(
        self, model_path: str, prompt: str, max_tokens: int
    ) -> str:
        model, _ = self._model_obj("ctransformers", model_path)
        cfg = self.config
        text = model(
            prompt,
            max_new_tokens=max_tokens,
            temperature=cfg.temperature,
            top_p=cfg.top_p,
            top_k=cfg.top_k,
            repetition_penalty=cfg.repeat_penalty,
        )
        if not isinstance(text, str):
            text = str(text)
        # ctransformers 通常返回含 prompt 的全文，去掉前缀
        if text.startswith(prompt):
            text = text[len(prompt) :]
        return text.strip()

    def _infer_transformers(self, model_path: str, prompt: str, max_tokens: int) -> str:
        import torch  # noqa: PLC0415 - transformers 生成需要张量后端

        model, tok = self._model_obj("transformers", model_path)
        cfg = self.config
        encoded = tok(prompt, return_tensors="pt")
        with torch.no_grad():
            generated = model.generate(
                **encoded,
                max_new_tokens=max_tokens,
                do_sample=True,
                temperature=cfg.temperature,
                top_p=cfg.top_p,
                top_k=cfg.top_k,
                repetition_penalty=cfg.repeat_penalty,
                pad_token_id=getattr(tok, "eos_token_id", None),
            )
        new_tokens = generated[0][encoded["input_ids"].shape[-1] :]
        return tok.decode(new_tokens, skip_special_tokens=True).strip()

    def _check_plan(self, plan: Any) -> None:
        """上下文超窗时提前给可读错误，而不是让底层引擎抛晦涩断言。"""
        if plan.prompt_tokens >= self._planner.context_size:
            raise InferenceError(
                f"prompt 约 {plan.prompt_tokens} token，超过上下文上限 "
                f"{self._planner.context_size}；请缩短输入或调大 context_size"
            )

    # ---- 对外契约 ----
    def generate(
        self, prompt: str, system: str = "", max_tokens: Optional[int] = None
    ) -> str:
        """真实生成；无权重 / 无后端 / 推理失败一律抛错。"""
        if not self.config.gguf_path:
            raise InferenceError("尚未 load() 任何本地权重")
        backend = self._probe_native()
        if backend is None:
            raise InferenceError(self._load_error or "没有可用的本地推理后端")
        limit = int(max_tokens or self.config.max_tokens)
        with self._gen_lock:
            plan = self._planner.plan(system, prompt, limit)
            self._check_plan(plan)
            started = time.monotonic()
            self._last_timing["ttft_ms"] = None
            self._last_usage = (None, None)
            text = self._real_infer(
                backend, self.config.gguf_path, plan.prompt, plan.max_tokens
            )
            if not text:
                raise InferenceError("本地模型本次没有产出任何文本（不伪造输出）")
            prompt_tokens, completion_tokens = self._last_usage
            source = "backend_usage" if completion_tokens is not None else "estimated"
            if completion_tokens is None:
                completion_tokens = estimate_tokens(text)
            if prompt_tokens is None:
                prompt_tokens = plan.prompt_tokens
            latency_ms = (time.monotonic() - started) * 1000
            self._record_generation_timing(
                started, completion_tokens, prompt_tokens, source
            )
            self._planner.record(
                prompt_tokens=prompt_tokens,
                completion_tokens=completion_tokens,
                latency_ms=latency_ms,
            )
            return text

    def stream(
        self,
        prompt: str,
        system: str = "",
        max_tokens: Optional[int] = None,
        chunk_size: int = 8,
    ) -> Iterator[str]:
        """把真实生成结果按可见字符分片投递（内容全部来自真实模型输出）。

        llama_cpp 支持原生流式时优先用原生 token 流，否则对完整真实输出切片。
        生成全程持有 [LocalLLMInference._gen_lock]，两个请求不会共用同一份
        KV 缓存。原生流「已经吐字后」再出错时**不会**重跑一次完整生成——
        否则调用方会先收到半段、再收到整段，消息重复且顺序错乱。
        """
        if not self.config.gguf_path:
            raise InferenceError("尚未 load() 任何本地权重")
        backend = self._probe_native()
        if backend is None:
            raise InferenceError(self._load_error or "没有可用的本地推理后端")
        limit = int(max_tokens or self.config.max_tokens)
        with self._gen_lock:
            yield from self._stream_locked(
                backend, prompt, system, limit, max(1, chunk_size)
            )

    def _stream_locked(
        self, backend: str, prompt: str, system: str, limit: int, chunk_size: int
    ) -> Iterator[str]:
        plan = self._planner.plan(system, prompt, limit)
        self._check_plan(plan)
        started = time.monotonic()
        pieces: list[str] = []
        self._last_timing["ttft_ms"] = None
        stream_tokens = 0
        final_usage: tuple[int | None, int | None] = (None, None)
        if backend == "llama_cpp":
            model, _ = self._model_obj("llama_cpp", self.config.gguf_path)
            try:
                kwargs = self._sampling_kwargs(model, plan.max_tokens)
                kwargs["stream"] = True
                for part in model(plan.prompt, **kwargs):
                    p_tokens, c_tokens = self._usage_tokens(part)
                    if c_tokens is not None:
                        final_usage = (p_tokens, c_tokens)
                    piece = str(part["choices"][0].get("text", ""))
                    if piece:
                        stream_tokens += 1
                        if not pieces:
                            self._last_timing["ttft_ms"] = round(
                                (time.monotonic() - started) * 1000, 1
                            )
                        pieces.append(piece)
                        yield piece
                prompt_tokens, completion_tokens = final_usage
                source = "backend_usage" if completion_tokens is not None else "stream_chunks"
                if completion_tokens is None:
                    # llama.cpp 每个非空 chunk 对应一个实际生成 token；
                    # 仅在后端未给 usage 时使用，不再按英文单词瞎估算。
                    completion_tokens = stream_tokens
                if prompt_tokens is None:
                    prompt_tokens = plan.prompt_tokens
                latency_ms = (time.monotonic() - started) * 1000
                self._record_generation_timing(
                    started, completion_tokens, prompt_tokens, source
                )
                self._planner.record(
                    prompt_tokens=prompt_tokens,
                    completion_tokens=completion_tokens,
                    latency_ms=latency_ms,
                )
                return
            except Exception as exc:  # noqa: BLE001 - 分类处理见下
                delivered = "".join(pieces)
                if delivered:
                    # 已经向调用方吐过字：只记账，不再重跑；把中断如实上报。
                    self._planner.record(
                        prompt_tokens=plan.prompt_tokens,
                        completion_tokens=estimate_tokens(delivered),
                        latency_ms=(time.monotonic() - started) * 1000,
                    )
                    raise InferenceError(
                        f"原生流式中断（已输出 {len(delivered)} 字符，不重试以免重复）：{exc}"
                    ) from exc
                # 一个字都没吐：原生流不可用，退回完整真实输出再切片。
        text = self._real_infer(
            backend, self.config.gguf_path, plan.prompt, plan.max_tokens
        )
        if not text:
            raise InferenceError("本地模型本次没有产出任何文本（不伪造输出）")
        self._planner.record(
            prompt_tokens=plan.prompt_tokens,
            completion_tokens=estimate_tokens(text),
            latency_ms=(time.monotonic() - started) * 1000,
        )
        for i in range(0, len(text), chunk_size):
            yield text[i : i + chunk_size]

    def warmup(self, system: str = "") -> dict:
        """预热：真实跑 1 个 token，把权重/计算图/KV 缓存先跑热。

        返回真实耗时与是否成功；失败不抛给启动流程，由状态页如实展示。
        对移动端尤其实用：首次对话的首 token 延迟通常被冷加载吃掉。
        """
        started = time.monotonic()
        try:
            self.generate("hi", system=system, max_tokens=1)
            return {
                "ok": True,
                "latency_ms": round((time.monotonic() - started) * 1000, 1),
            }
        except Exception as exc:  # noqa: BLE001 - 预热失败不阻断启动
            return {"ok": False, "error": str(exc)}

    def dispose(self) -> None:
        with self._gen_lock, self._lock:
            self._release_model_locked()
