#!/bin/sh
# Builds margin-tor, Margin's Tor helper (Arti's client library behind a SOCKS5 front end that
# supports per-tab exit countries and route reports), into Margin/Resources/Tor/margin-tor.
# Needs a Rust toolchain (rustup). Pinned Arti crates and Cargo.lock keep builds reproducible.
#
#   Tools/build-margin-tor.sh            # host architecture
#   Tools/build-margin-tor.sh universal  # arm64 + x86_64 (needs: rustup target add x86_64-apple-darwin aarch64-apple-darwin)
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CRATE="$ROOT/Tools/margin-tor"
OUT="$ROOT/Margin/Resources/Tor/margin-tor"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$WORK/target}"
# Keep the builder's home folder out of the shipped binary.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=$CRATE=/margin-tor"

build() { # $1 = optional --target triple
    cargo build --release --manifest-path "$CRATE/Cargo.toml" ${1:+--target "$1"}
}

if [ "${1:-}" = "universal" ]; then
    build aarch64-apple-darwin
    build x86_64-apple-darwin
    lipo -create "$CARGO_TARGET_DIR/aarch64-apple-darwin/release/margin-tor" \
        "$CARGO_TARGET_DIR/x86_64-apple-darwin/release/margin-tor" -output "$WORK/margin-tor"
else
    build ""
    cp "$CARGO_TARGET_DIR/release/margin-tor" "$WORK/margin-tor"
fi

# Ad-hoc signature without entitlements: the helper inherits Margin's sandbox when launched.
# Xcode re-signs nested code with the app's identity when archiving.
codesign --force --sign - --identifier com.pilcr.Margin.tor "$WORK/margin-tor"
mkdir -p "$(dirname "$OUT")"
mv "$WORK/margin-tor" "$OUT"
ls -la "$OUT"
