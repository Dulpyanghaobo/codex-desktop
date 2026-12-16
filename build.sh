#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Scripts/toolchain.sh
mode="${1:-release}"
flags=()
appName="SOMNIS Studio"
case "$mode" in
  debug|release) ;;
  ui-test) mode=debug; flags+=(-Xswiftc -DSTUDIO_UI_TESTING); appName="SOMNIS Studio QA" ;;
  *) echo "Usage: ./build.sh [release|debug|ui-test]" >&2; exit 64 ;;
esac
/usr/bin/xcrun swift build -c "$mode" ${flags[@]+"${flags[@]}"} --product SomnisStudio
bin="$(/usr/bin/xcrun swift build -c "$mode" --show-bin-path)"
mkdir -p dist .build/Icon.iconset
if [[ ! -f .build/AppIcon.icns || Scripts/Icon.swift -nt .build/AppIcon.icns ]]; then
  /usr/bin/xcrun swift Scripts/Icon.swift .build/Icon.iconset
  /usr/bin/iconutil -c icns .build/Icon.iconset -o .build/AppIcon.icns
fi
stage="$(mktemp -d "$PWD/dist/.package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
target="$PWD/dist/$appName.app"
app="$stage/$appName.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
executable="$app/Contents/MacOS/SomnisStudio"
cp "$bin/SomnisStudio" "$executable"
if [[ "$mode" == release ]]; then
  # SwiftPM's debug map includes absolute paths. Strip only the staged copy before signing.
  if /usr/bin/codesign -d "$executable" 2>/dev/null; then
    /usr/bin/codesign --remove-signature "$executable"
  fi
  /usr/bin/xcrun strip -S -x "$executable"
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp .build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
if [[ "$appName" == *QA ]]; then
  /usr/bin/plutil -replace CFBundleIdentifier -string studio.somnis.mac.qa "$app/Contents/Info.plist"
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict "$app"
if [[ -e "$target" ]]; then mv "$target" "$stage/last.app"; fi
if ! mv "$app" "$target"; then
  if [[ -e "$stage/last.app" ]]; then mv "$stage/last.app" "$target"; fi
  exit 1
fi
echo "Built $target"
