#!/bin/bash
# Builds the release executable and assembles "build/Eye of the Universe.app".
# The app is left unsigned.
set -euo pipefail

APP_NAME="Eye of the Universe"
EXECUTABLE="EyeOfTheUniverse"
BUNDLE_PREFIX="EyeOfTheUniverse_"

# Work from the repository root, wherever the script is called from.
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# Pick the Swift toolchain: $SWIFT, then swiftly's, then whatever is on the path.
if [ -z "${SWIFT:-}" ]; then
    if [ -x "$HOME/.swiftly/bin/swift" ]; then
        SWIFT="$HOME/.swiftly/bin/swift"
    else
        SWIFT="swift"
    fi
fi
echo "Using Swift: $SWIFT"

echo "Building release..."
"$SWIFT" build -c release
BIN_DIR="$("$SWIFT" build -c release --show-bin-path)"

APP="$ROOT/build/$APP_NAME.app"
echo "Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"

cp "support/Info.plist" "$APP/Contents/Info.plist"
if ! plutil -lint -s "$APP/Contents/Info.plist"; then
    echo "error: Info.plist does not lint" >&2
    exit 1
fi

# Resource bundles go in Contents/Resources, where Bundle.module looks first.
found=0
for bundle in "$BIN_DIR/$BUNDLE_PREFIX"*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "$APP/Contents/Resources/"
    found=1
done
if [ "$found" -eq 0 ]; then
    echo "error: no $BUNDLE_PREFIX*.bundle found in $BIN_DIR" >&2
    exit 1
fi

echo "$APP"
