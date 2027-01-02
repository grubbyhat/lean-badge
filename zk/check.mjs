// Optional independent reference. Run in a disposable test environment
// with @noble/curves 2.5.2. This file is never built into the app.
import {bn254 as curve} from '@noble/curves/bn254.js'
import {readFileSync} from 'node:fs'
import assert from 'node:assert/strict'
const parse = s => s.match(/.{64}/g).map(l => BigInt('0x'+l))
const blob = readFileSync(process.argv[2])
assert.equal(blob.length,288)
const [input,...proof] = parse(blob.toString('hex'))
const source = readFileSync(new URL('Field.lean',import.meta.url),'utf8')
const k = parse(source.match(/def vk := Hex.decode "([0-9a-f]{1152})"/)[1])
const g = ([x,y]) => curve.G1.Point.fromAffine({x,y})
const h = ([a,b,d,e]) => curve.G2.Point.fromAffine({x:{c0:b,c1:a},y:{c0:e,c1:d}})
function test(n,swap) {
  const pairs = [
    [g(swap?proof.slice(6):proof),h(proof.slice(2))],
    [g(k.slice(4)),h(k.slice(6))],
    [g(k).add(g(k.slice(2)).multiplyUnsafe(n)),h(k.slice(10))],
    [g(swap?proof:proof.slice(6)),h(k.slice(14))]
  ]
  const gt = curve.pairingBatch(pairs.map(([g1,g2])=>({g1,g2})))
  return curve.fields.Fp12.eql(gt,curve.fields.Fp12.ONE)
}
assert.equal(test(input,false),true)
assert.equal(test(input^1n,false),false)
assert.equal(test(input,true),false)
console.log('PASS original accepted, changed statement and swapped proof points rejected')
