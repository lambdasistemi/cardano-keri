#!/usr/bin/env node
// The advance journeys of #591: the Plutus Data (spent datum, successor datum, evidence, fact) of R01, the ordinary
// rotation, and R17, the abandonment rotation, each with its own predecessor inception, in the schema of
// advance-split-cases.json on the December wire (the current keys of a datum are their qualified texts, the evidence
// has five fields: the signed bytes, the witness cuts and additions, the controller signatures and the receipts).
//
//   node scripts/january-591-vectors.mjs            # write
//   node scripts/january-591-vectors.mjs --check    # exit 1 when it drifts
//
// Input: offchain/test/keri-fixtures/fixtures/january-591/{R01,R17}: the exact signed bytes and keripy's attachments.
// Independent controls, before anything is written: the evidence bytes of the predicate input are the signed bytes of
// rotation.json; each indexed signature verifies (Ed25519) over those bytes under the key at its index; the successor
// commitments and threshold are those the signed event declares (`n`, `nt`); the spent commitments are those the
// predecessor inception declares; the receipt list is empty.
import { createPublicKey, verify } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { root } from './application-support.mjs';

const dir = join(root, 'offchain/test/keri-fixtures/fixtures/january-591');
const target = join(root, 'offchain/test/keri-fixtures/fixtures/january-591-cases.json');
const expectedTarget = join(root, 'onchain/lib/cardano_keri/checkpoint/january_591_expected.ak');

const I = (i) => ({ i });
const B = (b) => ({ b });
const L = (l) => ({ l });
const C = (c, f) => ({ c, f });
const hexOf = (buf) => Buffer.from(buf).toString('hex');
const unreduced = (n) => C(0, [I(n)]);

// a qb64 primitive of one code character: the code character is the padding of a 33-byte value
const qb64 = (text) => {
  const raw = Buffer.from('A' + text.slice(1), 'base64url');
  if (raw.length !== 33 || raw[0] !== 0) throw new Error('not a one-character-code primitive: ' + text);
  return raw.subarray(1);
};

// the exact 44 character qualified text of a raw key (code D), as bytes
const qualifiedHex = (rawHex) => {
  const raw = Buffer.from(rawHex, 'hex');
  const text = 'D' + Buffer.concat([Buffer.from([0]), raw]).toString('base64url').slice(1);
  if (text.length !== 44) throw new Error('a key does not qualify to 44 characters');
  return Buffer.from(text, 'utf8').toString('hex');
};
// a rotation body with its version string stating the size of the bytes it is in: every body below is judged as signed
// bytes, so the size it declares is its own (the one thing the controls must not differ in)
const sized = (value) => {
  const bytes = Buffer.isBuffer(value) ? value : Buffer.from(value, 'utf8');
  const text = bytes.toString('latin1');
  const fixed = text.replace(/KERI10JSON[0-9a-f]{6}_/, 'KERI10JSON' + bytes.length.toString(16).padStart(6, '0') + '_');
  if (fixed === text && !/KERI10JSON/.test(text)) throw new Error('a body without a version string');
  return Buffer.from(fixed, 'latin1');
};

const ints = (s) => (s.trim() === '' ? [] : s.split(',').map((x) => Number(x.trim())));
const hexes = (s) => [...s.matchAll(/#"([0-9a-f]*)"/g)].map((m) => m[1]);
const pairs = (s) => [...s.matchAll(/\((\d+), #"([0-9a-f]+)"\)/g)].map((m) => [Number(m[1]), m[2]]);

const section = (text, start, end) => {
  const a = text.indexOf(start);
  const b = text.indexOf(end, a);
  if (a < 0 || b < 0) throw new Error('section ' + start);
  return text.slice(a, b);
};
const field = (s, name) => {
  const m = s.match(new RegExp(`\\n\\s*${name}: ([^\\n]*),\\n`));
  if (!m) throw new Error('field ' + name);
  return m[1];
};
const threshold = (s) => {
  const m = s.match(/^Unweighted\((\d+)\)$/);
  if (!m) throw new Error('threshold ' + s);
  return Number(m[1]);
};

const build = (name) => {
  const base = join(dir, name);
  const rotationText = readFileSync(join(base, 'rotation.json'), 'utf8');
  const rotation = JSON.parse(rotationText);
  const inception = JSON.parse(readFileSync(join(base, 'predecessor-icp.json'), 'utf8'));
  const ak = readFileSync(join(base, 'aiken-advance-input.ak'), 'utf8');
  const spentS = section(ak, 'let spent', 'let new');
  const newS = section(ak, 'let new', 'let e =');
  const evS = section(ak, 'let e =', 'let v =');

  // the signed bytes are the evidence's bytes
  const eventBytes = hexes(field(evS, 'event_bytes'))[0];
  if (eventBytes !== hexOf(Buffer.from(rotationText, 'utf8'))) throw new Error(name + ': evidence bytes are not the signed rotation');

  const curKeys = rotation.k.map((k) => hexOf(qb64(k)));
  const nextKeys = rotation.n.map((n) => hexOf(qb64(n)));
  const spentNext = inception.n.map((n) => hexOf(qb64(n)));
  const spentKeys = inception.k.map((k) => hexOf(qb64(k)));
  const sameLists = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
  if (!sameLists(hexes(field(newS, 'cur_keys')), curKeys)) throw new Error(name + ': revealed keys');
  if (!sameLists(hexes(field(newS, 'next_keys')), nextKeys)) throw new Error(name + ': successor commitments');
  if (!sameLists(hexes(field(spentS, 'next_keys')), spentNext)) throw new Error(name + ': spent commitments');
  const nextThreshold = Number(rotation.nt);
  if (threshold(field(newS, 'next_threshold')) !== nextThreshold) throw new Error(name + ': successor threshold');
  if (threshold(field(spentS, 'next_threshold')) !== Number(inception.nt)) throw new Error(name + ': spent threshold');
  const curThreshold = Number(rotation.kt);
  if (threshold(field(newS, 'cur_threshold')) !== curThreshold) throw new Error(name + ': signing threshold');
  if (field(evS, 'wit_receipts') !== '[]') throw new Error(name + ': the receipt list must be empty');

  // each indexed signature verifies under the key at its index over the signed bytes
  const sigs = pairs(field(evS, 'ctrl_sigs'));
  const spki = (raw) => Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(raw, 'hex')]);
  for (const [index, sig] of sigs) {
    const ok = verify(null, Buffer.from(eventBytes, 'hex'), createPublicKey({ key: spki(curKeys[index]), format: 'der', type: 'spki' }), Buffer.from(sig, 'hex'));
    if (!ok) throw new Error(name + ': signature ' + index + ' does not verify');
  }
  if (sigs.length !== curThreshold) throw new Error(name + ': expected every key to sign');

  // the keys of the datums are the qualified texts the signed event spells
  curKeys.forEach((k, i) => { if (qualifiedHex(k) !== hexOf(Buffer.from(rotation.k[i], 'utf8'))) throw new Error(name + ': key ' + i + ' is not the qualified text of the event'); });
  const evidence = C(0, [
    B(eventBytes),
    L(hexes(field(evS, 'wit_cut')).map(B)),
    L(hexes(field(evS, 'wit_add')).map(B)),
    L(sigs.map(([i, s]) => L([I(i), B(s)]))),
    L([]),
  ]);

  const keyMaterial = (keys, kt, next, nt) => C(0, [L(keys.map((k) => B(qualifiedHex(k)))), unreduced(kt), L(next.map(B)), unreduced(nt), L([]), I(0)]);
  const aid = Buffer.from(inception.i, 'ascii').toString('hex');
  const live = (sn, epoch, frozen, keys) =>
    C(1, [C(0, [B(aid), I(sn), I(epoch), C(0, []), C(frozen ? 1 : 0, []), I(1795490558000), B('60' + 'aa'.repeat(28)), C(0, []), keys])]);
  const spentKeysMaterial = keyMaterial(spentKeys, Number(inception.kt), spentNext, Number(inception.nt));
  const newKeysMaterial = keyMaterial(curKeys, curThreshold, nextKeys, nextThreshold);
  const fact = C(0, [B(eventBytes), L(curKeys.map(B)), unreduced(curThreshold), L([]), I(0), L(spentNext.map(B)), unreduced(Number(inception.nt)),
    L(sigs.map(([i, s]) => L([I(i), B(s)]))), L([])]);
  // what a structural read of the signed body must give: decoded by JSON.parse and located by indexOf, not by the
  // code under test
  const ntString = typeof rotation.nt === 'string';
  const ntValue = ntString ? rotation.nt : JSON.stringify(rotation.nt);
  const projection = { body: eventBytes, ntValue, nValues: rotation.n, aid: aid, aidRaw: hexOf(qb64(inception.i)), curKeys, curThreshold, nextKeys, nextThreshold, spentNext, spentThreshold: Number(inception.nt), sigs };
  const result = {
    txid: 'd1'.repeat(32),
    index: 0,
    aid: inception.i,
    oldDatum: live(0, 0, false, spentKeysMaterial),
    newDatum: live(1, 1, false, newKeysMaterial),
    frozenOld: live(0, 0, true, spentKeysMaterial),
    evidence,
    freezePayload: C(0, [newKeysMaterial, I(1), evidence]),
    fact,
    expect: { nextKeys, nextThreshold, spentNextKeys: spentNext },
  };
  result.projection = projection;
  return result;
};

// The rotation body of R01 with a seal that spells the abandonment fields: its top-level `nt` and `n` declare two
// commitments and threshold 2, and a nested object of `a` spells `"nt":"0","n":[],"bt":"0"` in compact form.
const crafted = (() => {
  const text = readFileSync(join(dir, 'R01/rotation.json'), 'utf8');
  const seal = '{"nt":"0","n":[],"bt":"0"}';
  const body = text.replace('"a":[]}', '"a":[' + seal + ']}');
  if (body === text) throw new Error('the seal was not placed');
  const size = body.length.toString(16).padStart(6, '0');
  const sized = body.replace(/KERI10JSON[0-9a-f]{6}_/, 'KERI10JSON' + size + '_');
  return { body: sized };
})();

// Two bodies outside the supported profile: a space after a colon, and a second `nt` after `n`.
const outsideProfile = (() => {
  const text = readFileSync(join(dir, 'R01/rotation.json'), 'utf8');
  const spaced = text.replace('"nt":"2"', '"nt": "2"');
  const repeated = text.replace('],"bt":"0"', '],"nt":"0","bt":"0"');
  if (spaced === text || repeated === text) throw new Error('profile controls were not placed');
  return { spaced, repeated };
})();

// Framing controls of the whole body: a repeated top-level declaration after `a`, an `a` that is not closed, a second
// closing brace, and (valid) a seal whose string holds an escaped quote.
const framing = (() => {
  const text = readFileSync(join(dir, 'R01/rotation.json'), 'utf8');
  const variant = (replacement) => {
    const body = text.replace('"a":[]}', replacement);
    if (body === text) throw new Error('framing control was not placed');
    return body;
  };
  return {
    trailingPair: variant('"a":[],"nt":"0","n":[]}'),
    unbalanced: variant('"a":[}'),
    trailingBrace: variant('"a":[]}}'),
    escapedSeal: variant('"a":[{"x":"q\\"r"}]}'),
  };
})();

// Scalar controls of the final value: valid numbers and escapes, and matched malformed ones. The value is the whole of `a`.
const scalars = (() => {
  const text = readFileSync(join(dir, 'R01/rotation.json'), 'utf8');
  const value = (v) => {
    const body = text.replace('"a":[]}', '"a":' + v + '}');
    if (body === text) throw new Error('scalar control was not placed');
    return body;
  };
  // one malformed scalar as the sole member of an item of the anchor array
  const item = (v) => value('[' + v + ']');
  return {
    validNumbers: value('[{"n":-1.5e+3,"m":0,"k":10,"j":-0}]'),
    validEscapes: value('["\\u00e9\\n\\"\\\\\\/"]'),
    minusOnly: item('-'),
    fractionWithoutDigits: item('1.'),
    exponentWithoutDigits: item('1e+'),
    signedPoint: item('-.5'),
    leadingZero: item('01'),
    invalidEscape: item('"\\x"'),
    shortUnicodeEscape: item('"\\u12"'),
    rawControl: item('"a\u0001b"'),
  };
})();

// Text controls of the compact JSON profile: raw UTF-8 in the final value (its strings, member names and nested values) and in the
// strings that precede it. The bodies are built from bytes: a malformed encoding cannot be spelled as a JavaScript string.
const encodings = (() => {
  const base = readFileSync(join(dir, 'R01/rotation.json'), 'utf8');
  const marker = '"a":[]}';
  const at = base.indexOf(marker);
  if (at < 0) throw new Error('text control was not placed');
  const bytes = (...parts) => Buffer.concat(parts.map((x) => (typeof x === 'string' ? Buffer.from(x, 'utf8') : Buffer.from(x))));
  const last = (...value) => bytes(base.slice(0, at) + '"a":', ...value, '}');
  const inFirstDigest = (...inserted) => {
    const open = '"n":["';
    const where = base.indexOf(open);
    if (where < 0) throw new Error('prefix text control was not placed');
    const start = where + open.length + 4;
    return bytes(base.slice(0, start), ...inserted, base.slice(start));
  };
  // every length and boundary of well-formed UTF-8, as one string
  const wellFormed = [[0xc2, 0x80], [0xdf, 0xbf], [0xe0, 0xa0, 0x80], [0xed, 0x9f, 0xbf], [0xee, 0x80, 0x80], [0xef, 0xbf, 0xbf], [0xf0, 0x90, 0x80, 0x80], [0xf4, 0x8f, 0xbf, 0xbf]];
  const malformed = {
    isolatedContinuation: [0x80],
    isolatedLastContinuation: [0xbf],
    overlongTwo: [0xc0, 0x80],
    overlongTwoLast: [0xc1, 0xbf],
    truncatedTwo: [0xc3],
    truncatedThree: [0xe2, 0x82],
    overlongThree: [0xe0, 0x80, 0x80],
    surrogate: [0xed, 0xa0, 0x80],
    overlongFour: [0xf0, 0x80, 0x80, 0x80],
    abovePlane: [0xf4, 0x90, 0x80, 0x80],
    leadFive: [0xf5, 0x80, 0x80, 0x80],
    leadFe: [0xfe],
    leadFf: [0xff],
    badContinuation: [0xc3, 0x28],
  };
  const last_ = (value) => last(value);
  return {
    valid: last('["', 'é€😀', '"]'),
    validNames: last('[{"', 'é€😀', '":"', 'é', '"}]'),
    validBoundaries: last('[{"k":"', ...wellFormed.map((b) => Buffer.from(b)), '"}]'),
    malformedValues: Object.values(malformed).map((b) => last('["a', Buffer.from(b), 'b"]')),
    malformedName: last('[{"a', Buffer.from(malformed.isolatedContinuation), '":1}]'),
    malformedSurrogateName: last('[{"', Buffer.from(malformed.surrogate), '":1}]'),
    malformedNested: last('[["a', Buffer.from(malformed.isolatedContinuation), '"]]'),
    prefixValid: inFirstDigest('é'),
    prefixMalformed: Object.values(malformed).map((b) => inFirstDigest(Buffer.from(b))),
  };
})();

// Independent control: a strict UTF-8 decoder accepts every valid body and refuses every malformed one, so the controls are what they
// claim to be before any validator reads them.
{
  const strict = new TextDecoder('utf-8', {fatal: true});
  const decodes = (buf) => { try { strict.decode(buf); return true; } catch { return false; } };
  const valid = [encodings.valid, encodings.validNames, encodings.validBoundaries, encodings.prefixValid];
  const malformed = [...encodings.malformedValues, encodings.malformedName, encodings.malformedSurrogateName, encodings.malformedNested, ...encodings.prefixMalformed];
  if (!valid.every(decodes)) throw new Error('a valid text control is not valid UTF-8');
  if (malformed.some(decodes)) throw new Error('a malformed text control is valid UTF-8');
}

// every body judged as signed bytes states its own size
for (const group of [framing, scalars, outsideProfile]) for (const key of Object.keys(group)) group[key] = sized(group[key]);
crafted.body = sized(crafted.body).toString('utf8');
for (const key of Object.keys(encodings)) encodings[key] = Array.isArray(encodings[key]) ? encodings[key].map(sized) : sized(encodings[key]);

// Independent control of the scalar and framing bodies, by JSON.parse and not by the code under test: the valid ones
// parse as one rotation whose top-level declaration is R01's, the malformed or mis-framed ones do not parse; and every
// body states the size it has.
{
  const parses = (buf) => { try { return JSON.parse(Buffer.from(buf).toString('utf8')); } catch { return null; } };
  const r01Text = JSON.parse(readFileSync(join(dir, 'R01/rotation.json'), 'utf8'));
  for (const body of [scalars.validNumbers, scalars.validEscapes, framing.escapedSeal, Buffer.from(crafted.body, 'utf8')]) {
    const parsed = parses(body);
    if (!parsed || !Array.isArray(parsed.a) || parsed.nt !== r01Text.nt || parsed.n.join() !== r01Text.n.join()) throw new Error('a valid control does not parse as R01 with a sealed anchor');
  }
  for (const body of [scalars.minusOnly, scalars.fractionWithoutDigits, scalars.exponentWithoutDigits, scalars.signedPoint, scalars.leadingZero, scalars.invalidEscape, scalars.shortUnicodeEscape, scalars.rawControl, framing.unbalanced, framing.trailingBrace]) {
    if (parses(body)) throw new Error('a malformed control parses as JSON');
  }
  // the two that repeat a declaration are valid JSON with a repeated key, which no canonical rotation has
  for (const body of [framing.trailingPair, outsideProfile.repeated]) {
    if ((Buffer.from(body).toString('utf8').match(/"nt":/g) || []).length < 2) throw new Error('a repeat control does not repeat nt');
  }
  const everyBody = [crafted.body, ...Object.values(framing), ...Object.values(scalars), ...Object.values(outsideProfile), ...Object.values(encodings).flat()].map((b) => Buffer.from(b));
  for (const body of everyBody) {
    const declared = parseInt(/KERI10JSON([0-9a-f]{6})_/.exec(body.toString('latin1'))[1], 16);
    if (declared !== body.length) throw new Error('a body does not state its own size');
  }
}

const r01 = build('R01');
const r17 = build('R17');
const projections = { r01: r01.projection, r17: r17.projection };
delete r01.projection;
delete r17.projection;
const out = {
  text_pair: { valid: hexOf(encodings.validBoundaries), malformed: hexOf(encodings.malformedValues[0]) },
  scalar_pair: { valid: Buffer.from(scalars.validNumbers, 'utf8').toString('hex'), malformed: Buffer.from(scalars.minusOnly, 'utf8').toString('hex') },
  trailing_pair: { body: Buffer.from(framing.trailingPair, 'utf8').toString('hex') },
  nested_seal: { body: Buffer.from(crafted.body, 'utf8').toString('hex') },
  _provenance:
    'R01 and R17 of offchain/test/keri-fixtures/fixtures/january-591: each rotation with its own predecessor inception, the exact signed bytes, indexed controller signatures and an empty receipt list. Generated by scripts/january-591-vectors.mjs.',
  r01,
  r17,
};
const text = JSON.stringify(out, null, 1) + '\n';

// the structural expectations as an Aiken module, for the validators' own tests
const aikenText = (t) => JSON.stringify(t);
const aikenList = (xs) => xs;
// a constant as `aiken fmt` lays it out: on one line when it fits in 80 columns, else after the `=` on a line of its own
// (a list, one element per line, when it does not fit there either)
const constant = (name, type, value) => {
  const head = `pub const ${name}: ${type} =`;
  const inline = Array.isArray(value) ? '[' + value.join(', ') + ']' : value;
  if ((head + ' ' + inline).length <= 80) return head + ' ' + inline;
  if (Array.isArray(value) && ('  ' + inline).length > 80) return head + '\n  [\n' + value.map((v) => '    ' + v + ',').join('\n') + '\n  ]';
  return head + '\n  ' + inline;
};
const expectedFor = (name) => {
  const q = projections[name];
  const pairsOf = q.sigs.map(([i, sig]) => '(\n      ' + i + ',\n      #"' + sig + '",\n    )');
  return [
    constant(`${name}_body`, 'ByteArray', '#"' + q.body + '"'),
    constant(`${name}_aid`, 'ByteArray', '#"' + q.aid + '"'),
    constant(`${name}_aid_raw`, 'ByteArray', '#"' + q.aidRaw + '"'),
    constant(`${name}_cur_keys`, 'List<ByteArray>', q.curKeys.map((k) => '#"' + k + '"')),
    constant(`${name}_cur_texts`, 'List<ByteArray>', q.curKeys.map((k) => '#"' + qualifiedHex(k) + '"')),
    constant(`${name}_cur_threshold`, 'Int', String(q.curThreshold)),
    constant(`${name}_next_keys`, 'List<ByteArray>', q.nextKeys.map((k) => '#"' + k + '"')),
    constant(`${name}_next_threshold`, 'Int', String(q.nextThreshold)),
    constant(`${name}_spent_next_keys`, 'List<ByteArray>', q.spentNext.map((k) => '#"' + k + '"')),
    constant(`${name}_spent_next_threshold`, 'Int', String(q.spentThreshold)),
    constant(`${name}_ctrl_sigs`, 'List<(Int, ByteArray)>', pairsOf),
  ].join('\n\n');
};
const expectedText = [
  '//// The signed rotation bodies of #591 (R01 and R17) with what each declares, read by scripts/january-591-vectors.mjs from',
  '//// the exact signed bytes (JSON.parse), not by the validators; and the controls on those bodies (each states its own',
  '//// size). Generated: do not edit.',
  '',
  expectedFor('r01'),
  '',
  expectedFor('r17'),
  '',
  constant('nested_seal_body', 'ByteArray', '#"' + Buffer.from(crafted.body, 'utf8').toString('hex') + '"'),
  '',
  constant('spaced_body', 'ByteArray', '#"' + Buffer.from(outsideProfile.spaced, 'utf8').toString('hex') + '"'),
  '',
  constant('trailing_pair_body', 'ByteArray', '#"' + Buffer.from(framing.trailingPair, 'utf8').toString('hex') + '"'),
  '',
  constant('unbalanced_a_body', 'ByteArray', '#"' + Buffer.from(framing.unbalanced, 'utf8').toString('hex') + '"'),
  '',
  constant('trailing_brace_body', 'ByteArray', '#"' + Buffer.from(framing.trailingBrace, 'utf8').toString('hex') + '"'),
  '',
  constant('escaped_seal_body', 'ByteArray', '#"' + Buffer.from(framing.escapedSeal, 'utf8').toString('hex') + '"'),
  '',
  constant('valid_numbers_body', 'ByteArray', '#"' + Buffer.from(scalars.validNumbers, 'utf8').toString('hex') + '"'),
  '',
  constant('valid_escapes_body', 'ByteArray', '#"' + Buffer.from(scalars.validEscapes, 'utf8').toString('hex') + '"'),
  '',
  constant('minus_only_body', 'ByteArray', '#"' + Buffer.from(scalars.minusOnly, 'utf8').toString('hex') + '"'),
  '',
  constant('fraction_without_digits_body', 'ByteArray', '#"' + Buffer.from(scalars.fractionWithoutDigits, 'utf8').toString('hex') + '"'),
  '',
  constant('exponent_without_digits_body', 'ByteArray', '#"' + Buffer.from(scalars.exponentWithoutDigits, 'utf8').toString('hex') + '"'),
  '',
  constant('signed_point_body', 'ByteArray', '#"' + Buffer.from(scalars.signedPoint, 'utf8').toString('hex') + '"'),
  '',
  constant('leading_zero_body', 'ByteArray', '#"' + Buffer.from(scalars.leadingZero, 'utf8').toString('hex') + '"'),
  '',
  constant('invalid_escape_body', 'ByteArray', '#"' + Buffer.from(scalars.invalidEscape, 'utf8').toString('hex') + '"'),
  '',
  constant('short_unicode_escape_body', 'ByteArray', '#"' + Buffer.from(scalars.shortUnicodeEscape, 'utf8').toString('hex') + '"'),
  '',
  constant('raw_control_body', 'ByteArray', '#"' + Buffer.from(scalars.rawControl, 'utf8').toString('hex') + '"'),
  '',
  constant('valid_text_body', 'ByteArray', '#"' + hexOf(encodings.valid) + '"'),
  '',
  constant('valid_text_names_body', 'ByteArray', '#"' + hexOf(encodings.validNames) + '"'),
  '',
  constant('valid_text_boundaries_body', 'ByteArray', '#"' + hexOf(encodings.validBoundaries) + '"'),
  '',
  constant('malformed_text_bodies', 'List<ByteArray>', [...encodings.malformedValues, encodings.malformedName, encodings.malformedSurrogateName, encodings.malformedNested].map((b) => '#"' + hexOf(b) + '"')),
  '',
  constant('prefix_valid_text_body', 'ByteArray', '#"' + hexOf(encodings.prefixValid) + '"'),
  '',
  constant('prefix_malformed_text_bodies', 'List<ByteArray>', encodings.prefixMalformed.map((b) => '#"' + hexOf(b) + '"')),
  '',
  constant('repeated_nt_body', 'ByteArray', '#"' + Buffer.from(outsideProfile.repeated, 'utf8').toString('hex') + '"'),
  '',
].join('\n');
if (process.argv.includes('--check')) {
  if (readFileSync(target, 'utf8') !== text || readFileSync(expectedTarget, 'utf8') !== expectedText) {
    console.error('january-591-cases.json or january_591_expected.ak drifts from the fixtures');
    process.exit(1);
  }
  console.log('january-591-cases.json and january_591_expected.ak match the fixtures');
} else {
  writeFileSync(target, text);
  writeFileSync(expectedTarget, expectedText);
  console.log('wrote ' + target + ' and ' + expectedTarget);
}
