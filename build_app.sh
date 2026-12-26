#!/bin/bash
set -euo pipefail

PROJECT_DIR="/Users/koray/Desktop/ZonePilotNative"
APP_BUNDLE="/Users/koray/Desktop/ZonePilot.app"
ICON_SRC="/Users/koray/Desktop/zonepilot/assets/extension-icon.png"
APP_VERSION="${APP_VERSION:-1.0.0}"
# 发布给同事前，把这里改成你的 GitHub 仓库（格式：用户名/仓库名），或运行 GITHUB_REPO=user/ZonePilot ./build_app.sh
GITHUB_REPO="${GITHUB_REPO:-KoRerere/ZonePilot}"

cd "$PROJECT_DIR"
swift build -c release

BIN_PATH=$(swift build -c release --show-bin-path)/ZonePilot

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/ZonePilot"
chmod +x "$APP_BUNDLE/Contents/MacOS/ZonePilot"

# Copy bundled AppIcon.icns if present
if [ -f "$PROJECT_DIR/Resources/AppIcon.icns" ]; then
  cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
elif [ -f "$ICON_SRC" ]; then
  ICONSET_DIR=$(mktemp -d)/AppIcon.iconset
  mkdir -p "$ICONSET_DIR"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$(dirname "$ICONSET_DIR")"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>ZonePilot</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.zonepilot.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>ZonePilot</string>
  <key>CFBundleDisplayName</key>
  <string>ZonePilot</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>ZonePilotGitHubRepo</key>
  <string>${GITHUB_REPO}</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built successfully: $APP_BUNDLE"
ls -lh "$APP_BUNDLE/Contents/MacOS/ZonePilot"
