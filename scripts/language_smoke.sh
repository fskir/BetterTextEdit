#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
app=build/language-tests/Probe.app
mkdir -p "$app/Contents/MacOS"
cp native/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.ct.translationprobe "$app/Contents/Info.plist"
python3 scripts/localize.py "$app/Contents/Resources"
clang -fobjc-arc -Iinclude -Inative -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers scripts/language_smoke.m target/aarch64-apple-darwin/release/libcooltextedit.a -o "$app/Contents/MacOS/BetterTextEdit"
codesign -f -s - "$app"
prev=auto
for lang in ru es fr de it pt-BR zh-Hans ja ko en auto auto; do
    EXPECT_LANGUAGE="$prev" NEXT_LANGUAGE="$lang" "$app/Contents/MacOS/BetterTextEdit"
    prev=$lang
done
