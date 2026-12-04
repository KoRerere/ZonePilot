#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
project_dir="$PWD"
mkdir -p .build
build_dir="$(mktemp -d "$project_dir/.build/build.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

app="$build_dir/ZonePilot.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Library/LaunchAgents" "$build_dir/ZonePilot.iconset"

for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -parse-as-library -target "$arch-apple-macosx13.0" \
        -module-name ZonePilot Sources/*.swift -o "$build_dir/ZonePilot-$arch"
done
xcrun lipo -create "$build_dir/ZonePilot-arm64" "$build_dir/ZonePilot-x86_64" -output "$contents/MacOS/ZonePilot"

xcrun swift Resources/MakeIcon.swift Resources/Hourglass.svg "$build_dir/ZonePilot.iconset"
iconutil -c icns "$build_dir/ZonePilot.iconset" -o "$contents/Resources/ZonePilot.icns"

cp Resources/Info.plist "$contents/Info.plist"
cp Resources/com.clockmaster.mac.login.plist "$contents/Library/LaunchAgents/"
plutil -lint "$contents/Info.plist" "$contents/Library/LaunchAgents/"*.plist
codesign --force --sign - "$app"
codesign --verify --strict "$app"

built_app="$project_dir/ZonePilot.app"
if [[ -e "$built_app" ]]; then
    mv "$built_app" "$build_dir/Previous.app"
fi
if ! mv "$app" "$built_app"; then
    if [[ -e "$build_dir/Previous.app" ]]; then
        mv "$build_dir/Previous.app" "$built_app"
    fi
    exit 1
fi
printf 'Built %s\n' "$built_app"
