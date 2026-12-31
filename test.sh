#!/usr/bin/env bash
# Runs out/app.wasm on Solana OS's fake badge and checks what Lean answered.
set -euo pipefail
cd "$(dirname "$0")"
sos=$(cd "$1" && pwd)
run() { bun "$sos/sdk/c/tests/mock-host.ts" out/app.wasm --trace --keys "$1" > "out/$2.log" 2>&1 || { tail -40 "out/$2.log"; exit 1; }; }
want() { if grep -qF -- "$2" "out/$1.log"; then echo "ok    $1: $2"; else echo "FAIL  $1: $2"; tail -60 "out/$1.log"; exit 1; fi; }

run select first
want first "lean selftest ok"
want first "Lean is running"
h=$(printf 'Lean 1' | sha256sum | cut -c1-64)
want first "${h:0:32}"
want first "${h:32:32}"

run up,up,down,select second
h=$(printf 'Lean 4' | sha256sum | cut -c1-64)
want second "${h:0:32}"
want second "${h:32:32}"

run right,right proof
want proof "Proved by Lean"

# 300 rounds: memory must not grow, and the count must still be right.
keys=$(yes 'select,left,right,up' | head -300 | paste -sd,)
run "$keys" long
h=$(printf 'Lean 1197' | sha256sum | cut -c1-64)
want long "${h:0:32}"
grep -oE 'key 4: [0-9]+ ms, [0-9]+ objects' out/long.log | grep -oE '[0-9]+ objects' | sort | uniq -c
[ "$(grep -oE 'key 4: [0-9]+ ms, [0-9]+ objects' out/long.log | grep -oE '[0-9]+ objects' | sort -u | wc -l)" = 1 ] || { echo "FAIL  memory grows"; exit 1; }
echo "ok    long: memory stays the same after 1200 presses"
