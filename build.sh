#!/bin/bash
# Builds "Power Watch.app" into ./dist. Pass --install to copy it to /Applications and start it.
set -euo pipefail
cd "$(dirname "$0")"
APP="dist/Power Watch.app"
rm -rf dist && mkdir -p "$APP/Contents/MacOS"
# Universal: Apple silicon and Intel.
for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" Sources/PowerWatch/*.swift -o "dist/PowerWatch-$ARCH"
done
lipo -create dist/PowerWatch-arm64 dist/PowerWatch-x86_64 -output "$APP/Contents/MacOS/PowerWatch"
rm dist/PowerWatch-arm64 dist/PowerWatch-x86_64
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/PowerWatch" --selftest
if [[ "${1:-}" == "--install" ]]; then
    DEST="/Applications/Power Watch.app"
    pkill -x PowerWatch 2>/dev/null || true
    rm -rf "$DEST" && cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Installed and started: $DEST"
fi
