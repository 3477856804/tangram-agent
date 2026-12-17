#!/usr/bin/env bash
# Tangram Agent Linux 桌面启动器
#
# 目的：绕开 Flutter 3.50 Linux 引擎在 NVIDIA EGL + Impeller GL 上的已知
# 渲染缺陷（flutter/flutter#196476）。该缺陷表现为窗口内容只绘制在左下
# 约四分之一，其余纯黑，且界面被偏移裁切——这与应用布局代码无关。
#
# 已验证的绕开方式：把 EGL 的 vendor 从 NVIDIA 切换到 Mesa，并让 Mesa
# 走 zink（OpenGL over Vulkan，仍为 GPU 加速）。两个变量必须**同时**设置：
#   - __EGL_VENDOR_LIBRARY_FILENAMES 指向 mesa 的 glvnd ICD json
#   - MESA_LOADER_DRIVER_OVERRIDE=zink
# 实测（RTX 5060Ti / 驱动 620.70 / Debian 13 / X11-Cinnamon）：
#   默认                -> EGL vendor=NVIDIA（触发 bug）
#   仅设 zink override  -> 仍为 NVIDIA（无效）
#   两者同时设置        -> EGL vendor=Mesa 25.0.7 / OpenGL ES 3.2（正常）
#
# 用法：
#   scripts/tga_linux_launcher.sh <可执行文件> [参数...]
# 或非 exec 调用（供 CI AppRun source）：
#   source scripts/tga_linux_launcher.sh --setup-only
#
# 设计约束：
#   - 只在检测到 NVIDIA GPU 时注入绕开；其它 GPU 原样启动，避免误伤。
#   - 尊重用户已显式设置的同名环境变量（用户可自行关闭绕开）。
#   - 找不到 mesa ICD 时明确降级并继续以默认方式启动，不阻断应用。

set -u

# --setup-only：只做环境探测与设置，不 exec（供 AppRun 内联 source 使用）。
SETUP_ONLY=0
if [[ "${1:-}" == "--setup-only" ]]; then
  SETUP_ONLY=1
  shift
fi

log() { printf '[tga-launcher] %s\n' "$*" >&2; }

# 探测是否存在 NVIDIA GPU（lspci 优先，其次 glxinfo/vendor 字符串）。
has_nvidia() {
  if command -v lspci >/dev/null 2>&1 && lspci 2>/dev/null | grep -qi 'NVIDIA'; then
    return 0
  fi
  if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

# 查找 mesa 的 glvnd EGL ICD json。多个发行版路径不同，逐一探测。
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

# zink 驱动是否存在（缺失时 mesa 会退化为 llvmpipe 软渲染，仍能正确绘制但较慢）。
has_zink() {
  local d
  for d in /usr/lib/x86_64-linux-gnu/dri/zink_dri.so /usr/lib64/dri/zink_dri.so \
           /usr/lib/dri/zink_dri.so; do
    [[ -f "$d" ]] && return 0
  done
  return 1
}

apply_egl_workaround() {
  if ! has_nvidia; then
    log "未检测到 NVIDIA GPU，跳过 EGL 绕开。"
    return 0
  fi
  # 用户已显式指定 EGL vendor，视为自行接管，不覆盖。
  if [[ -n "${__EGL_VENDOR_LIBRARY_FILENAMES:-}" ]]; then
    log "检测到自定义 __EGL_VENDOR_LIBRARY_FILENAMES，保留用户设置。"
    return 0
  fi
  local icd
  if ! icd="$(find_mesa_icd)"; then
    log "警告：未找到 mesa EGL ICD（50_mesa.json），无法绕开 NVIDIA 渲染缺陷。"
    log "      症状：界面可能只显示在窗口左下角、其余黑屏。建议安装 mesa 后重试。"
    return 0
  fi
  export __EGL_VENDOR_LIBRARY_FILENAMES="$icd"
  if [[ -z "${MESA_LOADER_DRIVER_OVERRIDE:-}" ]] && has_zink; then
    export MESA_LOADER_DRIVER_OVERRIDE=zink
  fi
  log "NVIDIA EGL 绕开已启用：vendor=mesa, driver=${MESA_LOADER_DRIVER_OVERRIDE:-mesa-default}"
}

apply_egl_workaround

# 注意：这里不能用 `exit 0` 结束 --setup-only。本脚本会被 AppRun 以
# `source` 方式加载，exit 会终止调用者 shell，导致应用根本无法启动。
# 因此仅用条件包裹 exec 分支，让 setup-only 自然走到文件末尾返回。
if [[ "$SETUP_ONLY" -eq 0 ]]; then
  if [[ $# -lt 1 ]]; then
    log "用法：$0 <可执行文件> [参数...]"
    exit 2
  fi
  exec "$@"
fi
