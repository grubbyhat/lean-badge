// One-shot confidential test on public Solana DEVNET only.
// Only new disposable identities. No mainnet endpoints or wallet imports.
import {readFileSync,writeFileSync,existsSync} from 'node:fs'
import {randomInt} from 'node:crypto'
import {setTimeout as sleep} from 'node:timers/promises'
import assert from 'node:assert/strict'
import {createSprClient,ShieldedKeypair,SigningKey,LocalKeys,Wallet,buildRegistrationTransaction,
  buildDepositTransaction,buildTransferTransaction,syncWallet,SOL_MINT} from '@heliuslabs/spr'
import {ShieldedAddress,X25519PublicKey} from '@heliuslabs/spr/keypair'
import {resolveRegisteredAddress} from '@heliuslabs/spr/wallet'
import {SignedTeePolicy} from '@heliuslabs/spr/client'
import {signTransactionWithSigners,getSignatureFromTransaction,sendTransactionWithoutConfirmingFactory} from '@solana/kit'

const out=(...fields)=>process.stdout.write(fields.join(' ')+'\n')
for(const k of ['debug','trace','info','warn','log','error']) console[k]=()=>{}
let phase='init'
function stop(e){
  out('Stopped at',phase)
  for(let i=0;e&&i<5;i++,e=e.cause){
    const code=String(e.code||e.name||'')
    if(/^[a-zA-Z0-9_-]{1,64}$/.test(code))out(code)
    if(/^[a-z0-9_-]{1,70}$/.test(e.details?.check??''))out('check',e.details.check)
    if(e.context?.code!=null && Number.isInteger(e.context.code))out('program',e.context.code)
  }
  process.exitCode=1
}
process.on('uncaughtException',stop)
process.on('unhandledRejection',stop)
const solanaRpcUrl=process.env.SOLANA_RPC_URL
const url=new URL(solanaRpcUrl)
assert.equal(url.origin,'https://devnet.helius-rpc.com')
assert.ok(url.searchParams.has('api-key'))
delete process.env.SOLANA_RPC_URL
const fetchOrig=globalThis.fetch
globalThis.fetch=async (input,opts)=>{
  const dest=new URL(input.url??input)
  if(dest.origin!==url.origin){
    assert.ok(['https://d3gbdb0egjwcw9.cloudfront.net/tee-policy/v2/devnet.json','https://d3gbdb0egjwcw9.cloudfront.net/tee-policy/devnet.json'].includes(dest.href))
    return fetchOrig(dest,{signal:opts?.signal,redirect:'error'})
  }
  return fetchOrig(input,{...opts,redirect:'error'})
}
const dev='EtWTRABZaYq6iMfeYKouRu166VU2xqa1wcaWoxPkrZBG'
const client=await createSprClient({solanaRpcUrl,proverTee:SignedTeePolicy.forNetwork('devnet'),
  indexerConfig:{poll:{numRetries:45,delayMs:500n,maxDelayMs:1600n}}})
const rpc=client.solanaRpc
phase='verify devnet'
assert.equal(await rpc.getGenesisHash().send(),dev)
const input=Buffer.from(readFileSync(0,'utf8').trim(),'base64')
assert.equal(input.length,64)
const badge=readFileSync('receiver.txt','utf8').trim()
assert.match(badge,/^04[a-f0-9]{64}$/)
const pub=Buffer.from(badge,'hex')
function actor(key){
  const kp=ShieldedKeypair.fromKeypair(SigningKey.fromEd25519Bytes(new Uint8Array(key)))
  return {kp,signer:kp.toSolanaSigner(),identity:kp.shieldedAddress(),keys:LocalKeys.fromKeypair(kp,client.proofService)}
}
const a=actor(input.subarray(0,32)),b=actor(input.subarray(32))
input.fill(0)
b.identity=ShieldedAddress.fromPublicKeys(b.kp.signingPublicKey(),b.kp.nullifierPublicKey(),X25519PublicKey.fromBytes(pub))
const mode=process.argv[2]
const balance=async party=>(await rpc.getBalance(party.signer.address).send()).value
const valid=async party=>{
  const registered=await resolveRegisteredAddress({rpc:client,owner:party.signer.address})
  if(!registered)return false
  assert.ok(Buffer.from(registered.address.viewingPublicKey.toBytes()).equals(party.identity.viewingPublicKey.toBytes()))
  return true
}
async function landed(sig) {
  for(let i=0;i<55;i++){
    const s=(await rpc.getSignatureStatuses([sig],{searchTransactionHistory:true}).send()).value[0]
    if(s?.err){out('Transaction failed',JSON.stringify(s.err));throw Error('failed')}
    if(s && ['confirmed','finalized'].includes(s.confirmationStatus))return s.slot
    await sleep(750)
  }
  throw Error('timed out')
}
phase='balances'
out('Devnet disposable sender',a.signer.address,'lamports',await balance(a))
out('Devnet receiver',b.signer.address,'lamports',await balance(b))
phase='registry check'
out('Registered',await valid(a),await valid(b))
const journal=existsSync('journal.json')?JSON.parse(readFileSync('journal.json','utf8')):{}
async function submit(name,tx,signers){
  assert.ok(!journal[name],'Already attempted')
  const signed=await signTransactionWithSigners(signers,tx)
  const sig=getSignatureFromTransaction(signed)
  const sim=(await rpc.simulateTransaction(kit.getBase64EncodedWireTransaction(signed),{encoding:'base64',sigVerify:true,commitment:'confirmed'}).send()).value
  if(sim.err){
    out('Preflight',JSON.stringify(sim.err))
    for(const line of sim.logs??[])if(/^Program [A-Za-z0-9]+ failed: custom program error: 0x[0-9a-f]+$/.test(line))out(line)
    throw Error('Preflight failed')
  }
  assert.equal(await rpc.getGenesisHash().send(),dev)
  journal[name]=sig
  writeFileSync('journal.json',JSON.stringify(journal))
  out('Submitting',name,sig)
  await sendTransactionWithoutConfirmingFactory({rpc})(signed,{commitment:'confirmed'})
  const slot=await landed(sig)
  out('Confirmed',name,'slot',String(slot))
}
const kit=await import('@solana/kit')
if(mode==='attest'){phase='attest';await client.attestProver();out('Attested')}
if(mode==='register'){
  for(const party of [a,b]){
    if(await valid(party))continue
    phase=party===a?'registerSender':'registerViewer'
    const tx=await buildRegistrationTransaction({client,owner:party.signer.address,address:party.identity,payer:a.signer.address})
    await submit(phase,tx,party===a?[a.signer]:[a.signer,b.signer])
  }
}
const synced=async()=>{
  const wallet=new Wallet({identity:a.identity})
  await syncWallet({client,wallet,keys:a.keys,config:{requireSlot:await rpc.getSlot().send()}})
  return wallet
}
const total=10000000n
if(mode==='deposit'||mode==='pay'){
  assert.ok(await valid(a) && await valid(b))
  if(mode==='deposit'&&!journal.deposit){
    phase='deposit'
    const tx=await buildDepositTransaction({client,feePayer:a.signer.address,recipient:a.signer.address,amount:total})
    await submit('deposit',tx,[a.signer])
  }
  phase='indexer and sender balance'
  const wallet=await synced()
  assert.ok(wallet.balance(SOL_MINT).amount===total)
  out('Deposit indexed. Sender balance confirmed.')
  if(mode==='pay'&&!journal.transfer){
    phase='prove'
    const amount=BigInt(randomInt(1000000,9000001))
    const tx=await buildTransferTransaction({client,wallet,keys:a.keys,owner:a.kp,
      feePayer:a.signer.address,recipient:b.signer.address,amount})
    out('Private proof prepared')
    phase='transfer'
    await submit('transfer',tx,[a.signer])
    phase='check change'
    const after=await synced()
    assert.ok(after.balance(SOL_MINT).amount===total-amount)
    out('Private change verified')
  }
}
