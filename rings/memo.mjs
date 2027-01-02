// Helius confidential memo for an unregistered, receive-only demo address.
// No wallet, chain, RPC or persisted sender key. Node 22+.
import {createPublicKey,createPrivateKey,diffieHellman,createHash,createHmac,randomBytes,hkdfSync,createCipheriv} from 'node:crypto'
import {readFileSync,writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'
import {pathToFileURL} from 'node:url'

const label=Buffer.from('Lean Rings USB memo v1')
const tag=(key,msg)=>createHmac('sha256',key).update(msg).digest()
export const checksum=m=>createHash('sha256').update(m).digest('hex')
const hex=h=>Buffer.from(h,'hex')
const join=(...v)=>Buffer.concat(v)
const asset=1n,amount=0n
export async function makeMemo(dest,text,useSDK) {
  if(!/^04[0-9a-f]{64}$/.test(dest) || !/^[ -~]{1,48}$/.test(text) || !text.trim())
    throw Error('Expected a public demo address and 1 to 48 printable ASCII characters')
  const recv=hex(dest),memo=Buffer.from(text)
  const fresh=randomBytes(32)
  const priv=createPrivateKey({key:join(hex('302e020100300506032b656e04220420'),fresh),format:'der',type:'pkcs8'})
  const peer=createPublicKey({key:join(hex('302a300506032b656e032100'),recv.subarray(1)),format:'der',type:'spki'})
  const dh=diffieHellman({privateKey:priv,publicKey:peer})
  const tx=join(Buffer.of(4),createPublicKey(priv).export({format:'der',type:'spki'}).subarray(-32))
  let salt,output
  const blind=join(Buffer.of(0),randomBytes(31))
  if(useSDK) {
    const {ViewingKey,ShieldedAddress,ShieldedPublicKey,X25519PublicKey}=await import('@heliuslabs/spr/keypair')
    const {createProofOutput,AssetRegistry,SOL_MINT,encryptConfidentialTransfer}=await import('@heliuslabs/spr/transaction')
    // Fixed public test identifiers supply the SDK's view tag. Only the
    // recipient viewing public key is used for output encryption.
    const address=ShieldedAddress.fromPublicKeys(
      ShieldedPublicKey.fromEd25519(hex('d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a')),
      new Uint8Array(32),X25519PublicKey.fromBytes(recv))
    const out=createProofOutput({ownerAddress:address,asset:SOL_MINT,amount,blinding:blind}).withMemo(memo)
    const viewing=ViewingKey.fromBytes(new Uint8Array(fresh))
    const transfer=encryptConfidentialTransfer(viewing,{outputs:[out],assets:new AssetRegistry()})
    assert.ok(tx.equals(transfer.txViewingPublicKey.toBytes()))
    salt=Buffer.from(transfer.salt)
    output=Buffer.from(transfer.payload[0].data)
  } else salt=randomBytes(16)
  const index=Buffer.alloc(4)
  const meta=join(tx,salt,index)
  // Windows offline sender. Cross-check its wire bytes against the SDK on CI.
  const info=join(Buffer.from('TSPP/hpke/TSPP/tx'),salt,index)
  const key=Buffer.from(hkdfSync('sha256',join(dh,tx,recv),Buffer.alloc(0),info,44))
  const p=Buffer.alloc(16)
  p.writeBigUInt64LE(asset)
  p.writeBigUInt64LE(amount,8)
  const clear=join(p,blind,Buffer.of(0,1,3,memo.length,0),memo)
  const stream=createCipheriv('aes-256-ctr',key.subarray(0,32),join(key.subarray(32),Buffer.of(0,0,0,2)))
  const wire=join(Buffer.of(1,34+clear.length,0,0,0,3),recv,stream.update(clear),stream.final())
  if(output) assert.ok(wire.equals(output),'SDK layout differs from offline sender')
  const frame=join(meta,output??wire)
  // Separate transport integrity check outside the Helius data.
  return join(frame,tag(tag(dh,label),frame))
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const [action,dest]=process.argv.slice(2)
  if(action==='challenge'){
    const secret=randomBytes(8).toString('hex').toUpperCase()
    const data=await makeMemo(dest,secret,true)
    writeFileSync('letter.bin',data)
    writeFileSync('commitment.txt',checksum(secret)+'\n')
    console.log('SDK encrypted a fresh memo. SHA-256 '+checksum(secret))
  } else if(action==='send'||action==='send-sdk'){
    const data=await makeMemo(dest,readFileSync(0,'utf8').replace(/\r?\n$/,''),action==='send-sdk')
    console.log(data.toString('base64'))
  } else throw Error('Choose send, send-sdk or challenge')
}
