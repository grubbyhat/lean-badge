#!/usr/bin/env bash
# Builds the badge app: build.sh <solana-os checkout>. Needs lean on PATH and
# the toolchain from solana-os/tools/cc/fetch.sh. Makes out/app.wasm for the
# badge and out/checked.wasm, the same with Lean's internal checks on.
set -euo pipefail
cd "$(dirname "$0")"
sos=$(cd "$1" && pwd)
rm -rf out && mkdir -p out && cp -r app out/app
lean --version | tee out/version.txt
grep -q "4.36.0" out/version.txt
mkdir out/olean
export LEAN_PATH="$PWD/out/olean"
one() { lean -R lean -o "out/olean/$1.olean" -c "out/app/$(echo "$1" | tr A-Z a-z)_lean.c" "lean/$1.lean"; }
one Fast
one Hex & h=$!; one Sha512 & s=$!
wait $h; wait $s
one Sha256 & t=$!
one Ed25519; one Signing; wait $t; one Wallet; one Badge
inc="$(lean --print-prefix)/include/lean"
cp "$inc/lean.h" "$inc/version.h" out/app/lean/
cp -r out/app out/checked
sed -i '/#define NDEBUG/d' out/checked/lean/config.h
undefined() { # every missing name at once, not the linker's first 20
  tc="$sos/tools/cc/.toolchain/wasi-sdk"
  flags=$(sed 's/#.*//' "$sos/sdk/c/toolchain/cflags" "$sos/sdk/c/toolchain/ldflags" | tr -d ' ')
  (cd "$1" && "$tc/bin/clang" $flags -w -Wl,-error-limit=0 "--sysroot=$tc/share/wasi-sysroot" "-I$sos/sdk/c/include" -I. *.c -o /dev/null 2>&1 | grep -oE 'undefined symbol: .*' | sort | uniq -c)
  exit 1
}
"$sos/tools/cc/badge-cc" out/checked -o out/checked.wasm -q > out/checked.txt 2>&1 & checked=$!
"$sos/tools/cc/badge-cc" out/app -o out/app.wasm --aot out/app.aot --report 2> out/app.txt || undefined out/app
wait $checked || { cat out/checked.txt; undefined out/checked; }
cp app/app.json out/app.json
ls -l out/*.wasm out/app.aot out/app/*_lean.c
