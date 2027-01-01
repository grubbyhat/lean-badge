import Replay
import Svm
import Recover
import Slot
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

/-- A payment that reached Solana: who, and the transaction itself. -/
structure Entry where
  name : String
  tx : ByteArray
  /-- The payee as the list shows it, and the line it is saved as: worked out once, as the badge
  allows only so much work at a time. -/
  label : String
  line : String

def Entry.make (name : String) (tx : ByteArray) : Entry :=
  ⟨name, tx, if name.isEmpty then textOf (Fast.slice (base58 (Fast.slice tx 101 133)).toUTF8 0 16) ++ "..." else name,
    name ++ "\t" ++ base64 tx ++ "\n"⟩

def Entry.amount (e : Entry) : String := sol (Fast.le64 e.tx 239) ++ " SOL to " ++ e.label

/- Public test vector from lean-svm, Examples/PdaReturnData.lean:135-163
   b0afb6251806c138d244eee9cc485a2f3f67e682. No wallet data or network requests. -/
structure VaultTest where
  changed : Bool
  search : Pda
  result : String := ""
  matched : Bool := false

def vaultExpected : ByteArray :=
  Hex.decode "1ec1e7a99dbd1ef22172837560d50971cf0447d9f2f2e6e3080c83bb6ee9525c"

def vaultTest (changed : Bool) : VaultTest :=
  let seed := if changed then "Vault" else "vault"
  { changed, search := ⟨seed.toUTF8, zero32.set! 0 0x55, 255, none⟩ }

def VaultTest.step (v : VaultTest) : VaultTest :=
  if !v.result.isEmpty then v else
  match v.search.step with
  | .more p =>
    if p.bump < 254 then { v with result := "Unexpected bump" }
    else { v with search := p }
  | .found bytes =>
    { v with result := base58 bytes, matched := v.search.bump == 254 && bytes == vaultExpected }

inductive Screen where
  | opening (job : Signing.Job)
  | home (at_ : Nat)
  | receive
  | history (at_ : Nat)
  | replay (e : Entry) (at_ : Nat) (job : Replay.Job)
  | programs (at_ : Nat)
  | program (vault : Bool) (m : Svm.Machine) (playing : Bool)
  | benchmark (wifi : Bool) (result : String)
  | link (error : String)
  | recovery (r : Recover.Job)
  | vaultTestRun (v : VaultTest) (playing : Bool)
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
  sent : Array Entry
  last : ByteArray
  /-- What is left to read of the saved list. -/
  saved : ByteArray
  -- 0 live, 1 browser fixture, 2 live with optional local benchmark.
  sourceMode : UInt32

def tab : UInt8 := 9

/-- The saved payments: a line each, the name, a tab and the transaction in base64. -/
def readEntries (t : ByteArray) : Array Entry := Id.run do
  let mut out : Array Entry := Array.mkEmpty 8
  for line in lines t do
    let mut at_ := line.size
    for i in [0:line.size] do
      if line.get! i == tab then at_ := i
    if at_ < line.size then
      let tx := unbase64 (Fast.slice line (at_ + 1) line.size)
      if tx.size == 284 then out := out.push (.make (textOf (Fast.slice line 0 at_)) tx)
  return out

def writeEntries (a : Array Entry) : String := Id.run do
  let mut s := ""
  for e in a do
    s := s ++ e.line
  return s

/-- The newest first, and the last eight kept. -/
def remember (a : Array Entry) (e : Entry) : Array Entry := Id.run do
  let mut out : Array Entry := (Array.mkEmpty 8).push e
  for x in a do
    if out.size < 8 then out := out.push x
  return out

def Entry.pay (e : Entry) : Pay :=
  let to := Fast.slice e.tx 101 133
  ⟨e.name, to, base58 to, Fast.le64 e.tx 239⟩

def start (seed saved : ByteArray) : State :=
  ⟨none, none, "", .opening (Signing.Job.start seed (ByteArray.emptyWithCapacity 0)), "", "", 0, Array.mkEmpty 8, ByteArray.emptyWithCapacity 0, saved, 0⟩

/-- Reads one more line of the saved list. -/
def State.unpack (s : State) : State := Id.run do
  if s.saved.size == 0 then return s
  let mut at_ := s.saved.size
  for i in [0:s.saved.size] do
    if s.saved.get! i == 10 then
      at_ := i
      break
  let mut sent := s.sent
  for e in readEntries (Fast.slice s.saved 0 at_) do
    sent := sent.push e
  return { s with
    sent
    saved := Fast.slice s.saved (at_ + 1) s.saved.size }

def State.go (s : State) (screen : Screen) : State := { s with screen, kind := "", params := "", seq := s.seq + 1 }
def State.ask (s : State) (screen : Screen) (kind params : String) : State :=
  { s with screen, kind, params, seq := s.seq + 1 }

def myText (s : State) : String := match s.keys with | some k => k.text | none => ""

def homeAt (s : State) (at_ : Nat) : State :=
  { s with note := "" }.ask (.home at_) "balance" ("[\"" ++ myText s ++ "\",{\"commitment\":\"confirmed\"}]")

def backToSend (s : State) : State := homeAt s 1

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

/-- The vault pays 2 SOL to Dave, signed for by this badge's wallet. All pretend. -/
def vaultRun (s : State) (inside outside : UInt64) : Svm.Machine :=
  Svm.vault (match s.keys with | some k => k.pk | none => zero32) inside outside 2000000000

/-- 0 UP, 1 DOWN, 2 LEFT, 3 RIGHT, 4 SELECT, 5 CANCEL. -/
def press (s : State) (k : UInt32) : State :=
  match s.screen with
  | .home i =>
    if k == 0 then { s with screen := .home (i - 1) }
    else if k == 1 then { s with screen := .home (if i < 4 then i + 1 else i) }
    else if k == 3 then homeAt s i
    else if k == 4 then
      if i == 0 && s.sourceMode == 1 then s.ask (.benchmark false "") "block" ""
      else if i == 0 then s.ask (.benchmark true "") "wifiBlock" ""
      else if i == 1 then s.ask .typing "input" "" else if i == 2 then s.go (.history 0)
      else if i == 3 then s.go (.programs 0) else s.go .receive
    else s
  | .receive => if k == 5 || k == 4 then homeAt s 4 else s
  | .programs i =>
    if k == 5 then homeAt s 3
    else if k == 0 then { s with screen := .programs (i - 1) }
    else if k == 1 then { s with screen := .programs (if i < 3 || (i == 3 && s.sourceMode == 2) then i + 1 else i) }
    else if k == 4 && i == 4 then s.ask (.benchmark false "") "block" ""
    else if k == 4 && i == 3 then s.ask (.link "") "live" ""
    else if k == 4 && i == 2 then s.go (.vaultTestRun (vaultTest false) true)
    else if k == 4 then s.go (.program (i == 1) (if i == 1 then vaultRun s 5000000000 0 else Svm.counter 41) true)
    else s
  | .benchmark wifi result =>
    if k == 5 then (if wifi || s.sourceMode == 1 then homeAt s 0 else s.go (.programs 4))
    else if k == 4 && !result.isEmpty then s.ask (.benchmark wifi "") (if wifi then "wifiBlock" else "block") "" else s
  | .link why =>
    if k == 5 then s.go (.programs 3)
    else if k == 4 && !why.isEmpty then s.ask (.link "") "live" "" else s
  | .recovery r =>
    if k == 5 then s.go (.programs 3)
    else if k == 4 && !r.working then s.ask (.link "") "live" "" else s
  | .vaultTestRun v playing =>
    if k == 5 then s.go (.programs 2)
    else if k == 3 then s.go (.vaultTestRun (vaultTest (!v.changed)) true)
    else if k == 4 then
      if !v.result.isEmpty then s.go (.vaultTestRun (vaultTest v.changed) true)
      else s.go (.vaultTestRun v (!playing))
    else s
  | .program v m playing =>
    if k == 5 then s.go (.programs (if v then 1 else 0))
    else if k == 4 then
      if !m.running then s.go (.program v (if v then vaultRun s m.inside m.outside else Svm.counter m.counted) true)
      else if playing then { s with screen := .program v m false }
      else { s with screen := .program v m.step false }
    else if k == 3 then { s with screen := .program v m true }
    else s
  | .history i =>
    if k == 5 then homeAt s 2
    else if k == 0 then { s with screen := .history (i - 1) }
    else if k == 1 then { s with screen := .history (if i + 1 < s.sent.size then i + 1 else i) }
    else if k == 4 then
      if h : i < s.sent.size then s.go (.replay s.sent[i] i (Replay.start s.sent[i].tx)) else s
    else s
  | .replay e i job =>
    if k == 5 then s.go (.history i)
    else if k == 4 && !job.working then s.go (.sent e.pay (base58 (Fast.slice e.tx 1 65)))
    else s
  | .amount p =>
    if k == 5 then backToSend s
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
  | .hashing _ | .signing .. | .finding .. | .asking .. | .checking .. => if k == 5 then backToSend s else s
  | .sent .. | .unsure .. | .failed .. => if k == 5 || k == 4 then backToSend s else s
  | _ => s

def answer (s : State) (ok : Bool) (t : ByteArray) : State :=
  match s.screen with
  | .home _ =>
    if ok then
      match number t with
      | some b => { s with balance := some b, note := "" }
      | none => { s with note := "Solana's answer made no sense" }
    else { s with note := if t == "denied".toUTF8 then "Needs a test run on Solana's badge site" else textOf t }
  | .benchmark wifi _ => s.go (.benchmark wifi (textOf t))
  | .link _ => s.go (.link (textOf t))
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
    if ok && t == "ok".toUTF8 then
      let sent := remember s.sent (.make p.name s.last)
      { s with sent }.ask (.sent p sig) "save" (writeEntries sent)
    else if ok && t == "failed".toUTF8 then s.go (.failed "Solana turned the payment down")
    else if n >= 45 then s.go (.unsure p sig)
    else s.ask (.waiting p sig (n + 1)) "status" (statusParams sig)
  | _ => s

def advance (s : State) : State :=
  match s.screen with
  | .opening job =>
    let s := s.unpack
    match job.step with
    | .nonce _ a pref pk => homeAt { s with keys := some ⟨a, pref, pk, base58 pk⟩ } 0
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
  | .replay e i job => { s with screen := .replay e i job.step }
  | .recovery r => {s with screen := .recovery r.step}
  | .vaultTestRun v true => { s with screen := .vaultTestRun v.step true }
  | .program v m playing => { s with screen := .program v m.step playing }
  | .signed p tx sig =>
    { s with last := tx }.ask (.sending p tx (base58 sig)) "send" ("[" ++ quote (base64 tx) ++ ",{\"encoding\":\"base64\",\"preflightCommitment\":\"confirmed\"}]")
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
  | .cancelled => match s.screen with | .typing => backToSend s | .typingAmount p => s.go (.amount p) | _ => s
  | .reply seq ok t => if seq == s.seq then answer s ok t else s
  | .work => advance s

def busy (s : State) : Bool :=
  match s.screen with
  | .opening _ | .finding .. | .checking .. | .signing .. | .signed .. => true
  | .replay _ _ job => job.working
  | .recovery r => r.working
  | .vaultTestRun v playing => playing && v.result.isEmpty
  | .program _ m playing => playing && m.running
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
  | .replay _ _ job => job.steps
  | _ => 0

/-- The functions of this program that make a payment, in the order they run. -/
def trace (s : State) : String :=
  match s.screen with
  | .vaultTestRun v _ =>
    if v.result == "Unexpected bump" then "No match at 255 or 254\n\n\n\n\n\nTest failed" else
    let done := !v.result.isEmpty
    let first := if done && v.search.bump == 255 then "255   off curve" else if v.search.bump == 255 then "255   checking..." else "255   on curve       skipped"
    let second := if v.search.bump == 255 then "" else if done then "254   off curve      accepted" else "254   checking..."
    let address := if done then twoLines v.result else "\n"
    let status := if !done then "Deriving address" else if v.matched then "32 / 32 bytes match"
      else if v.changed then "Different address" else "Test failed"
    first ++ "\n" ++ second ++ "\n\n" ++ address ++ "\n\n" ++ status
  | .replay _ _ job => job.lines
  | .program v m _ => m.view ++ (if v then "Vault " ++ sol m.inside ++ "   Dave " ++ sol m.outside else Svm.dec m.counted)
  | _ => "Wallet.approve\nSha512.hash\nSigning.Chain.step  " ++ decimal (chainDone s)
    ++ "/64\nSigning.Encoding.step\nSha512.hash\nSigning.mulAdd\nSigning.reduce\nChecked by the badge"

def traceAt (s : State) : UInt32 :=
  match s.screen with
  | .signing _ _ job => Signing.Job.line job
  | .signed .. => 7
  | .sending .. | .waiting .. => 8
  | .replay _ _ (.hash _) => 3
  | .replay _ _ (.done ..) => 7
  | .replay .. => 5
  | .home i | .history i | .programs i => i.toUInt32
  | .vaultTestRun v _ => if !v.result.isEmpty then 6 else if v.search.bump == 255 then 0 else 1
  | .program _ m _ => m.past.size.toUInt32
  | _ => 0

/-- 0 plain, 1 the opening, 2 the menu, 3 the trace, 5 a list, 6 a program. -/
def layout (s : State) : UInt32 :=
  match s.screen with
  | .opening _ => 1
  | .home _ => 2
  | .programs _ => 8
  | .benchmark _ t => if t.isEmpty then 9 else 10
  | .history _ => 5
  | .recovery .. => 7
  | .program .. | .vaultTestRun .. => 6
  | .replay .. | .hashing _ | .signing .. | .signed .. | .sending .. | .waiting .. => 3
  | _ => 0

/-- The lights: 100 runs one dim light slowly round, 101 all green, 102 all red, 103 off. -/
def lights (s : State) : UInt32 :=
  match s.screen with
  | .opening _ | .signing .. | .hashing _ | .finding .. | .asking .. | .checking .. | .signed .. | .sending .. | .waiting .. => 100
  | .vaultTestRun v playing =>
    if v.matched then 101 else if v.result.isEmpty && playing then 100 else 103
  | .recovery r => if r.working then 100 else if r.failed then 102 else if r.done == r.missing then 101 else 103
  | .sent .. => 101
  | .program _ m playing => if m.stopped == some 0 then 101 else if m.running && playing then 100 else 103
  | .failed _ => 102
  | _ => 103

def payee (p : Pay) : String :=
  if p.name.isEmpty then textOf (Fast.slice p.toText.toUTF8 0 16) ++ "..." else p.name

def title (s : State) : String :=
  match s.screen with
  | .opening _ => "Lean wallet"
  | .home _ => if !s.note.isEmpty then "Balance unavailable" else
    match s.balance with | some b => sol b ++ " SOL" | none => "Checking balance"
  | .receive => "Top up this badge"
  | .history _ => "History"
  | .programs _ => "Lean 4"
  | .benchmark wifi _ => if wifi then "Live Block" else "Block Replay"
  | .link _ => "Solana shreds"
  | .recovery _ => "Solana Shred Recovery"
  | .vaultTestRun .. => "Vault address"
  | .program v m _ =>
    let name := if v then "Vault" else "Counter"
    if m.running then name ++ "  " ++ decimal m.count else if m.stopped == some 0 then name ++ ": success" else name ++ " said no"
  | .replay _ _ (.done _ _ ok) => if ok then "Signature is real" else "Signature is wrong"
  | .replay .. => "Lean is checking"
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
  | .home _ => (if s.sourceMode == 1 then "Block Replay" else "Live Block") ++ "\nSend SOL\nHistory\nPrograms\nReceive"
  | .receive => twoLines (myText s)
  | .history _ => if s.sent.isEmpty then "Nothing sent yet" else Id.run do
      let mut t := ""
      for e in s.sent do
        t := t ++ e.amount ++ "\n"
      return t
  | .programs _ => "Counter\nVault\nVault Address\nShred Recovery" ++ (if s.sourceMode == 2 then "\nBlock Replay" else "")
  | .benchmark wifi t => if !t.isEmpty then t else if wifi then "Solana mainnet   /   Wi-Fi\nWaiting for a new block" else "Slot 488744004   /   Recorded\nReading block"
  | .link why => if !why.isEmpty then why else "Loading mainnet shreds\nHolding back 4 for comparison"
  | .recovery r =>
    let line := (if r.recorded then "Replay   /   Slot " else "Mainnet   /   Slot ") ++ decimal r.slot ++ "   /   Set " ++ decimal r.group ++ "\n"
    let count := decimal r.missing
    if r.failed then line ++ "Byte mismatch\nRecovery stopped"
    else if r.working then line ++ "Lean is rebuilding " ++ decimal (r.done + 1) ++ " of " ++ count ++ "\n" ++ decimal r.used ++ " / 32 inputs combined"
    else line ++ count ++ " withheld shreds rebuilt\n" ++ decimal (r.done * r.width) ++ (if r.recorded then " bytes match the recording" else " bytes match the feed")
  | .vaultTestRun v _ => if v.changed then "Seed: Vault   /   changed one letter" else "Seed: vault   /   lean-svm reference"
  | .program v m _ =>
    match m.stopped with
    | some 0 => decimal m.units ++ " compute units"
    | some why => if why == 0x600000000 then "Not enough inside" else if why == 0x1800000000 then "The number got too big" else "Error " ++ Svm.dec (why >>> 32)
    | none => if m.fault.isEmpty then Svm.doing v m.pc else m.fault
  | .replay e .. => e.amount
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
  | .home 0 => if s.sourceMode == 1 then "SELECT rebuild a recorded block" else "SELECT rebuild a live Solana block"
  | .home _ => if !s.note.isEmpty then s.note else "SELECT open   RIGHT refresh   CANCEL exit"
  | .history _ => if s.sent.isEmpty then "CANCEL back" else "SELECT check it   CANCEL back"
  | .programs 3 => if s.sourceMode == 1 then "SELECT replay one shred set" else "SELECT recover one live shred set"
  | .programs 4 => "SELECT rebuild a recorded block"
  | .programs _ => "SELECT run it   CANCEL back"
  | .benchmark wifi t => if t.isEmpty then "CANCEL stop" else if wifi then "SELECT fresh block   CANCEL back" else "SELECT repeat   CANCEL back"
  | .link why => if why.isEmpty then "CANCEL stop" else "SELECT retry   CANCEL back"
  | .recovery r => if r.working then "CANCEL stop" else if r.recorded then "SELECT replay   CANCEL back" else "SELECT fresh set   CANCEL back"
  | .vaultTestRun v playing =>
    if !v.result.isEmpty then "SELECT retry   RIGHT v/V   CANCEL back"
    else if playing then "SELECT pause   CANCEL back" else "SELECT resume   CANCEL back"
  | .program _ m playing =>
    if !m.running then "SELECT run it again   CANCEL back"
    else if playing then "SELECT pause   CANCEL back" else "SELECT next line   RIGHT play   CANCEL back"
  | .replay _ _ job => if job.working then "CANCEL back" else "SELECT see it on Solana   CANCEL back"
  | .receive => "CANCEL back"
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

@[export lean_badge_start] def startC (seed saved : ByteArray) (mode : UInt32) : State := { start seed saved with sourceMode := mode }
@[export lean_badge_press] def pressC (s : State) (key : UInt32) : State := step s (.key key)
@[export lean_badge_typed] def typedC (s : State) (t : ByteArray) : State := step s (.typed t)
@[export lean_badge_cancelled] def cancelledC (s : State) : State := step s .cancelled
@[export lean_badge_reply] def replyC (s : State) (seq ok : UInt32) (t : ByteArray) : State :=
  step s (.reply seq.toNat (ok != 0) t)
-- The host bounds each packet and validates the slot, set, indices and shape
-- before handing the 32 data and four distinct parity rows to this screen.
@[export lean_badge_sample] def sampleC (s : State) (rows : Array ByteArray) (points : ByteArray)
    (slot group width recorded : UInt32) : State :=
  match s.screen with
  | .link _ =>
    if rows.size != 36 || points.size != 36 || (width != 987 && width != 923) || slot == 0 ||
       slot >= 2147483648 || group >= 32768 then s.go (.link "Invalid group")
    else s.go (.recovery {missing := 4, working := true, rows, points, recorded := recorded != 0, width := width.toNat, slot := slot.toNat, group := group.toNat})
  | _ => s

@[export lean_badge_work] def workC (s : State) : State := step s .work
@[export lean_badge_busy] def busyC (s : State) : Bool := busy s
@[export lean_badge_is_home] def homeC (s : State) : Bool := match s.screen with | .home _ | .opening _ => true | _ => false
@[export lean_badge_slow] def slowC (s : State) : Bool := match s.screen with | .replay .. | .program .. | .vaultTestRun .. => true | _ => false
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
@[export lean_badge_steps] def stepsC (s : State) : UInt32 :=
  match s.screen with
  | .recovery r => (r.missing * 256 + r.done).toUInt32
  | _ => (chainDone s).toUInt32
@[export lean_badge_trace] def traceC (s : State) : String := trace s
@[export lean_badge_trace_at] def traceAtC (s : State) : UInt32 := traceAt s
@[export lean_badge_qr] def qrC (s : State) : String := qr s

end Badge
