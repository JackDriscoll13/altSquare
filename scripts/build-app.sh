#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="AltSquare"
BUNDLE_ID="com.altsquare.app"
BUILD_CONFIG="${1:-debug}"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"

# If a local self-signed cert named "AltSquare Dev" exists in Keychain, use it automatically
# so macOS preserves Accessibility & Screen Recording permissions across rebuilds.
if [[ -n "${ALT_SQUARE_SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="${ALT_SQUARE_SIGN_IDENTITY}"
elif security find-identity -p codesigning 2>/dev/null | grep -q '"AltSquare Dev"'; then
    # No `-v`: a self-signed cert is listed as "not trusted" yet still signs fine, and macOS
    # privacy grants only need the same certificate on every build, not a trusted one.
    SIGN_IDENTITY="AltSquare Dev"
else
    SIGN_IDENTITY="-"
fi

cd "${ROOT_DIR}"

echo "Building ${APP_NAME} (${BUILD_CONFIG})..."
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
    # shellcheck disable=SC2086
    swift build -c "${BUILD_CONFIG}" ${SWIFT_BUILD_FLAGS}
    # shellcheck disable=SC2086
    BIN_PATH="$(swift build -c "${BUILD_CONFIG}" ${SWIFT_BUILD_FLAGS} --show-bin-path)/${APP_NAME}"
else
    swift build -c "${BUILD_CONFIG}"
    BIN_PATH="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)/${APP_NAME}"
fi

BIN_PATH="${BIN_PATH}"

# Always quit any running AltSquare cleanly before replacing the .app bundle on disk,
# so a live CGEventTap binary is never overwritten underneath macOS.
if pgrep -x "${APP_NAME}" >/dev/null 2>&1; then
    echo "Stopping running ${APP_NAME}..."
    pkill -x "${APP_NAME}" || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x "${APP_NAME}" >/dev/null 2>&1 || break
        sleep 0.1
    done
    if pgrep -x "${APP_NAME}" >/dev/null 2>&1; then
        pkill -9 -x "${APP_NAME}" || true
        sleep 0.1
    fi
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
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
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
EOF

echo "Signing ${APP_BUNDLE} with identity '${SIGN_IDENTITY}'..."
codesign --force --sign "${SIGN_IDENTITY}" --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"

echo "Built: ${APP_BUNDLE}"
echo "Run with: open \"${APP_BUNDLE}\""
echo "Or run attached to terminal logs: \"${APP_BUNDLE}/Contents/MacOS/${APP_NAME}\""
