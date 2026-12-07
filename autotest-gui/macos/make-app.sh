#!/usr/bin/env bash
# Packages the macOS build into "HomeScreen AutoTest.app" inside a .dmg (drag the app onto Applications).
# Runs on a Mac (GitHub Actions macos runner): needs codesign, hdiutil.
# Usage: make-app.sh <binary (universal or one arch)> <version> <output folder>
set -euo pipefail
BIN=$1; VERSION=$2; OUT=$3
HERE=$(cd "$(dirname "$0")" && pwd)
NAME="HomeScreen AutoTest"
APP="$OUT/$NAME.app"

rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/autotest-gui"; chmod +x "$APP/Contents/MacOS/autotest-gui"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>autotest-gui</string>
  <key>CFBundleIdentifier</key><string>local.homescreen.autotest-gui</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
# ad-hoc signature: required to run on Apple Silicon; not a Developer ID, so Gatekeeper asks once (see the .txt)
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$HERE/HUONG-DAN-CAI-DAT.txt" "$STAGE/"
DMG="$OUT/HomeScreen-AutoTest-macOS-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
echo "$DMG"
