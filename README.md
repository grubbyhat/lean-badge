# lean-badge

A Lean 4 program running on the Solana Breakpoint 2026 badge.

- `Badge.lean`: the app. It decides what the screen shows and what each button does.
- `app/rt.c`: the small part of Lean's runtime the app needs, written for the badge.
- `app/main.c`: draws Lean's text and hands it the buttons.

GitHub Actions builds `app.wasm` and tests it on Solana OS's fake badge.
