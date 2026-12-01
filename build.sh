#!/bin/bash
# Builds "Opal Control.app" with swiftc. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Opal Control.app"
mkdir -p build
clang -O2 -Wno-deprecated-declarations -c Sources/uvc.c -o build/uvc.o
swiftc -O -swift-version 5 -parse-as-library -import-objc-header Sources/uvc.h \
    Sources/*.swift build/uvc.o -framework IOKit -o build/OpalControl
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/OpalControl "$APP/Contents/MacOS/"
mkdir -p "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
    pkill -x OpalControl || true
    rm -rf "/Applications/Opal Control.app"
    cp -R "$APP" /Applications/
    open "/Applications/Opal Control.app"
    echo "Installed to /Applications"
fi
