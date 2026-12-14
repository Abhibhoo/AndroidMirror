#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_TEMPLATE="$ROOT_DIR/AndroidMirror.app"
ENTITLEMENTS="$ROOT_DIR/AndroidMirror.entitlements"
DIST_DIR="$ROOT_DIR/dist"
DMG_ROOT="$DIST_DIR/dmg-root"
APP_NAME="Android Mirror.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_TEMPLATE/Contents/Info.plist")
DMG_PATH="$DIST_DIR/Android-Mirror-${VERSION}-universal.dmg"
SIGN_IDENTITY="${SIGN_IDENTITY:-Apple Development: abhi9865143666@icloud.com (JGSDKMZ4LD)}"

echo "Building Universal (arm64 + x86_64) release binary..."
swift build -c release --arch arm64 --arch x86_64 --package-path "$ROOT_DIR"
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path --package-path "$ROOT_DIR")"

rm -rf "$DMG_ROOT" "$DMG_PATH"
mkdir -p "$DMG_ROOT"
cp -R "$APP_TEMPLATE" "$DMG_ROOT/$APP_NAME"
cp "$BIN_DIR/AndroidMirror" "$DMG_ROOT/$APP_NAME/Contents/MacOS/AndroidMirror"
ln -s /Applications "$DMG_ROOT/Applications"

echo "Architectures in universal binary:"
lipo -info "$DMG_ROOT/$APP_NAME/Contents/MacOS/AndroidMirror"

echo "Signing $APP_NAME with $SIGN_IDENTITY..."
codesign --force --deep --options runtime \
  --sign "$SIGN_IDENTITY" \
  --entitlements "$ENTITLEMENTS" \
  "$DMG_ROOT/$APP_NAME"
codesign -vvv "$DMG_ROOT/$APP_NAME"

echo "Creating $DMG_PATH..."
hdiutil create \
  -volname "Android Mirror" \
  -srcfolder "$DMG_ROOT" \
  -ov -format UDZO \
  "$DMG_PATH"

hdiutil verify "$DMG_PATH"
echo "Done: $DMG_PATH"
