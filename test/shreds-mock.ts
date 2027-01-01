const log: string[] = [];
const print = console.log;
console.log = (...a: any[]) => { log.push(a.join(' ')); print(...a); };
export function install(c: any) {
  for (const name of ['storage.get','storage.set','rpc.call','http.get','http.post'])
    c.api[name] = c.fn(() => { throw Error('unexpected '+name); });
}
export function script(c: any) {
  const key = (k: number) => c.run('on_key', () => c.ex.on_key(k,0));
  const tick = (n: number) => { for (let i=0;i<n;i++) c.run('on_tick', () => c.ex.on_tick(50)); };
  function want(t: string) {
    if (!log.join('\n').includes(t)) c.problems.push('Missing '+t);
    log.length = 0;
  }
  key(4); tick(7); key(5); want('5 of 32 missing');
  key(0); key(3); key(4); tick(5); want('Need 32');
  key(2); key(4); tick(310); want('24675 bytes match');
  key(1); key(4); tick(62); want('4935 bytes match');
  for (let i=1;i<=25;i++) {
    if(i===1) for(let j=0;j<4;j++) key(2);
    else key(3);
    key(4); tick(12*i+2); want((987*i)+' bytes match');
  }
  print('ok standalone recovery, cancel, limit, replay');
}
