# Lean Rings

An offline experiment on a Solana Breakpoint badge. Lean encrypts and opens the 50-byte SOL output payload used by [Helius Privacy Rings](https://www.helius.dev/docs/privacy/guides/send). The separate app ID is `lean-rings`. Its permissions list is empty. No sign-in, RPC, wallet storage or test-run window is needed.

**Demo data only.** The built-in recipient is a published test vector. Anyone can read its examples. No payment is created, proved, signed or submitted. An amount on this screen is never evidence of a deposit.

## On the badge

Open **Apps → Lean Rings**. Use LEFT or RIGHT to switch modes. CANCEL stops work, returns to the mode selector, or exits from the selector.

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
- The 142-byte demo packet has a local 53-byte envelope (tagged transaction viewing key, 16-byte salt and big-endian output index), followed by 89 bytes of SDK OutputData. Only the confidential SOL layout with no records or program is supported. The reference implementation is [pinned here](https://github.com/helius-labs/privacy-rings/tree/718cdda468f89066dcb30ae2fc1051f7fb584961/sdk-libs/ts/src).
- The app checks format and key agreement. It has no authenticated chain data, output commitment check, spendable inputs, proof generation, signing or settlement. The packet alone has no authentication tag. Test code is variable-time. Do not supply wallet keys or use this for real secrets or funds.
