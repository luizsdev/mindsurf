#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_EXEC="$ROOT_DIR/.local/testhost/MindsurfTestHost.app/Contents/MacOS/MindsurfTestHost"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$PLIST_DIR/app.mindsurf.testhost.plist"

if [[ ! -x "$APP_EXEC" ]]; then
  "$ROOT_DIR/scripts/build_testhost.sh"
fi

mkdir -p "$PLIST_DIR"
cat > "$PLIST_PATH" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>app.mindsurf.testhost</string>
  <key>ProgramArguments</key>
  <array>
    <string>${APP_EXEC}</string>
  </array>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>KeepAlive</key>
  <true/>
  <key>RunAtLoad</key>
  <false/>
  <key>StandardOutPath</key>
  <string>${HOME}/Library/Logs/MindsurfTestHost.log</string>
  <key>StandardErrorPath</key>
  <string>${HOME}/Library/Logs/MindsurfTestHost.err.log</string>
</dict>
</plist>
EOF

cat << EOF
Wrote LaunchAgent plist: $PLIST_PATH

One-time manual activation (does not run automatically):
  launchctl bootstrap gui/$(id -u) "$PLIST_PATH"
  launchctl kickstart -k gui/$(id -u)/app.mindsurf.testhost

Then grant Accessibility & Screen Recording once to:
  $ROOT_DIR/.local/testhost/MindsurfTestHost.app
EOF
