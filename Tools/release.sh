#!/bin/zsh
# Release build: Developer ID signing, notarization, stapled DMG.
# Prereqs (one-time):
#   - Apple Developer Program membership, "Developer ID Application" cert in Keychain
#   - xcrun notarytool store-credentials <profile> --apple-id … --team-id … --password <app-specific>
# Usage:
#   SIGN_ID="Developer ID Application: Name (TEAMID)" TEAM_ID=TEAMID NOTARY_PROFILE=<profile> Tools/release.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:-0.1.0}
: ${SIGN_ID:?set SIGN_ID to your Developer ID Application identity}
: ${TEAM_ID:?set TEAM_ID}
: ${NOTARY_PROFILE:?set NOTARY_PROFILE (xcrun notarytool store-credentials)}
security find-identity -v -p codesigning | grep -q "$SIGN_ID" || { echo "identity not found: $SIGN_ID"; exit 1; }

cfg=Packages/BatteryCore/Sources/ChargeControl/ReleaseConfig.swift
cp $cfg $cfg.bak
trap 'mv $cfg.bak $cfg' EXIT
sed -i '' "s/TEAMID_PLACEHOLDER/$TEAM_ID/" $cfg

echo "→ building $version (release, team-pinned XPC requirement)"
(cd App && swift build -c release -j 4 -q -Xswiftc -DRELEASE)
(cd Packages/BatteryCore && swift build -c release -j 4 --product batteryhelper -q -Xswiftc -DRELEASE)

out=build/release
rm -rf $out && mkdir -p $out
SIGN_ID="$SIGN_ID" Tools/bundle.sh App/.build/release/Stamina $out $version Packages/BatteryCore/.build/release/batteryhelper
app=$out/Stamina.app
# Re-sign with secure timestamps (bundle.sh signs helper first, then app).
codesign --force --sign "$SIGN_ID" --identifier app.getstamina.helper --options runtime --timestamp $app/Contents/MacOS/batteryhelper
codesign --force --sign "$SIGN_ID" --identifier app.getstamina.mac --options runtime --timestamp $app
codesign --verify --strict --verbose=2 $app

echo "→ notarizing app"
ditto -c -k --keepParent $app $out/app.zip
xcrun notarytool submit $out/app.zip --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple $app

echo "→ DMG"
dmg=$out/Stamina-$version.dmg
stage=$out/dmg && mkdir -p $stage && cp -R $app $stage/ && ln -s /Applications $stage/Applications
hdiutil create -volname "Stamina" -srcfolder $stage -ov -format UDZO $dmg >/dev/null
codesign --sign "$SIGN_ID" --timestamp $dmg
xcrun notarytool submit $dmg --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple $dmg
spctl --assess --type open --context context:primary-signature -v $dmg
echo "✓ $dmg"
