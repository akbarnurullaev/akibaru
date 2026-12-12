#!/usr/bin/env bash
set -euo pipefail

# Packages AkibaruHost as a signed native macOS .app bundle in /Applications/AkibaruHost.app
# so macOS TCC preserves Screen Recording & Accessibility permissions across rebuilds
# and SMAppService Launch at Login works out of the box.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACHOST_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="AkibaruHost"
BUNDLE_ID="com.akibaru.host"
APP_DEST="${APP_DEST:-/Applications/${APP_NAME}.app}"

echo "==> Building ${APP_NAME} (release)..."
cd "${MACHOST_DIR}"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Packaging ${APP_DEST}..."
rm -rf "${APP_DEST}"
mkdir -p "${APP_DEST}/Contents/MacOS" "${APP_DEST}/Contents/Resources"
cp "${BIN_PATH}" "${APP_DEST}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_DEST}/Contents/MacOS/${APP_NAME}"

cat > "${APP_DEST}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Automatically pick the first "Apple Development" code signing identity from Keychain
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}' || true)"

if [[ -n "${IDENTITY}" ]]; then
  echo "==> Signing ${APP_DEST} with '${IDENTITY}'..."
  codesign --force --deep --sign "${IDENTITY}" --options runtime "${APP_DEST}"
else
  echo "==> No 'Apple Development' signing identity found; falling back to ad-hoc signing (-)."
  codesign --force --deep --sign - "${APP_DEST}"
fi

echo "==> Done! Launch with:"
echo "    open \"${APP_DEST}\""
