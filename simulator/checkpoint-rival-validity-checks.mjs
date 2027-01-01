import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { attemptSystem, newSystem } from './checkpoint-system-core.mjs';
import { acceptsComparison, convictionFixture } from './checkpoint-conviction.mjs';
import { concreteDuplicityAt, rotationValid, thresholdSatisfied } from './checkpoint-simulator-core.mjs';
import { validateEnv } from './registry-wire.mjs';
import { each } from './gate-counts.mjs';

const rows = JSON.parse(readFileSync(new URL('../lean/checkpoint-rival-validity-vectors.json', import.meta.url)));
const fresh = execFileSync(process.env.LAKE_BIN || 'lake', ['env', 'lean', '--run', 'CheckpointRivalValidityVectors.lean'],
  {cwd: new URL('../lean/', import.meta.url), encoding: 'utf8'});
assert.deepEqual(rows, JSON.parse(fresh), 'fresh Lean comparison corpus');
assert.equal(rows.length, 17);
// The pinned rows print their tips without the registry's rule; every one is of a registry without a bound.
const inRegistry = input => ({...input, tip: {...input.tip, profile: 'abandoned'}});
for (const {name, input: pinned, rotationValid: valid, convictionAccepted} of each('rival comparison scenarios', rows)) {
  const input = inRegistry(pinned);
  validateEnv({bookings: [], convictionTransactions: [], convictions: [{output: {tx: 105, index: 0}, comparison: input}]});
  assert.equal(input.tip.previous && rotationValid(input.tip.previous, input.rival), valid, name);
  assert.equal(acceptsComparison(input), convictionAccepted, name);
}
const {rotations: admissionCases, thresholds} = JSON.parse(execFileSync(process.env.LAKE_BIN || 'lake',
  ['env', 'lean', '--run', 'RotationAdmissionChecks.lean'],
  {cwd: new URL('../lean/', import.meta.url), encoding: 'utf8'}));
for (const {name, prior, rotation, context, expected} of each('rotation admission examples', admissionCases)) {
  assert.equal(rotationValid(prior, rotation), expected, name);
  assert.equal(concreteDuplicityAt(1, 1, context, rotation), expected, 'rival: ' + name);
}
for (const {name, keyCount, threshold, expectedMasks} of each('threshold examples', thresholds)) {
  const keys = Array.from({length: keyCount}, (_, index) => index);
  const accepted = [];
  for (let mask = 0; mask < 2 ** keyCount; mask++) {
    const signers = keys.filter(k => mask & (1 << k));
    if (thresholdSatisfied({count: {required: threshold}}, keys, signers)) accepted.push(mask);
  }
  assert.deepEqual(accepted, expectedMasks, name);
}
console.log(`All ${admissionCases.length} rotation admission examples agree with Lean.`);
const spelling = inRegistry(rows.find(row => row.name === 'signed-weight-1-versus-1/1').input);
const inconsistent = structuredClone(spelling);
inconsistent.tip.writer.eventDigest = inconsistent.rival.event.eventDigest;
inconsistent.tip.writer.extension = [99];
assert.equal(acceptsComparison(inconsistent), false, 'one SAID cannot be two events');
console.log('All 17 comparison scenarios agree with both Lean verdicts.');

// Exercise registration through the booking receipt and rotations through both
// the public rotation judgment and the conviction comparison that consumes it.
const corpus = JSON.parse(readFileSync(new URL('./checkpoint-system-corpus.json', import.meta.url)));
const trace = corpus.traces[0], first = trace.cells[0];
function changeBody(signed, changes) {
  Object.assign(signed.event, changes);
  for (const signature of [...signed.signatures, ...signed.receipts]) {
    signature.event = structuredClone(signed.event);
  }
}
function register(changes, structureVerified = true, code = "E") {
  const env = structuredClone(first.env);
  const signed = env[0][1].writers.inceptions[0].signed;
  changeBody(signed, changes);
  signed.structureVerified = structureVerified;
  const aid = signed.event.aid;
  env[0][1].writers.prefixes = {codes: [[aid, code]], digests: [[structuredClone(signed.event), aid]]};
  return attemptSystem(newSystem(first.params, env, trace.deployment), first.command).record.result;
}
function checkRegistration(changes, allowed, label, verified = true, code = "E") {
  const result = register(changes, verified, code);
  if (allowed) assert.ok(result.ok, label);
  else assert.equal(result.error, 'checkpoint-inception-writer-mismatch', label);
}
for (const changes of each('inception fields a registration refuses', [{priorDigest: 7}, {cuts: [20]}, {adds: [21]}])) {
  checkRegistration(changes, false, JSON.stringify(changes));
}
checkRegistration({}, false, 'decoded invalid structure', false);
checkRegistration({nextKeys: [], nextThreshold: {count: {required: 1}}}, false, 'missing next digest');
checkRegistration({nextThreshold: {count: {required: 2}}}, false, 'next threshold exceeds commitments');
checkRegistration({threshold: {count: {required: 0}}}, false, 'zero signing threshold');
checkRegistration({nextKeys: [], nextThreshold: {count: {required: 0}}, extension: [7]}, false, 'signed anchors', true, "B");
const ratio = (numerator, denominator) => ({numerator, denominator});
const one = ratio(1, 1);
const positions = {
  flat: weight => ({key: {weight}}),
  outer: weight => ({group: {weight, members: [one]}}),
  member: weight => ({group: {weight: one, members: [weight]}}),
};
// A key that cannot rotate signs with the number one: a weight of one on its only key is not that, though the same
// signature satisfies it.
const sole = {nextKeys: [], nextThreshold: {count: {required: 0}}, extension: []};
checkRegistration(sole, true, 'key that cannot rotate, the number one', true, "B");
checkRegistration({...sole, threshold: {weighted: {clauses: [[positions.flat(one)]]}}}, false,
  'key that cannot rotate, a weight of one', true, "B");
// The signed inceptions in the keripy reference differ only in the declared next rule.
// A key that can rotate is refused, whatever its inception promises (issue 1006).
checkRegistration({}, true, 'digest identifier');
checkRegistration({}, false, 'key that can rotate', true, "D");
const commitments = [21, 22];
for (const [label, weight, allowed] of each('next-threshold weights', [
  ['E next below one', ratio(1, 3), false],
  ['E next unreduced', ratio(2, 4), true],
])) {
  const term = positions.flat(weight);
  checkRegistration({nextKeys: commitments, nextThreshold: {weighted: {clauses: [[term, term]]}}}, allowed, label);
}
for (const [position, term] of each('weight positions', Object.entries(positions))) {
  for (const [name, fraction, allowed] of each('fractions at a weight position', [
    ['unreduced', ratio(2, 2), true], ['above-one', ratio(2, 1), false],
    ['zero-denominator', ratio(1, 0), false],
  ])) {
    const rule = {weighted: {clauses: [[term(fraction)]]}};
    for (const field of each('threshold fields', ['threshold', 'nextThreshold'])) {
      const changes = {[field]: rule}, label = [position, name, field].join('/');
      checkRegistration(changes, allowed, label);
      checkRegistration(changes, false, "key that can rotate " + label, true, "D");
      const {comparison} = convictionFixture(11, 1, 1);
      changeBody(comparison.rival, changes);
      assert.equal(rotationValid(comparison.tip.previous, comparison.rival), allowed, 'advance ' + label);
      assert.equal(acceptsComparison(comparison), allowed, 'rival ' + label);
    }
    const {comparison} = convictionFixture(11, 1, 1);
    comparison.tip.previous.nextThreshold = rule;
    assert.equal(acceptsComparison(comparison), allowed, 'predecessor ' + name + '/' + position);
  }
}
const decimalDigest = convictionFixture(11, 1, 1).comparison;
decimalDigest.tip.writer.eventDigest = '01';
changeBody(decimalDigest.rival, {eventDigest: '1'});
assert.equal(acceptsComparison(decimalDigest), true, 'opaque digest spellings survive arithmetic conversion');
console.log('Registration, rotation and rival agree across flat, outer and member weight controls.');
