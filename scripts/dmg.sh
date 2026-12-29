#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/BetterTextEdit.app}
out=build/publish
mkdir -p "$out"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" == <->.<->.<-> ]] || { echo "Invalid app version: $version" >&2; exit 1; }
vol="BetterTextEdit-$version"
dmg="$out/$vol-arm64.dmg"
[[ ! -e "$dmg" ]] || { echo "Already exists: $dmg" >&2; exit 1; }
mount="/Volumes/$vol"
[[ ! -e "$mount" ]] || { echo "Eject $mount first"; exit 1; }
image=$(mktemp -d "$PWD/$out/pack.XXXXXX")/stage.dmg
clang -framework AppKit scripts/dmg_background.m -o "$out/bg"
"$out/bg" "$version"
hdiutil create -size 32m -fs HFS+ -volname "$vol" "$image"
hdiutil attach -nobrowse -noautoopen "$image" -mountpoint "$mount"
trap 'hdiutil detach "$mount"' EXIT
ditto "$app" "$mount/BetterTextEdit.app"
ln -s /Applications "$mount/Applications"
mkdir "$mount/.background"
cp "$out/install.tiff" "$mount/.background/"
clang -Wno-deprecated-declarations -framework CoreServices scripts/dmg_alias.c -o "$out/alias"
"$out/alias" "$mount/.background/install.tiff" | python3 scripts/dmg_layout.py "$mount/.DS_Store"
test -s "$mount/.DS_Store"
hdiutil detach "$mount"
trap - EXIT
hdiutil convert "$image" -format UDZO -o "$dmg"
codesign --sign - "$dmg"
hdiutil verify "$dmg"
codesign --verify --strict "$dmg"
