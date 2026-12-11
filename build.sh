#!/bin/bash
# Builds "Mr Bean Reminders.app" and packs it into a .dmg in ./dist
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Mr Bean Reminders"
EXEC_NAME="MrBeanReminders"
BUNDLE_ID="com.sandeep.mrbeanreminders"
VERSION="1.0.0"
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "==> Compiling release build (arm64 + x86_64)"
swift build -c release
ARM_BIN="$(swift build -c release --show-bin-path)/$EXEC_NAME"
INTEL_BIN=""
if swift build -c release --triple x86_64-apple-macosx13.0 >/dev/null 2>&1; then
  INTEL_BIN="$(swift build -c release --triple x86_64-apple-macosx13.0 --show-bin-path)/$EXEC_NAME"
fi

BIN_DIR="$(swift build -c release --show-bin-path)"
RES_BUNDLE="$BIN_DIR/MrBeanReminders_MrBeanReminders.bundle"

echo "==> Building app bundle"
rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ -n "$INTEL_BIN" ] && [ -f "$INTEL_BIN" ]; then
  lipo -create "$ARM_BIN" "$INTEL_BIN" -output "$APP/Contents/MacOS/$EXEC_NAME"
else
  cp "$BIN_DIR/$EXEC_NAME" "$APP/Contents/MacOS/$EXEC_NAME"
fi
if [ -d "$RES_BUNDLE" ]; then
  cp -R "$RES_BUNDLE" "$APP/Contents/Resources/"
fi
# Also put the picture next to the app resources, so it is always found.
cp "Sources/MrBeanReminders/Resources/mrbean.jpg" "$APP/Contents/Resources/mrbean.jpg"

echo "==> Building app icon"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
SRC_ICON="${ICON_SOURCE:-/tmp/appicon.jpg}"
if [ -f "$SRC_ICON" ]; then
  for size in 16 32 64 128 256 512 1024; do
    sips -s format png -z "$size" "$size" "$SRC_ICON" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  done
  # Retina variants
  sips -s format png -z 32 32 "$SRC_ICON" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
  sips -s format png -z 64 64 "$SRC_ICON" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
  sips -s format png -z 256 256 "$SRC_ICON" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
  sips -s format png -z 512 512 "$SRC_ICON" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
  sips -s format png -z 1024 1024 "$SRC_ICON" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$(dirname "$ICONSET")"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>Mr Bean Reminders</string>
</dict>
</plist>
PLIST

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "warning: ad-hoc signing failed"

echo "==> Creating DMG"
STAGE="$(mktemp -d)/stage"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DIST/MrBeanReminders.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DIST/MrBeanReminders.dmg" >/dev/null
rm -rf "$(dirname "$STAGE")"

echo "==> Done"
ls -lh "$DIST/MrBeanReminders.dmg"
