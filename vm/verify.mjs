// Public verifier. No signer, Lean binary, private inputs or network access.
import {createHash,timingSafeEqual} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
const H=(...a)=>createHash('sha256').update(Buffer.concat(a)).digest()
const eq=(a,b)=>assert.ok(timingSafeEqual(a,b),'transcript mismatch')
const hex=s=>Buffer.from(s,'hex')
const codeDigest=hex('326470060b6bcb719e7378b5f3f6acb0f0219522ca64ebc7267b74e6f690e961')
const textDigest=hex('7cacbf41d6c64ca01b43cb58c0961854150db96fe5882a5eb90fe1cf66431aa2')
const read=(file,symbol)=>hex(readFileSync(new URL('../lean/'+file+'.lean',import.meta.url),'utf8')
  .match(new RegExp('def '+symbol+' [^\\n]*?Hex.decode "([a-f0-9]+)"'))[1])
const code=read('Svm','vaultCode'),text=read('Svm','vaultText')
const u64=n=>BigInt.asUintN(64,n)
const word=n=>{const b=Buffer.alloc(8);b.writeBigUInt64LE(n);return b}
function account(key,owner,data,signer){
  return Buffer.concat([Buffer.of(255,signer,1,0,0,0,0,0),key,owner,word(0n),
    word(BigInt(data.length)),data,Buffer.alloc(10248)])
}
// Re-execute every public instruction, leaving the two account balances as
// symbolic wires. Reject changes to the code, path, conditional tests and stores.
export function replay(amount){
  eq(H(code),codeDigest);eq(H(text),textDigest)
  const owner=read('Wallet','records'),root=read('Wallet','root'),names=read('Wallet','names')
  const program=read('Wallet','tokenizer'),zero=Buffer.alloc(32),empty=Buffer.alloc(0)
  const mem=Buffer.concat([word(3n),account(owner,zero,empty,1),account(root,program,owner,0),
    account(names,zero,empty,0),word(8n),word(amount),program])
  const base=0x400000000n,reg=Array(11).fill(0n)
  reg[1]=base
  let pc=0,log='',readX=false,readY=false
  const path=[],written=new Map(),constraints=[]
  while(path.length<130){
    path.push(pc)
    const at=pc*8,op=code[at],d=code[at+1]&15,s=code[at+1]>>4,off=code.readInt16LE(at+2)
    const imm=BigInt(code.readInt32LE(at+4)),x=reg[d],y=reg[s]
    let next=pc+1
    if(op===0x79||op===0x71){
      const o=Number(y+BigInt(off)-base)
      if(o===10416||o===20784){
        assert.equal(op,0x79)
        if(o===10416){assert.equal(pc,144);readX=true;reg[d]='X'}
        else{assert.equal(pc,146);readY=true;reg[d]='Y'}
      } else reg[d]=op===0x79?mem.readBigUInt64LE(o):BigInt(mem.readUInt8(o))
    }else if(op===0x7b){
      const offset=Number(x+BigInt(off)-base)
      assert.ok(!written.has(offset))
      written.set(offset,y)
    }else if(op===0x18){reg[d]=u64((imm&0xffffffffn)|(BigInt(code.readUInt32LE(at+12))<<32n));next++}
    else if(op===0x07)reg[d]=u64(x+imm)
    else if(op===0x0f){
      if(pc===148){assert.equal(x,amount);assert.equal(y,'Y');reg[d]='Y+k';constraints.push(amount)}
      else reg[d]=u64(x+y)
    }else if(op===0x1f){
      assert.equal(pc,147);assert.equal(x,'X');assert.equal(y,amount)
      reg[d]='X-k';constraints.push(u64(-amount))
    }else if(op===0x57)reg[d]=x&imm
    else if(op===0xb7)reg[d]=u64(imm)
    else if(op===0xbf)reg[d]=y
    else if(op===0x85){
      assert.equal(imm,0x207559bdn)
      log=text.subarray(Number(reg[1]),Number(reg[1]+reg[2])).toString()
      reg[0]=0n
    }else if(op===0x95){
      assert.ok(readX&&readY)
      assert.equal(reg[0],0n)
      assert.equal(path.length,95)
      assert.equal(log,'lean-svm: vault transfer ok')
      assert.deepEqual([...written],[[10416,'X-k'],[20784,'Y+k']])
      assert.deepEqual(constraints,[u64(-amount),amount])
      return {path:Buffer.from(path),constraints}
    }else{
      let jump
      if(pc===145){
        assert.equal(op,0x2d);assert.equal(x,amount);assert.equal(y,'X')
        jump=false // certified by carry(X + 2^64 - k) = 1
      }else if(pc===149){
        assert.equal(op,0xbd);assert.equal(x,'Y');assert.equal(y,'Y+k')
        jump=true // certified by carry(Y + k) = 0
      }else{
        assert.equal(typeof x,'bigint')
        switch(op){
          case 5:jump=true;break
          case 0x15:jump=x===u64(imm);break
          case 0x1d:jump=x===y;break
          case 0x55:jump=x!==u64(imm);break
          case 0x5d:jump=x!==y;break
          case 0x2d:jump=x>y;break
          case 0x35:jump=x>=u64(imm);break
          case 0xa5:jump=x<u64(imm);break
          case 0xbd:jump=x<=y;break
          default:throw Error('opcode outside Vault')
        }
      }
      if(jump)next+=off
    }
    pc=next
  }
  throw Error('instruction limit')
}
function checkWire(first,next,op,k){
  const tape=20+8*op,carry=36+8*op
  const unpack=v=>{
    const incoming=u64(v.readBigUInt64LE(carry)<<1n)
    const x=BigInt(v.readUInt32LE(16))^(op?0xffffffffn:0n)
    return [x^incoming,k^incoming,v.readBigUInt64LE(tape),incoming]
  }
  const [a,b,r,c]=unpack(first),[x,y,s]=unpack(next)
  assert.equal(first.readBigUInt64LE(carry),(a&b)^(a&y)^(b&x)^r^s^c)
}
function flags(v){return (v[43]>>7)|((v[51]>>7)<<1)}
function challenges(seed){
  const out=[]
  for(let i=0;i<16 && out.length<219;i++)for(let b of H(seed,Buffer.of(3,i))){
    for(let n=0;n<4;n++,b>>=2)if((b&3)<3)out.push(b&3)
  }
  assert.ok(out.length>=219)
  return out
}
export function verify(b,expected){
  assert.equal(b.length,36977)
  assert.equal(b.subarray(0,4).toString(),'LVM1')
  const amount=BigInt(b.readUInt32LE(20))
  assert.ok(amount>0n&&amount<=1000000n)
  if(expected!==undefined)assert.equal(amount,BigInt(expected))
  assert.equal(b[24],0)
  const {path,constraints}=replay(amount)
  eq(b.subarray(25,57),codeDigest);eq(b.subarray(57,89),textDigest)
  eq(b.subarray(89,121),H(path))
  const seed=b.subarray(153,185),indices=challenges(seed)
  let input=Buffer.alloc(32),trace=Buffer.alloc(32)
  for(let j=0;j<219;j++){
    const ix=indices[j],p=185+j*168
    const a=b.subarray(p,p+52),n=b.subarray(p+52,p+104)
    for(let op=0;op<2;op++)checkWire(a,n,op,constraints[op])
    const pre=[],views=[],bits=[]
    for(const [i,v] of [[ix,a],[(ix+1)%3,n]]){
      pre[i]=H(Buffer.of(1,i),v.subarray(0,20))
      views[i]=H(Buffer.of(2,i),v)
      bits[i]=flags(v)
    }
    const closed=(ix+2)%3
    pre[closed]=b.subarray(p+104,p+136)
    views[closed]=b.subarray(p+136,p+168)
    bits[closed]=1^flags(a)^flags(n)
    input=H(input,...pre);trace=H(trace,...views,Buffer.from(bits))
  }
  eq(input,b.subarray(121,153))
  eq(H(b.subarray(0,153),trace),seed)
  return {program:'lean-svm Vault',amount:Number(amount),exit:0,instructions:path.length,rounds:219}
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  try{console.log('PASS',verify(readFileSync(process.argv[2]),process.argv[3]))}
  catch{console.error('REJECT invalid Vault statement or proof');process.exitCode=1}
}
