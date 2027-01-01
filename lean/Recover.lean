/- Recover the erasure-protected bytes of Solana data shreds.
   The systematic Vandermonde code used by Solana evaluates a degree <32
   polynomial at 0..63 per byte column. Interpolate directly at each missing
   point instead of allocating two matrices. Each tick has a fixed work bound. -/
namespace Recover

-- GF(256), generator 2, polynomial x^8 + x^4 + x^3 + x^2 + 1.
def powers : ByteArray := Id.run do
  let mut v := 1
  let mut t := ByteArray.emptyWithCapacity 510
  for _ in [0:510] do
    t := t.push v.toUInt8
    v := v * 2
    if v >= 256 then v := v ^^^ 285
  return t

def logs : ByteArray := Id.run do
  let mut t := ByteArray.emptyWithCapacity 256
  for _ in [0:256] do t := t.push 0
  for i in [0:255] do t := t.set! (powers.get! (i)).toNat i.toUInt8
  return t

-- The first 32-n rows are surviving data. The next n are parity
-- rows, whose original indices need not be consecutive.
@[inline] def source (n j : Nat) : Nat := if j < 32 - n then j else j + n

-- log of each Lagrange coefficient, product over j != i of (x-xj)/(xi-xj).
-- All differences are nonzero: x is missing and all 32 points are distinct.
def coefficients (n x : Nat) (ids : ByteArray) : ByteArray := Id.run do
  let mut row := ByteArray.emptyWithCapacity 32
  for i in [0:32] do
    let a := (ids.get! (source n i))
    let mut k := 0
    for j in [0:32] do
      if i != j then
        let b := (ids.get! (source n j))
        k := k + (logs.get! ((x.toUInt8 ^^^ b).toNat)).toNat + 255 - (logs.get! ((a ^^^ b).toNat)).toNat
    row := row.push (k % 255).toUInt8
  return row

def addPiece (out input : ByteArray) (k : Nat) : ByteArray := Id.run do
  let mut b := out
  for i in [0:input.size] do
    let a := (input.get! (i))
    if a != 0 then
      b := b.set! i ((b.get! (i)) ^^^ (powers.get! (k + (logs.get! a.toNat).toNat)))
  return b

structure Job where
  missing : Nat
  -- A live job owns a whole immutable sample. Never mix live and recorded rows.
  rows : Array ByteArray := Array.mkEmpty 0
  points : ByteArray := ByteArray.emptyWithCapacity 0
  width : Nat := 987
  slot : Nat := 0
  group : Nat := 0
  recorded : Bool := false
  working : Bool := false
  failed : Bool := false
  rebuilt : Array ByteArray := Array.emptyWithCapacity 25
  weights : ByteArray := ByteArray.emptyWithCapacity 0
  partialRow : ByteArray := ByteArray.emptyWithCapacity 0
  used : Nat := 0

def Job.done (r : Job) : Nat := r.rebuilt.size

@[inline] def Job.stepWith (r : Job) (readRow : Nat → ByteArray) : Job := Id.run do
  if !r.working then return r
  let x := 32 - r.missing + r.done
  if r.weights.size == 0 then
    let mut z := ByteArray.emptyWithCapacity r.width
    for _ in [0:r.width] do z := z.push 0
    return {r with weights := coefficients r.missing x r.points, partialRow := z}
  let stop := min 32 (r.used + 3)
  let mut b := r.partialRow
  for i in [r.used:stop] do
    b := addPiece b (readRow (source r.missing i)) (r.weights.get! (i)).toNat
  if stop < 32 then return {r with partialRow := b, used := stop}
  -- The withheld original is only consulted after all 32 inputs were combined.
  if b != readRow x then return {r with working := false, failed := true}
  return { r with working := r.done + 1 < r.missing, rebuilt := r.rebuilt.push b, weights := ByteArray.emptyWithCapacity 0, partialRow := ByteArray.emptyWithCapacity 0, used := 0 }

def Job.step (r : Job) : Job := r.stepWith (fun i => r.rows[i]!)

end Recover
