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
for m in Fast Hex Sha512 Ed25519 Sha256; do one lean "$m"; done
one "$d" Fixture
one rings Transfer
one rings RingsApp
lean -R rings rings/Check.lean
