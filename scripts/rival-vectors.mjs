#!/usr/bin/env node
// Generates the Aiken tests of the conviction predicate:
//   onchain/lib/cardano_keri/checkpoint/rival_vectors.ak
// from three vendored outputs of the Lean model at main (specs/573-conviction/model,
// see PIN.md there): the 17 rows of the rival validity vectors, the rotation
// admission cases (#595 own next threshold, #596 zero signing, #598 witness changes) and
// the rows of weighted thresholds with nested groups (the group-aware rule, A-017: a weighted
// rule is admitted before it is authorized; the four DuplicityExamples theorems about groups
// among them). Each vendored copy is checked against its digest below.
//
//   node scripts/rival-vectors.mjs   # write the module; `aiken fmt` then canonicalizes it
//
// Mapping of the model's decoded values onto Aiken values, written once here:
//   key, aid, witness identity n   -> the 32 bytes of n, big endian (`key_of`);
//                                    aids and witnesses use disjoint ranges
//   previous next-key identity n   -> `next_key_digest(key_of(n))`, the KERI `n`
//                                    entry for that key (`commitment_of`)
//   threshold count r / weighted   -> Unweighted(r) / Weighted([[Weight{num,den}]])
//   event digest (text)            -> its bytes, compared and never derived here
//   a signature or receipt         -> the signer identity, kept only when it is
//                                    verified AND bound to the rival's own event
//                                    (the model's `verifiedSigners`); on chain this
//                                    is the Ed25519 check over the signed bytes
// Rotation admission cases are judged as a rival of a valid first-seen sibling
// (the case's own context): the tip is the case's identifier at epoch one and its
// sequence, carrying the case's predecessor, with the first-seen event's digest.
// Every exported case becomes a row: a nested group is a `Group` weight, and nothing is skipped
// (the generated module asserts the count of its rows against the count of the exports).
// Dropped: the tip's key material (its agreement with the spent datum is a
// separate layer) and `delegated` (every row has it false; the V1 profile
// registers non-delegated identifiers only).
// The expected verdicts are the Lean's, read from the rows; the Aiken code is
// the thing under test.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const input = resolve(root, 'specs/573-conviction/model/checkpoint-rival-validity-vectors.json');
const admissionInput = resolve(root, 'specs/573-conviction/model/rotation-admission.json');
const admissionSha256 = '397a542b4229ae6684bec0fcbfa418bff6269936f37de3160ca14bc184513d61';
const out = resolve(root, 'onchain/lib/cardano_keri/checkpoint/rival_vectors.ak');
const pinnedSha256 = '2f7e5f504119bd8ba7fa2afaf67bff6e34d698ee84c49aa7a374b376e4d150aa';
const groupInput = resolve(root, 'specs/573-conviction/model/threshold-group-rows.json');
const groupSha256 = '6555dc89d6ed678d1f621a9706abc8d6b99da130176efcddc26ae2bbfba9e962';

const raw = readFileSync(input);
if (createHash('sha256').update(raw).digest('hex') !== pinnedSha256) throw new Error('vendored rows differ from the pinned draft');
const rows = JSON.parse(raw.toString('utf8'));
if (!Array.isArray(rows) || rows.length !== 17) throw new Error(`expected 17 rows, found ${rows.length}`);

const admissionRaw = readFileSync(admissionInput);
if (createHash('sha256').update(admissionRaw).digest('hex') !== admissionSha256) throw new Error('vendored admission cases differ from the pinned model');
const admissionDoc = JSON.parse(admissionRaw.toString('utf8'));
const admission = admissionDoc.rotations;
const signingCases = admissionDoc.thresholds;
if (!Array.isArray(signingCases) || signingCases.length !== 4) throw new Error('expected 4 signing cases');
if (!Array.isArray(admission) || admission.length !== 21) throw new Error(`expected 21 admission cases, found ${admission.length}`);

const groupRaw = readFileSync(groupInput);
if (createHash('sha256').update(groupRaw).digest('hex') !== groupSha256) throw new Error('vendored group rows differ from the pinned model');
const groupDoc = JSON.parse(groupRaw.toString('utf8'));
if (!Array.isArray(groupDoc.thresholds) || groupDoc.thresholds.length !== 24) throw new Error('expected 24 group thresholds');
if (!Array.isArray(groupDoc.examples) || groupDoc.examples.length !== 13) throw new Error('expected 13 example conjuncts');
if (!Array.isArray(groupDoc.rotations) || groupDoc.rotations.length !== 34) throw new Error('expected 34 group rotations');

const stable = (v) => JSON.stringify(v, (_, x) => (x && typeof x === 'object' && !Array.isArray(x)
  ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, x[k]])) : x));
const ints = (xs) => `[${xs.join(', ')}]`;
const text = (s) => `"${s}"`;
if (rows.some((r) => /[^A-Za-z0-9 _.\/-]/.test(r.name))) throw new Error('row name spelling');
const ident = (name) => `row_${name.replace(/[^a-z0-9]+/g, '_')}`;

const fraction = (f) => `Fraction { num: ${f.numerator}, den: ${f.denominator} }`;

function weight(w) {
  if (w.key) return `Weight { num: ${w.key.weight.numerator}, den: ${w.key.weight.denominator} }`;
  if (w.group) return `Group { outer: ${fraction(w.group.weight)}, members: [${w.group.members.map(fraction).join(', ')}] }`;
  throw new Error(`weight shape ${stable(w)}`);
}

function threshold(t) {
  if (t.count) return `Unweighted(${t.count.required})`;
  if (t.weighted) {
    const clauses = t.weighted.clauses.map((clause) => `[${clause.map(weight).join(', ')}]`);
    return `Weighted([${clauses.join(', ')}])`;
  }
  throw new Error(`threshold shape ${stable(t)}`);
}

function previous(p) {
  if (p === null) return 'None';
  if (p.delegated) throw new Error('delegated predecessor');
  return `Some(PreviousIds { aid: ${p.aid}, sn: ${p.sn}, next_keys: ${ints(p.nextKeys)}, next_threshold: ${threshold(p.nextThreshold)}, witnesses: ${ints(p.witnesses)} })`;
}

function bound(list, event) {
  return list.filter((s) => s.verified && stable(s.event) === stable(event)).map((s) => s.signer);
}

function rival(r) {
  const e = r.event;
  return `RivalIds { aid: ${e.aid}, sn: ${e.sn}, is_rotation: ${e.kind === 'rotation' ? 'True' : 'False'}, structure_ok: ${r.structureVerified ? 'True' : 'False'}, keys: ${ints(e.keys)}, next_key_count: ${e.nextKeys.length}, threshold: ${threshold(e.threshold)}, next_threshold: ${threshold(e.nextThreshold)}, cuts: ${ints(e.cuts)}, adds: ${ints(e.adds)}, toad: ${e.witnessThreshold}, signers: ${ints(bound(r.signatures, e))}, receipts: ${ints(bound(r.receipts, e))}, event_digest: ${text(e.eventDigest)} }`;
}

// The admission cases as rows of the same shape. A case the generator cannot represent stops it:
// there is no skip list, so a skipped case is a failure of the generator and of the generated count test.
const skipped = [];
const admissionRows = admission.map((c) => ({
  name: `adm ${c.name.toLowerCase()}`,
  input: {
    tip: { aid: c.rotation.event.aid, epoch: 1, sn: c.rotation.event.sn, previous: c.prior, writer: { eventDigest: c.context.accepted.event.eventDigest } },
    rival: c.rotation,
  },
  expectedRotationValid: c.expected,
  expectedConvictionAccepted: c.expected,
}));
// The group rotations carry the tip the model judged them at, and its conviction verdict.
const groupRows = groupDoc.rotations.map((c) => ({
  name: `grp ${c.name.toLowerCase()}`,
  input: {
    tip: { aid: c.tip.aid, epoch: c.tip.epoch, sn: c.tip.sn, previous: c.tip.previous, writer: { eventDigest: c.tip.writer.eventDigest } },
    rival: c.rotation,
  },
  expectedRotationValid: c.expected,
  expectedConvictionAccepted: c.accepted,
}));
for (const row of [...admissionRows, ...groupRows]) { previous(row.input.tip.previous); rival(row.input.rival); }
if (skipped.length !== 0) throw new Error(`skipped cases: ${skipped.join(', ')}`);

const header = `//// GENERATED by scripts/rival-vectors.mjs from the vendored outputs of the
//// Lean model (checkpoint-rival-validity-vectors.json, sha256 ${pinnedSha256}).
//// DO NOT EDIT.
//// \`just check-rival-vectors\` regenerates it and rejects drift.
////
//// One generated test per row and verdict. The model's decoded identities are
//// carried into bytes by \`key_of\` and \`commitment_of\`; the tip's key material
//// and the delegated flag are dropped (see the generator header). The rows are
//// the oracle: expected verdicts come from the model, never from the code
//// under test.
////
//// Model pin: lambdasistemi/cardano-keri main (specs/573-conviction/model/PIN.md).
//// Rotation admission cases (sha256 ${admissionSha256}) are rows named \`adm_*\`; the rows of
//// weighted thresholds with nested groups (sha256 ${groupSha256}) are named \`grp_*\` and \`group_*\`.
//// Every exported case is a row; none is skipped, and a test counts them.

use aiken/builtin
use aiken/collection/list
use cardano_keri/checkpoint/message.{next_key_digest}
use cardano_keri/checkpoint/rival.{
  Previous, Rotation, Tip, admitted, conviction_accepts, fits_next_keys,
  positive_denominators, rotation_valid, satisfied, weights_at_most_one,
}
use cardano_keri/checkpoint/threshold.{
  Fraction, Group, Threshold, Unweighted, Weight, Weighted,
}

/// The 32 bytes of a model identity.
pub fn key_of(n: Int) -> ByteArray {
  builtin.integer_to_bytearray(True, 32, n)
}

/// An aid is named in a range disjoint from the keys and witnesses.
pub fn aid_of(n: Int) -> ByteArray {
  key_of(1000 + n)
}

/// The next-key commitment of a key: its KERI \`n\` entry.
pub fn commitment_of(n: Int) -> ByteArray {
  next_key_digest(key_of(n))
}

pub type PreviousIds {
  aid: Int,
  sn: Int,
  next_keys: List<Int>,
  next_threshold: Threshold,
  witnesses: List<Int>,
}

pub type RivalIds {
  aid: Int,
  sn: Int,
  is_rotation: Bool,
  structure_ok: Bool,
  keys: List<Int>,
  next_key_count: Int,
  threshold: Threshold,
  next_threshold: Threshold,
  cuts: List<Int>,
  adds: List<Int>,
  toad: Int,
  signers: List<Int>,
  receipts: List<Int>,
  event_digest: ByteArray,
}

pub type TipIds {
  aid: Int,
  epoch: Int,
  sn: Int,
  previous: Option<PreviousIds>,
  writer_digest: ByteArray,
}

pub type Row {
  name: ByteArray,
  tip: TipIds,
  rival: RivalIds,
  expected_rotation_valid: Option<Bool>,
  expected_accepted: Bool,
}

pub fn previous_of(p: PreviousIds) -> Previous {
  Previous {
    aid: aid_of(p.aid),
    sn: p.sn,
    next_keys: list.map(p.next_keys, commitment_of),
    next_threshold: p.next_threshold,
    witnesses: list.map(p.witnesses, key_of),
  }
}

pub fn rotation_of(r: RivalIds) -> Rotation {
  Rotation {
    aid: aid_of(r.aid),
    sn: r.sn,
    is_rotation: r.is_rotation,
    structure_ok: r.structure_ok,
    keys: list.map(r.keys, key_of),
    next_key_count: r.next_key_count,
    threshold: r.threshold,
    next_threshold: r.next_threshold,
    cuts: list.map(r.cuts, key_of),
    adds: list.map(r.adds, key_of),
    toad: r.toad,
    signers: list.map(r.signers, key_of),
    receipts: list.map(r.receipts, key_of),
    event_digest: r.event_digest,
  }
}

pub fn tip_of(t: TipIds) -> Tip {
  Tip {
    aid: aid_of(t.aid),
    epoch: t.epoch,
    sn: t.sn,
    previous: when t.previous is {
      Some(p) -> Some(previous_of(p))
      None -> None
    },
    writer_digest: t.writer_digest,
  }
}
`;

const rowConst = (r) => `
pub const ${ident(r.name)}: Row =
  Row {
    name: ${text(r.name)},
    tip: TipIds { aid: ${r.input.tip.aid}, epoch: ${r.input.tip.epoch}, sn: ${r.input.tip.sn}, previous: ${previous(r.input.tip.previous)}, writer_digest: ${text(r.input.tip.writer.eventDigest)} },
    rival: ${rival(r.input.rival)},
    expected_rotation_valid: ${r.expectedRotationValid === null ? 'None' : `Some(${r.expectedRotationValid ? 'True' : 'False'})`},
    expected_accepted: ${r.expectedConvictionAccepted ? 'True' : 'False'},
  }
`;

const rowTests = (r) => {
  const id = ident(r.name);
  const name = id.replace(/^row_/, '');
  const accepted = `
test ${name}_conviction_verdict() {
  let row = ${id}
  conviction_accepts(tip_of(row.tip), rotation_of(row.rival)) == row.expected_accepted
}
`;
  if (r.expectedRotationValid === null) return accepted;
  return `
test ${name}_rotation_verdict() {
  let row = ${id}
  expect Some(previous) = row.tip.previous
  expect Some(expected) = row.expected_rotation_valid
  rotation_valid(previous_of(previous), rotation_of(row.rival)) == expected
}
${accepted}`;
};

// The signing masks of the model's thresholds export: for each case and each of the
// 2^keyCount subsets of signing keys, the actual signing rule must agree with the
// model on whether the subset satisfies the count (mask bit i set = key i signed).
const maskTests = signingCases.flatMap((c) => {
  if (!(c.keyCount >= 1) || !c.expectedMasks.every((m) => Number.isInteger(m) && m >= 0 && m < 2 ** c.keyCount)) throw new Error(`signing case ${c.name}`);
  return Array.from({ length: 2 ** c.keyCount }, (_, mask) => {
    const positions = Array.from({ length: c.keyCount }, (_, i) => i).filter((i) => (mask >> i) & 1);
    return `
test signing_${c.name.toLowerCase()}_mask_${mask}() {
  satisfied(Unweighted(${c.threshold}), ${c.keyCount}, [${positions.join(', ')}]) == ${c.expectedMasks.includes(mask) ? 'True' : 'False'}
}
`;
  });
});
if (maskTests.length !== 22) throw new Error(`expected 22 masks, generated ${maskTests.length}`);

const all = [...rows, ...admissionRows, ...groupRows];
const expectedRows = rows.length + admission.length + groupDoc.rotations.length;
if (all.length !== expectedRows) throw new Error(`generated ${all.length} rows of ${expectedRows} exported`);
const countTest = `
pub const every_row: List<Row> = [${all.map((r) => ident(r.name)).join(', ')}]

/// Every exported case is a row: the count is the exports', never the generator's.
test every_exported_case_is_a_row() {
  list.length(every_row) == ${expectedRows}
}
`;

const identOf = (name) => name.replace(/[^a-z0-9]+/g, '_');
const bool = (b) => (b ? 'True' : 'False');
const positions = (xs) => `[${xs.join(', ')}]`;
const thresholdConsts = groupDoc.thresholds.map((r) => `
pub const th_${identOf(r.name)}: Threshold =
  ${threshold(r.threshold)}
`);
const thresholdTests = groupDoc.thresholds.flatMap((r) => {
  const id = identOf(r.name);
  const th = `th_${id}`;
  return [
    `
test group_${id}_admitted() {
  admitted(${th}) == ${bool(r.admitted)}
}
`,
    `
test group_${id}_weights_at_most_one() {
  weights_at_most_one(${th}) == ${bool(r.weightsAtMostOne)}
}
`,
    `
test group_${id}_positive_denominators() {
  positive_denominators(${th}) == ${bool(r.positiveDenominators)}
}
`,
    ...r.fits.map((f) => `
test group_${id}_fits_${f.keyCount}_next_keys() {
  fits_next_keys(${th}, ${f.keyCount}) == ${bool(f.fits)}
}
`),
    ...r.satisfied.map((c) => `
test group_${id}_satisfied_of_${c.keyCount}_signed_${c.signers.join('_') || 'none'}() {
  satisfied(${th}, ${c.keyCount}, ${positions(c.signers)}) == ${bool(c.satisfied)}
}
`),
  ];
});
const exampleTests = groupDoc.examples.map((e) => {
  const id = `example_${e.theorem_}_${e.conjunct}`;
  const th = threshold(e.threshold);
  if (e.check === 'satisfied') {
    const signed = e.signers.map((s) => e.keys.indexOf(s));
    if (signed.some((i) => i < 0)) throw new Error(`example ${id}: a signer is not a key`);
    return `
test ${id}() {
  satisfied(${th}, ${e.keyCount}, ${positions(signed)}) == ${bool(e.expected)}
}
`;
  }
  if (e.check === 'admitted') return `
test ${id}() {
  admitted(${th}) == ${bool(e.expected)}
}
`;
  if (e.check === 'fits') return `
test ${id}() {
  fits_next_keys(${th}, ${e.keyCount}) == ${bool(e.expected)}
}
`;
  throw new Error(`example check ${e.check}`);
});
const body = header + all.map(rowConst).join('') + countTest + all.map(rowTests).join('') + maskTests.join('')
  + thresholdConsts.join('') + thresholdTests.join('') + exampleTests.join('');

// Completeness over every exported item of every path, counted on what was emitted and derived only from the
// exports: each rotation row is a conviction test and, unless the model gives no rotation verdict, a rotation test;
// each signing mask, each threshold check (admitted, ceiling, denominators, every next-key fit, every signer
// subset) and each theorem conjunct is a test; one more test counts the rows. A case dropped by any emitter after
// the validation of the exports' lengths changes the count.
const emittedTests = (body.match(/^test /gm) ?? []).length;
const exported = {
  rotations: all.reduce((n, r) => n + 1 + (r.expectedRotationValid === null ? 0 : 1), 0),
  masks: signingCases.reduce((n, c) => n + 2 ** c.keyCount, 0),
  thresholds: groupDoc.thresholds.reduce((n, r) => n + 3 + r.fits.length + r.satisfied.length, 0),
  examples: groupDoc.examples.length,
  rowCount: 1,
};
const exportedTests = Object.values(exported).reduce((a, b) => a + b, 0);
if (emittedTests !== exportedTests) throw new Error(`emitted ${emittedTests} tests of ${exportedTests} exported (${JSON.stringify(exported)})`);
const emittedConsts = (body.match(/^pub const row_/gm) ?? []).length;
if (emittedConsts !== expectedRows) throw new Error(`emitted ${emittedConsts} rows of ${expectedRows} exported`);

writeFileSync(out, body);
