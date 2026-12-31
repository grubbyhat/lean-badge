import Wallet
/-
A small Solana machine: runs a program's own machine code (sBPF v3), one
instruction at a time, on accounts laid out as Solana lays them out. It knows
the instructions these two programs use and stops at any other.
The programs are Counter and Vault from github.com/aeyakovenko/lean-svm
ce47b2df0689be40bb9950b47df33e02362fba4d (Apache-2.0, LICENSE-lean-svm), written
in Lean and built with that project's compiler.
-/
namespace Svm

-- Unpacked when they are run, not when the app opens.
@[noinline] def counterCode (_ : Unit) : ByteArray := Hex.decode "7912000000000000a5026e0001000000bf130000000000000703000008000000711408000000000015040300ff000000bf14000000000000070400001000000005000500000000007914580000000000070400006728000057040000f8ffffff0f43000000000000bf3400000000000007020000ffffffff15020c0000000000714300000000000015030300ff000000bf43000000000000070300000800000005000400000000007943500000000000070300006728000057030000f8ffffff0f4300000000000007020000ffffffffbf340000000000000500f3ff00000000794200000000000071130a000000000015034e0000000000bf4300000000000007030000080000000f2300000000000079153000000000007936000000000000b7070000010000001d65010000000000b7070000000000005d65110000000000791538000000000079360800000000001d65020000000000b70700000000000005000c0000000000791540000000000079361000000000001d65020000000000b707000000000000050007000000000079154800000000007933180000000000b7000000010000001d35010000000000b700000000000000bf03000000000000bf37000000000000150730000000000079135800000000005503310008000000350203000100000018010000000000000000000003000000050028000000000071430800000000001503230000000000150318000100000015030c00020000001503030003000000180100000000000000000000030000000500200000000000711309000000000015030300000000007a01600000000000b70000000000000095000000000000001800000000000000000000000800000095000000000000003502030009000000180100000000000000000000030000000500140000000000794209000000000079136000000000000f320000000000002d230700000000007b21600000000000b70000000000000095000000000000007912600000000000bf230000000000000703000001000000bd320300000000001800000000000000000000001800000095000000000000007b31600000000000b70000000000000095000000000000007a01600000000000b7000000000000009500000000000000bf1000000000000095000000000000001800000000000000000000001200000095000000000000001800000000000000000000000400000095000000000000001800000000000000000000000b0000009500000000000000"
@[noinline] def vaultCode (_ : Unit) : ByteArray := Hex.decode "7912000000000000a502b00003000000bf130000000000000703000008000000711408000000000015040300ff000000bf14000000000000070400001000000005000500000000007914580000000000070400006728000057040000f8ffffff0f43000000000000bf34000000000000714300000000000015030300ff000000bf43000000000000070300000800000005000400000000007943500000000000070300006728000057030000f8ffffff0f43000000000000713500000000000015050300ff000000bf35000000000000070500000800000005000400000000007935500000000000070500006728000057050000f8ffffff0f3500000000000007020000fdffffff15020c0000000000715600000000000015060300ff000000bf56000000000000070600000800000005000400000000007956500000000000070600006728000057060000f8ffffff0f5600000000000007020000ffffffffbf650000000000000500f3ff000000007952000000000000711609000000000015067e00000000007146020000000000150679000000000071360200000000005506030000000000180100000000000000000000040000000500720000000000bf5600000000000007060000080000000f2600000000000079472800000000007968000000000000b7090000010000001d87010000000000b7090000000000005d87110000000000794730000000000079680800000000001d87020000000000b70900000000000005000c0000000000794738000000000079681000000000001d87020000000000b709000000000000050007000000000079474000000000007966180000000000b7000000010000001d67010000000000b700000000000000bf06000000000000bf69000000000000550903000000000018010000000000000000000012000000050054000000000079460800000000007937080000000000b7080000010000001d76010000000000b7080000000000005d76110000000000794610000000000079371000000000001d76020000000000b70800000000000005000c0000000000794618000000000079371800000000001d76020000000000b708000000000000050007000000000079462000000000007937200000000000b7000000010000001d76010000000000b700000000000000bf06000000000000bf6800000000000055083900000000007946500000000000150603002000000018010000000000000000000004000000050037000000000079465800000000007917100000000000b7080000010000001d76010000000000b7080000000000005d76110000000000794660000000000079171800000000001d76020000000000b70800000000000005000c0000000000794668000000000079172000000000001d76020000000000b708000000000000050007000000000079467000000000007911280000000000b7000000010000001d16010000000000b700000000000000bf01000000000000bf1800000000000055080300000000001801000000000000000000001200000005001c0000000000a502150008000000795108000000000079424800000000002d210f000000000079354800000000001f120000000000000f51000000000000bd150300000000001800000000000000000000001800000095000000000000007b244800000000007b1348000000000018010000080000000000000000000000b70200001b00000085000000bd597520b7000000000000009500000000000000180000000000000000000000060000009500000000000000180000000000000000000000030000009500000000000000180000000000000000000000020000009500000000000000bf1000000000000095000000000000001800000000000000000000000400000095000000000000001800000000000000000000000800000095000000000000001800000000000000000000000b0000009500000000000000"
@[noinline] def vaultText (_ : Unit) : ByteArray := Hex.decode "00000000000000006c65616e2d73766d3a207661756c74207472616e73666572206f6b0000000000"

structure Machine where
  code : ByteArray
  text : ByteArray
  mem : ByteArray
  regs : Array UInt64
  pc : Nat
  count : Nat
  log : String
  /-- What it stopped with; empty while it runs. -/
  stopped : Option UInt64
  fault : String
  /-- The last lines that ran, with what came of them. -/
  past : Array String

def Machine.running (m : Machine) : Bool := m.stopped.isNone && m.fault.isEmpty

def dec (v : UInt64) : String := Id.run do
  let mut t := ""
  let mut v := v
  for _ in [0:20] do
    if v != 0 || t.isEmpty then
      t := "".push (Badge.digit (v % 10).toNat) ++ t
      v := v / 10
  return t

def signed (v : UInt64) : String := if v >>> 63 == 1 then "-" ++ dec (0 - v) else dec v

/-- A small number as it is, a big one (a piece of an address) as hex. -/
def value (v : UInt64) : String := Id.run do
  if v < 1000000000000 then return dec v
  let mut t := "0x"
  for i in [0:16] do
    t := t.push (Badge.digit ((v >>> (60 - 4 * i).toUInt64) &&& 15).toNat)
  return t

structure Insn where
  op : UInt64
  d : Nat
  s : Nat
  off : UInt64
  imm : UInt64

def fetch (code : ByteArray) (pc : Nat) : Insn :=
  let w := Fast.le64 code (8 * pc)
  let off := (w >>> 16) &&& 0xffff
  let imm := w >>> 32
  ⟨w &&& 255, ((w >>> 8) &&& 15).toNat, ((w >>> 12) &&& 15).toNat,
    if off >>> 15 == 1 then off ||| 0xffffffffffff0000 else off,
    if imm >>> 31 == 1 then imm ||| 0xffffffff00000000 else imm⟩

def Insn.isJump (i : Insn) : Bool :=
  i.op == 0x15 || i.op == 0x1d || i.op == 0x55 || i.op == 0x5d || i.op == 0x2d || i.op == 0xa5 || i.op == 0x35 || i.op == 0xbd

/-- The number a jump leads to; past the end when it makes no sense. -/
def Insn.target (i : Insn) (pc : Nat) : Nat :=
  let t := pc.toUInt64 + 1 + i.off
  if t < 100000 then t.toNat else 100000

/-- One line of the program, as a disassembler writes it. -/
def line (code : ByteArray) (pc : Nat) : String :=
  let i := fetch code pc
  let d := "r" ++ Badge.decimal i.d
  let s := "r" ++ Badge.decimal i.s
  let at_ (r : String) := "[" ++ r ++ "+" ++ dec i.off ++ "]"
  let to := " -> " ++ Badge.decimal (i.target pc)
  if i.op == 0x79 then "ldxdw " ++ d ++ ", " ++ at_ s
  else if i.op == 0x71 then "ldxb " ++ d ++ ", " ++ at_ s
  else if i.op == 0x7b then "stxdw " ++ at_ d ++ ", " ++ s
  else if i.op == 0x7a then "stdw " ++ at_ d ++ ", " ++ signed i.imm
  else if i.op == 0x18 then "lddw " ++ d
  else if i.op == 0x95 then "exit"
  else if i.op == 0x85 then "syscall sol_log_"
  else if i.op == 0x05 then "ja" ++ to
  else if i.op == 0x07 then "add64 " ++ d ++ ", " ++ signed i.imm
  else if i.op == 0x0f then "add64 " ++ d ++ ", " ++ s
  else if i.op == 0x1f then "sub64 " ++ d ++ ", " ++ s
  else if i.op == 0x57 then "and64 " ++ d ++ ", " ++ signed i.imm
  else if i.op == 0xb7 then "mov64 " ++ d ++ ", " ++ signed i.imm
  else if i.op == 0xbf then "mov64 " ++ d ++ ", " ++ s
  else if i.op == 0x15 then "jeq " ++ d ++ ", " ++ signed i.imm ++ to
  else if i.op == 0x1d then "jeq " ++ d ++ ", " ++ s ++ to
  else if i.op == 0x55 then "jne " ++ d ++ ", " ++ signed i.imm ++ to
  else if i.op == 0x5d then "jne " ++ d ++ ", " ++ s ++ to
  else if i.op == 0x2d then "jgt " ++ d ++ ", " ++ s ++ to
  else if i.op == 0x35 then "jge " ++ d ++ ", " ++ signed i.imm ++ to
  else if i.op == 0xa5 then "jlt " ++ d ++ ", " ++ signed i.imm ++ to
  else if i.op == 0xbd then "jle " ++ d ++ ", " ++ s ++ to
  else "?"

def Machine.reg (m : Machine) (i : Nat) : UInt64 := if h : i < m.regs.size then m.regs[i] else 0

/-- Where `n` bytes at an address are: in the program's text (true) or its input, if they are in either. -/
def Machine.place (m : Machine) (a : UInt64) (n : Nat) : Option (Bool × Nat) :=
  let o := a &&& 0xffffffff
  if o > 1000000 then none
  else if a >>> 32 == 4 then (if o.toNat + n ≤ m.mem.size then some (false, o.toNat) else none)
  else if a >>> 32 == 0 then (if o.toNat + n ≤ m.text.size then some (true, o.toNat) else none)
  else none

def store (b : ByteArray) (o : Nat) (v : UInt64) : ByteArray := Id.run do
  let mut b := b
  for i in [0:8] do
    b := b.set! (o + i) (v >>> (8 * i).toUInt64).toUInt8
  return b

/-- Moves on, keeping the line that ran and what came of it. -/
def Machine.ran (m : Machine) (pc : Nat) (what : String) : Machine :=
  let l := line m.code m.pc ++ (if what.isEmpty then "" else "  " ++ what)
  let past := if h : 2 < m.past.size then #[m.past[1], m.past[2], l] else m.past.push l
  { m with pc, count := m.count + 1, past }

def Machine.stop (m : Machine) (why : String) : Machine := { m with fault := why }

def Machine.put (m : Machine) (d : Nat) (v : UInt64) (size : Nat) : Machine :=
  if d < 10 then { m.ran (m.pc + size) (value v) with regs := m.regs.setIfInBounds d v } else m.stop "It wrote to r10"

/-- One instruction. -/
def Machine.step (m : Machine) : Machine :=
  if !m.running then m
  else if 8 * m.pc + 8 > m.code.size then m.stop "It ran off the end"
  else
    let i := fetch m.code m.pc
    let d := m.reg i.d
    let s := m.reg i.s
    if i.op == 0x79 || i.op == 0x71 then
      let n := if i.op == 0x79 then 8 else 1
      match m.place (s + i.off) n with
      | none => m.stop "It read outside its memory"
      | some (text, o) =>
        let b := if text then m.text else m.mem
        m.put i.d (if n == 8 then Fast.le64 b o else Fast.byte b o) 1
    else if i.op == 0x7b || i.op == 0x7a then
      match m.place (d + i.off) 8 with
      | some (false, o) =>
        let v := if i.op == 0x7b then s else i.imm
        { m.ran (m.pc + 1) (value v) with mem := store m.mem o v }
      | _ => m.stop "It wrote outside its memory"
    else if i.op == 0x18 then
      m.put i.d ((i.imm &&& 0xffffffff) ||| (Fast.le64 m.code (8 * m.pc + 8) &&& 0xffffffff00000000)) 2
    else if i.op == 0x07 then m.put i.d (d + i.imm) 1
    else if i.op == 0x0f then m.put i.d (d + s) 1
    else if i.op == 0x1f then m.put i.d (d - s) 1
    else if i.op == 0x57 then m.put i.d (d &&& i.imm) 1
    else if i.op == 0xb7 then m.put i.d i.imm 1
    else if i.op == 0xbf then m.put i.d s 1
    else if i.op == 0x05 then m.ran (i.target m.pc) ""
    else if i.isJump then
      let yes := if i.op == 0x15 then d == i.imm else if i.op == 0x1d then d == s
        else if i.op == 0x55 then d != i.imm else if i.op == 0x5d then d != s
        else if i.op == 0x2d then d > s else if i.op == 0x35 then d >= i.imm
        else if i.op == 0xa5 then d < i.imm else d <= s
      if yes then m.ran (i.target m.pc) "yes" else m.ran (m.pc + 1) "no"
    else if i.op == 0x95 then { m.ran m.pc "" with stopped := some (m.reg 0) }
    else if i.op == 0x85 && i.imm == 0x207559bd then
      let n := m.reg 2
      if n > 1000 then m.stop "It read outside its memory"
      else match m.place (m.reg 1) n.toNat with
        | none => m.stop "It read outside its memory"
        | some (text, o) =>
          let said := Wallet.textOf (Fast.slice (if text then m.text else m.mem) o (o + n.toNat))
          { m.ran (m.pc + 1) "" with log := said, regs := m.regs.setIfInBounds 0 0 }
    else m.stop "An instruction it doesn't know"

/-! Accounts, as Solana hands them to a program. -/

def twice (b : ByteArray) : ByteArray := b ++ b

/-- The 10,240 empty bytes Solana leaves after every account, for it to grow into. -/
def room : ByteArray :=
  let a := twice (twice (twice (twice (twice (twice Wallet.zero32)))))
  twice (twice a) ++ a

def account (signer : Bool) (key owner : ByteArray) (lamports : UInt64) (data : ByteArray) : ByteArray :=
  Fast.push64 (Fast.push64 (Hex.decode (if signer then "ff01010000000000" else "ff00010000000000") ++ key ++ owner) lamports)
    data.size.toUInt64 ++ data ++ room ++ Fast.slice Wallet.zero32 0 8

def empty : ByteArray := ByteArray.emptyWithCapacity 0
def number (v : UInt64) : ByteArray := Fast.push64 empty v

/-- This program's own address: any will do, as long as the accounts agree. -/
def self : ByteArray := Wallet.tokenizer

def boot (code text accounts : ByteArray) (n : UInt64) (order : ByteArray) : Machine :=
  { code, text, mem := number n ++ accounts ++ number order.size.toUInt64 ++ order ++ self,
    regs := #[0, 0x400000000, 0, 0, 0, 0, 0, 0, 0, 0, 0], pc := 0, count := 0, log := "", stopped := none, fault := "", past := #[] }

def counter (now : UInt64) : Machine :=
  boot (counterCode ()) empty (account false Wallet.root self 1000000 (number now)) 1 (Hex.decode "01")

/-- `owner` is the only one the vault pays out for, and has signed. -/
def vault (owner : ByteArray) (inside outside amount : UInt64) (signer : Bool := true) : Machine :=
  boot (vaultCode ()) (vaultText ()) (account signer owner Wallet.zero32 0 empty ++ account false Wallet.root self inside owner
    ++ account false Wallet.names Wallet.zero32 outside empty) 3 (number amount)

def Machine.counted (m : Machine) : UInt64 := Fast.le64 m.mem 96
def Machine.inside (m : Machine) : UInt64 := Fast.le64 m.mem 10416
def Machine.outside (m : Machine) : UInt64 := Fast.le64 m.mem 20784

/-- Compute units, as Solana counts them: one an instruction, a hundred for the log. -/
def Machine.units (m : Machine) : Nat := m.count + (if m.log.isEmpty then 0 else 100)

/-- What the program is doing at this line, in words. -/
def doing (isVault : Bool) (pc : Nat) : String :=
  if isVault then
    if pc < 47 then "Find the accounts" else if pc < 49 then "Did the owner sign?"
    else if pc < 56 then "Can both balances change?" else if pc < 86 then "Does the vault belong to this program?"
    else if pc < 110 then "Are they two different accounts?" else if pc < 142 then "Is this the vault's owner?"
    else if pc < 146 then "Is there enough inside?" else if pc < 153 then "Work out the new balances"
    else if pc < 155 then "Write the new balances" else if pc < 161 then "Say it's done" else "The program says no"
  else
    if pc < 29 then "Find the counter" else if pc < 31 then "Can the counter change?"
    else if pc < 58 then "Does it belong to this program?" else if pc < 60 then "Is it the right size?"
    else if pc < 72 then "What was asked for?" else if pc < 91 then "The program says no"
    else if pc < 98 then "Add one" else if pc < 101 then "Write it back" else "The program says no"

/-- Six lines: up to three that ran, the one about to run, and the two below it. -/
def Machine.view (m : Machine) : String := Id.run do
  let mut t := ""
  for l in m.past do
    t := t ++ l ++ "\n"
  let mut rows := m.past.size
  let mut pc := m.pc
  for _ in [0:3] do
    if m.running && 8 * pc < m.code.size then
      t := t ++ line m.code pc
      pc := pc + (if (fetch m.code pc).op == 0x18 then 2 else 1)
    t := t ++ "\n"
    rows := rows + 1
  for _ in [rows:6] do
    t := t ++ "\n"
  return t

end Svm
