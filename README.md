# lean-badge

A Lean 4 program running on the Solana Breakpoint 2026 badge.

- `lean/Badge.lean`: the app. It decides what the screen shows and what each button does.
- `lean/Signing.lean`: signs a message the way Solana does, in steps short enough for the badge.
- `lean/Ed25519.lean`, `Sha512.lean`, `Fast.lean`, `Hex.lean`: from Lean Client (MIT, `lean/LICENSE-lean-client`).
- `app/rt.c`: the small part of Lean's runtime the app needs, written for the badge.
- `app/main.c`: draws Lean's text and hands it the buttons.

GitHub Actions builds `app.wasm` and tests it on Solana OS's fake badge.
