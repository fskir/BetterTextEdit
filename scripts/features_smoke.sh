#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --locked --offline --release --target aarch64-apple-darwin
mkdir -p build/feature-tests
export CFFIXED_USER_HOME="$(mktemp -d "$PWD/build/feature-tests/test-home.XXXXXX")"
mkdir -p "$CFFIXED_USER_HOME/Library/Application Support" "$CFFIXED_USER_HOME/Library/Preferences"
function build_probe {
    app="build/feature-tests/$1.app"
    mkdir -p "$app/Contents/MacOS"
    cp native/Info.plist "$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$2" "$app/Contents/Info.plist"
    clang -fobjc-arc -Wno-deprecated-declarations -Iinclude -Inative -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers \
        "scripts/$1.m" target/aarch64-apple-darwin/release/libcooltextedit.a -o "$app/Contents/MacOS/BetterTextEdit"
    codesign --force -s - "$app"
}
build_probe onboarding_smoke local.ct.onboarding99
"$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES
build_probe opening_smoke local.ct.opening94
"$app/Contents/MacOS/BetterTextEdit"
build_probe integration_smoke local.ct.integration92
"$app/Contents/MacOS/BetterTextEdit"
build_probe series_smoke local.ct.series
"$app/Contents/MacOS/BetterTextEdit"
build_probe search_regression local.bte.audit192.search
for scenario in functional regex diff bulk; do
    "$app/Contents/MacOS/BetterTextEdit" "$scenario"
done
build_probe recovery_regression local.bte.audit192.recovery
"$app/Contents/MacOS/BetterTextEdit" "$CFFIXED_USER_HOME"
build_probe external_smoke local.bte.audit192.external
"$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES
build_probe diff_large_smoke local.bte.audit192.diff
"$app/Contents/MacOS/BetterTextEdit"
if [[ "${CT_EXTENDED_CHECKS:-0}" == 1 ]]; then
    "$app/Contents/MacOS/BetterTextEdit" 100
    "$app/Contents/MacOS/BetterTextEdit" 100 long
    build_probe interaction_smoke local.bte.audit192.interaction
    "$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES -RestoreSession NO -RestoreDrafts NO
    files=()
    for i in {1..10}; do
        file="$CFFIXED_USER_HOME/batch-$i.txt"
        printf '%s' "${file:t}" > "$file"
        files+=("$file")
    done
    CT_TEST_BATCH_LAUNCH=1 "$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES -RestoreSession NO -RestoreDrafts NO "${files[@]}" "$files[1]"
    build_probe lifecycle local.bte.audit192.lifecycle
    "$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES
fi
build_probe features_smoke local.ct.featuretest
"$app/Contents/MacOS/BetterTextEdit"
build_probe session_smoke local.ct.sessiontest64
PHASE=start "$app/Contents/MacOS/BetterTextEdit"
PHASE=crash "$app/Contents/MacOS/BetterTextEdit" || test $? = 33
PHASE=recover "$app/Contents/MacOS/BetterTextEdit"
build_probe compact_tabs_smoke local.ct.compact66
"$app/Contents/MacOS/BetterTextEdit"
"$app/Contents/MacOS/BetterTextEdit" --expect-off
