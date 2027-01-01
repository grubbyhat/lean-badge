import Algebra
namespace Reconstruction
set_option maxHeartbeats 1200000
set_option maxRecDepth 4096

-- Induction for the compiled program's actual [start:stop] loops.
theorem loop {B : Type} (P : Nat → B → Prop) {a b : Nat} (hab : a ≤ b)
    (init : B) (f : Nat → B → Id (ForInStep B))
    (base : P a init)
    (step : ∀ i z, a ≤ i → i < b → P i z → ∃ y, f i z = .yield y ∧ P (i+1) y) :
    P b (forIn [a:b] init f : Id B) := by
  have aux : ∀ n i z, a ≤ i → i + n = b → P i z →
      P b (forIn (List.range' i n) z f : Id B) := by
    intro n
    induction n with
    | zero =>
      intro i z _ eq hz
      simp at eq
      subst i
      exact hz
    | succ n ih =>
      intro i z hi eq hz
      obtain ⟨y,hy,hp⟩ := step i z hi (by omega) hz
      have move : (forIn (List.range' i (n+1)) z f : Id B) =
          (forIn (List.range' (i+1) n) y f : Id B) := by
        rw [List.range'_succ, List.forIn_eq_foldlM, List.forIn_eq_foldlM, List.foldlM_cons]
        simp only [hy, pure_bind, Id.bind_eq, Id.pure_eq]
      rw [move]
      exact ih _ _ (by omega) (by omega) hp
  rw [Std.Legacy.Range.forIn_eq_forIn_range']
  apply aux _ _ _ (by simp) _ base
  simp [Std.Legacy.Range.size]; omega

theorem put_size (x : ByteArray) (i : Nat) (b : UInt8) :
    (x.set! i b).size = x.size := by
  cases x; exact Array.size_set! _ _ _

theorem put_here (x : ByteArray) (i : Nat) (b : UInt8) (hi : i < x.size) :
    (x.set! i b).get! i = b := by
  cases x; exact Array.getElem!_set!_self _ _ _ hi

theorem put_else (x : ByteArray) (i j : Nat) (b : UInt8) (h : i ≠ j) :
    (x.set! i b).get! j = x.get! j := by
  cases x; exact Array.getElem!_set!_ne _ _ _ _ h

theorem piece (out input : ByteArray) (k : Nat) (hl : out.size = input.size) :
    (Recover.addPiece out input k).size = input.size ∧
    ∀ j, j < input.size → (Recover.addPiece out input k).get! j =
      out.get! j ^^^ scale k (input.get! j) := by
  let P := fun n (z : ByteArray) => z.size = input.size ∧ ∀ j, j < input.size →
    z.get! j = if j < n then out.get! j ^^^ scale k (input.get! j) else out.get! j
  let f := fun i (z : ByteArray) =>
    if input.get! i != 0 then
      (ForInStep.yield (z.set! i (z.get! i ^^^ Recover.powers.get!
        (k + (Recover.logs.get! (input.get! i).toNat).toNat))))
    else .yield z
  have h : P input.size (Recover.addPiece out input k) := by
    change P input.size (forIn [:input.size] out f : Id ByteArray)
    apply loop P (Nat.zero_le _) out f
    · exact ⟨hl, fun j _ => by simp⟩
    intro i z _ hi hz
    obtain ⟨hlen,hval⟩ := hz
    unfold f
    split
    · next h =>
      refine ⟨_, rfl, (put_size ..).trans hlen, ?_⟩
      intro j hj
      by_cases e : i = j
      · subst j
        rw [put_here _ _ _ (by omega), hval i hi]
        simp [scale, h]
      · rw [put_else _ _ _ _ e, hval j hj]
        simp only [show (j < i+1) = (j < i) by apply propext; omega]
    · next h =>
      refine ⟨_, rfl, hlen, ?_⟩
      intro j hj
      rw [hval j hj]
      by_cases e : i = j
      · subst j; simp [scale, h]
      · simp only [show (j < i+1) = (j < i) by apply propext; omega]
  exact ⟨h.1, fun j hj => (h.2 j hj).trans (ite_eq_left hj)⟩

#check Array.getElem_push_lt
#check Array.getElem_push_eq
#check Array.ext
#check Array.extract_of_size_le_start
#check Array.extract_empty_of_stop_le_start
#check Array.size_extract
#check Array.extract_eq_empty_of_stop_le_start
#check Id.bind_eq
#check List.forIn_cons
end Reconstruction
