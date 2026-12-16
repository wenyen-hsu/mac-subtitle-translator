#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build --product LiveCaptions
app=.build/LiveCaptions.app
mkdir -p "$app/Contents/MacOS"
cp "$(swift build --show-bin-path)/LiveCaptions" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify "$app"
