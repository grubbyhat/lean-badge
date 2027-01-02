import Signing
import Sha256

/- A Schnorr proof of knowledge of the viewing scalar behind a tagged
   Privacy Rings X25519 recipient. The transcript binds a devnet transaction
   signature, the exact encrypted output envelope and a public challenge.
   This is a custom receipt protocol, not an SPR transfer proof. -/
namespace ViewProof
open Ed25519 Signing

def domain := "LeanRings/view/devnet/v1".toUTF8
def clamp (seed : ByteArray) : ByteArray :=
  words (Fast.le64 seed 0 &&& 0xfffffffffffffff8) (Fast.le64 seed 8)
    (Fast.le64 seed 16) ((Fast.le64 seed 24 &&& 0x7fffffffffffffff) ||| 0x4000000000000000)

-- Projective comparison of u = (1 + y)/(1 - y), no inversion required.
def matchesView (pub : ByteArray) (a : Point) : Bool :=
  let u := Fe.fromBytes pub
  let denominator := Fe.sub a.z a.y
  u.toBytes == pub && !Fe.isZero denominator &&
    Fe.eq (Fe.mul u denominator) (Fe.add a.z a.y)

structure Input where
  secret : ByteArray
  viewer : ByteArray
  statement : ByteArray
  nonce : ByteArray

inductive Prover where
  | start (seed frame sig challenge entropy : ByteArray)
  | derive (secret viewer statement entropy : ByteArray)
  | random (secret viewer statement wide : ByteArray)
  | key (a : Input) (c : Chain)
  | keyEnd (a : Input) (e : Encoding)
  | commit (a : Input) (pub : ByteArray) (c : Chain)
  | commitEnd (a : Input) (pub : ByteArray) (e : Encoding)
  | hash (a : Input) (pub commitment : ByteArray)
  | scalar (a : Input) (pub commitment h : ByteArray)
  | respond (a : Input) (pub commitment c : ByteArray)
  | finish (pub commitment wide : ByteArray)
  | done (publicProof : ByteArray)
  | fail

@[export view_begin]
def beginProof (seed frame sig challenge entropy : ByteArray) : Prover :=
  if seed.size != 32 || sig.size != 64 || frame.size != 142 ||
      challenge.size != 16 || entropy.size != 32 then .fail
  else if frame.get! 59 != 4 || frame.get! 52 >= 8 then .fail
  else .start seed frame sig challenge entropy

@[export view_step]
def step : Prover → Prover
  | .start seed frame sig challenge entropy =>
    let statement := (Badge.sha256 (domain ++ sig ++ frame ++ challenge)).bytes
    .derive (clamp seed) (Fast.slice frame 60 92) statement entropy
  | .derive x u digest salt =>
    .random x u digest (Sha512.hash ("LR/nonce/v1".toUTF8 ++ x ++ digest ++ salt))
  | .random x u digest wide =>
    let k := reduce wide
    if k == words 0 0 0 0 then .fail else
    .key ⟨x,u,digest,k⟩ (Chain.start x)
  | .key a c =>
    if c.left > 0 then .key a c.step
    else if matchesView a.viewer c.point then .keyEnd a (.start c.point)
    else .fail
  | .keyEnd a e =>
    match e.step with
    | .done pk => .commit a pk (Chain.start a.nonce)
    | e => .keyEnd a e
  | .commit a pk c =>
    if c.left > 0 then .commit a pk c.step
    else .commitEnd a pk (.start c.point)
  | .commitEnd a pk e =>
    match e.step with
    | .done enc => .hash a pk enc
    | e => .commitEnd a pk e
  | .hash a pk enc =>
    .scalar a pk enc (Sha512.hash (domain ++ pk ++ enc ++ a.statement))
  | .scalar a pk enc h => .respond a pk enc (reduce h)
  | .respond a pk enc c => .finish pk enc (mulAdd c a.secret a.nonce)
  | .finish pk enc wide => .done (pk ++ enc ++ reduce wide)
  | x => x

@[export view_phase]
def phase : Prover → UInt32
  | .start .. | .derive .. | .random .. => 1
  | .key .. | .keyEnd .. => 2
  | .commit .. | .commitEnd .. => 3
  | .hash .. | .scalar .. | .respond .. | .finish .. => 4
  | .done .. => 5
  | .fail => 6

@[export view_output]
def output : Prover → ByteArray
  | .done b => b
  | _ => ByteArray.emptyWithCapacity 0
end ViewProof
