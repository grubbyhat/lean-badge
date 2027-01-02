// Independent public verifier. No network calls or secret keys.
// Uses @noble/curves 2.5.2 as supplied in the separate SDK test environment.
import {ed25519} from '@noble/curves/ed25519.js'
import {createPublicKey,createHash,verify} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
const Point=ed25519.Point
const L=Point.Fn.ORDER
const P=Point.Fp.ORDER
const domain=Buffer.from('LeanRings/view/devnet/v1')
const hash=(algo,...items)=>createHash(algo).update(Buffer.concat(items)).digest()
const integer=b=>BigInt('0x'+Buffer.from(b).reverse().toString('hex'))
function point(bytes){
  const q=Point.fromBytes(bytes,false)
  assert.ok(!q.is0() && q.isTorsionFree() && Buffer.from(q.toBytes()).equals(bytes))
  return q
}
// The caller pins the actual receipt independently. A successful check
// is knowledge of a viewing scalar, not chain status or a balance proof.
export function verifyView(text,signature,frame,expected){
  try {
    assert.match(text,/^LR1:[0-9a-f]{224}$/)
    const proof=Buffer.from(text.slice(4),'hex')
    const salt=proof.subarray(0,16),pub=proof.subarray(16,48),commit=proof.subarray(48,80)
    assert.ok(salt.equals(expected))
    const s=integer(proof.subarray(80))
    assert.ok(s<L)
    const A=point(pub),R=point(commit)
    assert.ok(frame.length===142 && signature.length===64 && frame[0]===4 && frame[59]===4)
    const u=integer(frame.subarray(60,92))
    const {y}=A.toAffine()
    assert.ok(u<P && ((1n-y)*u-1n-y)%P===0n)
    const statement=hash('sha256',domain,signature,frame,salt)
    const c=integer(hash('sha512',domain,pub,commit,statement))%L
    return Point.BASE.multiplyUnsafe(s).equals(R.add(A.multiplyUnsafe(c)))
  } catch {return false}
}

export function extract(receipt,route) {
  const match=/^D1:[1-9][0-9]{0,9}:([A-Za-z0-9+/]+=*)$/.exec(receipt)
  assert.ok(match && route.length===66 && route[0]===2 && route[33]===4)
  const tx=Buffer.from(match[1],'base64')
  assert.ok(tx.length>=320 && tx.length<=2400 && tx.toString('base64')===match[1])
  assert.equal(tx.subarray(0,8).toString('hex'),'810100020c000000')
  assert.equal(tx[40],1)
  const payer=createPublicKey({type:'spki',format:'der',key:Buffer.concat([
    Buffer.from('302a300506032b6570032100','hex'),tx.subarray(42,74)])})
  const signature=tx.subarray(-64)
  assert.ok(verify(null,tx.subarray(0,-64),payer,signature))
  const address=i=>{assert.ok(i<tx[41]);return tx.subarray(42+32*i,74+32*i)}
  const h=50+32*tx[41],d=h+4+tx[h+1]
  assert.equal(address(tx[h]).toString('hex'),'0cbcb578ae61258132eeaf6ac121c0a42b88a2e84fb11e7e2d5ba0afd1273163')
  assert.equal(d+tx.readUInt16LE(h+2),tx.length-64)
  assert.equal(tx[d],16)
  assert.equal(tx.subarray(d+58,d+62).toString('hex'),'00000008')
  let pos=d+62,frame
  for(let i=0;i<8;i++){
    const kind=tx[pos+32]
    assert.ok(kind===0 || kind===1)
    const owner=kind?address(tx[pos+33]):tx.subarray(pos+33,pos+65)
    pos+=kind?34:65
    assert.equal(tx[pos],1)
    assert.equal(tx.readUInt16LE(pos+1),89)
    const payload=tx.subarray(pos+3,pos+92)
    pos+=92
    assert.ok(pos<tx.length-64)
    if(payload.subarray(0,6).toString('hex')!=='015400000003'||!payload.subarray(6,39).equals(route.subarray(33)))continue
    assert.ok(!frame && owner.equals(route.subarray(1,33)))
    frame=Buffer.concat([tx.subarray(d+9,d+58),Buffer.of(0,0,0,i),payload])
  }
  assert.equal(frame?.length,142)
  return {frame,signature}
}

export function testProof(text,signature,frame,challenge){
  assert.ok(verifyView(text,signature,frame,challenge),'proof verification failed')
  const flip=(b,i)=>{const copy=Buffer.from(b);copy[i]^=1;return copy}
  assert.ok(!verifyView(text,signature,frame,flip(challenge,0)))
  assert.ok(!verifyView(text,flip(signature,0),frame,challenge))
  for(const i of [52,60,109])assert.ok(!verifyView(text,signature,flip(frame,i),challenge))
  for(const i of [0,18,52,80]) {
    const changed=flip(Buffer.from(text.slice(4),'hex'),i)
    assert.ok(!verifyView('LR1:'+changed.toString('hex'),signature,frame,i===0?changed.subarray(0,16):challenge))
  }
  console.log('OK signed receipt, Schnorr viewing proof and nine rejection checks')
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  const [source,route,file,challenge]=process.argv.slice(2)
  const {frame,signature}=extract(readFileSync(source,'ascii'),readFileSync(route))
  const text=readFileSync(file,'ascii').trim()
  assert.match(text,/^LR1:[0-9a-f]{224}$/)
  const expected=Buffer.alloc(16)
  if(challenge){assert.match(challenge,/^[!-~]{1,16}$/);expected.write(challenge)}
  else {Buffer.from(text.slice(4,36),'hex').copy(expected);console.log('Self-challenge only. No freshness guarantee.')}
  testProof(text,signature,frame,expected)
}
