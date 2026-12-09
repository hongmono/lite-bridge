#!/bin/zsh
# Builds a signed release APK at build/LiteBridge-<version>.apk. The keystore lives outside the repo
# (default ~/.config/litebridge/android-release.jks) and its password in the macOS Keychain under
# the service "litebridge-android-keystore".
set -euo pipefail
cd ${0:A:h}/..
export LITEBRIDGE_KEYSTORE=${LITEBRIDGE_KEYSTORE:-$HOME/.config/litebridge/android-release.jks}
export LITEBRIDGE_KEYSTORE_PASSWORD=${LITEBRIDGE_KEYSTORE_PASSWORD:-$(security find-generic-password -s litebridge-android-keystore -a release -w)}
./gradlew -q assembleRelease
version=$(sed -n 's/.*versionName = "\(.*\)"/\1/p' app/build.gradle.kts)
mkdir -p build
cp app/build/outputs/apk/release/app-release.apk build/LiteBridge-$version.apk
print "built build/LiteBridge-$version.apk"
