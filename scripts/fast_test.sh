#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

MODE="all"
SKIP_BUILD=0
REBUILD_DEPS=0
FILTER_ARGS=()
PASSTHROUGH_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mindsurf-only) MODE="mindsurf"; shift ;;
    --jarvis-only) MODE="jarvis"; shift ;;
    --all) MODE="all"; shift ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --rebuild-deps) REBUILD_DEPS=1; shift ;;
    --filter)
      if [[ $# -lt 2 ]]; then echo "Missing value for --filter" >&2; exit 2; fi
      FILTER_ARGS=(--filter "$2")
      shift 2
      ;;
    *)
      PASSTHROUGH_ARGS+=("$1")
      shift
      ;;
  esac
done

developer="$(xcode-select -p)"
SDK_ARGS=()
SDK_PATH=""
if [[ "$developer" == */CommandLineTools && -d "$developer/SDKs/MacOSX26.sdk" ]]; then
  SDK_PATH="$developer/SDKs/MacOSX26.sdk"
  SDK_ARGS=(--sdk "$SDK_PATH")
else
  SDK_PATH="$(xcrun --show-sdk-path)"
fi

if [[ "$MODE" != "jarvis" ]]; then
# Command Line Tools keep Testing under Library/Developer. Full Xcode keeps the
# macOS frameworks under the platform SDK and the macros plugin in the toolchain.
if [[ -d "$developer/Library/Developer/Frameworks/Testing.framework" ]]; then
  FRAMEWORKS_DIR="$developer/Library/Developer/Frameworks"
  INTEROP_DIR="$developer/Library/Developer/usr/lib"
elif [[ -d "$developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework" ]]; then
  FRAMEWORKS_DIR="$developer/Platforms/MacOSX.platform/Developer/Library/Frameworks"
  INTEROP_DIR="$developer/Platforms/MacOSX.platform/Developer/usr/lib"
else
  echo "Testing.framework not found under $developer" >&2
  exit 1
fi
TESTING_PLUGIN=""
for candidate in \
  "$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" \
  "$developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
do
  if [[ -f "$candidate" ]]; then TESTING_PLUGIN="$candidate"; break; fi
done
if [[ -z "$TESTING_PLUGIN" ]]; then
  echo "Swift Testing macros plugin not found under $developer" >&2
  exit 1
fi
fi
CACHE_DIR="$ROOT_DIR/.build/test-cache"
mkdir -p "$CACHE_DIR/mindsurf-objs" "$CACHE_DIR/jarvis-objs" "$CACHE_DIR/shim"

t0=$(python3 -c 'import time; print(time.monotonic())')

BIN_CACHE="$CACHE_DIR/bin-path.txt"
if [[ "$SKIP_BUILD" == "0" || ! -f "$BIN_CACHE" ]]; then
  if [[ "$SKIP_BUILD" == "0" ]]; then
    swift build --build-system native "${SDK_ARGS[@]}" --target JarvisCore >/dev/null
  fi
  swift build --build-system native "${SDK_ARGS[@]}" --show-bin-path > "$BIN_CACHE"
fi
BIN="$(cat "$BIN_CACHE")"
WRAPPERS="$ROOT_DIR/.build/checkouts/FluidAudio/Sources"
DEPS_DYLIB="$CACHE_DIR/libJarvisTestDeps.dylib"

# Rebuild cached dylib only when missing, forced, or any dependency .o is newer.
NEED_DEPS="$REBUILD_DEPS"
if [[ ! -f "$DEPS_DYLIB" ]]; then
  NEED_DEPS=1
elif [[ "$NEED_DEPS" == "0" ]]; then
  for dir in "$BIN"/{JarvisCore,FluidAudio,WindowDelta,FastClusterWrapper,MachTaskSelfWrapper}.build; do
    if [[ -d "$dir" ]] && find "$dir" -maxdepth 2 -name '*.o' -newer "$DEPS_DYLIB" -print -quit | grep -q .; then
      NEED_DEPS=1
      break
    fi
  done
fi

if [[ "$NEED_DEPS" == "1" ]]; then
  echo "[fast_test] Building cached libJarvisTestDeps.dylib..." >&2
  DEPS_OBJS=()
  for dir in "$BIN"/{JarvisCore,FluidAudio,WindowDelta,FastClusterWrapper,MachTaskSelfWrapper}.build; do
    [[ -d "$dir" ]] || continue
    for obj in "$dir"/*.o(N); do
      DEPS_OBJS+=("$obj")
    done
  done
  SWIFT_LIB="$(dirname "$(xcrun --find swiftc)")/../lib/swift/macosx"
  clang++ -dynamiclib -arch arm64 -mmacosx-version-min=14.0 \
    -isysroot "$SDK_PATH" \
    -install_name "@rpath/libJarvisTestDeps.dylib" \
    -L"$SWIFT_LIB" -L/usr/lib/swift \
    -Wl,-rpath,"$SWIFT_LIB" -Wl,-rpath,/usr/lib/swift \
    -framework AppKit -framework SwiftUI -framework AVFoundation -framework AudioToolbox \
    -framework Speech -framework CoreML -framework Accelerate -framework Vision \
    -framework ScreenCaptureKit -framework CoreMedia -framework CoreText -framework VideoToolbox \
    -framework ApplicationServices -framework Security -framework QuartzCore -framework Carbon \
    -framework CoreGraphics -framework CoreImage -framework CoreAudio -framework CoreFoundation \
    -framework Foundation -framework Combine -framework Metal -framework NaturalLanguage \
    -framework ServiceManagement -framework UniformTypeIdentifiers \
    -lc++ \
    -Wl,-undefined,dynamic_lookup \
    "${DEPS_OBJS[@]}" \
    -o "$DEPS_DYLIB"
fi

# Helper: generate Swift output-file-map JSON for incremental per-file compilation.
make_ofm() {
  local ofm_path="$1"
  local obj_dir="$2"
  shift 2
  python3 - "$ofm_path" "$obj_dir" "$@" << 'PYEOF'
import json, pathlib, sys
ofm = pathlib.Path(sys.argv[1])
obj_dir = pathlib.Path(sys.argv[2])
obj_dir.mkdir(parents=True, exist_ok=True)
data = {"": {"swift-dependencies": str(obj_dir / "master.swiftdeps")}}
for src in sys.argv[3:]:
    p = pathlib.Path(src)
    stem = p.stem
    data[str(p)] = {
        "object": str(obj_dir / f"{stem}.o"),
        "swift-dependencies": str(obj_dir / f"{stem}.swiftdeps"),
    }
ofm.write_text(json.dumps(data, indent=2) + "\n")
PYEOF
}

FAIL_OVERALL=0

if [[ "$MODE" == "all" || "$MODE" == "mindsurf" ]]; then
  RUNNER_SRC="$CACHE_DIR/MindsurfRunner.swift"
  if [[ ! -f "$RUNNER_SRC" ]]; then
    printf '%s\n' 'import Testing' '@main struct Runner { static func main() async { await Testing.__swiftPMEntryPoint() as Never } }' > "$RUNNER_SRC"
  fi
  MINDSURF_FILES=("$RUNNER_SRC" "$ROOT_DIR"/Tests/MindsurfTests/*.swift(N))
  MINDSURF_OFM="$CACHE_DIR/mindsurf-ofm.json"
  make_ofm "$MINDSURF_OFM" "$CACHE_DIR/mindsurf-objs" "${MINDSURF_FILES[@]}"

  MINDSURF_BIN="$CACHE_DIR/MindsurfChecks"
  swiftc -incremental -emit-object -parse-as-library -swift-version 6 \
    -module-name MindsurfChecks \
    -output-file-map "$MINDSURF_OFM" \
    -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
    -F "$FRAMEWORKS_DIR" \
    -load-plugin-library "$TESTING_PLUGIN" \
    -I "$BIN/Modules" -I "$WRAPPERS/MachTaskSelfWrapper/include" -I "$WRAPPERS/FastClusterWrapper/include" \
    "${MINDSURF_FILES[@]}"

  MINDSURF_OBJS=("$CACHE_DIR"/mindsurf-objs/*.o(N))
  swiftc -swift-version 6 -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
    -F "$FRAMEWORKS_DIR" \
    -Xlinker -rpath -Xlinker "$FRAMEWORKS_DIR" \
    -Xlinker -rpath -Xlinker "$INTEROP_DIR" \
    -Xlinker -rpath -Xlinker "$CACHE_DIR" \
    -L"$CACHE_DIR" -lJarvisTestDeps -lc++ \
    "${MINDSURF_OBJS[@]}" \
    -o "$MINDSURF_BIN"

  if ! "$MINDSURF_BIN" "${FILTER_ARGS[@]}" "${PASSTHROUGH_ARGS[@]}"; then
    FAIL_OVERALL=1
  fi
fi

if [[ "$MODE" == "all" || "$MODE" == "jarvis" ]]; then
  SHIM_SRC="$ROOT_DIR/Tests/CLTXCTestShim/XCTest.swift"
  SHIM_DYLIB="$CACHE_DIR/libXCTest.dylib"
  SHIM_MOD="$CACHE_DIR/shim/XCTest.swiftmodule"
  if [[ ! -f "$SHIM_DYLIB" || ! -f "$SHIM_MOD" || "$SHIM_SRC" -nt "$SHIM_DYLIB" ]]; then
    echo "[fast_test] Building CLT XCTest shim..." >&2
    swiftc -parse-as-library -swift-version 6 \
      -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
      -module-name XCTest \
      -emit-library -emit-module \
      -emit-module-path "$SHIM_MOD" \
      -Xlinker -install_name -Xlinker "@rpath/libXCTest.dylib" \
      "$SHIM_SRC" -o "$SHIM_DYLIB"
  fi

  MANIFEST="$CACHE_DIR/JarvisTestsMain.swift"
  NEED_MANIFEST=0
  if [[ ! -f "$MANIFEST" || "$ROOT_DIR/scripts/gen_xctest_manifest.py" -nt "$MANIFEST" ]]; then
    NEED_MANIFEST=1
  elif find "$ROOT_DIR/Tests/JarvisTests" -maxdepth 1 -name '*.swift' -newer "$MANIFEST" -print -quit | grep -q .; then
    NEED_MANIFEST=1
  fi
  if [[ "$NEED_MANIFEST" == "1" ]]; then
    python3 "$ROOT_DIR/scripts/gen_xctest_manifest.py" "$ROOT_DIR/Tests/JarvisTests" "$MANIFEST"
  fi

  JARVIS_FILES=("$MANIFEST" "$ROOT_DIR"/Tests/JarvisTests/*.swift(N))
  JARVIS_OFM="$CACHE_DIR/jarvis-ofm.json"
  make_ofm "$JARVIS_OFM" "$CACHE_DIR/jarvis-objs" "${JARVIS_FILES[@]}"

  JARVIS_BIN="$CACHE_DIR/JarvisChecks"
  swiftc -incremental -emit-object -parse-as-library -swift-version 6 \
    -module-name JarvisChecks \
    -output-file-map "$JARVIS_OFM" \
    -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
    -I "$CACHE_DIR/shim" \
    -I "$BIN/Modules" -I "$WRAPPERS/MachTaskSelfWrapper/include" -I "$WRAPPERS/FastClusterWrapper/include" \
    "${JARVIS_FILES[@]}"

  JARVIS_OBJS=("$CACHE_DIR"/jarvis-objs/*.o(N))
  swiftc -swift-version 6 -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
    -Xlinker -rpath -Xlinker "$CACHE_DIR" \
    -L"$CACHE_DIR" -lJarvisTestDeps -lXCTest -lc++ \
    "${JARVIS_OBJS[@]}" \
    -o "$JARVIS_BIN"

  if ! "$JARVIS_BIN" "${FILTER_ARGS[@]}" "${PASSTHROUGH_ARGS[@]}"; then
    FAIL_OVERALL=1
  fi
fi

t1=$(python3 -c 'import time; print(time.monotonic())')
python3 - "$t0" "$t1" "$FAIL_OVERALL" << 'PYEOF'
import sys
dt = float(sys.argv[2]) - float(sys.argv[1])
ok = sys.argv[3] == "0"
print(f"[fast_test] {'PASS' if ok else 'FAIL'} in {dt:.2f}s", flush=True)
PYEOF

exit "$FAIL_OVERALL"
