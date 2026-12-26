""
from __future__ import annotations
import hashlib
import json
import os
import time
import urllib.error
import urllib.request
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Callable
from .version import PRODUCT_VERSION
MAX_MODEL_BYTES = 8 * 1024 * 1024 * 1024
_CHUNK = 1024 * 1024
ProgressFn = Callable[[int, int | None], None]
@dataclass(frozen=True)
class BaseModelSpec:
    ""
    id: str
    name: str
    fmt: str
    url: str
    url_cn: str = ""
    sha256: str = ""
    params: str = ""
    license: str = ""
    note: str = ""
BASE_CATALOG: dict[str, BaseModelSpec] = {
    "qwen2.5-0.5b": BaseModelSpec(
        id="qwen2.5-0.5b",
        name="Qwen2.5-0.5B-Instruct Q4_K_M",
        fmt="gguf",
        url="https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
        url_cn="https://hf-mirror.com/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
        params="0.5B",
        license="Apache-2.0",
        note="体积小、中文好，适合先跑通端侧蒸馏闭环",
    ),
    "tinyllama-1.1b": BaseModelSpec(
        id="tinyllama-1.1b",
        name="TinyLlama-1.1B-Chat Q4_K_M",
        fmt="gguf",
        url="https://huggingface.co/TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF/resolve/main/tinyllama-1.1b-chat-v1.0.Q4_K_M.gguf",
        url_cn="https://hf-mirror.com/TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF/resolve/main/tinyllama-1.1b-chat-v1.0.Q4_K_M.gguf",
        params="1.1B",
        license="Apache-2.0",
        note="经典轻量基座，llama.cpp 生态兼容好",
    ),
    "smollm2-135m": BaseModelSpec(
        id="smollm2-135m",
        name="SmolLM2-135M-Instruct Q4_K_M",
        fmt="gguf",
        url="https://huggingface.co/lmstudio-community/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q4_K_M.gguf",
        url_cn="https://hf-mirror.com/lmstudio-community/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q4_K_M.gguf",
        params="135M",
        license="Apache-2.0",
        note="极小基座，手机端冷启动最快",
    ),
}
@dataclass
class LocalBaseModel:
    ""
    id: str
    name: str
    fmt: str
    path: str
    size: int
    sha256: str
    source_url: str
    params: str = ""
    license: str = ""
    downloaded_at: str = field(
        default_factory=lambda: time.strftime("%Y-%m-%dT%H:%M:%S")
    )
    product_version: str = PRODUCT_VERSION
class BaseModelError(Exception):
    ""
class BaseModelManager:
    ""
    def __init__(self, root: str | Path = "models") -> None:
        self.root = Path(root)
        self.base_dir = self.root / "base"
        self.registry_path = self.root / "base" / "registry.json"
    def catalog(self) -> list[dict]:
        ""
        return [asdict(s) for s in BASE_CATALOG.values()]
    def list_local(self) -> list[dict]:
        ""
        out: list[dict] = []
        for rec in self._read_registry():
            p = Path(rec.get("path", ""))
            if p.is_file():
                out.append(rec)
        return out
    def resolve(self, model_id_or_path: str) -> Path:
        ""
        p = Path(model_id_or_path)
        if p.is_file() or (p.is_dir() and (p / "config.json").is_file()):
            return p.resolve()
        for rec in self._read_registry():
            if rec.get("id") == model_id_or_path:
                q = Path(rec["path"])
                if q.is_file() or (q.is_dir() and (q / "config.json").is_file()):
                    return q.resolve()
                break
        raise BaseModelError(
            f"本地未找到基底模型 {model_id_or_path!r}；请先 download 或传入真实权重路径"
        )
    def download(
        self,
        model_id_or_url: str,
        *,
        use_cn_mirror: bool = False,
        expected_sha256: str = "",
        force: bool = False,
        on_progress: ProgressFn | None = None,
        timeout: float = 60.0,
    ) -> LocalBaseModel:
        ""
        spec, url = self._resolve_source(model_id_or_url, use_cn_mirror)
        self.base_dir.mkdir(parents=True, exist_ok=True)
        filename = self._filename(url, spec)
        target = self.base_dir / filename
        part = target.with_suffix(target.suffix + ".part")
        if target.is_file() and not force:
            return self._register_existing(spec, target, url)
        sha = hashlib.sha256()
        existing = part.stat().st_size if part.is_file() else 0
        if existing:
            with part.open("rb") as fh:
                for block in iter(lambda: fh.read(_CHUNK), b""):
                    sha.update(block)
        headers = {"User-Agent": f"tangram-agent/{PRODUCT_VERSION}"}
        if existing:
            headers["Range"] = f"bytes={existing}-"
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                status = getattr(resp, "status", 200)
                if existing and status != 206:
                    existing = 0
                    sha = hashlib.sha256()
                    part.write_bytes(b"")
                total = self._content_length(resp.headers, existing)
                mode = "ab" if existing else "wb"
                written = existing
                with part.open(mode) as out:
                    while True:
                        block = resp.read(_CHUNK)
                        if not block:
                            break
                        out.write(block)
                        sha.update(block)
                        written += len(block)
                        if written > MAX_MODEL_BYTES:
                            raise BaseModelError(
                                f"下载超过上限 {MAX_MODEL_BYTES} 字节，疑似非模型直链：{url}"
                            )
                        if on_progress:
                            on_progress(written, total)
        except (urllib.error.URLError, OSError) as exc:
            raise BaseModelError(f"基底模型下载失败：{url}（{exc}）") from exc
        digest = sha.hexdigest()
        want = expected_sha256 or (spec.sha256 if spec else "")
        if want and digest.lower() != want.lower():
            part.unlink(missing_ok=True)
            raise BaseModelError(
                f"SHA-256 校验失败：期望 {want}，实际 {digest}；已删除半成品"
            )
        size = part.stat().st_size
        if size == 0:
            part.unlink(missing_ok=True)
            raise BaseModelError("下载得到空文件，已删除")
        os.replace(part, target)
        return self._register(
            LocalBaseModel(
                id=spec.id if spec else target.stem,
                name=spec.name if spec else target.name,
                fmt=spec.fmt if spec else ("gguf" if target.suffix == ".gguf" else "hf"),
                path=str(target.resolve()),
                size=size,
                sha256=digest,
                source_url=url,
                params=spec.params if spec else "",
                license=spec.license if spec else "",
            )
        )
    @staticmethod
    def _content_length(headers, existing: int) -> int | None:
        raw = headers.get("Content-Length")
        if not raw:
            return None
        try:
            n = int(raw)
        except ValueError:
            return None
        return n + existing if existing else n
    @staticmethod
    def _filename(url: str, spec: BaseModelSpec | None) -> str:
        tail = url.split("?")[0].rstrip("/").split("/")[-1]
        if not tail or "." not in tail:
            tail = f"{spec.id}.gguf" if spec else "base_model.gguf"
        safe = "".join(c for c in tail if c.isalnum() or c in "._-")
        return safe or "base_model.gguf"
    def _resolve_source(
        self, key: str, use_cn_mirror: bool
    ) -> tuple[BaseModelSpec | None, str]:
        spec = BASE_CATALOG.get(key)
        if spec:
            url = spec.url_cn if (use_cn_mirror and spec.url_cn) else spec.url
            return spec, url
        if key.startswith(("http://", "https://")):
            return None, key
        raise BaseModelError(
            f"未知基底模型 {key!r}；可用 id: {', '.join(BASE_CATALOG)} 或 http(s) 直链"
        )
    def _register_existing(
        self, spec: BaseModelSpec | None, target: Path, url: str
    ) -> LocalBaseModel:
        digest = self._sha256_file(target)
        want = spec.sha256 if spec else ""
        if want and digest.lower() != want.lower():
            raise BaseModelError(f"已存在文件校验不符：{target}；请加 --force 重新下载")
        for rec in self._read_registry():
            if Path(rec.get("path", "")).resolve() == target.resolve():
                return LocalBaseModel(**{k: rec[k] for k in LocalBaseModel.__dataclass_fields__ if k in rec})
        return self._register(
            LocalBaseModel(
                id=spec.id if spec else target.stem,
                name=spec.name if spec else target.name,
                fmt=spec.fmt if spec else "gguf",
                path=str(target.resolve()),
                size=target.stat().st_size,
                sha256=digest,
                source_url=url,
                params=spec.params if spec else "",
                license=spec.license if spec else "",
            )
        )
    @staticmethod
    def _sha256_file(p: Path) -> str:
        h = hashlib.sha256()
        with p.open("rb") as fh:
            for block in iter(lambda: fh.read(_CHUNK), b""):
                h.update(block)
        return h.hexdigest()
    def _read_registry(self) -> list[dict]:
        if not self.registry_path.is_file():
            return []
        try:
            data = json.loads(self.registry_path.read_text(encoding="utf-8"))
            return data.get("models", []) if isinstance(data, dict) else []
        except (json.JSONDecodeError, OSError):
            return []
    def _register(self, rec: LocalBaseModel) -> LocalBaseModel:
        models = [
            r for r in self._read_registry() if r.get("id") != rec.id
        ]
        models.append(asdict(rec))
        self.registry_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.registry_path.with_suffix(".json.tmp")
        tmp.write_text(
            json.dumps(
                {"product": "tangram-agent", "version": PRODUCT_VERSION, "models": models},
                ensure_ascii=False,
                indent=2,
            ),
            encoding="utf-8",
        )
        os.replace(tmp, self.registry_path)
        return rec
