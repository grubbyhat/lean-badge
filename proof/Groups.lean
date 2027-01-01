import Bytes
namespace Reconstruction
set_option maxHeartbeats 450000
set_option maxRecDepth 4096

abbrev Rows := Array ByteArray

structure Encoded (d : Nat → ByteArray) (rows : Rows) : Prop where
  count : rows.size = 32
  width : ∀ j, j < 32 → (d j).size = 987
  size : ∀ i, i < 32 → rows[i]!.size = 987
  code : ∀ i, i < 32 → ∀ b, b < 987 →
    rows[i]!.get! b = sent (fun j => (d j).get! b) i

theorem bytes_eq (a b : ByteArray) (len : a.size = b.size)
    (h : ∀ i, i < a.size → a.get! i = b.get! i) : a = b := by
  apply ByteArray.ext
  apply Array.ext len
  intro i ha hb
  have hh : a.data[i]! = b.data[i]! := h i ha
  rwa [getElem!_pos a.data i ha, getElem!_pos b.data i hb] at hh

def zeroRow : ByteArray :=
  (forIn [:987] (ByteArray.emptyWithCapacity 987)
    (fun _ z => pure (.yield (z.push 0))) : Id ByteArray)

theorem zeroSize : zeroRow.size = 987 := by native_decide
theorem zeroValue : ∀ i : Fin 987, zeroRow.get! i.val = 0 := by native_decide

def partialOK (rows : Rows) (r n : Nat) (z : ByteArray) : Prop :=
  z.size = 987 ∧ ∀ b, b < 987 →
    z.get! b = sum (fun i => scale ((weights r).get! i).toNat (rows[i]!.get! b)) n

theorem zeroOK (rows : Rows) (r : Nat) : partialOK rows r 0 zeroRow :=
  ⟨zeroSize, fun i hi => zeroValue ⟨i,hi⟩⟩

def batch (rows : Rows) (w : ByteArray) (n : Nat) (z : ByteArray) : ByteArray :=
  (forIn [n:min 32 (n+3)] z (fun i x =>
    pure (.yield (Recover.addPiece x rows[i]! (w.get! i).toNat))) : Id ByteArray)

variable {d : Nat → ByteArray} {rows : Rows}

theorem batchOK (he : Encoded d rows) (r n : Nat) (z : ByteArray) (hn : n ≤ 32)
    (hz : partialOK rows r n z) :
    partialOK rows r (min 32 (n+3)) (batch rows (weights r) n z) := by
  unfold batch
  apply loop (partialOK rows r) (by omega) _ _ hz
  intro i x _ hi hx
  have hl := he.size i (by omega)
  have h := piece x rows[i]! ((weights r).get! i).toNat (hx.1.trans hl.symm)
  refine ⟨_, rfl, h.1.trans hl, ?_⟩
  intro b hb
  rw [h.2 b (by omega), hx.2 b hb, sum]

theorem recovered (he : Encoded d rows) (r : Nat) (hr : r < 4) (z : ByteArray)
    (hz : partialOK rows r 32 z) : z = d (target r) := by
  have ht : target r < 32 := by unfold target; split <;> omega
  apply bytes_eq _ _ (hz.1.trans (he.width _ ht).symm)
  intro b hb
  have hlt : b < 987 := hz.1 ▸ hb
  rw [hz.2 b hlt]
  apply Eq.trans _ (decode (fun j => (d j).get! b) r hr)
  apply sum_congr
  intro i hi
  rw [he.code i hi b hlt]

def correct (d : Nat → ByteArray) (fixed : Rows) : Prop :=
  ∀ r, r < fixed.size → fixed[r]! = d (target r)

def busy (rows fixed : Rows) (n : Nat) (z : ByteArray) : Slot.Group :=
  {rows, fixed, used := n, partialRow := z, weights := weights fixed.size}

def ticks : Nat → Slot.Group → Slot.Group
  | 0, g => g
  | n+1, g => ticks n (Slot.advance g)

theorem beginRow (rows fixed : Rows) (hr : fixed.size < 4) :
    Slot.advance {rows,fixed} = busy rows fixed 0 zeroRow := by
  unfold Slot.advance
  simp only [show (fixed.size == 4) = false by simp; omega, Bool.false_eq_true,
    ↓reduceIte]
  rfl

theorem nextBatch (rows fixed : Rows) (hr : fixed.size < 4) (n : Nat) (z : ByteArray) :
    Slot.advance (busy rows fixed n z) =
      let stop := min 32 (n+3)
      let y := batch rows (weights fixed.size) n z
      if stop < 32 then busy rows fixed stop y
      else ({rows, fixed := fixed.push y} : Slot.Group) := by
  unfold Slot.advance busy
  simp only [show (fixed.size == 4) = false by simp; omega, Bool.false_eq_true,
    weightSize _ hr, show (32 == (0:Nat)) = false by decide, ↓reduceIte]
  split <;> rfl

theorem finishRow (he : Encoded d rows) (fixed : Rows) (hr : fixed.size < 4)
    (k n : Nat) (z : ByteArray) (hz : partialOK rows fixed.size n z)
    (ht : n + 3*k = 33) (hn : n < 32) :
    ticks k (busy rows fixed n z) =
    ({rows, fixed := fixed.push (d (target fixed.size))} : Slot.Group) := by
  induction k generalizing n z with
  | zero => omega
  | succ k ih =>
    rw [ticks, nextBatch _ _ hr]
    have h := batchOK he _ _ _ (by omega) hz
    dsimp only
    split
    · next hlt => exact ih _ _ h (by omega) hlt
    · next hge =>
      have hk : k = 0 := by omega
      subst k
      have hs : min 32 (n+3) = 32 := by omega
      rw [hs] at h
      rw [recovered he _ hr _ h]
      rfl

theorem extend (fixed : Rows) (hc : correct d fixed) :
    correct d (fixed.push (d (target fixed.size))) := by
  intro i hi
  rw [getElem!_pos (fixed.push (d (target fixed.size))) i hi]
  rw [Array.size_push] at hi
  by_cases h : i = fixed.size
  · subst i; exact Array.getElem_push_eq
  · have lt : i < fixed.size := by omega
    rw [Array.getElem_push_lt lt, ← getElem!_pos fixed i lt]
    exact hc i lt

theorem ticks_add (n m : Nat) (g : Slot.Group) :
    ticks (n+m) g = ticks m (ticks n g) := by
  induction n generalizing g with
  | zero => simp [ticks]
  | succ n ih => rw [Nat.succ_add]; simp only [ticks, ih]

theorem complete (he : Encoded d rows) (fixed : Rows) (hc : correct d fixed)
    (r : Nat) (hr : fixed.size + r = 4) :
    ∃ out : Rows, ticks (12*r) {rows,fixed} = ({rows,fixed := out} : Slot.Group) ∧
      out.size = 4 ∧ correct d out := by
  induction r generalizing fixed with
  | zero => exact ⟨fixed, rfl, by omega, hc⟩
  | succ r ih =>
    have lt : fixed.size < 4 := by omega
    have first : ticks 12 {rows,fixed} =
        ({rows, fixed := fixed.push (d (target fixed.size))} : Slot.Group) := by
      rw [ticks, beginRow rows fixed lt]
      exact finishRow he fixed lt 11 0 zeroRow (zeroOK ..) (by decide) (by decide)
    rw [show 12*(r+1) = 12+12*r by omega, ticks_add, first]
    exact ih _ (extend fixed hc) (by rw [Array.size_push]; omega)

def rebuild (rows : Rows) := ticks 48 (Slot.start rows)

-- The host stops at count four. A completed group is an absorbing state,
-- so even an earlier stop with that count agrees with the 48-step result.
theorem stopped {rows : Rows} {n : Nat} (hn : n ≤ 48)
    (done : (ticks n (Slot.start rows)).fixed.size = 4) :
    ticks n (Slot.start rows) = rebuild rows := by
  let g := ticks n (Slot.start rows)
  have stay : Slot.advance g = g := by
    have h : g.fixed.size = 4 := done
    unfold Slot.advance
    simp only [h, beq_self_eq_true, ↓reduceIte] <;> rfl
  have same (m : Nat) : ticks m g = g := by
    induction m with
    | zero => rfl
    | succ m ih => rw [ticks, stay, ih]
  unfold rebuild
  rw [show 48 = n + (48 - n) by omega, ticks_add]
  exact (same _).symm

abbrev selectRow (g : Slot.Group) (i : Nat) :=
  if i < 3 then g.fixed[i]! else if i == 31 then g.fixed[3]! else g.rows[i-3]!

theorem group_exact (he : Encoded d rows) :
    (rebuild rows).fixed.size = 4 ∧ ∀ i, i < 32 → selectRow (rebuild rows) i = d i := by
  obtain ⟨out, run, size, hc⟩ := complete he (Array.mkEmpty 4)
    (by intro r hr; simp at hr) 4 (by simp)
  change rebuild rows = _ at run
  rw [run]
  refine ⟨size, ?_⟩
  intro i hi
  unfold selectRow
  dsimp only
  split
  · next h =>
    rw [hc i (by omega)]
    simp [target, show i ≠ 3 by omega]
  by_cases hne : i = 31
  · subst i
    rw [ite_eq_left (by decide : (31 == (31 : Nat)) = true)]
    exact hc 3 (by omega)
  rw [ite_eq_right (by simpa using hne : ¬ (i == 31) = true)]
  have hlt : i-3 < 28 := by omega
  have eq : i-3+3 = i := by omega
  apply bytes_eq _ _ ((he.size (i-3) (by omega)).trans (he.width i hi).symm)
  intro b hb
  have sz := he.size (i-3) (by omega)
  change b < rows[i-3]!.size at hb
  rw [sz] at hb
  rw [he.code (i-3) (by omega) b hb, survivor _ hlt, eq]

#print axioms group_exact
end Reconstruction
