# Lean VM for the BP26 badge

Run [Vault](https://github.com/aeyakovenko/lean-svm/blob/ce47b2df0689be40bb9950b47df33e02362fba4d/Examples/Vault.lean) with two hidden simulated balances on the badge. The badge executes the program and generates an experimental proof for the private arithmetic along its successful path. A separate verifier reads the bytecode, replays the public instructions and checks the proof. No wallet access, storage, network permission, PC prover or Solana transaction.

## Try it

Open **Apps → Lean VM**. LEFT and RIGHT choose 37, 500 or 1,000,000 simulated lamports. SELECT starts a fresh run. CANCEL stops a run or returns from the result. The result remains on screen until you leave. SELECT on the result exports the public proof over serial. Leaving the result discards it.

To install the tested binary on Windows, extract the `vm` artifact from [the hardware build](https://github.com/grubbyhat/lean-badge/actions/runs/53358682435) into a folder called `badge`. Use the correct port for your badge in place of COM4. Close other serial tools.

```powershell
./vm/install.ps1 -Folder badge -CheckOnly
./vm/install.ps1 -Folder badge -Port COM4
```

On the finished result screen, run the following command and press SELECT when prompted. Keep the amount argument equal to your choice on the badge. Verification uses Node with no extra packages. The verifier reads the two Lean files under `lean/` as data.

```powershell
./vm/export.ps1 -Port COM4 -Path new-proof.bin
node vm/verify.mjs new-proof.bin 37
```

An interrupted export can be repeated from the same result. The collector requires all 386 frames and refuses to overwrite a file.

## Measured on BP26

| Simulated lamports | Run | Generate proof | Total |
| ---: | ---: | ---: | ---: |
| 37 | 1.812 s | 69.537 s | 71.349 s |
| 1,000,000 | 1.852 s | 69.409 s | 71.261 s |

Two separate runs of the USB-loaded, interpreted app. Timings use the badge clock. Run starts on SELECT and includes random input generation, VM setup and 95 executed instructions. Proof time starts at the transition into the private arithmetic protocol. Both include OS scheduling and screen updates and exclude USB export and external verification.

Both public proofs were exported over USB and accepted independently. Each rejected a different expected amount, truncation and 14 single-byte edits. The two exports have distinct nonces, input roots and challenge seeds.

## What gets checked

* [Svm.lean](../lean/Svm.lean) runs Vault's sBPF instructions in Lean 4. The owner is marked as a signer in simulated account memory. The two initial balances are X and 4,294,967,295 − X. The badge samples X large enough to pay the chosen public amount k. It checks the exit, log, instruction count and both updated balances.
* [Prove.lean](Prove.lean) specializes the private part of this trace to two 64-bit carry computations. One checks X − k for underflow. The other checks the credit for overflow. The setup makes successful examples by construction. The host provides random bytes, timing, display and USB.
* The prover uses an experimental [ZKBoo](https://eprint.iacr.org/2016/163)-style protocol. In each of 219 rounds the badge splits the input into three random XOR shares, computes masked carry shares and commits to the participants' views. SHA-256 binds the program and read-only data digests, public amount, nonce, exit code, path digest, input commitments and view transcript to the challenges. Two views per round open. The 185-byte header and 219 × 168-byte openings total 36,977 bytes.
* [verify.mjs](verify.mjs) checks the pinned bytecode and read-only data, symbolically executes the public path and checks the private branch predicates through the carry circuit. It expects two symbolic stores, the success log and exit zero. The public instructions are replayed by the verifier. Their execution on the physical badge cannot be authenticated by this proof.

## Limits

This is a fixed-path VM experiment. The circuit covers the hidden arithmetic of one successful Vault transfer. It cannot prove arbitrary programs. The verifier has no independently supplied balance commitment or authenticated state. The prover uses the same X across rounds, but the checker does not independently enforce that all rounds share a single X. The result cannot establish anything about a particular real balance, account signature or transfer. The code has no on-chain verifier, formal security proof or audit. Use simulated inputs only.

## Reproduce the build

[The VM workflow](../.github/workflows/vm.yml) builds Lean 4.36.0 code for interpreted WASM using the pinned Solana OS toolchain. With those tools, Bun and Node available on Linux, run `bash vm/build.sh /path/to/solana-os` from the repository root. The build runs [test.mjs](test.mjs) against the compiled app. This includes all three amounts, a repeat with fresh randomness, proof export and 60 rejection checks. The simulated clock is unsuitable for benchmarking.

The separate [program build](https://github.com/grubbyhat/lean-badge/actions/runs/53060764505) matched both Vault bytecode and read-only data to the embedded bytes. See [programs.yml](../.github/workflows/programs.yml) for the compiler invocation. The hardware build's app.wasm SHA-256 is `f21af68d7dc18f8806ba9201dc2f34b5c3c806675f979eee8d582375304449c5`.
