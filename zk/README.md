# Lean ZK on a BP26 badge

An offline Groth16 verifier written in Lean 4 for the Helius Privacy Rings **transfer_confidential_1_2** circuit. No network calls, wallet permissions, pairing precompiles, external verifier or server verdict. Lean compiles to C and then to WebAssembly. The handwritten C host loads a public file, runs the Lean state machine across callbacks, draws the display and reads the timer.

## What the test means

The official Helius SPR SDK (0.10.1-alpha) requested a private transfer proof from the devnet prover for disposable test identities. The transaction was never submitted. The badge checks the proof against the supplied public input hash and the pinned verification key. It does not recompute that hash from a transaction, verify the attester, check settlement or establish that a payment landed. It does not generate the proof. This is executable verification in Lean, with tests, not a formal correctness proof of the verifier.

The circuit is the confidential signer variant with one input and two outputs. The confidential EdDSA variant with a commitment requires a different verifier. The fixed [Helius verification key](https://github.com/helius-labs/privacy-rings/blob/718cdda468f89066dcb30ae2fc1051f7fb584961/program-libs/interface/src/verifying_keys/transfer_confidential_1_2.rs) comes from the Apache-2.0 Privacy Rings project. The associated proving key SHA-256 is `c0b5c1a1081136911a6ad5496fb989ed26d85b09e983a4d5048cff96e0833d85`, matching the pinned SDK. The app stores public IC[0], IC[1], alpha, beta, gamma and delta in that order.

## Input and controls

Use the public output of the SDK's indexed prover, after its normal resolution checks. Concatenate these four byte arrays without lengths. No witness, private wallet, viewing key, transaction or credential belongs in this file.

| Offset | Bytes | Source |
| --- | --- | --- |
| 0 | 32 | resolution.publicInputHash |
| 32 | 64 | proof.a |
| 96 | 128 | proof.b |
| 224 | 64 | proof.c |

Each field is big endian. G2 uses imaginary then real for each coordinate. Use **uncompressed** SDK results. The SDK has already negated A. A compressed on-chain instruction will not work. The SHA-256 of the local 288-byte test vector is `991afc5911037cca4a835c4312315933d8041d10d4fe1a3e996a92790689ad35`.

To create a fresh vector in an existing **devnet** SDK test, supply an already synced disposable wallet and local authority for this shape. The SDK has to select one input and two outputs. The following only builds a transaction. It never submits it.

```js
import {capture} from './zk/fixture.mjs'
import {buildTransferTransaction} from '@heliuslabs/spr'
import {writeFileSync} from 'node:fs'
const test = capture(authority)
await buildTransferTransaction({client, wallet, keys:test.keys, feePayer, recipient, amount:10000n})
writeFileSync('proof.bin', test.read(), {flag:'wx'})
```

From a Windows PowerShell prompt, supply the port and the directory containing the verifier artifact from the Rings workflow.

```powershell
.\zk\install.ps1 -Port COM4 -Folder .\out\zk -PublicProof .\proof.bin
```

On the badge open **Apps → Lean ZK** and press **SELECT**. **RIGHT** changes the lowest bit of the public input. **LEFT** from Original swaps the two valid G1 points A and C. These controls exercise the pairing check. **CANCEL** stops a running test or returns to the menu. Inputs are changed only in memory. Restarting always restores Original.

## Verification

- `params.mjs` regenerates `Field.lean` from fixed curve parameters and the public key. No proving or test data enters this step.
- `Field.lean` implements Montgomery arithmetic using eight 32-bit limbs with UInt64 intermediate products.
- `Pairing.lean` implements the extension fields, homogeneous point operations and line evaluation for the optimal Ate pairing.
- `Verify.lean` checks canonical encodings, curve membership, G2 subgroup membership, and computes IC[0] + input × IC[1]. It rejects infinity in the input points and an identity public-input accumulator. The four-pair Miller loop includes the two Frobenius corrections. For the nonzero product f, raising f to (p⁶+1)/r and checking membership in Fp6 gives the same pass/fail test as raising f to (p¹²−1)/r and comparing with one. A simultaneous power table keeps this step small.
- `check.mjs` is a separate reference for the test vector using @noble/curves 2.5.2. Run `node zk/check.mjs proof.bin` in an environment containing that dependency. It expects one acceptance and two rejections. Neither this reference nor any Node runtime is used by the badge.
- `node zk/wasm-test.mjs out/zk/app.wasm proof.bin` exercises the compiled binary using a small file and UI host. This test has no network or cryptography APIs. It checks a valid proof, two full-length rejections and malformed encodings.
- `build.sh` builds with Lean 4.36 and the pinned Solana OS WASI tools in the Rings workflow. The separate app ID is `lean-zk`. The source ZIP excludes proof.bin. The on-screen time starts just before Lean reads the proof and ends with its verdict. It includes scheduling, progress drawing and callback overhead, excluding boot and USB transfer.
