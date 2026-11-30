#!/usr/bin/env node
// The largest denominator the 1,024-byte event cap admits (A-013), and what reading it costs.
//
// Bound. A denominator of D digits is spelled in a weight of kt or nt, `n/<D digits>`, so an event that holds one is at least the
// event with every other byte at its least. Satisfiability fixes the rest: a clause must total one, so the weight with the large
// denominator is either itself a whole weight (`N/N`, the digits twice) or sits beside a weight that reaches one (`"1"`), in which
// case its own numerator can be the one digit `0`. The beside shape needs a second key (a weight for each key, 44 + 3 bytes), and
// nothing else: no next keys (`"nt":"0","n":[]` is a valid declaration), no witnesses, no anchor. Every other eligible shape holds the
// same text plus something, or spends its digits twice; the one-key whole-weight shape holds about half as many digits. The least
// inception of the beside shape is 308 bytes with a one-digit denominator, so D <= 1024 - 308 + 1 = 717. A rotation carries the
// prior digest and the two witness lists: 361 bytes, D <= 664. The rival reads the same rotation. The events below are those, with
// D nines, 1,024 bytes each.
//
//   node scripts/largest-denominator-row.mjs            # write the fixture and the tests
//   node scripts/largest-denominator-row.mjs --check    # exit 1 when either drifts
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fixtures = join(root, 'offchain/test/keri-fixtures/fixtures');
const fixtureTarget = join(fixtures, 'largest_denominator.json');
const testTarget = join(root, 'onchain/lib/cardano_keri/checkpoint/largest_denominator_tests.ak');
const base = JSON.parse(Buffer.from(JSON.parse(readFileSync(join(fixtures, 'inv_bind_grammar_frozen.json'), 'utf8')).rows.find((r) => r.id === 'OBJ-1').raw_hex, 'hex').toString('utf8'));
const hex = (b) => Buffer.from(b).toString('hex');
const hex6 = (n) => n.toString(16).padStart(6, '0');
const raw = (qb64) => Buffer.from('A' + qb64.slice(1), 'base64url').subarray(1);
const keys = base.k.slice(0, 2);
const icpText = (kt, size) => `{"v":"KERI10JSON${hex6(size)}_","t":"icp","d":"${base.d}","i":"${base.i}","s":"0","kt":${kt},"k":${JSON.stringify(keys)},"nt":"0","n":[],"bt":"0","b":[],"c":[],"a":[]}`;
const rotText = (kt, size) => `{"v":"KERI10JSON${hex6(size)}_","t":"rot","d":"${base.d}","i":"${base.i}","s":"1","p":"${base.n[0]}","kt":${kt},"k":${JSON.stringify(keys)},"nt":"0","n":[],"bt":"0","br":[],"ba":[],"a":[]}`;
const build = (text, kt) => { const size = Buffer.byteLength(text(kt, 0)); return Buffer.from(text(kt, size), 'utf8'); };
const ktOf = (digits) => `["1","0/${'9'.repeat(digits)}"]`;
const largest = (text) => { let d = 1; while (build(text, ktOf(d + 1)).length <= 1024) d += 1; return d; };
const dIcp = largest(icpText), dRot = largest(rotText);
const icp = build(icpText, ktOf(dIcp)), rot = build(rotText, ktOf(dRot));
const icpLeast = build(icpText, ktOf(1)), rotLeast = build(rotText, ktOf(1));
const icpRef = icpLeast, rotRef = rotLeast;
const nines = (d) => '9'.repeat(d);
const positions = (bytes) => {
  const text = bytes.toString('utf8');
  const after = (key) => text.indexOf(`"${key}":`) + key.length + 3;
  const content = (key) => { const at = after(key); return text[at] === '"' ? at + 1 : at; };
  const items = (key, count) => { const at = after(key); return Array.from({ length: count }, (_, i) => at + 2 + i * 47); };
  return { off_t: content('t'), off_i: content('i'), off_s: content('s'), off_d: content('d'), off_k: items('k', 2), off_kt: content('kt'), off_n: [], off_nt: content('nt'), off_bt: content('bt') };
};
const fixture = JSON.stringify({
  note: 'the largest denominator a 1,024-byte event admits: kt is the weight 1 and the zero weight 0/<D nines>, two keys, nothing else',
  cap: 1024,
  inception: { size: icp.length, denominator_digits: dIcp, denominator_bits: BigInt(nines(dIcp)).toString(2).length, least_size: icpLeast.length, raw_hex: hex(icp), sha256: createHash('sha256').update(icp).digest('hex') },
  rotation: { size: rot.length, denominator_digits: dRot, denominator_bits: BigInt(nines(dRot)).toString(2).length, least_size: rotLeast.length, raw_hex: hex(rot), sha256: createHash('sha256').update(rot).digest('hex') },
}, null, 2) + '\n';

const bytesConst = (name, b) => `pub const ${name}: ByteArray =\n  #"${hex(b)}"\n`;
const threshold = (d) => { const one = `Weighted([[Weight { num: 1, den: 1 }, Weight { num: 0, den: ${nines(d)} }]])`; return one.length <= 76 ? one : `Weighted(\n    [\n      [\n        Weight { num: 1, den: 1 },\n        Weight {\n          num: 0,\n          den: ${nines(d)},\n        },\n      ],\n    ],\n  )`; };
const list = (items) => '[' + items.join(', ') + ']';
const rivalFn = (name, bytes) => { const o = positions(bytes); return `fn ${name}(bytes: ByteArray, threshold: Threshold) -> EnforcementEvidence {\n  EnforcementEvidence {\n    event_bytes: bytes,\n    off_t: ${o.off_t},\n    off_i: ${o.off_i},\n    off_s: ${o.off_s},\n    off_d: ${o.off_d},\n    off_k: ${list(o.off_k)},\n    off_kt: ${o.off_kt},\n    off_n: [],\n    off_nt: ${o.off_nt},\n    off_bt: ${o.off_bt},\n    native_sn: 1,\n    said: #"${hex(raw(base.d))}",\n    revealed_keys: keys,\n    next_keys: [],\n    cur_threshold: threshold,\n    next_threshold: Unweighted(0),\n    toad: 0,\n    ctrl_sigs: [],\n    wit_sigs: [],\n  }\n}\n`; };
const keyList = (items) => '[\n' + items.map((k) => `    #"${hex(raw(k))}",\n`).join('') + '  ]';
const text = [
  '//// The largest denominator the 1,024-byte event cap admits (A-013): the weight 1 and the zero weight 0/N beside it, two keys and nothing',
  `//// else, N of ${dIcp} digits (${BigInt(nines(dIcp)).toString(2).length} bits) in the inception and ${dRot} digits in the rotation, each event 1,024 bytes. The bound is argued in`,
  '//// scripts/largest-denominator-row.mjs. The tests read each event with the binder that reads it (registration, advance, rival), check the',
  '//// threshold\'s well-formedness and evaluate it; their costs, against the same events with a one-digit denominator, are the measurement recorded',
  '//// in the receipt. Generated by scripts/largest-denominator-row.mjs: do not edit.',
  '',
  'use aiken/builtin',
  'use cardano_keri/checkpoint/advance.{',
  '  AdvanceEventValid, AdvanceEvidence, event_binding as advance_binding,',
  '}',
  'use cardano_keri/checkpoint/datum.{KeyStateView}',
  'use cardano_keri/checkpoint/enforcement.{',
  '  EnforcementBindingValid, EnforcementEvidence, bind_enforcement_evidence,',
  '}',
  'use cardano_keri/checkpoint/registration.{',
  '  QualifiedSpelling, RegistrationEvidence, RegistrationValid, event_binding,',
  '}',
  'use cardano_keri/checkpoint/threshold.{',
  '  Threshold, Unweighted, Valid, Weight, Weighted, evaluate, well_formed,',
  '}',
  '',
  bytesConst('inception_bytes', icp), bytesConst('inception_least_bytes', icpLeast), bytesConst('rotation_bytes', rot), bytesConst('rotation_least_bytes', rotLeast),
  `const aid: ByteArray =\n  #"${hex(raw(base.i))}"\n`,
  `const aid_text: ByteArray =\n  #"${hex(Buffer.from(base.i))}"\n`,
  `const key_texts: List<ByteArray> =\n  [\n${keys.map((k) => `    #"${hex(Buffer.from(k))}",\n`).join('')}  ]\n`,
  `const keys: List<ByteArray> =\n  ${keyList(keys)}\n`,
  `fn spelling() -> QualifiedSpelling {\n  QualifiedSpelling { aid: aid_text, cur_keys: key_texts }\n}\n`,
  `fn largest_inception_threshold() -> Threshold {\n  ${threshold(dIcp)}\n}\n`,
  `fn largest_rotation_threshold() -> Threshold {\n  ${threshold(dRot)}\n}\n`,
  `fn least_threshold() -> Threshold {\n  ${threshold(1)}\n}\n`,
  'fn datum(threshold: Threshold, sn: Int) -> KeyStateView {\n  KeyStateView {\n    cesr_aid: aid,\n    cur_keys: keys,\n    cur_threshold: threshold,\n    next_keys: [],\n    next_threshold: Unweighted(0),\n    witnesses: [],\n    toad: 0,\n    seq: sn,\n    native_sn: sn,\n  }\n}\n',
  'fn registration(bytes: ByteArray) -> RegistrationEvidence {\n  RegistrationEvidence { event_bytes: bytes, ctrl_sigs: [], wit_receipts: [] }\n}\n',
  'fn advance(bytes: ByteArray) -> AdvanceEvidence {\n  AdvanceEvidence {\n    event_bytes: bytes,\n    wit_cut: [],\n    wit_add: [],\n    ctrl_sigs: [],\n    wit_receipts: [],\n  }\n}\n',
  rivalFn('rival_largest', rot),
  rivalFn('rival_least', rotLeast),
  'fn inception_binds(t: Threshold, bytes: ByteArray) -> Bool {\n  event_binding(datum(t, 0), spelling(), registration(bytes)) == RegistrationValid\n}\n',
  'fn rotation_binds(t: Threshold, bytes: ByteArray) -> Bool {\n  advance_binding(datum(t, 1), spelling(), advance(bytes)) == AdvanceEventValid\n}\n',
  'fn rival_binds(aid: ByteArray, evidence: EnforcementEvidence) -> Bool {\n  when bind_enforcement_evidence(aid, evidence) is {\n    EnforcementBindingValid(_) -> True\n    _ -> False\n  }\n}\n',
  'fn splits(t: Threshold) -> Bool {\n  evaluate(t, 2, [0]) && !evaluate(t, 2, [1])\n}\n',
  `test events_are_at_the_cap() {\n  builtin.length_of_bytearray(inception_bytes) == ${icp.length} && builtin.length_of_bytearray(\n    rotation_bytes,\n  ) == ${rot.length} && ${icp.length} == 1024 && ${rot.length} == 1024\n}\n`,
  'test largest_inception_binds() {\n  inception_binds(largest_inception_threshold(), inception_bytes)\n}\n',
  'test least_inception_binds() {\n  inception_binds(least_threshold(), inception_least_bytes)\n}\n',
  'test largest_rotation_binds() {\n  rotation_binds(largest_rotation_threshold(), rotation_bytes)\n}\n',
  'test least_rotation_binds() {\n  rotation_binds(least_threshold(), rotation_least_bytes)\n}\n',
  'test largest_rotation_is_bound_as_a_rival() {\n  rival_binds(aid, rival_largest(rotation_bytes, largest_rotation_threshold()))\n}\n',
  'test least_rotation_is_bound_as_a_rival() {\n  rival_binds(aid, rival_least(rotation_least_bytes, least_threshold()))\n}\n',
  'test largest_denominator_is_well_formed() {\n  well_formed(keys, largest_inception_threshold()) == Valid\n}\n',
  'test least_denominator_is_well_formed() {\n  well_formed(keys, least_threshold()) == Valid\n}\n',
  'test largest_denominator_evaluates() {\n  splits(largest_inception_threshold())\n}\n',
  'test least_denominator_evaluates() {\n  splits(least_threshold())\n}\n',
].join('\n');
if (process.argv.includes('--check')) {
  if (readFileSync(fixtureTarget, 'utf8') !== fixture || readFileSync(testTarget, 'utf8') !== text) { console.error('the largest denominator row drifts from its generator'); process.exit(1); }
  console.log(`the largest denominator row matches its generator (inception ${dIcp} digits, rotation ${dRot} digits)`);
} else { writeFileSync(fixtureTarget, fixture); writeFileSync(testTarget, text); console.log(`inception ${dIcp} digits ${icp.length} bytes; rotation ${dRot} digits ${rot.length} bytes`); }
