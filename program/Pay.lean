import LeanSVM.Runtime
import LeanSVM.Rodata
import LeanSVM.Input
import LeanSVM.Math
import LeanSVM.CPI
/-
The payment, as a Solana program: written in Lean, built with lean-svm.
It passes SOL from the one who signs to the one they name, and never holds any.

Accounts: 0 `[writable, signer]` who pays, 1 `[writable]` who is paid, 2 the system program.
Instruction: the amount in lamports, 8 bytes, least significant first.
-/
open LeanSVM

namespace Pay

def entrypoint (input : Ptr) : SolanaM Unit := do
  let (payer, payee, system, ix, _self) ← Input.parse3 input
  -- Did the payer sign?
  let signed ← AccountView.isSigner payer
  SolanaM.require signed Err.missingRequiredSignature
  -- Is it Solana's own system program that will move the SOL? Its address is 32 zeros.
  let k := AccountView.keyPtr system
  let k0 ← loadU64 k 0
  let k1 ← loadU64 k 8
  let k2 ← loadU64 k 16
  let k3 ← loadU64 k 24
  SolanaM.require ((k0 ||| k1 ||| k2 ||| k3) == 0) Err.invalidArgument
  -- How much?
  SolanaM.require (ix.len == 8) Err.invalidInstructionData
  let amount ← loadU64 ix.ptr 0
  -- Is there enough?
  let has ← AccountView.lamports payer
  SolanaM.require (has >= amount) Err.insufficientFunds
  let had ← AccountView.lamports payee
  -- Ask Solana to move it
  CPI.systemTransfer system payer payee amount
  -- Did exactly that much arrive?
  let now ← AccountView.lamports payee
  SolanaM.require (now - had == amount) Err.invalidArgument
  log "Paid by a Lean program"

end Pay
