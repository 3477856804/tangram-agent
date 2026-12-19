#!/usr/bin/env bash
# Tangram Agent Linux 桌面启动器
#
# 背景：早期报告称桌面端内容只绘制在左下约四分之一、其余黑屏，怀疑是
# Flutter 3.50 Linux 引擎在 NVIDIA EGL 上的渲染缺陷（flutter/flutter#196476）。
# 本脚本最初会在检测到 NVIDIA 时强制把 EGL vendor 切到 Mesa + zink。
#
# 【2026-12-19 实测修正 / 重要】
# 在本机（RTX 5060Ti / 驱动 620.70 / Debian 13 / X11-Cinnamon）用最新代码
# 构建的 Linux 版做了严格 A/B 对照，结论与早期假设相反：
#   - 默认 NVIDIA EGL：窗口 IsViewable，启动/多次 resize 压力测试后均完整
#     铺满 2560x1440，无黑屏、无裁切、无多窗口叠加。
#   - 强制 Mesa + zink：窗口 IsUnMapped（无法映射、黑屏），应用不可用。
#   - 两种模式的 Flutter 日志均为 Impeller OpenGLESSDF，说明这两个环境变量
#     根本不改变 Flutter 引擎后端的实际选择。
# 因此强制绕开是【有害的错误修复】，已默认禁用，仅保留为显式诊断开关。
#
# 用法（默认行为 = 原样启动，不注入任何 EGL 变量）：
#   scripts/tga_linux_launcher.sh <可执行文件> [参数...]
# 或非 exec 调用（供 CI AppRun source）：
#   source scripts/tga_linux_launcher.sh --setup-only
#
# 显式开启诊断性绕开（仅在你自己确认需要时）：
#   TGA_EGL_WORKAROUND=1 scripts/tga_linux_launcher.sh <executable>
#
# 设计约束：
#   - 默认绝不注入 EGL 变量，避免误伤正常渲染。
#   - 仅当 TGA_EGL_WORKAROUND=1 且检测到 NVIDIA 时才尝试绕开。
#   - 尊重用户已显式设置的同名环境变量。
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
  # 默认禁用：实测强制绕开会导致窗口 IsUnMapped，且默认 NVIDIA EGL 渲染正常。
  # 只有用户显式设置 TGA_EGL_WORKAROUND=1 才尝试（诊断用途，风险自负）。
  if [[ "${TGA_EGL_WORKAROUND:-0}" != "1" ]]; then
    log "EGL 绕开默认关闭（最新代码下默认 NVIDIA EGL 渲染正常）。需用 TGA_EGL_WORKAROUND=1 显式开启。"
    return 0
  fi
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
