#!/bin/zsh
set -eu
if (( $# )); then export STRESS_JSON="${1:A}"; fi
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --locked --offline --release --target aarch64-apple-darwin
mkdir -p build/feature-tests
source <(sed -n '/^function build_probe/,/^}/p' scripts/features_smoke.sh)
export CFFIXED_USER_HOME="$(mktemp -d "$PWD/build/feature-tests/tab-stress.XXXXXX")"
trap 'rm -rf -- "$CFFIXED_USER_HOME"' EXIT
mkdir -p "$CFFIXED_USER_HOME/Library/Application Support" "$CFFIXED_USER_HOME/Library/Preferences"
build_probe tab_display_stress local.bte.tabstress
"$app/Contents/MacOS/BetterTextEdit" -ApplePersistenceIgnoreState YES
