#!/bin/zsh
# Prints the path of the signed key helper, building it only when its source or the certificate changed.
# Its Keychain approval is tied to these exact bytes, so keep .local/key-helper between builds.
set -euo pipefail
cd "${0:A:h:h}"
identity="$1"; id="${2:-app.mindsurf.mac.keys}"; flags=("${@:3}")
leaf="$(security find-certificate -c "$identity" -Z | awk '/SHA-1/{print $NF; exit}')"
key="$( { cat Helpers/MindsurfKeys/main.swift; echo "$leaf $id ${flags[*]}"; } | shasum -a 256 | cut -c1-16)"
out="$PWD/.local/key-helper/$key/MindsurfKeys.xpc"
if ! codesign --verify --strict "$out" 2>/dev/null; then
  mkdir -p "$PWD/.local/key-helper"
  work="$(mktemp -d "$PWD/.local/key-helper/tmp.XXXXXX")"
  app="$work/MindsurfKeys.xpc"
  mkdir -p "$app/Contents/MacOS"
  sdk="$(xcrun --sdk macosx --show-sdk-path)"
  [[ -d "$(xcode-select -p)/SDKs/MacOSX26.sdk" ]] && sdk="$(xcode-select -p)/SDKs/MacOSX26.sdk"
  swiftc -O -swift-version 5 -sdk "$sdk" -target arm64-apple-macosx14.0 "${flags[@]}" \
    Helpers/MindsurfKeys/main.swift -o "$app/Contents/MacOS/MindsurfKeys" >&2
  cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>MindsurfKeys</string>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleName</key><string>Mindsurf Keys</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>XPCService</key><dict>
    <key>ServiceType</key><string>Application</string>
    <key>JoinExistingSession</key><true/>
  </dict>
</dict></plist>
EOF
  codesign --force --options runtime --sign "$identity" "$app" >&2
  mkdir -p "${out:h}"
  [[ -e "$out" ]] && mv "$out" "$work/old.xpc"
  mv "$app" "$out"
  rmdir "$work" 2>/dev/null || true
fi
echo "$out"
