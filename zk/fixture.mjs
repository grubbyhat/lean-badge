// Capture only the SDK's public reply. No files, signing or submission.
import assert from 'node:assert/strict'

export function publicProof({resolution,proof}) {
  assert.ok(!proof.commitment && !proof.commitmentPok,'Wrong proof family')
  const fields=[resolution.publicInputHash,proof.a,proof.b,proof.c]
  assert.ok(fields.every(x=>x instanceof Uint8Array))
  assert.deepEqual(fields.map(x=>x.length),[32,64,128,64])
  return Buffer.concat(fields)
}

// Use the returned keys in the devnet SDK builder. Do not pass an owner
// override, which selects the EdDSA circuit. Read the result only after
// the SDK checks its response and successfully assembles the transaction.
export function capture(authority) {
  let packet
  const keys=new Proxy(authority,{
    get(target,prop) {
      if(prop==='proveIndexed')return async (request,context)=>{
        packet=undefined
        assert.equal(request.circuit,'transfer')
        assert.equal(request.payload.inputs.length,1)
        assert.equal(request.payload.outputs.length,2)
        const reply=await target.proveIndexed(request,context)
        packet=publicProof(reply)
        return reply
      }
      const value=Reflect.get(target,prop,target)
      return typeof value==='function'?value.bind(target):value
    }
  })
  return {keys,read(){
    assert.ok(packet,'No public proof captured')
    const result=packet
    packet=undefined
    return result
  }}
}
