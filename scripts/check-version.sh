#!/usr/bin/env bash
# Checks that every app carries the same version, and that it matches the tag when one is given:
#   scripts/check-version.sh [v0.7.0]
# Prints the version on success. Android's versionCode must also be higher than at the previous tag.
set -euo pipefail
cd "$(dirname "$0")/.."

pick() { sed -n "$2" "$1" | head -1; }
cargo=$(pick windows-agent/Cargo.toml 's/^version = "\(.*\)"/\1/p')
gradle=$(pick android-agent/app/build.gradle.kts 's/.*versionName = "\(.*\)"/\1/p')
code=$(pick android-agent/app/build.gradle.kts 's/.*versionCode = \([0-9]*\).*/\1/p')
mac_app=$(pick mac-agent/scripts/build-app.sh 's/^version=\${LITEBRIDGE_VERSION:-\(.*\)}$/\1/p')
mac_dmg=$(pick mac-agent/scripts/build-dmg.sh 's/^version=\${LITEBRIDGE_VERSION:-\(.*\)}$/\1/p')

fail=0
for pair in "android-agent/app/build.gradle.kts versionName=$gradle" \
            "mac-agent/scripts/build-app.sh LITEBRIDGE_VERSION=$mac_app" \
            "mac-agent/scripts/build-dmg.sh LITEBRIDGE_VERSION=$mac_dmg"; do
  if [[ ${pair##*=} != "$cargo" ]]; then
    echo "version mismatch: ${pair} but windows-agent/Cargo.toml version=$cargo" >&2
    fail=1
  fi
done

tag=${1:-}
if [[ -n $tag && $tag != "v$cargo" ]]; then
  echo "version mismatch: tag $tag but the apps say $cargo" >&2
  fail=1
fi

if [[ -n $tag ]] && previous=$(git describe --tags --abbrev=0 --match 'v*' "$tag^" 2>/dev/null); then
  old=$(git show "$previous:android-agent/app/build.gradle.kts" | sed -n 's/.*versionCode = \([0-9]*\).*/\1/p' | head -1)
  if [[ -n $old && $code -le $old ]]; then
    echo "versionCode $code is not higher than $old at $previous" >&2
    fail=1
  fi
fi

[[ $fail == 0 ]] || exit 1
echo "$cargo"
