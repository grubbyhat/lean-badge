#!/usr/bin/env bash
# Builds the badge app: build.sh <solana-os checkout>. Needs lean on PATH and
# the toolchain from solana-os/tools/cc/fetch.sh. Makes out/app.wasm.
set -euo pipefail
cd "$(dirname "$0")"
sos=$(cd "$1" && pwd)
rm -rf out && mkdir -p out && cp -r app out/app
lean --version
grep -q "4.36.0" <(lean --version)
lean -c out/app/badge_lean.c Badge.lean
inc="$(lean --print-prefix)/include/lean"
cp "$inc/lean.h" "$inc/version.h" out/app/lean/
"$sos/tools/cc/badge-cc" out/app -o out/app.wasm --aot out/app.aot --report
cp app/app.json out/app.json
ls -l out/app.wasm out/app.aot out/app/badge_lean.c
