import Svm
/- Offline experimental ZKBoo-style prover. The public program is the
   lean-svm Vault. Specialise the successful trace to its two private
   arithmetic wires. All other instructions can be replayed publicly.
   This is a fixed program and path, not a universal proof system. -/
namespace VM
open Badge

def digest (b : ByteArray) := (sha256 b).bytes
def empty := ByteArray.emptyWithCapacity 0
def reps : Nat := 219
def mask : UInt64 := 0xffffffff
def codeHash := Hex.decode "326470060b6bcb719e7378b5f3f6acb0f0219522ca64ebc7267b74e6f690e961"
def roHash := Hex.decode "7cacbf41d6c64ca01b43cb58c0961854150db96fe5882a5eb90fe1cf66431aa2"
#guard digest (Svm.vaultCode ()) == codeHash
#guard digest (Svm.vaultText ()) == roHash

-- One AND per bit for three XOR shares. The next carry is
-- ((x xor carry) and (y xor carry)) xor carry.
@[inline] def gate (x y xn yn r rn : UInt64) : UInt64 :=
  (x &&& y) ^^^ (x &&& yn) ^^^ (xn &&& y) ^^^ r ^^^ rn

structure Three where
  a : UInt64
  b : UInt64
  c : UInt64

def Three.join (s : Three) := s.a ^^^ s.b ^^^ s.c

def carries (x : Three) (k : UInt64) (r : Three) : Three := Id.run do
  let mut a : UInt64 := 0
  let mut b : UInt64 := 0
  let mut c : UInt64 := 0
  for i in [:64] do
    let m := (1 : UInt64) <<< i.toUInt64
    let u := a <<< 1
    let v := b <<< 1
    let w := c <<< 1
    let ga := gate (x.a ^^^ u) (k ^^^ u) (x.b ^^^ v) (k ^^^ v) r.a r.b
    let gb := gate (x.b ^^^ v) (k ^^^ v) (x.c ^^^ w) (k ^^^ w) r.b r.c
    let gc := gate (x.c ^^^ w) (k ^^^ w) (x.a ^^^ u) (k ^^^ u) r.c r.a
    a := a ||| ((ga ^^^ u) &&& m)
    b := b ||| ((gb ^^^ v) &&& m)
    c := c ||| ((gc ^^^ w) &&& m)
  return ⟨a,b,c⟩

def row (x r s a b : UInt64) (salt : ByteArray) : ByteArray :=
  Fast.push64 (Fast.push64 (Fast.push64 (Fast.push64 (Fast.push32 salt x) r) s) a) b

structure Round where
  views : Array ByteArray
  pre : ByteArray := empty
  com : ByteArray := empty
  flags : ByteArray := empty

structure Run where
  amount : UInt64
  balance : UInt64
  nonce : ByteArray
  path : ByteArray := empty
  rounds : Array Round := #[]
  inputRoot : ByteArray := Wallet.zero32
  traceRoot : ByteArray := Wallet.zero32

def share (run : Run) (coins : ByteArray) : Option Round := Id.run do
  if coins.size != 104 then return none
  let a := Fast.le64 coins 0
  let x := a &&& mask
  let y := a >>> 32
  let z := run.balance ^^^ x ^^^ y
  let r : Three := ⟨Fast.le64 coins 8,Fast.le64 coins 16,Fast.le64 coins 24⟩
  let s : Three := ⟨Fast.le64 coins 32,Fast.le64 coins 40,Fast.le64 coins 48⟩
  let k := run.amount
  let d := carries ⟨x,y,z⟩ (0-k) r
  let e := carries ⟨x ^^^ mask,y ^^^ mask,z ^^^ mask⟩ k s
  if d.join >>> 63 != 1 || e.join >>> 63 != 0 then return none
  let left := run.balance ^^^ (0-k) ^^^ (d.join <<< 1)
  let right := (mask ^^^ run.balance) ^^^ k ^^^ (e.join <<< 1)
  if left != run.balance - k || right != mask-run.balance+k then return none
  return some { views := #[
    row x r.a s.a d.a e.a (Fast.slice coins 56 72),
    row y r.b s.b d.b e.b (Fast.slice coins 72 88),
    row z r.c s.c d.c e.c (Fast.slice coins 88 104)] }

def commit (round : Round) (i : Nat) : Round :=
  let v := round.views[i]!
  let prefixBytes := ((empty.push 1).push i.toUInt8)
  let h := digest (prefixBytes ++ Fast.slice v 0 20)
  let c := digest (((empty.push 2).push i.toUInt8) ++ v)
  let flag := (v.get! 43 >>> 7) ||| ((v.get! 51 >>> 7) <<< 1)
  {round with pre := round.pre ++ h, com := round.com ++ c, flags := round.flags.push flag}

def finishRound (run : Run) (round : Round) : Run :=
  let a := digest (run.inputRoot ++ round.pre)
  let b := digest (run.traceRoot ++ round.com ++ round.flags)
  {run with rounds := run.rounds.push round, inputRoot := a, traceRoot := b}

-- Fiat-Shamir challenges from SHA-256 with 2-bit rejection sampling.
def trits (seed : ByteArray) (i : Nat) (out : ByteArray) : ByteArray := Id.run do
  let h := digest ((seed.push 3).push i.toUInt8)
  let mut out := out
  for j in [:32] do
    let mut b := h.get! j
    for _ in [:4] do
      let v := b &&& 3
      if v < 3 then out := out.push v
      b := b >>> 2
  return out

def piece (round : Round) (i : Nat) : ByteArray :=
  let k := (i+2)%3 * 32
  round.views[i]! ++ round.views[(i+1)%3]! ++
    Fast.slice round.pre k (k+32) ++ Fast.slice round.com k (k+32)

inductive State where
  | start (amount : UInt32) (random : ByteArray)
  | execute (run : Run) (m : Svm.Machine)
  | shareNext (run : Run)
  | hashView (run : Run) (r : Round) (i : Nat)
  | foldInput (run : Run) (r : Round)
  | foldTrace (run : Run) (r : Round)
  | seal (run : Run)
  | challenge (run : Run) (header seed out : ByteArray) (i : Nat)
  | opening (run : Run) (proof out : ByteArray) (i : Nat)
  | done (proof : ByteArray)
  | bad

@[export vm_begin]
def initVM (amount : UInt32) (random : ByteArray) : State :=
  if amount == 0 || amount > 1000000 || random.size != 24 then .bad
  else .start amount random

@[export vm_step]
def step (job : State) (coins : ByteArray) : State :=
  match job with
  | .start amount random =>
    let k := amount.toUInt64
    let x := k + (Fast.le64 random 0 % (0x100000000 - k))
    let run : Run := {amount := k, balance := x, nonce := Fast.slice random 8 24}
    .execute run (Svm.vault Wallet.records x (mask-x) k)
  | .execute run m =>
    if m.running && m.pc < 256 && run.path.size < 130 then
      .execute {run with path := run.path.push m.pc.toUInt8} m.step
    else if m.stopped == some 0 && m.count == 95 && m.log == "lean-svm: vault transfer ok" &&
        m.inside == run.balance-run.amount && m.outside == mask-run.balance+run.amount then
      .shareNext run
    else .bad
  | .shareNext run =>
    match share run coins with
    | none => .bad
    | some r => .hashView run r 0
  | .hashView run r i =>
    let r := commit r i
    if i == 2 then .foldInput run r else .hashView run r (i+1)
  | .foldInput run r =>
    .foldTrace {run with inputRoot := digest (run.inputRoot ++ r.pre)} r
  | .foldTrace run r =>
    let s := {run with traceRoot := digest (run.traceRoot ++ r.com ++ r.flags), rounds := run.rounds.push r}
    if s.rounds.size == reps then .seal s else .shareNext s
  | .seal run =>
    let meta := Fast.push32 ("LVM1".toUTF8 ++ run.nonce) run.amount
    let header := (meta.push 0) ++ codeHash ++ roHash ++ digest run.path ++ run.inputRoot
    .challenge run header (digest (header ++ run.traceRoot)) empty 0
  | .challenge run header seed out i =>
    let bits := trits seed i out
    if bits.size >= reps then .opening run (header ++ seed) bits 0
    else if i >= 15 then .bad
    else .challenge run header seed bits (i+1)
  | .opening run proof bits i =>
    if h : i < run.rounds.size then
      let next := proof ++ piece run.rounds[i] (bits.get! i).toNat
      if i+1 == reps then .done next else .opening run next bits (i+1)
    else .bad
  | x => x

@[export vm_phase]
def phase : State → UInt32
  | .start .. | .execute .. => 1
  | .shareNext .. => 2
  | .hashView .. | .foldInput .. | .foldTrace .. => 3
  | .seal .. | .challenge .. => 4
  | .opening .. => 5
  | .done .. => 6
  | .bad => 7

@[export vm_proof]
def proofBytes : State → ByteArray
  | .done b => b
  | _ => empty
end VM
