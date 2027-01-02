import RingsApp
namespace Rings
def finishDemo (j : Job) : Job := Id.run do
  let mut job := j
  for _ in [:125] do job := step job
  return job
#guard block (schedule (Hex.decode "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")) (Hex.decode "00112233445566778899aabbccddeeff") == Hex.decode "8ea2b7ca516745bfeafc49904b496089"
#guard amount (finishDemo (readPacket sample)) == 1250000000
#guard stage (readPacket (sample.set! 59 0)) == 7
#guard stage (readPacket (sample.set! 58 2)) == 7
#guard stage (readPacket (sample.push 0)) == 7
#guard stage (finishDemo (readPacket (tag ++ zeros 32 ++ Fast.slice sample 33 142))) == 7
#guard stage (finishDemo (readPacket (sample.set! 52 4))) == 7
#guard stage (create (zeros 79) 1) == 7
#guard stage (create (zeros 80) 0) == 7
#guard stage (encrypt (zeros 80) (zeros 32) 1) == 7
#guard stage (finishDemo (encrypt (zeros 80) (tag ++ zeros 32) 1)) == 7
end Rings
