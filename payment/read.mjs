// Read-only. Public recipient and signature in, ciphertext and metadata out.
import {createSprClient} from '@heliuslabs/spr'
import {decodeOutputData} from '@heliuslabs/spr/transaction'
import {SignedTeePolicy} from '@heliuslabs/spr/client'
import {createHash} from 'node:crypto'
import {writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'

let phase='configure Helius devnet'
const report=s=>process.stdout.write(s+'\n')
for(const k of ['debug','trace','info','warn','log','error'])console[k]=()=>{}
async function run(){
  const [sig,dest]=process.argv.slice(2)
  assert.match(sig,/^[1-9A-HJ-NP-Za-km-z]{86,88}$/)
  assert.match(dest,/^04[0-9a-f]{64}$/)
  const pub=Buffer.from(dest,'hex')
  const url=new URL(process.env.SOLANA_RPC_URL)
  assert.ok(url.protocol==='https:' && url.hostname.endsWith('.helius-rpc.com') && url.searchParams.has('api-key'))
  url.hostname='devnet.helius-rpc.com'
  delete process.env.SOLANA_RPC_URL
  const original=globalThis.fetch
  globalThis.fetch=(input,opts)=>{
    const target=new URL(input.url??input)
    assert.equal(target.origin,'https://devnet.helius-rpc.com')
    return original(input,{...opts,redirect:'error'})
  }
  const client=await createSprClient({solanaRpcUrl:url.href,proverTee:SignedTeePolicy.forNetwork('devnet')})
  const rpc=client.solanaRpc
  assert.equal(await rpc.getGenesisHash().send(),'EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG')
  phase='confirm transfer'
  const status=(await rpc.getSignatureStatuses([sig],{searchTransactionHistory:true}).send()).value[0]
  assert.ok(status && !status.err)
  const slot=status.slot
  assert.equal(status.confirmationStatus,'finalized')
  assert.ok(slot>0 && slot<=4294967295n)
  const q=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
    jsonrpc:'2.0',id:1,method:'getTransaction',params:[sig,{commitment:'finalized',encoding:'base64',maxSupportedTransactionVersion:1}]
  })})
  const tx=(await q.json()).result
  assert.ok(tx && tx.meta.err===null && BigInt(tx.slot)===slot)
  assert.ok(tx.meta.logMessages.includes('Program ring1GaLCuJnkUMVkX2JeZLTTX17wKsV4fZmPVzXANW success'))
  const bytes=Buffer.from(tx.transaction[0],'base64')
  phase='read indexed transfer'
  const response=await client.getShieldedTransactionsBySignature(sig,{...client.indexerConfig,requireSlot:slot},{timeoutMs:30000})
  const matches=response.transactions.map(item=>item.transaction).filter(t=>t.txSignature===sig && t.slot===slot && !t.proofless && t.nullifiers.length>0)
  assert.equal(matches.length,1)
  const t=matches[0]
  const records=[]
  for(const [index,slot] of t.outputSlots.entries()){
    const raw=Buffer.from(slot.payload)
      if(raw.length!==89||!pub.equals(raw.subarray(6,39)))continue
    const d=decodeOutputData(raw)
    if(d.scheme!==3 || d.encoding!=='encrypted' || !pub.equals(d.body.subarray(0,33)))continue
    const i=Buffer.alloc(4)
    i.writeUInt32BE(index)
    records.push(Buffer.concat([t.txViewingPublicKey.toBytes(),t.salt,i,raw]))
  }
  phase='match indexed recipient'
  assert.equal(records.length,1)
  const frame=records[0]
  assert.equal(frame.length,142)
  phase='match finalized transaction bytes'
  assert.ok(bytes.includes(frame.subarray(53)) && bytes.includes(frame.subarray(0,49)))
  const outputHash=createHash('sha256').update(frame).digest('hex')
  const receipt={network:'devnet',signature:sig,slot:String(slot),index:frame.readUInt32BE(49),outputHash,spentInputs:t.nullifiers.length}
  writeFileSync('output.bin',frame)
  writeFileSync('receipt.json',JSON.stringify(receipt,null,2))
  report('Finalized devnet slot '+slot+', output '+receipt.index+'.')
}
run().catch(()=>{report('Cannot '+phase+'. Check your devnet transaction, receiver and connection.');process.exitCode=1})
