#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

if [ -n "${DEVELOPER_DIR:-}" ] && [ -d "${DEVELOPER_DIR}" ]; then
    DEV_DIR="${DEVELOPER_DIR}"
elif [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    DEV_DIR="/Applications/Xcode.app/Contents/Developer"
elif [ -d "$HOME/Desktop/Xcode.app/Contents/Developer" ]; then
    DEV_DIR="$HOME/Desktop/Xcode.app/Contents/Developer"
elif XCODE_PATH="$(xcode-select -p 2>/dev/null)" && [ -d "$XCODE_PATH" ]; then
    DEV_DIR="$XCODE_PATH"
else
    echo "Error: Xcode.app Developer directory not found. Set DEVELOPER_DIR and retry."
    exit 1
fi

echo "==> Regenerating icon and Xcode project..."
python3 scripts/gen_appicon.py
python3 scripts/gen_xcodeproj.py

echo "==> Building LiveTake (Release) with $DEV_DIR..."
rm -rf build/DerivedData build/Payload build/LiveTake.ipa
mkdir -p build

DEVELOPER_DIR="$DEV_DIR" xcrun xcodebuild \
    -project LiveTake.xcodeproj \
    -scheme LiveTake \
    -configuration Release \
    -derivedDataPath build/DerivedData \
    -destination 'generic/platform=iOS' \
    clean build \
    CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="" CODE_SIGNING_ALLOWED="NO"

APP_PATH="$(find build/DerivedData/Build/Products -name "LiveTake.app" -type d | head -n 1)"
if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
    echo "Error: LiveTake.app not found in DerivedData"
    exit 1
fi

echo "==> Packaging IPA..."
mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/LiveTake.app

cd build
zip -qr "LiveTake.ipa" Payload
rm -rf Payload

echo "==> Done! IPA generated at: $ROOT/build/LiveTake.ipa"
ls -lh "$ROOT/build/LiveTake.ipa"
