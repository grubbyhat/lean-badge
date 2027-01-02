// Minimal offline Solana OS ABI harness for an already built verifier.
// No host math or crypto functions. No wall-clock claims from this test.
import {readFileSync} from 'node:fs'
import assert from 'node:assert/strict'

const binary=readFileSync(process.argv[2]), original=readFileSync(process.argv[3])
assert.equal(original.length,288)
const mod=new WebAssembly.Module(binary)
function run(file,button,expected,full=false){
  const stack=[],refs=new Map()
  let id=0,clock=0,verdict='',progress='',ex
  const bytes=()=>new Uint8Array(ex.memory.buffer)
  const read=(p,n)=>Buffer.from(bytes().subarray(p,p+n)).toString('latin1')
  const push=x=>stack.push(x)
  const index=i=>i<0?stack.length+i:i-1
  const at=i=>stack[index(i)]
  const api={
    'fs.size':name=>{assert.equal(name,'proof.bin');return file.length},
    'fs.read':(name,o=0,n=file.length)=>{assert.equal(name,'proof.bin');return file.subarray(o,o+n).toString('latin1')},
    'ui.clear':()=>{},'ui.hint':()=>{},
    'ui.label':(x,y)=>({widget:true,color(){},text(_,s){
      if(y===39 && s.startsWith('Proof '))verdict=s
      if(y===179)progress=s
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
    fd_close:()=>0,fd_fdstat_get:()=>8,fd_seek:()=>8,
    fd_write(fd,p,n,out){
      const v=new DataView(ex.memory.buffer)
      let len=0
      for(let i=0;i<n;i++)len+=v.getUint32(p+i*8+4,true)
      v.setUint32(out,len,true)
      return 0
    }
  }
  ex=new WebAssembly.Instance(mod,{badge,wasi_snapshot_preview1}).exports
  ex._initialize()
  ex.on_start()
  if(button!=null)ex.on_key(button,0)
  ex.on_key(4,0)
  for(let i=0;i<1300&&!verdict;i++)ex.on_tick(30)
  assert.equal(verdict,expected)
  if(full)assert.match(progress,/1202 steps/)
  console.log(verdict,progress)
}
run(original,null,'Proof valid',true)
run(original,3,'Proof rejected',true)
run(original,2,'Proof rejected',true)
run(original.map((v,i)=>i<32?255:v),null,'Proof rejected')
run(original.map((v,i)=>i>=32&&i<96?0:v),null,'Proof rejected')
run(original.map((v,i)=>i===103?v^1:v),null,'Proof rejected')
run(original.map((v,i)=>i>=224?255:v),null,'Proof rejected')
