import Signing
import Sha256
/-
What the wallet is made of: addresses, the payment itself, and finding whose
wallet a .sns name is.
-/
namespace Wallet
open Ed25519

/-! ## Text -/

def byteChar (b : UInt8) : Char :=
  if h : b.toUInt32.toNat < 0xd800 then ⟨b.toUInt32, Or.inl h⟩ else '?'

def textOf (b : ByteArray) : String := Id.run do
  let mut s := ""
  for i in [0:b.size] do
    s := s.push (byteChar (b.get! i))
  return s

def alphabet : ByteArray := "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".toUTF8

/-- 32 or 64 bytes as text: four bytes at a time, into digits of 58^5. -/
def base58 (b : ByteArray) : String := Id.run do
  let m : UInt64 := 656356768
  let mut d : Array Nat := Array.mkEmpty 20 -- least significant first
  for i in [0:b.size / 4] do
    let mut carry : UInt64 := (Fast.byte b (4 * i) <<< 24) ||| (Fast.byte b (4 * i + 1) <<< 16)
      ||| (Fast.byte b (4 * i + 2) <<< 8) ||| Fast.byte b (4 * i + 3)
    for j in [0:d.size] do
      let v := ((d[j]!).toUInt64 <<< 32) ||| carry
      d := d.set! j (v % m).toNat
      carry := v / m
    for _ in [0:2] do
      if carry != 0 then
        d := d.push (carry % m).toNat
        carry := carry / m
  let mut s := ""
  let mut leading := true
  for i in [0:b.size] do
    if leading then
      if b.get! i == 0 then s := s.push '1' else leading := false
  let mut started := false
  for i in [0:d.size] do
    let mut rest := (d[d.size - 1 - i]!).toUInt32
    let mut unit : UInt32 := 11316496
    for _ in [0:5] do
      let q := rest / unit
      rest := rest % unit
      unit := unit / 58
      if started || q != 0 then
        started := true
        s := s.push (byteChar (alphabet.get! q.toNat))
  return s

def digitOf (c : UInt8) : Nat := Id.run do
  let mut r := 58
  for i in [0:58] do
    if alphabet.get! i == c then r := i
  return r

/-- An address of exactly 32 bytes, or nothing. -/
def unbase58 (t : ByteArray) : Option ByteArray := Id.run do
  if t.size < 32 || t.size > 44 then return none
  let mut d := ByteArray.emptyWithCapacity 40
  let mut leading := true
  let mut zeros := 0
  for i in [0:t.size] do
    let v := digitOf (t.get! i)
    if v == 58 then return none
    if leading then
      if v == 0 then zeros := zeros + 1 else leading := false
    let mut carry := v.toUInt32
    for j in [0:d.size] do
      let x := (d.get! j).toUInt32 * 58 + carry
      d := d.set! j x.toUInt8
      carry := x >>> 8
    if carry != 0 then d := d.push carry.toUInt8
  if zeros + d.size != 32 then return none
  let mut out := ByteArray.emptyWithCapacity 32
  for _ in [0:zeros] do
    out := out.push 0
  for i in [0:d.size] do
    out := out.push (d.get! (d.size - 1 - i))
  return some out

def b64Char (n : UInt32) : Char :=
  let n := n.toUInt8
  byteChar (if n < 26 then 65 + n else if n < 52 then 71 + n else if n < 62 then n - 4 else if n == 62 then 43 else 47)

def base64 (b : ByteArray) : String := Id.run do
  let mut s := ""
  for i in [0:(b.size + 2) / 3] do
    let at_ (k : Nat) : UInt32 := if 3 * i + k < b.size then (b.get! (3 * i + k)).toUInt32 else 0
    let v := (at_ 0 <<< 16) ||| (at_ 1 <<< 8) ||| at_ 2
    s := (s.push (b64Char (v >>> 18))).push (b64Char ((v >>> 12) &&& 63))
    s := s.push (if 3 * i + 1 < b.size then b64Char ((v >>> 6) &&& 63) else '=')
    s := s.push (if 3 * i + 2 < b.size then b64Char (v &&& 63) else '=')
  return s

def b64Value (c : UInt8) : UInt32 :=
  (if c >= 65 && c <= 90 then c - 65 else if c >= 97 && c <= 122 then c - 71
   else if c >= 48 && c <= 57 then c + 4 else if c == 43 then 62 else 63).toUInt32

def unbase64 (t : ByteArray) : ByteArray := Id.run do
  let mut out := ByteArray.emptyWithCapacity 96
  let mut acc : UInt32 := 0
  let mut bits : UInt32 := 0
  for i in [0:t.size] do
    let c := t.get! i
    if c != 61 then
      acc := (acc <<< 6) ||| b64Value c
      bits := bits + 6
      if bits >= 8 then
        bits := bits - 8
        out := out.push (acc >>> bits).toUInt8
  return out

#guard base64 "Lean".toUTF8 == "TGVhbg==" && base64 "badge!".toUTF8 == "YmFkZ2Uh"
#guard unbase64 "TGVhbg==".toUTF8 == "Lean".toUTF8

/-- Lamports as SOL: 1500000 is "0.0015". -/
def sol (l : UInt64) : String := Id.run do
  let mut s := Badge.decimal (l / 1000000000).toNat
  let mut rest := l % 1000000000
  if rest != 0 then
    s := s.push '.'
    let mut unit : UInt64 := 100000000
    for _ in [0:9] do
      if rest != 0 then
        s := s.push (Badge.digit (rest / unit).toNat)
        rest := rest % unit
        unit := unit / 10
  return s

def number (t : ByteArray) : Option UInt64 := Id.run do
  if t.size == 0 || t.size > 18 then return none
  let mut n : UInt64 := 0
  for i in [0:t.size] do
    let c := t.get! i
    if c < 48 || c > 57 then return none
    n := n * 10 + (c - 48).toUInt64
  return some n

#guard sol 1500000 == "0.0015" && sol 1000000000 == "1" && sol 0 == "0" && sol 1 == "0.000000001"
#guard number "5000000000".toUTF8 == some 5000000000 && number "5x".toUTF8 == none

/-- A typed amount of SOL, "0.05" or "2", exactly: at most nine decimals, and more than nothing. -/
def readSol (t : ByteArray) : Option UInt64 := Id.run do
  if t.size == 0 || t.size > 19 then return none
  let mut n : UInt64 := 0
  let mut digits := 0
  let mut decimals := 0
  let mut dot := false
  for i in [0:t.size] do
    let c := t.get! i
    if c == 46 then
      if dot then return none
      dot := true
    else
      if c < 48 || c > 57 then return none
      n := n * 10 + (c - 48).toUInt64
      digits := digits + 1
      if dot then decimals := decimals + 1
  if digits == 0 || decimals > 9 || digits - decimals > 9 then return none
  for _ in [0:9 - decimals] do
    n := n * 10
  if n == 0 then return none
  return some n

#guard readSol "0.05".toUTF8 == some 50000000 && readSol ".5".toUTF8 == some 500000000 && readSol "2".toUTF8 == some 2000000000
#guard readSol "0.000000001".toUTF8 == some 1 && readSol "999999999.999999999".toUTF8 == some 999999999999999999
#guard ["", ".", "0", "0.0", "1.2.3", "1,5", "-1", "0.0000000001", "1000000000", "1e3", " 1"].all fun t => readSol t.toUTF8 == none

/-! ## The payment -/

structure Pay where
  name : String
  to : ByteArray
  toText : String
  lamports : UInt64

def zero32 : ByteArray := Hex.decode "0000000000000000000000000000000000000000000000000000000000000000"

/-- Signers and read-only counts, and how many addresses follow. -/
def head : ByteArray := Hex.decode "01000204"

/-- Solana's memo program, MemoSq4gqABAXKb96qnH8TysNcWxMyWCqXgDLGmfcHr. -/
def memo : ByteArray := Hex.decode "054a535a992921064d24e87160da387c7c35b5ddbc92bb81e41fa8404105448d"
#guard base58 memo == "MemoSq4gqABAXKb96qnH8TysNcWxMyWCqXgDLGmfcHr"

/-- The second instruction: a note anyone can read on Solana. It moves nothing. -/
def note : ByteArray := Hex.decode "030022" ++ "Signed in Lean 4 on a Solana badge".toUTF8
#guard note.size == 37

/-- Two instructions follow; the first, for the system program: transfer this much from the first address to the second. -/
def order (lamports : UInt64) : ByteArray := Fast.push64 (Hex.decode "02020200010c02000000") lamports

def message (payer to hash : ByteArray) (lamports : UInt64) : ByteArray :=
  head ++ payer ++ to ++ zero32 ++ memo ++ hash ++ order lamports ++ note

/-- Reads a message's own bytes: it pays exactly this much, from `payer`, to the wallet on screen, and
does nothing else but leave the note. -/
def saysWhatIsShown (m payer : ByteArray) (p : Pay) : Bool :=
  m.size == 219 && Fast.slice m 0 4 == head && Fast.slice m 4 36 == payer && Fast.slice m 36 68 == p.to
    && Fast.slice m 68 100 == zero32 && Fast.slice m 100 132 == memo
    && Fast.slice m 164 182 == order p.lamports && Fast.slice m 182 219 == note

/-- The bytes to sign, or nothing. Signing starts only from here. -/
def approve (payer hash : ByteArray) (p : Pay) : Option ByteArray :=
  let m := message payer p.to hash p.lamports
  if saysWhatIsShown m payer p then some m else none

/-- Bytes that get signed always say what is on the screen. -/
theorem signs_what_is_shown (payer hash m : ByteArray) (p : Pay)
    (h : approve payer hash p = some m) : saysWhatIsShown m payer p = true := by
  unfold approve at h
  simp only at h
  split at h
  · next ok => cases h; exact ok
  · cases h

#print axioms signs_what_is_shown

/-! ## Whose name is it -/

def root : ByteArray := Hex.decode "3d53c24b38360ed3813a23dfb2dfd820ab5821cb7929a38d2eaab252e8382595"
#guard base58 root == "58PwtjSDuFHuUkYjH9BYnnQKHfwo9reZhC2zMJv9JPkx" && unbase58 "58PwtjSDuFHuUkYjH9BYnnQKHfwo9reZhC2zMJv9JPkx".toUTF8 == some root
def names : ByteArray := Hex.decode "0bad51f413c1f3a99460d900d8bf2ed6927eca34d7b7842bf810a973082d1edc"
#guard base58 names == "namesLPneVptA9Z5rqUDD9tMTWEJwofgaYwp8cawRkX" && unbase58 "namesLPneVptA9Z5rqUDD9tMTWEJwofgaYwp8cawRkX".toUTF8 == some names
def tokenizer : ByteArray := Hex.decode "0bb319f7a6a71db61c89b5214b4200c291544e27a86361fee6df09e92f736877"
#guard base58 tokenizer == "nftD3vbNkNqfj2Sd3HZwbpw4BxxKWr4AjGb9X38JeZk" && unbase58 "nftD3vbNkNqfj2Sd3HZwbpw4BxxKWr4AjGb9X38JeZk".toUTF8 == some tokenizer
def records : ByteArray := Hex.decode "1afd7e163c75fbeba9cea281c9142c0cc52e8cf8e4c9d566ecba967f1213f2aa"
#guard base58 records == "2pMnqHvei2N5oDcVGCRdZx48gqti199wr5CsyTTafsbo" && unbase58 "2pMnqHvei2N5oDcVGCRdZx48gqti199wr5CsyTTafsbo".toUTF8 == some records

def marker : ByteArray := "ProgramDerivedAddress".toUTF8

/-- The numbers a curve check carries along, for y the 32 bytes: x^2 must be u / v. -/
structure Ratio where
  u : Fe
  v : Fe
  uv3 : Fe
  t : Fe

/-- `(Point.decode b).isSome` in five steps: nearly all of it is one power, t^(2^252 - 3), by the same chain
as `Fe.pow22523`. The badge allows only so much work at a time. -/
inductive Check where
  | start (b : ByteArray)
  | to100 (r : Ratio) (x50 : Fe)
  | to150 (r : Ratio) (x50 x100 : Fe)
  | to200 (r : Ratio) (x50 x100 half : Fe)
  | last (r : Ratio) (x50 x200 : Fe)
  | done (yes : Bool)

def Check.step : Check → Check
  | .start b =>
    let yy := Fe.sq (Fe.fromBytes b)
    let u := Fe.sub yy Fe.one
    let v := Fe.add (Fe.mul d yy) Fe.one
    let v3 := Fe.mul (Fe.sq v) v
    let a := Fe.mul u (Fe.mul (Fe.sq v3) v)
    let a2 := Fe.sq a
    let a9 := Fe.mul a (Fe.sqn a2 2)
    let a11 := Fe.mul a2 a9
    let x5 := Fe.mul a9 (Fe.sq a11)
    let x10 := Fe.mul (Fe.sqn x5 5) x5
    let x20 := Fe.mul (Fe.sqn x10 10) x10
    let x40 := Fe.mul (Fe.sqn x20 20) x20
    .to100 ⟨u, v, Fe.mul u v3, a⟩ (Fe.mul (Fe.sqn x40 10) x10)
  | .to100 r x50 => .to150 r x50 (Fe.mul (Fe.sqn x50 50) x50)
  | .to150 r x50 x100 => .to200 r x50 x100 (Fe.sqn x100 50)
  | .to200 r x50 x100 half => .last r x50 (Fe.mul (Fe.sqn half 50) x100)
  | .last r x50 x200 =>
    let x250 := Fe.mul (Fe.sqn x200 50) x50
    let x := Fe.mul r.uv3 (Fe.mul (Fe.sqn x250 2) r.t)
    let vxx := Fe.mul r.v (Fe.sq x)
    .done (Fe.eq vxx r.u || Fe.eq vxx (Fe.neg r.u))
  | .done yes => .done yes

/-- Looking for a program's address: the first try, from 255 down, that is not a point on the curve. -/
structure Pda where
  seeds : ByteArray
  program : ByteArray
  bump : Nat
  trying : Option (ByteArray × Check)

inductive Tried where
  | more (p : Pda)
  | found (address : ByteArray)

def Pda.step (p : Pda) : Tried :=
  match p.trying with
  | none =>
    let h := (Badge.sha256 ((p.seeds.push p.bump.toUInt8) ++ p.program ++ marker)).bytes
    .more { p with trying := some (h, .start h) }
  | some (h, .done yes) => if yes then .more { p with bump := p.bump - 1, trying := none } else .found h
  | some (h, c) => .more { p with trying := some (h, c.step) }

def nameSeeds (text cls parent : ByteArray) : ByteArray :=
  (Badge.sha256 ("SPL Name Service".toUTF8 ++ text)).bytes ++ cls ++ parent

def nameAt (text cls parent : ByteArray) : Pda := ⟨nameSeeds text cls parent, names, 255, none⟩

/-- The four places that decide who a name pays: the name, its NFT, and its two kinds of SOL record. -/
def nextPlace (got : Array ByteArray) : Option Pda :=
  let domain := got[0]!
  if got.size == 1 then some ⟨"nft_record".toUTF8 ++ domain, tokenizer, 255, none⟩
  else if got.size == 2 then some (nameAt (Hex.decode "01534f4c") zero32 domain)
  else if got.size == 3 then some (nameAt (Hex.decode "02534f4c") records domain)
  else none

/-- The owner in a name's account, or why not to pay it. `parts` are the four accounts, "-" when absent. -/
def ownerFrom (parts : Array ByteArray) : Except String ByteArray :=
  let missing (i : Nat) : Bool := (parts[i]!).size == 1
  if parts.size != 4 then .error "Solana's answer made no sense"
  else if missing 0 then .error "Nobody has that name"
  else
    let d := unbase64 parts[0]!
    if d.size != 96 || !(Fast.slice d 0 32 == root) || !(Fast.slice d 64 96 == zero32) then .error "That name looks wrong"
    else if !missing 1 && (unbase64 parts[1]!).get! 0 == 2 then .error "That name is held as an NFT"
    else if !missing 2 || !missing 3 then .error "That name points to another wallet"
    else .ok (Fast.slice d 32 64)

def lines (t : ByteArray) : Array ByteArray := Id.run do
  let mut out : Array ByteArray := Array.mkEmpty 4
  let mut cur := ByteArray.emptyWithCapacity 140
  for i in [0:t.size] do
    let c := t.get! i
    if c == 10 then
      out := out.push cur
      cur := ByteArray.emptyWithCapacity 140
    else cur := cur.push c
  return out.push cur

/-- What was typed. A bare word is a .sns name; .sol now belongs to another service and is refused. -/
inductive Typed where
  | address (b : ByteArray)
  | name (bare : ByteArray)
  | wrong (why : String)

def endsWith (t e : ByteArray) : Bool := t.size > e.size && Fast.slice t (t.size - e.size) t.size == e

def readTyped (t : ByteArray) : Typed :=
  match unbase58 t with
  | some b => .address b
  | none => Id.run do
    let mut low := ByteArray.emptyWithCapacity 64
    for i in [0:t.size] do
      let c := t.get! i
      low := low.push (if c >= 65 && c <= 90 then c + 32 else c)
    if endsWith low ".sol".toUTF8 then return .wrong ".sol names can't be looked up yet"
    let bare := if endsWith low ".sns".toUTF8 then Fast.slice low 0 (low.size - 4) else low
    if bare.size == 0 || bare.size > 40 then return .wrong "That isn't a .sns name"
    for i in [0:bare.size] do
      let c := bare.get! i
      if !((c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 95) then
        return .wrong "That isn't a .sns name"
    return .name bare

end Wallet
