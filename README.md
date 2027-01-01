# lean-badge

A Solana wallet written in [Lean 4](https://lean-lang.org), running on the Solana Breakpoint 2026 badge.

Type a `.sns` name or an address, pick an amount, and the badge sends real SOL. Lean builds the transaction and signs it on the badge itself.

![The badge running lean-svm's Vault program, one instruction at a time](docs/vault.png)

## Try it on your badge

[Try the browser demo](https://lean-badge.vercel.app/) or [download the v0.7.0 badge ZIP](https://lean-badge.vercel.app/lean-badge-app.zip). The browser uses simulated funds. The physical wallet can send real SOL.

On a computer with Chrome or Edge, connect your BP26 over USB with Solana OS 2.3.0 or later. Join Wi-Fi. Sign in to [Solana’s badge editor](https://solana.com/breakpoint/badge/apps/submit), drop in the ZIP and choose **Run on badge**. Select the badge when prompted. For RPC access, link X to your account. Test-run network access lasts 12 hours. Reopen the app from **Apps → Lean** on page two. Removing it may erase the wallet.

**Programs → Vault address** runs without funding or network access. The app uses its Lean address routine with the public inputs from [lean-svm’s vault test](https://github.com/aeyakovenko/lean-svm/blob/b0afb6251806c138d244eee9cc485a2f3f67e682/Examples/PdaReturnData.lean#L135-L163). With `vault` it skips bump 255 and matches all 32 bytes at 254. Right changes one letter to `Vault`, producing a different address. The badge checks the calculated result against the published example. Lean checks the original theorem in the upstream project.

## What is in it

- **Send**: looks up a `.sns` name, builds the payment, signs it with Ed25519 and sends it. All in Lean but the sending.
- **Sent**: takes a past payment and checks its signature again, step by step, with the real numbers on screen. They are all public; the private key is not used.
- **Programs**: runs two Solana programs, Counter and Vault from [lean-svm](https://github.com/aeyakovenko/lean-svm), one instruction at a time, on a small sBPF machine written in Lean. They cost 50 and 195 compute units there, the same as lean-svm reports.
- **Receive**: the badge's own address as a QR code.

## What is proved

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

The [v0.7.0 build](https://github.com/grubbyhat/lean-badge/actions/runs/53190570896) produced the following SHA-256 for `app.wasm`. The browser emulator runs these bytes unchanged.

```
504e1c0a85ae05d8f4dbc22d0e636d2e1d623f489ae19772d22affde8d45ef2e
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
