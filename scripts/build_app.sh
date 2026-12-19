#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="GG日程"
EXECUTABLE_NAME="GGScheduler"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"

cd "${ROOT_DIR}"

echo "==> Building release binary..."
if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" && ! -d "/Applications/Xcode.app" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-/tmp/swift-cache}"
mkdir -p "${CLANG_MODULE_CACHE_PATH}" "${SWIFTPM_MODULECACHE_OVERRIDE}"

SCRATCH_DIR="${SCRATCH_DIR:-/tmp/gg-scheduler-release-build}"
swift build -c release --disable-sandbox --scratch-path "${SCRATCH_DIR}"

BIN_PATH="$(swift build -c release --disable-sandbox --scratch-path "${SCRATCH_DIR}" --show-bin-path)/${EXECUTABLE_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Error: binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
if [[ ! -f "${ROOT_DIR}/Resources/AppIcon.icns" && -f "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" ]]; then
  mkdir -p "${ROOT_DIR}/Resources"
  cp "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" "${ROOT_DIR}/Resources/AppIcon.icns"
fi
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ggscheduler.timetable</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "${APP_BUNDLE}" 2>/dev/null || true

echo "==> Done! App bundle created at: ${APP_BUNDLE}"
