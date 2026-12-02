#!/bin/bash
# Builds "Movable Windows.app" into ./build and (with --install) copies it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release -Xswiftc -Osize
APP="build/Movable Windows.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MovableWindows "$APP/Contents/MacOS/MovableWindows"
strip -x "$APP/Contents/MacOS/MovableWindows"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Sign with a stable identity if you have one, so macOS keeps the Accessibility
# permission across rebuilds. Falls back to ad-hoc signing.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -p codesigning -v 2>/dev/null | grep -m1 -oE '[0-9A-F]{40}' || true)}"
codesign --force --deep --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x MovableWindows 2>/dev/null || true
  rm -rf "/Applications/Movable Windows.app"
  cp -R "$APP" /Applications/
  open "/Applications/Movable Windows.app"
  echo "Installed to /Applications and launched."
fi
