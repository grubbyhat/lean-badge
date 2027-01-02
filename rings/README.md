# Lean Rings

## Devnet viewing proof on the badge

Version 0.6.0 adds an experimental Schnorr proof of knowledge for the recipient viewing key of a Helius Privacy Rings output. It runs offline in the existing Lean Rings app. Its input is a saved, signed devnet receipt. Use only the dedicated disposable test viewer. Do not put real wallet keys on a badge.

Open **Apps → Lean Rings** with your paired devnet test inbox, route.bin and receipt.bin already loaded. From Private payment press **DOWN**. The badge checks the transaction signature and matches its output. Press **SELECT** to generate a proof with a random challenge or press **RIGHT** to enter a verifier's challenge first. Use 1 to 16 visible ASCII characters without spaces. SELECT on the finished result displays the public proof QR. CANCEL goes back, RIGHT prepares another proof. The original SELECT action on the payment page still reveals the private amount. No mainnet pairing or deployed relay is required for the proof.

| Physical BP26 test | Time to generate | Independent check |
| --- | ---: | --- |
| Random challenge 1 | 7.094 s | accepted |
| Random challenge 2 | 6.948 s | accepted |
| Verifier-chosen challenge | 6.794 s | accepted |

All three used the same real, finalized, encrypted devnet payment. Timings include obtaining randomness and running the 147-step prover with UI and scheduling overhead. They exclude loading the receipt, checking the sender signature, choosing the challenge, QR rendering and external verification. The largest observed callback used 659,440 of 2,000,000 WASM instructions. The Go/TypeScript SPR transfer prover did not run here. The [official transfer key](https://github.com/helius-labs/privacy-rings/blob/718cdda468f89066dcb30ae2fc1051f7fb584961/prover/server/prover/provingkeys/proving-keys.lock) for the separate one-input, two-output Groth16 test alone is 9,268,304 bytes. A streaming implementation would need a different design.

### What the proof establishes

The prover knows a scalar for the public X25519 viewing key in one encrypted output. The transcript binds the transaction signature, encrypted output, recipient and challenge. No plaintext amount, secret scalar, wallet seed or spending authority is in the proof. The app exports the finished public proof via QR and serial. It is linkable to the public recipient. The badge's ordinary app storage and variable-time arithmetic are unsuitable for production secrets.

This custom proof does not establish the amount, prove a successful decryption, give permission to spend or verify finality. It is separate from a [Privacy Rings transfer proof](https://github.com/helius-labs/privacy-rings/blob/718cdda468f89066dcb30ae2fc1051f7fb584961/docs/spec.md). The protocol does not accept this proof to authorize payments. The [Lean ZK app](../zk/README.md) separately verifies one specific Groth16 circuit. These tests are execution checks and make no formal security claim.

### Reproduce the check

Use a trusted, independently obtained devnet receipt and route. The verifier checks the signed transfer layout but does not consult a blockchain. Confirm the signature on devnet separately if settlement matters. Have the verifier issue a fresh unpredictable challenge and require that same challenge when checking. With a self-selected challenge a previously recorded proof can be replayed.

In a Node environment with @noble/curves 2.5.2, place view-check.mjs beside node_modules. Save the QR text unchanged to proof.txt and run the following with your chosen challenge.

```sh
node view-check.mjs receipt.bin route.bin proof.txt YourChallenge
```

Omit the final argument only for a self-challenge. The reference checks canonical prime-order points and scalar, the tag, the X25519 map, the exact transaction signature and the Schnorr equation. Its regression tests change the proof, signature, output index, recipient, ciphertext and challenge and require rejection. CI also generates two distinct proofs for an identical challenge on the compiled WASM with a mock signed transaction.

- [ViewProof.lean](ViewProof.lean) uses the fixed-base arithmetic from [Signing.lean](../lean/Signing.lean) and the [Schnorr proof of knowledge](https://www.rfc-editor.org/rfc/rfc8235.html) construction with application-specific encoding, plus-response convention and Fiat–Shamir domain separation. C supplies OS entropy, the verified public envelope, UI and timing.
- The statement is SHA-256 of the UTF-8 domain `LeanRings/view/devnet/v1`, the 64-byte transaction signature, 142-byte output envelope and 16-byte challenge. Typed challenges are right-padded with zero bytes.
- The challenge scalar is SHA-512 of domain, compressed Edwards public point, compressed commitment and statement, reduced little endian modulo the group order. The verifier checks sB = R + cA and (1 − y)u = 1 + y for the tagged Montgomery recipient u.
- The QR is `LR1:` followed by lowercase hex for the 16-byte challenge, 32-byte public point, 32-byte commitment and 32-byte response. The signed receipt and registered recipient are separate inputs. None of the hardware test files are committed.

## Private SOL on Solana devnet

Version 0.4.0 receives an encrypted output from a finalized [Helius Privacy Rings transfer](https://www.helius.dev/docs/privacy/guides/receive). The test used two disposable devnet identities. The recipient registry record uses the badge's public viewing key. No spending key is installed on the badge.

After delivery, **Private payment** opens by default. Press **SELECT** to see the amount, **CANCEL** to hide it or **RIGHT** from the sealed screen to switch to the memo inbox. The receiver displays the last imported output. It does not poll for new payments, track the spendable balance or deduplicate past receipts. The amount hides automatically after 45 seconds. Opening the same receipt again does not create a payment.

Run [Receive Devnet](../payment/receive.ps1) with a finalized signature and the USB badge connected. The PC checks Solana's devnet genesis, successful finalization and the shielded pool program log. It asks the Helius indexer for the matching proof-backed transfer. Exactly one 89-byte confidential SOL output must target the badge's viewing key. The PC also checks that the transaction bytes contain that output, transaction viewing public key and salt. It forwards encrypted data and receipt metadata over USB. The badge verifies a transport checksum, derives the shared key and reads the amount in Lean. The host and RPC are trusted for transaction status. The badge does not verify consensus, the ZK proof or the UTXO commitment.

The read-only helper uses Windows PowerShell, Node 24, the pinned SDK runtime and an existing Helius endpoint in the SOLANA_RPC_URL environment variable. Pass -SdkFolder for an existing runtime directory containing @heliuslabs/spr 0.10.1-alpha and @solana/kit 8.6.0. The helper never requires a spending key. See [the test notes](../payment/README.md).

## Memo demo

Open a confidential [Helius Privacy Rings memo](https://www.helius.dev/docs/privacy/guides/send) on a Solana Breakpoint badge. The SDK seals a fresh message, USB delivers the ciphertext and Lean 4 decrypts it on the device. This separate memo mode is offline and does not move funds.

## Reveal the blind challenge

1. Open **Apps → Lean Rings**. It has a separate ID, `lean-rings`, with HTTP permission for an optional inbox. The memo and viewing proof work offline.
2. On **Private memo**, press **SELECT** to reveal the message. Press **SELECT** again for the full SHA-256. CANCEL hides the message. The screen also hides it after 45 seconds. The encrypted memo can be reopened.
3. Compare the four rows with the hash published by the sender before delivery. The [hardware test run](https://github.com/grubbyhat/lean-badge/actions/runs/53320111494) published the following hash. The physical badge displayed the same digest after 4,672 ms.

```
3427f31e11f42fa5
7b113f0fe8361f1b
4456b32d341793e8
2d1721cb241a151c
```

That checks one message end to end. The hash does not establish the sender's identity, prove which code a device ran, or attest to a transaction.

## Send another memo

With the badge plugged into a Windows PC, close other serial monitors. Each delivery replaces the current memo. Files below are in the `rings` folder.

- **Helius Challenge.cmd** runs the official SDK on a GitHub-hosted runner. It needs the GitHub CLI signed in with workflow access to this repository. Confirm the selected port. The runner chooses a random 16-character hex string, encrypts it with `encryptConfidentialTransfer` and publishes the SHA-256. The computer receives a ciphertext and a hash. The sender necessarily knows the plaintext while encrypting. The public demo recipient, ciphertext and hash are public workflow data. No typed message goes to GitHub.
- **Send Memo.cmd** opens a local composer. Enter up to 48 printable ASCII characters. It runs the offline encoder with Node 22+ and uses the USB port you select. No package installation or GitHub access needed. CI compares its bytes with the SDK under identical inputs. Compare the prefix after decryption. The screen wraps long text into fixed-width chunks.
- To send typed text using the SDK itself on a development machine with the pinned SDK installed, pipe a line of input to `powershell -NoProfile -File rings/usb.ps1 -Port COM4 -Inbox -FromPipe -Sdk`. To read only the demo public address, omit `-FromPipe -Sdk`.

## What's private

This is a demonstration with test messages. Use no sensitive data. Opening the inbox creates a **viewing key** for this app only, stored in ordinary app storage across restarts. It has no authority to spend funds. Someone with storage access could recover it. USB access can also control buttons and capture the badge screen. The app does not log memo text or the viewing secret to the console. The computer and the badge have to trust each other.

The SDK builds a zero-value SOL output for an unregistered demo recipient with a single memo record. The only key from the device that the sender uses is its public viewing key. The SDK's output is carried in a custom USB frame with a 53-byte envelope and a 32-byte HMAC-SHA256 integrity tag. Anyone with the public address can construct a new memo. Replays are possible. This protocol has no on-chain commitment or sender verification. The Lean implementation is variable-time.

## Other modes

Use LEFT or RIGHT at the menu to switch. The following examples use public test keys unless you pair a separate one-shot receiver. Anyone can open the built-in examples.

- **SDK example** – SELECT opens the encrypted 1.25 SOL example. Each of the 50 bars represents a ciphertext byte. Colour tracks completed Lean steps.
- **Create output** – UP or DOWN changes the demo amount in 0.25 SOL increments. SELECT generates fresh output data. SELECT again opens that output locally.
- **USB output** – SELECT opens an independent example with a different output index and 3.141592653 SOL. This mode needs the included inbox file.
- **Encrypt for receiver** – available during USB pairing. The computer displays the first four bytes of the receiver's public key. Match them with the screen, choose a test amount, then press SELECT. Only the receiver has that session's viewing secret. This short identifier is for demo use only.

## Load or pair from Windows

Use the `rings` artifact from a successful [Rings workflow](https://github.com/grubbyhat/lean-badge/actions/workflows/rings.yml) on this branch. Only use builds you trust. Compare the SHA-256 of app.wasm to the build log. Extract the artifact and replace COM4 and the folder below as needed. Close any other serial monitor.

```powershell
# Install or refresh only the separate demo
powershell -NoProfile -File rings/usb.ps1 -Port COM4 -Folder .\out\rings
# Optional one-shot receiver with Node 22+ and no package install
powershell -NoProfile -File rings/usb.ps1 -Port COM4
```

The receiver waits for one packet for 60 seconds. Adding `-Exercise` automates a 0.75 SOL example on a fresh launch. It checks that Lean Rings reached the receiver page before pressing SELECT. The helper replaces the temporary public viewing key file with a disabled marker and reopens the demo on exit. A forced interruption may leave a stale public key. Re-pair to replace it.

## Hardware check

On a BP26 badge with Solana OS 2.5.1, the 0.2.0 interpreted WASM build encrypted a demo amount for a one-use USB receiver in 6,486 ms. The receiver independently decoded 750,000,000 lamports. The highest observed callback in that run used 632,152 of 2,000,000 instructions. These are single runs of the output codec. There was no transaction or proof generation.

## What runs where

- [Transfer.lean](Transfer.lean) implements X25519 using the existing Lean Client field arithmetic, HKDF-SHA256 and AES-256-CTR. [RingsApp.lean](RingsApp.lean) handles the state machine, serialization and decoding. The C host drives the screen, buttons, random bytes and USB files. [Check.lean](Check.lean) contains executable checks, including the AES-256 known-answer test. These tests are not a formal cryptographic proof.
- [sdk.mjs](sdk.mjs) uses `@heliuslabs/spr@0.10.1-alpha` on the CI runner. It packs the small fixed layout, calls the SDK's encryptSlot, then checks the compiled badge outputs with decodeOutputData, decryptUtxo and decodeConfidential. [mock.ts](mock.ts) tests the badge binary with Solana OS's C test host. [receive.mjs](receive.mjs) is an independent receiver using Node's built-in crypto.
- [memo.mjs](memo.mjs) supplies both the SDK challenge and the independent Windows encoder. The SDK path calls createProofOutput, withMemo and encryptConfidentialTransfer. The proof output is an input structure, not a proof. The [SDK source](https://github.com/helius-labs/privacy-rings/tree/718cdda468f89066dcb30ae2fc1051f7fb584961/sdk-libs/ts/src) documents the format. The Windows default uses built-in crypto. Lean handles X25519, integrity checking, HKDF-SHA256, AES-256-CTR, decoding and hashing the recovered text.
- The USB example uses a fixed 142-byte packet. The memo format uses 178–225 bytes. The underlying SDK OutputData starts at byte 53. The Windows installation bundle contains the badge binary and scripts. Run the commands above from its top-level folder.
