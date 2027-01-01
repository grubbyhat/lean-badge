#!/usr/bin/env bash
set -eu
d=$(mktemp -d)
export LEAN_PATH="$d"
for m in Recover Fast Slot; do lean -R lean -o "$d/$m.olean" lean/$m.lean; done
for m in Algebra Bytes Groups Block; do
  if test -f proof/$m.lean; then lean -R proof -o "$d/$m.olean" proof/$m.lean; fi
done
