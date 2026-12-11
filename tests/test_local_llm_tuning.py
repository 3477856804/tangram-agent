"""LocalLLMInference 调参与流式稳定性的真实行为测试。

不加载任何真实权重：用内存里的假 ``llama_cpp`` 模块记录后端真正收到的
参数，验证「新参数按后端签名过滤」「采样参数生效」「已吐字后中断不重跑
造成重复」「并发生成被串行化」这几条生产行为。
"""

from __future__ import annotations

import sys
import threading
import time
import types
from pathlib import Path

import pytest

from backend.app.runtime.local_llm import InferenceError, LocalLLMInference


class _FakeLlama:
    """模拟 llamacpp：__init__/__call__ 只接受旧版参数（无 n_ubatch 等）。"""

    instances: list["_FakeLlama"] = []

    def __init__(
        self,
        model_path: str,
        n_ctx: int = 2048,
        n_threads: int = 4,
        n_batch: int = 512,
        verbose: bool = False,
    ) -> None:
        self.model_path = model_path
        self.init_kwargs = dict(
            n_ctx=n_ctx, n_threads=n_threads, n_batch=n_batch,
            verbose=verbose,
        )
        self.call_kwargs: list[dict] = []
        self.active = 0
        self.max_active = 0
        self.fail_stream_after = -1
        self.stream_error = RuntimeError("native stream broke")
        _FakeLlama.instances.append(self)

    def __call__(
        self,
        prompt: str,
        max_tokens: int = 16,
        temperature: float = 1.0,
        top_p: float = 1.0,
        stop: object = None,
        stream: bool = False,
        cache_prompt: bool = False,
        **kwargs: object,
    ):
        self.call_kwargs.append(dict(
            prompt=prompt, max_tokens=max_tokens, temperature=temperature,
            top_p=top_p, stop=stop, stream=stream, cache_prompt=cache_prompt,
            **kwargs,
        ))
        if stream:
            return self._stream_pieces()
        self.active += 1
        self.max_active = max(self.max_active, self.active)
        try:
            time.sleep(0.02)
            return {"choices": [{"text": "完整回复"}]}
        finally:
            self.active -= 1

    def _stream_pieces(self):
        self.active += 1
        self.max_active = max(self.max_active, self.active)
        try:
            count = 0
            for piece in ("你", "好"):
                if 0 <= self.fail_stream_after <= count:
                    raise self.stream_error
                count += 1
                yield {"choices": [{"text": piece}]}
            if self.fail_stream_after >= 0:
                raise self.stream_error
        finally:
            self.active -= 1


class _FakeLatestLlama(_FakeLlama):
    """模拟新版 llamacpp：显式接受 n_ubatch / flash_attn / use_mlock。"""

    def __init__(
        self,
        model_path: str,
        n_ctx: int = 2048,
        n_threads: int = 4,
        n_threads_batch: int = 4,
        n_batch: int = 512,
        n_ubatch: int = 256,
        use_mmap: bool = True,
        use_mlock: bool = False,
        flash_attn: bool = False,
        offload_kqv: bool = True,
        seed: int = -1,
        verbose: bool = False,
        stop: object = None,
        **kwargs: object,
    ) -> None:
        super().__init__(
            model_path, n_ctx=n_ctx, n_threads=n_threads, n_batch=n_batch,
            verbose=verbose, **kwargs
        )
        self.init_kwargs.update(
            n_threads_batch=n_threads_batch, n_ubatch=n_ubatch,
            use_mmap=use_mmap, use_mlock=use_mlock,
            flash_attn=flash_attn, offload_kqv=offload_kqv, seed=seed,
            stop=stop,
        )


def _install_fake_backend(monkeypatch, cls=_FakeLlama) -> None:
    mod = types.ModuleType("llama_cpp")
    mod.Llama = cls  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "llama_cpp", mod)
    # llama_speculative 不存在：_draft_model 会如实退回 None。


def _llm_with_weight(tmp_path: Path, monkeypatch, cls=_FakeLlama) -> LocalLLMInference:
    weight = tmp_path / "model.gguf"
    weight.write_bytes(b"GGUF" + b"\0" * (1024 * 1024 + 8))
    _install_fake_backend(monkeypatch, cls)
    _FakeLlama.instances.clear()
    llm = LocalLLMInference(str(weight))
    llm.load(str(weight))
    monkeypatch.setattr(llm, "_probe_native", lambda force=False: "llama_cpp")
    return llm


def test_old_backend_drops_unsupported_engine_kwargs(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    assert llm.generate("hi") == "完整回复"
    init = _FakeLlama.instances[-1].init_kwargs
    # 旧签名没有 n_ubatch / flash_attn / use_mlock：必须被过滤掉，否则真机会 TypeError。
    assert "n_ubatch" not in init
    assert "flash_attn" not in init
    assert init["n_ctx"] == 2048
    assert init["n_threads"] >= 2


def test_new_backend_receives_acceleration_kwargs(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLatestLlama)
    llm.config.flash_attn = True
    llm.config.use_mlock = True
    assert llm.generate("hi") == "完整回复"
    init = _FakeLatestLlama.instances[-1].init_kwargs
    assert init["flash_attn"] is True
    assert init["use_mlock"] is True
    assert init["n_ubatch"] > 0
    assert init["use_mmap"] is True


def test_sampling_params_and_stop_reach_backend(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm.config.stop = ("\n用户:",)
    llm.generate("hi")
    call = _FakeLlama.instances[-1].call_kwargs[-1]
    assert call["stop"] == ["\n用户:"]
    assert call["cache_prompt"] is True
    assert call["temperature"] == llm.config.temperature


def test_model_switch_releases_old_weights_and_loads_new_path(tmp_path, monkeypatch):
    first = tmp_path / "first.gguf"
    second = tmp_path / "second.gguf"
    for f in (first, second):
        f.write_bytes(b"GGUF" + b"\0" * (1024 * 1024 + 8))
    _install_fake_backend(monkeypatch, _FakeLlama)
    _FakeLlama.instances.clear()
    llm = LocalLLMInference(str(first)).load(str(first))
    monkeypatch.setattr(llm, "_probe_native", lambda force=False: "llama_cpp")

    assert llm.generate("hi") == "完整回复"
    old = _FakeLlama.instances[-1]
    closed: list[bool] = []
    old.close = lambda: closed.append(True)

    llm.load(str(second))
    assert llm.generate("hi") == "完整回复"
    assert closed == [True]
    assert len(_FakeLlama.instances) == 2
    assert _FakeLlama.instances[-1].model_path == str(second)
    assert llm.timing()["loaded_path"] == str(second)
    assert llm.timing()["load_ms"] is not None


def test_same_model_and_config_reuse_engine(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm.generate("hi")
    llm.generate("again")
    assert len(_FakeLlama.instances) == 1
    assert llm.timing()["load_ms"] is not None


def test_auto_threads_follow_cpu_cores_and_env_override(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    # 默认 0 = 自动，不锁死 4 线程；由规划器按物理核数（上限 8）决定。
    assert llm.config.threads == 0
    expected = llm._planner.default_threads(llm.config.context_size)
    assert llm._planner.threads == expected
    llm.generate("hi")
    assert _FakeLlama.instances[-1].init_kwargs["n_threads"] == expected
    # 显式覆盖仍优先于自动值。
    llm.apply_env({"TANGRAM_LLM_THREADS": "3"})
    assert llm.config.threads == 3
    assert llm._planner.threads == 3


def test_apply_env_tunes_without_crashing_on_bad_values(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm.apply_env({
        "TANGRAM_LLM_THREADS": "3",
        "TANGRAM_LLM_TEMP": "0.3",
        "TANGRAM_LLM_TOP_P": "bad",
        "TANGRAM_LLM_MLOCK": "1",
        "TANGRAM_LLM_STOP": "A|B",
    })
    assert llm.config.threads == 3
    assert llm.config.temperature == 0.3
    assert llm.config.top_p == 0.9  # 非法值保留原值
    assert llm.config.use_mlock is True
    assert llm.config.stop == ("A", "B")


def test_stream_partial_failure_is_not_replayed(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    model, _ = llm._model_obj("llama_cpp", llm.config.gguf_path)
    model.fail_stream_after = 1  # 先吐「你」，再中断
    got: list[str] = []
    with pytest.raises(InferenceError, match="原生流式中断"):
        for piece in llm.stream("hi", chunk_size=2):
            got.append(piece)
    assert "".join(got) == "你"          # 已吐出的字只出现一次
    assert len(model.call_kwargs) == 1   # 没有重跑完整生成
    assert isinstance(llm.timing()["ttft_ms"], float)


def test_ttft_is_not_faked_for_non_streaming(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm.generate("hi")
    assert llm.timing()["ttft_ms"] is None
    assert llm.timing()["load_ms"] is not None


def test_stream_falls_back_only_before_first_token(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    model, _ = llm._model_obj("llama_cpp", llm.config.gguf_path)
    model.fail_stream_after = 0  # 一个字都没吐就失败
    out = "".join(llm.stream("hi", chunk_size=2))
    assert out == "完整回复"
    assert len(model.call_kwargs) == 2  # 原生流 + 完整生成各一次


def test_generate_is_serialized_across_threads(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    model, _ = llm._model_obj("llama_cpp", llm.config.gguf_path)
    errors: list[BaseException] = []

    def worker() -> None:
        try:
            llm.generate("hi")
        except BaseException as exc:  # noqa: BLE001 - 线程里汇总后断言
            errors.append(exc)

    threads = [threading.Thread(target=worker) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert not errors
    assert model.max_active == 1  # 同一引擎不会并发进 KV


def test_context_overflow_reports_readable_error(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm._planner = type(llm._planner)(context_size=128, threads=2)
    with pytest.raises(InferenceError, match="超过上下文上限"):
        llm.generate("很长" * 300, max_tokens=64)


def test_warmup_runs_real_one_token_generation(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    result = llm.warmup("你是鹿灵")
    assert result["ok"] is True
    assert result["latency_ms"] >= 0
    assert _FakeLlama.instances[-1].call_kwargs[-1]["max_tokens"] == 1


def test_warmup_failure_is_reported_not_raised(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)

    def _boom(*_args: object, **_kwargs: object) -> str:
        raise InferenceError("model exploded")

    monkeypatch.setattr(llm, "generate", _boom)
    result = llm.warmup()
    assert result["ok"] is False
    assert "model exploded" in result["error"]


def test_load_redetects_backend_installed_after_first_failure(
    tmp_path, monkeypatch
):
    """沙箱内补装依赖后，不重建服务也必须能恢复真实推理。"""
    weight = tmp_path / "model.gguf"
    weight.write_bytes(b"x" * (1024 * 1024 + 1))
    llm = LocalLLMInference(str(weight))
    monkeypatch.setattr(llm, "_probe_native", lambda force=False: None)
    llm.load()
    assert llm.config.mock is True

    calls: list[bool] = []

    def installed_probe(force: bool = False) -> str:
        calls.append(force)
        return "llama_cpp"

    monkeypatch.setattr(llm, "_probe_native", installed_probe)
    llm.load()
    assert calls == [True]
    assert llm.config.backend == "llama_cpp"
    assert llm.config.has_native is True
    assert llm.config.mock is False
    assert llm._load_error == ""


def test_switch_weights_evicts_only_previous_model(tmp_path, monkeypatch):
    llm = _llm_with_weight(tmp_path, monkeypatch, _FakeLlama)
    llm.generate("hi")
    first = llm._model
    llm.load()
    llm.generate("hi")
    assert llm._model is first

    other = tmp_path / "other.gguf"
    other.write_bytes(Path(llm.config.gguf_path).read_bytes())
    llm.load(str(other))
    llm.generate("hi")
    assert llm._model is not first
    assert llm._model.model_path == str(other)


def test_load_without_weights_rejects_empty_path():
    with pytest.raises(InferenceError, match="未指定"):
        LocalLLMInference().load()
