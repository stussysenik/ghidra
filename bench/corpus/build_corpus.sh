#!/usr/bin/env sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
src_dir="$script_dir/src"
out_dir="$script_dir/generated"

mkdir -p "$out_dir"

zig build-exe "$src_dir/hello.zig" \
    -target x86_64-linux-musl \
    -OReleaseFast \
    -fno-strip \
    -femit-bin="$out_dir/hello"

zig build-exe "$src_dir/branchy.zig" \
    -target x86_64-linux-musl \
    -OReleaseFast \
    -fno-strip \
    -femit-bin="$out_dir/branchy"

zig build-exe "$src_dir/scanner.zig" \
    -target x86_64-linux-musl \
    -OReleaseFast \
    -fno-strip \
    -femit-bin="$out_dir/scanner"

zig build-lib "$src_dir/libexports.zig" \
    -target x86_64-linux-musl \
    -OReleaseFast \
    -fno-strip \
    -dynamic \
    -femit-bin="$out_dir/libexports.so"
