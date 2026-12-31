// A script for Solana OS's mock-host: opens the signing page and signs $SIGN
// messages, letting the app tick until each is done.
export function script(ctx: any) {
  const key = (k: number) => ctx.run(`on_key(${k})`, () => ctx.ex.on_key(k, 0));
  key(3);
  key(3);
  for (let n = 0; n < Number(process.env.SIGN ?? 1); n++) {
    key(4);
    for (let t = 0; t < 200; t++) ctx.run('on_tick', () => ctx.ex.on_tick(30));
    key(0);
  }
}
