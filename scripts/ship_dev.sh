#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

NO_TEST=0
USE_HOLO=0
BUILD_NUM=""
VERSION="0.3.1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-test) NO_TEST=1; shift ;;
    --holo) USE_HOLO=1; shift ;;
    --build-number)
      if [[ $# -lt 2 ]]; then echo "Missing value for --build-number" >&2; exit 2; fi
      BUILD_NUM="$2"
      shift 2
      ;;
    --version)
      if [[ $# -lt 2 ]]; then echo "Missing value for --version" >&2; exit 2; fi
      VERSION="$2"
      shift 2
      ;;
    *)
      echo "Unknown flag: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$BUILD_NUM" ]]; then
  max_num=93
  for d in "$ROOT_DIR"/build/"${VERSION}"-*(N/); do
    base="${d:t}"
    rest="${base#${VERSION}-}"
    num="${rest%%-*}"
    if [[ "$num" == <-> ]] && (( num > max_num )); then
      max_num="$num"
    fi
  done
  BUILD_NUM="$((max_num + 1))"
fi

t0=$(python3 -c 'import time; print(time.monotonic())')

if [[ "$NO_TEST" == "0" ]]; then
  echo "[ship_dev] Running fast_test.sh..."
  ./scripts/fast_test.sh --mindsurf-only
else
  echo "[ship_dev] Skipping tests (--no-test)."
fi

OUT_DIR="$ROOT_DIR/build/${VERSION}-${BUILD_NUM}"
if [[ "$USE_HOLO" == "1" ]]; then
  OUT_DIR="${OUT_DIR}-Holo"
fi

echo "[ship_dev] Building ${VERSION} (${BUILD_NUM}) -> ${OUT_DIR}"
MINDSURF_OUTPUT_DIR="$OUT_DIR" \
MINDSURF_SIGN_IDENTITY="Mindsurf Local Dev" \
MINDSURF_BUILD_NUMBER="$BUILD_NUM" \
MINDSURF_VERSION="$VERSION" \
MINDSURF_HOLO="$USE_HOLO" \
./scripts/build_app.sh

t1=$(python3 -c 'import time; print(time.monotonic())')
python3 - "$t0" "$t1" "$OUT_DIR/Mindsurf.app" "$NO_TEST" << 'PYEOF'
import sys
dt = float(sys.argv[2]) - float(sys.argv[1])
tested = "skipped" if sys.argv[4] == "1" else "MindsurfTests passed"
print(f"[ship_dev] Ready in {dt:.1f}s (tests: {tested}): {sys.argv[3]}")
PYEOF
