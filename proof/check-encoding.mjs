// Optional independent check against the original 36 shreds per set of the
// existing BP26 benchmark. The capture stays local and isn't a proof input.
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import assert from 'node:assert/strict'

const raw = readFileSync(process.argv[2])
assert.equal(createHash('sha256').update(raw).digest('hex'),
  '57927ad16e421871264a46264395f727cefbaf8634101b37b6fddbbc74c1d426')
const src = readFileSync(new URL('./Algebra.lean', import.meta.url), 'utf8')
const matrix = JSON.parse(src.split('def generator : Array (Array UInt8) := ')[1]
  .split('def sum')[0].replaceAll('#', ''))
assert.equal(matrix.length, 4)
for (const row of matrix) assert.equal(row.length, 32)

// Independent log tables, as opposed to the shift-and-XOR encoder in Lean.
const exp = [], log = []
for (let i = 0, v = 1; i < 255; ++i) {
  exp[i] = v
  log[v] = i
  v = v < 128 ? v * 2 : (v * 2) ^ 285
}
let checked = 0
for (let g = 0; g < 29; ++g) {
  const base = 43408 * g
  for (let p = 0; p < 4; ++p) {
    for (let b = 0; b < 987; ++b) {
      let parity = 0
      for (let j = 0; j < 32; ++j) {
        const a = raw[base + j * 1203 + 64 + b]
        if (a) parity ^= exp[(log[a] + log[matrix[p][j]]) % 255]
      }
      assert.equal(parity, raw[base + 38496 + p * 1228 + 89 + b],
        'Parity mismatch at set ' + g + ', row ' + p + ', offset ' + b)
      checked++
    }
  }
}
console.log(checked, 'parity bytes match the original slot 488744004')
