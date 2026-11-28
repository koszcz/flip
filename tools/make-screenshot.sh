#!/bin/sh
# Draws docs/screenshot.png: the switcher with sample windows.
# Run it after you change how the list looks.
#
# Pass a folder of <name>.svg icons to use for the sample Herdr windows.
# The default is ~/.config/flip/icons.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

# Everything but the app's own main.swift, plus the tool's.
sources=$(find "$here/Sources" -name '*.swift' ! -name main.swift)
# shellcheck disable=SC2086
swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework ApplicationServices -framework ServiceManagement \
  $sources "$here/tools/screenshot/main.swift" -o "$build/screenshot"

mkdir -p "$here/docs"
"$build/screenshot" "$here/docs/screenshot.png" "$@"
