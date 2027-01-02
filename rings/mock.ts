import {generateKeyPairSync,createPublicKey,sign,verify,createHash} from 'node:crypto';
import fs from "node:fs";
let packet: Buffer;
let reply:any
function signed(f:Buffer,owner:Buffer,change?: (b:Buffer)=>void) {
  const {privateKey,publicKey}=generateKeyPairSync('ed25519')
  const b=Buffer.alloc(1818),d=253
  b.set(Buffer.from('810100020c000000','hex'))
  b.set([1,6],40)
  b.set(publicKey.export({format:'der',type:'spki'}).subarray(-32),42)
  b.set(Buffer.from('0cbcb578ae61258132eeaf6ac121c0a42b88a2e84fb11e7e2d5ba0afd1273163','hex'),202)
  b.set([5,7,29,6,0,2,5,4,2,1,3,16],242)
  b.set(f.subarray(0,49),d+9)
  b[d+61]=8
  let pos=d+62
  for(let i=0;i<8;i++){
    const match=i===2
    b[pos+32]=match?0:1
    if(match)b.set(owner,pos+33)
    const opt=pos+(match?65:34)
    b.set([1,89,0],opt)
    if(match)b.set(f.subarray(53),opt+3)
    pos=opt+92
  }
  change?.(b)
  return Buffer.concat([b,sign(null,b,privateKey)])
}
let fixtureTx:Buffer,wrong:Buffer,broken:Buffer
const ok=(b:Buffer)=>({status:200,body:'D1:23:'+b.toString('base64')})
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
  const p=Buffer.concat([files['inbox.bin'],Buffer.of(2),Buffer.from('abcdef123456'),Buffer.of(1,0,0,0)])
  files['payment.bin']=Buffer.concat([p,createHash('sha256').update(p).digest()])
  c.api['storage.get']=c.fn((a:any)=>{
    if(c.str(a[0])!=='memo-box') throw Error('unexpected storage key')
    return [c.s(contact)]
  })
  const f=Buffer.from(fixture.match(/def sample := Hex.decode "([0-9a-f]+)"/)![1],'hex')
  const owner=Buffer.alloc(32,13)
  files['route.bin']=Buffer.concat([Buffer.of(2),owner,f.subarray(59,92)])
  fixtureTx=signed(f,owner)
  wrong=signed(f,Buffer.alloc(32,12))
  broken=signed(f,owner,b=>b[242]=255)
  files['receipt.bin']=Buffer.from(ok(fixtureTx).body)
  fs.writeFileSync('out/rings/route-test.bin',files['route.bin'])
  fs.writeFileSync('out/rings/receipt-test.bin',files['receipt.bin'])
  c.api['ui.input']=c.fn((a:any)=>{c.later(a[2],['Challenge42'],'challenge');return []})
  packet=files['letter.bin'];
  c.api['http.post']=c.fn((a:any)=>{
    if(c.str(a[0])!=='https://lean-rings-inbox.vercel.app/api/inbox'||c.str(a[1])!=='devnet')throw Error('route')
    c.later(a[2],[true,reply],'wire')
    return []
  })
  c.api['crypto.verify']=c.fn((a:any)=>{
    const [k,m,s]=a.map((x:any)=>Buffer.from(x.v))
    const key=createPublicKey({key:Buffer.concat([Buffer.from('302a300506032b6570032100','hex'),k]),type:'spki',format:'der'})
    return [c.b(verify(null,m,key,s))]
  })
  c.api['crypto.sha256']=c.fn((a:any)=>[c.s(createHash('sha256').update(Buffer.from(a[0].v)).digest())])
  c.api['solana.encode']=c.fn(()=>[c.s('1'.repeat(88))])
  for (const n of ['storage.set','rpc.call','http.get'])
    c.api[n] = c.fn(() => { throw Error('unexpected '+n); });
}
export function script(c: any) {
  const key = (k: number) => c.run('on_key', () => c.ex.on_key(k,0));
  const tick = (n: number) => { for (let i=0;i<n;i++) c.run('on_tick', () => c.ex.on_tick(50)); };
  function want(t: string) {
    if (!log.join('\n').includes(t)) c.problems.push('Missing '+t);
    log.length = 0;
  }
  want('Amount encrypted');key(4);tick(70);want('3.141592653 SOL');
  key(5)
  const poll=(r:any,t:string)=>{reply=r;key(0);c.deliver();tick(4);want(t)}
  const tamper=Buffer.from(fixtureTx);tamper[980]^=1
  for(const [r,t] of [
    [{status:403},'Check badge access'],[{status:204},'No recent output'],
    [{...ok(fixtureTx),truncated:true},'Relay unavailable'],
    [{status:200,body:ok(fixtureTx).body.replace('D1:','M1:')},'Invalid transaction'],
    [ok(tamper),'Bad signature'],[ok(wrong),'No matching output'],[ok(broken),'No matching output']
  ] as const){poll(r,t);key(5)}
  reply=ok(fixtureTx);key(0);key(5);c.deliver();tick(4);want('Amount encrypted')
  poll(ok(fixtureTx),'signed receipt verified via wifi')
  key(4);tick(70);want('1.25 SOL')
  key(5);key(1);tick(4);want('Prove viewing key')
  key(3);c.deliver();want('Custom challenge')
  key(4);tick(21);key(5);want('Signature verified')
  key(1);tick(4);key(3);c.deliver();key(4);tick(165);want('Generated in Lean 4')
  key(3);key(4);tick(165);want('Generated in Lean 4')
  key(5);key(3);want('Sealed for this badge');
  key(4);tick(72);want('A private memo');
  key(4);want('SHA-256');key(5);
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
