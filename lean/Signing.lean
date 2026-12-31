import Ed25519
/-
Signing in small steps. The badge stops an app that works too long without a
break, so one signature is a chain of short steps with the state in between.
-/
namespace Signing
open Ed25519

/-- `[scalar]B` under way: `left` of its 64 digits still to do. -/
structure Chain where
  scalar : ByteArray
  left : Nat
  point : Point

def Chain.start (s : ByteArray) : Chain := ⟨s, 64, Point.identity⟩

def Chain.step (c : Chain) : Chain :=
  match c.left with
  | 0 => c
  | j + 1 =>
    let r := Point.dbl (Point.dbl (Point.dbl (Point.dbl c.point)))
    let n := nibble c.scalar j
    ⟨c.scalar, j, if n != 0 then Point.add r baseTable[n]! else r⟩

/-- `scReduce`, bit by bit from the top as in the original, with the running value in plain machine words
so that nothing is allocated. `n` bits of `h` are left. -/
def reduceFrom (h : ByteArray) : Nat → UInt64 → UInt64 → UInt64 → UInt64 → ByteArray
  | 0, r0, r1, r2, r3 => words r0 r1 r2 r3
  | n + 1, r0, r1, r2, r3 =>
    let b := (Fast.byte h (n / 8) >>> (n % 8).toUInt64) &&& 1
    let r3 := (r3 <<< 1) ||| (r2 >>> 63)
    let r2 := (r2 <<< 1) ||| (r1 >>> 63)
    let r1 := (r1 <<< 1) ||| (r0 >>> 63)
    let r0 := (r0 <<< 1) ||| b
    if geL r0 r1 r2 r3 then
      let b0 : UInt64 := if r0 < l0 then 1 else 0
      let t1 := r1 - l1
      let b1 : UInt64 := if r1 < l1 || t1 < b0 then 1 else 0
      let b2 : UInt64 := if r2 < b1 then 1 else 0
      reduceFrom h n (r0 - l0) (t1 - b0) (r2 - b1) (r3 - l3 - b2)
    else reduceFrom h n r0 r1 r2 r3

def reduce (h : ByteArray) : ByteArray := reduceFrom h (8 * h.size) 0 0 0 0

/-- Four bytes at `o`, least significant first. -/
def le32 (b : ByteArray) (o : Nat) : UInt64 :=
  Fast.byte b o ||| (Fast.byte b (o + 1) <<< 8) ||| (Fast.byte b (o + 2) <<< 16) ||| (Fast.byte b (o + 3) <<< 24)

/-- `a * b + c` for 32-byte numbers, as 64 bytes. By 32-bit digits: each sum is at most
(2^32 - 1)^2 + 2 * (2^32 - 1) = 2^64 - 1, so nothing is lost. -/
def mulAdd (a b c : ByteArray) : ByteArray := Id.run do
  let mut w : Array UInt64 := Array.replicate 16 0
  for i in [0:8] do
    w := w.set! i (le32 c (4 * i))
  for i in [0:8] do
    let ai := le32 a (4 * i)
    let mut carry : UInt64 := 0
    for j in [0:8] do
      let t := w[i + j]! + ai * le32 b (4 * j) + carry
      w := w.set! (i + j) (t &&& 0xffffffff)
      carry := t >>> 32
    w := w.set! (i + 8) carry
  let mut out := ByteArray.emptyWithCapacity 64
  for i in [0:16] do
    out := Fast.push32 out w[i]!
  return out

/-- `Point.encode` in five steps: nearly all of it is one inversion, z^(2^255 - 21), by the same chain as
`Fe.invert`. `x50` and `x100` are z to the 2^50 - 1 and 2^100 - 1. -/
inductive Encoding where
  | start (p : Point)
  | to50 (p : Point) (a11 x50 : Fe)
  | to100 (p : Point) (a11 x50 x100 : Fe)
  | to200 (p : Point) (a11 x50 x100 half : Fe)
  | to250 (p : Point) (a11 x50 x200 : Fe)
  | done (b : ByteArray)

def Encoding.step : Encoding → Encoding
  | .start p =>
    let a := p.z
    let a2 := Fe.sq a
    let a9 := Fe.mul a (Fe.sqn a2 2)
    let a11 := Fe.mul a2 a9
    let x5 := Fe.mul a9 (Fe.sq a11)
    let x10 := Fe.mul (Fe.sqn x5 5) x5
    let x20 := Fe.mul (Fe.sqn x10 10) x10
    let x40 := Fe.mul (Fe.sqn x20 20) x20
    .to50 p a11 (Fe.mul (Fe.sqn x40 10) x10)
  | .to50 p a11 x50 => .to100 p a11 x50 (Fe.mul (Fe.sqn x50 50) x50)
  | .to100 p a11 x50 x100 => .to200 p a11 x50 x100 (Fe.sqn x100 50)
  | .to200 p a11 x50 x100 half => .to250 p a11 x50 (Fe.mul (Fe.sqn half 50) x100)
  | .to250 p a11 x50 x200 =>
    let zi := Fe.mul (Fe.sqn (Fe.mul (Fe.sqn x200 50) x50) 5) a11
    let x := Fe.mul p.x zi
    let y := Fe.mul p.y zi
    .done (Fe.pack (Fe.reduced y) (if Fe.isNegative x then 1 else 0))
  | .done b => .done b

inductive Job where
  | key (msg a pref : ByteArray) (c : Chain)
  | keyOut (msg a pref : ByteArray) (e : Encoding)
  | nonce (msg a pref pk : ByteArray)
  | commit (msg a pk r : ByteArray) (c : Chain)
  | commitOut (msg a pk r : ByteArray) (e : Encoding)
  | challenge (msg a pk r rEnc : ByteArray)
  | product (a pk r rEnc k : ByteArray)
  | last (pk rEnc wide : ByteArray)
  | done (pk sig : ByteArray)

def Job.start (seed msg : ByteArray) : Job :=
  let (a, pref) := expandSeed seed
  .key msg a pref (Chain.start a)

def Job.step : Job → Job
  | .key msg a pref c =>
    if c.left == 0 then .keyOut msg a pref (.start c.point) else .key msg a pref c.step
  | .keyOut msg a pref e =>
    match e.step with
    | .done pk => .nonce msg a pref pk
    | e => .keyOut msg a pref e
  | .nonce msg a pref pk =>
    let r := reduce (Sha512.hash (pref ++ msg))
    .commit msg a pk r (Chain.start r)
  | .commit msg a pk r c =>
    if c.left == 0 then .commitOut msg a pk r (.start c.point) else .commit msg a pk r c.step
  | .commitOut msg a pk r e =>
    match e.step with
    | .done rEnc => .challenge msg a pk r rEnc
    | e => .commitOut msg a pk r e
  | .challenge msg a pk r rEnc => .product a pk r rEnc (reduce (Sha512.hash (rEnc ++ pk ++ msg)))
  | .product a pk r rEnc k => .last pk rEnc (mulAdd k a r)
  | .last pk rEnc wide => .done pk (rEnc ++ reduce wide)
  | .done pk sig => .done pk sig

def Job.working : Job → Bool
  | .done _ _ => false
  | _ => true

def Job.percent : Job → Nat
  | .key _ _ _ c => (64 - c.left) * 45 / 64
  | .keyOut .. => 47
  | .nonce .. => 50
  | .commit _ _ _ _ c => 50 + (64 - c.left) * 45 / 64
  | .commitOut .. => 97
  | .challenge .. => 98
  | .product .. => 99
  | .last .. => 99
  | .done _ _ => 100

end Signing
