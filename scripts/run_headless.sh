set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKEND_DIR="${REPO_ROOT}/backend"
DATA_DIR="${TANGRAM_DATA:-${HOME:-/tmp}/.tangram}"
HOST="127.0.0.1"
PORT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --data) DATA_DIR="$2"; shift 2 ;;
    --host) HOST="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    -h|--help)
      echo "用法: $0 [--data DIR] [--host H] [--port P]"
      echo "  默认数据目录: \$HOME/.tangram (可用 TANGRAM_DATA 环境变量覆盖)"
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done
if [[ ! -f "${BACKEND_DIR}/main.py" ]]; then
  echo "错误: 未找到后端入口 ${BACKEND_DIR}/main.py" >&2
  exit 1
fi
mkdir -p "${DATA_DIR}"
export TANGRAM_DATA="${DATA_DIR}"
echo "==> 启动无头对话 (TANGRAM_DATA=${TANGRAM_DATA})"
echo "    主机: ${HOST}  端口: ${PORT:-随机(回环)}"
ARGS=(--chat --host "${HOST}")
if [[ -n "${PORT}" ]]; then
  ARGS+=(--bridge-port "${PORT}")
fi
cd "${BACKEND_DIR}"
exec python3 main.py "${ARGS[@]}"
