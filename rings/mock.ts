import fs from "node:fs";
const log: string[] = [];
const print = console.log;
console.log = (...a: any[]) => { log.push(a.join(' ')); print(...a); };
export function install(c: any) {
  const files:any = Object.fromEntries(['viewer.bin','inbox.bin'].map(n=>[n,fs.readFileSync('out/rings/'+(n==='inbox.bin'?'extra.bin':n))]));
  c.api['fs.size'] = c.fn((a:any)=>[c.i(files[c.str(a[0])]?.length??-1)]);
  c.api['fs.read'] = c.fn((a:any)=>[c.s(files[c.str(a[0])])]);
  files['letter.bin']=fs.readFileSync('out/rings/letter-test.bin');
  const fixture=fs.readFileSync('out/rings/Fixture.lean','utf8');
  const contact = [...fixture.matchAll(/decode "([a-f0-9]+)"/g)].slice(0,2).map(m=>m[1]).join('');
  c.api['storage.get']=c.fn((a:any)=>{
    if(c.str(a[0])!=='memo-box') throw Error('unexpected storage key')
    return [c.s(contact)]
  })
  c.filesForTests=files;
  for (const n of ['storage.set','rpc.call','http.get','http.post'])
    c.api[n] = c.fn(() => { throw Error('unexpected '+n); });
}
export function script(c: any) {
  const key = (k: number) => c.run('on_key', () => c.ex.on_key(k,0));
  const tick = (n: number) => { for (let i=0;i<n;i++) c.run('on_tick', () => c.ex.on_tick(50)); };
  function want(t: string) {
    if (!log.join('\n').includes(t)) c.problems.push('Missing '+t);
    log.length = 0;
  }
  want('Sealed for this badge');
  key(4);tick(72);want('A private memo');
  key(4);want('SHA-256');key(5);
  const packet=c.filesForTests['letter.bin'];
  for(const i of [14,60,98,packet.length-1]){
    packet[i]^=1;key(3);key(2);key(4);tick(72);want('Memo rejected');key(5);packet[i]^=1;
  }
  key(3);key(2);key(4);tick(72);want('A private memo');key(5);key(3);
  key(4); tick(7); key(5); want('Open output');
  key(4); tick(65); want('1.25 SOL');
  key(5); key(3); key(0); want('0.5 SOL'); key(1); want('0.25 SOL');
  for(let i=0;i<3;i++) {
    key(4); tick(120); want('Open it in Lean');
    key(4); tick(65); want('0.25 SOL');
    key(5);
  }
  key(3); key(4); tick(65); want('3.141592653 SOL');
  key(5); key(3); key(0); key(4); tick(120); want('Check USB receiver');
  key(4); tick(65); key(5); want('Encrypt for receiver');
  print('ok open, cancel, create, decrypt, repeat');
}
