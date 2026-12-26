#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -t 0 ]]; then
  echo "Run ./scripts/run_planner_bench.sh directly in an interactive terminal so it can prompt for API keys with hidden input." >&2
  exit 2
fi
exec python3 "$ROOT_DIR/scripts/bench_planner.py" --format both --prompt-keys "$@"
