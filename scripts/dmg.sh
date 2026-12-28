#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/BetterTextEdit.app}
out=build/publish
mkdir -p "$out"
codesign --verify --deep --strict "$app"
vol=BetterTextEdit-1.0.0
mount="/Volumes/$vol"
[[ ! -e "$mount" ]] || { echo "Eject $mount first"; exit 1; }
image=$(mktemp -d "$PWD/$out/pack.XXXXXX")/stage.dmg
clang -framework AppKit scripts/dmg_background.m -o "$out/bg"
"$out/bg"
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
dmg="$out/BetterTextEdit-1.0.0-arm64.dmg"
hdiutil convert "$image" -format UDZO -o "$dmg"
codesign --sign - "$dmg"
hdiutil verify "$dmg"
codesign --verify --strict "$dmg"
