import Wallet
/-
Checking a signature that was sent, a step at a time, so that it can be
watched. Everything here is public: the signature, the message and the
wallet's address, all of them on Solana already. No secret is used.
-/
namespace Replay
open Ed25519

structure Sig where
  r : ByteArray
  s : ByteArray
  pk : ByteArray
  msg : ByteArray
  k : ByteArray

/-- The signature is right when `[s]B - [k]A`, for the address A, comes out as R. -/
inductive Job where
  | hash (g : Sig)
  | decode (g : Sig) (c : Wallet.Check)
  | table (g : Sig) (a : Point)
  | chain (g : Sig) (t : Array Point) (left : Nat) (p : Point)
  | encode (g : Sig) (p : Point) (e : Signing.Encoding)
  | done (g : Sig) (p : Point) (ok : Bool)

/-- The last step of taking the address back to a point: x from the finished power. -/
def pointOf (pk : ByteArray) (r : Wallet.Ratio) (x50 x200 : Fe) : Option Point :=
  let y := Fe.fromBytes pk
  let x250 := Fe.mul (Fe.sqn x200 50) x50
  let x := Fe.mul r.uv3 (Fe.mul (Fe.sqn x250 2) r.t)
  let vxx := Fe.mul r.v (Fe.sq x)
  let negative := Fast.byte pk 31 >>> 7 == 1
  let finish (x : Fe) : Option Point :=
    let x := if Fe.isNegative x != negative then Fe.neg x else x
    some ⟨x, y, Fe.one, Fe.mul x y⟩
  if Fe.eq vxx r.u then finish x
  else if Fe.eq vxx (Fe.neg r.u) then finish (Fe.mul x sqrtM1)
  else none

def Job.step : Job → Job
  | .hash g =>
    if geL (Fast.le64 g.s 0) (Fast.le64 g.s 8) (Fast.le64 g.s 16) (Fast.le64 g.s 24) then .done g Point.identity false
    else .decode { g with k := Signing.reduce (Sha512.hash (g.r ++ g.pk ++ g.msg)) } (.start g.pk)
  | .decode g (.last r x50 x200) =>
    match pointOf g.pk r x50 x200 with
    | some a => .table g a
    | none => .done g Point.identity false
  | .decode g c => .decode g c.step
  | .table g a => .chain g (Point.table (Point.neg a)) 64 Point.identity
  | .chain g _ 0 p => .encode g p (.start p)
  | .chain g t (j + 1) p =>
    let p := Point.dbl (Point.dbl (Point.dbl (Point.dbl p)))
    let a := nibble g.s j
    let b := nibble g.k j
    let p := if a != 0 then Point.add p baseTable[a]! else p
    .chain g t j (if b != 0 then Point.add p t[b]! else p)
  | .encode g p (.done b) => .done g p (b == g.r)
  | .encode g p e => .encode g p e.step
  | .done g p ok => .done g p ok

def Job.working : Job → Bool
  | .done .. => false
  | _ => true

def Job.sig : Job → Sig
  | .hash g | .decode g _ | .table g _ | .chain g _ _ _ | .encode g _ _ | .done g _ _ => g

def Job.point : Job → Point
  | .chain _ _ _ p | .encode _ p _ | .done _ p _ => p
  | _ => Point.identity

def Job.steps : Job → Nat
  | .chain _ _ left _ => 64 - left
  | .encode .. | .done .. => 64
  | _ => 0

/-- From a transaction as it was sent: one signature, then the message, with the payer's address in it. -/
def start (tx : ByteArray) : Job :=
  .hash ⟨Fast.slice tx 1 33, Fast.slice tx 33 65, Fast.slice tx 69 101, Fast.slice tx 65 tx.size,
    ByteArray.emptyWithCapacity 0⟩

/-- The first eight bytes, as hex. -/
def hex (b : ByteArray) : String := Id.run do
  let mut s := ""
  for i in [0:8] do
    let v := (Fast.byte b i).toNat
    s := (s.push (Badge.digit (v / 16))).push (Badge.digit (v % 16))
  return s

def number (a : Fe) : String := hex (Fe.pack (Fe.reduced a) 0)

/-- What is on the screen: the real numbers, as they are now. -/
def Job.lines (j : Job) : String :=
  let g := j.sig
  let n := j.steps
  let digits := match j with
    | .chain _ _ left _ => if left < 64 then "  s:" ++ (hexDigit (nibble g.s left)) ++ " k:" ++ (hexDigit (nibble g.k left)) else ""
    | _ => ""
  "Replay.Job.step  " ++ Badge.decimal n ++ "/64\nR " ++ hex g.r ++ "\ns " ++ hex g.s ++ "\nk "
    ++ (if g.k.size == 0 then "..." else hex g.k) ++ "\n[s]B - [k]A" ++ digits
    ++ "\nx " ++ number j.point.x ++ "\ny " ++ number j.point.y
    ++ (match j with | .done _ _ ok => if ok then "\nIt equals R" else "\nIt is not R" | _ => "\nIs it R?")
where hexDigit (n : Nat) : String := "".push (Badge.digit n)

end Replay
