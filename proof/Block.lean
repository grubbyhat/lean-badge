import Groups
namespace Reconstruction
set_option maxHeartbeats 350000
set_option maxRecDepth 4096

abbrev DataRows := Nat → ByteArray

abbrev lengthField (row : ByteArray) := (row.get! 22).toNat + (row.get! 23).toNat * 256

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

abbrev invalid (row : ByteArray) (slot : UInt32) (base last i : Nat) : Bool :=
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

abbrev appendStep (g : Slot.Group) (group slot groups total : UInt32)
    (i : Nat) (z : State) : Id (ForInStep State) :=
  let row := selectRow g i
  let size := lengthField row
  if invalid row slot (group.toNat * 32) (groups.toNat * 32 - 1) i ||
      z.2.size + (size-88) > total.toNat then
    pure (.done (some (ByteArray.emptyWithCapacity 0), z.2))
  else pure (.yield (none, row.copySlice 24 z.2 z.2.size (size-88)))

def badCount (group groups total : UInt32) : Bool :=
  groups == 0 || groups > 40 || group >= groups || total > 1232640

def finish (z : State) : ByteArray := Id.run do
  match z.1 with
  | some r => return r
  | none => return z.2

theorem assembly_loop (g : Slot.Group) (out : ByteArray) (group slot groups total : UInt32)
    (ok : badCount group groups total = false) :
    Slot.assemble g out group slot groups total =
      finish (forIn [:32] (none,out) (appendStep g group slot groups total) : Id State) := by
  unfold badCount at ok
  unfold Slot.assemble
  simp only [ok, Bool.false_eq_true, ↓reduceIte]
  generalize (forIn [:32] (none,out) (appendStep g group slot groups total) : Id State) = z
  change State at z
  rcases z with ⟨tag, res⟩
  cases tag <;> rfl

structure Headers (d : DataRows) (group slot groups : UInt32) : Prop where
  valid : ∀ i, i < 32 → invalid (d i) slot (group.toNat*32) (groups.toNat*32-1) i = false
  lengths : ∀ i, i < 32 → 88 ≤ lengthField (d i) ∧ lengthField (d i) ≤ 1051

theorem assemble_exact {d : DataRows} {rows : Rows} (h : Encoded d rows)
    (out : ByteArray) (group slot groups total : UInt32)
    (ok : badCount group groups total = false)
    (hd : Headers d group slot groups)
    (fit : out.size + (payload d 32).size ≤ total.toNat) :
    (Slot.assemble (rebuild rows) out group slot groups total).data =
      out.data ++ payload d 32 := by
  rw [assembly_loop _ _ _ _ _ _ ok]
  let P := fun n (z : State) => z.1 = none ∧ z.2.data = out.data ++ payload d n
  have inv : P 32 (forIn [:32] (none,out)
      (appendStep (rebuild rows) group slot groups total) : Id State) := by
    apply loop P (by decide)
    · exact ⟨rfl, by simp [payload]⟩
    intro i z _ hi hz
    obtain ⟨lo,up⟩ := hd.lengths i hi
    have len := fragment_size _ (h.width i hi) lo up
    have pos : z.2.size = out.size + (payload d i).size := by
      change z.2.data.size = out.data.size + _
      rw [hz.2, Array.size_append]
    have bound := payload_le d (show i+1 ≤ 32 by omega)
    rw [payload, Array.size_append, len] at bound
    have fits : ¬(z.2.size + (lengthField (d i) - 88) > total.toNat) := by omega
    unfold appendStep
    rw [(group_exact h).2 i hi]
    simp only [hd.valid i hi, decide_eq_false fits, Bool.false_or, Bool.false_eq_true,
      ↓reduceIte]
    refine ⟨_, rfl, rfl, ?_⟩
    dsimp only
    rw [copy_exact _ _ lo, hz.2, payload, Array.append_assoc]
  unfold finish
  rw [inv.1]
  exact inv.2

-- Sequence of genuine Slot.start / Slot.advance / Slot.assemble calls.
-- The C host supplies the rows and metadata for each group in increasing order.
def runBlock (rows : Nat → Rows) (slot groups total : UInt32) : Nat → ByteArray
  | 0 => ByteArray.emptyWithCapacity total.toNat
  | n+1 => Slot.assemble (rebuild (rows n)) (runBlock rows slot groups total n)
      n.toUInt32 slot groups total

structure ValidBlock (d : Nat → DataRows) (rows : Nat → Rows)
    (slot groups total : UInt32) : Prop where
  count : 1 ≤ groups.toNat ∧ groups.toNat ≤ 40
  size : (original d groups.toNat).size = total.toNat
  limit : total.toNat ≤ 1232640
  encoded : ∀ i, i < groups.toNat → Encoded (d i) (rows i)
  headers : ∀ i, i < groups.toNat → Headers (d i) i.toUInt32 slot groups

theorem block_prefix {d : Nat → DataRows} {rows : Nat → Rows}
    {slot groups total : UInt32} (h : ValidBlock d rows slot groups total)
    (n : Nat) (hn : n ≤ groups.toNat) :
    (runBlock rows slot groups total n).data = original d n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    have prev := ih (by omega)
    have ok : badCount n.toUInt32 groups total = false := by
      have c := h.count
      have l := h.limit
      have a : groups ≠ 0 := by
        intro e
        rw [e] at c
        simp at c
      have b : ¬groups > 40 := by
        change ¬ (40:Nat) < groups.toNat
        omega
      have e : ¬ n.toUInt32 ≥ groups := by
        change ¬ groups.toNat ≤ n % 4294967296
        rw [Nat.mod_eq_of_lt (by omega)]
        omega
      have f : ¬total > 1232640 := by
        change ¬ (1232640:Nat) < total.toNat
        omega
      simp only [badCount, beq_eq_false_iff_ne.mpr a, decide_eq_false b, decide_eq_false e,
        decide_eq_false f, Bool.false_or]
    have fit : (runBlock rows slot groups total n).size +
        (payload (d n) 32).size ≤ total.toNat := by
      have bound := original_le d hn
      rw [original, Array.size_append, h.size] at bound
      change (runBlock rows slot groups total n).data.size + _ ≤ _
      rwa [prev]
    rw [runBlock, assemble_exact (h.encoded n hn) _ _ _ _ _ ok (h.headers n hn) fit,
      prev, original]

/-- For every supported valid encoding, all the assembled bytes are the original
payload in order. This does not depend on any hash equality or the relay's result. -/
theorem whole_block {d : Nat → DataRows} {rows : Nat → Rows}
    {slot groups total : UInt32} (h : ValidBlock d rows slot groups total) :
    (runBlock rows slot groups total groups.toNat).data = original d groups.toNat :=
  block_prefix h _ (Nat.le_refl _)

#print axioms whole_block
end Reconstruction
