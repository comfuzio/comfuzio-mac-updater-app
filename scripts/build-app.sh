#!/bin/zsh
# Builds dist/Comfuzio's Mac Updater.app (Apple chips only)
set -euo pipefail
cd "${0:A:h}/.."
V="${VERSION:-$(<VERSION)}"
swift build -c release --product MacUpdaterApp -j 2 --arch arm64
B=$(swift build -c release --arch arm64 --show-bin-path)
A="dist/Comfuzio's Mac Updater.app"; rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp "$B/MacUpdaterApp" "$A/Contents/MacOS/"
cp -R "$B/"ComfuzioMacUpdater_UpdaterCore.bundle "$A/Contents/Resources/"
if [[ ! -f dist/AppIcon.icns ]]; then
  mkdir -p dist/icon.iconset; swift scripts/icon.swift dist/icon.iconset; iconutil -c icns dist/icon.iconset -o dist/AppIcon.icns
fi
cp dist/AppIcon.icns "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>gr.comfuzio.mac-updater</string>
<key>CFBundleName</key><string>Comfuzio's Mac Updater</string>
<key>CFBundleExecutable</key><string>MacUpdaterApp</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSUIElement</key><true/>
<key>LSRequiresNativeExecution</key><true/>
<key>LSArchitecturePriority</key><array><string>arm64</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$A"
echo "Built $PWD/$A"
