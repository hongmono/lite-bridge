#!/bin/zsh
# Builds build/LiteBridge-<version>.dmg from a fresh release app, signs it, then notarizes and
# staples it so Gatekeeper opens it without warnings. Notarization uses an App Store Connect API key
# when LITEBRIDGE_NOTARY_KEY (path to AuthKey_*.p8), LITEBRIDGE_NOTARY_KEY_ID and
# LITEBRIDGE_NOTARY_ISSUER are set (the release workflow), else the notarytool keychain profile
# (default "litebridge-notary"). LITEBRIDGE_REQUIRE_NOTARIZATION=1 fails instead of skipping.
set -euo pipefail
cd ${0:A:h}/..
version=${LITEBRIDGE_VERSION:-0.6.1}
profile=${LITEBRIDGE_NOTARY_PROFILE:-litebridge-notary}
LITEBRIDGE_DEV= LITEBRIDGE_VERSION=$version scripts/build-app.sh

identity=${LITEBRIDGE_SIGN_IDENTITY:-$(security find-identity -p codesigning -v | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
[[ -n $identity ]] || { print "no Developer ID Application identity in the keychain" >&2; exit 1 }
staging=build/dmg
dmg=build/LiteBridge-$version.dmg
rm -rf $staging $dmg
mkdir -p $staging
cp -R build/LiteBridge.app $staging/
ln -s /Applications $staging/Applications
hdiutil create -volname LiteBridge -srcfolder $staging -fs HFS+ -format UDZO -ov $dmg >/dev/null
rm -rf $staging
codesign --force --timestamp --sign "$identity" $dmg

if [[ -n ${LITEBRIDGE_NOTARY_KEY:-} ]]; then
  notary=(--key $LITEBRIDGE_NOTARY_KEY --key-id $LITEBRIDGE_NOTARY_KEY_ID --issuer $LITEBRIDGE_NOTARY_ISSUER)
elif xcrun notarytool history --keychain-profile $profile >/dev/null 2>&1; then
  notary=(--keychain-profile $profile)
else
  notary=()
fi
if (( ${#notary} )); then
  xcrun notarytool submit $dmg $notary --wait --timeout 30m | tee build/notary.log
  grep -q 'status: Accepted' build/notary.log || { print "notarization was not accepted" >&2; exit 1 }
  xcrun stapler staple $dmg
elif [[ ${LITEBRIDGE_REQUIRE_NOTARIZATION:-} == 1 ]]; then
  print "no notarization credentials; set LITEBRIDGE_NOTARY_KEY* or create the $profile profile" >&2
  exit 1
else
  print "notarytool profile $profile not found; $dmg is signed but not notarized"
fi
print "built $dmg"
