#!/bin/bash
# Build-time only. The installed app embeds the JS resource and needs no CLI.
set -euo pipefail
cd "$(dirname "$0")/.."
dst="$PWD/.build/prologue"
archive="${PROLOGUE_SDK_TGZ:-$dst/prologue-sdk-0.1.0-rc.4.tgz}"
expected=af3a98e324e7c0cfb935c57724457962a43cd3f19a3d2c9d97efdcbd2e4a8b93
[[ -f "$archive" && "$(shasum -a 256 "$archive" | cut -d ' ' -f1)" == "$expected" ]] || {
    echo "Set PROLOGUE_SDK_TGZ to the @prologue/sdk 0.1.0-rc.4 build documented in README.md (SHA-256 $expected)." >&2
    exit 1
}
mkdir -p "$dst"
scratch=$(mktemp -d "$dst/build.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
sdk="$scratch/node_modules/@prologue/sdk"
mkdir -p "$sdk"
tar -xzf "$archive" -C "$sdk" --strip-components=1
cp Prologue/*.js "$scratch/"
build="${ESBUILD:-esbuild}"
[[ "$("$build" --version)" == 0.28.2 ]] || { echo "Expected esbuild 0.28.2" >&2; exit 1; }
"$build" "$scratch/runtime.js" --bundle --target=safari17 --format=iife --minify --outfile="$scratch/prologue.js"
mv "$scratch/prologue.js" "$dst/prologue.js"
if [[ "${1:-}" == --probe ]]; then
    "$build" "$scratch/probe.js" --bundle --target=safari17 --format=iife --outfile="$dst/probe.js"
    swiftc -swift-version 6 Prologue/probe.swift -o "$dst/probe"
    "$dst/probe" "$dst/probe.js"
fi
