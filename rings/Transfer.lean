import Ed25519
import Sha256

/- Confidential transfer codec for Helius SPR 0.10.1-alpha.
   Offline interoperability experiment only. Variable-time operations, no
   custody, no wallet keys. Uses the existing Lean Client field operations. -/
namespace Rings
open Ed25519

def zeros (n : Nat) : ByteArray := Id.run do
  let mut z := ByteArray.emptyWithCapacity n
  for _ in [:n] do z := z.push 0
  return z

-- RFC 7748 X25519, returning to the badge host between batches.
structure Ladder where
  scalar : ByteArray
  base : Fe
  left : Nat := 255
  x : Fe := Fe.one
  z : Fe := Fe.zero
  u : Fe
  v : Fe := Fe.one

def Ladder.init (s p : ByteArray) : Ladder :=
  let base := Fe.fromBytes p
  { scalar := s, base, u := base }

def Ladder.step (t : Ladder) : Ladder := Id.run do
  let mut a := t
  let c : Fe := ⟨121665,0,0,0,0,0,0,0,0,0⟩
  for _ in [:min a.left 6] do
    let i := a.left - 1
    let bit := i == 254 || (i >= 3 && ((a.scalar.get! (i / 8) >>> (i%8).toUInt8) &&& 1) != 0)
    let x := if bit then a.u else a.x
    let z := if bit then a.v else a.z
    let u := if bit then a.x else a.u
    let v := if bit then a.z else a.v
    let l := Fe.add x z
    let r := Fe.sub x z
    let ll := Fe.sq l
    let rr := Fe.sq r
    let e := Fe.sub ll rr
    let dl := Fe.mul (Fe.sub u v) l
    let cr := Fe.mul (Fe.add u v) r
    let dx := Fe.mul ll rr
    let dz := Fe.mul e (Fe.add ll (Fe.mul c e))
    let sx := Fe.sq (Fe.add dl cr)
    let sz := Fe.mul a.base (Fe.sq (Fe.sub dl cr))
    a := if bit then {a with left := i, x := sx, z := sz, u := dx, v := dz}
         else {a with left := i, x := dx, z := dz, u := sx, v := sz}
  return a

-- Inversion in short callbacks, with the public exponent 2^255 - 21.
structure Inv where
  x : Fe
  z : Fe
  acc : Fe := Fe.one
  left : Nat := 255

def Inv.step (a : Inv) : Inv := Id.run do
  let mut y := a.acc
  let n := min a.left 22
  for j in [:n] do
    let i := a.left - (j+1)
    y := Fe.sq y
    if i != 2 && i != 4 then y := Fe.mul y a.z
  return {a with acc := y, left := a.left - n}

def Inv.finish (a : Inv) := Fe.toBytes (Fe.mul a.x a.acc)

def hmac (key msg : ByteArray) : ByteArray := Id.run do
  let mut inner := ByteArray.emptyWithCapacity 64
  let mut outer := ByteArray.emptyWithCapacity 64
  for i in [:64] do
    let v := if i < key.size then key.get! i else 0
    inner := inner.push (v ^^^ 0x36)
    outer := outer.push (v ^^^ 0x5c)
  return (Badge.sha256 (outer ++ (Badge.sha256 (inner ++ msg)).bytes)).bytes

-- AES-256, FIPS 197, column-major.
def box := Hex.decode "637c777bf26b6fc53001672bfed7ab76ca82c97dfa5947f0add4a2af9ca472c0b7fd9326363ff7cc34a5e5f171d8311504c723c31896059a071280e2eb27b27509832c1a1b6e5aa0523bd6b329e32f8453d100ed20fcb15b6acbbe394a4c58cfd0efaafb434d338545f9027f503c9fa851a3408f929d38f5bcb6da2110fff3d2cd0c13ec5f974417c4a77e3d645d197360814fdc222a908846eeb814de5e0bdbe0323a0a4906245cc2d3ac629195e479e7c8376d8dd54ea96c56f4ea657aae08ba78252e1ca6b4c6e8dd741f4bbd8b8a703eb5664803f60e613557b986c11d9ee1f8981169d98e949b1e87e9ce5528df8ca1890dbfe6426841992d0fb054bb16"
def xt (x : UInt8) : UInt8 := (x <<< 1) ^^^ (if x < 128 then 0 else 27)
def sub (b : UInt8) := box.get! b.toNat

def schedule (key : ByteArray) : ByteArray := Id.run do
  let mut w := key
  let mut rc : UInt8 := 1
  for i in [8:60] do
    let n := i*4
    let rot := i%8 == 0
    for j in [:4] do
      let v := w.get! (n-4 + (if rot then (j+1)%4 else j))
      let b := if i%4 == 0 then sub v else v
      w := w.push (w.get! (n-32+j) ^^^ b ^^^ (if rot && j == 0 then rc else 0))
    if rot then rc := xt rc
  return w

def block (keys input : ByteArray) : ByteArray := Id.run do
  let mut x := ByteArray.emptyWithCapacity 16
  for i in [:16] do x := x.push (input.get! i ^^^ keys.get! i)
  for k in [1:15] do
    let mut y := ByteArray.emptyWithCapacity 16
    for j in [:4] do
      let p := j*4
      let a := sub (x.get! p)
      let b := sub (x.get! ((p+5)%16))
      let c := sub (x.get! ((p+10)%16))
      let d := sub (x.get! ((p+15)%16))
      let t := a ^^^ b ^^^ c ^^^ d
      let off := k*16+p
      y := y.push (keys.get! off ^^^ a ^^^ (if k == 14 then 0 else t ^^^ xt (a ^^^ b)))
      y := y.push (keys.get! (off+1) ^^^ b ^^^ (if k == 14 then 0 else t ^^^ xt (b ^^^ c)))
      y := y.push (keys.get! (off+2) ^^^ c ^^^ (if k == 14 then 0 else t ^^^ xt (c ^^^ d)))
      y := y.push (keys.get! (off+3) ^^^ d ^^^ (if k == 14 then 0 else t ^^^ xt (d ^^^ a)))
    x := y
  return x

def cryptPart (keys nonce input out : ByteArray) : ByteArray := Id.run do
  let count := (out.size / 16 + 2).toUInt8
  let stream := block keys ((((nonce.push 0).push 0).push 0).push count)
  let mut y := out
  for j in [:min 16 (input.size-out.size)] do
    y := y.push (input.get! (out.size+j) ^^^ stream.get! j)
  return y

end Rings
