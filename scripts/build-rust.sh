#!/bin/bash
# Build an independent local bundle. Never replace the installed MCP service or
# the project's existing signed staging bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Rust Computer Use.app"
cd "${RUST_COMPUTER_USE_PATH:-$PWD/../rea/rust-computer-use}"
cargo build --locked --offline --release
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 target/release/rust-computer-use "$app/Contents/MacOS/rust-computer-use"
install -m 644 macos/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
sed "s/VERSION/$version/g" macos/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${LIGHTWING_SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict "$app"
echo "$app"
