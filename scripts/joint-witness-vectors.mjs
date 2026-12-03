// Materialize the Lean histories as signed KERI JSON. Identities in the
// abstract model name deterministic fixture keys. b3sum computes event SAIDs.
import { createHash, createPrivateKey, createPublicKey, sign } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';

const lean = JSON.parse(readFileSync(new URL('../lean/joint-witness-vectors.json', import.meta.url)));
const target = new URL('../offchain/test/keri-fixtures/fixtures/joint-witness.json', import.meta.url);
const dress = '#'.repeat(44);
const qualify = (code, raw) => code + Buffer.concat([Buffer.of(0), raw]).toString('base64url').slice(1);
const hex = raw => raw.toString('hex');
const digest = text => Buffer.from(execFileSync('b3sum', ['--no-names'], { input: text }).toString().trim(), 'hex');

function key(id) {
  const seed = createHash('sha256').update('cardano-keri/joint-witness/test/' + id).digest();
  const privateKey = createPrivateKey({
    key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]),
    format: 'der', type: 'pkcs8',
  });
  const raw = createPublicKey(privateKey).export({ format: 'der', type: 'spki' }).subarray(-32);
  return { privateKey, raw };
}

function encode(signed, old, previous) {
  const e = signed.event;
  const inception = e.kind === 'inception';
  const after = inception ? old : old.filter(w => !e.cuts.includes(w)).concat(e.adds);
  const witness = w => qualify('B', key(w).raw);
  const commitment = id => digest(qualify('D', key(id).raw));
  const body = {
    v: 'KERI10JSON000000_', t: inception ? 'icp' : 'rot', d: dress,
    i: previous?.aid ?? dress, s: e.sn.toString(16),
    ...(inception ? {} : { p: previous.said }),
    kt: e.threshold.count.required.toString(16), k: e.keys.map(id => qualify('D', key(id).raw)),
    nt: e.nextThreshold.count.required.toString(16), n: e.nextKeys.map(id => qualify('E', commitment(id))),
    bt: e.witnessThreshold.toString(16),
    ...(inception ? { b: after.map(witness), c: [] } : { br: e.cuts.map(witness), ba: e.adds.map(witness) }),
    a: [],
  };
  body.v = 'KERI10JSON' + JSON.stringify(body).length.toString(16).padStart(6, '0') + '_';
  body.d = qualify('E', digest(JSON.stringify(body)));
  if (inception) body.i = body.d;
  const bytes = Buffer.from(JSON.stringify(body));
  function indexed(signatures, roster) {
    return signatures.filter(s => roster.includes(s.signer)).map(s => {
      if (!s.verified) throw Error('unsupported primitive verification result');
      const message = s.event.eventDigest === e.eventDigest ? bytes : Buffer.from(
        encode({ event: s.event, receipts: [], signatures: [] }, old, previous).bytes, 'hex');
      return [roster.indexOf(s.signer), hex(sign(null, message, key(s.signer).privateKey))];
    });
  }
  return {
    aid: body.i, said: body.d, sn: e.sn, bytes: hex(bytes), witnesses: after,
    current: e.keys.map(id => hex(key(id).raw)), next: e.nextKeys.map(id => hex(commitment(id))),
    roster: after.map(id => hex(key(id).raw)), tally: e.witnessThreshold,
    cuts: e.cuts.map(id => hex(key(id).raw)), adds: e.adds.map(id => hex(key(id).raw)),
    controllers: indexed(signed.signatures, e.keys),
    incoming: indexed(signed.receipts, after), outgoing: inception ? [] : indexed(signed.receipts, old),
  };
}

function history(h) {
  if (h.inception) return [encode(h.inception.event, h.inception.witnesses)];
  const prefix = history(h.rotation.previous);
  const previous = prefix.at(-1);
  return [...prefix, encode(h.rotation.event, previous.witnesses, previous)];
}

const rows = lean.rotations.map(row => {
  const prefix = history(row.prior);
  return { name: row.name, faultBound: row.faultBound, ordinary: row.ordinary, advance: row.advance,
    replay: row.replay, events: [...prefix, encode(row.event, prefix.at(-1).witnesses, prefix.at(-1))] };
});
const inceptions = lean.inceptions.map(row => ({
  name: row.name, enroll: row.enroll, event: encode(row.event, row.roster),
}));
const output = JSON.stringify({ rotations: rows, inceptions }) + '\n';
if (process.argv.includes('--check')) {
  if (readFileSync(target, 'utf8') !== output) throw Error('joint witness fixtures drifted');
} else {
  writeFileSync(target, output);
}

// Aiken executes all three spending and minting purposes over the same row.
// Share equal event openings so the generated corpus stays readable.
const events = new Map();
const akHex = h => '#"' + h + '"';
const akList = (xs, f) => '[' + xs.map(f).join(', ') + ']';
const akReceipts = xs => akList(xs, ([i, sig]) => '(' + i + ', ' + akHex(sig) + ')');
function opening(e) {
  const identity = JSON.stringify(e);
  if (!events.has(identity)) events.set(identity, { name: 'opening_' + events.size, e });
  return events.get(identity).name;
}
const tests = rows.map(r => {
  const prefix = r.events.map(opening);
  const fn = r.name.replaceAll('-', '_');
  const step = i => 'witness_step(' + r.faultBound + ', ' + prefix[i-1] + ', ' + prefix[i] + ')';
  const unit = (name, expected, expression) =>
    'test ' + fn + '_' + name + '()' + (expected ? '' : ' fail') + ' {\n  ' + expression + '\n}';
  return [unit('advance', r.advance, step(prefix.length - 1)),
    ...(prefix.length > 2 ? [unit('prefix', r.replay, prefix.slice(1).map((_, i) => step(i+1)).join(' && '))] : [])];
}).flat();

function akEvent({name, e}) {
  return 'const ' + name + ': WitnessEvent = WitnessEvent {\n' +
    ['aid: "' + e.aid + '"', 'sn: ' + e.sn, 'raw: ' + akHex(e.bytes),
      ...['current', 'next', 'roster'].map(k => k + ': ' + akList(e[k], akHex)),
      'tally: ' + e.tally, ...['cuts', 'adds'].map(k => k + ': ' + akList(e[k], akHex)),
      ...['controllers', 'incoming', 'outgoing'].map(k => k + ': ' + akReceipts(e[k]))].join(',\n') + ',\n}';
}
for (const row of inceptions) {
  tests.push('test enroll_' + row.name.replaceAll('-', '_') + '()' + (row.enroll ? '' : ' fail') +
    ' {\n  witness_booking(' + opening(row.event) + ')\n}');
}
const ak = new URL('../onchain/validators/advance_split_tests.ak', import.meta.url);
const marker = '// Cases generated by scripts/joint-witness-vectors.mjs from the signed Lean histories.';
const existing = readFileSync(ak, 'utf8');
const manual = existing.split(marker)[0].trimEnd();
const source = [manual, marker, ...[...events.values()].map(akEvent), ...tests].join('\n\n') + '\n';
const formatted = execFileSync('aiken', ['fmt', '--stdin'], { input: source }).toString();
if (process.argv.includes('--check')) {
  if (existing !== formatted) throw Error('Aiken joint witness tests drifted');
} else {
  writeFileSync(ak, formatted);
}
