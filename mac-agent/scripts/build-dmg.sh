#!/bin/zsh
# Builds build/LiteBridge-<version>.dmg from a fresh release app, signs it, and when the notarytool
# keychain profile exists (default "litebridge-notary"), notarizes and staples it so Gatekeeper
# opens it without warnings.
set -euo pipefail
cd ${0:A:h}/..
version=${LITEBRIDGE_VERSION:-0.3.1}
profile=${LITEBRIDGE_NOTARY_PROFILE:-litebridge-notary}
LITEBRIDGE_DEV= LITEBRIDGE_VERSION=$version scripts/build-app.sh

identity=${LITEBRIDGE_SIGN_IDENTITY:-$(security find-identity -p codesigning -v | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
staging=build/dmg
dmg=build/LiteBridge-$version.dmg
rm -rf $staging $dmg
mkdir -p $staging
cp -R build/LiteBridge.app $staging/
ln -s /Applications $staging/Applications
hdiutil create -volname LiteBridge -srcfolder $staging -fs HFS+ -format UDZO -ov $dmg >/dev/null
rm -rf $staging
codesign --force --timestamp --sign "$identity" $dmg

if xcrun notarytool history --keychain-profile $profile >/dev/null 2>&1; then
  xcrun notarytool submit $dmg --keychain-profile $profile --wait
  xcrun stapler staple $dmg
else
  print "notarytool profile $profile not found; $dmg is signed but not notarized"
fi
print "built $dmg"
