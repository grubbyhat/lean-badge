# lean-badge

Rebuild a Solana mainnet block in [Lean 4](https://lean-lang.org) on a Solana Breakpoint 2026 badge. Open **Live Block** and press **SELECT**. No SOL required.

Type a `.sns` name or an address, pick an amount, and the badge sends real SOL. Lean builds the transaction and signs it on the badge itself.

![The badge running lean-svm's Vault program, one instruction at a time](docs/vault.png)

## Try it on your badge

[Try the browser demo](https://lean-badge.vercel.app/) or [download the v0.12.1 badge ZIP](https://lean-badge.vercel.app/lean-badge-app.zip). The browser uses simulated funds. The physical wallet can send real SOL.

On a computer with Chrome or Edge, connect your BP26 over USB with Solana OS 2.5.1 or later. Join Wi-Fi. Sign in to [Solana’s badge editor](https://solana.com/breakpoint/badge/apps/submit), drop in the ZIP and choose **Run on badge**. Select the badge when prompted. Link X to your account for network access. Test-run network access lasts 12 hours. Reopen the app from **Apps → Lean** on page two. Removing it may erase the wallet.

**Live Block** requests a new mainnet block over Wi-Fi via the project's [LocalShred Lite](https://www.dedicatednodes.io/jito-shredstream-alternative/) relay. You do not need a provider account. Press SELECT after the result for a fresh block or CANCEL to return. If the editor reports an app ID conflict, use the [alternate BP26 ZIP](https://lean-badge.vercel.app/lean-bp26.zip). It has a separate wallet. Keep your original installed.

The relay withholds four data shreds per set of 32. [Lean](lean/Slot.lean) uses 28 surviving data rows and four coding rows per set to recover the missing data and assemble the complete payload. The badge checks each repaired group and compares the SHA-256 of the ordered set digests with the relay's reference. This measures a single reconstruction. It does not execute the block or verify consensus. Runs accept up to 40 standard sets. If no compatible slot arrives or the relay is busy, SELECT retries. See [relay notes](relay/README.md).

The browser opens **Block Replay** on a recorded mainnet slot, [488744004](https://explorer.solana.com/block/488744004). Its simulator uses the same app binary, with the original 116 withheld rows excluded from the input. **Programs → Shred Recovery** runs the smaller single-set demo, live on hardware and using a [Lean Client recording](https://github.com/Lean-Client/lean-Solana-client/blob/2cfd4ace3d3f60ac24d031bf961a4073781c4d07/tests/blocks/mainnet-set-474338900-416.shreds) in the browser.

**Programs → Vault address** runs without funding or network access. The app uses its Lean address routine with the public inputs from [lean-svm’s vault test](https://github.com/aeyakovenko/lean-svm/blob/b0afb6251806c138d244eee9cc485a2f3f67e682/Examples/PdaReturnData.lean#L135-L163). With `vault` it skips bump 255 and matches all 32 bytes at 254. Right changes one letter to `Vault`, producing a different address. The badge checks the calculated result against the published example. Lean checks the original theorem in the upstream project.

## What is in it

- **Send SOL**: looks up a `.sns` name, builds the payment, signs it with Ed25519 and sends it. All in Lean but the sending.
- **History**: takes a past payment and checks its signature again, step by step, with the real numbers on screen. They are all public; the private key is not used.
- **Programs**: runs two Solana programs, Counter and Vault from [lean-svm](https://github.com/aeyakovenko/lean-svm), one instruction at a time, on a small sBPF machine written in Lean. They cost 50 and 195 compute units there, the same as lean-svm reports.
- **Receive**: the badge's own address as a QR code.

## What is proved

[`Reconstruction.whole_block`](proof/Block.lean) covers the entire payload for [Live Block’s supported layout](proof/README.md). Given 28 surviving data rows and four correct coding rows per set, valid headers and the correct total size, the Lean recovery and assembly functions reproduce the original payload byte for byte. Sets can contain arbitrary data. The result assumes the fixed missing positions 0, 1, 2 and 31, and 1–40 ordered sets. It does not rely on the relay’s SHA-256 result.

The proof uses Lean’s `native_decide` for finite checks, which adds trust in Lean’s compiler and runtime. The C host, network, block authenticity and consensus are outside the theorem. Check the proof with `bash proof/check.sh` using Lean 4.36.0. The checker imports the app’s actual recovery routines and prints the theorem dependencies.

[`Wallet.signs_what_is_shown`](lean/Wallet.lean): a payment's bytes are approved for signing only if, read back, they pay exactly the amount and the address of the payment on screen, from this wallet, and do nothing else but leave a note.

Lean checks this proof on every build, and the build prints the axioms it rests on.

**Not proved, only tested:** the signature maths, the `.sns` lookup, the sBPF machine, and the C that joins Lean to the badge. The badge's own software checks each signature before it is sent. No one has audited this.

## Check it yourself

With Lean 4.36.0, in this folder:

```sh
export LEAN_PATH=$PWD/o; mkdir -p o
for m in Fast Hex Sha512 Sha256 Ed25519 Signing Wallet; do lean -R lean -o o/$m.olean lean/$m.lean; done
```

It ends by checking the proof and printing its axioms: `propext` and `Quot.sound`, both part of Lean itself.

To build the app as well, see [`build.sh`](build.sh) and [`build.yml`](.github/workflows/build.yml), which pin every tool used. [`programs.yml`](.github/workflows/programs.yml) builds Counter and Vault from lean-svm's source and checks that they are the bytes in `lean/Svm.lean`.

The [v0.12.1 build](https://github.com/grubbyhat/lean-badge/actions/runs/53210281472) produced the following SHA-256 for `app.wasm`. The browser emulator runs these bytes unchanged.

```
54b7ec903968bf296da2ecbebbb9bd9eb5de1b2589481cdeb5a2ea6492331596
```

## Where things are

- `lean/Badge.lean`: the app. What the screen shows and what each button does.
- `lean/Wallet.lean`: addresses, names, the payment, and the proof.
- `lean/Signing.lean`, `lean/Replay.lean`: signing, and checking a signature, in steps short enough for the badge.
- `lean/Svm.lean`: the sBPF machine.
- `lean/Reference.lean`: checks that run on every build and are not part of the app.
- `app/main.c`: draws Lean's text, hands it the buttons and talks to Solana. `app/rt.c`: the small part of Lean's runtime the app needs.

## Before you use it

The badge has no safe place for a private key. Anyone holding it could take what is in its wallet, so keep only pocket money there. Removing the app may delete the wallet.

## Licence

MIT. `Ed25519.lean`, `Sha512.lean`, `Fast.lean` and `Hex.lean` come from [Lean Client](https://github.com/Lean-Client/lean-Solana-client) (MIT, `lean/LICENSE-lean-client`). Counter and Vault come from lean-svm (Apache-2.0, `lean/LICENSE-lean-svm`).
