#!/bin/zsh
# Run from Mindsurf after building the release. Uses no live inputs or provider.
set -euo pipefail
cd "${0:A:h:h}"
bin="$(./scripts/swiftpm.sh build -c release --show-bin-path)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
developer="$(xcode-select -p)"
if [[ "$developer" == */CommandLineTools && -d "$developer/SDKs/MacOSX26.sdk" ]]; then
  sdk="$developer/SDKs/MacOSX26.sdk"
fi
wrappers=.build/checkouts/FluidAudio/Sources
swiftc -O -parse-as-library -swift-version 6 -sdk "$sdk" -target arm64-apple-macosx14.0 \
    -I "$bin/Modules" -I "$wrappers/MachTaskSelfWrapper/include" -I "$wrappers/FastClusterWrapper/include" \
    -lc++ "$bin"/{JarvisCore,FluidAudio,FastClusterWrapper,MachTaskSelfWrapper}.build/*.o \
    scripts/bench_live.swift -o "$bin/LiveBench"
exec "$bin/LiveBench" "$@"
