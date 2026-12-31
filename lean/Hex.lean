-- From github.com/Lean-Client/lean-Solana-client a297033bc1a6949b473c321db2f0f8731a16ad79
-- (MIT, LICENSE-lean-client), cut down to what signing on the badge needs.
/-! # Hexadecimal encoding -/

namespace Hex

def value (c : UInt8) : UInt8 :=
  if c >= 48 && c <= 57 then c - 48
  else if c >= 97 && c <= 102 then c - 87
  else if c >= 65 && c <= 70 then c - 55
  else 0

/-- Decodes a hex string (no separators, even length). -/
def decode (s : String) : ByteArray := Id.run do
  let raw := s.toUTF8
  let mut out := ByteArray.emptyWithCapacity (raw.size / 2)
  for h : i in [0:raw.size / 2] do
    have := h.upper
    out := out.push ((value raw[2 * i] <<< 4) ||| value raw[2 * i + 1])
  return out

end Hex
