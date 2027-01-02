#!/usr/bin/env bash
set -euo pipefail
sos=$1
d=$PWD/out/zk
mkdir -p "$d/o" "$d/app"
export LEAN_PATH="$d/o"
one() {
  local src=$1 m=$2
  lean -R "$src" -o "$d/o/$m.olean" -c "$d/app/${m,,}_lean.c" "$src/$m.lean"
}
for m in Hex; do one lean "$m"; done
one zk Field
one zk Pairing
one zk Verify

cp -r app/rt.c app/lean zk/app.json zk/main.c "$d/app/"
cp zk/app.json "$d/"
inc="$(lean --print-prefix)/include/lean"
cp "$inc/version.h" out/zk/app/lean/
# Without its comments (but the licence): the store takes at most 1 MB of source.
bun -e 'const s=await Bun.file(process.argv[1]).text(); const l=s.match(/\/\*[\s\S]*?\*\//)[0]; console.log(l+"\n"+s.replace(/\/\*[\s\S]*?\*\//g,"").replace(/^[ \t]*\/\/.*$/gm,"").replace(/\n{2,}/g,"\n"))' "$inc/lean.h" > out/zk/app/lean/lean.h
# Shorter names for the compiler's temporaries, for the same limit.
sed -i -E 's/\bv___x_([0-9]+)_\b/x\1/g; s/\blean_object\*/LO/g; s/^LEAN_EXPORT //; s/^[ \t]+//; /^$/d' out/zk/app/*_lean.c
echo 'typedef lean_object *LO;' >> out/zk/app/lean/lean.h
bun shrink.mjs out/zk/app
(cd "$d/app" && zip -qr ../lean-zk.zip .)
"$sos/tools/cc/badge-cc" "$d/app" -o "$d/app.wasm" --report
sha256sum "$d/app.wasm"
