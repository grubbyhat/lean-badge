// Isolated Helius integration test. This process never takes a wallet or external RPC.
import {createSprClient,ShieldedKeypair,LocalKeys,Wallet,buildRegistrationTransaction,
  buildDepositTransaction,buildTransferTransaction,syncWallet,SOL_MINT} from '@heliuslabs/spr'
import {ShieldedAddress,X25519PublicKey} from '@heliuslabs/spr/keypair'
import {decodeOutputData,decodeConfidential} from '@heliuslabs/spr/transaction'
import {signTransactionWithSigners,getSignatureFromTransaction,sendTransactionWithoutConfirmingFactory,lamports} from '@solana/kit'
import {writeFileSync} from 'node:fs'
import {randomInt,createHash} from 'node:crypto'
import assert from 'node:assert/strict'
import {setTimeout as sleep} from 'node:timers/promises'
const solanaRpcUrl='http://127.0.0.1:8899'
assert.equal(process.env.SOLANA_RPC_URL,solanaRpcUrl)
const client=await createSprClient({solanaRpcUrl,indexerUrl:'http://127.0.0.1:8784',proverUrl:'http://127.0.0.1:3001',
  indexerConfig:{poll:{numRetries:90,delayMs:250n,maxDelayMs:1500n}}})
const rpc=client.solanaRpc
const sha=b=>createHash('sha256').update(b).digest('hex')
async function landed(sig) {
  for(let i=0;i<150;i++){
    const s=(await rpc.getSignatureStatuses([sig],{searchTransactionHistory:true}).send()).value[0]
    if(s?.err)throw Error('localnet failure '+JSON.stringify(s.err))
    if(s && ['confirmed','finalized'].includes(s.confirmationStatus))return s.slot
    await sleep(200)
  }
  throw Error('No confirmed status')
}
async function submit(tx,signer) {
  const signed=await signTransactionWithSigners([signer],tx)
  const sig=getSignatureFromTransaction(signed)
  await sendTransactionWithoutConfirmingFactory({rpc})(signed,{commitment:client.commitment})
  const slot=await landed(sig)
  return {slot,sig}
}
const make=()=>{
  const kp=ShieldedKeypair.generate()
  return {kp,signer:kp.toSolanaSigner(),identity:kp.shieldedAddress(),keys:LocalKeys.fromKeypair(kp,client.proofService)}
}
const a=make(),b=make()
const badge=process.env.RECEIVER
if(badge){
  assert.match(badge,/^04[a-f0-9]{64}$/)
  b.identity=ShieldedAddress.fromPublicKeys(b.kp.signingPublicKey(),b.kp.nullifierPublicKey(),X25519PublicKey.fromBytes(Buffer.from(badge,'hex')))
}
const pub=Buffer.from(b.identity.viewingPublicKey.toBytes())
for(const party of [a,b]){
  const owner=party.signer.address
  await landed(await rpc.requestAirdrop(owner,lamports(2_000_000_000n)).send())
  const tx=await buildRegistrationTransaction({client,owner,address:party.identity})
  await submit(tx,party.signer)
}
console.log('Two disposable recipients registered on isolated localnet')
const wallet=new Wallet({identity:a.identity})
const sync=async(w,k)=>syncWallet({client,wallet:w,keys:k,config:{requireSlot:await rpc.getSlot().send()}})
const total=100000000n
const deposit=await buildDepositTransaction({client,feePayer:a.signer.address,recipient:a.signer.address,amount:total})
await submit(deposit,a.signer)
await sync(wallet,a.keys)
assert.equal(wallet.balance(SOL_MINT).amount,total)
console.log('Sender deposit indexed and decrypted')
const amount=BigInt(randomInt(1000,99000))*1000n
const tx=await buildTransferTransaction({client,wallet,keys:a.keys,owner:a.kp,feePayer:a.signer.address,recipient:b.signer.address,amount})
console.log('Private transfer proof built')
const {slot,sig}=await submit(tx,a.signer)
console.log('Localnet confirmed',sig,slot.toString())
const indexed=await client.getShieldedTransactionsBySignature(sig,{...client.indexerConfig,requireSlot:slot},{timeoutMs:45000})
const matches=indexed.transactions.map(r=>r.transaction).filter(t=>t.txSignature===sig && t.slot===slot && !t.proofless && t.nullifiers.length>0)
assert.equal(matches.length,1)
const found=matches[0]
const outputs=[]
for(const [index,o] of found.outputSlots.entries()){
  const raw=Buffer.from(o.payload)
  console.log('output',index,'bytes',raw.length)
  if(raw.length!==89)continue
  const d=decodeOutputData(raw)
  if(d.scheme!==3||d.encoding!=='encrypted'||!pub.equals(d.body.subarray(0,33)))continue
  const ordinal=Buffer.alloc(4);ordinal.writeUInt32BE(index)
  outputs.push(Buffer.concat([found.txViewingPublicKey.toBytes(),found.salt,ordinal,raw]))
}
assert.equal(outputs.length,1,'One confidential output must target the receiver')
const frame=outputs[0]
assert.equal(frame.length,142)
await sync(wallet,a.keys)
assert.ok(wallet.balance(SOL_MINT).amount===total-amount,'Private change mismatch')
if(!badge){
  const recipient=new Wallet({identity:b.identity})
  await sync(recipient,b.keys)
  assert.ok(recipient.balance(SOL_MINT).amount===amount,'Recipient balance mismatch')
  console.log('SDK independent receiving balance check passed')
}
const receipt={network:'isolated-localnet',signature:sig,slot:String(slot),index:frame.readUInt32BE(49),
  outputHash:sha(frame),amountHash:sha(String(amount)),spentInputs:found.nullifiers.length}
writeFileSync('output.bin',frame)
writeFileSync('receipt.json',JSON.stringify(receipt,null,2))
console.log('Indexed recipient output SHA-256',receipt.outputHash)
console.log('SHA-256 of decimal lamports for comparison',receipt.amountHash)
