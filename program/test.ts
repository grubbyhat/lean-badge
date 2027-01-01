// Runs the program on LiteSVM, a whole Solana machine in one process.
import { LiteSVM } from 'litesvm';
import * as L from 'litesvm';
import { Keypair, PublicKey, SystemProgram, Transaction, TransactionInstruction } from '@solana/web3.js';
const id = Keypair.generate().publicKey, other = Keypair.generate().publicKey;
let failed = 0;
const svm = new LiteSVM();
svm.addProgramFromFile(id, process.argv[2]);
svm.addProgramFromFile(other, process.argv[2]);
function run(name: string, o: any, want: string) {
  const payer = Keypair.generate(), to = o.self ? payer : Keypair.generate(), fees = Keypair.generate();
  svm.airdrop(fees.publicKey, 10_000_000_000n); svm.airdrop(payer.publicKey, 5_000_000_000n); svm.airdrop(to.publicKey, 1_000_000_000n);
  const data = Buffer.alloc(o.len ?? 8); if (data.length >= 8) data.writeBigUInt64LE(o.amount ?? 10_000_000n);
  const ix = new TransactionInstruction({ programId: id, data, keys: [
    { pubkey: payer.publicKey, isSigner: !o.unsigned, isWritable: true }, { pubkey: to.publicKey, isSigner: false, isWritable: true },
    { pubkey: o.system ?? SystemProgram.programId, isSigner: false, isWritable: false }] });
  const tx = new Transaction().add(ix); tx.recentBlockhash = svm.latestBlockhash(); tx.feePayer = fees.publicKey;
  tx.sign(...(o.unsigned ? [fees] : [fees, payer]));
  const a = svm.getBalance(payer.publicKey), b = svm.getBalance(to.publicKey);
  const r: any = svm.sendTransaction(tx);
  const m = r.meta ? r.meta() : r, moved = [a! - svm.getBalance(payer.publicKey)!, svm.getBalance(to.publicKey)! - b!].join();
  const ok = (r.err ? 'no' : 'yes') + ' ' + moved;
  console.log(ok === want ? 'ok   ' : 'WRONG', name, ok, 'units', String(m.computeUnitsConsumed()), r.err ? String(r.err()) : '');
  if (o.logs) console.log(m.logs().join('\n'));
  if (ok !== want) failed = 1;
}
run('pays', { logs: 1 }, 'yes 10000000,10000000');
run('pays all', { amount: 5_000_000_000n }, 'yes 5000000000,5000000000');
run('too much', { amount: 5_000_000_001n }, 'no 0,0');
run('not signed', { unsigned: 1 }, 'no 0,0');
run('another program in place of the system', { system: other }, 'no 0,0');
run('short order', { len: 7 }, 'no 0,0');
run('long order', { len: 9 }, 'no 0,0');
process.exit(failed);
