#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$work"' EXIT
mkdir "$work/EnPixPin.iconset"
cp Scripts/render-icon.swift "$work/main.swift"
swiftc Sources/EnPixPin/AppMark.swift "$work/main.swift" -o "$work/render"
"$work/render" "$work"
mkdir -p "$1"
iconutil -c icns "$work/EnPixPin.iconset" -o "$1/EnPixPin.icns"
if [ -n "${2:-}" ]; then
    mkdir -p "$2"
    cp "$work/EnPixPin.iconset/icon_256x256.png" "$2/AppIcon.png"
    cp "$work/EnPixPin.iconset/icon_16x16.png" "$work/Menu.png" "$2/"
fi
