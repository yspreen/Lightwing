#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${LIGHTWING_SIGN_IDENTITY:-${CODESIGN_IDENTITY:-}}"
p12="${SIGNING_P12:-$HOME/Library/Application Support/RustComputerUse/signing/release.p12}"
if [[ -z "$identity" ]]; then
    signer="$(command -v rcodesign || printf '%s' "$HOME/.cargo/bin/rcodesign")"
    if [[ ! -x "$signer" || ! -r "$p12" || ! -r "$p12.password" ]]; then
        echo "Missing rcodesign or Rust Computer Use release identity. Set SIGNING_P12 or LIGHTWING_SIGN_IDENTITY explicitly." >&2
        exit 1
    fi
fi
swift build -c release
bin="$(swift build -c release --show-bin-path)/Lightwing"
app="$PWD/dist/Lightwing.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/Lightwing.icns "$app/Contents/Resources/Lightwing.icns"
install -m 755 "$bin" "$app/Contents/MacOS/Lightwing"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" --options runtime "$app"
else
    "$signer" sign --p12-file "$p12" --p12-password-file "$p12.password" \
        --code-signature-flags runtime "$app"
fi
codesign --verify --strict "$app"
echo "$app"
