// A script for Solana OS's mock-host: a fake Solana, and whole payments made
// with the buttons. Addresses, transactions and signatures are worked out here
// again without any of the app's code, and must be the same bytes.
import { createHash, createPrivateKey, createPublicKey, sign } from 'node:crypto';

const sha = (...p: (Uint8Array | string)[]) => { const h = createHash('sha256'); for (const x of p) h.update(x); return h.digest(); };
const A = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
const enc58 = (b: Uint8Array) => { let n = BigInt('0x' + Buffer.from(b).toString('hex')), o = ''; while (n) { o = A[Number(n % 58n)] + o; n /= 58n; } for (const x of b) { if (x) break; o = '1' + o; } return o; };
const dec58 = (t: string) => { let n = 0n; for (const c of t) n = n * 58n + BigInt(A.indexOf(c)); return Buffer.from(n.toString(16).padStart(64, '0'), 'hex'); };

const P = 2n ** 255n - 19n;
const pow = (b: bigint, e: bigint) => { let r = 1n; for (b %= P; e; e >>= 1n, b = b * b % P) if (e & 1n) r = r * b % P; return r; };
const D = (P - 121665n) * pow(121666n, P - 2n) % P;
function onCurve(b: Uint8Array) {
  const y = BigInt('0x' + Buffer.from(b).reverse().toString('hex')) & (2n ** 255n - 1n);
  const u = (y * y - 1n + P) % P, v = (D * y * y + 1n) % P, x2 = u * pow(v, P - 2n) % P;
  return x2 === 0n || pow(x2, (P - 1n) / 2n) === 1n;
}
function pda(program: string, ...seeds: Uint8Array[]) {
  for (let bump = 255; bump >= 0; bump--) {
    const h = sha(...seeds, Uint8Array.of(bump), dec58(program), 'ProgramDerivedAddress');
    if (!onCurve(h)) return h;
  }
  throw new Error('no address');
}
const NAMES = 'namesLPneVptA9Z5rqUDD9tMTWEJwofgaYwp8cawRkX', ROOT = dec58('58PwtjSDuFHuUkYjH9BYnnQKHfwo9reZhC2zMJv9JPkx'), ZERO = Buffer.alloc(32);
const nameAt = (n: string, parent: Uint8Array, cls: Uint8Array = ZERO) => pda(NAMES, sha('SPL Name Service' + n), cls, parent);
function places(name: string) {
  const d = nameAt(name, ROOT);
  return [d, pda('nftD3vbNkNqfj2Sd3HZwbpw4BxxKWr4AjGb9X38JeZk', Buffer.from('nft_record'), d), nameAt('\x01SOL', d),
    nameAt('\x02SOL', d, dec58('2pMnqHvei2N5oDcVGCRdZx48gqti199wr5CsyTTafsbo'))].map(enc58);
}
const keyOf = (seed: Uint8Array) => createPrivateKey({ key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]), format: 'der', type: 'pkcs8' });
const pubOf = (seed: Uint8Array) => createPublicKey(keyOf(seed)).export({ format: 'der', type: 'spki' }).subarray(-32);

const FRESH = !!process.env.FRESH;
let seed: Buffer = sha('a test wallet, never used');
const dave = pubOf(sha('dave')), hash = sha('a recent block');
const store = new Map<string, any>();
let typed = '', typedAmount = '', chain: Record<string, Buffer> = {}, sent: string[] = [], asked: any[] = [], plan = { send: 'ok', status: 'confirmed', err: null as any, balance: '5000000000' as any };
let log: string[] = [];
const leds = new Map<string, string>();
const print = console.log;
console.log = (...a: any[]) => { log.push(a.join(' ')); print(...a); };

// The same pinned recording that capture.mjs validates, fed as complete wire
// packets through the WebSocket callback. This is a mock, never a live fallback.
const packets: Uint8Array[] = [];
const recording = new Uint8Array(await Bun.file("out/olean/test-shreds.bin").arrayBuffer());
for (let i=0;i<64;i++) {
  const size=i<32?1203:1228, start=i<32?i*1203:38496+(i-32)*1228;
  const p=recording.slice(start,start+size);
  if(p[64] && packets.length<36) packets.push(p);
}
let streamMode='none';
export function install(c: any) {
  c.api['fs.read'] = c.fn((a: any) => {
    if(streamMode==='replay'){
      if(c.str(a[0])==='relay.txt')return [c.s('replay')];
      if(c.str(a[0])==='mainnet.bin')return [c.s(Buffer.concat(packets).subarray(c.v2js(a[1]),c.v2js(a[1])+c.v2js(a[2])))];
    }
    if (c.str(a[0]) !== 'relay.txt') c.problems.push('Unexpected file read');
    return [c.s('example.invalid')];
  });
  c.api['fs.size'] = c.fn((a:any)=>[c.i(c.str(a[0])==='mainnet.bin'?43408:-1)]);
  c.api['ws.open'] = c.fn((a:any) => {
    if (c.str(a[0])!=='wss://example.invalid/sample') c.problems.push('Unexpected endpoint');
    const cb=a[a.length-1];
    const emit=(...args: any[])=>c.later(cb,args,'relay');
    emit('open');
    if(streamMode==='busy') emit('message','BUSY');
    if(streamMode==='wait') emit('message','WAIT');
    if(streamMode==='bad') emit('message',packets[1]);
    if(streamMode==='test'||streamMode==='corrupt'){
      packets.forEach((value,i)=>{
        const p=value.slice();
        if(streamMode==='corrupt' && i===35) p[853]^=1;
        emit('message',p);
      });
    }
    emit('close','host closed',1000);
    return [c.obj('socket',{close:()=>[]})];
  });
  c.api['storage.get'] = c.fn((a: any) => [store.get(c.str(a[0])) ?? c.NIL]);
  c.api['storage.set'] = c.fn((a: any) => (store.set(c.str(a[0]), a[1]), []));
  if (!FRESH) store.set('wallet', c.s(seed.toString('hex')));
  if (!FRESH) store.set('sent', c.s(['kept.sns', ''].map((n, i) => { const t = Buffer.alloc(284, i + 1); t.writeBigUInt64LE(3000000n, 239); return n + '\t' + t.toString('base64') + '\n'; }).join('')));
  for (const n of ['led.set', 'led.hex']) { const real = c.api[n]; if (real) c.api[n] = c.fn((a: any) => (leds.set(JSON.stringify(c.v2js(a[0])), a.slice(1).map((x: any) => c.v2js(x)).join()), real.js(a))); }
  c.api['ui.input'] = c.fn((a: any) => (c.later(a[2], [c.str(a[0]).startsWith('Amount') ? typedAmount : typed], 'input'), []));
  c.api['crypto.verify'] = c.fn((a: any) => {
    const [k, m, s] = a.map((x: any) => Buffer.from(x.v));
    const want = sign(null, m, keyOf(seed));
    return [c.b(Buffer.compare(k, pubOf(seed)) === 0 && Buffer.compare(s, want) === 0)];
  });
  c.api['rpc.call'] = c.fn((a: any) => {
    const m = c.str(a[0]), p = c.v2js(a[1]), cb = a[a.length - 1];
    asked.push([m, p]);
    const value = (v: any) => c.later(cb, [true, { context: { slot: 1 }, value: v }], m);
    if (m === 'getBalance') value(plan.balance);
    else if (m === 'getLatestBlockhash') value({ blockhash: enc58(hash), lastValidBlockHeight: 9 });
    else if (m === 'getMultipleAccounts') value(c.tbl(p[0].map((x: string) => chain[x] ? { data: [chain[x].subarray(0, 96).toString('base64'), 'base64'], lamports: 1 } : false)));
    else if (m === 'getSignatureStatuses') value(plan.status === 'none' ? c.tbl([false]) : [{ confirmationStatus: plan.status, err: plan.err }]);
    else if (m === 'sendTransaction') {
      sent.push(p[0]);
      if (plan.send === 'ok') c.later(cb, [true, enc58(Buffer.from(p[0], 'base64').subarray(1, 65))], m);
      else c.later(cb, [false, plan.send], m);
    } else c.problems.push('unexpected call ' + m);
    return [];
  });
}

export function script(c: any) {
  const K = { up: 0, down: 1, left: 2, right: 3, select: 4, back: 5 } as Record<string, number>;
  const settle = (ticks=180) => { for (let n = 0; n < ticks; n++) { c.deliver(); c.run('on_tick', () => c.ex.on_tick(130)); c.deliver(); } };
  const key = (k: string, ticks=180) => { c.run(`on_key(${k})`, () => c.ex.on_key(K[k], 0)); settle(ticks); };
  let step = '';
  const bad = (why: string) => c.problems.push(`${step}: ${why}`);
  const want = (...texts: string[]) => { const all = log.join('\n'); for (const t of texts) if (!all.includes(t)) bad(`"${t}" was not shown`); };
  const begin = (name: string) => { step = name; log = []; sent = []; asked = []; plan = { send: 'ok', status: 'confirmed', err: null, balance: '5000000000' }; };
  const done = () => print(`ok    ${step}`);
  const own = (owner: Uint8Array, cls: Uint8Array = ZERO) => Buffer.concat([ROOT, owner, cls, Buffer.alloc(100)]);
  const check = (to: Uint8Array, lamports: number) => {
    if (sent.length !== 1) return bad(`${sent.length} transactions sent`);
    const l = Buffer.alloc(8); l.writeBigUInt64LE(BigInt(lamports));
    const msg = Buffer.concat([Buffer.from('01000204', 'hex'), pubOf(seed), to, ZERO, dec58('MemoSq4gqABAXKb96qnH8TysNcWxMyWCqXgDLGmfcHr'), hash, Buffer.from('02020200010c02000000', 'hex'), l, Buffer.from([3, 0, 34]), Buffer.from('Signed in Lean 4 on a Solana badge')]);
    const tx = Buffer.concat([Buffer.of(1), sign(null, msg, keyOf(seed)), msg]).toString('base64');
    if (sent[0] !== tx) bad(`wrong transaction\n  app  ${sent[0]}\n  want ${tx}`);
  };
  const none = () => { if (sent.length) bad('something was sent'); };

  step = 'starting';
  if (FRESH) {
    const h = c.str(store.get('wallet') ?? c.NIL);
    if (!/^[0-9a-f]{64}$/.test(h)) return bad('no wallet saved');
    seed = Buffer.from(h, 'hex');
  }
  settle();
  want('5 SOL', 'Receive', 'Live Block', 'History', 'Send SOL', 'SELECT rebuild a live Solana block');
  done();
  if (FRESH) return;

  begin('SELECT from home starts Live Block, BACK returns there');
  streamMode='wait'; key('select'); want('Live Block','No complete fresh block');
  none(); if (asked.length) bad('live block touched wallet RPC');
  key('back'); want('SELECT rebuild a live Solana block'); streamMode='none'; key('down'); done();
  begin('payments from before'); key('down'); key('select'); want('0.003 SOL to kept.sns', '0.003 SOL to ' + enc58(Buffer.alloc(32, 2)).slice(0, 16) + '...'); key('back'); key('up'); done();
  begin('own address as a QR code'); key('down'); key('down'); key('down'); key('select'); want('solana:' + enc58(pubOf(seed)), enc58(pubOf(seed)).slice(0, 22), enc58(pubOf(seed)).slice(22)); key('back'); key('up'); key('up'); key('up'); done();

  begin('run the counter'); key('down'); key('down'); key('select'); want('Counter','Block Replay'); key('select'); settle(); settle();
  want('Add one', 'Counter: success', '42'); key('select'); settle(); settle(); want('43'); key('back'); none(); done();
  begin('run the vault'); key('down'); key('select'); settle(); settle(); settle(); want('Did the owner sign?', 'Is there enough inside?', 'Vault 5   Dave 0', 'Vault 3   Dave 2', 'Vault: success');
  key('select'); settle(); settle(); settle(); want('Vault 1   Dave 4'); log = []; key('select'); settle(); settle(); settle(); want('Not enough inside', 'Vault said no', 'Vault 1   Dave 4'); done();
  begin('one line at a time'); key('back'); key('select', 8); key('select'); want('SELECT next line'); log = []; key('select'); settle(); const n = new Set(log.join('\n').match(/Vault  \d+/g)); if (n.size > 1) bad('moved ' + [...n]);
  key('right'); settle(); settle(); settle(); want('Vault: success'); key('back'); none(); done();
  begin('lean-svm vault PDA vector');
  const programId = Buffer.alloc(32); programId[0] = 0x55;
  const derived = (word: string) => enc58(pda(enc58(programId), Buffer.from(word)));
  const expected = derived('vault');
  if (expected !== '354iqv8SveFkBhc9yr7TFntYrGQWvmscMdPghGaqwPsZ') bad('wrong reference address');
  key('down'); key('select', 3); key('select'); want('SELECT resume'); log = [];
  settle(); if (log.join('').includes('32 / 32 bytes match')) bad('PDA test ran while paused');
  key('select');
  want('Vault address', '255   on curve', '254   off curve', expected.slice(0,22), expected.slice(22), '32 / 32 bytes match');
  log = []; key('right');
  const other = derived('Vault');
  want('Different address',other.slice(0,22),other.slice(22));
  if (log.join('').includes('32 / 32 bytes match')) bad('accepted a different seed');
  key('right'); want('32 / 32 bytes match'); key('back');
  if (asked.length) bad('offline test made an RPC request');
  done();
  begin('visible Shred Recovery and Block Replay entries');
  key('down'); key('down');
  want('Shred Recovery', 'Block Replay');
  key('select'); want('Recording missing or incomplete'); key('back'); key('up');
  if (/USB sample|Live Solana|Recover mainnet shreds/.test(log.join(' '))) bad('extra recovery menu entry');
  streamMode='wait'; key('select'); want('Waiting for the raw feed');
  streamMode='busy'; key('select'); want('Relay busy');
  streamMode='bad'; key('select'); want('Invalid shred group');
  streamMode='corrupt'; key('select'); want('Byte mismatch');
  streamMode='test'; log=[]; key('select'); want('Slot 474338900','3948 bytes match the feed');
  want('4 withheld shreds rebuilt');
  log=[]; streamMode='wait'; key('select'); want('Waiting for the raw feed');
  key('back'); streamMode='test'; log=[]; key('select'); want('3948 bytes match the feed');
  key('back'); streamMode='replay'; log=[]; key('select'); want('Replay   /   Slot 474338900','3948 bytes match the recording');
  if(log.join('').includes('match the feed')) bad('recording labelled live');
  if(asked.length || sent.length) bad('relay touched wallet RPC');
  key('back'); key('back'); key('up'); key('up'); none(); done();

  if (places('bonfida')[0] !== 'Crf8hzfthWGbGbLTVCiqRqV5MVnbpHB1L9KQMd6gsinb') { step = 'this test'; bad('derives names wrongly'); }
  for (const n of ['dave', 'bonfida', 'toly', 'a', 'x-1', 'solana']) {
    const p = places(n);
    chain = { [p[0]]: own(dave) };
    begin(`pay ${n}.sns`); typed = n === 'toly' ? 'Toly.SNS' : n + (n === 'a' ? '' : '.sns');
    key('select');
    const got = asked.find((x) => x[0] === 'getMultipleAccounts')?.[1][0];
    if (JSON.stringify(got) !== JSON.stringify(p)) bad(`looked in the wrong places\n  app  ${got}\n  want ${p}`);
    want(n + '.sns', enc58(dave).slice(0, 22), enc58(dave).slice(22));
    key('up'); key('select'); want('Send 0.002 SOL?'); none(); key('select');
    check(dave, 2000000); want('Lean is signing', 'Signing.Chain.step  64/64', 'Signed by Lean', 'Sent 0.002 SOL', 'https://solscan.io/tx/');
    if (leds.size !== 8 || new Set(leds.values()).size !== 1 || [...leds.values()][0] !== String(0x001a09)) bad('lights are not all green: ' + [...leds]); key('select'); done();
  }
  begin('pay an address'); typed = enc58(dave); key('select'); key('select'); key('select'); check(dave, 1000000); want('Sent 0.001 SOL'); key('select'); done();
  for (const [text, lamports, shows] of [['0.0375', 37500000, '0.0375'], ['1.234567891', 1234567891, '1.234567891'], ['.002', 2000000, '0.002']] as const) {
    begin('own amount ' + text); typed = enc58(dave); typedAmount = text; key('select'); key('right'); key('select'); want(`Send ${shows} SOL?`); none(); key('select');
    check(dave, lamports); want(`Sent ${shows} SOL`); key('select'); done();
  }
  begin('amounts around an own one'); typedAmount = '0.03'; key('select'); key('right'); log = []; key('up'); want('0.05 SOL'); key('down'); key('down'); want('0.02 SOL', '0.01 SOL'); key('back'); none(); done();
  begin('a wrong amount is refused'); typedAmount = '1.2.3'; key('select'); key('right'); want("That isn't an amount"); key('back'); none(); done();
  begin('more than the badge has'); typedAmount = '6'; key('select'); key('right'); key('select'); want('Not enough SOL'); key('select'); none(); key('back'); done();
  begin('backing out sends nothing'); key('select'); key('select'); key('back'); key('back'); none(); done();

  const d = places('dave'), refuse = (what: string, text: string, why: string, ch: Record<string, Buffer>) => {
    begin(what); chain = ch; typed = text; key('select'); want(why, 'Nothing was sent'); key('select'); none(); done();
  };
  refuse('.sol is refused', 'dave.sol', ".sol names can't be looked up yet", {});
  refuse('nonsense is refused', 'da ve!', "That isn't a .sns name", {});
  refuse('unknown name', 'dave', 'Nobody has that name', {});
  refuse('name held as an NFT', 'dave', 'held as an NFT', { [d[0]]: own(dave), [d[1]]: Buffer.concat([Buffer.of(2), Buffer.alloc(95)]) });
  refuse('name with an old record', 'dave', 'points to another wallet', { [d[0]]: own(dave), [d[2]]: own(dave) });
  refuse('name with a new record', 'dave', 'points to another wallet', { [d[0]]: own(dave), [d[3]]: own(dave) });
  refuse('name owned by a program', 'dave', "isn't a person's wallet", { [d[0]]: own(dec58(d[0])) });
  refuse('own wallet', enc58(pubOf(seed)), "this badge's own wallet", {});

  const pay = (what: string, p: any, shows: string, hides = '') => {
    begin(what); Object.assign(plan, p); typed = enc58(dave); key('select'); key('select'); key('select');
    want(shows); if (sent.length !== 1) bad(`sent ${sent.length} times`);
    if (hides && log.join('\n').includes(hides)) bad(`"${hides}" was shown`);
    key('select'); done();
  };
  pay('refused by the node', { send: 'rpc -32002: Transaction simulation failed (AccountNotFound)' }, 'Nothing was sent', 'Sent 0');
  pay('already processed is not "nothing sent"', { send: 'rpc -32002: Transaction simulation failed (AlreadyProcessed)' }, 'Sent 0.001 SOL', 'Nothing was sent');
  pay('no answer, but it arrived', { send: 'timeout' }, 'Sent 0.001 SOL', 'Nothing was sent');
  pay('no answer and never seen', { send: 'timeout', status: 'none' }, 'Not sure it arrived', 'Nothing was sent');
  begin('too little SOL'); plan.balance = 900000; key('right'); typed = enc58(dave); key('select'); key('select'); want('Not enough SOL'); key('select'); none(); key('back'); done();
  begin('refresh'); key('right'); want('5 SOL'); done();

  begin('watch a sent payment being checked'); typed = 'dave.sns'; chain = { [d[0]]: own(dave) }; key('select'); key('select'); key('select'); check(dave, 1000000);
  const tx = Buffer.from(sent[0], 'base64'); key('select'); key('down'); key('select'); want('0.001 SOL to dave.sns'); log = []; key('select'); settle();
  want('Lean is checking', 'Signature is real', 'It equals R', 'R ' + tx.subarray(1, 9).toString('hex'), 's ' + tx.subarray(33, 41).toString('hex'), '64/64');
  if (log.join('\n').includes(seed.toString('hex').slice(0, 16))) bad('the secret was shown');
  key('select'); want('https://solscan.io/tx/' + enc58(tx.subarray(1, 65))); key('select'); done();
  begin('the list is saved, eight at most'); const list = c.str(store.get('sent')).trim().split('\n');
  if (list.length !== 8 || list[0] !== 'dave.sns\t' + tx.toString('base64')) bad('saved ' + list.length + ': ' + list[0]); done();

  // The same payment again and again: memory must come back to the same size.
  const sizes: string[] = [];
  for (let n = 0; n < 12; n++) { begin('repeat'); key('select'); key('select'); key('select'); check(dave, 1000000); sizes.push(log.filter((x) => /, \d+ objects/.test(x)).map((x) => x.match(/(\d+) objects/)![1]).join()); key('select'); }
  step = 'memory stays the same'; if (new Set(sizes.slice(8)).size !== 1 || !sizes[8]) bad(sizes.join(' | ')); done();
}
