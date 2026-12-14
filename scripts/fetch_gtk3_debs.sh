#!/usr/bin/env bash
# 下载 Flutter Linux 桌面构建所需的全部 dev 包到用户目录（无需 root）
# 配合 setup_gtk3_sysroot.sh 使用：先跑本脚本下载，再跑 setup 解压构建 sysroot
# 注意：不使用 apt-cache depends --recurse（会把整个系统依赖树展开，导致失控下载）

set -euo pipefail
DEBS="${HOME}/.local/gtk3-debs"
mkdir -p "$DEBS"
cd "$DEBS"

# 顶层 dev 包（其 .pc 文件被 Flutter Linux 插件直接 pkg_check_modules）
TOPS=(
  libgtk-3-dev
  libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev
  libsecret-1-dev
)

# 依赖链中必须显式补齐的 dev 包（提供 .pc / 头文件，递归解析时易漏）
EXTRAS=(
  liborc-0.4-dev
  libgcrypt20-dev
  libgpg-error-dev
  libglib2.0-dev
  libglib2.0-dev-bin
  libcairo2-dev
  libpango1.0-dev
  libatk1.0-dev
  libatk-bridge2.0-dev
  libatspi2.0-dev
  libgdk-pixbuf-2.0-dev
  libepoxy-dev
  libfribidi-dev
  libharfbuzz-dev
  libx11-dev
  libxext-dev
  libxfixes-dev
  libxi-dev
  libxrandr-dev
  libxcomposite-dev
  libxcursor-dev
  libxdamage-dev
  libxinerama-dev
  libxkbcommon-dev
  libxrender-dev
  libxft-dev
  libxtst-dev
  libwayland-dev
  libfontconfig-dev
  libfreetype-dev
  libcloudproviders-dev
  libegl1-mesa-dev
  zlib1g-dev
  libffi-dev
  libpcre2-dev
  libpixman-1-dev
  libexpat1-dev
  libpng-dev
  libjpeg-dev
  wayland-protocols
)

# 去重下载；已存在的 .deb 会跳过
ALL=($(printf '%s\n' "${TOPS[@]}" "${EXTRAS[@]}" | sort -u))
echo "待下载 ${#ALL[@]} 个包"
printf '%s\n' "${ALL[@]}" | xargs -P 6 -I{} sh -c \
  'f=$(apt-cache show {} 2>/dev/null | sed -n "s/^Filename: //p" | head -1); \
   [ -z "$f" ] && { echo "SKIP(虚拟包): {}"; exit 0; }; \
   b=$(basename "$f"); \
   [ -f "$b" ] && exit 0; \
   apt download {} >/dev/null 2>&1 || echo "FAIL: {}"'

echo "完成。当前 deb 总数: $(ls *.deb 2>/dev/null | wc -l)"
echo "下一步: bash scripts/setup_gtk3_sysroot.sh"
