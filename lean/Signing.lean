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

inductive Job where
  | key (msg a pref : ByteArray) (c : Chain)
  | nonce (msg a pref pk : ByteArray)
  | commit (msg a pk r : ByteArray) (c : Chain)
  | last (msg a pk r rEnc : ByteArray)
  | done (pk sig : ByteArray)

def Job.start (seed msg : ByteArray) : Job :=
  let (a, pref) := expandSeed seed
  .key msg a pref (Chain.start a)

def Job.step : Job → Job
  | .key msg a pref c =>
    if c.left == 0 then .nonce msg a pref (Point.encode c.point) else .key msg a pref c.step
  | .nonce msg a pref pk =>
    let r := scReduce (Sha512.hash (pref ++ msg))
    .commit msg a pk r (Chain.start r)
  | .commit msg a pk r c =>
    if c.left == 0 then .last msg a pk r (Point.encode c.point) else .commit msg a pk r c.step
  | .last msg a pk r rEnc =>
    let k := scReduce (Sha512.hash (rEnc ++ pk ++ msg))
    .done pk (rEnc ++ scMulAdd k a r)
  | .done pk sig => .done pk sig

def Job.working : Job → Bool
  | .done _ _ => false
  | _ => true

def Job.percent : Job → Nat
  | .key _ _ _ c => (64 - c.left) * 100 / 130
  | .nonce _ _ _ _ => 50
  | .commit _ _ _ _ c => 50 + (64 - c.left) * 100 / 130
  | .last _ _ _ _ _ => 99
  | .done _ _ => 100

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

end Signing
