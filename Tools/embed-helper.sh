#!/bin/zsh
# Puts the privileged helper inside an already-built Stamina.app for
# SMAppService.daemon (Contents/MacOS + Contents/Library/LaunchDaemons), then
# re-signs the app. Nested code (widget) keeps its own signature.
# Also embeds the `stamina` command-line tool in Contents/Helpers when given.
#   SIGN_ID=… [CLI=path/to/stamina] Tools/embed-helper.sh <Stamina.app> <batteryhelper> [extra codesign flags]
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
# Sparkle's nested helpers must carry our signature too (inside out).
sp="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
if [[ -d $sp ]]; then
  for x in "$sp/XPCServices/Installer.xpc" "$sp/Autoupdate" "$sp/Updater.app"; do
    [[ -e $x ]] && codesign --force --sign "$sign" --options runtime "$@" "$x" >/dev/null
  done
  [[ -e $sp/XPCServices/Downloader.xpc ]] && codesign --force --sign "$sign" --options runtime \
      --preserve-metadata=entitlements "$@" "$sp/XPCServices/Downloader.xpc" >/dev/null
  codesign --force --sign "$sign" --options runtime "$@" "$app/Contents/Frameworks/Sparkle.framework" >/dev/null
fi
codesign --force --sign "$sign" --identifier $label --options runtime "$@" "$app/Contents/MacOS/batteryhelper" >/dev/null
if [[ -n ${CLI:-} ]]; then
  mkdir -p "$app/Contents/Helpers"
  cp "$CLI" "$app/Contents/Helpers/stamina"
  codesign --force --sign "$sign" --identifier app.getstamina.cli --options runtime "$@" "$app/Contents/Helpers/stamina" >/dev/null
fi
# Ad-hoc signatures carry no Team ID, so hardened-runtime library validation would
# refuse Sparkle.framework. Dev builds skip the runtime flag; Developer ID builds keep it.
rt=(--options runtime); [[ $sign == - ]] && rt=()
codesign --force --sign "$sign" --identifier app.getstamina.mac $rt "$@" "$app" >/dev/null
echo "$app"
