#!/bin/zsh
# Runs the app's real KeychainStore, optimized and signed, against a test copy of the key helper.
# Uses a dummy key under its own service name and removes it. Never touches the user's keys.
set -euo pipefail
cd "${0:A:h:h}"
identity="${1:-Mindsurf Local Dev}"
helper="$(./scripts/key_helper.sh "$identity" app.mindsurf.kctest.keys -D KEY_HELPER_TEST)"
dir="$(mktemp -d "${TMPDIR:-/tmp}/mindsurf-keys.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
[[ -d "$(xcode-select -p)/SDKs/MacOSX26.sdk" ]] && sdk="$(xcode-select -p)/SDKs/MacOSX26.sdk"
sed 's/"app.mindsurf.mac.byok"/"app.mindsurf.kctest.byok"/' Sources/Jarvis/Security/KeychainStore.swift > "$dir/KeychainStore.swift"
grep -q '"app.mindsurf.kctest.byok"' "$dir/KeychainStore.swift"
! grep -q '"app.mindsurf.mac.byok"' "$dir/KeychainStore.swift"
mkdir "$dir/first" "$dir/next"
echo 'precondition(KeychainStore.save("dummy", for: .groq) && KeychainStore.load(.groq) == "dummy")' > "$dir/first/main.swift"
echo 'precondition(KeychainStore.load(.groq) == "dummy" && KeychainStore.delete(.groq) && !KeychainStore.exists(.groq))' > "$dir/next/main.swift"
for build in first next; do
  app="$dir/$build.app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/XPCServices"
  swiftc -O -wmo -swift-version 6 -suppress-warnings -sdk "$sdk" -target arm64-apple-macosx14.0 \
    "$dir/KeychainStore.swift" "$dir/$build/main.swift" -o "$app/Contents/MacOS/$build"
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>%s</string><key>CFBundleIdentifier</key><string>app.mindsurf.kctest</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' "$build" > "$app/Contents/Info.plist"
  ditto "$helper" "$app/Contents/XPCServices/MindsurfKeys.xpc"
  codesign --force --options runtime --sign "$identity" "$app" 2>/dev/null
done
"$dir/first.app/Contents/MacOS/first"
"$dir/next.app/Contents/MacOS/next"
echo "Key helper OK: a second build read the key saved by the first."
