#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DRY_RUN=1
USE_HOST=0
APP_PATH=""
REPORT_ROOT="/tmp/mindsurf-agent-tests"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --live-host) DRY_RUN=0; USE_HOST=1; shift ;;
    --app) APP_PATH="$2"; shift 2 ;;
    --report-dir) REPORT_ROOT="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$APP_PATH" ]]; then
  APP_PATH="$(ls -td "$ROOT_DIR"/build/0.3.1-*/Mindsurf.app 2>/dev/null | head -n1 || true)"
fi
if [[ -z "$APP_PATH" || ! -x "$APP_PATH/Contents/MacOS/Mindsurf" ]]; then
  echo "No Mindsurf.app found. Build one with ./scripts/ship_dev.sh or pass --app." >&2
  exit 1
fi

mkdir -p "$REPORT_ROOT"
PASS=0
FAIL=0

for script in "$ROOT_DIR"/Tests/Fixtures/scripts/*.json; do
  name="${script:t:r}"
  out_dir="$REPORT_ROOT/$name"
  rm -rf "$out_dir"
  mkdir -p "$out_dir"
  args=(--agent-test-script "$script" --agent-test-report "$out_dir")
  if [[ "$DRY_RUN" == "1" ]]; then
    args+=(--agent-test-dry-run)
  fi

  if [[ "$USE_HOST" == "1" ]]; then
    SOCK="${MINDSURF_TESTHOST_SOCK:-$HOME/Library/Application Support/Mindsurf/testhost.sock}"
    if [[ ! -S "$SOCK" ]]; then
      echo "MindsurfTestHost socket not found at $SOCK (run ./scripts/setup_testhost.sh)" >&2
      exit 1
    fi
    python3 - "$SOCK" "$APP_PATH" "${args[@]}" << 'PYEOF'
import json, socket, sys
sock_path, app_path, *args = sys.argv[1:]
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(sock_path)
s.sendall((json.dumps({"app": app_path, "args": args, "timeout": 30}) + "\n").encode())
buf = b""
while not buf.endswith(b"\n"):
    chunk = s.recv(4096)
    if not chunk:
        break
    buf += chunk
s.close()
resp = json.loads(buf.decode())
if resp.get("stdout"):
    print(resp["stdout"], end="")
if resp.get("stderr"):
    print(resp["stderr"], end="", file=sys.stderr)
raise SystemExit(0 if resp.get("ok") else 1)
PYEOF
    rc=$?
  else
    set +e
    "$APP_PATH/Contents/MacOS/Mindsurf" "${args[@]}"
    rc=$?
    set -e
  fi

  if [[ "$rc" == "0" && -f "$out_dir/result.json" ]]; then
    echo "PASS $name ($out_dir/result.json)"
    PASS=$((PASS + 1))
  else
    echo "FAIL $name (exit $rc)"
    FAIL=$((FAIL + 1))
  fi
done

echo "Agent tests: $PASS passed, $FAIL failed"
exit $((FAIL == 0 ? 0 : 1))
