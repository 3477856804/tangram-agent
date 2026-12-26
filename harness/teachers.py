""
from __future__ import annotations
import json
import os
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Callable
from .version import PRODUCT_VERSION
class TeacherError(Exception):
    ""
@dataclass
class TeacherInfo:
    ""
    kind: str
    model: str
    detail: str = ""
    product_version: str = ""
class BaseTeacher:
    kind = "base"
    def info(self) -> TeacherInfo:
        raise NotImplementedError
    def complete(self, prompt: str, system: str = "") -> str:
        raise NotImplementedError
    def available(self) -> bool:
        try:
            self.complete("ping")
            return True
        except Exception:
            return False
class LocalTeacher(BaseTeacher):
    ""
    kind = "local"
    def __init__(self, model_path: str, max_tokens: int = 64) -> None:
        self.model_path = model_path
        self.max_tokens = max_tokens
        self._llm = None
    def info(self) -> TeacherInfo:
        return TeacherInfo(
            kind="local",
            model=os.path.basename(self.model_path),
            detail=f"本地权重 {self.model_path}（LocalLLMInference 真实推理）",
        )
    def _engine(self):
        if self._llm is not None:
            return self._llm
        try:
            from backend.app.runtime.local_llm import LocalLLMInference
        except ImportError:
            try:
                from app.runtime.local_llm import LocalLLMInference
            except ImportError as exc:
                raise TeacherError(
                    "无法导入 LocalLLMInference；请从仓库根运行或检查 backend 路径"
                ) from exc
        self._llm = LocalLLMInference(gguf_path=self.model_path, max_tokens=self.max_tokens)
        try:
            self._llm.load(self.model_path)
        except Exception as exc:
            raise TeacherError(f"本地教师权重加载失败：{exc}") from exc
        return self._llm
    def release(self) -> None:
        if self._llm is not None:
            self._llm.dispose()
            self._llm = None
        import gc
        gc.collect()
    def complete(self, prompt: str, system: str = "") -> str:
        if not os.path.exists(self.model_path):
            raise TeacherError(
                f"本地基底模型不存在：{self.model_path}；请先 download 基底模型"
            )
        llm = self._engine()
        if not llm.config.has_native:
            raise TeacherError("本机没有可用的本地推理后端，请安装 transformers 或 llama-cpp-python")
        text = self._call_real(llm, prompt, system)
        if text is None:
            raise TeacherError(
                "本地教师本次推理未产出文本（后端加载失败或权重不兼容）；"
                "不伪造监督信号，请检查权重/后端"
            )
        return text
    @staticmethod
    def _call_real(llm, prompt: str, system: str) -> str | None:
        return llm.generate(prompt, system=system, max_tokens=llm.config.max_tokens)
class ApiTeacher(BaseTeacher):
    ""
    kind = "api"
    def __init__(
        self,
        base_url: str = "",
        api_key: str = "",
        model: str = "",
        max_tokens: int = 256,
        timeout: float = 60.0,
        extra_headers: dict | None = None,
    ) -> None:
        self.base_url = (
            base_url or os.environ.get("TANGRAM_API_BASE") or "https://api.openai.com/v1"
        ).rstrip("/")
        self.api_key = api_key or os.environ.get("TANGRAM_API_KEY", "")
        self.model = model or os.environ.get("TANGRAM_API_MODEL", "gpt-4o-mini")
        self.max_tokens = max_tokens
        self.timeout = timeout
        self.extra_headers = extra_headers or {}
    def info(self) -> TeacherInfo:
        return TeacherInfo(
            kind="api",
            model=self.model,
            detail=f"OpenAI 兼容端点 {self.base_url}/chat/completions",
        )
    def complete(self, prompt: str, system: str = "") -> str:
        if not self.api_key:
            raise TeacherError(
                "API 蒸馏需要密钥：设置 TANGRAM_API_KEY 或传入 --api-key"
            )
        messages = []
        if system:
            messages.append({"role": "system", "content": system})
        messages.append({"role": "user", "content": prompt})
        body = json.dumps(
            {
                "model": self.model,
                "messages": messages,
                "max_tokens": self.max_tokens,
                "temperature": 0.2,
            }
        ).encode("utf-8")
        headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {self.api_key}",
            "User-Agent": f"tangram-agent/{PRODUCT_VERSION}",
        }
        headers.update(self.extra_headers)
        req = urllib.request.Request(
            f"{self.base_url}/chat/completions",
            data=body,
            headers=headers,
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:
                raw = resp.read()
        except (urllib.error.URLError, OSError) as exc:
            raise TeacherError(f"API 教师请求失败：{exc}") from exc
        try:
            data = json.loads(raw.decode("utf-8"))
            text = data["choices"][0]["message"]["content"]
        except (KeyError, IndexError, ValueError, TypeError) as exc:
            raise TeacherError(f"API 返回结构无法解析：{raw[:200]!r}") from exc
        if not isinstance(text, str) or not text.strip():
            raise TeacherError("API 教师返回空内容；不伪造监督信号")
        return text.strip()
class UnconfiguredTeacher(BaseTeacher):
    kind = "unconfigured"
    def info(self) -> TeacherInfo:
        return TeacherInfo(kind=self.kind, model="", detail="未配置教师模型，仅展示本机模型卡与轨迹状态")
    def complete(self, prompt: str, system: str = "") -> str:
        raise TeacherError("未配置教师模型：传 --source local --base <本地模型目录> 或配置 API 教师")
def teacher_from_source(
    source: str,
    *,
    base_model: str = "",
    models_root: str = "models",
    api_base: str = "",
    api_key: str = "",
    api_model: str = "",
) -> BaseTeacher:
    ""
    if source == "local":
        if not base_model:
            raise TeacherError("--source local 需要 --base-model 指定已下载基底模型")
        from .base_model import BaseModelManager
        path = BaseModelManager(models_root).resolve(base_model)
        return LocalTeacher(str(path))
    if source == "api":
        return ApiTeacher(base_url=api_base, api_key=api_key, model=api_model)
    raise TeacherError(f"未知蒸馏来源 {source!r}；可选 local | api")
