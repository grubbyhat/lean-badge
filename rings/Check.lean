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
#guard packet (finishDemo (pair receiver)) == receiverPub
#guard stage (openLetter receiver receiverPub (zeros 177)) == 7
#guard stage (openLetter receiver receiverPub (zeros 226)) == 7
#guard stage (checkLetter ((Fast.push64 (Fast.push64 (zeros 0) 1) 0) ++ zeros 32 ++ Hex.decode "000103010041")) == 9
#guard stage (checkLetter ((Fast.push64 (Fast.push64 (zeros 0) 1) 1) ++ zeros 32 ++ Hex.decode "000103010041")) == 7
#guard stage (checkLetter ((Fast.push64 (Fast.push64 (zeros 0) 1) 0) ++ zeros 32 ++ Hex.decode "00010301000d")) == 7
def stub := sample ++ (zeros 0).push 2 ++ zeros 16
def testReceipt := stub ++ (Badge.sha256 stub).bytes
#guard amount (finishDemo (receivePayment receiver receiverPub testReceipt)) == 1250000000
#guard stage (receivePayment receiver receiverPub (testReceipt.set! 53 0)) == 7
#guard stage (receivePayment receiver receiverPub (testReceipt.set! 142 3)) == 7
#guard stage (receivePayment receiver receiverPub (testReceipt.set! 158 1)) == 7
#guard stage (receivePayment receiver receiverPub (testReceipt.push 0)) == 7
#guard stage (receivePayment receiver (zeros 33) testReceipt) == 7
end Rings
