#!/usr/bin/env bash
set -euo pipefail
sos=$1
d=$PWD/out/rings
mkdir -p "$d/o" "$d/app"
export LEAN_PATH="$d/o"
one() {
  local src=$1 m=$2
  lean -R "$src" -o "$d/o/$m.olean" -c "$d/app/${m,,}_lean.c" "$src/$m.lean"
}
for m in Fast Hex Sha512 Ed25519 Sha256 Signing; do one lean "$m"; done
one "$d" Fixture
one rings Transfer
one rings ViewProof
one rings RingsApp
lean -R rings rings/Check.lean
cp -r app/rt.c app/lean rings/app.json rings/main.c "$d/app/"
cp rings/app.json "$d/"
inc="$(lean --print-prefix)/include/lean"
cp "$inc/version.h" out/rings/app/lean/
# Without its comments (but the licence): the store takes at most 1 MB of source.
bun -e 'const s=await Bun.file(process.argv[1]).text(); const l=s.match(/\/\*[\s\S]*?\*\//)[0]; console.log(l+"\n"+s.replace(/\/\*[\s\S]*?\*\//g,"").replace(/^[ \t]*\/\/.*$/gm,"").replace(/\n{2,}/g,"\n"))' "$inc/lean.h" > out/rings/app/lean/lean.h
# Shorter names for the compiler's temporaries, for the same limit.
sed -i -E 's/\bv___x_([0-9]+)_\b/x\1/g; s/\blean_object\*/LO/g; s/^LEAN_EXPORT //; s/^[ \t]+//; /^$/d' out/rings/app/*_lean.c
echo 'typedef lean_object *LO;' >> out/rings/app/lean/lean.h
bun shrink.mjs out/rings/app
(cd "$d/app" && zip -qr ../lean-rings.zip .)
"$sos/tools/cc/badge-cc" "$d/app" -o "$d/app.wasm" --report
sha256sum "$d/app.wasm"
bun "$sos/sdk/c/tests/mock-host.ts" "$d/app.wasm" --trace --ticks 0 --keys "" --mock rings/mock.ts >"$d/test.log" 2>&1 || { grep -E 'rings:|PROBLEM|Error|fail' "$d/test.log" | tail -24 | cut -c1-270; exit 1; }
cp rings/view-check.mjs "$d/"
node "$d/sdk.mjs" "$d/test.log"
