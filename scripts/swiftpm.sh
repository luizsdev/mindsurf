#!/bin/zsh
set -euo pipefail
# CLT 27.3 ships an SDK with @State macros but no SwiftUIMacros host plugin.
# Use the installed 26 SDK on that toolchain. Full Xcode can use its own SDK.
args=()
developer="$(xcode-select -p)"
if [[ "$developer" == */CommandLineTools && -d "$developer/SDKs/MacOSX26.sdk" ]]; then
  args+=(--sdk "$developer/SDKs/MacOSX26.sdk")
fi
if [[ "$1" == test && "$developer" == */CommandLineTools && ! -d "$developer/Library/Developer/Frameworks/XCTest.framework" ]]; then
  echo "Standalone CLT detected. Delegating to scripts/fast_test.sh --mindsurf-only (run ./scripts/fast_test.sh for all Mindsurf + Jarvis tests)." >&2
  shift
  cd "$(dirname "$0")/.."
  exec ./scripts/fast_test.sh --mindsurf-only "$@"
fi
command="$1"
shift
exec swift "$command" --build-system native "${args[@]}" "$@"
