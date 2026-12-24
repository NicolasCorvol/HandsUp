#!/bin/sh
# Builds build/HandsUp.app, signed for this Mac only.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
app=build/HandsUp.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/HandsUp" "$bin/handsup-claude-adapter" "$bin/handsup-approval-hook" \
    "$app/Contents/MacOS/"
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app/Contents/MacOS/handsup-claude-adapter"
codesign --force --sign - "$app/Contents/MacOS/handsup-approval-hook"
codesign --force --sign - "$app"
echo "Built $app"
