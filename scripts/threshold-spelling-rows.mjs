#!/usr/bin/env node
// The spellings of a threshold that keripy admits, as signed icp and rot events bound by the registration binder and the
// advance binder against a datum that holds the threshold they denote: each accepted spelling binds byte for byte, each
// spelling that denotes another threshold or is outside the grammar is refused with the one verdict of the binders. The
// fixture is for both sides of the wire; the Aiken tests are generated from it.
//
//   node scripts/threshold-spelling-rows.mjs            # write the fixture and the tests
//   node scripts/threshold-spelling-rows.mjs --check    # exit 1 when either drifts
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fixtures = join(root, 'offchain/test/keri-fixtures/fixtures');
const fixtureTarget = join(fixtures, 'threshold_spelling_rows.json');
const testTarget = join(root, 'onchain/lib/cardano_keri/checkpoint/threshold_spelling_rows_tests.ak');

const baseRow = JSON.parse(readFileSync(join(fixtures, 'inv_bind_grammar_frozen.json'), 'utf8')).rows.find((r) => r.id === 'OBJ-1');
const base = JSON.parse(Buffer.from(baseRow.raw_hex, 'hex').toString('utf8'));

// the datums, by name: what the threshold the events below are bound against is
const datums = {
  count: { aiken: 'count_datum', ktCanon: '"2"', ntCanon: '"2"' },
  flat: { aiken: 'flat_datum', ktCanon: '["1/2","1/2","1/2"]', ntCanon: '["1/2","1/2","1/2"]' },
  group: { aiken: 'group_datum', ktCanon: '[{"1/2":["1/2","1/2"]},"1/2"]', ntCanon: '[{"1/2":["1/2","1/2"]},"1/2"]' },
};
const rows = [];
const row = (id, datum, kt, nt, expected, note) => rows.push({ id, datum, kt, nt, expected, note });
const d = datums;
// a count, in every spelling of the grammar
row('SP-1', 'count', d.count.ktCanon, d.count.ntCanon, 'accept', 'the canonical spelling');
row('SP-2', 'count', '2', '"2"', 'accept', 'a JSON number for kt (I20)');
row('SP-3', 'count', '"2"', '2', 'accept', 'a JSON number for nt');
row('SP-4', 'count', '2', '2', 'accept', 'a JSON number for both');
row('SP-5', 'count', '"02"', '"002"', 'accept', 'leading zeros');
row('SP-6', 'count', '" 2"', '"2 "', 'accept', 'spaces around the digits');
row('SP-7', 'count', '"0x2"', '"0X2"', 'accept', 'the hexadecimal prefix, in both cases');
row('SP-8', 'count', '"+2"', '"+0x2"', 'accept', 'a plus sign');
// what denotes another count, or is no spelling of one
row('SP-9', 'count', '"3"', d.count.ntCanon, 'refuse', 'kt of another value');
row('SP-10', 'count', d.count.ktCanon, '3', 'refuse', 'nt of another value, as a number');
row('SP-11', 'count', '2.0', d.count.ntCanon, 'refuse', 'a decimal point in a number');
row('SP-12', 'count', '"2.0"', d.count.ntCanon, 'refuse', 'a decimal point in a string');
row('SP-13', 'count', '"-2"', d.count.ntCanon, 'refuse', 'a minus sign');
row('SP-14', 'count', '02', d.count.ntCanon, 'refuse', 'a number with a leading zero');
row('SP-15', 'count', '"\\u0032"', d.count.ntCanon, 'refuse', 'an escape in the string');
row('SP-16', 'count', '"2 3"', d.count.ntCanon, 'refuse', 'a space inside the digits');
row('SP-17', 'count', '"_2"', d.count.ntCanon, 'refuse', 'an underscore that is not between two digits');
row('SP-18', 'count', '[2]', d.count.ntCanon, 'refuse', 'an array of a number');
row('SP-19', 'count', d.flat.ktCanon, d.count.ntCanon, 'refuse', 'the weights of another datum, as kt');
// the JSON escapes of the spaces Python strips: a tab, a line feed, a carriage return, a form feed, a vertical tab
row('SP-90', 'count', '"\\t2"', '"2\\n"', 'accept', 'a tab before and a line feed after the digit, as JSON escapes');
row('SP-91', 'count', '"\\r2"', '"\\f2"', 'accept', 'a carriage return and a form feed');
row('SP-92', 'count', '"\\u000b2"', '" \\t 2 \\n"', 'accept', 'a vertical tab, and spaces and escapes around the digit');
row('SP-93', 'count', '"\\b2"', d.count.ntCanon, 'refuse', 'a backspace is not a space');
row('SP-94', 'count', '"\\u00202"', d.count.ntCanon, 'refuse', 'a space written as a unicode escape, which keripy re-serializes differently');
row('SP-95', 'count', '"\\u0032"', d.count.ntCanon, 'refuse', 'a digit written as a unicode escape');
row('SP-96', 'count', '"2\\"', d.count.ntCanon, 'refuse', 'an escaped closing quote');
row('SP-97', 'count', '"\\\\2"', d.count.ntCanon, 'refuse', 'an escaped backslash');
// the fourth named refusal: no character outside ASCII in the text of a threshold, whatever Python's readers make of it
row('SP-100', 'count', '"\u00a02"', d.count.ntCanon, 'refuse', 'a no-break space before the digit');
row('SP-101', 'count', d.count.ktCanon, '"2\u2003"', 'refuse', 'an em space after the digit');
row('SP-102', 'count', '"\u0662"', d.count.ntCanon, 'refuse', 'an Arabic-Indic digit');
row('SP-103', 'count', d.count.ktCanon, '"\uff12"', 'refuse', 'a fullwidth digit');
row('SP-104', 'count', '" 2"', '"2 "', 'accept', 'the ASCII twins: a space before and after the digit');
row('SP-105', 'flat', '["\u00a01/2","1/2","1/2"]', '["1/2","1/2","1/2"]', 'refuse', 'a no-break space in a weight');
row('SP-106', 'flat', '["1/2","\u0661/\u0662","1/2"]', '["1/2","1/2","1/2"]', 'refuse', 'Arabic-Indic digits in a weight');
row('SP-107', 'flat', '[" 1/2","1/2"," 1/2"]', '["1/2"," 1/2","1/2"]', 'accept', 'the ASCII twins: spaces before the weights');
// weights
row('SP-20', 'flat', d.flat.ktCanon, d.flat.ntCanon, 'accept', 'the canonical weights');
row('SP-21', 'flat', '[["1/2","1/2","1/2"]]', '[["1/2","1/2","1/2"]]', 'accept', 'the clause written as an array of one clause');
row('SP-22', 'flat', '["2/4","1/2","1/2"]', '["1/2","1/2","1/2"]', 'refuse', 'an unreduced fraction signed under a reduced datum');
row('SP-23', 'flat', '["1/2"," 1/2","+1/2"]', '["01/02","1/2","1/2"]', 'accept', 'spaces, a plus sign and leading zeros in a fraction');
row('SP-98', 'flat', '["\\t1/2","1/2\\r","1\\n/2"]', d.flat.ntCanon, 'refuse', 'an escape inside the fraction');
row('SP-99', 'flat', '["\\t1/2","1/2\\r","\\f1/2"]', '["1/2"," 1/2\\u000b","+1/2"]', 'accept', 'escaped spaces around the fractions');
row('SP-24', 'flat', '["1","1","1"]', d.flat.ntCanon, 'refuse', 'weights of another value');
row('SP-25', 'flat', '["0.5","0.5","0.5"]', d.flat.ntCanon, 'refuse', 'decimal fractions');
row('SP-26', 'flat', '[0.5,0.5,0.5]', d.flat.ntCanon, 'refuse', 'numbers for weights');
row('SP-27', 'flat', '["1/2", "1/2","1/2"]', d.flat.ntCanon, 'refuse', 'a space between tokens');
row('SP-28', 'flat', '["1/2","1/2"]', d.flat.ntCanon, 'refuse', 'fewer weights');
row('SP-29', 'flat', d.flat.ktCanon, '"2"', 'refuse', 'a count for weights');
row('SP-30', 'flat', '["1/0","1/2","1/2"]', d.flat.ntCanon, 'refuse', 'a zero denominator');
// groups (A-008)
row('SP-31', 'group', d.group.ktCanon, d.group.ntCanon, 'accept', 'the canonical group');
row('SP-32', 'group', '[{"+1/2":[" 1/2","01/2"]},"1/2"]', '[{"1/2":["+1/2","1/2"]},"+01/2"]', 'accept', 'a group with signed, padded and zero-led fractions');
row('SP-33', 'group', '[{"1/2":["1/2","1/4"]},"1/2"]', d.group.ntCanon, 'refuse', 'a member of another weight');
row('SP-34', 'group', '[{"1/2":["1/2"]},"1/2"]', d.group.ntCanon, 'refuse', 'a group of one member fewer');
row('SP-35', 'group', '[["1/2","1/2"],"1/2"]', d.group.ntCanon, 'refuse', 'the group written as an array of its members');

// the sequence number and the witness threshold: a count, in the spellings of the grammar (value v for the event, 0 for kt, nt of the datum)
const counts = (v) => [`"${v}"`, `"0${v}"`, `"0x${v}"`, `" ${v}"`, `"+${v}"`, `${v}`, `"0x_${v}"`, `"0_${v}"`];
const sRows = [];
const sRow = (id, spelling, expected, note, which) => sRows.push({ id, spelling, expected, note, which });
for (const [k, tag] of [[0, 'icp'], [1, 'rot']]) {
  counts(k).forEach((sp, i) => sRow(`SP-5${i}-${tag}`, sp, 'accept', `the sequence number ${k} spelled ${sp}`, tag));
  sRow(`SP-60-${tag}`, `"${k + 1}"`, 'refuse', 'a sequence number of another value', tag);
  sRow(`SP-61-${tag}`, `${k}.0`, 'refuse', 'a decimal point in a number', tag);
  sRow(`SP-62-${tag}`, `"${k}.0"`, 'refuse', 'a decimal point in a string', tag);
  sRow(`SP-63-${tag}`, `"${k}_"`, 'refuse', 'a trailing underscore', tag);
  sRow(`SP-64-${tag}`, '"-1"', 'refuse', 'a negative sequence number', tag);
}
const btRows = [];
const bRow = (id, spelling, expected, note) => btRows.push({ id, spelling, expected, note });
['"0"', '"00"', '"0x0"', '" 0"', '"+0"', '"-0"', '0', '"0_0"', '"0x_0"'].forEach((sp, i) => bRow(`SP-7${i}`, sp, 'accept', `the witness threshold 0 spelled ${sp}`));
bRow('SP-80', '"1"', 'refuse', 'a witness threshold of another value');
bRow('SP-81', '1', 'refuse', 'a witness threshold of another value, as a number');
bRow('SP-82', '0.0', 'refuse', 'a decimal point in a number');
bRow('SP-83', '"0.0"', 'refuse', 'a decimal point in a string');
bRow('SP-84', '"0_"', 'refuse', 'a trailing underscore');
bRow('SP-85', '"-1"', 'refuse', 'a negative witness threshold');
bRow('SP-86', '"0 0"', 'refuse', 'a space inside the digits');

const hex6 = (n) => n.toString(16).padStart(6, '0');
const keysText = JSON.stringify(base.k);
const nextText = JSON.stringify(base.n);
const prior = base.n[0];
const icp = (kt, nt, sn = '"0"', bt = '"0"') => {
  const text = (size) => `{"v":"KERI10JSON${hex6(size)}_","t":"icp","d":"${base.d}","i":"${base.i}","s":${sn},"kt":${kt},"k":${keysText},"nt":${nt},"n":${nextText},"bt":${bt},"b":[],"c":[],"a":[]}`;
  return Buffer.from(text(Buffer.byteLength(text(0))), 'utf8');
};
const rot = (kt, nt, sn = '"1"', bt = '"0"') => {
  const text = (size) => `{"v":"KERI10JSON${hex6(size)}_","t":"rot","d":"${base.d}","i":"${base.i}","s":${sn},"p":"${prior}","kt":${kt},"k":${keysText},"nt":${nt},"n":${nextText},"bt":${bt},"br":[],"ba":[],"a":[]}`;
  return Buffer.from(text(Buffer.byteLength(text(0))), 'utf8');
};
// the controls that change something other than a threshold: a threshold in any spelling does not make a different event bind
const extra = [
  { id: 'SP-40', datum: 'count', path: 'both', note: 'a numeric kt with another current key', mutate: (b) => Buffer.from(b.toString('utf8').replace(base.k[0], base.k[1]), 'utf8'), expected: 'refuse', kt: '2', nt: '"2"' },
  { id: 'SP-41', datum: 'count', path: 'both', note: 'a numeric kt with another toad', mutate: (b) => Buffer.from(b.toString('utf8').replace('"bt":"0"', '"bt":"1"'), 'utf8'), expected: 'refuse', kt: '2', nt: '"2"' },
  { id: 'SP-42', datum: 'count', path: 'both', note: 'a numeric kt with a size that is not the size of the bytes', mutate: (b) => Buffer.from(b.toString('utf8').replace(/KERI10JSON[0-9a-f]{6}_/, 'KERI10JSON000001_'), 'utf8'), expected: 'refuse', kt: '2', nt: '"2"' },
];
const fixtureRows = [];
for (const r of sRows) {
  const bytes = r.which === 'icp' ? icp(d.count.ktCanon, d.count.ntCanon, r.spelling) : rot(d.count.ktCanon, d.count.ntCanon, r.spelling);
  fixtureRows.push({ id: r.id, path: r.which === 'icp' ? 'registration' : 'rotation', datum: 'count', kt: d.count.ktCanon, nt: d.count.ntCanon, expected: r.expected, note: r.note, raw_hex: bytes.toString('hex'), sha256: createHash('sha256').update(bytes).digest('hex') });
}
for (const r of btRows) {
  for (const path of ['registration', 'rotation']) {
    const bytes = (path === 'registration' ? icp : rot)(d.count.ktCanon, d.count.ntCanon, undefined, r.spelling);
    fixtureRows.push({ id: `${r.id}-${path === 'registration' ? 'icp' : 'rot'}`, path, datum: 'count', kt: d.count.ktCanon, nt: d.count.ntCanon, expected: r.expected, note: r.note, raw_hex: bytes.toString('hex'), sha256: createHash('sha256').update(bytes).digest('hex') });
  }
}
for (const r of rows) {
  for (const path of ['registration', 'rotation']) {
    const bytes = (path === 'registration' ? icp : rot)(r.kt, r.nt);
    fixtureRows.push({ id: `${r.id}-${path === 'registration' ? 'icp' : 'rot'}`, path, datum: r.datum, kt: r.kt, nt: r.nt, expected: r.expected, note: r.note, raw_hex: bytes.toString('hex'), sha256: createHash('sha256').update(bytes).digest('hex') });
  }
}
for (const e of extra) {
  for (const path of ['registration', 'rotation']) {
    const bytes = e.mutate((path === 'registration' ? icp : rot)(e.kt, e.nt));
    fixtureRows.push({ id: `${e.id}-${path === 'registration' ? 'icp' : 'rot'}`, path, datum: e.datum, kt: e.kt, nt: e.nt, expected: e.expected, note: e.note, raw_hex: bytes.toString('hex'), sha256: createHash('sha256').update(bytes).digest('hex') });
  }
}
const fixture = JSON.stringify({
  note: 'icp and rot events whose kt and nt are signed in spellings keripy admits, bound against a datum of the threshold they denote; every spelling outside the grammar or denoting another threshold is refused',
  datums: { count: 'Unweighted(2) both', flat: 'Weighted([[1/2,1/2,1/2]]) both', group: 'Weighted([[group(1/2: 1/2,1/2), 1/2]]) both' },
  rows: fixtureRows,
}, null, 2) + '\n';

const name = (id) => 'spelling_' + id.toLowerCase().replace(/[^a-z0-9]+/g, '_');
const header = [
  '//// INV-BIND: the spellings of a threshold keripy admits, as signed inception and rotation events bound by the registration',
  '//// binder and the advance binder against a datum of the threshold they denote. Each accepted spelling binds byte for byte; a',
  '//// spelling that denotes another threshold, is outside the grammar, or sits in an event that differs elsewhere is refused.',
  '//// Generated by scripts/threshold-spelling-rows.mjs: do not edit.',
  '',
  'use cardano_keri/checkpoint/advance.{',
  '  AEEventNotCanonical, AdvanceEventInvalid, AdvanceEventValid, AdvanceEvidence,',
  '  event_binding as advance_binding,',
  '}',
  'use cardano_keri/checkpoint/datum.{KeyStateView}',
  'use cardano_keri/checkpoint/inv_bind_frozen_binders_tests.{base_datum, spelling}',
  'use cardano_keri/checkpoint/registration.{',
  '  R6EventNotCanonical, RegistrationEvidence, RegistrationInvalid,',
  '  RegistrationValid, event_binding,',
  '}',
  'use cardano_keri/checkpoint/registration_vectors as vec',
  'use cardano_keri/checkpoint/threshold.{',
  '  Fraction, Group, Threshold, Unweighted, Weight, Weighted,',
  '}',
  '',
  'const half: Fraction = Fraction { num: 1, den: 2 }',
  '',
  'fn count_datum() -> KeyStateView {',
  '  KeyStateView {',
  '    ..base_datum(),',
  '    cur_threshold: Unweighted(2),',
  '    next_threshold: Unweighted(2),',
  '  }',
  '}',
  '',
  'fn with(threshold: Threshold) -> KeyStateView {',
  '  KeyStateView {',
  '    ..base_datum(),',
  '    cur_threshold: threshold,',
  '    next_threshold: threshold,',
  '  }',
  '}',
  '',
  'fn flat_datum() -> KeyStateView {',
  '  with(',
  '    Weighted(',
  '      [',
  '        [',
  '          Weight { num: 1, den: 2 },',
  '          Weight { num: 1, den: 2 },',
  '          Weight { num: 1, den: 2 },',
  '        ],',
  '      ],',
  '    ),',
  '  )',
  '}',
  '',
  'fn group_datum() -> KeyStateView {',
  '  with(',
  '    Weighted(',
  '      [',
  '        [',
  '          Group { outer: half, members: [half, half] },',
  '          Weight { num: 1, den: 2 },',
  '        ],',
  '      ],',
  '    ),',
  '  )',
  '}',
  '',
  'fn registered(datum: KeyStateView, bytes: ByteArray) -> Bool {',
  '  event_binding(datum, spelling(), evidence(bytes)) == RegistrationValid',
  '}',
  '',
  'fn registration_refused(datum: KeyStateView, bytes: ByteArray) -> Bool {',
  '  event_binding(datum, spelling(), evidence(bytes)) == RegistrationInvalid(',
  '    R6EventNotCanonical,',
  '  )',
  '}',
  '',
  'fn evidence(bytes: ByteArray) -> RegistrationEvidence {',
  '  RegistrationEvidence { ..vec.pos_2key_evidence, event_bytes: bytes }',
  '}',
  '',
  'fn rotated(datum: KeyStateView) -> KeyStateView {',
  '  KeyStateView { ..datum, seq: 1, native_sn: 1 }',
  '}',
  '',
  'fn advance_evidence(bytes: ByteArray) -> AdvanceEvidence {',
  '  AdvanceEvidence {',
  '    event_bytes: bytes,',
  '    wit_cut: [],',
  '    wit_add: [],',
  '    ctrl_sigs: [],',
  '    wit_receipts: [],',
  '  }',
  '}',
  '',
  'fn rotation_binds(datum: KeyStateView, bytes: ByteArray) -> Bool {',
  '  advance_binding(rotated(datum), spelling(), advance_evidence(bytes)) == AdvanceEventValid',
  '}',
  '',
  'fn rotation_refused(datum: KeyStateView, bytes: ByteArray) -> Bool {',
  '  advance_binding(rotated(datum), spelling(), advance_evidence(bytes)) == AdvanceEventInvalid(',
  '    AEEventNotCanonical,',
  '  )',
  '}',
  '',
].join('\n');
const tests = fixtureRows.map((r) => {
  const n = name(r.id);
  const datum = datums[r.datum].aiken + '()';
  const bytes = `pub const ${n}_bytes: ByteArray =\n  #"${r.raw_hex}"\n`;
  const fn = r.path === 'registration' ? (r.expected === 'accept' ? 'registered' : 'registration_refused') : (r.expected === 'accept' ? 'rotation_binds' : 'rotation_refused');
  const verb = r.expected === 'accept' ? 'binds' : 'is_refused';
  return bytes + `\ntest ${n}_${verb}() {\n  ${fn}(${datum}, ${n}_bytes)\n}\n`;
});
const text = header + '\n' + tests.join('\n') + `// ${fixtureRows.length} named cases\n`;
if (process.argv.includes('--check')) {
  if (readFileSync(fixtureTarget, 'utf8') !== fixture || readFileSync(testTarget, 'utf8') !== text) {
    console.error('the threshold spelling rows drift from their generator');
    process.exit(1);
  }
  console.log('the threshold spelling rows match their generator (' + fixtureRows.length + ' cases)');
} else {
  writeFileSync(fixtureTarget, fixture);
  writeFileSync(testTarget, text);
}
