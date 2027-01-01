import Recover

-- Only this standalone build links the recording from capture.mjs.
namespace Recover

@[extern "capture_piece"] opaque capture (i : UInt32) : ByteArray

def Job.key (r : Job) (k : UInt32) : Job :=
  if r.working then r
  else if k == 4 then {missing := r.missing, working := r.missing <= 25}
  else if k == 3 then {missing := min 26 (r.missing + 1)}
  else if k == 2 then {missing := max 1 (r.missing - 1)}
  else if k == 0 then {missing := 25}
  else if k == 1 then {missing := 5}
  else r

-- Narrow interface for the standalone, offline app. The standalone build
-- links this module, the public recording and the runtime only.
@[export shreds_start] def startC (n : UInt32) : Job := {missing := min 26 (max 1 n.toNat)}
@[export shreds_key] def keyC (j : Job) (k : UInt32) : Job := j.key k
@[export shreds_work] def stepC (j : Job) : Job :=
  let j := if j.points.size == 0 then {j with points := capture 57} else j
  j.stepWith (fun i => capture i.toUInt32)
@[export shreds_view] def viewC (j : Job) : UInt32 :=
  (j.missing + j.done * 256 + j.used * 65536 +
    (if j.failed then 33554432 else if j.working then 16777216 else 0)).toUInt32

end Recover
