import Pairing
namespace BN
-- The public input is a single canonical Fr. Signed transaction, encryption,
-- attestation and witness data never enter this verifier.
structure Proof where
  bytes : ByteArray
  a : G
  b : H
  c : G
  ic : G
  base : G

inductive Work where
  | subgroup (pr : Proof) (i : Nat) (h : H)
  | prepare (pr : Proof) (i : Nat) (g : G)
  | miller (pairs : Array Pair) (i op j : Nat) (f : T)
  | table (items : Array T) (power : T) (width i : Nat)
  | finish (items : Array T) (tail : T) (i : Nat) (a : T)
  | pass
  | fail

def bitAt (b : ByteArray) (i : Nat) : Bool :=
  (b.get! (i / 8) &&& (128 >>> (i%8).toUInt8)) != 0

@[export zk_begin]
def beginCheck (buf : ByteArray) : Work :=
  if buf.size != 288 || !(diff (readF buf 0) r).2 then .fail else
  let a := decodeG buf 32
  let b := decodeH buf 96
  let c := decodeG buf 224
  if !a.valid || !b.valid || !c.valid then .fail else
  .subgroup ⟨buf,a,b,c,decodeG vk 0,decodeG vk 64⟩ 2 infinity

def pairing (g : G) (q : H) : Pair := ⟨g,q,q⟩

def initLoop (pr : Proof) (g : G) : Work :=
  if eq g.z zero then .fail else
  -- The SDK parseProof already negates A. Use the returned point verbatim.
  .miller #[pairing pr.a pr.b, pairing (decodeG vk 128) (decodeH vk 192),
            pairing g (decodeH vk 320), pairing pr.c (decodeH vk 448)] 0 0 0 unit

-- Multi-Miller loop across four pairs, sharing each squaring. The two
-- Frobenius additions at the end are part of the BN optimal Ate pairing.
def loopStep (pairs : Array Pair) (i op j : Nat) (f : T) : Work :=
  if h : j < pairs.size then
    let (pair,line) := pairs[j].advance op
    let a := if j == 0 && op == 0 then f.sq else f
    let z := a.mul line
    let next := pairs.set j pair
    if j < 3 then .miller next i op (j+1) z
    else if op == 3 then .table #[unit] z 1 0
    else if op == 2 then .miller next i 3 0 z
    else if op == 0 && loopBits.get! i == 1 then .miller next i 1 0 z
    else if i == 63 then .miller next i 2 0 z
    else .miller next (i+1) 0 0 z
  else .fail

-- Let h = f^((p^6+1)/r). For nonzero f the final pairing product is one
-- iff h^(p^6-1) = 1, i.e. h lies in Fp6. Evaluate this exact test via the
-- base-p digits of the exponent, with a 32-entry simultaneous-power table.
def expStep (items : Array T) (tail : T) (i : Nat) (a : T) : Work :=
  if i == 254 then
    let h := a.mul tail
    if h.b.isZero && !h.a.isZero then .pass else .fail
  else
    let m := (masks.get! i).toNat
    if h : m < items.size then
      let sq := a.sq
      .finish items tail (i+1) (if m == 0 then sq else sq.mul items[m])
    else .fail

@[export zk_step]
def step : Work → Work
  | .subgroup pr i h =>
    let d := h.dbl
    let x := if bitAt scalarR i then d.mixed pr.b else d
    if i < 255 then .subgroup pr (i+1) x
    else if x.z.eq q0 then .prepare pr 2 inf else .fail
  | .prepare pr i g =>
    let d := g.dbl
    let x := if bitAt pr.bytes i then d.mixed pr.base else d
    if i < 255 then .prepare pr (i+1) x else initLoop pr (x.mixed pr.ic)
  | .miller ps i op j f => loopStep ps i op j f
  | .table items power width i =>
    if h : i < items.size then
      let next := items.push (items[i].mul power)
      if i+1 < width then .table next power width (i+1)
      else if width == 16 then .finish next power.frob 0 unit
      else .table next power.frob (width*2) 0
    else .fail
  | .finish items tail i a => expStep items tail i a
  | x => x

@[export zk_stage]
def stage : Work → UInt32
  | .subgroup .. => 1
  | .prepare .. => 2
  | .miller .. => 3
  | .table .. => 4
  | .finish .. => 5
  | .pass => 6
  | .fail => 7

#guard (decodeG vk 0).valid && (decodeG vk 64).valid && (decodeG vk 128).valid
#guard (decodeH vk 192).valid && (decodeH vk 320).valid && (decodeH vk 448).valid
#guard eq (times one one) one && eq (add one (sub zero one)) zero
#guard loopBits.size == 64 && masks.size == 254
end BN
