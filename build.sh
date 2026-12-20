#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build --product LiveCaptions
app=.build/LiveCaptions.app
mkdir -p "$app/Contents/MacOS"
cp "$(swift build --show-bin-path)/LiveCaptions" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp Models/setup.sh Models/worker.py LiveCaptions.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify "$app"
