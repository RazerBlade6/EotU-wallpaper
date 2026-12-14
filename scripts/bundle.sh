#!/bin/bash
# Builds the release executable and assembles "build/Eye of the Universe.app".
# Signs it with the "Eye of the Universe Signing" certificate, or ad-hoc if that
# certificate is missing. SIGN_IDENTITY overrides the certificate; "-" signs ad-hoc.
# Finishes by running the assembled app's self-test.
set -euo pipefail

APP_NAME="Eye of the Universe"
EXECUTABLE="EyeOfTheUniverse"
BUNDLE_PREFIX="EyeOfTheUniverse_"
SIGN_IDENTITY="${SIGN_IDENTITY:-Eye of the Universe Signing}"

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

# The icon, made by scripts/make-icon.sh and named by CFBundleIconFile in the Info.plist.
if [ ! -f "support/AppIcon.icns" ]; then
    echo "error: support/AppIcon.icns is missing; run scripts/make-icon.sh" >&2
    exit 1
fi
cp "support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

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

# Fall back to ad-hoc only when the certificate is absent, never when signing with it fails.
if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Signing ad-hoc, as requested"
else
    # No -v: the certificate is self-signed, so it is not listed as valid.
    identities="$(security find-identity -p codesigning)"
    if [[ "$identities" == *"\"$SIGN_IDENTITY\""* ]]; then
        echo "Signing with certificate: $SIGN_IDENTITY"
    else
        echo "warning: no code-signing certificate named \"$SIGN_IDENTITY\" was found;" \
            "signing ad-hoc instead, so macOS will ask for the audio permission again after every rebuild" >&2
        SIGN_IDENTITY="-"
    fi
fi

# Runs codesign quietly; its output is shown only if it fails.
sign() {
    local out
    if ! out="$(codesign "$@" 2>&1)"; then
        echo "$out" >&2
        echo "error: codesign failed: $*" >&2
        exit 1
    fi
}

# Sign inside out: resource bundles first, then the app. No --deep.
for bundle in "$APP/Contents/Resources/"*.bundle; do
    [ -e "$bundle" ] || continue
    sign --force --sign "$SIGN_IDENTITY" --timestamp=none "$bundle"
done
sign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp=none "$APP"
sign --verify --strict "$APP"

requirement="$(codesign -d -r- "$APP" 2>/dev/null)"
echo "$requirement"

# Proves the bundled app can find and compile its shaders.
if ! "$APP/Contents/MacOS/$EXECUTABLE" --selftest; then
    echo "error: the assembled app failed its self-test" >&2
    exit 1
fi

echo "$APP"
