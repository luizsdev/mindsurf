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
  echo "Standalone CLT detected. Running Mindsurf Swift Testing checks. The complete XCTest suite requires Xcode." >&2
  shift
  cd "$(dirname "$0")/.."
  ./scripts/swiftpm.sh build
  bin="$(./scripts/swiftpm.sh build --show-bin-path)"
  lib="$developer/Library/Developer"
  wrappers=.build/checkouts/FluidAudio/Sources
  # CLT's native SwiftPM backend misses its own Testing framework and runtime.
  # Link the real framework and run the same Swift Testing entry point as SwiftPM.
  printf '%s\n' 'import Testing' '@main struct Runner { static func main() async { await Testing.__swiftPMEntryPoint() as Never } }' > "$bin/Runner.swift"
  swiftc -parse-as-library -swift-version 6 -sdk "$developer/SDKs/MacOSX26.sdk" -target arm64-apple-macosx14.0 \
    -F "$lib/Frameworks" -Xlinker -rpath -Xlinker "$lib/Frameworks" -Xlinker -rpath -Xlinker "$lib/usr/lib" \
    -load-plugin-library "$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" \
    -I "$bin/Modules" -I "$wrappers/MachTaskSelfWrapper/include" -I "$wrappers/FastClusterWrapper/include" \
    -lc++ "$bin"/{JarvisCore,FluidAudio,FastClusterWrapper,MachTaskSelfWrapper}.build/*.o \
    "$bin/Runner.swift" Tests/MindsurfTests/*.swift -o "$bin/MindsurfChecks"
  exec "$bin/MindsurfChecks" "$@"
fi
command="$1"
shift
exec swift "$command" --build-system native "${args[@]}" "$@"
