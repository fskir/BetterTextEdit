#!/bin/zsh
set -eu
# From project root, after a release build. Arguments: source tree, output directory, tests...
root=$1
out=$2
shift 2
mkdir -p "$out"
for name in "$@"; do
  xcrun clang -O2 -arch arm64 -mmacosx-version-min=26.0 -fobjc-arc -fblocks -Wno-deprecated-declarations \
    -I"$root/include" -I"$root/native" "scripts/$name.m" \
    "$root/target/aarch64-apple-darwin/release/libcooltextedit.a" \
    -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers -o "$out/$name"
done
