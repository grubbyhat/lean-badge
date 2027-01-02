import {makeMemo} from './memo.mjs'
// Public interop data only. No Solana signer, wallet, network client or provider credentials.
import {ViewingKey,X25519PublicKey} from '@heliuslabs/spr/keypair'
import {decodeConfidential,decodeOutputData} from '@heliuslabs/spr/transaction'
import assert from 'node:assert/strict'
import fs from 'node:fs'
const seq=(i,n=32)=>Uint8Array.from({length:n},(_,k)=>i+k)
const hex=x=>Buffer.from(x).toString('hex')
const demo=ViewingKey.fromBytes(seq(1))
const peer=ViewingKey.fromBytes(seq(41))
const separate=ViewingKey.fromBytes(seq(115))
const salt=seq(91,16)
const pub=demo.publicKey().toBytes()
function output(value,index) {
  // The public API exports the decoders. Write the minimal fixed layout here.
  const data=Buffer.alloc(50)
  data.writeBigUInt64LE(1n)
  data.writeBigUInt64LE(value,8)
  data.set(seq(7,31),17)
  const body=peer.encryptSlot(demo.publicKey(),data,salt,index)
  const pos=Buffer.alloc(4);pos.writeUInt32BE(index)
  return Buffer.concat([peer.publicKey().toBytes(),salt,pos,Buffer.from([1,84,0,0,0,3]),pub,body])
}
function open(frame,viewer=demo){
  assert.equal(frame.length,142)
  const out=decodeOutputData(frame.subarray(53))
  assert.equal(out.scheme,3)
  assert.equal(out.encoding,'encrypted')
  assert.equal(hex(out.body.subarray(0,33)),hex(viewer.publicKey().toBytes()))
  const plain=viewer.decryptUtxo(out.body.subarray(33),X25519PublicKey.fromBytes(frame.subarray(0,33)),frame.subarray(33,49),frame.readUInt32BE(49))
  const decoded=decodeConfidential(plain)
  assert.equal(decoded.blinding[0],0)
  assert.equal(decoded.assetId,1n)
  assert.equal(decoded.data.isEmpty(),true)
  return decoded.amount
}
const note=output(1250000000n,2)
assert.equal(open(note),1250000000n)
console.log('Helius SDK verified reference SOL output')
const lean='import Hex\nnamespace Rings\n'+
  'def receiver := Hex.decode "'+hex(seq(1))+'"\n'+
  'def receiverPub := Hex.decode "'+hex(pub)+'"\n'+
  'def sample := Hex.decode "'+hex(note)+'"\nend Rings\n'
if(process.argv[2]==='generate'){
  const msg='A private memo'
  const letter=await makeMemo(hex(pub),msg,true)
  const verify=decodeOutputData(letter.subarray(53,-32))
  const decoded=decodeConfidential(demo.decryptUtxo(verify.body.subarray(33),X25519PublicKey.fromBytes(letter.subarray(0,33)),letter.subarray(33,49),0))
  assert.equal(Buffer.from(decoded.data.memo()).toString(),msg)
  console.log('SDK recovered fresh confidential memo, bytes match offline encoder')
  fs.writeFileSync('letter-test.bin',letter)
  fs.writeFileSync('Fixture.lean',lean)
  fs.writeFileSync('viewer.bin',separate.publicKey().toBytes())
  fs.writeFileSync('extra.bin',output(3141592653n,257))
} else {
  const lines=fs.readFileSync(process.argv[2],'utf8')
  const {testProof,extract}=await import('./view-check.mjs')
  const {frame,signature}=extract(fs.readFileSync('out/rings/receipt-test.bin','ascii'),fs.readFileSync('out/rings/route-test.bin'))
  const responses=Array.from(lines.matchAll(/view-pub (LR1:[0-9a-f]{112})[^]*?view-end ([0-9a-f]{112})/g),m=>m[1]+m[2])
  assert.equal(responses.length,2)
  assert.notEqual(responses[0],responses[1])
  const salt=Buffer.alloc(16)
  salt.write('Challenge42')
  for(const text of responses)testProof(text,signature,frame,salt)
  const notes=Array.from(lines.matchAll(/rings-head ([0-9a-f]{142})[^]*?rings-tail ([0-9a-f]{142})/g),m=>Buffer.from(m[1]+m[2],'hex'))
  assert.equal(notes.length,4)
  for(const n of notes.slice(0,3))assert.equal(open(n),250000000n)
  assert.equal(open(notes[3],separate),500000000n)
  console.log('Helius SDK opened three Lean demo outputs and a separate recipient output')
}
