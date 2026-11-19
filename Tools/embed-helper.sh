#!/bin/zsh
# Puts the privileged helper inside an already-built Stamina.app for
# SMAppService.daemon (Contents/MacOS + Contents/Library/LaunchDaemons), then
# re-signs the app. Nested code (widget) keeps its own signature.
#   SIGN_ID=… Tools/embed-helper.sh <Stamina.app> <batteryhelper> [extra codesign flags]
set -euo pipefail
app=$1; helper=$2; shift 2
sign=${SIGN_ID:--}
label=app.getstamina.helper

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
codesign --force --sign "$sign" --identifier $label --options runtime "$@" "$app/Contents/MacOS/batteryhelper" >/dev/null
codesign --force --sign "$sign" --identifier app.getstamina.mac --options runtime "$@" "$app" >/dev/null
echo "$app"
