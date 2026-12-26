#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CACHE_DIR="$ROOT_DIR/.build/test-cache"
STATUS_FILE="$CACHE_DIR/status.txt"
mkdir -p "$CACHE_DIR"

run_once() {
  local t_now out rc badge
  t_now="$(date +%H:%M:%S)"
  set +e
  out="$(./scripts/fast_test.sh "$@" 2>&1)"
  rc=$?
  set -e
  local summary
  summary="$(printf '%s\n' "$out" | grep -E '\[fast_test\] (PASS|FAIL)' | tail -n1 || true)"
  local counts
  counts="$(printf '%s\n' "$out" | grep -E '(Test run with [0-9]+ tests|JarvisTests: )' | tr '\n' ' ' | sed 's/  */ /g; s/ $//' || true)"
  if [[ "$rc" == "0" ]]; then
    badge="PASS @ $t_now | ${counts:-ok} | ${summary#\[fast_test\] }"
  else
    badge="FAIL @ $t_now | ${counts:-error} | ${summary#\[fast_test\] }"
  fi
  printf '%s\n' "$badge" > "$STATUS_FILE"
  printf '%s\n' "$badge"
  if [[ "$rc" != "0" ]]; then
    printf '%s\n' "$out" | grep -E '^(FAIL |  |✘|error:)' | head -n 30 || true
  fi
}

echo "[watch_tests] Watching Sources/ and Tests/ (status: $STATUS_FILE)" >&2
run_once "$@"

if command -v fswatch >/dev/null 2>&1; then
  fswatch -o -l 0.4 "$ROOT_DIR/Sources" "$ROOT_DIR/Tests" | while read -r _; do
    run_once "$@"
  done
else
  last_sig=""
  while true; do
    sig="$(find "$ROOT_DIR/Sources" "$ROOT_DIR/Tests" -type f -name '*.swift' -print0 | xargs -0 stat -f '%m %z %N' 2>/dev/null | shasum | awk '{print $1}')"
    if [[ -n "$last_sig" && "$sig" != "$last_sig" ]]; then
      run_once "$@"
    fi
    last_sig="$sig"
    sleep 1
  done
fi
