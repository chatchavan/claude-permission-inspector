#!/bin/zsh
# Builds "Claude Permission Inspector.app" into ./build and ad-hoc signs it.
#
# Signs with the self-signed identity "Claude Permission Inspector Local
# Signing" from the login keychain when it exists. Its designated requirement
# (bundle id + certificate) stays the same across rebuilds, so the Full Disk
# Access grant survives them. Without it the build is ad-hoc signed; then
# every rebuild changes the requirement (a cdhash) and the app must be removed
# from the Full Disk Access list and added again.
set -euo pipefail
cd "${0:A:h}"

APP="build/Claude Permission Inspector.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/ClaudePermInspector"
cp Info.plist "$APP/Contents/Info.plist"

# App icon: Resources/AppIcon.svg -> .iconset -> AppIcon.icns
rm -rf build/AppIcon.iconset
swift Scripts/make-iconset.swift Resources/AppIcon.svg build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset

IDENTITY="Claude Permission Inspector Local Signing"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "warning: signing identity \"$IDENTITY\" not found; ad-hoc signing" >&2
  codesign --force --sign - "$APP"
fi

echo "Built: $PWD/$APP"
