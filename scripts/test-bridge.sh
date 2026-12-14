#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc Sources/Lightwing/{Accessibility,Configuration,Model,Agents}.swift scripts/Bridge/main.swift -o "$tmp/Bridge"
"$tmp/Bridge" "${RUST_COMPUTER_USE_PATH:-$PWD/../rea/rust-computer-use}" "$@"
