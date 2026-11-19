#!/bin/zsh
# Wraps the SwiftPM-built binary into Stamina.app and ad-hoc signs it.
#   Tools/bundle.sh <binary> <out-dir> [version] [helper-binary]
# SIGN_ID defaults to ad-hoc ("-"); release.sh passes a Developer ID.
set -euo pipefail
bin=$1; out=$2; version=${3:-0.1.0}; helper=${4:-}
sign=${SIGN_ID:--}
label=app.getstamina.helper
app="$out/Stamina.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Stamina"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Stamina</string>
  <key>CFBundleIdentifier</key><string>app.getstamina.mac</string>
  <key>CFBundleName</key><string>Stamina</string>
  <key>CFBundleDisplayName</key><string>Stamina</string>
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

# Privileged helper for SMAppService.daemon (Contents/Library/LaunchDaemons).
if [[ -n $helper ]]; then
  cp "$helper" "$app/Contents/MacOS/batteryhelper"
  mkdir -p "$app/Contents/Library/LaunchDaemons"
  cat > "$app/Contents/Library/LaunchDaemons/$label.plist" <<EOF2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>BundleProgram</key><string>Contents/MacOS/batteryhelper</string>
  <key>MachServices</key><dict><key>$label</key><true/></dict>
  <key>AssociatedBundleIdentifiers</key><array><string>app.getstamina.mac</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
</dict>
</plist>
EOF2
  codesign --force --sign "$sign" --identifier $label --options runtime --timestamp=none "$app/Contents/MacOS/batteryhelper" >/dev/null
fi

codesign --force --sign "$sign" --identifier app.getstamina.mac --options runtime "$app" >/dev/null
echo "$app"
