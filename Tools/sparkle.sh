#!/bin/zsh
# Sparkle release helpers.
#   Tools/sparkle.sh keys              create/print the EdDSA key (private key lives in your login keychain)
#   Tools/sparkle.sh appcast <dir>     sign every Stamina-*.zip/.dmg in <dir> and write <dir>/appcast.xml
# Put the printed public key in project.yml (SUPublicEDKey), back up the private key with
# `generate_keys -x sparkle-private.key` and store it with the license signing key.
set -euo pipefail
cd "${0:A:h}/.."
bin=build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin
[[ -x $bin/generate_keys ]] || { echo "Build the app once first (make app) to fetch Sparkle's tools."; exit 1; }
case ${1:-} in
  keys)    $bin/generate_keys ;;
  appcast) $bin/generate_appcast --download-url-prefix "${SITE:-https://stamina-mac.vercel.app}/download/" \
             --link "${SITE:-https://stamina-mac.vercel.app}" "${2:?release folder}" ;;
  *)       sed -n 2,6p $0; exit 1 ;;
esac
