#!/usr/bin/env bash
# Runs the app on Solana OS's fake badge and checks what Lean answered:
# test.sh <solana-os checkout>. Both builds, at the same time.
set -euo pipefail
cd "$(dirname "$0")"
sos=$(cd "$1" && pwd)
one() {
  local b=$1
  run() { bun "$sos/sdk/c/tests/mock-host.ts" "out/$b.wasm" --trace --keys "$1" > "out/$b-$2.log" 2>&1 || { tail -40 "out/$b-$2.log"; return 1; }; }
  want() { if grep -qF -- "$2" "out/$b-$1.log"; then echo "ok    $b $1: $2"; else echo "FAIL  $b $1: $2"; tail -60 "out/$b-$1.log"; return 1; fi; }
  local h
  run select first; want first "lean selftest ok"; want first "Lean is running"
  h=$(printf 'Lean 1' | sha256sum | cut -c1-64); want first "${h:0:32}"; want first "${h:32:32}"
  run up,up,down,select second
  h=$(printf 'Lean 4' | sha256sum | cut -c1-64); want second "${h:0:32}"; want second "${h:32:32}"
  run right,right,right proof; want proof "Proved by Lean"
  # Signing, 6 times: right, and no memory left behind.
  SIGN=6 bun "$sos/sdk/c/tests/mock-host.ts" "out/$b.wasm" --trace --ticks 0 --keys "" --mock test/sign-mock.ts > "out/$b-sign.log" 2>&1 || { tail -40 "out/$b-sign.log"; return 1; }
  want sign "Lean is signing"; want sign "Signed by Lean"
  echo "ok    $b sign: $(bun test/sign-check.ts "out/$b-sign.log" 6)" || return 1
  local left; left=$(grep -oE 'of it Lean, [0-9]+ objects' "out/$b-sign.log" | sort | uniq -c)
  echo "      $b after each signature: $left"
  [ "$(echo "$left" | awk '{print $1}')" = 6 ] || { echo "FAIL  $b signing leaves memory behind"; return 1; }
  # 1200 presses: the count must still be right and memory must not grow.
  run "$(printf 'select,left,right,up,%.0s' $(seq 300))" long
  h=$(printf 'Lean 1197' | sha256sum | cut -c1-64); want long "${h:0:32}"; want long "${h:32:32}"
  local objs; objs=$(grep -oE 'key 4: [0-9]+ ms, [0-9]+ objects' "out/$b-long.log" | grep -oE '[0-9]+ objects' | sort | uniq -c)
  echo "      $b objects after each SELECT: $objs"
  [ "$(echo "$objs" | wc -l)" = 1 ] || { echo "FAIL  $b memory grows"; return 1; }
  [ "$(echo "$objs" | awk '{print $1}')" = 300 ] || { echo "FAIL  $b expected 300 presses"; return 1; }
  echo "ok    $b long: memory stays the same"
}
(one app) > out/test-app.txt 2>&1 & a=$!
(one checked) > out/test-checked.txt 2>&1 & c=$!
rc=0; wait $a || rc=1; wait $c || rc=1
cat out/test-app.txt out/test-checked.txt
exit $rc
