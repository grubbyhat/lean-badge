// Minimal offline Solana OS ABI harness for an already built prover.
// The only cryptographic host function supplies randomness. No wall-clock claims from this test.
import {verify} from './verify.mjs'
import {randomFillSync} from 'node:crypto'
import {readFileSync,writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'

const binary=readFileSync(process.argv[2])
const mod=new WebAssembly.Module(binary)
function run(button){
  let output=""
  const stack=[],refs=new Map()
  let id=0,clock=0,verdict='',progress='',ex
  const bytes=()=>new Uint8Array(ex.memory.buffer)
  const read=(p,n)=>Buffer.from(bytes().subarray(p,p+n)).toString('latin1')
  const push=x=>stack.push(x)
  const index=i=>i<0?stack.length+i:i-1
  const at=i=>stack[index(i)]
  const api={
    'ui.clear':()=>{},'ui.hint':()=>{},
    'ui.label':(x,y)=>({widget:true,color(){},text(_,s){
      if(y===38)verdict=s
    }}),
    'ui.canvas':()=>({widget:true,rect(){}})
  }
  const badge={
    fail(p,n){throw Error(read(p,n))},millis:()=>clock+=24,
    global(p,n){const k=read(p,n);assert.ok(Object.hasOwn(api,k),k);push(api[k])},
    pop(n){stack.length-=n},remove(i){stack.splice(index(i),1)},
    push_int:push,push_str:(p,n)=>push(read(p,n)),new_table:()=>push(Object.create(null)),
    type(i){const x=at(i);return x==null?0:typeof x==='string'?4:typeof x==='function'?6:typeof x==='number'?2:x.widget?7:5},
    to_bool:i=>at(i)!=null && at(i)!==false,to_int:i=>Number(at(i))|0,
    to_str(i,p,cap){
      const a=Buffer.from(at(i),'latin1')
      if(cap){const b=a.subarray(0,cap-1);bytes().set(b,p);bytes()[p+b.length]=0}
      return a.length
    },
    set(i,p,n){at(i)[read(p,n)]=stack.pop()},get:(i,p,n)=>push(at(i)[read(p,n)]),
    ref(){refs.set(++id,stack.pop());return id},push_ref:r=>push(refs.get(r)),unref:r=>refs.delete(r),
    call(n,r){
      const args=stack.splice(stack.length-n,n),fn=stack.pop(),v=fn(...args)
      if(r===-1)r=v===undefined?0:1
      if(r>0)push(v??null)
      for(let i=1;i<r;i++)push(null)
      return 0
    }
  }
  const wasi_snapshot_preview1={
    random_get(p,n){randomFillSync(bytes().subarray(p,p+n));return 0},
    fd_close:()=>0,fd_fdstat_get:()=>8,fd_seek:()=>8,
    fd_write(fd,p,n,out){
      const v=new DataView(ex.memory.buffer)
      let len=0
      for(let i=0;i<n;i++){
        const size=v.getUint32(p+i*8+4,true)
        output+=read(v.getUint32(p+i*8,true),size);len+=size
      }
      v.setUint32(out,len,true)
      return 0
    }
  }
  ex=new WebAssembly.Instance(mod,{badge,wasi_snapshot_preview1}).exports
  ex._initialize()
  ex.on_start()
  if(button!=null)ex.on_key(button,0)
  ex.on_key(4,0)
  for(let i=0;i<4000 && verdict!=='Proof generated';i++)ex.on_tick(30)
  assert.equal(verdict,'Proof generated')
  ex.on_key(4,0)
  for(let i=0;i<400;i++)ex.on_tick(30)
  const data=Array.from(output.matchAll(/vmp (\d+) ([0-9a-f]+)/g),(m,i)=>{
    assert.equal(+m[1],i)
    return Buffer.from(m[2],'hex')
  })
  const proof=Buffer.concat(data)
  assert.equal(proof.length,36977)
  return proof
}
const first=run(null)
for(const [b,k] of [[first,37],[run(3),500],[run(2),1000000],[run(null),37]]){
  assert.equal(verify(b,k).instructions,95)
  assert.throws(()=>verify(b,k+1))
  for(const i of [0,5,20,24,25,57,89,121,153,185,221,268,320,36976]){
    const edit=Buffer.from(b); edit[i]^=1
    assert.throws(()=>verify(edit))
  }
  if(b!==first)assert.notDeepEqual(first.subarray(121,153),b.subarray(121,153))
}
console.log('PASS 4 executions, 60 rejection checks')
writeFileSync('out/vm/mock.bin',first)
console.log('Lean WASM exported',first.length,'bytes')
