import Recover
import Fast

/- Whole-slot recovery. Every set contains only data rows 3..30 and
   coding rows 0..3. The four omitted rows are never supplied to the device.
   A separate reference digest covers all four, including padding. -/
namespace Slot

def points : ByteArray := Id.run do
  let mut b := ByteArray.emptyWithCapacity 32
  for i in [3:31] do b := b.push i.toUInt8
  for i in [32:36] do b := b.push i.toUInt8
  return b

structure Group where
  rows : Array ByteArray
  fixed : Array ByteArray := Array.mkEmpty 4
  weights : ByteArray := ByteArray.emptyWithCapacity 0
  partialRow : ByteArray := ByteArray.emptyWithCapacity 0
  used : Nat := 0

@[export lean_slot_start] def start (rows : Array ByteArray) : Group := {rows}

@[export lean_slot_step] def advance (g : Group) : Group := Id.run do
  if g.fixed.size == 4 then return g
  if g.weights.size == 0 then
    let x := if g.fixed.size == 3 then 31 else g.fixed.size
    let mut z := ByteArray.emptyWithCapacity 987
    for _ in [0:987] do z := z.push 0
    return {g with weights := Recover.coefficients 0 x points, partialRow := z}
  let stop := min 32 (g.used + 3)
  let mut row := g.partialRow
  for i in [g.used:stop] do
    row := Recover.addPiece row g.rows[i]! (g.weights.get! i).toNat
  if stop < 32 then return {g with partialRow := row, used := stop}
  return {rows := g.rows, fixed := g.fixed.push row}

@[export lean_slot_count] def count (g : Group) : UInt32 := g.fixed.size.toUInt32

@[export lean_slot_repaired] def repaired (g : Group) : ByteArray := Id.run do
  let mut out := ByteArray.emptyWithCapacity 3948
  for row in g.fixed do out := row.copySlice 0 out out.size row.size
  return out

-- Concatenate declared data only, omitting shred headers and padding.
-- The output buffer is passed in by ownership to avoid copying prior groups.
@[export lean_slot_append] def assemble (g : Group) (out : ByteArray) (group slot groups total : UInt32) : ByteArray := Id.run do
  let mut block := out
  if groups == 0 || groups > 40 || group >= groups || total > 1232640 then return ByteArray.emptyWithCapacity 0
  let base := group.toNat * 32
  let last := groups.toNat * 32 - 1
  for i in [0:32] do
    let row := if i < 3 then g.fixed[i]! else if i == 31 then g.fixed[3]! else g.rows[i - 3]!
    let size := (row.get! 22).toNat + (row.get! 23).toNat * 256
    let flags := (row.get! 21).toNat
    if row.size != 987 || row.get! 0 != 0x96 || Fast.le64 row 1 != slot.toUInt64 ||
        (Fast.le64 row 9 &&& 0xffffffff) != (base+i).toUInt64 ||
        (Fast.le64 row 15 &&& 0xffffffff) != base.toUInt64 ||
        (row.get! 19 == 0 && row.get! 20 == 0) ||
        size < 88 || size > 1051 || decide (flags >= 128) != (base+i == last) ||
        (base+i == last && flags < 192) || block.size + (size-88) > total.toNat then
      return ByteArray.emptyWithCapacity 0
    block := row.copySlice 24 block block.size (size-88)
  return block

end Slot
