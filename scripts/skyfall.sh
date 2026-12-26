#!/bin/zsh
set -eu
umask 077
if (( $# >= 2 )); then
  set -- "${1:A}" "${@:2}"
elif (( $# != 0 )); then
  echo "Usage: $0 [image.png 'Save button' ...]" >&2
  exit 2
fi
cd "${0:A:h:h}"
codesign --verify --deep --strict /Applications/Skyfall.app
./scripts/swiftpm.sh build --product MindsurfSkyfall --disable-automatic-resolution >&2
log="$(mktemp /tmp/mindsurf-skyfall.XXXXXXXX)"
trap 'rm -f -- "$log"' EXIT
if ! .build/debug/MindsurfSkyfall "$@" 2>"$log"; then
  tail -12 "$log" >&2
  exit 1
fi
