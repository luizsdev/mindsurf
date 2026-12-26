#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT_DIR/.local/testhost"
APP_DIR="$OUT_DIR/MindsurfTestHost.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

developer="$(xcode-select -p)"
SDK_PATH=""
if [[ "$developer" == */CommandLineTools && -d "$developer/SDKs/MacOSX26.sdk" ]]; then
  SDK_PATH="$developer/SDKs/MacOSX26.sdk"
else
  SDK_PATH="$(xcrun --show-sdk-path)"
fi

SIGN_IDENTITY="${MINDSURF_SIGN_IDENTITY:-Mindsurf Local Dev}"
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY"; then
  echo "Warning: identity '$SIGN_IDENTITY' not found; falling back to ad-hoc (-)." >&2
  SIGN_IDENTITY="-"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS"

swiftc -O -swift-version 6 -sdk "$SDK_PATH" -target arm64-apple-macosx14.0 \
  "$ROOT_DIR/Helpers/MindsurfTestHost/main.swift" \
  -o "$MACOS/MindsurfTestHost"

cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>app.mindsurf.testhost</string>
  <key>CFBundleName</key>
  <string>MindsurfTestHost</string>
  <key>CFBundleExecutable</key>
  <string>MindsurfTestHost</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.3.1</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSUIElement</key>
  <true/>
  <key>MindsurfAllowBuildRoot</key>
  <string>${ROOT_DIR}/build</string>
</dict>
</plist>
EOF

SIGN_ARGS=(--force --options runtime --sign "$SIGN_IDENTITY")
if [[ -f "$ROOT_DIR/Resources/Jarvis.entitlements" ]]; then
  SIGN_ARGS+=(--entitlements "$ROOT_DIR/Resources/Jarvis.entitlements")
fi
codesign "${SIGN_ARGS[@]}" "$APP_DIR"
codesign --verify --strict --deep "$APP_DIR"
echo "Built & verified: $APP_DIR"
