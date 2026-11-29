#!/usr/bin/env node
// The rival path: the enforcement binder reads a rotation the way the registration and advance binders do. Every position is
// derived from the event, the evidence's offsets must be those positions, the spellings of the sequence number, the thresholds
// and the witness threshold must denote the evidence's values, and the rest of the event (the witness lists, the anchor, the
// closing brace) must be complete. The rows: honest events in several spellings, offsets that point elsewhere, values that
// differ from the event, and changes elsewhere in the event. The Aiken tests are generated.
//
//   node scripts/rival-binder-rows.mjs            # write the fixture and the tests
//   node scripts/rival-binder-rows.mjs --check    # exit 1 when either drifts
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fixtures = join(root, 'offchain/test/keri-fixtures/fixtures');
const fixtureTarget = join(fixtures, 'rival_binder_rows.json');
const testTarget = join(root, 'onchain/lib/cardano_keri/checkpoint/rival_binder_rows_tests.ak');

const baseRow = JSON.parse(readFileSync(join(fixtures, 'inv_bind_grammar_frozen.json'), 'utf8')).rows.find((r) => r.id === 'OBJ-1');
const base = JSON.parse(Buffer.from(baseRow.raw_hex, 'hex').toString('utf8'));
const raw = (qb64) => Buffer.from(Buffer.from('A' + qb64.slice(1), 'base64url')).subarray(1);
const hex = (b) => Buffer.from(b).toString('hex');
const hex6 = (n) => n.toString(16).padStart(6, '0');
const other = Buffer.alloc(32, 0xee);

// the event of the rival rotation: the fields in the order keripy writes them; `parts` replace what a row changes
const event = (parts = {}) => {
  const p = { t: '"rot"', d: JSON.stringify(base.d), i: JSON.stringify(base.i), s: '"1"', p: JSON.stringify(base.n[0]), kt: '"2"', k: JSON.stringify(base.k),
    nt: '"2"', n: JSON.stringify(base.n), bt: '"0"', br: '[]', ba: '[]', a: '[]', tail: '}', ...parts };
  const text = (size) => `{"v":"KERI10JSON${hex6(size)}_","t":${p.t},"d":${p.d},"i":${p.i},"s":${p.s},"p":${p.p},"kt":${p.kt},"k":${p.k},"nt":${p.nt},"n":${p.n},"bt":${p.bt},"br":${p.br},"ba":${p.ba},"a":${p.a}${p.tail}`;
  return Buffer.from(text(Buffer.byteLength(text(0))), 'utf8');
};
// where the content of each field starts (a string's content, a number's or an array's first byte), found in the bytes of an honest event
const positions = (bytes, p = {}) => {
  const text = bytes.toString('utf8');
  const after = (key) => { const at = text.indexOf(`"${key}":`) + key.length + 3; return at; };
  const content = (key) => { const at = after(key); return text[at] === '"' ? at + 1 : at; };
  const items = (key, count) => { const at = after(key); return Array.from({ length: count }, (_, i) => at + 2 + i * 47); };
  return { off_t: content('t'), off_i: content('i'), off_s: content('s'), off_d: content('d'), off_k: items('k', 3), off_kt: content('kt'),
    off_n: items('n', 3), off_nt: content('nt'), off_bt: content('bt') };
};
const values = { native_sn: 1, said: raw(base.d), aid: raw(base.i), keys: base.k.map(raw), next: base.n.map(raw), cur: 2, next_t: 2, toad: 0 };

const rows = [];
const add = (id, note, expected, bytes, over = {}, offs = {}) => rows.push({ id, note, expected, bytes, over, offs });
// honest events, in the spellings keripy admits
add('RV-1', 'the canonical rotation', 'valid', event());
add('RV-2', 'kt and nt as JSON numbers', 'valid', event({ kt: '2', nt: '2' }));
add('RV-3', 'kt and nt with a sign, a prefix, a tab and padding', 'valid', event({ kt: '"+0x2"', nt: '" \\t2 "' }));
add('RV-4', 'the sequence number as a number and the witness threshold with a prefix and an underscore', 'valid', event({ s: '1', bt: '"0x_0"' }));
add('RV-5', 'the sequence number with leading zeros and the witness threshold with a minus sign', 'valid', event({ s: '"01"', bt: '"-0"' }));
add('RV-6', 'witnesses to cut and to add and an anchor', 'valid', event({ br: '["BDNFWz8AsxHPcZFy7tIswi1cYEG96zmZQVkdz8gQIdzI"]', ba: '[]', a: '[{"i":"x","s":"0","d":"y"}]' }));
// a spelling that denotes another value or none
add('RV-10', 'kt of another value', 'EE6', event({ kt: '"3"' }));
add('RV-11', 'nt of another value, as a number', 'EE8', event({ nt: '3' }));
add('RV-12', 'a decimal point in kt', 'EE6', event({ kt: '"2.0"' }));
add('RV-13', 'a digit written as an escape in nt', 'EE8', event({ nt: '"\\u0032"' }));
add('RV-16', 'a no-break space before the digit of kt', 'EE6', event({ kt: '"\u00a02"' }));
add('RV-17', 'an Arabic-Indic digit as nt', 'EE8', event({ nt: '"\u0662"' }));
add('RV-18', 'the ASCII twin of RV-16: a space before the digit of kt', 'valid', event({ kt: '" 2"' }));
add('RV-14', 'the sequence number of another value', 'EE3', event({ s: '"2"' }));
add('RV-15', 'the witness threshold of another value', 'EE9', event({ bt: '"1"' }));
// offsets that point elsewhere than the field is
const honest = event();
const hp = positions(honest);
const shift = (key, by = 1) => ({ [key]: hp[key] + by });
add('RV-20', 'the type offset one byte late', 'EE1', honest, {}, shift('off_t'));
add('RV-21', 'the identifier offset one byte late', 'EE2', honest, {}, shift('off_i'));
add('RV-22', 'the sequence offset one byte late', 'EE3', honest, {}, shift('off_s'));
add('RV-23', 'the digest offset one byte late', 'EE4', honest, {}, shift('off_d'));
add('RV-24', 'the first current key offset one byte late', 'EE5', honest, {}, { off_k: [hp.off_k[0] + 1, hp.off_k[1], hp.off_k[2]] });
add('RV-25', 'the current threshold offset at its opening quote', 'EE6', honest, {}, shift('off_kt', -1));
add('RV-26', 'the third next key offset one byte early', 'EE7', honest, {}, { off_n: [hp.off_n[0], hp.off_n[1], hp.off_n[2] - 1] });
add('RV-27', 'the next threshold offset one byte late', 'EE8', honest, {}, shift('off_nt'));
add('RV-28', 'the witness threshold offset one byte late', 'EE9', honest, {}, shift('off_bt'));
add('RV-29', 'one next key offset missing', 'EE7', honest, {}, { off_n: [hp.off_n[0], hp.off_n[1]] });
// values that differ from what the event says
add('RV-30', 'a current threshold of another value in the evidence', 'EE6', honest, { cur: 3 });
add('RV-31', 'a next threshold of another value in the evidence', 'EE8', honest, { next_t: 3 });
add('RV-32', 'a sequence number of another value in the evidence', 'EE3', honest, { native_sn: 2 });
add('RV-33', 'a witness threshold of another value in the evidence', 'EE9', honest, { toad: 1 });
add('RV-34', 'another current key in the evidence', 'EE5', honest, { keys: [other, values.keys[1], values.keys[2]] });
add('RV-35', 'another next key in the evidence', 'EE7', honest, { next: [values.next[0], other, values.next[2]] });
add('RV-36', 'another digest in the evidence', 'EE4', honest, { said: other });
add('RV-37', 'another identifier in the evidence', 'EE2', honest, { aid: other });
// changes elsewhere in the event, offsets and values honest
add('RV-40', 'another event type', 'EE1', event({ t: '"ixn"' }));
add('RV-41', 'a prior digest that is not a digest', 'EE10', event({ p: '"Dxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"' }));
add('RV-42', 'the witnesses to cut are not an array', 'EE10', event({ br: '0' }));
add('RV-43', 'the witnesses to add are an object', 'EE10', event({ ba: '{}' }));
add('RV-44', 'the anchor is not an array', 'EE10', event({ a: '"x"' }));
add('RV-45', 'a field after the anchor', 'EE10', event({ tail: ',"x":1}' }));
add('RV-46', 'no closing brace', 'EE10', event({ tail: '' }));
add('RV-47', 'a byte after the closing brace', 'EE10', event({ tail: '} ' }));
add('RV-48', 'the anchor is an unterminated array', 'EE10', event({ a: '[' }));

const fixtureRows = rows.map((r) => {
  const offs = { ...positions(r.bytes), ...r.offs };
  const v = { ...values, ...r.over };
  return { id: r.id, note: r.note, expected: r.expected, raw_hex: hex(r.bytes), sha256: createHash('sha256').update(r.bytes).digest('hex'), offsets: offs,
    values: { native_sn: v.native_sn, said: hex(v.said), aid: hex(v.aid), keys: v.keys.map(hex), next: v.next.map(hex), cur: v.cur, next_t: v.next_t, toad: v.toad } };
});
// RV-48 and RV-45 and friends are built from the text, so their offsets are the honest ones of the text; a row that cannot be located keeps the honest one
const fixture = JSON.stringify({ note: 'rival rotations bound by bind_enforcement_evidence: honest spellings, misdirected offsets, values that differ from the event, and changes elsewhere in the event', rows: fixtureRows }, null, 2) + '\n';

const list = (items) => '[' + items.join(', ') + ']';
const code = { valid: 'EnforcementBindingValid', EE1: 'EE1EventTypeMismatch', EE2: 'EE2AidMismatch', EE3: 'EE3SequenceMismatch', EE4: 'EE4SaidMismatch', EE5: 'EE5RevealedKeysMismatch', EE6: 'EE6CurThresholdMismatch', EE7: 'EE7NextKeysMismatch', EE8: 'EE8NextThresholdMismatch', EE9: 'EE9ToadMismatch', EE10: 'EE10EventNotComplete' };
const name = (id) => 'rival_' + id.toLowerCase().replace(/[^a-z0-9]+/g, '_');
const header = [
  '//// INV-BIND: the rival path. The enforcement binder derives every position from the rotation, requires the evidence\'s offsets to be',
  '//// those positions, reads the spellings of the sequence number, the thresholds and the witness threshold where they stand, requires',
  '//// the decoded values to be the evidence\'s, and requires the rest of the event to be complete. Generated by',
  '//// scripts/rival-binder-rows.mjs: do not edit.',
  '',
  'use cardano_keri/checkpoint/enforcement.{',
  '  EE10EventNotComplete, EE1EventTypeMismatch, EE2AidMismatch,',
  '  EE3SequenceMismatch, EE4SaidMismatch, EE5RevealedKeysMismatch,',
  '  EE6CurThresholdMismatch, EE7NextKeysMismatch, EE8NextThresholdMismatch,',
  '  EE9ToadMismatch, EnforcementBindingInvalid, EnforcementBindingValid,',
  '  EnforcementEvidence, bind_enforcement_evidence,',
  '}',
  'use cardano_keri/checkpoint/threshold.{Unweighted}',
  '',
  'fn binds(aid: ByteArray, evidence: EnforcementEvidence) -> Bool {',
  '  when bind_enforcement_evidence(aid, evidence) is {',
  '    EnforcementBindingValid(_) -> True',
  '    EnforcementBindingInvalid(_) -> False',
  '  }',
  '}',
  '',
].join('\n');
const tests = fixtureRows.map((r) => {
  const n = name(r.id);
  const o = r.offsets, v = r.values;
  const keys = (items) => '[\n' + items.map((k) => `        #"${k}",\n`).join('') + '      ]';
  const ev = `EnforcementEvidence {
      event_bytes: ${n}_bytes,
      off_t: ${o.off_t},
      off_i: ${o.off_i},
      off_s: ${o.off_s},
      off_d: ${o.off_d},
      off_k: ${list(o.off_k)},
      off_kt: ${o.off_kt},
      off_n: ${list(o.off_n)},
      off_nt: ${o.off_nt},
      off_bt: ${o.off_bt},
      native_sn: ${v.native_sn},
      said: #"${v.said}",
      revealed_keys: ${keys(v.keys)},
      next_keys: ${keys(v.next)},
      cur_threshold: Unweighted(${v.cur}),
      next_threshold: Unweighted(${v.next_t}),
      toad: ${v.toad},
      ctrl_sigs: [],
      wit_sigs: [],
    }`;
  const aidHex = v.aid;
  const decl = `pub const ${n}_bytes: ByteArray =\n  #"${r.raw_hex}"\n`;
  const body = r.expected === 'valid'
    ? `test ${n}_binds() {\n  binds(\n    #"${aidHex}",\n    ${ev},\n  )\n}\n`
    : `test ${n}_is_refused_at_${r.expected.toLowerCase()}() {\n  bind_enforcement_evidence(\n    #"${aidHex}",\n    ${ev},\n  ) == EnforcementBindingInvalid(${code[r.expected]})\n}\n`;
  return decl + '\n' + body;
});
const text = header + '\n' + tests.join('\n') + `// ${fixtureRows.length} named cases\n`;
if (process.argv.includes('--check')) {
  if (readFileSync(fixtureTarget, 'utf8') !== fixture || readFileSync(testTarget, 'utf8') !== text) {
    console.error('the rival binder rows drift from their generator');
    process.exit(1);
  }
  console.log('the rival binder rows match their generator (' + fixtureRows.length + ' cases)');
} else {
  writeFileSync(fixtureTarget, fixture);
  writeFileSync(testTarget, text);
}
