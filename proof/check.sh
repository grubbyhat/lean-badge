#!/usr/bin/env bash
# Run at repository root with the pinned Lean release. No extra dependencies.
set -euo pipefail
lean --version | grep -F 'version 4.36.0'
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
export LEAN_PATH="$d"
for m in Recover Fast Slot; do
  lean -R lean -o "$d/$m.olean" "lean/$m.lean"
done
for m in Algebra Bytes Groups Block; do
  echo "Checking $m"
  timeout 75 lean -j 2 -R proof -o "$d/$m.olean" "proof/$m.lean" | tee "$d/$m.log"
done
grep -F "'Reconstruction.whole_block' depends on axioms" "$d/Block.log" >/dev/null
if grep -w 'sorryAx' "$d"/*.log; then
  echo 'Proof contains an unfinished goal' >&2
  exit 1
fi
