set -euo pipefail
DEBS="${HOME}/.local/gtk3-debs"
mkdir -p "$DEBS"
cd "$DEBS"
TOPS=(
  libgtk-3-dev
  libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev
  libsecret-1-dev
)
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
