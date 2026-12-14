#!/bin/bash
# Makes support/AppIcon.icns from the eye artwork. Run it again only when the artwork or
# scripts/make-icon.swift changes; the icon itself is kept in the repository.
set -euo pipefail

cd "$(dirname "$0")/.."

# Pick the Swift compiler as scripts/bundle.sh picks its toolchain.
if [ -z "${SWIFTC:-}" ]; then
    if [ -x "$HOME/.swiftly/bin/swiftc" ]; then
        SWIFTC="$HOME/.swiftly/bin/swiftc"
    else
        SWIFTC="swiftc"
    fi
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

"$SWIFTC" -O scripts/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" images/eye-of-the-universe.png "$WORK/AppIcon.iconset"
iconutil --convert icns --output support/AppIcon.icns "$WORK/AppIcon.iconset"
echo "support/AppIcon.icns"
