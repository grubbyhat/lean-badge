import Wallet
/-
The app, in Lean. This file decides everything the badge shows, what each
button does and what is asked of Solana. `lean -c` turns it into C, which is
built for the badge's chip.
-/
namespace Badge
open Wallet

structure Keys where
  a : ByteArray
  pref : ByteArray
  pk : ByteArray
  text : String

inductive Screen where
  | opening (job : Signing.Job)
  | home
  | receive
  | about
  | typing
  | finding (name : ByteArray) (got : Array ByteArray) (texts : Array String) (now : Pda)
  | asking (name : ByteArray)
  | checking (name : String) (to : ByteArray) (c : Check)
  | amount (p : Pay)
  | typingAmount (p : Pay)
  | confirm (p : Pay)
  | hashing (p : Pay)
  | signing (p : Pay) (msg : ByteArray) (job : Signing.Job)
  | signed (p : Pay) (tx sig : ByteArray)
  | sending (p : Pay) (tx : ByteArray) (sig : String)
  | waiting (p : Pay) (sig : String) (tries : Nat)
  | sent (p : Pay) (sig : String)
  | unsure (p : Pay) (sig : String)
  | failed (why : String)

/-- What the badge is asked to do next: a kind, and what to send. `seq` numbers the requests, so an answer
to an old one is ignored. -/
structure State where
  keys : Option Keys
  balance : Option UInt64
  note : String
  screen : Screen
  kind : String
  params : String
  seq : Nat

def start (seed : ByteArray) : State :=
  ⟨none, none, "", .opening (Signing.Job.start seed (ByteArray.emptyWithCapacity 0)), "", "", 0⟩

def State.go (s : State) (screen : Screen) : State := { s with screen, kind := "", params := "", seq := s.seq + 1 }
def State.ask (s : State) (screen : Screen) (kind params : String) : State :=
  { s with screen, kind, params, seq := s.seq + 1 }

def myText (s : State) : String := match s.keys with | some k => k.text | none => ""

def goHome (s : State) : State :=
  { s with note := "" }.ask .home "balance" ("[\"" ++ myText s ++ "\",{\"commitment\":\"confirmed\"}]")

def amounts : Array UInt64 :=
  #[1000000, 2000000, 5000000, 10000000, 20000000, 50000000, 100000000, 200000000, 500000000, 1000000000]

/-- The next ready amount above or below this one. -/
def above (l : UInt64) : UInt64 := Id.run do
  for a in amounts do
    if a > l then return a
  return l

def below (l : UInt64) : UInt64 := Id.run do
  let mut r := l
  for a in amounts do
    if a < l then r := a
  return r

/-- The network's fee for one signature, and the least a wallet may keep unless it is emptied. -/
def fee : UInt64 := 5000
def least : UInt64 := 890880

/-- Why this can't be paid, or "" when it can as far as the badge knows. -/
def cannotPay (s : State) (l : UInt64) : String :=
  match s.balance with
  | none => ""
  | some b =>
    if b < l + fee then "Not enough SOL in the badge"
    else if b - l - fee != 0 && b - l - fee < least then "Leave 0.0009 SOL in the badge"
    else ""

def quote (t : String) : String := "\"" ++ t ++ "\""

def statusParams (sig : String) : String := "[[" ++ quote sig ++ "]]"

inductive Event where
  | key (k : UInt32)
  | typed (t : ByteArray)
  | cancelled
  | reply (seq : Nat) (ok : Bool) (t : ByteArray)
  | work

/-- 0 UP, 1 DOWN, 2 LEFT, 3 RIGHT, 4 SELECT, 5 CANCEL. -/
def press (s : State) (k : UInt32) : State :=
  match s.screen with
  | .home =>
    if k == 4 then s.ask .typing "input" "" else if k == 3 then s.go .receive
    else if k == 2 then s.go .about else if k == 0 then goHome s else s
  | .receive => if k == 5 || k == 2 || k == 4 then goHome s else if k == 3 then s.go .about else s
  | .about => if k == 5 || k == 3 || k == 4 then goHome s else if k == 2 then s.go .receive else s
  | .amount p =>
    if k == 5 then goHome s
    else if k == 4 then
      let why := cannotPay s p.lamports
      if why.isEmpty then { s with note := "" }.go (.confirm p) else { s with note := why }
    else if k == 3 then { s with note := "" }.ask (.typingAmount p) "amount" ""
    else if k == 0 then { s with note := "", screen := .amount { p with lamports := above p.lamports } }
    else if k == 1 then { s with note := "", screen := .amount { p with lamports := below p.lamports } }
    else s
  | .confirm p =>
    if k == 5 then s.go (.amount p)
    else if k == 4 then s.ask (.hashing p) "blockhash" "[{\"commitment\":\"confirmed\"}]"
    else s
  | .hashing _ | .signing .. | .finding .. | .asking .. | .checking .. => if k == 5 then goHome s else s
  | .sent .. | .unsure .. | .failed .. => if k == 5 || k == 4 then goHome s else s
  | _ => s

def answer (s : State) (ok : Bool) (t : ByteArray) : State :=
  match s.screen with
  | .home =>
    if ok then
      match number t with
      | some b => { s with balance := some b, note := "" }
      | none => { s with note := "Solana's answer made no sense" }
    else { s with note := if t == "denied".toUTF8 then "Needs a test run on Solana's badge site" else textOf t }
  | .asking name =>
    if !ok then s.go (.failed (textOf t))
    else match ownerFrom (lines t) with
      | .ok owner => s.go (.checking (textOf name ++ ".sns") owner (.start owner))
      | .error why => s.go (.failed why)
  | .hashing p =>
    if !ok then s.go (.failed (textOf t))
    else match s.keys, unbase58 t with
      | some k, some hash =>
        match approve k.pk hash p with
        | some msg => s.go (.signing p msg (.nonce msg k.a k.pref k.pk))
        | none => s.go (.failed "The payment didn't match the screen")
      | _, _ => s.go (.failed "Solana's answer made no sense")
  | .sending p _ sig =>
    -- "refused": the node checked it and said no, so nothing was sent. Any other trouble may hide a payment.
    if !ok && t.size > 8 && Fast.slice t 0 8 == "refused ".toUTF8 then s.go (.failed (textOf (Fast.slice t 8 t.size)))
    else s.ask (.waiting p sig 0) "status" (statusParams sig)
  | .waiting p sig n =>
    if ok && t == "ok".toUTF8 then s.go (.sent p sig)
    else if ok && t == "failed".toUTF8 then s.go (.failed "Solana turned the payment down")
    else if n >= 45 then s.go (.unsure p sig)
    else s.ask (.waiting p sig (n + 1)) "status" (statusParams sig)
  | _ => s

def advance (s : State) : State :=
  match s.screen with
  | .opening job =>
    match job.step with
    | .nonce _ a pref pk => goHome { s with keys := some ⟨a, pref, pk, base58 pk⟩ }
    | job => { s with screen := .opening job }
  | .finding name got texts now =>
    match now.step with
    | .more p => { s with screen := .finding name got texts p }
    | .found b =>
      let got := got.push b
      let texts := texts.push (base58 b)
      match nextPlace got with
      | some p => { s with screen := .finding name got texts p }
      | none => s.ask (.asking name) "accounts" ("[[" ++ quote texts[0]! ++ "," ++ quote texts[1]! ++ ","
          ++ quote texts[2]! ++ "," ++ quote texts[3]!
          ++ "],{\"encoding\":\"base64\",\"commitment\":\"confirmed\",\"dataSlice\":{\"offset\":0,\"length\":96}}]")
  | .checking name to (.done yes) =>
    if !yes then s.go (.failed "That isn't a person's wallet")
    else match s.keys with
      | some k =>
        if to == k.pk then s.go (.failed "That is this badge's own wallet")
        else { s with note := "" }.go (.amount ⟨name, to, base58 to, amounts[0]!⟩)
      | none => s
  | .checking name to c => { s with screen := .checking name to c.step }
  | .signing p msg job =>
    match job.step with
    | .done _ sig => { s with screen := .signed p ((Hex.decode "01") ++ sig ++ msg) sig }
    | job => { s with screen := .signing p msg job }
  | .signed p tx sig =>
    s.ask (.sending p tx (base58 sig)) "send" ("[" ++ quote (base64 tx) ++ ",{\"encoding\":\"base64\",\"preflightCommitment\":\"confirmed\"}]")
  | _ => s

def step (s : State) : Event → State
  | .key k => press s k
  | .typed t =>
    match s.screen with
    | .typing =>
      match readTyped t with
      | .address b => s.go (.checking "" b (.start b))
      | .name bare => s.go (.finding bare (Array.mkEmpty 4) (Array.mkEmpty 4) (nameAt bare zero32 root))
      | .wrong why => s.go (.failed why)
    | .typingAmount p =>
      match readSol t with
      | some l => s.go (.amount { p with lamports := l })
      | none => { s with note := "That isn't an amount" }.go (.amount p)
    | _ => s
  | .cancelled => match s.screen with | .typing => goHome s | .typingAmount p => s.go (.amount p) | _ => s
  | .reply seq ok t => if seq == s.seq then answer s ok t else s
  | .work => advance s

def busy (s : State) : Bool :=
  match s.screen with
  | .opening _ | .finding .. | .checking .. | .signing .. | .signed .. => true
  | _ => false

def twoLines (t : String) : String :=
  let b := t.toUTF8
  textOf (Fast.slice b 0 22) ++ "\n" ++ textOf (Fast.slice b 22 b.size)

def who (p : Pay) : String := if p.name.isEmpty then twoLines p.toText else p.name ++ "\n" ++ twoLines p.toText

/-- How far the signing is: which line of `trace` is running. -/
def Signing.Job.line : Signing.Job → UInt32
  | .key .. | .keyOut .. => 0
  | .nonce .. => 1
  | .commit .. => 2
  | .commitOut .. => 3
  | .challenge .. => 4
  | .product .. => 5
  | .last .. => 6
  | .done .. => 7

/-- Of the 64 steps that make up nearly all of a signature, how many are done. Only counts are ever shown:
the numbers in between would give the wallet away. -/
def chainDone (s : State) : Nat :=
  match s.screen with
  | .opening (.key _ _ _ c) => 64 - c.left
  | .opening _ => 64
  | .signing _ _ (.commit _ _ _ _ c) => 64 - c.left
  | .signing _ _ (.nonce ..) => 0
  | .signing .. | .signed .. | .sending .. | .waiting .. => 64
  | _ => 0

/-- The functions of this program that make a payment, in the order they run. -/
def trace (s : State) : String :=
  "Wallet.approve\nSha512.hash\nSigning.Chain.step  " ++ decimal (chainDone s)
    ++ "/64\nSigning.Encoding.step\nSha512.hash\nSigning.mulAdd\nSigning.reduce\nChecked by the badge"

def traceAt (s : State) : UInt32 :=
  match s.screen with
  | .signing _ _ job => Signing.Job.line job
  | .signed .. => 7
  | .sending .. | .waiting .. => 8
  | _ => 0

/-- 0 plain, 1 the opening, 2 home, 3 the trace. -/
def layout (s : State) : UInt32 :=
  match s.screen with
  | .opening _ => 1
  | .home | .about => 2
  | .hashing _ | .signing .. | .signed .. | .sending .. | .waiting .. => 3
  | _ => 0

/-- The lights: 100 runs one dim light slowly round, 101 all green, 102 all red, 103 off. -/
def lights (s : State) : UInt32 :=
  match s.screen with
  | .opening _ | .signing .. | .hashing _ | .finding .. | .asking .. | .checking .. | .signed .. | .sending .. | .waiting .. => 100
  | .sent .. => 101
  | .failed _ => 102
  | _ => 103

def payee (p : Pay) : String :=
  if p.name.isEmpty then textOf (Fast.slice p.toText.toUTF8 0 16) ++ "..." else p.name

def title (s : State) : String :=
  match s.screen with
  | .opening _ => "Lean wallet"
  | .home => match s.balance with | some b => sol b ++ " SOL" | none => "Lean wallet"
  | .receive => "Top up this badge"
  | .about => "Made with Lean"
  | .typing => "Who to pay"
  | .typingAmount _ => "How much"
  | .finding .. | .asking .. => "Finding wallet"
  | .checking .. => "Checking wallet"
  | .amount p => sol p.lamports ++ " SOL"
  | .confirm p => "Send " ++ sol p.lamports ++ " SOL?"
  | .hashing _ | .signing .. => "Lean is signing"
  | .signed .. => "Signed by Lean"
  | .sending .. | .waiting .. => "Signed by Lean"
  | .sent p _ => "Sent " ++ sol p.lamports ++ " SOL"
  | .unsure .. => "Not sure it arrived"
  | .failed _ => "Nothing was sent"

def body (s : State) : String :=
  match s.screen with
  | .opening job => "Lean is opening your wallet\n" ++ decimal (job.percent * 2) ++ "%"
  | .home => (if s.note.isEmpty then "on this badge" else s.note) ++ "\n" ++ twoLines (myText s)
  | .receive => twoLines (myText s)
  | .about => "Lean 4.36.0 builds and signs\nevery payment on this badge.\nProved: it only signs bytes that\nsay what the screen says."
  | .typing | .typingAmount _ => ""
  | .finding name _ _ _ | .asking name => textOf name ++ ".sns"
  | .checking name _ _ => name
  | .amount p => "to\n" ++ who p ++ "\n" ++ s.note
  | .confirm p => "to\n" ++ who p
  | .hashing p | .signing p .. | .signed p .. | .sending p .. | .waiting p .. => sol p.lamports ++ " SOL to " ++ payee p
  | .sent p _ => "to " ++ payee p ++ "\nsigned in Lean 4"
  | .unsure .. => "Scan to check before\nsending again"
  | .failed why => why

def hint (s : State) : String :=
  match s.screen with
  | .home => "SELECT send   RIGHT top up   UP refresh"
  | .receive | .about => "CANCEL back"
  | .amount .. => "UP/DOWN amount   RIGHT type it   SELECT next"
  | .confirm .. => "SELECT send it   CANCEL back"
  | .sent .. | .unsure .. | .failed .. => "SELECT done"
  | .hashing _ | .signing .. | .finding .. | .asking .. | .checking .. => "CANCEL stop"
  | _ => ""

def qr (s : State) : String :=
  match s.screen with
  | .receive => "solana:" ++ myText s
  | .sent _ sig | .unsure _ sig => "https://solscan.io/tx/" ++ sig
  | _ => ""

@[export lean_badge_start] def startC (seed : ByteArray) : State := start seed
@[export lean_badge_press] def pressC (s : State) (key : UInt32) : State := step s (.key key)
@[export lean_badge_typed] def typedC (s : State) (t : ByteArray) : State := step s (.typed t)
@[export lean_badge_cancelled] def cancelledC (s : State) : State := step s .cancelled
@[export lean_badge_reply] def replyC (s : State) (seq ok : UInt32) (t : ByteArray) : State :=
  step s (.reply seq.toNat (ok != 0) t)
@[export lean_badge_work] def workC (s : State) : State := step s .work
@[export lean_badge_busy] def busyC (s : State) : Bool := busy s
@[export lean_badge_is_home] def homeC (s : State) : Bool := match s.screen with | .home | .opening _ => true | _ => false
@[export lean_badge_seq] def seqC (s : State) : UInt32 := s.seq.toUInt32
@[export lean_badge_kind] def kindC (s : State) : String := s.kind
@[export lean_badge_params] def paramsC (s : State) : String := s.params
@[export lean_badge_tx] def txC (s : State) : ByteArray :=
  match s.screen with | .sending _ tx _ => tx | _ => ByteArray.emptyWithCapacity 0
@[export lean_badge_title] def titleC (s : State) : String := title s
@[export lean_badge_body] def bodyC (s : State) : String := body s
@[export lean_badge_hint] def hintC (s : State) : String := hint s
@[export lean_badge_layout] def layoutC (s : State) : UInt32 := layout s
@[export lean_badge_lights] def lightsC (s : State) : UInt32 := lights s
@[export lean_badge_steps] def stepsC (s : State) : UInt32 := (chainDone s).toUInt32
@[export lean_badge_trace] def traceC (s : State) : String := trace s
@[export lean_badge_trace_at] def traceAtC (s : State) : UInt32 := traceAt s
@[export lean_badge_qr] def qrC (s : State) : String := qr s

end Badge
