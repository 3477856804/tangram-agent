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

set(TGA_UNWIND_FIX_GCC_S ON)
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--push-state,--no-as-needed,-lgcc_s,--pop-state")
set(TGA_UNWIND_FIX_GCC_S_DONE ON)
EOF
echo "==> [unwind-fix] 已注入 libgcc_s unwinder 优先链接选项 -> ${CMAKELISTS}"
