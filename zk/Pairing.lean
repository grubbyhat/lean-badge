import Field
namespace BN

def q0 : Q := ⟨zero,zero⟩
def q1 : Q := ⟨one,zero⟩
def Q.eq (a b : Q) : Bool := BN.eq a.x b.x && BN.eq a.y b.y
def Q.plus (a b : Q) : Q := ⟨add a.x b.x, add a.y b.y⟩
def Q.minus (a b : Q) : Q := ⟨sub a.x b.x, sub a.y b.y⟩
def Q.scale (a : Q) (b : F) : Q := ⟨times a.x b, times a.y b⟩
def Q.mul (a b : Q) : Q :=
  let ac := times a.x b.x
  let bd := times a.y b.y
  ⟨sub ac bd, sub (times (add a.x a.y) (add b.x b.y)) (add ac bd)⟩
def Q.sq (a : Q) : Q :=
  let t := times a.x a.y
  ⟨times (add a.x a.y) (sub a.x a.y), add t t⟩
def Q.bar (a : Q) : Q := ⟨a.x, sub zero a.y⟩
def Q.xi (a : Q) : Q :=
  let u := a.plus a
  let v := u.plus u
  let t := (v.plus v).plus a
  ⟨sub t.x a.y,add t.y a.x⟩

-- Fp6 = Fp2[v]/(v^3 - (9+i)), Fp12 = Fp6[w]/(w^2-v).
structure S where
  a : Q
  b : Q
  c : Q
def s0 : S := ⟨q0,q0,q0⟩
def S.isZero (a : S) : Bool := a.a.eq q0 && a.b.eq q0 && a.c.eq q0
def S.v (a : S) : S := ⟨a.c.xi,a.a,a.b⟩
def S.plus (x y : S) : S := ⟨x.a.plus y.a,x.b.plus y.b,x.c.plus y.c⟩
def S.minus (x y : S) : S := ⟨x.a.minus y.a,x.b.minus y.b,x.c.minus y.c⟩
def S.mul (x y : S) : S :=
  let a := x.a.mul y.a
  let b := x.b.mul y.b
  let c := x.c.mul y.c
  let ab := (((x.a.plus x.b).mul (y.a.plus y.b)).minus a).minus b
  let ac := (((x.a.plus x.c).mul (y.a.plus y.c)).minus a).minus c
  let bc := (((x.b.plus x.c).mul (y.b.plus y.c)).minus b).minus c
  ⟨a.plus bc.xi,ab.plus c.xi,ac.plus b⟩
structure T where
  a : S
  b : S
def unit : T := ⟨⟨q1,q0,q0⟩,s0⟩
def T.mul (x y : T) : T :=
  let a := x.a.mul y.a
  let b := x.b.mul y.b
  ⟨a.plus b.v, (((x.a.plus x.b).mul (y.a.plus y.b)).minus a).minus b⟩
def T.sq (x : T) : T :=
  let ab := x.a.mul x.b
  ⟨(((x.a.plus x.b).mul (x.a.plus x.b.v)).minus ab).minus ab.v,ab.plus ab⟩
def T.frob (x : T) : T :=
  ⟨⟨x.a.a.bar,x.a.b.bar.mul psi2,x.a.c.bar.mul psi4⟩,
   ⟨x.b.a.bar.mul psi1,x.b.b.bar.mul psi3,x.b.c.bar.mul psi5⟩⟩

-- Homogeneous coordinates (X/Z,Y/Z). A zero denominator denotes infinity.
structure G where
  x : F
  y : F
  z : F
def inf : G := ⟨zero,one,zero⟩
def G.neg (a : G) : G := ⟨a.x,sub zero a.y,a.z⟩
def G.valid (a : G) : Bool :=
  let cube := times (times a.x a.x) a.x
  eq a.z one && eq (times a.y a.y) (add cube (add one (add one one)))
def G.slope (a : G) (u v t : F) : G :=
  let vv := times v v
  let vvv := times vv v
  let n := sub (times (times u u) a.z) (times vv t)
  ⟨times v n,sub (times u (sub (times vv a.x) n)) (times vvv a.y),times vvv a.z⟩
def G.dbl (a : G) : G :=
  if eq a.z zero || eq a.y zero then inf else
  let xx := times a.x a.x
  a.slope (add xx (add xx xx)) (times (add a.y a.y) a.z) (add a.x a.x)
def G.mixed (a b : G) : G :=
  if eq a.z zero then b else
  let x := times b.x a.z
  let u := sub (times b.y a.z) a.y
  let v := sub x a.x
  if eq v zero then (if eq u zero then a.dbl else inf)
  else a.slope u v (add a.x x)

structure H where
  x : Q
  y : Q
  z : Q
def infinity : H := ⟨q0,q1,q0⟩
def H.neg (a : H) : H := ⟨a.x,q0.minus a.y,a.z⟩
def H.frob (a : H) : H := ⟨a.x.bar.mul psi2,a.y.bar.mul psi3,q1⟩
def H.valid (a : H) : Bool :=
  a.z.eq q1 && a.y.sq.eq ((a.x.sq.mul a.x).plus twistB)
structure Slope where
  u : Q
  v : Q
  t : Q
def H.tangent (a : H) : Slope :=
  let xx := a.x.sq
  ⟨xx.plus (xx.plus xx),(a.y.plus a.y).mul a.z,a.x.plus a.x⟩
def H.secant (a b : H) : Slope :=
  let x := b.x.mul a.z
  ⟨(b.y.mul a.z).minus a.y,x.minus a.x,x.plus a.x⟩
def H.move (a : H) (s : Slope) : H :=
  let vv := s.v.sq
  let vvv := vv.mul s.v
  let n := (s.u.sq.mul a.z).minus (vv.mul s.t)
  ⟨s.v.mul n,(s.u.mul ((vv.mul a.x).minus n)).minus (vvv.mul a.y),vvv.mul a.z⟩
def H.dbl (a : H) : H :=
  if a.z.eq q0 || a.y.eq q0 then infinity else a.move a.tangent
def H.mixed (a b : H) : H :=
  if a.z.eq q0 then b else
  let s := a.secant b
  if s.v.eq q0 then (if s.u.eq q0 then a.dbl else infinity)
  else a.move s

structure Pair where
  g : G
  q : H
  acc : H
-- Optimal Ate loop. Evaluate each line at the G1 point, clearing the
-- denominator in Fp2. Twist map (x,y) -> (x*w^2,y*w^3).
def Pair.advance (x : Pair) (op : Nat) : Pair × T :=
  let a := x.acc
  let s := if op == 0 then a.tangent else
    a.secant (if op == 1 then x.q else if op == 2 then x.q.frob else x.q.frob.frob.neg)
  let l0 := (s.v.mul a.z).scale x.g.y
  let l1 := (q0.minus (s.u.mul a.z)).scale x.g.x
  let l3 := ((s.u.mul a.x).minus (s.v.mul a.y)).scale x.g.z
  ({x with acc := a.move s},⟨⟨l0,q0,q0⟩,⟨l1,l3,q0⟩⟩)

def decodeG (b : ByteArray) (i : Nat) : G :=
  let x := readF b i
  let y := readF b (i+32)
  if !(diff x p).2 || !(diff y p).2 then inf
  else ⟨times x rr,times y rr,one⟩
def decodeH (b : ByteArray) (i : Nat) : H :=
  let x := readF b (i+32)
  let y := readF b i
  let z := readF b (i+96)
  let w := readF b (i+64)
  if !(diff x p).2 || !(diff y p).2 || !(diff z p).2 || !(diff w p).2 then infinity
  else ⟨⟨times x rr,times y rr⟩,⟨times z rr,times w rr⟩,q1⟩
end BN
