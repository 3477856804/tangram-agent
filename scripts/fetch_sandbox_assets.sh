#!/usr/bin/env bash
# 预置「开箱即用」沙箱运行时资源：下载 proot / libtalloc / rootfs 到
# frontend/assets/sandbox/，并用 frontend/lib/harness/proot_sandbox.dart 中
# 固定的 SHA256 校验。任一校验失败即以非零状态退出，绝不把未校验产物打进包。
#
# 用法（从任意目录）： bash scripts/fetch_sandbox_assets.sh [ubuntu|alpine]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/frontend/assets/sandbox"
mkdir -p "${OUT}"

# 与 frontend/lib/harness/proot_sandbox.dart 中的固定校验值保持一致。
PROOT_SHA='6bb2cb176d4a617fc0c4cd1a948075bc5ff1ddaf9ece306df0f2f0b52dbc8547'
TALLOC_SHA='81500585cc2dacbe1bdb687e0dd26e9c89cedbbcf0e609c5b905cc4705fabdd6'
UBUNTU_SHA='a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2'
ALPINE_SHA='041fa34a81788242df9e78fa69b97ab45b8ec47ddbf88864755610414a7bf3de'

PROOT_URL='https://cdn.jsdelivr.net/gh/CypherpunkArmory/UserLAnd-Assets-Support@master/assets/arm64/proot'
TALLOC_URL='https://cdn.jsdelivr.net/gh/CypherpunkArmory/UserLAnd-Assets-Support@master/assets/arm64/libtalloc.so.2'
UBUNTU_URL='https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz'
ALPINE_URL='https://mirrors.tuna.tsinghua.edu.cn/alpine/v3.20/releases/aarch64/alpine-minirootfs-3.20.3-aarch64.tar.gz'

fetch_verify() {
  local url="$1" dest="$2" expect="$3" label="$4"
  if [[ -f "${dest}" ]]; then
    echo "==> ${label} 已存在，校验中"
  else
    echo "==> 下载 ${label}: ${url}"
    curl -fL --retry 3 --retry-delay 2 -o "${dest}.tmp" "$url"
    mv "${dest}.tmp" "${dest}"
  fi
  local actual
  actual="$(sha256sum "${dest}" | awk '{print $1}')"
  if [[ -z "${expect}" ]]; then
    echo "  [WARN] ${label} 未配置期望 SHA256，实际=${actual}（请回填校验值）"
  elif [[ "${actual}" != "${expect}" ]]; then
    echo "  [ERROR] ${label} SHA256 不符：期望 ${expect}，实际 ${actual}" >&2
    rm -f "${dest}"
    exit 1
  else
    echo "  [OK] ${label} SHA256=${actual}"
  fi
}

fetch_verify "$PROOT_URL"  "${OUT}/proot"              "$PROOT_SHA"  'proot'
fetch_verify "$TALLOC_URL" "${OUT}/libtalloc.so.2"     "$TALLOC_SHA" 'libtalloc'

PROFILE="${1:-ubuntu}"
case "$PROFILE" in
  ubuntu)
    fetch_verify "$UBUNTU_URL" "${OUT}/ubuntu-base-rootfs.tar.gz" "$UBUNTU_SHA" 'ubuntu rootfs'
    ;;
  alpine)
    fetch_verify "$ALPINE_URL" "${OUT}/alpine-minirootfs.tar.gz" "$ALPINE_SHA" 'alpine rootfs'
    ;;
  *)
    echo "用法: $0 [ubuntu|alpine]" >&2; exit 1 ;;
esac

echo "==> 沙箱资源已预置到 ${OUT}"
echo "    下一步：在 frontend/ 执行 flutter pub get && 正常打包即可离线初始化沙箱。"
