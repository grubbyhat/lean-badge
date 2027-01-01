# What Live Block proves

[Reconstruction.whole_block](Block.lean) states byte-for-byte equality between
the output of the Lean recovery and assembly routines and the ordered payload
from the original data shreds. It covers every input satisfying `ValidBlock`.
A matching hash is **not** a premise.

## Check it

Use the Lean release pinned in [lean-toolchain](../lean-toolchain) and run
`bash proof/check.sh` at the repository root. The script builds the three app
modules in a fresh directory, checks all four proof files and prints theorem
dependencies. The [build workflow](../.github/workflows/build.yml) runs it
before compiling the app. None of the proof modules go on the badge.

## Scope

* Each of 1 to 40 ordered groups has 32 original 987-byte protected data rows.
  The badge receives data rows 3 through 30 followed by coding rows 0 through 3.
  Those 32 inputs must be a valid encoding of the originals. The four withheld
  rows are always 0, 1, 2 and 31. This theorem is specific to that layout.
* Original headers pass the app's format, length, slot, index, group and terminal
  checks. The announced total equals the sum of original payload lengths and
  fits the app's limit of 1,232,640 bytes.
* The result is the concatenation of the data payloads, excluding signatures,
  headers and padding. The theorem concerns the Lean source with calls sequenced
  as specified by `runBlock`. It assumes the host delivers those inputs in order.
  It does not verify the C host, compiler, hardware, transport, authentication,
  transaction execution or consensus. A passing run on a badge by itself does
  not establish that the relay supplied valid inputs.

## How it works

1. [Algebra](Algebra.lean) specifies the systematic encoder independently with
   byte multiplication and a four-row parity matrix. `vandermonde` checks the
   matrix on the 32 monomials. `linear` checks every pair of bytes for each
   decoder multiplier. `column` checks every contribution from one source
   position. Induction and distribution of XOR sums give `decode` for arbitrary
   columns of 32 bytes, including columns with many nonzero entries.
2. [Bytes](Bytes.lean) proves the actual [Recover.addPiece](../lean/Recover.lean)
   loop updates the correct positions and preserves the row length.
3. [Groups](Groups.lean) proves that 48 calls to [Slot.advance](../lean/Slot.lean)
   recover all four rows and that all 32 rows selected for assembly equal their
   original bytes. This includes partial work carried between badge callbacks.
4. [Block](Block.lean) proves that [Slot.assemble](../lean/Slot.lean) appends
   each declared payload with the correct offsets. Induction on the number of
   groups establishes equality for every prefix, including the full block.

The finite checks use Lean's `native_decide`, so they rely on the Lean compiler
and runtime in addition to the kernel. The dependency report names those
checks. The separate `vandermonde` check connects the published matrix to the
encoding convention. The main theorem uses the matrix directly.

With the original local benchmark capture, `node proof/check-encoding.mjs path/to/slot.bin`
also compares the encoder against all 114,492 parity bytes from slot 488744004.
This optional compatibility test uses the original rows, which are intentionally
absent from the public replay. No capture is needed to check the theorem.
