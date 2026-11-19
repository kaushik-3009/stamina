#!/bin/zsh
# Wraps the SwiftPM-built binary into BatteryToolkit.app and ad-hoc signs it.
#   Tools/bundle.sh <binary> <out-dir> [version]
set -euo pipefail
bin=$1; out=$2; version=${3:-0.1.0}
app="$out/BatteryToolkit.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/BatteryToolkit"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>BatteryToolkit</string>
  <key>CFBundleIdentifier</key><string>dev.batterytoolkit.app</string>
  <key>CFBundleName</key><string>BatteryToolkit</string>
  <key>CFBundleDisplayName</key><string>Battery Toolkit</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - --identifier dev.batterytoolkit.app --options runtime "$app" >/dev/null
echo "$app"
