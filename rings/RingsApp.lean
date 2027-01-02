import Transfer
import Fixture

/- Only public, offline interop examples. No wallet access. The host passes
   a fixed-length output packet or 80 bytes of fresh demo randomness. -/
namespace Rings

def tag := Hex.decode "04"
def base := (ByteArray.emptyWithCapacity 32).push 9 ++ zeros 31
def header := Hex.decode "015400000003"
def label := "TSPP/hpke/TSPP/tx".toUTF8

structure Task where
  writing : Bool
  payload : ByteArray
  envelope : ByteArray
  recipient : ByteArray

inductive Job where
  | failed
  | publicPoint (random dest : ByteArray) (value : UInt64) (l : Ladder)
  | publicInv (random dest : ByteArray) (value : UInt64) (a : Inv)
  | shared (task : Task) (l : Ladder)
  | inverse (task : Task) (a : Inv)
  | extract (task : Task) (dh : ByteArray)
  | first (task : Task) (key : ByteArray)
  | second (task : Task) (key aes : ByteArray)
  | prepare (task : Task) (aes nonce : ByteArray)
  | process (task : Task) (keys nonce out : ByteArray)
  | sealed (packet : ByteArray)
  | opened (amount : UInt64)

def plaintext (amount : UInt64) (random : ByteArray) : ByteArray :=
  let p := Fast.push64 (Fast.push64 (ByteArray.emptyWithCapacity 50) 1) amount
  p.push 0 ++ Fast.slice random 48 79 ++ zeros 2

def parse (b : ByteArray) : Job :=
  if b.size != 50 || Fast.le64 b 0 != 1 || b.get! 48 != 0 || b.get! 49 != 0 then .failed
  else .opened (Fast.le64 b 8)

-- The first 53 bytes transport the transaction's tagged public key, the
-- salt, and the big-endian output index. After that is SDK OutputData.
@[export rings_read]
def readPacket (frame : ByteArray) : Job :=
  if frame.size != 142 || frame.get! 0 != 4 || Fast.slice frame 53 59 != header ||
      Fast.slice frame 59 92 != receiverPub then .failed
  else
    let peer := Fast.slice frame 1 33
    if (Ed25519.Fe.fromBytes peer).toBytes != peer then .failed
    else .shared ⟨false, Fast.slice frame 92 142, Fast.slice frame 0 53, receiverPub⟩
      (Ladder.init receiver peer)

@[export rings_sample]
def examplePacket (_ : UInt32) : ByteArray := sample

@[export rings_encrypt]
def encrypt (random dest : ByteArray) (value : UInt64) : Job :=
  if random.size != 80 || value == 0 || dest.size != 33 || dest.get! 0 != 4 then .failed
  else
    let peer := Fast.slice dest 1 33
    if (Ed25519.Fe.fromBytes peer).toBytes != peer then .failed
    else .publicPoint random dest value (Ladder.init (Fast.slice random 0 32) base)

@[export rings_create]
def create (random : ByteArray) (value : UInt64) : Job := encrypt random receiverPub value

def context (t : Task) := label ++ Fast.slice t.envelope 33 53

@[export rings_step]
def step : Job → Job
  | .publicPoint random dest v l =>
    let a := l.step
    if a.left == 0 then .publicInv random dest v {x := a.x, z := a.z} else .publicPoint random dest v a
  | .publicInv random dest v a =>
    let y := a.step
    if y.left != 0 then .publicInv random dest v y else
    let envelope := tag ++ y.finish ++ Fast.slice random 32 48 ++ zeros 4
    .shared ⟨true, plaintext v random, envelope, dest⟩
      (Ladder.init (Fast.slice random 0 32) (Fast.slice dest 1 33))
  | .shared task l =>
    let a := l.step
    if a.left == 0 then .inverse task {x := a.x, z := a.z} else .shared task a
  | .inverse task a =>
    let y := a.step
    if y.left == 0 then .extract task y.finish else .inverse task y
  | .extract task dh =>
    if dh == zeros 32 then .failed else
    .first task (hmac (zeros 32) (dh ++ Fast.slice task.envelope 0 33 ++ task.recipient))
  | .first task key => .second task key (hmac key ((context task).push 1))
  | .second task key aes =>
    .prepare task aes (Fast.slice (hmac key ((aes ++ context task).push 2)) 0 12)
  | .prepare task aes nonce => .process task (schedule aes) nonce (ByteArray.emptyWithCapacity 50)
  | .process task keys nonce out =>
    let data := cryptPart keys nonce task.payload out
    if data.size < 50 then .process task keys nonce data
    else if task.writing then .sealed (task.envelope ++ header ++ task.recipient ++ data)
    else parse data
  | x => x

@[export rings_stage]
def stage : Job → UInt32
  | .failed => 7
  | .publicPoint .. | .publicInv .. => 1
  | .shared .. | .inverse .. => 2
  | .extract .. | .first .. | .second .. => 3
  | .prepare .. | .process .. => 4
  | .sealed .. => 5
  | .opened .. => 6

@[export rings_frame]
def packet : Job → ByteArray
  | .sealed data => data
  | _ => ByteArray.emptyWithCapacity 0

@[export rings_amount]
def amount : Job → UInt64
  | .opened value => value
  | _ => 0

end Rings
