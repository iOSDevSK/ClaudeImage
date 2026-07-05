#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP=ClaudeImage
BUNDLE="build/$APP.app"

rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"

swiftc -O -swift-version 5 Sources/main.swift -o "$BUNDLE/Contents/MacOS/$APP"
cp Info.plist "$BUNDLE/Contents/Info.plist"
cp assets/AppIcon.icns "$BUNDLE/Contents/Resources/AppIcon.icns"

codesign --force -s - --identifier sk.dvoran.claudeimage "$BUNDLE"

echo "Hotovo: $BUNDLE"
echo "Spusti:  open $BUNDLE"
