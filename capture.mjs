// The only external input is public, pinned data, never executable code.
// https://github.com/Lean-Client/lean-Solana-client/blob/2cfd4ace3d3f60ac24d031bf961a4073781c4d07/tests/erasure.lean
import {readFileSync,writeFileSync} from 'node:fs'
import {createHash} from 'node:crypto'
import assert from 'node:assert/strict'
const raw=readFileSync(process.argv[2])
assert.equal(createHash('sha256').update(raw).digest('hex'),'88def3f0789fa08788b8f3bf73205e8f0972396ce0b64cbb9375b87860d6a824')
const pieces=[], ids=[], frames=[]
for(let i=0;i<64;i++){
  const data=i<32, start=data?i*1203:38496+(i-32)*1228
  const p=raw.subarray(start,start+(data?1203:1228))
  if(!data && !p[64])continue
  assert.equal(p[64],data?0x96:0x66)
  assert.equal(p.readBigUInt64LE(65),474338900n)
  assert.equal(p.readUInt32LE(79),416)
  assert.equal(p.readUInt32LE(73),416+i%32)
  if(!data)assert.equal(p.readUInt16LE(87),i-32)
  // Exclude the leader signature / coding header, chained root and six proof entries.
  const part=p.subarray(data?64:89,p.length-32-6*20)
  assert.equal(part.length,987)
  pieces.push(part.toString('base64'))
  ids.push(i)
  if(frames.length<36) frames.push(p)
}
assert.equal(ids.length,57)
if(process.argv[4])writeFileSync(process.argv[4],Buffer.concat(frames))
// Logical row 57 holds the actual interpolation points (some coding shreds never arrived).
pieces.push(Buffer.concat([Buffer.from(ids),Buffer.alloc(987-57)]).toString('base64'))
writeFileSync(process.argv[3], '#include <lean/lean.h>\nstatic const char rows[][1317]={\n'+pieces.map(s=>JSON.stringify(s)).join(',\n')+'\n};\n'+String.raw`
static unsigned decode(unsigned c) {
    return c>='a'?c-'a'+26:c>='A'?c-'A':c>='0'?c-'0'+52:c=='+'?62:63;
}
lean_object *capture_piece(uint32_t row) {
    if(row>=58) return lean_alloc_sarray(1,0,0);
    lean_object *b=lean_alloc_sarray(1,987,987);
    uint8_t *out=lean_sarray_cptr(b);
    const char *s=rows[row];
    for(unsigned i=0;i<987;i+=3,s+=4) {
        unsigned w=(decode(s[0])<<18)|(decode(s[1])<<12)|(decode(s[2])<<6)|decode(s[3]);
        out[i]=w>>16; out[i+1]=w>>8; out[i+2]=w;
    }
    return b;
}
`)
