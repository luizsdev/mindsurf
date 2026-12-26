#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Mindsurf"
SWIFT_EXEC_NAME="Mindsurf"
OUTPUT_DIR="${MINDSURF_OUTPUT_DIR:-$ROOT_DIR/build/0.3.1}"
mkdir -p "$OUTPUT_DIR"
APP_DIR="$OUTPUT_DIR/$APP_NAME.app"
if [[ -e "$APP_DIR" ]]; then
  OUTPUT_DIR="$(mktemp -d "$OUTPUT_DIR/build.XXXXXX")"
  APP_DIR="$OUTPUT_DIR/$APP_NAME.app"
fi
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
ENTITLEMENTS_PATH="${ROOT_DIR}/Resources/Jarvis.entitlements"

RAW_VERSION="${1:-${MINDSURF_VERSION:-}}"
if [[ -z "${RAW_VERSION}" && "${GITHUB_REF_NAME:-}" == v[0-9]* ]]; then
  RAW_VERSION="${GITHUB_REF_NAME#v}"
fi
BUNDLE_SHORT_VERSION="${RAW_VERSION#v}"
BUNDLE_SHORT_VERSION="${BUNDLE_SHORT_VERSION:-0.3.1}"
BUNDLE_VERSION="${2:-${MINDSURF_BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-8}}}"

echo "Building ${APP_NAME} ${BUNDLE_SHORT_VERSION} (${BUNDLE_VERSION}) (release, Apple Silicon)..."
cd "${ROOT_DIR}"
BUILD_SCRATCH="${MINDSURF_BUILD_PATH:-${JARVIS_BUILD_PATH:-${ROOT_DIR}/.build}}"
SWIFT_EXTRA_ARGS=()
if [[ "${JARVIS_DISABLE_SPM_SANDBOX:-0}" == "1" ]]; then
  SPM_CACHE="${BUILD_SCRATCH}/spm-cache"
  mkdir -p "${SPM_CACHE}"
  chmod 700 "${SPM_CACHE}"
  SWIFT_EXTRA_ARGS+=(--disable-sandbox --cache-path "${SPM_CACHE}")
fi
./scripts/swiftpm.sh build -c release --scratch-path "${BUILD_SCRATCH}" "${SWIFT_EXTRA_ARGS[@]}"

BIN_PATH="$(./scripts/swiftpm.sh build -c release --scratch-path "$BUILD_SCRATCH" --show-bin-path)/$SWIFT_EXEC_NAME"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

mkdir -p "${MACOS_DIR}" "${CONTENTS_DIR}/Resources"
cp "$ROOT_DIR/Resources/Brand/Porcelain.png" "$CONTENTS_DIR/Resources/"
cp "$ROOT_DIR/Resources/Brand/CloudEtching.png" "$CONTENTS_DIR/Resources/"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Copy macOS AppIcon.icns so Jarvis has a crisp native icon in Accessibility, Dock & Finder
cp "$ROOT_DIR/Resources/Brand/Porcelain.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"

# Bundle third-party license notices (MIT, Apache 2.0, BSD-2-Clause)
if [[ -d "${ROOT_DIR}/Resources/LICENSES" ]]; then
  mkdir -p "${CONTENTS_DIR}/Resources/LICENSES"
  cp -R "${ROOT_DIR}/Resources/LICENSES/." "${CONTENTS_DIR}/Resources/LICENSES/"
fi

cp LICENSE "$CONTENTS_DIR/Resources/LICENSES/Benson-MIT.txt"
cp Notices/*.txt "$CONTENTS_DIR/Resources/LICENSES/"

# Bundle WindowDelta MIT & Blood kernel license notices + optional macOS 15+ Blood kernel dylib.
# On macOS 14 (or when absent), WindowDelta automatically falls back to native Swift SIMD.
WD_CHECKOUT="${BUILD_SCRATCH}/checkouts/WindowDelta"
if [[ -d "${WD_CHECKOUT}" ]]; then
  if [[ -f "${WD_CHECKOUT}/LICENSE" ]]; then
    cp "${WD_CHECKOUT}/LICENSE" "$CONTENTS_DIR/Resources/LICENSES/WindowDelta-MIT.txt"
  fi
  if [[ -d "${WD_CHECKOUT}/Vendor/Blood" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/LICENSES/WindowDelta-Blood"
    cp -R "${WD_CHECKOUT}/Vendor/Blood/." "$CONTENTS_DIR/Resources/LICENSES/WindowDelta-Blood/"
  fi
fi

# Bundle zero-Python native Earlybird-29M weights & tokenizer (~17.6 MB, MIT) if staged
if [[ -f "${ROOT_DIR}/Resources/Earlybird/earlybird.safetensors" ]]; then
  mkdir -p "${CONTENTS_DIR}/Resources/Earlybird"
  cp "${ROOT_DIR}/Resources/Earlybird/earlybird.safetensors" "${CONTENTS_DIR}/Resources/Earlybird/"
  cp "${ROOT_DIR}/Resources/Earlybird/config.json" "${CONTENTS_DIR}/Resources/Earlybird/"
  cp "${ROOT_DIR}/Resources/Earlybird/tokenizer.json" "${CONTENTS_DIR}/Resources/Earlybird/"
fi

# Bundle the shared voice data (control words, wake and endpoint constants, golden vectors).
# The app falls back to its built-in copy if these are missing, so this never blocks a build.
if [[ -d "${ROOT_DIR}/Resources/Shared" ]]; then
  mkdir -p "${CONTENTS_DIR}/Resources/Shared"
  cp "${ROOT_DIR}/Resources/Shared/"*.json "${CONTENTS_DIR}/Resources/Shared/"
fi

# Bundle standalone zero-Python Darian voice binaries (pico / nano / clear) if staged inside repo Resources/Darian
HELPERS_DIR="${CONTENTS_DIR}/Helpers"
mkdir -p "${HELPERS_DIR}"
for tier in pico nano clear; do
  if [[ -x "${ROOT_DIR}/Resources/Darian/darian-${tier}" ]]; then
    cp "${ROOT_DIR}/Resources/Darian/darian-${tier}" "${HELPERS_DIR}/darian-${tier}"
    chmod +x "${HELPERS_DIR}/darian-${tier}"
  fi
done

cat > "${CONTENTS_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Mindsurf</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>app.mindsurf.mac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Mindsurf</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${BUNDLE_SHORT_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUNDLE_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Mindsurf uses the microphone for Live, push-to-talk and optional Voice ID setup.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Mindsurf uses on-device speech recognition for voice command transcription.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Mindsurf uses AppleScript to control macOS apps and reuse browser tabs quickly without clicking.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Mindsurf captures screen frames only when needed to see visual UIs and perform on-device OCR.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Mindsurf optionally listens to laptop speaker output only to cancel media echo from your microphone.</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="${MINDSURF_SIGN_IDENTITY:-${JARVIS_SIGN_IDENTITY:-}}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
  DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Developer ID Application:" | sed -E 's/.*"([^"]+)".*/\1/' || true)"
  if [[ -n "${DEV_ID}" ]]; then
    SIGN_IDENTITY="${DEV_ID}"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -q "Mindsurf Local Dev"; then
    SIGN_IDENTITY="Mindsurf Local Dev"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -q "Jarvis Local Dev"; then
    SIGN_IDENTITY="Jarvis Local Dev"
  else
    SIGN_IDENTITY="-"
  fi
fi

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "Signing with identity: - (ad-hoc, Hardened Runtime)"
  SIGN_ARGS=(--force --options runtime --sign "-")
  HELPER_SIGN_ARGS=(--force --options runtime --sign "-")
else
  echo "Signing with identity: ${SIGN_IDENTITY} (Hardened Runtime)"
  SIGN_ARGS=(--force --options runtime --sign "${SIGN_IDENTITY}")
  HELPER_SIGN_ARGS=(--force --options runtime --sign "${SIGN_IDENTITY}")
  if [[ "${SIGN_IDENTITY}" == "Developer ID Application:"* ]]; then
    SIGN_ARGS+=(--timestamp)
    HELPER_SIGN_ARGS+=(--timestamp)
  fi
fi
if [[ -f "${ENTITLEMENTS_PATH}" ]]; then
  SIGN_ARGS+=(--entitlements "${ENTITLEMENTS_PATH}")
fi

# Sign nested helper binaries FIRST (required for Hardened Runtime & Gatekeeper verification)
for helper in "${HELPERS_DIR}"/darian-*(N); do
  codesign "${HELPER_SIGN_ARGS[@]}" "${helper}"
done

# Embed & sign WindowDelta's optional macOS 15+ Blood SIMD kernel dylib into Contents/Frameworks/
# before signing the outer bundle (preserving Hardened Runtime & Library Validation).
WD_KERNEL="${BUILD_SCRATCH}/checkouts/WindowDelta/Sources/Resources/libWindowDeltaKernel.dylib"
if [[ -f "${WD_KERNEL}" ]]; then
  mkdir -p "${CONTENTS_DIR}/Frameworks"
  cp "${WD_KERNEL}" "${CONTENTS_DIR}/Frameworks/libWindowDeltaKernel.dylib"
  codesign "${HELPER_SIGN_ARGS[@]}" "${CONTENTS_DIR}/Frameworks/libWindowDeltaKernel.dylib"
fi

# Experimental: llama.cpp's server for the local Holo vision model. The model itself stays in
# ~/Library/Application Support/Mindsurf/Holo. MINDSURF_LLAMA_DIR is an unpacked llama.cpp release.
if [[ "${MINDSURF_HOLO:-0}" == 1 ]]; then
  llama="${MINDSURF_LLAMA_DIR:-${ROOT_DIR}/build/swooplet-lab/llama-b13368}"
  mkdir -p "$HELPERS_DIR/Holo"
  for f in llama-server libllama-server-impl.dylib lib{llama-common,llama,mtmd,ggml,ggml-base,ggml-cpu,ggml-metal,ggml-blas,ggml-rpc}.1.dylib; do
    cp -L "$llama/$f" "$HELPERS_DIR/Holo/$f"
    codesign --force --sign "$SIGN_IDENTITY" "$HELPERS_DIR/Holo/$f"
  done
  cp "$llama/LICENSE" "${CONTENTS_DIR}/Resources/llama.cpp-LICENSE.txt"
fi

# A self-signed certificate has no Apple team ID, so the Keychain would ask again after every build.
# The key helper stays byte-identical between builds and keeps its approval.
if [[ "${SIGN_IDENTITY}" != "-" && "${SIGN_IDENTITY}" != "Developer ID Application:"* ]]; then
  KEY_HELPER="$("${ROOT_DIR}/scripts/key_helper.sh" "${SIGN_IDENTITY}")"
  mkdir -p "${CONTENTS_DIR}/XPCServices"
  ditto "${KEY_HELPER}" "${CONTENTS_DIR}/XPCServices/MindsurfKeys.xpc"
fi

codesign "${SIGN_ARGS[@]}" "${APP_DIR}"

# Verify the seal. A self-signed release certificate (scripts/make_signing_cert.sh) can be reported
# as "not trusted" on a machine that has never seen it, even though the signature is intact and the
# designated requirement is stable. Only that one finding is tolerated, and only when the caller
# asks for it (the release workflow does, after probing the certificate).
VERIFY_LOG="$(mktemp "${TMPDIR:-/tmp}/mindsurf-verify.XXXXXX")"
if ! codesign --verify --strict --deep "${APP_DIR}" > "${VERIFY_LOG}" 2>&1; then
  if [[ "${MINDSURF_ALLOW_UNTRUSTED_SIGNER:-0}" == "1" && "${SIGN_IDENTITY}" != "-" ]] \
     && grep -q "CSSMERR_TP_NOT_TRUSTED" "${VERIFY_LOG}"; then
    echo "warning: signature is intact, but the signing certificate is not trusted on this machine."
  else
    cat "${VERIFY_LOG}" >&2
    rm -f "${VERIFY_LOG}"
    echo "Signature verification failed for ${APP_DIR}" >&2
    exit 1
  fi
fi
rm -f "${VERIFY_LOG}"

echo "Built & verified: ${APP_DIR}"
ls -lh "${MACOS_DIR}/${APP_NAME}"
