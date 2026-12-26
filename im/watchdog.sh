set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${TANGRAM_PORT:-50432}"
BIND="${TANGRAM_BIND:-0.0.0.0}"
ONEBOT="${NAPCAT_HTTP:-http://127.0.0.1:3000}"
PY="${PYTHON:-python3}"
LOG="${TANGRAM_LOG:-$ROOT/.tangram-gateway.log}"
PID_FILE="${TANGRAM_PID_FILE:-/tmp/tangram-gateway.pid}"
GW_PID=""
if [ -n "${X_IDE_SPACE_KEY:-}" ] && [ -n "${X_IDE_PREVIEW_DOMAIN:-}" ]; then
  PUBLIC_HOST="${TANGRAM_PUBLIC_HOST:-${X_IDE_SPACE_KEY}--${PORT}.${X_IDE_PREVIEW_DOMAIN}}"
  AGP_WSS="${TANGRAM_AGP_WSS:-1}"
else
  PUBLIC_HOST="${TANGRAM_PUBLIC_HOST:-}"
  AGP_WSS="${TANGRAM_AGP_WSS:-0}"
fi
start_gateway() {
  echo "[watchdog] $(date '+%F %T') 拉起 im.serve :$PORT (bind=$BIND)" >> "$LOG"
  (
    cd "$ROOT" || exit 1
    TANGRAM_BIND="$BIND" \
    TANGRAM_DATA="${TANGRAM_DATA:-$ROOT/.tangram-data}" \
    NAPCAT_QR_CACHE="${NAPCAT_QR_CACHE:-$ROOT/.tangram-data/napcat/cache/qrcode.png}" \
    TANGRAM_PUBLIC_HOST="$PUBLIC_HOST" \
    TANGRAM_AGP_WSS="$AGP_WSS" \
    "$PY" -m im.serve \
      --port "$PORT" --bind "$BIND" --onebot "$ONEBOT" \
      >> "$LOG" 2>&1 &
    echo $! > "$PID_FILE"
  )
  GW_PID="$(cat "$PID_FILE" 2>/dev/null || echo "")"
}
echo "[watchdog] 启动，探测 http://127.0.0.1:$PORT/api/status 每 10s" >> "$LOG"
while true; do
  if ! curl -fsS --max-time 3 "http://127.0.0.1:$PORT/api/status" >/dev/null 2>&1; then
    if [ -n "$GW_PID" ]; then
      kill "$GW_PID" 2>/dev/null || true
    fi
    start_gateway
  fi
  sleep 10
done
