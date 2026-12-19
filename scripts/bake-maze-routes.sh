#!/bin/bash
# Builds the release executable and bakes the routes through the stencil's maze into
# Sources/EyeOfTheUniverse/Resources/maze-routes.bin, which the app ships and loads at launch.
# Run it whenever the stencil or the search in MazePaths changes, and commit the file it writes.
set -euo pipefail

EXECUTABLE="EyeOfTheUniverse"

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

TARGET="$ROOT/Sources/EyeOfTheUniverse/Resources/maze-routes.bin"
if ! "$BIN_DIR/$EXECUTABLE" --bake-maze-routes "$TARGET"; then
    echo "error: baking the maze routes failed" >&2
    exit 1
fi
