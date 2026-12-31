-- From github.com/Lean-Client/lean-Solana-client a297033bc1a6949b473c321db2f0f8731a16ad79
-- (MIT, LICENSE-lean-client), cut down to what signing on the badge needs.

namespace Fast

@[inline] def byte (b : ByteArray) (o : Nat) : UInt64 := if h : o < b.size then b[o].toUInt64 else 0

/-- Eight bytes at `o`, least significant first; bytes past the end count as zero. -/
def le64 (b : ByteArray) (o : Nat) : UInt64 := Id.run do
  let mut v : UInt64 := 0
  for i in [0:8] do
    v := v ||| (byte b (o + i) <<< (8 * i).toUInt64)
  return v

/-- Appends the low two bytes of `v`, least significant first. -/
def push16 (b : ByteArray) (v : UInt64) : ByteArray := (b.push v.toUInt8).push (v >>> 8).toUInt8

/-- Appends the low four bytes of `v`. -/
def push32 (b : ByteArray) (v : UInt64) : ByteArray := push16 (push16 b v) (v >>> 16)

/-- Appends `v`, eight bytes. -/
def push64 (b : ByteArray) (v : UInt64) : ByteArray := push32 (push32 b v) (v >>> 32)

end Fast
