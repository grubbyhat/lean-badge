// One ephemeral recipient, one demonstration packet. Standard Node crypto.
// This process has no Solana signer, network access requirements or key files.
import {generateKeyPairSync,createPublicKey,diffieHellman,hkdfSync,createDecipheriv} from 'node:crypto'
import {createInterface} from 'node:readline'
import assert from 'node:assert/strict'

const {privateKey,publicKey}=generateKeyPairSync('x25519')
const spki=publicKey.export({format:'der',type:'spki'})
const tag=Buffer.concat([Buffer.of(4),spki.subarray(-32)])
console.log(tag.toString('hex'))
const lines=createInterface({input:process.stdin,terminal:false})
for await(const line of lines){
  assert.match(line,/^[a-f0-9]{284}$/)
  const data=Buffer.from(line,'hex')
  assert.equal(data[0],4)
  assert.equal(data.subarray(53,59).toString('hex'),'015400000003')
  assert.ok(data.subarray(59,92).equals(tag))
  const tx=createPublicKey({format:'der',type:'spki',key:Buffer.concat([spki.subarray(0,-32),data.subarray(1,33)])})
  const shared=diffieHellman({privateKey,publicKey:tx})
  const info=Buffer.concat([Buffer.from('TSPP/hpke/TSPP/tx'),data.subarray(33,53)])
  const material=Buffer.from(hkdfSync('sha256',Buffer.concat([shared,data.subarray(0,33),tag]),Buffer.alloc(0),info,44))
  const counter=Buffer.concat([material.subarray(32),Buffer.of(0,0,0,2)])
  const aes=createDecipheriv('aes-256-ctr',material.subarray(0,32),counter)
  const plain=Buffer.concat([aes.update(data.subarray(92)),aes.final()])
  assert.equal(plain.readBigUInt64LE(),1n)
  assert.equal(plain[16],0)
  assert.equal(plain.readUInt16LE(48),0)
  console.log('Offline demo decoded '+plain.readBigUInt64LE(8)+' lamports. No SOL moved.')
  break
}
