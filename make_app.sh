#!/bin/bash
set -e
cd "$(dirname "$0")"
./build.sh
APP=dist/FnGestures.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/FnGestures "$APP/Contents/MacOS/FnGestures"
cp Info.plist "$APP/Contents/Info.plist"
IDENTITY="FnGestures Signing"
if security find-certificate -c "$IDENTITY" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "built: $APP (signed with stable identity — permissions survive rebuilds)"
else
    codesign --force --sign - "$APP"
    echo "built: $APP (ad-hoc signed — run scripts/setup_signing.sh once for stable permissions)"
fi
