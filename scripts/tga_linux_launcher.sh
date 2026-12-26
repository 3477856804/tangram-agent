set -u
SETUP_ONLY=0
if [[ "${1:-}" == "--setup-only" ]]; then
  SETUP_ONLY=1
  shift
fi
log() { printf '[tga-launcher] %s\n' "$*" >&2; }
has_nvidia() {
  if command -v lspci >/dev/null 2>&1 && lspci 2>/dev/null | grep -qi 'NVIDIA'; then
    return 0
  fi
  if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
    return 0
  fi
  return 1
}
find_mesa_icd() {
  local candidates=(
    /usr/share/glvnd/egl_vendor.d/50_mesa.json
    /usr/local/share/glvnd/egl_vendor.d/50_mesa.json
    /usr/lib/x86_64-linux-gnu/GL/default/share/glvnd/egl_vendor.d/50_mesa.json
    /usr/lib64/glvnd/egl_vendor.d/50_mesa.json
  )
  local f
  for f in "${candidates[@]}"; do
    if [[ -f "$f" ]]; then
      printf '%s' "$f"
      return 0
    fi
  done
  return 1
}
has_zink() {
  local d
  for d in /usr/lib/x86_64-linux-gnu/dri/zink_dri.so /usr/lib64/dri/zink_dri.so \
           /usr/lib/dri/zink_dri.so; do
    [[ -f "$d" ]] && return 0
  done
  return 1
}
apply_egl_workaround() {
  if [[ "${TGA_EGL_WORKAROUND:-0}" != "1" ]]; then
    log "EGL 绕开默认关闭（最新代码下默认 NVIDIA EGL 渲染正常）。需用 TGA_EGL_WORKAROUND=1 显式开启。"
    return 0
  fi
  if ! has_nvidia; then
    log "未检测到 NVIDIA GPU，跳过 EGL 绕开。"
    return 0
  fi
  if [[ -n "${__EGL_VENDOR_LIBRARY_FILENAMES:-}" ]]; then
    log "检测到自定义 __EGL_VENDOR_LIBRARY_FILENAMES，保留用户设置。"
    return 0
  fi
  local icd
  if ! icd="$(find_mesa_icd)"; then
    log "警告：未找到 mesa EGL ICD（50_mesa.json），跳过诊断性绕开。"
    return 0
  fi
  export __EGL_VENDOR_LIBRARY_FILENAMES="$icd"
  if [[ -z "${MESA_LOADER_DRIVER_OVERRIDE:-}" ]] && has_zink; then
    export MESA_LOADER_DRIVER_OVERRIDE=zink
  fi
  log "NVIDIA EGL 绕开已启用：vendor=mesa, driver=${MESA_LOADER_DRIVER_OVERRIDE:-mesa-default}"
}
apply_egl_workaround
if [[ "$SETUP_ONLY" -eq 0 ]]; then
  if [[ $# -lt 1 ]]; then
    log "用法：$0 <可执行文件> [参数...]"
    exit 2
  fi
  exec "$@"
fi
