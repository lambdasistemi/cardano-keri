#!/usr/bin/env node
// The nested-weight threshold vectors, one fixture for both sides of the wire: a threshold as its Plutus data bytes, the
// number of keys, and the verdict: which signer positions satisfy it, whether it is well formed over that many keys, and
// whether it is a valid declaration of next commitments. A flat weight is `Constr 0 [num, den]`, as it always was; a group
// is `Constr 1 [outer, [members]]`; a weighted threshold is `Constr 1 [[clause]]`. The Aiken tests are generated from it.
//
//   node scripts/nested-weight-vectors.mjs            # write the fixture and the tests
//   node scripts/nested-weight-vectors.mjs --check    # exit 1 when either drifts
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fixtureTarget = join(root, 'offchain/test/keri-fixtures/fixtures/nested_weight_vectors.json');
const testTarget = join(root, 'onchain/lib/cardano_keri/checkpoint/nested_weight_vectors_tests.ak');

// the plutus data bytes, with indefinite lists as the on-chain serialiser writes them
const int = (n) => { if (n < 0 || n > 255) throw new Error('out of range'); return n < 24 ? [n] : [0x18, n]; };
const constr = (i, fields) => [0xd8, 0x79 + i, 0x9f, ...fields.flat(), 0xff];
const list = (items) => [0x9f, ...items.flat(), 0xff];
const frac = (n, d) => constr(0, [int(n), int(d)]);
const key = (n, d) => frac(n, d);
const group = (outer, members) => constr(1, [frac(...outer), list(members.map((m) => frac(...m)))]);
const weighted = (clauses) => constr(1, [list(clauses.map(list))]);
const numeric = (m) => constr(0, [int(m)]);
const hex = (bytes) => Buffer.from(bytes).toString('hex');

const half = [1, 2];
const one = [1, 1];
const groupFirst = weighted([[group(half, [half, half]), key(1, 2)]]);
const keyFirst = weighted([[key(1, 2), group(half, [half, half])]]);
const twoClauses = weighted([[key(1, 1)], [group(one, [half, half])]]);
const rows = [
  // flat bytes
  { id: 'FLAT-1', kind: 'evaluate', threshold: weighted([[key(1, 2), key(1, 2)]]), keys: 2, signers: [0, 1], expected: true, note: 'a flat weight keeps its constructor and fields' },
  { id: 'FLAT-2', kind: 'evaluate', threshold: weighted([[key(1, 2), key(1, 2)]]), keys: 2, signers: [0], expected: false, note: 'half is not enough' },
  { id: 'FLAT-3', kind: 'evaluate', threshold: numeric(2), keys: 3, signers: [0, 2], expected: true, note: 'a numeric threshold is unchanged' },
  // a group then a key
  { id: 'NEST-1', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [0, 1, 2], expected: true, note: 'the whole group and the key' },
  { id: 'NEST-2', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [0, 2], expected: false, note: 'the group without its second member: only the key counts' },
  { id: 'NEST-3', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [2], expected: false, note: 'the key alone' },
  { id: 'NEST-4', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [0, 1], expected: false, note: 'the group alone' },
  { id: 'NEST-5', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [1, 2], expected: false, note: 'the second member and the key' },
  // a key then a group
  { id: 'NEST-6', kind: 'evaluate', threshold: keyFirst, keys: 3, signers: [0, 1, 2], expected: true, note: 'the key and the whole group' },
  { id: 'NEST-7', kind: 'evaluate', threshold: keyFirst, keys: 3, signers: [0, 1], expected: false, note: 'the key and one member' },
  { id: 'NEST-8', kind: 'evaluate', threshold: keyFirst, keys: 3, signers: [1, 2], expected: false, note: 'the group alone' },
  // clauses
  { id: 'NEST-9', kind: 'evaluate', threshold: twoClauses, keys: 3, signers: [0, 1, 2], expected: true, note: 'a key clause and a group clause, all signed' },
  { id: 'NEST-10', kind: 'evaluate', threshold: twoClauses, keys: 3, signers: [0, 1], expected: false, note: 'the group clause lacks a member' },
  { id: 'NEST-11', kind: 'evaluate', threshold: groupFirst, keys: 2, signers: [0, 1], expected: false, note: 'the width of a group counts its members, so two keys are too few' },
  { id: 'NEST-12', kind: 'evaluate', threshold: groupFirst, keys: 3, signers: [0, 3, 4], expected: false, note: 'positions out of range count for nothing' },
  // well formed
  { id: 'WF-1', kind: 'well_formed', threshold: groupFirst, keys: 3, expected: 'Valid', note: 'the nested example over three keys' },
  { id: 'WF-2', kind: 'well_formed', threshold: groupFirst, keys: 2, expected: 'PartitionMismatch', note: 'the group consumes its members positions' },
  { id: 'WF-3', kind: 'well_formed', threshold: weighted([[group(one, [half, [1, 4]])]]), keys: 2, expected: 'UnsatisfiableClause', note: 'members that cannot reach one' },
  { id: 'WF-4', kind: 'well_formed', threshold: weighted([[group([1, 4], [half, half]), key(1, 2)]]), keys: 3, expected: 'UnsatisfiableClause', note: 'outer weights that cannot reach one' },
  { id: 'WF-5', kind: 'well_formed', threshold: weighted([[group(half, []), key(1, 1)]]), keys: 1, expected: 'EmptyClause', note: 'a group with no member' },
  { id: 'WF-6', kind: 'well_formed', threshold: weighted([[group(one, [[3, 2], half])]]), keys: 2, expected: 'OverUnityWeight', note: 'a member over one' },
  { id: 'WF-7', kind: 'well_formed', threshold: weighted([[group(one, [[1, 0], half])]]), keys: 2, expected: 'NonPositiveDen', note: 'a member with a zero denominator' },
  // declarations of next commitments
  { id: 'DECL-1', kind: 'declaration', threshold: groupFirst, keys: 3, expected: 'Valid', note: 'a group may be declared' },
  { id: 'DECL-2', kind: 'declaration', threshold: groupFirst, keys: 2, expected: 'DeclarationWidth', note: 'wider than the commitments' },
  { id: 'DECL-3', kind: 'declaration', threshold: weighted([[group(one, [half, [1, 4]])]]), keys: 2, expected: 'UnsatisfiableClause', note: 'members that cannot reach one' },
];
const encoded = rows.map((r) => ({
  id: r.id, kind: r.kind, keys: r.keys, ...(r.kind === 'evaluate' ? { signers: r.signers } : {}), expected: r.expected,
  threshold_hex: hex(r.threshold), note: r.note,
}));
const fixture = JSON.stringify({
  note: 'nested-weight thresholds as plutus data, with the signer sets that satisfy them and their well-formedness; flat weights keep their bytes',
  rows: encoded,
}, null, 2) + '\n';

const name = (id) => 'vector_' + id.toLowerCase().replace(/[^a-z0-9]+/g, '_');
const bool = (b) => (b ? 'True' : 'False');
const header = [
  '//// The nested-weight vectors of `nested_weight_vectors.json`, each threshold read from its plutus data bytes and judged:',
  '//// which signers satisfy it, whether it is well formed over that many keys, whether it is a valid declaration of next',
  '//// commitments. Generated by scripts/nested-weight-vectors.mjs: do not edit.',
  '',
  'use aiken/cbor',
  'use aiken/primitive/bytearray',
  'use cardano_keri/checkpoint/threshold.{',
  '  DeclarationWidth, EmptyClause, Invalid, NonPositiveDen, OverUnityWeight,',
  '  PartitionMismatch, Threshold, UnsatisfiableClause, Valid, Verdict, evaluate,',
  '  next_declaration_well_formed, well_formed,',
  '}',
  '',
  'fn threshold_of(bytes: ByteArray) -> Threshold {',
  '  expect Some(data) = cbor.deserialise(bytes)',
  '  expect threshold: Threshold = data',
  '  threshold',
  '}',
  '',
  'const zeros31: ByteArray =',
  '  #"00000000000000000000000000000000000000000000000000000000000000"',
  '',
  'fn keys(n: Int) -> List<ByteArray> {',
  '  if n <= 0 {',
  '    []',
  '  } else {',
  '    [bytearray.push(zeros31, n), ..keys(n - 1)]',
  '  }',
  '}',
  '',
  'fn evaluates(bytes: ByteArray, n: Int, signers: List<Int>, want: Bool) -> Bool {',
  '  evaluate(threshold_of(bytes), n, signers) == want',
  '}',
  '',
  'fn well_formed_is(bytes: ByteArray, n: Int, want: Verdict) -> Bool {',
  '  well_formed(keys(n), threshold_of(bytes)) == want',
  '}',
  '',
  'fn declaration_is(bytes: ByteArray, n: Int, want: Verdict) -> Bool {',
  '  next_declaration_well_formed(keys(n), threshold_of(bytes)) == want',
  '}',
  '',
].join('\n');
const verdict = (e) => (e === 'Valid' ? 'Valid' : `Invalid(${e})`);
const tests = encoded.map((r) => {
  const n = name(r.id);
  const one = `const ${n}_bytes: ByteArray = #"${r.threshold_hex}"`;
  const bytes = (one.length <= 80 ? one : `const ${n}_bytes: ByteArray =\n  #"${r.threshold_hex}"`) + '\n';
  const call = r.kind === 'evaluate'
    ? `evaluates(${n}_bytes, ${r.keys}, [${r.signers.join(', ')}], ${bool(r.expected)})`
    : r.kind === 'well_formed'
      ? `well_formed_is(${n}_bytes, ${r.keys}, ${verdict(r.expected)})`
      : `declaration_is(${n}_bytes, ${r.keys}, ${verdict(r.expected)})`;
  return bytes + `\ntest ${n}() {\n  ${call}\n}\n`;
});
const text = header + '\n' + tests.join('\n') + `// ${rows.length} named cases\n`;
if (process.argv.includes('--check')) {
  if (readFileSync(fixtureTarget, 'utf8') !== fixture || readFileSync(testTarget, 'utf8') !== text) {
    console.error('the nested-weight vectors drift from their generator');
    process.exit(1);
  }
  console.log('the nested-weight vectors match their generator (' + rows.length + ' cases)');
} else {
  writeFileSync(fixtureTarget, fixture);
  writeFileSync(testTarget, text);
}
