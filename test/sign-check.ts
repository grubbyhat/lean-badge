// Checks the signatures in a log against OpenSSL-style Ed25519 (bun's own
// crypto): the same key must give the very same 64 bytes, and they must verify.
import { createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
const [file, count] = process.argv.slice(2);
const log = (await Bun.file(file).text()).replace(/^\[stdout\] /gm, '');
const seed = '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60';
const priv = createPrivateKey({ key: Buffer.from('302e020100300506032b657004220420' + seed, 'hex'), format: 'der', type: 'pkcs8' });
const pub = createPublicKey(priv);
const raw = pub.export({ format: 'der', type: 'spki' }).subarray(-32).toString('hex');
let good = 0;
for (const m of log.matchAll(/^signed (Lean \d+)\n((?:[0-9a-f]{32}\n){2})((?:[0-9a-f]{32}\n?){4})/gm)) {
  const pk = m[2].replace(/\n/g, ''), sig = m[3].replace(/\n/g, '');
  const want = sign(null, Buffer.from(m[1]), priv).toString('hex');
  if (pk !== raw || sig !== want || !verify(null, Buffer.from(m[1]), pub, Buffer.from(sig, 'hex'))) {
    console.log(`WRONG "${m[1]}"\n  lean ${pk} ${sig}\n  want ${raw} ${want}`);
    process.exit(1);
  }
  good++;
}
if (good !== Number(count)) { console.log(`expected ${count} signatures, found ${good}`); process.exit(1); }
console.log(`${good} signatures match a separate signing tool`);
