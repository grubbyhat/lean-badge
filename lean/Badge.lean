import Signing

/-
The app, in Lean. This file decides everything the badge shows and what each
button does. `lean -c` turns it into C, which is built for the badge's chip.
-/
namespace Badge

/-! ## SHA-256 -/

def roundKeys : Array UInt32 := #[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]

structure Words where
  a : UInt32
  b : UInt32
  c : UInt32
  d : UInt32
  e : UInt32
  f : UInt32
  g : UInt32
  h : UInt32

def Words.start : Words :=
  ⟨0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19⟩

@[inline] def rotr (x n : UInt32) : UInt32 := (x >>> n) ||| (x <<< (32 - n))

/-- The message, a 1 bit, zeros, then its length in bits: a whole number of 64-byte blocks. -/
def pad (m : ByteArray) : ByteArray := Id.run do
  let mut b := m.push 0x80
  for _ in [0:(119 - m.size % 64) % 64] do
    b := b.push 0
  let bits : UInt32 := m.size.toUInt32 * 8
  for _ in [0:4] do
    b := b.push 0
  b := b.push (bits >>> 24).toUInt8
  b := b.push (bits >>> 16).toUInt8
  b := b.push (bits >>> 8).toUInt8
  return b.push bits.toUInt8

def schedule (m : ByteArray) (off : Nat) : Array UInt32 := Id.run do
  let mut w : Array UInt32 := Array.mkEmpty 64
  for i in [0:16] do
    let o := off + 4 * i
    w := w.push (((m.get! o).toUInt32 <<< 24) ||| ((m.get! (o + 1)).toUInt32 <<< 16)
      ||| ((m.get! (o + 2)).toUInt32 <<< 8) ||| (m.get! (o + 3)).toUInt32)
  for i in [16:64] do
    let x := w[i - 15]!
    let y := w[i - 2]!
    let s0 := rotr x 7 ^^^ rotr x 18 ^^^ (x >>> 3)
    let s1 := rotr y 17 ^^^ rotr y 19 ^^^ (y >>> 10)
    w := w.push (w[i - 16]! + s0 + w[i - 7]! + s1)
  return w

def compress (s : Words) (m : ByteArray) (off : Nat) : Words := Id.run do
  let w := schedule m off
  let mut v := s
  for i in [0:64] do
    let ⟨a, b, c, d, e, f, g, h⟩ := v
    let s1 := rotr e 6 ^^^ rotr e 11 ^^^ rotr e 25
    let ch := (e &&& f) ^^^ ((~~~e) &&& g)
    let t1 := h + s1 + ch + roundKeys[i]! + w[i]!
    let s0 := rotr a 2 ^^^ rotr a 13 ^^^ rotr a 22
    let maj := (a &&& b) ^^^ (a &&& c) ^^^ (b &&& c)
    v := ⟨t1 + (s0 + maj), a, b, c, d + t1, e, f, g⟩
  return ⟨s.a + v.a, s.b + v.b, s.c + v.c, s.d + v.d, s.e + v.e, s.f + v.f, s.g + v.g, s.h + v.h⟩

def sha256 (m : ByteArray) : Words := Id.run do
  let p := pad m
  let mut s := Words.start
  for i in [0:p.size / 64] do
    s := compress s p (64 * i)
  return s

/-! ## Text -/

def digit (n : Nat) : Char :=
  match n with
  | 0 => '0' | 1 => '1' | 2 => '2' | 3 => '3' | 4 => '4' | 5 => '5' | 6 => '6' | 7 => '7'
  | 8 => '8' | 9 => '9' | 10 => 'a' | 11 => 'b' | 12 => 'c' | 13 => 'd' | 14 => 'e' | _ => 'f'

def decimalFrom : Nat → Nat → String → String
  | 0, _, acc => acc
  | fuel + 1, n, acc =>
    let acc := "".push (digit (n % 10)) ++ acc
    if n < 10 then acc else decimalFrom fuel (n / 10) acc

def decimal (n : Nat) : String := decimalFrom 20 n ""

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

/-! ## The app -/

inductive Page where
  | home | hash | sign | proof

inductive Work where
  | none
  | busy (msg : String) (job : Signing.Job)
  | signed (msg : String) (pk sig : ByteArray)

structure View where
  page : Page
  hash : String
  work : Work

structure State where
  presses : Nat
  view : View

def start : State := ⟨0, ⟨.home, "", .none⟩⟩

def Page.next : Page → Page
  | .home => .hash
  | .hash => .sign
  | .sign => .proof
  | .proof => .home

def Page.prev : Page → Page
  | .home => .proof
  | .hash => .home
  | .sign => .hash
  | .proof => .sign

/-- What gets hashed or signed: "Lean" and the number of presses so far. -/
def message (presses : Nat) : String := "Lean " ++ decimal presses

/-- The published example key of RFC 8032, known to everyone. Not a wallet: never send it money. -/
def exampleSeed : ByteArray :=
  Hex.decode "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"

/-- What a button does to the screen. 2 is LEFT, 3 is RIGHT, 4 is SELECT. -/
def act (v : View) (key : UInt32) (presses : Nat) : View :=
  if key == 2 then { v with page := v.page.prev }
  else if key == 3 then { v with page := v.page.next }
  else if key == 4 then
    match v.page, v.work with
    | .sign, .busy .. => v
    | .sign, _ =>
      let msg := message presses
      { v with work := .busy msg (Signing.Job.start exampleSeed msg.toUTF8) }
    | _, _ => { v with page := .hash, hash := "SHA-256 of \"" ++ message presses ++ "\"\n\n" ++ (sha256 (message presses).toUTF8).hex }
  else v

inductive Event where
  | press (key : UInt32)
  | work

/-- One step of signing, when there is any to do. -/
def advance (v : View) : View :=
  match v.work with
  | .busy msg job =>
    match job.step with
    | .done pk sig => { v with work := .signed msg pk sig }
    | job => { v with work := .busy msg job }
  | _ => v

def step (s : State) : Event → State
  | .press key => ⟨s.presses + 1, act s.view key (s.presses + 1)⟩
  | .work => ⟨s.presses, advance s.view⟩

def Event.isPress : Event → Bool
  | .press _ => true
  | .work => false

theorem run_counts (es : List Event) (s : State) :
    (es.foldl step s).presses = s.presses + (es.filter Event.isPress).length := by
  induction es generalizing s with
  | nil => rfl
  | cons e es ih =>
    cases e with
    | press k =>
      show (es.foldl step (step s (.press k))).presses
        = s.presses + (Event.press k :: es.filter Event.isPress).length
      rw [ih]
      simp only [step, List.length_cons]
      omega
    | work =>
      show (es.foldl step (step s .work)).presses = s.presses + (es.filter Event.isPress).length
      rw [ih]
      rfl

/-- Whatever is pressed, in whatever order, signing or not, the number on screen is the number of presses. -/
theorem count_is_right (es : List Event) :
    (es.foldl step start).presses = (es.filter Event.isPress).length := by
  simpa [start] using run_counts es start

#print axioms count_is_right

def title (s : State) : String :=
  match s.view.page, s.view.work with
  | .home, _ => "Lean is running"
  | .hash, _ => "Hashed by Lean"
  | .sign, .busy .. => "Lean is signing"
  | .sign, _ => "Signed by Lean"
  | .proof, _ => "Proved by Lean"

def body (s : State) : String :=
  match s.view.page with
  | .home => "Lean 4.36.0 on a Solana badge\n\nButton presses: " ++ decimal s.presses
  | .hash =>
    if s.view.hash.isEmpty then "Press SELECT and Lean works out\na SHA-256 hash, right here."
    else s.view.hash
  | .sign =>
    match s.view.work with
    | .none => "Press SELECT and Lean signs a\nmessage the way Solana does.\n\nExample key, no money in it."
    | .busy msg job => "\"" ++ msg ++ "\"\n\n" ++ decimal job.percent ++ "%"
    | .signed msg _ sig => "\"" ++ msg ++ "\"\n" ++ hexLines sig
  | .proof => "Whatever you press, in any order,\nthis number is never wrong:\n\n" ++ decimal s.presses

/-- For the console: the message, the public key and the signature, once there is one. -/
def report (s : State) : String :=
  match s.view.work with
  | .signed msg pk sig => msg ++ "\n" ++ hexLines pk ++ "\n" ++ hexLines sig
  | _ => ""

@[export lean_badge_start] def startC (_ : Unit) : State := start
@[export lean_badge_press] def pressC (s : State) (key : UInt32) : State := step s (.press key)
@[export lean_badge_work] def workC (s : State) : State := step s .work
@[export lean_badge_busy] def busyC (s : State) : Bool := s.view.work matches .busy ..
@[export lean_badge_title] def titleC (s : State) : String := title s
@[export lean_badge_body] def bodyC (s : State) : String := body s
@[export lean_badge_report] def reportC (s : State) : String := report s
@[export lean_badge_selftest] def selftestC (_ : Unit) : String := (sha256 "abc".toUTF8).hex

end Badge
