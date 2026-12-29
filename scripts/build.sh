#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
app="${1:-$PWD/build/BetterTextEdit.app}"
case "${app:A}/" in
  "$PWD/build/reference-46/"*|"$PWD/build/performance-0.9.9/"*)
    echo "Build 46 is frozen. Choose a new output directory." >&2
    exit 2 ;;
esac
if [[ "${app:A}" == "$PWD/build/"[0-9]*.[0-9]*.[0-9]*-[0-9]*/BetterTextEdit.app && -e "$app" ]]; then
  echo "This archived build already exists. Choose a new output directory." >&2
  exit 2
fi
# Keep local Cargo, rustup and checkout paths out of release panic strings.
if [[ -n "${CARGO_ENCODED_RUSTFLAGS:-}" ]]; then
  export CARGO_ENCODED_RUSTFLAGS="${CARGO_ENCODED_RUSTFLAGS}"$'\x1f'"--remap-path-prefix=$HOME=~"
else
  export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=~"
fi
cargo build --locked --offline --release --target aarch64-apple-darwin
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
legal="$app/Contents/Resources/Licenses"
mkdir -p "$legal/assets"
cp LICENSE LICENSING.md THIRD_PARTY_NOTICES.md TRADEMARKS.md "$legal/"
cp assets/LICENSE "$legal/assets/"
rust_notices="$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html"
if [[ -f "$rust_notices" ]]; then
  cp "$rust_notices" "$legal/Rust-Standard-Library.html"
else
  echo "Rust library notices missing. Include them before distribution." >&2
fi
cp assets/Light.icns assets/Dark.png assets/Light.png "$app/Contents/Resources/"
python3 scripts/localize.py "$app/Contents/Resources"
cp scripts/bte scripts/bte-raycast.sh "$app/Contents/Resources/"
cp native/Info.plist "$app/Contents/Info.plist"
cp target/aarch64-apple-darwin/release/cooltextedit "$app/Contents/MacOS/BetterTextEdit"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
file "$app/Contents/MacOS/BetterTextEdit"

if [[ "${CT_SKIP_BUDGETS:-0}" == 1 ]]; then
  echo "Performance budgets explicitly skipped" >&2
else
  python3 scripts/perf_check.py "${app:A}"
fi
