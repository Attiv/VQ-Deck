#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-build}"
app="$dest/VQ Deck.app"
mkdir -p build/VQDeck.iconset "$app/Contents/"{MacOS,Resources}
swiftc -target arm64-apple-macos14.0 -swift-version 5 -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/VQDeck"
swift Icon.swift build/VQDeck.iconset
iconutil -c icns build/VQDeck.iconset -o "$app/Contents/Resources/VQDeck.icns"
cp Assets/{Skyline,Tokyo}.png "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
