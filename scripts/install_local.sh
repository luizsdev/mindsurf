#!/bin/zsh
# Run after a release build. Keep the original build and the previous installation.
set -euo pipefail
cd "${0:A:h:h}"
source_app="${1:?Pass the build path, e.g. build/0.1.5-34/Mindsurf.app}"
dest="$HOME/Applications/Mindsurf.app"
[[ -d "$source_app" && ! -L "$dest" && "$source_app" != "$dest" ]]
bundle_id() { /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist"; }
[[ "$(bundle_id "$source_app")" == app.mindsurf.mac ]]
codesign --verify --strict --deep "$source_app"
identity=$(openssl x509 -in "$HOME/mindsurf-signing/mindsurf-signing-cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)
[[ ${#identity} == 40 ]]
requirement="identifier \"app.mindsurf.mac\" and certificate leaf = H\"$identity\""
mkdir -p "$HOME/Applications"
work=$(mktemp -d "$HOME/Applications/.mindsurf.XXXXXX")
stage="$work/Mindsurf.app"
ditto "$source_app" "$stage"
for helper in "$stage"/Contents/Helpers/darian-*(N); do
  codesign --force --options runtime --sign "$identity" "$helper"
done
codesign --force --options runtime --sign "$identity" --entitlements Resources/Jarvis.entitlements --requirements "=designated => $requirement" "$stage"
verify_app() { codesign --verify --strict --deep -R="$requirement" "$1"; }
verify_app "$stage"
if [[ -e "$dest" ]]; then
  [[ "$(bundle_id "$dest")" == app.mindsurf.mac ]]
  verify_app "$dest"
  running=$(ps -ax -o comm=)
  if grep -Fxq "$dest/Contents/MacOS/Mindsurf" <<< "$running"; then
    echo "Quit the installed Mindsurf before updating. Verified copy at $stage" >&2
    exit 1
  fi
  backup="$HOME/Library/Application Support/Mindsurf/Previous builds"
  mkdir -p "$backup"
  old="$(mktemp -d "$backup/$(date +%Y%m%d-%H%M%S).XXXXXX")/Mindsurf.app"
  mv "$dest" "$old"
  echo "Backup: $old"
fi
if ! mv "$stage" "$dest"; then
  if [[ -n "${old:-}" && ! -e "$dest" ]]; then mv "$old" "$dest"; fi
  exit 1
fi
rmdir "$work"
verify_app "$dest"
echo "Verified $dest"
