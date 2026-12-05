#!/bin/bash
# Builds Scour.app (ad-hoc signed, Hardened Runtime) and optionally a .dmg.
#   ./build.sh            → build/Scour.app
#   ./build.sh --dmg      → also build/Scour-<version>.dmg + SHA256SUMS.txt
#   ./build.sh --install  → also copy to /Applications
# Environment: SCOUR_VERSION=x.y.z (default below), SCOUR_BUILD=<build number>.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${SCOUR_VERSION:-1.2.0}"
BUILD_NUM="${SCOUR_BUILD:-$(date +%Y%m%d%H%M)}"
OUT="build"
APP="$OUT/Scour.app"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: SCOUR_VERSION must be x.y.z" >&2; exit 1; }

echo "==> Compiling (release, universal)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Scour"

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Scour"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUM/" Packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Rendering icon"
ICONTMP="$(mktemp -d)"
trap 'rm -rf "$ICONTMP"' EXIT
swift scripts/make_icon.swift "$ICONTMP" >/dev/null
iconutil -c icns "$ICONTMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad-hoc, Hardened Runtime)"
codesign --force --deep --options runtime --timestamp=none \
  --entitlements Packaging/Scour.entitlements -s - "$APP"
codesign --verify --strict --verbose=1 "$APP"

if [[ "${1:-}" == "--dmg" ]]; then
  DMG="$OUT/Scour-$VERSION.dmg"
  echo "==> Creating $DMG"
  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  rm -f "$DMG"
  hdiutil create -volname "Scour" -srcfolder "$STAGE" -ov -format UDZO -fs APFS "$DMG" >/dev/null
  rm -rf "$STAGE"
  (cd "$OUT" && shasum -a 256 "Scour-$VERSION.dmg" > SHA256SUMS.txt)
  cat "$OUT/SHA256SUMS.txt"
fi

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to /Applications"
  rm -rf /Applications/Scour.app
  cp -R "$APP" /Applications/
  xattr -cr /Applications/Scour.app
fi

echo "Done: $APP"
