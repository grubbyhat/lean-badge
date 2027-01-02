# Lean Rings devnet receiver

Use only valueless devnet SOL. The disposable test receiver cannot sign or withdraw funds from the badge. A normal public SOL transfer is not a Privacy Rings payment.

The hardware test registered a fresh recipient using its own devnet signing and nullifier public keys and the public X25519 viewing key generated on the badge. It registered a separate sender, deposited test SOL into the sender's private balance and built a confidential transfer using the SDK's signed devnet prover policy. It verified the sender's change and a finalized transfer through Helius. The badge decrypted the matching recipient output in Lean. A separate local check compared the displayed number with the sender's private debit. The isolated validator trial had rejected the transfer due to a disabled circuit. The successful test ran on public devnet.

## Fetch an existing receipt

Open Receive Devnet.cmd or run the following from the repository root. Replace the signature, port and SDK folder.

```powershell
powershell -NoProfile -File payment/receive.ps1 -Port COM4 -Signature <signature> -SdkFolder <runtime-directory>
```

The runtime needs Node 24 and local dependencies @heliuslabs/spr@0.10.1-alpha and @solana/kit@8.6.0. Only the read-only entry point runs. It takes a signature and the badge's public address, uses the Helius API key already in SOLANA_RPC_URL with the devnet hostname and checks the network identity. It never accesses the test payment signing keys. No software is installed by the receiver.

The PC selects a standard private-to-private SOL output without memo or custom ring data. It writes the 142-byte frame plus network identifier, transaction prefix, slot and SHA-256 checksum to payment.bin on the separate lean-rings app. The checksum detects accidental corruption. An untrusted host could replace it. The amount is displayed on the device and never logged to USB in payment mode. The device stores its viewing secret in ordinary app storage. No confidential or valuable data should be entrusted to it.

## Transaction test code

devnet.mjs contains the one-shot test harness, separate from the read-only importer. It requires an isolated working directory with a fresh disposable test identity pair supplied by a trusted launcher over stdin, a receiver.txt containing the public demo inbox and a devnet-only RPC environment. It preflights, journals signatures before submission and checks confirmation before proceeding. Never supply a real wallet or reuse the test identities for real assets. The repository and distribution omit local identities, keys, receipts and provider settings.
