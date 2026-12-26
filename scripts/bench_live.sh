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
linklist="$bin/Mindsurf.product/Objects.LinkFileList"
objs=()
while IFS= read -r obj; do
  [[ -n "$obj" && "$obj" != *JarvisEntry.swift.o ]] && objs+=("$obj")
done < "$linklist"
swiftc -O -parse-as-library -swift-version 6 -sdk "$sdk" -target arm64-apple-macosx14.0 \
    -I "$bin/Modules" -I "$wrappers/MachTaskSelfWrapper/include" -I "$wrappers/FastClusterWrapper/include" \
    -lc++ "${objs[@]}" \
    scripts/bench_live.swift -o "$bin/LiveBench"
exec "$bin/LiveBench" "$@"
