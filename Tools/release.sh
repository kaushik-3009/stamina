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
(cd Packages/BatteryCore && swift build -c release -j 4 --product batteryhelper -q -Xswiftc -DRELEASE && swift build -c release -j 4 --product stamina -q -Xswiftc -DRELEASE)
xcodegen generate --quiet
out=build/release
rm -rf $out && mkdir -p $out
xcodebuild -project Stamina.xcodeproj -scheme Stamina -configuration Release \
  -derivedDataPath build/xcode-release -jobs 4 -quiet build \
  CODE_SIGN_IDENTITY="$SIGN_ID" DEVELOPMENT_TEAM="$TEAM_ID" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" OTHER_SWIFT_FLAGS='$(inherited) -DRELEASE' \
  CURRENT_PROJECT_VERSION=1 MARKETING_VERSION=$version
ditto build/xcode-release/Build/Products/Release/Stamina.app $out/Stamina.app
app=$out/Stamina.app
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" $app/Contents/Info.plist
CLI=Packages/BatteryCore/.build/release/stamina SIGN_ID="$SIGN_ID" Tools/embed-helper.sh $app Packages/BatteryCore/.build/release/batteryhelper --timestamp
# The app binary must carry the team-pinned requirement, not the dev one.
strings $app/Contents/MacOS/Stamina | grep -q "anchor apple generic" || { echo "RELEASE flag missing in app"; exit 1; }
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
