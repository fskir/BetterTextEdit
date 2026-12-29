#!/bin/zsh
# Run from any directory. AppKit probes open temporary windows on this Mac.
set -euo pipefail
cd "${0:A:h:h}"
export MACOSX_DEPLOYMENT_TARGET=26.0
version=$(plutil -extract CFBundleShortVersionString raw native/Info.plist)
build=$(plutil -extract CFBundleVersion raw native/Info.plist)
cargo_version=$(cargo metadata --offline --locked --format-version 1 --no-deps | python3 -c 'import json,sys; print(json.load(sys.stdin)["packages"][0]["version"])')
[[ "$version" == "$cargo_version" ]] || { echo "Cargo $cargo_version disagrees with Info.plist $version" >&2; exit 1; }
first=$(awk '/^### [0-9]/{print; exit}' CHANGELOG.md)
[[ "$first" == "### $version · Build $build — "* ]] || { echo "Expected $version build $build at the top of CHANGELOG.md" >&2; exit 1; }
grep -Fq "| Local development | **$version · Build $build** |" CHANGELOG.md || { echo "Update the development version in CHANGELOG.md" >&2; exit 1; }
logs="build/checks/$version-$build"
mkdir -p "$logs"
cargo test --locked --offline --lib
CT_SKIP_BUDGETS=1 zsh scripts/build.sh
export CFFIXED_USER_HOME="$(mktemp -d "$PWD/$logs/test-home.XXXXXX")"
mkdir -p "$CFFIXED_USER_HOME/Library/Application Support" "$CFFIXED_USER_HOME/Library/Preferences"
for test in editor_smoke roadmap_smoke rc_smoke settings_smoke alignment_smoke metadata_smoke encoding_smoke perf_ruler refined_smoke perf_smoke; do
    clang -fobjc-arc -Wno-deprecated-declarations -Iinclude -Inative -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers \
        "scripts/$test.m" target/aarch64-apple-darwin/release/libcooltextedit.a -o "$logs/$test"
    "$logs/$test" -ApplePersistenceIgnoreState YES >"$logs/$test.log" 2>&1 || { tail -20 "$logs/$test.log"; exit 1; }
    echo "$test passed"
done
for test in features_smoke language_smoke; do
    zsh "scripts/$test.sh" >"$logs/$test.log" 2>&1 || { tail -20 "$logs/$test.log"; exit 1; }
    echo "$test passed"
done
echo "BetterTextEdit $version ($build) passed. Logs in $logs."
