import Groups
namespace Reconstruction
set_option maxHeartbeats 2000000
set_option maxRecDepth 4096

abbrev DataRows := Nat → ByteArray

def lengthField (row : ByteArray) := (row.get! 22).toNat + (row.get! 23).toNat * 256

-- Each protected data row omits the 64-byte signature. Only bytes 88..size
-- of the original shred belong to the block, never header bytes or padding.
def fragment (row : ByteArray) : Array UInt8 :=
  row.data.extract 24 (lengthField row - 64)

def payload (d : DataRows) : Nat → Array UInt8
  | 0 => #[]
  | n+1 => payload d n ++ fragment (d n)

def original (d : Nat → DataRows) : Nat → Array UInt8
  | 0 => #[]
  | n+1 => original d n ++ payload (d n) 32

def invalid (row : ByteArray) (slot : UInt32) (base last i : Nat) : Bool :=
  let size := lengthField row
  let flags := (row.get! 21).toNat
  row.size != 987 || row.get! 0 != 0x96 || Fast.le64 row 1 != slot.toUInt64 ||
    (Fast.le64 row 9 &&& 0xffffffff) != (base+i).toUInt64 ||
    (Fast.le64 row 15 &&& 0xffffffff) != base.toUInt64 ||
    (row.get! 19 == 0 && row.get! 20 == 0) ||
    size < 88 || size > 1051 || decide (flags >= 128) != (base+i == last) ||
    (base+i == last && flags < 192)

theorem copy_exact (row dest : ByteArray) (lo : 88 ≤ lengthField row) :
    (row.copySlice 24 dest dest.size (lengthField row - 88)).data =
      dest.data ++ fragment row := by
  unfold ByteArray.copySlice fragment
  change dest.data.extract 0 dest.data.size ++
    row.data.extract 24 (24 + (lengthField row - 88)) ++
    dest.data.extract (dest.data.size + min (lengthField row - 88) (row.data.size - 24))
      dest.data.size = _
  rw [Array.extract_size, Array.extract_empty_of_stop_le_start (by omega : dest.data.size ≤
    dest.data.size + min (lengthField row - 88) (row.data.size - 24)),
    show 24 + (lengthField row - 88) = lengthField row - 64 by omega]
  simp

theorem fragment_size (row : ByteArray) (width : row.size = 987)
    (lo : 88 ≤ lengthField row) (hi : lengthField row ≤ 1051) :
    (fragment row).size = lengthField row - 88 := by
  change row.data.size = 987 at width
  rw [fragment, Array.size_extract]
  omega

theorem payload_le (d : DataRows) {i j : Nat} (h : i ≤ j) :
    (payload d i).size ≤ (payload d j).size := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ ih => simp only [payload, Array.size_append]; omega

theorem original_le (d : Nat → DataRows) {i j : Nat} (h : i ≤ j) :
    (original d i).size ≤ (original d j).size := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ ih => simp only [original, Array.size_append]; omega

abbrev State := Option ByteArray × ByteArray

def appendStep (g : Slot.Group) (group slot groups total : UInt32)
    (i : Nat) (z : State) : Id (ForInStep State) :=
  let row := selectRow g i
  let size := lengthField row
  if invalid row slot (group.toNat * 32) (groups.toNat * 32 - 1) i ||
      z.2.size + (size-88) > total.toNat then
    pure (.done (some (ByteArray.emptyWithCapacity 0), z.2))
  else pure (.yield (none, row.copySlice 24 z.2 z.2.size (size-88)))

def badCount (group groups total : UInt32) : Bool :=
  groups == 0 || groups > 40 || group >= groups || total > 1232640

def finish (z : State) := match z.1 with
  | some r => r
  | none => z.2

theorem assembly_loop (g : Slot.Group) (out : ByteArray) (group slot groups total : UInt32)
    (ok : badCount group groups total = false) :
    Slot.assemble g out group slot groups total =
      finish (forIn [:32] (none,out) (appendStep g group slot groups total) : Id State) := by
  unfold badCount at ok
  unfold Slot.assemble
  rw [ok]
  rfl

end Reconstruction
