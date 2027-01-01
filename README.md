# lean-badge

A Solana wallet written in [Lean 4](https://lean-lang.org), running on the Solana Breakpoint 2026 badge.

Type a `.sns` name or an address, pick an amount, and the badge sends real SOL. Lean builds the transaction and signs it on the badge itself.

![The badge running lean-svm's Vault program, one instruction at a time](docs/vault.png)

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

A build comes out the same every time. Version 0.6.0, the one in the picture, is this `app.wasm` (SHA-256):

```
9a1a73503d1e48287bf0f2d76a4d758f701c2a0d4bc612be47db7c1727c73fd4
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
