#!/bin/sh
# Builds Flip and installs it as ~/Applications/Flip.app.
# Pass --open to start it after the build.
#
# It signs with the "Flip Local Signing" certificate from make-cert.sh, so
# macOS keeps the Accessibility permission across rebuilds. Set
# FLIP_SIGN_IDENTITY to use another identity. Without either, the app is
# signed ad hoc, and macOS asks for the permission again after each build.
set -eu

identity="${FLIP_SIGN_IDENTITY:-}"
if [ -z "$identity" ] && security find-identity -v -p codesigning | grep -q '"Flip Local Signing"'; then
  identity="Flip Local Signing"
fi

here=$(cd "$(dirname "$0")" && pwd)
app="${FLIP_APP:-$HOME/Applications/Flip.app}"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework ApplicationServices -framework ServiceManagement \
  "$here"/Sources/*.swift -o "$build/Flip"

pkill -x Flip 2>/dev/null || true
# Flip turns the macOS switcher back on as it quits. Wait for that.
while pgrep -x Flip >/dev/null; do sleep 0.2; done
mkdir -p "$app/Contents/MacOS"
cp "$build/Flip" "$app/Contents/MacOS/Flip"
cp "$here/Info.plist" "$app/Contents/Info.plist"
codesign --force --sign "${identity:--}" --identifier local.dotfiles.flip "$app"

echo "Installed $app"
if [ "${1:-}" = "--open" ]; then
  open "$app"
fi
