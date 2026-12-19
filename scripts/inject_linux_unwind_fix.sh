#!/usr/bin/env bash
#
# 修复 Flutter 3.50 Linux 引擎的 C++ 异常展开回归（flutter/flutter#196402，
# 引擎侧修复 flutter/flutter#196451 尚未进入任何 3.50 稳定版）。
#
# 现象：无 Secret Service（GNOME Keyring / KWallet）的 Linux 桌面启动即 abort：
#   terminate called after throwing an instance of 'LibsecretError'
#   flutter_secure_storage_linux 会捕获自己的 LibsecretError 并转成可处理的
#   PlatformException，但 Flutter 3.50 的 libflutter_linux_gtk.so 导出了
#   libunwind 的 _Unwind_* 符号，"抢走"了异常展开，导致 libstdc++ 的 catch
#   永远匹配不到，最终 std::terminate。
#
# 修复：让 libgcc_s 的 unwinder 在符号查找顺序里排在引擎之前。
#   target_link_options(${BINARY_NAME} PRIVATE
#     "LINKER:--push-state,--no-as-needed,-lgcc_s,--pop-state")
#
# 幂等：重复运行不会重复注入。仅对 linux 平台生效。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CMAKELISTS="${REPO_ROOT}/frontend/linux/runner/CMakeLists.txt"

MARKER="TGA_UNWIND_FIX_GCC_S"

if [[ ! -f "${CMAKELISTS}" ]]; then
  echo "==> [unwind-fix] 未找到 ${CMAKELISTS}，跳过（非 linux 构建）"
  exit 0
fi

if grep -q "${MARKER}" "${CMAKELISTS}"; then
  echo "==> [unwind-fix] 已注入，跳过"
  exit 0
fi

cat >> "${CMAKELISTS}" <<'EOF'

# === TGA_UNWIND_FIX_GCC_S ===
# Flutter 3.50 Linux 引擎导出 libunwind 的 _Unwind_* 符号，抢占 C++ 异常展开，
# 使 flutter_secure_storage_linux 的 LibsecretError 无法被 catch 而直接 terminate。
# 让 libgcc_s 的 unwinder 优先（flutter/flutter#196402 / #196451）。
# 待升级到含引擎修复的 Flutter 版本后可删除本段。
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--push-state,--no-as-needed,-lgcc_s,--pop-state")
# === /TGA_UNWIND_FIX_GCC_S ===
EOF

echo "==> [unwind-fix] 已注入 libgcc_s unwinder 优先链接选项 -> ${CMAKELISTS}"
