import ViewProof
import Transfer
import Fixture

/- View-only receiver. The host checks the Ed25519 signature before scanning. -/
namespace Rings

def tag := Hex.decode "04"
def base := (ByteArray.emptyWithCapacity 32).push 9 ++ zeros 31
def header := Hex.decode "015400000003"
-- One signed v1 transaction, one private-to-private SPR instruction.
-- Accept the known layout only. Never search arbitrary bytes for a recipient.
def u16le (b : ByteArray) (i : Nat) : Nat :=
  (b.get! i).toNat + 256 * (b.get! (i+1)).toNat

@[export rings_scan]
def scan (tx contact owner : ByteArray) : ByteArray := Id.run do
  let bad := ByteArray.emptyWithCapacity 0
  if tx.size < 320 || tx.size > 2400 || contact.size != 33 || owner.size != 32 then return bad
  if Fast.slice tx 0 8 != Hex.decode "810100020c000000" || tx.get! 40 != 1 then return bad
  let stop := tx.size - 64
  let accounts := (tx.get! 41).toNat
  let h := 42 + accounts * 32 + 8
  if accounts < 3 || h+4 > stop then return bad
  let program := (tx.get! h).toNat
  if program >= accounts then return bad
  let off := 42 + 32 * program
  if Fast.slice tx off (off+32) != Hex.decode "0cbcb578ae61258132eeaf6ac121c0a42b88a2e84fb11e7e2d5ba0afd1273163" then return bad
  let d := h+4+(tx.get! (h+1)).toNat
  if d+62 > stop || d + u16le tx (h+2) != stop then return bad
  if tx.get! d != 16 || tx.get! (d+9) != 4 || Fast.slice tx (d+58) (d+62) != Hex.decode "00000008" then return bad
  let mut pos := d+62
  let mut found := bad
  for i in [:8] do
    if pos+34 > stop then return bad
    let kind := tx.get! (pos+32)
    let index := (tx.get! (pos+33)).toNat
    if kind > 1 || (kind == 1 && index >= accounts) then return bad
    let addr := if kind == 0 then pos+33 else 42 + index*32
    let opt := if kind == 0 then pos+65 else pos+34
    let data := opt+3
    if data+89 > stop || tx.get! opt != 1 || u16le tx (opt+1) != 89 then return bad
    pos := data+89
    if Fast.slice tx data (data+6) == header && Fast.slice tx (data+6) (data+39) == contact then
      if found.size != 0 || Fast.slice tx addr (addr+32) != owner then return bad
      found := Fast.slice tx (d+9) (d+58) ++ (zeros 3).push i.toUInt8 ++ Fast.slice tx data pos
  if pos >= stop then return bad
  return found

def label := "TSPP/hpke/TSPP/tx".toUTF8

structure Task where
  writing : Bool
  payload : ByteArray
  envelope : ByteArray
  recipient : ByteArray
  letter : ByteArray := ByteArray.emptyWithCapacity 0

inductive Job where
  | failed
  | pairing (l : Ladder)
  | pairingInv (a : Inv)
  | address (pub : ByteArray)
  | integrity (task : Task) (dh : ByteArray)
  | note (body digest : ByteArray)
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
    else .shared ⟨false, Fast.slice frame 92 142, Fast.slice frame 0 53, receiverPub, zeros 0⟩
      (Ladder.init receiver peer)

-- Trust the host for chain status. The trailing checksum detects corrupt
-- transport, never authenticates a payment. The viewer key must match.
@[export rings_payment]
def receivePayment (secret contact record : ByteArray) : Job :=
  if secret.size != 32 || contact.size != 33 || record.size != 191 ||
    record.get! 0 != 4 || contact.get! 0 != 4 ||
    (record.get! 142 != 2 && record.get! 142 != 1) ||
    Fast.slice record 53 59 != header || Fast.slice record 59 92 != contact then .failed
  else if (Badge.sha256 (Fast.slice record 0 159)).bytes != Fast.slice record 159 191 then .failed
  else
    let peer := Fast.slice record 1 33
    if (Ed25519.Fe.fromBytes peer).toBytes != peer then .failed
    else .shared ⟨false, Fast.slice record 92 142, Fast.slice record 0 53, contact, zeros 0⟩
      (Ladder.init secret peer)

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

@[export rings_pair]
def pair (seed : ByteArray) : Job :=
  if seed.size != 32 then .failed else .pairing (Ladder.init seed base)

-- The 32 trailing bytes belong to the USB transport, outside SDK OutputData.
-- Accept zero-value confidential SOL, with exactly one printable memo.
@[export rings_letter]
def openLetter (seed pub frame : ByteArray) : Job :=
  if seed.size != 32 || pub.size != 33 || frame.size < 178 || frame.size > 225 then .failed
  else if frame.get! 0 != 4 || frame.get! 53 != 1 ||
          (frame.get! 54).toNat != frame.size - 90 ||
          Fast.slice frame 55 59 != Hex.decode "00000003" ||
          Fast.slice frame 59 92 != pub || Fast.slice frame 49 53 != zeros 4 then .failed
  else
    let peer := Fast.slice frame 1 33
    if (Ed25519.Fe.fromBytes peer).toBytes != peer then .failed
    else .shared ⟨false, Fast.slice frame 92 (frame.size - 32), Fast.slice frame 0 53, pub, frame⟩
      (Ladder.init seed peer)

def checkLetter (p : ByteArray) : Job := Id.run do
  if p.size < 54 || p.size > 101 || Fast.le64 p 0 != 1 || Fast.le64 p 8 != 0 ||
     Fast.slice p 48 51 != Hex.decode "000103" ||
     p.get! 52 != 0 || (p.get! 51).toNat != p.size - 53 then return .failed
  let body := Fast.slice p 53 p.size
  let mut visible := false
  for i in [:body.size] do
    let v := body.get! i
    if v < 32 || v > 126 then return .failed
    if v != 32 then visible := true
  if !visible then return .failed
  return .note body (Badge.sha256 body).bytes

def matchesTag (a b : ByteArray) : Bool := Id.run do
  if a.size != 32 || b.size != 32 then return false
  let mut diff : UInt8 := 0
  for i in [:32] do diff := diff ||| (a.get! i ^^^ b.get! i)
  return diff == 0

@[export rings_step]
def step : Job → Job
  | .pairing l =>
    let a := l.step
    if a.left == 0 then .pairingInv {x := a.x, z := a.z} else .pairing a
  | .pairingInv a =>
    let y := a.step
    if y.left != 0 then .pairingInv y else .address (tag ++ y.finish)
  | .publicPoint random dest v l =>
    let a := l.step
    if a.left == 0 then .publicInv random dest v {x := a.x, z := a.z} else .publicPoint random dest v a
  | .publicInv random dest v a =>
    let y := a.step
    if y.left != 0 then .publicInv random dest v y else
    let envelope := tag ++ y.finish ++ Fast.slice random 32 48 ++ zeros 4
    .shared ⟨true, plaintext v random, envelope, dest, zeros 0⟩
      (Ladder.init (Fast.slice random 0 32) (Fast.slice dest 1 33))
  | .shared task l =>
    let a := l.step
    if a.left == 0 then .inverse task {x := a.x, z := a.z} else .shared task a
  | .inverse task a =>
    let y := a.step
    if y.left != 0 then .inverse task y
    else if task.letter.size == 0 then .extract task y.finish
    else .integrity task y.finish
  | .integrity task dh =>
    if dh == zeros 32 then .failed else
    let n := task.letter.size - 32
    let k := hmac dh "Lean Rings USB memo v1".toUTF8
    let expected := hmac k (Fast.slice task.letter 0 n)
    if matchesTag expected (Fast.slice task.letter n task.letter.size)
    then .extract task dh else .failed
  | .extract task dh =>
    if dh == zeros 32 then .failed else
    .first task (hmac (zeros 32) (dh ++ Fast.slice task.envelope 0 33 ++ task.recipient))
  | .first task key => .second task key (hmac key ((context task).push 1))
  | .second task key aes =>
    .prepare task aes (Fast.slice (hmac key ((aes ++ context task).push 2)) 0 12)
  | .prepare task aes nonce => .process task (schedule aes) nonce (ByteArray.emptyWithCapacity 50)
  | .process task keys nonce out =>
    let data := cryptPart keys nonce task.payload out
    if data.size < task.payload.size then .process task keys nonce data
    else if task.writing then .sealed (task.envelope ++ header ++ task.recipient ++ data)
    else if task.letter.size > 0 then checkLetter data else parse data
  | x => x

@[export rings_stage]
def stage : Job → UInt32
  | .failed => 7
  | .pairing .. | .pairingInv .. => 1
  | .integrity .. => 3
  | .address .. => 8
  | .note .. => 9
  | .publicPoint .. | .publicInv .. => 1
  | .shared .. | .inverse .. => 2
  | .extract .. | .first .. | .second .. => 3
  | .prepare .. | .process .. => 4
  | .sealed .. => 5
  | .opened .. => 6

@[export rings_frame]
def packet : Job → ByteArray
  | .address pub => pub
  | .note msg digest => digest ++ msg
  | .sealed data => data
  | _ => ByteArray.emptyWithCapacity 0

@[export rings_amount]
def amount : Job → UInt64
  | .opened value => value
  | _ => 0

end Rings
