import {createSprClient} from '@heliuslabs/spr'
import assert from 'node:assert/strict'
const solanaRpcUrl='http://127.0.0.1:8899'
assert.equal(process.env.SOLANA_RPC_URL,solanaRpcUrl)
const client=await createSprClient({solanaRpcUrl,indexerUrl:'http://127.0.0.1:8784',proverUrl:'http://127.0.0.1:3001'})
console.log('validator slot',await client.solanaRpc.getSlot().send())
