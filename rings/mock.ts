const log: string[] = [];
const print = console.log;
console.log = (...a: any[]) => { log.push(a.join(' ')); print(...a); };
export function install(c: any) {
  for (const n of ['storage.get','storage.set','rpc.call','http.get','http.post'])
    c.api[n] = c.fn(() => { throw Error('unexpected '+n); });
}
export function script(c: any) {
  const key = (k: number) => c.run('on_key', () => c.ex.on_key(k,0));
  const tick = (n: number) => { for (let i=0;i<n;i++) c.run('on_tick', () => c.ex.on_tick(50)); };
  function want(t: string) {
    if (!log.join('\n').includes(t)) c.problems.push('Missing '+t);
    log.length = 0;
  }
  key(4); tick(7); key(5); want('Open output');
  key(4); tick(65); want('1.25 SOL');
  key(5); key(3); key(0); want('0.5 SOL'); key(1); want('0.25 SOL');
  for(let i=0;i<3;i++) {
    key(4); tick(120); want('Open it in Lean');
    key(4); tick(65); want('0.25 SOL');
    key(5);
  }
  print('ok open, cancel, create, decrypt, repeat');
}
