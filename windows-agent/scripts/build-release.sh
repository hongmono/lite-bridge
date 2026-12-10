#!/bin/zsh
# Cross-builds build/LiteBridge-<version>-windows.exe from macOS or Linux.
# Needs the Rust target (rustup target add x86_64-pc-windows-gnu) and MinGW-w64 (brew install mingw-w64).
# The exe is not code-signed, so Windows SmartScreen warns on first run.
set -euo pipefail
cd ${0:A:h}/..
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
if [[ -n ${LITEBRIDGE_VERSION:-} && $LITEBRIDGE_VERSION != $version ]]; then
  print "LITEBRIDGE_VERSION=$LITEBRIDGE_VERSION but windows-agent/Cargo.toml says $version; bump Cargo.toml" >&2
  exit 1
fi
cargo build --release --target x86_64-pc-windows-gnu
mkdir -p build
exe=build/LiteBridge-$version-windows.exe
cp target/x86_64-pc-windows-gnu/release/litebridge.exe $exe
print "built $exe"
