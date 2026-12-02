#!/bin/bash
# Builds ThermalWatch.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/ThermalWatch.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O Tools/IconRenderer/main.swift -o build/icon-renderer
build/icon-renderer appicon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/ThermalWatch "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
# Ad-hoc signatures are identified by their hash, which changes on every build. Requiring only the bundle identifier
# keeps the Launch at Login item attached to the app across rebuilds.
codesign --force --sign - --requirements '=designated => identifier "com.morrishoresh.ThermalWatch"' "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x ThermalWatch || true
    # The app closes its popover before quitting; wait for it so open launches the new copy instead of the old process.
    for _ in {1..50}; do pgrep -x ThermalWatch >/dev/null || break; sleep 0.1; done
    rm -rf /Applications/ThermalWatch.app
    cp -R "$APP" /Applications/
    open /Applications/ThermalWatch.app
    echo "Installed and launched /Applications/ThermalWatch.app"
fi
