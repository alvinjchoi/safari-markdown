#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 /absolute/path/to/file.md" >&2
  exit 1
fi

INPUT_PATH="$1"
if [[ ! -f "$INPUT_PATH" ]]; then
  echo "File not found: $INPUT_PATH" >&2
  exit 1
fi

ABS_PATH="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$INPUT_PATH")"
case "${ABS_PATH##*/}" in
  *.md|*.markdown|*.mdown|*.mkd|*.mkdn) ;;
  *)
    echo "Not a Markdown file." >&2
    exit 1
    ;;
esac
FILE_NAME="$(basename "$ABS_PATH")"

pick_port() {
  local p
  # 8765-8774 are reserved for the extension's loopback preview.
  for p in 8123 8124 8125 8126 9000; do
    if ! lsof -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

PORT="$(pick_port)"
if [[ -z "$PORT" ]]; then
  echo "Could not find a free local port." >&2
  exit 1
fi

ENCODED_NAME="$(python3 - <<'PY' "$FILE_NAME"
import sys
from urllib.parse import quote
print(quote(sys.argv[1]))
PY
)"

LOG_FILE="/tmp/safari-markdown-server-${PORT}.log"
python3 - "$PORT" "$ABS_PATH" "$ENCODED_NAME" >"$LOG_FILE" 2>&1 <<'PY' &
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port = int(sys.argv[1])
file_path = sys.argv[2]
encoded_name = sys.argv[3]
body = open(file_path, "rb").read()

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path != "/" + encoded_name:
            self.send_response(404)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        return

ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
PY
SERVER_PID=$!

sleep 0.25
if ! kill -0 "$SERVER_PID" >/dev/null 2>&1; then
  echo "Failed to start local server. Check: $LOG_FILE" >&2
  exit 1
fi

URL="http://127.0.0.1:${PORT}/${ENCODED_NAME}"
open -a Safari "$URL"

echo "Opened: $URL"
echo "Server PID: $SERVER_PID"
echo "Stop server: kill $SERVER_PID"
echo "Log: $LOG_FILE"
