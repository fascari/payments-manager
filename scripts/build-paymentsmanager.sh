#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# usage: build-paymentsmanager.sh [dest] [arm64|x86_64|universal] [engine]
# With an engine binary, the app carries it in Contents/Helpers and shows its own
# menu bar item. PM_VERSION and PM_BUILD stamp the version shown in About.
dest=${1:-$PWD/bin/PaymentsManager.app}
target=${2:-$(uname -m)}
engine=${3:-}
version=${PM_VERSION:-dev}
build=${PM_BUILD:-$(date -u +%Y%m%d.%H%M%S)}
work=$(mktemp -d "$(dirname "$dest")/.paymentsmanager-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/PaymentsManager.app"
iconset="$work/PaymentsManager.iconset"
icon="$work/PaymentsManager.png"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
src=internal/payout/desktop/ui
cp "$src/Info.plist" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$app/Contents/Info.plist"
for strings in "$src"/*.lproj/InfoPlist.strings; do
  lang=$(basename "$(dirname "$strings")")
  mkdir -p "$app/Contents/Resources/$lang"
  cp "$strings" "$app/Contents/Resources/$lang/InfoPlist.strings"
done
swift scripts/generate-paymentsmanager-icon.swift "$icon"
for size in 16 32 128 256 512; do
  doubled=$((size * 2))
  sips -z "$size" "$size" "$icon" \
    --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$doubled" "$doubled" "$icon" \
    --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/PaymentsManager.icns"

build() {
  swiftc -target "$1-apple-macos12.0" -O -parse-as-library "$src"/*.swift -o "$2"
}
binary="$app/Contents/MacOS/PaymentsManager"
case $target in
  universal)
    build arm64 "$work/arm64"
    build x86_64 "$work/x86_64"
    lipo -create "$work/arm64" "$work/x86_64" -output "$binary"
    ;;
  arm64|x86_64) build "$target" "$binary" ;;
  *) exit 2 ;;
esac
if [ -n "$engine" ]; then
  mkdir -p "$app/Contents/Helpers"
  install -m 755 "$engine" "$app/Contents/Helpers/paymentsmanager"
  codesign --force --sign - "$app/Contents/Helpers/paymentsmanager"
fi
codesign --force --sign - "$app"
if [ -d "$dest" ]; then
  mv "$dest" "$work/previous"
fi
if ! mv "$app" "$dest"; then
  if [ -d "$work/previous" ]; then
    mv "$work/previous" "$dest"
  fi
  exit 1
fi
