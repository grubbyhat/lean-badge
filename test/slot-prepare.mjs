// Run in a private working directory with slot.bin and ref.json (see docs/full-slot.md).
// Verify all inputs before writing any benchmark files. Never overwrite an existing file.
import fs from 'node:fs'
import {createHash,createPublicKey,verify} from 'node:crypto'
import assert from 'node:assert/strict'
const raw=fs.readFileSync('slot.bin'), ref=JSON.parse(fs.readFileSync('ref.json','utf8'))
const sha=b=>createHash('sha256').update(b).digest('hex')
const dec58=s=>{
  const alphabet='123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
  let n=0n
  for(const c of s){assert(alphabet.includes(c));n=n*58n+BigInt(alphabet.indexOf(c))}
  return Buffer.from('00'.repeat(s.match(/^1*/)[0].length)+n.toString(16).padStart(Math.ceil(n.toString(16).length/2)*2,'0'),'hex')
}
assert.equal(sha(raw),'57927ad16e421871264a46264395f727cefbaf8634101b37b6fddbbc74c1d426')
assert.equal(raw.length,29*43408)
const leader=createPublicKey({format:'der',type:'spki',key:Buffer.concat([Buffer.from('302a300506032b6570032100','hex'),dec58('bitHUmbKSQDTGoyoiW3BeqaGWdyV5sS3nYt5SduUHfb')])})
function merkle(p,i){
  const end=p.length-120
  let node=createHash('sha256').update('\x00SOLANA_MERKLE_SHREDS_LEAF').update(p.subarray(64,end)).digest()
  for(let off=end;off<p.length;off+=20){
    const peer=p.subarray(off,off+20),me=node.subarray(0,20)
    node=createHash('sha256').update('\x01SOLANA_MERKLE_SHREDS_NODE').update(i&1?peer:me).update(i&1?me:peer).digest()
    i>>=1
  }
  return node
}
let prev
const chunks=[],payload=[],protectedData=[],missing=[],slices=[]
for(let j=0;j<29;j++){
  const group=raw.subarray(j*43408,(j+1)*43408), rows=[],gone=[]
  let root
  for(let i=0;i<36;i++){
    const d=i<32,at=d?i*1203:38496+(i-32)*1228
    const p=group.subarray(at,at+(d?1203:1228))
    const computed=merkle(p,i)
    if(!root)root=computed
    assert.deepEqual(computed,root)
    assert(verify(null,root,leader,p.subarray(0,64)))
    if(prev)assert.deepEqual(p.subarray(-152,-120),prev)
    assert.equal(p.readBigUInt64LE(65),488744004n)
    assert.equal(p.readUInt32LE(73),j*32+i%32)
    assert.equal(p.readUInt32LE(79),j*32)
    assert.equal(p[64],d?0x96:0x66)
    if(d){
      assert.equal(p.readUInt16LE(83),1)
      assert.equal(!!(p[85]&128),j===28&&i===31)
      const n=p.readUInt16LE(86);assert(n>=88&&n<=1051)
      payload.push(p.subarray(88,n))
      if(p[85]&64)slices.push(payload.length)
      const row=p.subarray(64,1051)
      protectedData.push(row)
      if(i<3||i===31){missing.push(row);gone.push(row)}
      else rows.push(row)
    }else{
      assert.equal(p.readUInt16LE(87),i-32)
      rows.push(p.subarray(89,1076))
    }
  }
  prev=root
  assert.equal(rows.length,32)
  chunks.push(Buffer.concat([...rows,Buffer.from(sha(Buffer.concat(gone)),'hex')]))
}
const bytes=Buffer.concat(payload)
assert.equal(sha(bytes),'121ef2482013a2221d3c8033ee7866ba03ea8595302d79cd8a9b69684749a627')
assert.equal(ref.parentSlot,488744003)
assert.equal(ref.blockhash,'2CeAgqv2dcj3qGs3KVjivcZgKXe5KGDhZNoaseKbmW8W')
assert.equal(ref.signatures.length,490)
assert.deepEqual(bytes.subarray(-40,-8),dec58(ref.blockhash))
let pos=0
for(const sig of ref.signatures){const found=bytes.indexOf(dec58(sig),pos);assert(found>=pos);pos=found+64}
const names=['slot0.bin','slot1.bin','slot2.bin','slot3.bin']
for(const name of names) assert(!fs.existsSync(name),'Output already exists: '+name)
for(const [i,name] of names.entries()){
  const out=Buffer.concat(chunks.slice(i*8,(i+1)*8))
  fs.writeFileSync(name,out,{flag:'wx'})
  console.log(name,out.length,sha(out))
}
console.log('Verified all 29 leader-signed sets, 1044 packet proofs, and inter-set links')
console.log({bytes:bytes.length,payloadSHA:sha(bytes),completeSHA:sha(Buffer.concat(protectedData)),missing:missing.length,heldBytes:Buffer.concat(missing).length,batches:slices.length,tx:ref.signatures.length,blockhash:ref.blockhash})
