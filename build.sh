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
curl -fsSL --retry 3 https://raw.githubusercontent.com/Lean-Client/lean-Solana-client/2cfd4ace3d3f60ac24d031bf961a4073781c4d07/tests/blocks/mainnet-set-474338900-416.shreds -o out/capture.bin
bun capture.mjs out/capture.bin out/app/capture.c out/mainnet.bin
mv out/capture.bin out/olean/test-shreds.bin
one Recover
one Offline
one Fast
one Slot
one Hex & h=$!; one Sha512 & s=$!
wait $h; wait $s
one Sha256 & t=$!
one Ed25519; one Signing; wait $t; one Wallet; one Replay & r=$!; one Svm; wait $r; one Badge
lean -R lean lean/Reference.lean & ref=$!
inc="$(lean --print-prefix)/include/lean"
cp "$inc/version.h" out/app/lean/
# Without its comments (but the licence): the store takes at most 1 MB of source.
bun -e 'const s=await Bun.file(process.argv[1]).text(); const l=s.match(/\/\*[\s\S]*?\*\//)[0]; console.log(l+"\n"+s.replace(/\/\*[\s\S]*?\*\//g,"").replace(/^[ \t]*\/\/.*$/gm,"").replace(/\n{2,}/g,"\n"))' "$inc/lean.h" > out/app/lean/lean.h
# Shorter names for the compiler's temporaries, for the same limit.
sed -i -E 's/\bv___x_([0-9]+)_\b/x\1/g; s/\blean_object\*/LO/g; s/^LEAN_EXPORT //; s/^[ \t]+//; /^$/d' out/app/*_lean.c
echo 'typedef lean_object *LO;' >> out/app/lean/lean.h
bun shrink.mjs out/app
# A separate install with no wallet or network capability.
mkdir -p out/shreds/app
cp -r out/app/{lean,rt.c,recover_lean.c} shreds/{main.c,app.json} out/shreds/app/
mv out/app/{offline_lean.c,capture.c} out/shreds/app/
cp shreds/app.json out/shreds/
"$sos/tools/cc/badge-cc" out/shreds/app -o out/shreds/app.wasm --report
cp -r out/app out/checked
sed -i '/#define NDEBUG/d' out/checked/lean/config.h
failed() { grep -hE 'error|undefined' out/app.txt out/checked.txt | sed 's/.*undefined/undefined/' | sort | uniq -c; exit 1; }
"$sos/tools/cc/badge-cc" out/checked -o out/checked.wasm -q > out/checked.txt 2>&1 & checked=$!
"$sos/tools/cc/badge-cc" out/app -o out/app.wasm --aot out/app.aot --report 2> out/app.txt || failed
wait $checked || failed
wait $ref || { echo "a check in Reference.lean failed"; exit 1; }
cp app/app.json out/app.json
ls -l out/*.wasm out/app.aot out/app/*_lean.c

echo "source: $(cat $(find out/app -type f) | wc -c) bytes in $(find out/app -type f | wc -l) files"
