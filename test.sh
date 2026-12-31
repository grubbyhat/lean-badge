#!/usr/bin/env bash
# Makes whole payments on Solana OS's fake badge with a fake Solana, for both
# builds at the same time: test.sh <solana-os checkout>.
set -uo pipefail
cd "$(dirname "$0")"
sos=$(cd "$1" && pwd)
one() { bun "$sos/sdk/c/tests/mock-host.ts" "out/$1.wasm" --trace --ticks 0 --keys "" --mock test/wallet-mock.ts > "out/$1-$2.log" 2>&1; }
one app pay & a=$!
one checked pay & b=$!
FRESH=1 one app fresh & c=$!
FRESH=1 one checked fresh & d=$!
rc=0; for p in $a $b $c $d; do wait $p || rc=1; done
for l in out/*-pay.log out/*-fresh.log; do
  echo "== $l"; grep -E '^ok ' "$l"
  grep -A3 'PROBLEM' "$l" | cut -c1-700 | head -40; tail -1 "$l" | cut -c1-300
done | tee out/test.txt
exit $rc
