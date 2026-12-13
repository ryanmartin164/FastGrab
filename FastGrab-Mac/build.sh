#!/bin/bash
# Builds build/FastGrab.app and a zip to share. Pass --install to also copy the app to
# /Applications and relaunch it.
set -euo pipefail
cd "$(dirname "$0")"

# Both chip types, so the shared copy also runs on Intel Macs.
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -v -e "search path" -e "x86_64 architecture is deprecated" || true

if [ ! -f Resources/AppIcon.icns ]; then
  TMP="$(mktemp -d)"
  swift scripts/make-icon.swift "$TMP/AppIcon.iconset"
  iconutil -c icns "$TMP/AppIcon.iconset" -o Resources/AppIcon.icns
  rm -rf "$TMP"
fi

APP=build/FastGrab.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/FastGrab "$APP/Contents/MacOS/FastGrab"
# Drop the debug map: it lists every build file by full path, which names the builder's home folder.
strip -S "$APP/Contents/MacOS/FastGrab"
if strings -a "$APP/Contents/MacOS/FastGrab" | grep -q -e "/Users/" -e "$HOME"; then
  echo "Stopped: the app still contains a path from this computer." >&2
  exit 1
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Ad-hoc signature with a fixed designated requirement, so macOS keeps the Screen Recording
# permission across rebuilds (the default ad-hoc requirement changes with every build).
codesign --force --sign - --identifier local.frameit.app \
  -r='designated => identifier "local.frameit.app"' "$APP"
echo "Built $APP"

# The zip to share: the app, a read-me and the licence.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DIST=dist/FastGrab
rm -rf dist
mkdir -p "$DIST"
cp -R "$APP" "$DIST/FastGrab.app"
cp README.txt "$DIST/README.txt"
cp LICENSE "$DIST/LICENSE.txt"
ditto -c -k --norsrc --noextattr --keepParent "$DIST" "dist/FastGrab-Mac-$VERSION.zip"
echo "Built dist/FastGrab-Mac-$VERSION.zip"

if [ "${1:-}" = "--install" ]; then
  pkill -x FastGrab 2>/dev/null && sleep 1 || true
  rm -rf /Applications/FastGrab.app
  cp -R "$APP" /Applications/FastGrab.app
  open /Applications/FastGrab.app
  echo "Installed and launched /Applications/FastGrab.app"
fi
