set -euo pipefail
PLATFORM="${1:?用法: install_flutter.sh <linux|macos> <安装目录>}"
DEST="${2:?缺少安装目录}"
VER="3.50.0"
case "$PLATFORM" in
  linux)
    FNAME="flutter_linux_${VER}-stable.tar.xz"
    KIND="tarxz"
    ;;
  macos)
    FNAME="flutter_macos_${VER}-stable.zip"
    KIND="zip"
    ;;
  *)
    echo "不支持的平台: $PLATFORM（仅 linux/macos）" >&2
    exit 2
    ;;
esac
OFFICIAL="https://storage.googleapis.com/flutter_infra_release/releases/stable/${PLATFORM}/${FNAME}"
MIRROR="https://storage.flutter-io.cn/flutter_infra_release/releases/stable/${PLATFORM}/${FNAME}"
if [ "${FLUTTER_MIRROR_FIRST:-0}" = "1" ]; then
  URLS=("$MIRROR" "$OFFICIAL")
else
  URLS=("$OFFICIAL" "$MIRROR")
fi
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
DL="$TMP_DIR/$FNAME"
verify() {
  case "$KIND" in
    tarxz) xz -t "$DL" >/dev/null 2>&1 ;;
    zip)   unzip -tq "$DL" >/dev/null 2>&1 ;;
  esac
}
ok=0
for url in "${URLS[@]}"; do
  echo "==> 下载 Flutter $VER ($PLATFORM): $url"
  rm -f "$DL"
  if curl -fL --retry 4 --retry-all-errors --retry-delay 2 \
       --connect-timeout 30 \
       --speed-time 90 --speed-limit 20480 \
       -o "$DL" "$url"; then
    echo "==> 校验完整性: $DL"
    if verify; then
      echo "==> 校验通过，解包到 $DEST"
      mkdir -p "$DEST"
      case "$KIND" in
        tarxz) tar -xJf "$DL" -C "$DEST" --strip-components=1 ;;
        zip)   unzip -q "$DL" -d "$DEST" ;;
      esac
      ok=1
      break
    else
      echo "!! 校验失败（文件不完整），换下一个源重下" >&2
    fi
  else
    echo "!! 下载失败，换下一个源" >&2
  fi
done
if [ "$ok" -ne 1 ]; then
  echo "所有源均失败，无法安装 Flutter $VER" >&2
  exit 1
fi
case "$PLATFORM" in
  linux) BIN="$DEST/bin/flutter" ;;
  macos) BIN="$DEST/flutter/bin/flutter" ;;
esac
"$BIN" --version
echo "==> Flutter 安装完成: $BIN"
