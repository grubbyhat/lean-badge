import Slot
import Std

/- A column is arbitrary. No hash, observed slot or known answer is an input.
   Check the systematic parity matrix independently using x^8+x^4+x^3+x^2+1.
   The columns of the Vandermonde matrix are 1,x,...,x^31. -/
namespace Reconstruction
set_option maxRecDepth 4096
set_option maxHeartbeats 2000000

def xtime (x : UInt8) : UInt8 :=
  (x <<< 1) ^^^ (if x &&& 128 == 0 then 0 else 29)

def multiply (a b : UInt8) : UInt8 := Id.run do
  let mut x := a
  let mut y := b
  let mut r : UInt8 := 0
  for _ in [:8] do
    if y &&& 1 != 0 then r := r ^^^ x
    x := xtime x
    y := y >>> 1
  return r

def generator : Array (Array UInt8) := #[
  #[196,5,127,21,43,73,246,114,169,212,159,36,224,215,105,147,115,128,54,161,211,164,50,8,176,78,75,153,206,239,137,234],
  #[5,196,21,127,73,43,114,246,212,169,36,159,215,224,147,105,128,115,161,54,164,211,8,50,78,176,153,75,239,206,234,137],
  #[127,21,196,5,246,114,43,73,159,36,169,212,105,147,224,215,54,161,115,128,50,8,211,164,75,153,176,78,137,234,206,239],
  #[21,127,5,196,114,246,73,43,36,159,212,169,147,105,215,224,161,54,128,115,8,50,164,211,153,75,78,176,234,137,239,206]]

def sum (f : Nat → UInt8) : Nat → UInt8
  | 0 => 0
  | n+1 => sum f n ^^^ f n

def pow (x : UInt8) : Nat → UInt8
  | 0 => 1
  | n+1 => multiply (pow x n) x

theorem vandermonde : ∀ p : Fin 4, ∀ e : Fin 32,
    sum (fun j => multiply generator[p.val]![j]! (pow j.toUInt8 e.val)) 32 =
      pow (32 + p.val).toUInt8 e.val := by native_decide

-- The receiver sees 28 systematic and four parity symbols.
def enc (i j : Nat) (a : UInt8) : UInt8 :=
  if i < 28 then (if j == i + 3 then a else 0)
  else multiply generator[i-28]![j]! a

def sent (d : Nat → UInt8) (i : Nat) : UInt8 := sum (fun j => enc i j (d j)) 32

def target (r : Nat) := if r == 3 then 31 else r
def weights (r : Nat) := Recover.coefficients 0 (target r) Slot.points
private def table : Array ByteArray := #[weights 0,weights 1,weights 2,weights 3]

def scale (k : Nat) (a : UInt8) : UInt8 :=
  if a != 0 then Recover.powers.get! (k + (Recover.logs.get! a.toNat).toNat) else 0

def action (r i : Nat) := scale (table[r]!.get! i).toNat

theorem table_eq (r : Nat) (hr : r < 4) : table[r]! = weights r := by
  have h : ∀ t : Fin 4, table[t.val]! = weights t.val := by native_decide
  exact h ⟨r, hr⟩

theorem weightSize (r : Nat) (hr : r < 4) : (weights r).size = 32 := by
  have h : ∀ t : Fin 4, (weights t.val).size = 32 := by native_decide
  exact h ⟨r, hr⟩

-- Exhaustive finite certificates: linearity on all byte pairs and the
-- contribution of every possible single nonzero (or zero) input symbol.
theorem linear : ∀ r : Fin 4, ∀ i : Fin 32, ∀ x y : Fin 256,
    action r.val i.val (x.val.toUInt8 ^^^ y.val.toUInt8) =
    action r.val i.val x.val.toUInt8 ^^^ action r.val i.val y.val.toUInt8 := by
  native_decide

theorem column : ∀ r : Fin 4, ∀ j : Fin 32, ∀ x : Fin 256,
    sum (fun i => action r.val i (enc i j.val x.val.toUInt8)) 32 =
    (if j.val = target r.val then x.val.toUInt8 else 0) := by native_decide

theorem sum_congr {f g : Nat → UInt8} {n : Nat} (h : ∀ i, i < n → f i = g i) :
    sum f n = sum g n := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [sum, ih (fun i hi => h i (by omega)), h n (by omega)]

theorem sum_add (f g : Nat → UInt8) (n : Nat) :
    sum (fun i => f i ^^^ g i) n = sum f n ^^^ sum g n := by
  induction n with
  | zero => simp [sum]
  | succ n ih =>
    simp only [sum, ih, UInt8.xor_assoc]
    rw [← UInt8.xor_assoc (sum g n), UInt8.xor_comm (sum g n) (f n), UInt8.xor_assoc]

theorem sum_zero (n : Nat) : sum (fun _ => 0) n = 0 := by
  induction n <;> simp [sum, *]

theorem pick (d : Nat → UInt8) (j n : Nat) :
    sum (fun i => if i = j then d i else 0) n = (if j < n then d j else 0) := by
  induction n with
  | zero => simp [sum]
  | succ n ih =>
    rw [sum, ih]
    by_cases h : n = j
    · subst j; simp
    · simp [h, show (j < n + 1) = (j < n) by apply propext; omega]

theorem survivor (d : Nat → UInt8) {i : Nat} (hi : i < 28) : sent d i = d (i+3) := by
  simp only [sent, enc, ite_eq_left hi, beq_iff_eq]
  rw [pick, ite_eq_left (by omega)]

theorem distribute (r i : Nat) (hr : r < 4) (hi : i < 32)
    (f : Nat → UInt8) (n : Nat) :
    action r i (sum f n) = sum (fun j => action r i (f j)) n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    have h := linear ⟨r,hr⟩ ⟨i,hi⟩ ⟨(sum f n).toNat, UInt8.toNat_lt _⟩
      ⟨(f n).toNat, UInt8.toNat_lt _⟩
    simp only [Nat.toUInt8, UInt8.ofNat_toNat] at h
    simp only [sum, h, ih]

theorem exchange (f : Nat → Nat → UInt8) (m n : Nat) :
    sum (fun i => sum (f i) n) m = sum (fun j => sum (fun i => f i j) m) n := by
  induction n with
  | zero => exact sum_zero m
  | succ n ih =>
    simp only [sum, sum_add, ih]

theorem decode (d : Nat → UInt8) (r : Nat) (hr : r < 4) :
    sum (fun i => scale ((weights r).get! i).toNat (sent d i)) 32 = d (target r) := by
  rw [← table_eq r hr]
  change sum (fun i => action r i (sent d i)) 32 = _
  apply Eq.trans (b := sum (fun i => sum (fun j => action r i (enc i j (d j))) 32) 32)
  · exact sum_congr fun i hi => distribute r i hr hi _ _
  rw [exchange (fun i j => action r i (enc i j (d j)))]
  apply Eq.trans (b := sum (fun j => if j = target r then d j else 0) 32)
  · apply sum_congr
    intro j hj
    have h := column ⟨r,hr⟩ ⟨j,hj⟩ ⟨(d j).toNat, UInt8.toNat_lt _⟩
    simpa only [Nat.toUInt8, UInt8.ofNat_toNat] using h
  rw [pick, ite_eq_left (by unfold target; split <;> omega)]
#print axioms decode
end Reconstruction
