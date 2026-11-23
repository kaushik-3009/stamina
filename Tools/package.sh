#!/bin/zsh
# Packages build/Stamina.app (from `make app` or `make release`) into a DMG,
# signs it for Sparkle and publishes it on the website:
#   website/releases/Stamina-<version>.dmg   the download (older ones are removed)
#   website/releases/Stamina-<version>.html  release notes (from docs/release-notes/<version>.html)
#   website/appcast.xml                      Sparkle feed, EdDSA-signed with the key in your keychain
#   vercel.json                              /releases/Stamina.dmg → the latest version
# Then commit and push; Vercel deploys the site.
#   Tools/package.sh [path/to/Stamina.app]
set -euo pipefail
cd "${0:A:h}/.."
app=${1:-build/Stamina.app}
[[ -d $app ]] || { echo "No $app. Run make app (or make release) first."; exit 1; }
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
name=Stamina-$version
work=build/dmg
rel=website/releases

echo "→ $name.dmg"
rm -rf $work && mkdir -p $work/root
ditto "$app" $work/root/Stamina.app
ln -s /Applications $work/root/Applications
hdiutil create -quiet -volname "Stamina" -srcfolder $work/root -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  -ov $work/$name.dmg
# Developer ID builds sign the DMG too (Gatekeeper checks it before mounting).
[[ -n ${SIGN_ID:-} ]] && codesign --force --sign "$SIGN_ID" --timestamp $work/$name.dmg

mkdir -p $rel
rm -f $rel/Stamina-*.dmg(N) $rel/Stamina-*.html(N)
cp $work/$name.dmg $rel/
notes=docs/release-notes/$version.html
[[ -f $notes ]] && cp $notes $rel/$name.html || echo "  (no $notes; the update dialog will have no notes)"

echo "→ appcast"
SITE=${SITE:-https://stamina-mac.vercel.app}
bin=build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin
$bin/generate_appcast --download-url-prefix "$SITE/releases/" --link "$SITE" \
  --release-notes-url-prefix "$SITE/releases/" -o website/appcast.xml $rel

python3 - "$name" <<'EOF'
import json, sys
name = sys.argv[1]
c = json.load(open("vercel.json"))
rules = [r for r in c.get("redirects", []) if r.get("source") != "/releases/Stamina.dmg"]
rules.insert(0, {"source": "/releases/Stamina.dmg", "destination": f"/releases/{name}.dmg", "permanent": False})
c["redirects"] = rules
json.dump(c, open("vercel.json", "w"), indent=2); open("vercel.json", "a").write("\n")
EOF
ls -la $rel website/appcast.xml
echo "Done. Commit website/ and vercel.json, then push to publish $version."
