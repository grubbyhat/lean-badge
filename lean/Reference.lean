import Badge
/-
Checks, run while building and not part of the app: Lean Client's own signing
and verifying (MIT, see LICENSE-lean-client), against which the app's faster
or stepwise versions are compared, and the published examples.
-/
namespace Ed25519

namespace Point

/-- A point whose order divides 8. -/
def isSmallOrder (p : Point) : Bool :=
  let q := dbl (dbl (dbl p))
  Fe.isZero q.x && Fe.eq q.y q.z

end Point

/-- `[s]P + [k]Q` with one shared doubling chain (Straus' trick), given the
window tables of P and Q. Scalars are 32 little-endian bytes. -/
def doubleScalarMul (s : ByteArray) (tp : Array Point) (k : ByteArray) (tq : Array Point) : Point := Id.run do
  let mut r := Point.identity
  if h : tp.size = 16 ∧ tq.size = 16 then
    for i in [0:64] do
      let j := 63 - i
      r := Point.dbl (Point.dbl (Point.dbl (Point.dbl r)))
      let ns := nibble s j
      let nk := nibble k j
      have : ns < tp.size := by have := nibble_lt s j; omega
      have : nk < tq.size := by have := nibble_lt k j; omega
      if ns != 0 then
        r := Point.add r tp[ns]
      if nk != 0 then
        r := Point.add r tq[nk]
  return r

/-- `[s]B` for the base point. -/
def scalarMulBase (s : ByteArray) : Point := Id.run do
  let t := baseTable
  let mut r := Point.identity
  if h : t.size = 16 then
    for i in [0:64] do
      let j := 63 - i
      r := Point.dbl (Point.dbl (Point.dbl (Point.dbl r)))
      let ns := nibble s j
      have : ns < t.size := by have := nibble_lt s j; omega
      if ns != 0 then
        r := Point.add r t[ns]
  return r

/-- Reduces a little-endian integer of any length modulo L, one bit at a time. -/
def scReduce (h : ByteArray) : ByteArray := Id.run do
  let mut r0 : UInt64 := 0
  let mut r1 : UInt64 := 0
  let mut r2 : UInt64 := 0
  let mut r3 : UInt64 := 0
  -- most significant bit first: the bytes from the last, each from its top bit
  for hk : k in [0:h.size] do
    have : k < h.size := hk.upper
    have : h.size - 1 - k < h.size := by omega
    let byte := h[h.size - 1 - k]
    for j in [0:8] do
      let b := ((byte >>> (7 - j).toUInt8) &&& 1).toUInt64
      -- r := 2r + b   (r < L < 2^253, so this fits in 256 bits)
      r3 := (r3 <<< 1) ||| (r2 >>> 63)
      r2 := (r2 <<< 1) ||| (r1 >>> 63)
      r1 := (r1 <<< 1) ||| (r0 >>> 63)
      r0 := (r0 <<< 1) ||| b
      if geL r0 r1 r2 r3 then
        -- r := r - L, with borrows
        let b0 : UInt64 := if r0 < l0 then 1 else 0
        let t1 := r1 - l1
        let b1 : UInt64 := if r1 < l1 || t1 < b0 then 1 else 0
        let b2 : UInt64 := if r2 < b1 then 1 else 0
        r0 := r0 - l0
        r1 := t1 - b0
        r2 := r2 - b1
        r3 := r3 - l3 - b2
  return words r0 r1 r2 r3

/-- A canonical scalar is one already reduced modulo L. -/
def scIsCanonical (s : ByteArray) : Bool :=
  !(geL (Fast.le64 s 0) (Fast.le64 s 8) (Fast.le64 s 16) (Fast.le64 s 24))

/-- `(a * b + c) mod L` for 32-byte little-endian scalars. -/
def scMulAdd (a b c : ByteArray) : ByteArray := Id.run do
  if h : a.size ≥ 32 ∧ b.size ≥ 32 ∧ c.size ≥ 32 then
    -- schoolbook product over bytes: column sums stay far below 2^64
    let mut acc : Vector UInt64 65 := Vector.replicate 65 0
    for hi : i in [0:32] do
      have : i < 32 := hi.upper
      for hj : j in [0:32] do
        have : j < 32 := hj.upper
        have : i + j < 65 := by omega
        have : i < a.size := by omega
        have : j < b.size := by omega
        acc := acc.set (i + j) (acc[i + j] + a[i].toUInt64 * b[j].toUInt64)
    for hi : i in [0:32] do
      have : i < 65 := by have : i < 32 := hi.upper; omega
      have : i < c.size := by have : i < 32 := hi.upper; omega
      acc := acc.set i (acc[i] + c[i].toUInt64)
    let mut out := ByteArray.emptyWithCapacity 64
    let mut carry : UInt64 := 0
    for hi : i in [0:64] do
      have : i < 65 := by have : i < 64 := hi.upper; omega
      let v := acc[i] + carry
      out := out.push v.toUInt8
      carry := v >>> 8
    return scReduce out
  else
    return ByteArray.emptyWithCapacity 0

/-- Strict Ed25519 verification of `sig` (64 bytes) over `msg` under `pk` (32 bytes). -/
def verify (pk sig msg : ByteArray) : Bool := Id.run do
  if pk.size != 32 || sig.size != 64 then
    return false
  let rBytes := Fast.slice sig 0 32
  let sBytes := Fast.slice sig 32 64
  if !(scIsCanonical sBytes) then
    return false
  match Point.decode pk with
  | none => return false
  | some a =>
    match Point.decode rBytes with
    | none => return false
    | some r =>
      if Point.isSmallOrder a || Point.isSmallOrder r then
        return false
      let k := scReduce (Sha512.hash (rBytes ++ pk ++ msg))
      -- accept iff [S]B - [k]A encodes to R
      let rr := doubleScalarMul sBytes baseTable k (Point.table (Point.neg a))
      return Point.encode rr == rBytes

/-- The 32-byte public key for a 32-byte seed. -/
def publicKey (seed : ByteArray) : ByteArray :=
  Point.encode (scalarMulBase (expandSeed seed).1)

/-- Signs `msg`; `pk` must be `publicKey seed`. Returns the 64-byte signature. -/
def sign (seed pk msg : ByteArray) : ByteArray :=
  let (a, pref) := expandSeed seed
  let r := scReduce (Sha512.hash (pref ++ msg))
  let rEnc := Point.encode (scalarMulBase r)
  let k := scReduce (Sha512.hash (rEnc ++ pk ++ msg))
  rEnc ++ scMulAdd k a r

end Ed25519

namespace Signing
open Ed25519

-- Both against the originals, on the largest numbers and on mixed ones.
#guard
  let ones := Hex.decode "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
  let x := Sha512.hash "x".toUTF8
  let y := Sha512.hash "y".toUTF8
  let all := [ones, Fast.slice x 0 32, Fast.slice x 32 64, Fast.slice y 0 32, Hex.decode "", Fast.slice y 32 64].filter (·.size == 32)
  all.all fun a => all.all fun b => all.all fun c => reduce (mulAdd a b c) == scMulAdd a b c

def Job.finish : Nat → Job → Job
  | 0, j => j
  | n + 1, j => if j.working then finish n j.step else j

/-- The signature made in steps is the one made in one go, and it verifies. -/
def agrees (seed msg pk sig : String) : Bool :=
  let seed := Hex.decode seed
  let msg := Hex.decode msg
  match (Job.start seed msg).finish 200 with
  | .done p s => p == Hex.decode pk && s == Hex.decode sig && p == publicKey seed
      && s == sign seed p msg && verify p s msg && !verify p s (msg.push 0)
  | _ => false

-- Checked while building: the first two examples in the standard (RFC 8032, 7.1).
#guard agrees "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60" ""
  "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
  "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
#guard agrees "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb" "72"
  "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
  "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"

/-- The check made in steps agrees with Lean Client's, on right and wrong signatures. -/
def replayed (pk sig msg : ByteArray) : Bool := Id.run do
  let mut j : Replay.Job := .hash ⟨Fast.slice sig 0 32, Fast.slice sig 32 64, pk, msg, Hex.decode ""⟩
  for _ in [0:100] do
    j := j.step
  return match j with | .done _ _ ok => ok | _ => false

#guard
  let seed := Sha512.hash "seed".toUTF8
  let seed := Fast.slice seed 0 32
  let msg := "a message".toUTF8
  let pk := publicKey seed
  let sig := sign seed pk msg
  replayed pk sig msg && verify pk sig msg && !replayed pk sig (msg.push 0) && !replayed pk (sig.set! 3 (sig.get! 3 + 1)) msg
    && !replayed pk (sig.set! 40 (sig.get! 40 + 1)) msg && !replayed (publicKey msg) sig msg
    && !replayed pk (sig.set! 63 255) msg

end Signing

namespace Badge

def pushHex (s : String) (w : UInt32) : String := Id.run do
  let mut s := s
  for i in [0:8] do
    s := s.push (digit ((w >>> (28 - 4 * i.toUInt32)) &&& 15).toNat)
  return s

def Words.hex (w : Words) : String :=
  let top := pushHex (pushHex (pushHex (pushHex "" w.a) w.b) w.c) w.d
  pushHex (pushHex (pushHex (pushHex (top.push '\n') w.e) w.f) w.g) w.h

-- Checked while building, against the published answers.
#guard (sha256 "abc".toUTF8).hex ==
  "ba7816bf8f01cfea414140de5dae2223\nb00361a396177a9cb410ff61f20015ad"
#guard (sha256 "".toUTF8).hex ==
  "e3b0c44298fc1c149afbf4c8996fb924\n27ae41e4649b934ca495991b7852b855"
#guard (sha256 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".toUTF8).hex ==
  "248d6a61d20638b8e5c026930c3e6039\na33ce45964ff2167f6ecedd419db06c1"
#guard decimal 0 == "0" && decimal 1207 == "1207"

/-- Bytes as hex, 16 to a line. -/
def hexLines (b : ByteArray) : String := Id.run do
  let mut s := ""
  for i in [0:b.size] do
    if i != 0 && i % 16 == 0 then s := s.push '\n'
    let x := (b.get! i).toNat
    s := (s.push (digit (x / 16))).push (digit (x % 16))
  return s

/-! A saved list comes back the same, a line at a time. -/
#guard
  let tx (n : Nat) := Fast.slice ((List.range 5).foldl (fun b i => b ++ Sha512.hash (decimal (10 * n + i)).toUTF8) (Hex.decode "")) 0 284
  let l := (List.range 8).toArray.map fun n => Entry.make (if n % 2 == 0 then "" else "n" ++ decimal n) (tx n)
  let s := (List.range 9).foldl (fun s _ => s.unpack) (start Wallet.zero32 (writeEntries l).toUTF8)
  s.sent.size == 8 && writeEntries s.sent == writeEntries l && s.saved.size == 0

/-! The programs are the ones that were built, and do on this machine what they were written to do. -/
def finish (m : Svm.Machine) : Svm.Machine := Id.run do
  let mut m := m
  for _ in [0:500] do
    m := m.step
  return m

#guard (sha256 (Svm.counterCode ())).bytes == Hex.decode "880c1a2709a11baea7d8497ccf312760aa06cc7a7e4d5b8e4bb7abcbbb2e3660"
#guard (sha256 (Svm.vaultCode ())).bytes == Hex.decode "326470060b6bcb719e7378b5f3f6acb0f0219522ca64ebc7267b74e6f690e961"
#guard (sha256 (Svm.vaultText ())).bytes == Hex.decode "7cacbf41d6c64ca01b43cb58c0961854150db96fe5882a5eb90fe1cf66431aa2"
#guard (List.range 50).all fun n => let m := finish (Svm.counter n.toUInt64); m.stopped == some 0 && m.counted == n.toUInt64 + 1
#guard let m := finish (Svm.counter 0xffffffffffffffff); m.stopped == some 0x1800000000 && m.counted == 0xffffffffffffffff
#guard let m := finish (Svm.vault Wallet.records 5 1 2); m.stopped == some 0 && m.inside == 3 && m.outside == 3 && m.log == "lean-svm: vault transfer ok"
#guard let m := finish (Svm.vault Wallet.records 1 0 2); m.stopped == some 0x600000000 && m.inside == 1 && m.outside == 0
#guard let m := finish (Svm.vault Wallet.records 5 0 2 false); m.stopped == some 0x800000000 && m.inside == 5
#guard let m := finish (Svm.vault Wallet.records 5 0xffffffffffffffff 2); m.stopped == some 0x1800000000 && m.inside == 5
-- The costs that lean-svm measured for the same two on a full Solana machine.
#guard (finish (Svm.counter 41)).units == 50 && (finish (Svm.vault Wallet.records 5 0 2)).units == 195

open Wallet in
/-- The same, byte by byte. -/
def slowBase58 (b : ByteArray) : String := Id.run do
  let mut d := ByteArray.emptyWithCapacity 90 -- digits, least significant first
  let mut zeros := 0
  let mut leading := true
  for i in [0:b.size] do
    let mut carry := (b.get! i).toUInt32
    if leading then
      if carry == 0 then zeros := zeros + 1 else leading := false
    for j in [0:d.size] do
      let v := (d.get! j).toUInt32 * 256 + carry
      d := d.set! j (v % 58).toUInt8
      carry := v / 58
    for _ in [0:2] do
      if carry != 0 then
        d := d.push (carry % 58).toUInt8
        carry := carry / 58
  let mut s := ""
  for _ in [0:zeros] do
    s := s.push '1'
  for i in [0:d.size] do
    s := s.push (byteChar (alphabet.get! (d.get! (d.size - 1 - i)).toNat))
  return s

#guard (List.range 100).all fun n =>
  let h := Sha512.hash (decimal n).toUTF8
  let a := Fast.slice h 0 32
  let z := Hex.decode "0000000000" ++ Fast.slice h 0 27
  Wallet.base58 h == slowBase58 h && Wallet.base58 a == slowBase58 a && Wallet.base58 z == slowBase58 z
    && Wallet.unbase58 (Wallet.base58 a).toUTF8 == some a && Wallet.unbase58 (Wallet.base58 z).toUTF8 == some z
#guard Wallet.base58 Wallet.zero32 == slowBase58 Wallet.zero32

/-- The curve check made in steps gives the original's answer. -/
def sameAnswer (b : ByteArray) : Bool :=
  match (Wallet.Check.start b).step.step.step.step.step with
  | .done yes => yes == (Ed25519.Point.decode b).isSome
  | _ => false

#guard (List.range 200).all fun n => sameAnswer (sha256 (decimal n).toUTF8).bytes
#guard sameAnswer Wallet.zero32 && sameAnswer Wallet.root && sameAnswer Wallet.names
  && sameAnswer (Hex.decode "0100000000000000000000000000000000000000000000000000000000000000")
  && sameAnswer (Hex.decode "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")

-- Concrete vectors from Examples/PdaReturnData.lean and a one-letter change.
private def finishVaultTest (change : Bool) : VaultTest := Id.run do
  let mut v := vaultTest change
  for _ in [0:14] do
    v := v.step
  return v

#guard (finishVaultTest false).matched && (finishVaultTest false).search.bump == 254
#guard (finishVaultTest false).result == "354iqv8SveFkBhc9yr7TFntYrGQWvmscMdPghGaqwPsZ"
#guard !(finishVaultTest true).matched && (finishVaultTest true).result == "AdRuKdJgEgTaN6JDRBFk2m3PsQVmjMe1E8YnGpGQGY8v"

end Badge
