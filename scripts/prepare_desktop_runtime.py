"""Stage the pinned llama.cpp libraries for a native Windows or Linux build."""

import argparse
import hashlib
import platform
from pathlib import Path
import shutil
import tarfile
import tempfile
import urllib.request


TAG = "v0.9.0"
# llama-cpp archive digests published in llamadart 0.19.0 native_release_pins.dart.
DIGESTS = {
    "linux-x64": "92662cc83d076590d1b3785b349f0f1d20233c40c2247e9c00d1296446ec5729",
    "linux-arm64": "7706ea759d93f2ea20e013c4531edd4223b9f290961eac229c1967e6b2f1fa1d",
    "windows-x64": "970c019489aa4e698c915a9e54f82cf0328facd93f2cd9fc9b1394ea81141693",
    "windows-arm64": "464cd1b5d0637c85d248361ab27de9ae977d0e05b4079a6731c76e61ab9a06b9",
}


def _is_ready(target: Path, digest: str) -> bool:
    marker = target / "sha256"
    extracted = target / "extracted"
    return (
        marker.is_file()
        and marker.read_text().strip() == digest
        and extracted.is_dir()
        and any(extracted.iterdir())
    )


def prepare(bundle: str, archive: Path | None) -> None:
    base = Path(__file__).resolve().parents[1] / "frontend/tool/native/llamadart" / TAG
    target = base / bundle
    digest = DIGESTS[bundle]
    if archive is None and _is_ready(target, digest):
        return

    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base, prefix=".prepare-") as tmp:
        work = Path(tmp)
        if archive is None:
            name = f"llamadart-native-{bundle}-{TAG}.tar.gz"
            url = f"https://github.com/leehack/llamadart-native/releases/download/{TAG}/{name}"
            archive = work / name
            with urllib.request.urlopen(url, timeout=90) as src, archive.open("wb") as dst:
                shutil.copyfileobj(src, dst)
        checksum = hashlib.sha256()
        with archive.open("rb") as downloaded:
            for chunk in iter(lambda: downloaded.read(1024 * 1024), b""):
                checksum.update(chunk)
        if checksum.hexdigest() != digest:
            raise ValueError(f"{bundle} archive SHA-256 mismatch")

        staged = work / bundle
        libraries = staged / "extracted"
        libraries.mkdir(parents=True)
        with tarfile.open(archive, "r:gz") as release:
            # Only extract archives matching the pinned upstream digest.
            release.extractall(libraries, filter="data")
        (staged / "sha256").write_text(digest + "\n")
        try:
            staged.rename(target)
        except OSError:
            if _is_ready(target, digest):
                return  # a concurrent prepare already staged this bundle
            shutil.rmtree(target)  # stale or damaged cache: replace it
            staged.rename(target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("os", choices=("linux", "windows"))
    parser.add_argument("--arch", choices=("arm64", "x64"))
    parser.add_argument("--archive", type=Path, help="use a previously downloaded archive")
    args = parser.parse_args()
    machine = platform.machine().lower()
    arch = args.arch or {"amd64": "x64", "x86_64": "x64", "arm64": "arm64", "aarch64": "arm64"}.get(machine)
    if not arch:
        parser.error(f"unsupported native architecture: {machine}")
    prepare(f"{args.os}-{arch}", args.archive)
