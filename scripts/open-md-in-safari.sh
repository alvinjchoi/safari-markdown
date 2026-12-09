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

ABS_PATH="$(cd "$(dirname "$INPUT_PATH")" && pwd)/$(basename "$INPUT_PATH")"
SERVE_DIR="$(dirname "$ABS_PATH")"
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
python3 - "$PORT" "$SERVE_DIR" >"$LOG_FILE" 2>&1 <<'PY' &
import sys
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler

port = int(sys.argv[1])
directory = sys.argv[2]
MARKDOWN = (".md", ".markdown", ".mdown", ".mkd", ".mkdn")

class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=directory, **kwargs)

    def guess_type(self, path):
        lower = path.lower()
        if lower.endswith(MARKDOWN):
            return "text/plain"
        return super().guess_type(path)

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
