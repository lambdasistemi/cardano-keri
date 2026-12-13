#!/usr/bin/env node
// Generates the cross-language vectors of the attestation minting policy of checkpoint freshness (#731, slice 2):
//
//   onchain/lib/cardano_keri/freshness_mint_vectors.ak
//   offchain/test/Cardano/KERI/AID/Freshness/MintVectors.hs
//
//   node scripts/freshness-mint-vectors.mjs            # write both modules
//   node scripts/freshness-mint-vectors.mjs --check    # exit 1 when either drifts
//
// Rows come from sources that are neither the Aiken policy nor the Haskell counterpart:
//
// * oracle rows: every mint cell of simulator/freshness/corpus.json (the Lean `step`, run by FreshnessTraceDriver.lean)
//   whose result the chain decides, projected to concrete replies signed by deterministic test witness keys, a
//   checkpoint datum and a transaction. The expected verdict is the Lean's recorded result, through the mapping below.
// * real rows: the keripy replies of offchain/test/keri-fixtures/fixtures/ksn-sn0.cesr and ksn-sn1.cesr (a public
//   preprod test identifier, six witnesses), parsed here, their signatures verified here, their bodies rebuilt from
//   the parts here, before a row is written.
// * date and shape rows: written by hand; the expected value is arithmetic on the dates, never a library result.
//
// PROJECTION of the Lean model onto bytes:
//   witness w                  Ed25519 key of seed blake2b("cardano-keri freshness test witness " ++ w)
//   key k                      the current key `D` + base64url(0x00 ++ k as 32 bytes big-endian)
//   next key n, digest d       the next-key digest (raw) and the digest text `E` + ... of the same 32 bytes
//   threshold                  unweighted 1 for the current and the next keys; the model's threshold is `bt`/`toad`
//   time t                     2026-01-01T00:00:00Z + t seconds, microsecond text
//   checkpoint                 version 2 Live datum, `sn` = the checkpoint position, key material of the
//                              establishment event; held by one reference input beside a decoy
//   reply                      keripy `rpy` body of the reply's facts, signed by the witness; a reply the party does not
//                              hold carries a signature with one flipped byte
//   replies of a mint          sorted by the position of the witness in the checkpoint's list (the builder's order);
//                              a witness not in the list takes position 100 + w
//   carried facts              those of the first reply, in the cell's order
// MAPPING of the Lean refusals to the verdict of the chain (D11, D12):
//   expiredValidity            the transaction has no finite upper bound (an upper bound before `now` never reaches a
//                              script: the ledger refuses the transaction)
//   disagreeingReplies         holds by construction on chain: replies are rebuilt from one carried record, so a reply
//                              signed over other facts is not held; the chain verdict is replyNotHeld
//   replyNotHeld, no unheld reply listed   unlistedWitness: a reply at a position outside the list has no key to be
//                              judged against, so the chain reaches the position clause first
//   unwillingController        off chain: no row
// UPPER BOUND: the model's `upper` is the transaction's last valid instant: an inclusive finite bound U is U, an
//   exclusive one U - 1 ms; a reply dated after that instant is futureDated.
import { execFileSync } from 'node:child_process';
import { createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { blake2b, hex, stateName, unhex } from './application-support.mjs';
import { B, C, I, L, nameOf, ser } from './plutus-data.mjs';
import { loadCorpus } from '../simulator/freshness/suite.mjs';
import * as M from '../simulator/freshness/core.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const AIKEN_OUT = resolve(root, 'onchain/lib/cardano_keri/freshness_mint_vectors.ak');
const HASKELL_OUT = resolve(root, 'offchain/test/Cardano/KERI/AID/Freshness/MintVectors.hs');
const FIXTURES = resolve(root, 'offchain/test/keri-fixtures/fixtures');

// --- constants of the projection ------------------------------------------------------------------
const STATE_POLICY = new Uint8Array(28).fill(0xc3);
const APPLICATION_POLICY = new Uint8Array(28).fill(0xd4);
const ATTESTATION_POLICY = hex(new Uint8Array(28).fill(0xa7));
const SEED = { transactionId: '5e'.repeat(32), outputIndex: 1 };
const AID = 'E' + 'A'.repeat(43);
const BASE_MS = Date.UTC(2026, 0, 1);
const UNW1 = C(0, [I(1)]);
const be32 = (n) => unhex(BigInt(n).toString(16).padStart(64, '0'));
const ascii = (s) => hex(Buffer.from(s, 'ascii'));
const b64 = (bytes) => Buffer.from(bytes).toString('base64url');
const unb64 = (text) => new Uint8Array(Buffer.from(text, 'base64url'));
const qualify = (code, raw) => code + b64(Uint8Array.of(0, ...raw)).slice(1);
const rawOf = (text) => unb64('A' + text.slice(1)).subarray(1);
const hexInt = (n) => BigInt(n).toString(16);
const REGISTRY = hex(stateName(SEED, APPLICATION_POLICY));
const REPRESENTATIVE = hex(blake2b(ser(C(1, [C(0, [B(hex(STATE_POLICY)), B(REGISTRY)]), B(ascii(AID))])), 32));

// --- keys, dates, bodies --------------------------------------------------------------------------
const PKCS8 = unhex('302e020100300506032b657004220420');
const keyCache = new Map();
const keyOfSeed = (seed) => {
  const k = hex(seed);
  if (!keyCache.has(k)) {
    const priv = createPrivateKey({ key: Buffer.concat([PKCS8, seed]), format: 'der', type: 'pkcs8' });
    const spki = createPublicKey(priv).export({ format: 'der', type: 'spki' });
    const raw = new Uint8Array(spki.subarray(spki.length - 32));
    keyCache.set(k, { priv, raw, text: qualify('B', raw), sign: (msg) => new Uint8Array(sign(null, msg, priv)) });
  }
  return keyCache.get(k);
};
const witness = (w) => keyOfSeed(blake2b(Buffer.concat([Buffer.from('cardano-keri freshness test witness '), Uint8Array.of(w)]), 32));
const isoText = (ms, micro = 0) => {
  const iso = new Date(ms).toISOString();
  return `${iso.slice(0, 19)}.${iso.slice(20, 23)}${String(micro).padStart(3, '0')}+00:00`;
};
const timeMs = (t) => BASE_MS + t * 1000;
const dateOf = (t) => isoText(timeMs(t));
const quoted = (xs) => xs.map((x) => `"${x}"`).join(',');
const bodyOf = (c, r) => {
  const make = (size) => `{"v":"KERI10JSON${size}_","t":"rpy","d":"${r.said}","dt":"${r.dt}","r":"/ksn/${r.witness}","a":{"vn":[1,0],"i":"${r.aid}","s":"${c.s}","p":"${c.p}","d":"${c.d}","f":"${r.f}","dt":"${r.adt}","et":"${c.et}","kt":${c.kt},"k":[${quoted(c.k)}],"nt":${c.nt},"n":[${quoted(c.n)}],"bt":"${c.bt}","b":[${quoted(c.b)}],"c":[${c.c}],"ee":{"s":"${c.ee_s}","d":"${c.ee_d}","br":[${c.br}],"ba":[${c.ba}]},"di":"${c.di}"}}`;
  const length = Buffer.byteLength(make('000000'));
  return Buffer.from(make(length.toString(16).padStart(6, '0')));
};
const saidOf = (label) => qualify('E', blake2b(Buffer.from(label), 32));

// --- the checkpoint datum and the transaction -----------------------------------------------------
const bool = (b) => C(b ? 1 : 0, []);
const keyMaterial = (d) => C(0, [L(d.curKeys.map((k) => B(ascii(k)))), d.curThreshold ?? UNW1, L(d.nextKeys.map((k) => B(hex(k)))), d.nextThreshold ?? UNW1, L(d.witnesses.map((k) => B(hex(k)))), I(d.toad)]);
const liveDatum = (d) => C(1, [C(0, [B(ascii(d.aid ?? AID)), I(d.sn), I(0), bool(false), bool(false), I(0), B('00'.repeat(29)), bool(false), keyMaterial(d)])]);
const pendingDatum = (sn) => C(1, [C(1, [B(ascii(AID)), I(sn), I(0)])]);
// the approval of a termination of AID: the name the Singular preimage of the application gives (Constr 4 [registry, key])
const TERMINATION_APPROVAL = hex(blake2b(ser(C(4, [C(0, [B(hex(STATE_POLICY)), B(REGISTRY)]), B(ascii(AID))])), 32));
const checkpointInput = (datum) => ({ asset: REPRESENTATIVE, quantity: 1, datum: hex(ser(datum)) });

// --- rows -----------------------------------------------------------------------------------------
const carriedOfFacts = (fx) => ({
  s: hexInt(fx.s), p: qualify('E', be32(999)), d: qualify('E', be32(fx.d)), et: 'rot', kt: '"1"', k: [qualify('D', be32(fx.k))], nt: '"1"',
  n: [qualify('E', be32(fx.n))], bt: hexInt(fx.bt), b: fx.b.map((w) => witness(w).text), c: '', ee_s: hexInt(fx.ee),
  ee_d: qualify('E', be32(1000 + fx.ee)), br: '', ba: '', di: '',
});
const datumOfState = (ks, sn) => ({ sn, curKeys: [qualify('D', be32(ks.key))], nextKeys: [be32(ks.next)], witnesses: ks.witnesses.map((w) => witness(w).raw), toad: ks.threshold });

// A reply made of a carried record, its own parts and its signer. `flip` corrupts the signature.
const makeReply = (carried, p) => {
  const body = bodyOf(carried, p);
  let signature = p.signer.sign(body);
  if (p.flip) { signature = Uint8Array.from(signature); signature[signature.length - 1] ^= 1; }
  return {
    body: hex(body),
    witnessKey: hex(p.signer.raw),
    parts: { position: p.position, witness: p.witness, said: p.said, dt: p.dt, f: p.f, adt: p.adt, signature: hex(signature) },
  };
};

const presented = (a) => ({
  registry: REGISTRY, aid: ascii(AID), s: a.s, d: ascii(a.d), ee: a.ee,
  k: { keys: a.k.map(ascii), threshold: a.kThreshold ?? UNW1 }, n: { keys: a.n, threshold: a.nThreshold ?? UNW1 }, attestedAt: a.attestedAt, count: a.count,
});

const rows = [];
const addRow = (r) => rows.push(r);

// oracle rows
// What the builder's codec decides of a set of replies, in the Lean's order of those clauses: none, distinct
// witnesses, listed witnesses, one set of facts. Worked out here from the cell, not from the codec under test.
const codecOf = (replies, listed) => {
  if (replies.length === 0) return 'noReplies';
  if (new Set(replies.map((r) => r.witness)).size !== replies.length) return 'duplicateWitness';
  if (replies.some((r) => !listed.includes(r.witness))) return 'unlistedWitness';
  if (replies.some((r) => !M.eq(r.facts, replies[0].facts))) return 'disagreeingReplies';
  return 'ok';
};
const MAPPED = { disagreeingReplies: 'replyNotHeld', expiredValidity: 'expiredValidity' };
const oracleRows = (corpus) => {
  const checked = M.checkCorpus(corpus);
  if (checked.problems.length) throw new Error(`the corpus does not replay through the core: ${checked.problems[0]}`);
  const held = {};
  const out = [];
  checked.stepsOf.forEach(({ before, cell }) => {
    if (Object.keys(cell.action)[0] !== 'mint') return;
    const lean = cell.result.err ?? 'ok';
    if (lean === 'unwillingController') return;
    held[lean] = (held[lean] || 0) + 1;
    const act = cell.action.mint;
    const ks = M.checkpointState(before);
    const sn = before.checkpoint;
    // no key state: a termination-pending checkpoint; only the clauses checked before the key state can refuse such a cell
    if (!ks && lean !== 'noReplies' && lean !== 'expiredValidity') throw new Error(`a mint cell refused ${lean} without a checkpoint state: the projection does not cover it`);
    const first = act.replies[0];
    const carried = first ? carriedOfFacts(first.facts) : carriedOfFacts({ s: 0, d: 0, ee: sn, k: ks ? ks.key : 0, n: ks ? ks.next : 0, b: ks ? ks.witnesses : [], bt: ks ? ks.threshold : 0 });
    const listed = ks ? ks.witnesses : [];
    const replies = act.replies.map((r) => {
      const w = witness(r.witness);
      const heldByParty = before.replies.some((h) => h.holder === act.party && M.eq(h.reply, r));
      return makeReply(r === first ? carried : carriedOfFacts(r.facts), {
        signer: w, flip: !heldByParty, witness: w.text, position: listed.includes(r.witness) ? listed.indexOf(r.witness) : 100 + r.witness,
        said: saidOf(`reply ${r.witness} ${r.dt}`), dt: dateOf(r.dt), f: '1', adt: dateOf(0), aid: AID,
      });
    });
    // the redeemer carries the first reply's facts; each body is signed over its own
    const bodies = replies.map((r) => ({ body: r.body, signature: r.parts.signature, witnessKey: r.witnessKey }));
    const sorted = [...replies].sort((a, b) => a.parts.position - b.parts.position).map((r) => r.parts);
    let verdict = MAPPED[lean] ?? lean;
    let note;
    if (lean === 'disagreeingReplies') note = 'replies are rebuilt from one carried record, so a reply signed over other facts is not held (D11)';
    if (lean === 'expiredValidity') note = 'the time half is the ledger\'s; the policy refuses a transaction without a finite upper bound (D12)';
    // A reply at a position outside the list has no key to be judged against: when no unheld reply is listed, the chain
    // reaches the position clause first (the Lean judges `replyNotHeld` first).
    if (lean === 'replyNotHeld' && !act.replies.some((r) => listed.includes(r.witness) && !before.replies.some((h) => h.holder === act.party && M.eq(h.reply, r)))) {
      verdict = 'unlistedWitness';
      note = 'an unheld reply of a witness the checkpoint does not list: the chain reaches the position clause first';
    }
    const row = {
      lean, chain: lean === 'ok' ? 'minted' : verdict, note, redeemer: { seed: SEED, aid: AID, carried, replies: sorted },
      inputs: [{ asset: null, quantity: 0, datum: null }, checkpointInput(ks ? liveDatum(datumOfState(ks, sn)) : pendingDatum(sn))],
      inclusive: true, upper: lean === 'expiredValidity' ? null : timeMs(act.upper), bodies,
      listed: (ks ? ks.witnesses : []).map((w) => hex(witness(w).raw)),
      codec: codecOf(act.replies, listed),
    };
    if (lean === 'ok') {
      const oldest = Math.min(...act.replies.map((r) => r.dt));
      row.expected = { kind: 'Minted', facts: presented({ s: first.facts.s, d: carried.d, ee: first.facts.ee, k: carried.k, n: [hex(be32(first.facts.n))], attestedAt: timeMs(oldest), count: act.replies.length }) };
    } else {
      row.expected = { kind: 'Refused', name: verdict };
    }
    out.push(row);
  });
  return { rows: out, held };
};

// burn rows: every burn cell of the oracle the chain decides. A burn carries negative quantities under the policy and
// nothing else is checked (D14): who holds the token, and whether it exists, is the ledger's (a `noToken` cell is a burn
// of a token nobody holds, which the ledger refuses for want of the input; the script accepts it).
const burnRows = (corpus) => {
  const checked = M.checkCorpus(corpus);
  const held = {};
  const rows = [];
  const seen = new Set();
  checked.stepsOf.forEach(({ cell }) => {
    if (Object.keys(cell.action)[0] !== 'burn') return;
    const lean = cell.result.err ?? 'ok';
    if (lean === 'unwillingController') return;
    held[lean] = (held[lean] || 0) + 1;
    const a = cell.action.burn.a;
    const facts = presented({ s: a.s, d: qualify('E', be32(a.d)), ee: a.ee, k: [qualify('D', be32(a.k))], n: [hex(be32(a.n))], attestedAt: timeMs(a.attestedAt), count: a.count });
    const name = nameOf(facts);
    if (seen.has(`${lean} ${name}`)) return;
    seen.add(`${lean} ${name}`);
    rows.push({ lean, chain: 'burned', note: lean === 'noToken' ? 'the script accepts: the ledger refuses a burn of a token no input holds (D14)' : undefined, name, id: `burn_${lean}_${String(rows.filter((r) => r.lean === lean).length + 1).padStart(3, '0')}` });
  });
  return { rows, held };
};

// --- real rows ------------------------------------------------------------------------------------
const parseCesr = (file) => {
  const data = readFileSync(resolve(FIXTURES, file));
  const out = [];
  let off = 0;
  while (off < data.length) {
    const head = data.subarray(off, off + 24).toString('ascii');
    const size = parseInt(/^\{"v":"KERI10JSON([0-9a-f]{6})_"/.exec(head)[1], 16);
    const body = data.subarray(off, off + size);
    off += size;
    if (data.subarray(off, off + 4).toString('ascii') !== '-CAB') throw new Error(`${file}: not one non-transferable receipt couple`);
    off += 4;
    const verfer = data.subarray(off, off + 44).toString('ascii'); off += 44;
    const cigar = data.subarray(off, off + 88).toString('ascii'); off += 88;
    if (!cigar.startsWith('0B')) throw new Error(`${file}: not an Ed25519 signature`);
    const sig = new Uint8Array(Buffer.from(cigar, 'base64url').subarray(2));
    const spki = Buffer.concat([unhex('302a300506032b6570032100'), Buffer.from(rawOf(verfer))]);
    if (!verify(null, body, createPublicKey({ key: spki, format: 'der', type: 'spki' }), sig)) throw new Error(`${file}: a signature does not verify`);
    out.push({ body: new Uint8Array(body), ked: JSON.parse(body.toString('utf8')), verfer, signature: sig });
  }
  return out;
};
const inner = (xs) => xs.map((x) => `"${x}"`).join(',');
const carriedOfKed = (a) => ({
  s: a.s, p: a.p, d: a.d, et: a.et, kt: JSON.stringify(a.kt), k: a.k, nt: JSON.stringify(a.nt), n: a.n, bt: a.bt, b: a.b, c: inner(a.c), ee_s: a.ee.s, ee_d: a.ee.d,
  br: inner(a.ee.br), ba: inner(a.ee.ba), di: a.di,
});
const partsOfReal = (r, position) => ({
  position, witness: r.verfer, said: r.ked.d, dt: r.ked.dt, f: r.ked.a.f, adt: r.ked.a.dt, signature: hex(r.signature),
});
// The datum a real reply set describes: the checkpoint at its establishment event.
const datumOfKed = (a, over = {}) => ({
  aid: a.i, sn: Number(BigInt('0x' + a.ee.s)), curKeys: a.k, nextKeys: a.n.map(rawOf), witnesses: a.b.map(rawOf), toad: Number(BigInt('0x' + a.bt)), ...over,
});
const floorMs = (text) => Date.parse(text.slice(0, 19) + '.' + text.slice(20, 23) + 'Z');
const realRows = () => {
  const aidInputs = (aid, datum) => {
    const asset = hex(blake2b(ser(C(1, [C(0, [B(hex(STATE_POLICY)), B(REGISTRY)]), B(ascii(aid))])), 32));
    return [{ asset, quantity: 1, datum: hex(ser(datum)) }];
  };
  const bodiesOf = (rs) => rs.map((r) => ({ body: hex(r.body), signature: hex(r.signature), witnessKey: hex(rawOf(r.verfer)) }));
  const make = (id, rs, over = {}) => {
    const a = rs[0].ked.a;
    const datum = over.datum ?? datumOfKed(a);
    const list = over.list ?? a.b;
    const carried = carriedOfKed(a);
    const parts = rs.map((r) => ({ r, position: list.indexOf(r.verfer) })).map(({ r, position }) => partsOfReal(r, position));
    // each reply rebuilds from the carried record and its parts, to the signed bytes
    rs.forEach((r, i) => {
      const rebuilt = bodyOf(carriedOfKed(r.ked.a), { said: r.ked.d, dt: r.ked.dt, witness: r.verfer, aid: r.ked.a.i, f: r.ked.a.f, adt: r.ked.a.dt });
      if (hex(rebuilt) !== hex(r.body)) throw new Error(`${id}: reply ${i} does not rebuild from its parts`);
    });
    // a flipped signature is part of the signed reply the codec reads, not only of the expected redeemer
    if (over.flip) parts[0] = { ...parts[0], signature: flipHex(parts[0].signature) };
    const sorted = over.keepOrder ? parts : [...parts].sort((x, y) => x.position - y.position);
    const upper = floorMs(rs.map((r) => r.ked.dt).sort().at(-1)) + 60_000;
    const oldest = rs.map((r) => r.ked.dt).sort()[0];
    const row = {
      id, lean: over.lean ?? 'ok', real: true, inclusive: true, upper: over.upper ?? upper, bodies: over.keepOrder ? [] : bodiesOf(rs).map((b, i) => (over.flip && i === 0 ? { ...b, signature: flipHex(b.signature) } : b)), codec: 'ok',
      listed: datum.witnesses.map(hex),
      redeemer: { seed: SEED, aid: a.i, carried, replies: sorted },
      inputs: aidInputs(a.i, liveDatum(datum)),
    };
    if (over.expected) row.expected = over.expected;
    else row.expected = { kind: 'Minted', facts: { registry: REGISTRY, aid: ascii(a.i), s: Number('0x' + a.s), d: ascii(a.d), ee: Number('0x' + a.ee.s), k: { keys: a.k.map(ascii), threshold: UNW1 }, n: { keys: a.n.map((t) => hex(rawOf(t))), threshold: UNW1 }, attestedAt: floorMs(oldest), count: rs.length } };
    return row;
  };
  return { make };
};
const flipHex = (h) => h.slice(0, -2) + (parseInt(h.slice(-2), 16) ^ 1).toString(16).padStart(2, '0');


// --- hand-written rows: dates, shapes, the checkpoint's authentication, the budget -----------------
// A synthetic transaction: `listed` witnesses (model numbers) in the datum, one reply per `replies` entry, each
// `{ w, dt }` with the date text it carries; the expected values are arithmetic on the spec, never a library result.
const synth = (id, lean, note, o) => {
  const listed = o.listed ?? [1, 2, 3];
  const toad = o.toad ?? 2;
  const base = carriedOfFacts({ s: 4, d: 404, ee: 3, k: 10, n: 11, b: listed, bt: toad });
  const carried = { ...base, ...(o.curKeys ? { k: o.curKeys } : {}), ...(o.nextKeys ? { n: o.nextKeys.map((k) => qualify('E', k)) } : {}), ...(o.carried ?? {}) };
  const replies = o.replies.map((r, i) => {
    const w = witness(r.w);
    return makeReply(carried, { signer: w, witness: w.text, position: r.position ?? (listed.includes(r.w) ? listed.indexOf(r.w) : 100 + r.w), said: saidOf(`${id} ${i}`), dt: r.dt, f: '1', adt: dateOf(0), aid: AID });
  });
  const datum = o.datum ?? liveDatum({ sn: 3, curKeys: o.curKeys ?? [qualify('D', be32(10))], nextKeys: o.nextKeys ?? [be32(11)], curThreshold: o.curThreshold, nextThreshold: o.nextThreshold, witnesses: listed.map((w) => witness(w).raw), toad });
  const row = {
    id, lean, note, redeemer: { seed: SEED, aid: AID, carried, replies: replies.map((r) => r.parts) },
    codec: 'ok', listed: listed.map((w) => hex(witness(w).raw)),
    inputs: o.inputs ?? [{ asset: null, quantity: 0, datum: null }, checkpointInput(datum)],
    inclusive: o.inclusive ?? true,
    upper: o.upper === undefined ? timeMs(100) : o.upper, bodies: replies.map((r) => ({ body: r.body, signature: r.parts.signature, witnessKey: r.witnessKey })),
  };
  row.expected = o.minted
    ? { kind: 'Minted', facts: presented({ s: 4, d: carried.d, ee: 3, k: o.curKeys ?? [qualify('D', be32(10))], n: (o.nextKeys ?? [be32(11)]).map(hex), kThreshold: o.curThreshold, nThreshold: o.nextThreshold, attestedAt: o.minted.attestedAt, count: o.replies.length }) }
    : { kind: 'Refused', name: o.refused };
  return row;
};
const W = (n, d) => C(0, [I(n), I(d)]);
const weighted = (clauses) => C(1, [L(clauses.map((c) => L(c)))]);
const handRows = () => {
  const at = (t, micro = 0) => isoText(timeMs(t), micro);
  const ok = (id, note, o) => synth(id, 'ok', note, o);
  const no = (id, lean, note, o) => synth(id, lean, note, { ...o, refused: o.refused ?? lean });
  const two = (a, b) => [{ w: 1, dt: a }, { w: 2, dt: b }];
  const U = timeMs(50);
  const rows = [
    // the attested time is the oldest reply date truncated to the millisecond, never rounded up
    ok('date_floors_999999_micro', 'the oldest date .999999 floors to .999', { replies: two(isoText(timeMs(5) + 999, 999), at(6)), minted: { attestedAt: timeMs(5) + 999 } }),
    ok('date_floors_one_micro', 'the oldest date .000001 floors to .000', { replies: two(at(7, 1), at(9)), minted: { attestedAt: timeMs(7) } }),
    ok('date_oldest_is_not_first', 'the oldest of three is the last', { listed: [1, 2, 3], replies: [{ w: 1, dt: at(9) }, { w: 2, dt: at(8) }, { w: 3, dt: at(3, 123) }], minted: { attestedAt: timeMs(3) } }),
    // a reply may be dated up to the upper bound and not after it, to the microsecond
    ok('date_equal_to_upper', 'a reply dated exactly at the upper bound', { upper: U, replies: [{ w: 1, dt: isoText(U) }], minted: { attestedAt: U } }),
    ok('date_just_before_upper', 'a reply dated 999 microseconds into the millisecond before the upper bound', { upper: U, replies: [{ w: 1, dt: isoText(U - 1, 999) }], minted: { attestedAt: U - 1 } }),
    no('date_one_micro_after_upper', 'futureDated', 'a reply dated one microsecond after the upper bound', { upper: U, replies: [{ w: 1, dt: isoText(U, 1) }] }),
    no('date_one_ms_after_upper', 'futureDated', 'a reply dated one millisecond after the upper bound', { upper: U, replies: [{ w: 1, dt: isoText(U + 1) }] }),
    // a date not in the fixed form is refused
    no('date_offset_not_utc', 'malformed', 'a date with another offset', { refused: 'malformedReply', replies: [{ w: 1, dt: at(5).replace('+00:00', '+01:00') }] }),
    no('date_short', 'malformed', 'a date one digit short', { refused: 'malformedReply', replies: [{ w: 1, dt: at(5).replace('.000000', '.00000') }] }),
    no('date_not_a_digit', 'malformed', 'a date with a letter among the digits', { refused: 'malformedReply', replies: [{ w: 1, dt: at(5).replace('2026', '20x6') }] }),
    // facts not in the fixed form are refused
    no('shape_previous_digest_length', 'malformed', 'the previous digest is 43 characters', { refused: 'malformedReply', carried: { p: qualify('E', be32(999)).slice(1) }, replies: [{ w: 1, dt: at(5) }] }),
    no('shape_sequence_not_hex', 'malformed', 'the sequence number is not hexadecimal', { refused: 'malformedReply', carried: { s: 'g' }, replies: [{ w: 1, dt: at(5) }] }),
    no('shape_latest_digest_length', 'malformed', 'the latest digest is 43 characters', { refused: 'malformedReply', carried: { d: qualify('E', be32(404)).slice(1) }, replies: [{ w: 1, dt: at(5) }] }),
    // the checkpoint is authenticated by the representative asset it holds (D10)
    no('auth_no_input_holds_the_asset', 'notCheckpointState', 'no reference input holds the representative asset', { inputs: [{ asset: null, quantity: 0, datum: null }], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_asset_of_another_identifier', 'notCheckpointState', 'the held asset is the representative asset of another identifier', { inputs: [{ asset: hex(blake2b(Buffer.from('another identifier'), 32)), quantity: 1, datum: hex(ser(liveDatum({ sn: 3, curKeys: [qualify('D', be32(10))], nextKeys: [be32(11)], witnesses: [1, 2, 3].map((w) => witness(w).raw), toad: 2 }))) }], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_quantity_two', 'notCheckpointState', 'the output holds two units of the asset', { inputs: [{ ...checkpointInput(liveDatum({ sn: 3, curKeys: [qualify('D', be32(10))], nextKeys: [be32(11)], witnesses: [1, 2, 3].map((w) => witness(w).raw), toad: 2 })), quantity: 2 }], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_no_inline_datum', 'notCheckpointState', 'the output holds the asset and no inline datum', { inputs: [{ ...checkpointInput(pendingDatum(3)), datum: null }], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_termination_pending', 'notCheckpointState', 'the datum is a termination-pending checkpoint', { inputs: [checkpointInput(pendingDatum(3))], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_datum_of_another_identifier', 'notCheckpointState', 'the datum names another identifier', { inputs: [checkpointInput(liveDatum({ aid: 'E' + 'B'.repeat(43), sn: 3, curKeys: [qualify('D', be32(10))], nextKeys: [be32(11)], witnesses: [1, 2, 3].map((w) => witness(w).raw), toad: 2 }))], replies: [{ w: 1, dt: at(5) }] }),
    no('auth_weighted_threshold', 'notCheckpointState', 'the datum holds a weighted threshold, which is not rendered', { inputs: [checkpointInput(liveDatum({ sn: 3, curKeys: [qualify('D', be32(10))], curThreshold: C(1, [L([L([C(0, [I(1), I(1)])])])]), nextKeys: [be32(11)], witnesses: [1, 2, 3].map((w) => witness(w).raw), toad: 2 }))], replies: [{ w: 1, dt: at(5) }] }),
    // between a termination booking and its fold the application holds the unit at its own address with no datum
    no('termination_request_holding_no_datum', 'notCheckpointState', 'the application holds the unit with no datum, beside the approval', { inputs: [{ asset: REPRESENTATIVE, quantity: 1, datum: null, approval: TERMINATION_APPROVAL }], replies: [{ w: 1, dt: at(5) }] }),
    no('termination_request_holding_datum_hash', 'notCheckpointState', 'the application holds the unit and only the hash of a datum', { inputs: [{ asset: REPRESENTATIVE, quantity: 1, datum: null, approval: TERMINATION_APPROVAL, hash: '11'.repeat(32) }], replies: [{ w: 1, dt: at(5) }] }),
    no('holding_with_a_datum_that_is_not_live', 'notCheckpointState', 'the unit with an inline datum of the application\'s records, not a checkpoint', { inputs: [{ asset: REPRESENTATIVE, quantity: 1, datum: hex(ser(C(1, [C(0, [I(1), I(2)])]))) }], replies: [{ w: 1, dt: at(5) }] }),
    no('holding_with_a_datum_hash_only', 'notCheckpointState', 'the unit held with a datum hash only', { inputs: [{ asset: REPRESENTATIVE, quantity: 1, datum: null, hash: '22'.repeat(32) }], replies: [{ w: 1, dt: at(5) }] }),
    // the roster the replies state is the checkpoint's (forged-roster-refused)
    no('roster_replies_name_another_witness_set', 'notCheckpointState', 'replies by attacker witnesses that list themselves', { carried: { b: [7, 8, 9].map((w) => witness(w).text) }, listed: [1, 2, 3], replies: [{ w: 1, dt: at(5) }] }),
    no('roster_threshold_differs', 'notCheckpointState', 'the replies state another witness threshold', { carried: { bt: '3' }, replies: [{ w: 1, dt: at(5) }] }),
    // the thresholds a version 2 datum holds, spelled as keripy spells them in a reply (registration.respell_threshold)
    ok('threshold_empty_next', 'an abandoned checkpoint: no next keys and nt 0', { nextKeys: [], nextThreshold: C(0, [I(0)]), carried: { nt: '"0"' }, replies: [{ w: 1, dt: at(5) }], minted: { attestedAt: timeMs(5) } }),
    ok('threshold_weighted_current', 'a weighted current threshold of one clause, a zero weight spelled bare', { curKeys: [10, 12, 13].map((n) => qualify('D', be32(n))), curThreshold: weighted([[W(1, 2), W(1, 2), W(0, 1)]]), carried: { kt: '["1/2","1/2","0"]' }, replies: [{ w: 1, dt: at(5) }], minted: { attestedAt: timeMs(5) } }),
    ok('threshold_weighted_next_two_clauses', 'a weighted next threshold of two clauses', { nextKeys: [11, 14, 15].map(be32), nextThreshold: weighted([[W(1, 2), W(1, 2)], [W(1, 1)]]), carried: { nt: '[["1/2","1/2"],["1"]]' }, replies: [{ w: 1, dt: at(5) }], minted: { attestedAt: timeMs(5) } }),
    ok('threshold_weighted_both', 'weighted current and next thresholds', { curKeys: [10, 12].map((n) => qualify('D', be32(n))), curThreshold: weighted([[W(1, 3), W(2, 3)]]), nextKeys: [11, 14].map(be32), nextThreshold: weighted([[W(3, 4), W(1, 4)]]), carried: { kt: '["1/3","2/3"]', nt: '["3/4","1/4"]' }, replies: [{ w: 1, dt: at(5) }], minted: { attestedAt: timeMs(5) } }),
    no('threshold_weighted_spelled_as_a_count', 'notCheckpointState', 'the datum is weighted and the replies state a count', { curKeys: [10, 12].map((n) => qualify('D', be32(n))), curThreshold: weighted([[W(1, 2), W(1, 2)]]), replies: [{ w: 1, dt: at(5) }] }),
    no('threshold_count_spelled_as_weights', 'notCheckpointState', 'the datum is a count and the replies state weights', { carried: { kt: '["1"]' }, replies: [{ w: 1, dt: at(5) }] }),
    no('threshold_group_weight_not_read', 'notCheckpointState', 'a group weight is not read by the consumer decoder of the checkpoint (Lean threshold?)', { curKeys: [10, 12].map((n) => qualify('D', be32(n))), curThreshold: weighted([[C(1, [W(1, 2), L([W(1, 2), W(1, 2)])])]]), carried: { kt: '[{"1/2":["1/2","1/2"]}]' }, replies: [{ w: 1, dt: at(5) }] }),
    // the budget: twelve listed witnesses, twelve replies
    ok('budget_twelve_of_twelve', 'twelve listed witnesses, twelve replies', { listed: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12], toad: 8, replies: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((w) => ({ w, dt: at(10 + w) })), minted: { attestedAt: timeMs(11) } }),
  ];
  // the last valid instant of the transaction: U for an inclusive bound U, U - 1 ms for an exclusive one
  for (const inclusive of [true, false]) {
    for (const [k, tag] of [[-1, 'before'], [0, 'at'], [1, 'after']]) {
      const id = `bound_${inclusive ? 'inclusive' : 'exclusive'}_${tag}`;
      const o = { upper: U, inclusive, replies: [{ w: 1, dt: isoText(U + k) }] };
      rows.push(U + k <= (inclusive ? U : U - 1)
        ? ok(id, `a reply dated ${k} ms from the ${inclusive ? 'inclusive' : 'exclusive'} bound`, { ...o, minted: { attestedAt: U + k } })
        : no(id, 'futureDated', `a reply dated ${k} ms from the ${inclusive ? 'inclusive' : 'exclusive'} bound`, o));
    }
  }
  return rows;
};

// --- assembling the table -------------------------------------------------------------------------
const buildAll = (corpus) => {
  const { rows: oracle, held } = oracleRows(corpus);
  const unique = [];
  const seen = new Set();
  oracle.forEach((r) => { const key = JSON.stringify(r, (_k, v) => (typeof v === 'bigint' ? v.toString() : v)); if (!seen.has(key)) { seen.add(key); unique.push(r); } });
  const counters = {};
  unique.forEach((r) => { counters[r.lean] = (counters[r.lean] || 0) + 1; r.id = `mint_${r.lean}_${String(counters[r.lean]).padStart(3, '0')}`; });
  const all = [...unique];
  // accept-refuse-partition: the chain accepts exactly the cells the Lean accepts and refuses exactly those it refuses;
  // the attribution of a refusal differs only in the three declared classes, each labelled with its reason.
  const ATTRIBUTION = { disagreeingReplies: 'replyNotHeld', replyNotHeld: 'unlistedWitness' };
  oracle.forEach((r) => {
    if ((r.lean === 'ok') !== (r.chain === 'minted')) throw new Error(`the chain and the Lean disagree on accepting a ${r.lean} cell`);
    if (r.lean !== 'ok' && r.chain !== r.lean && (ATTRIBUTION[r.lean] !== r.chain || !r.note)) throw new Error(`a ${r.lean} cell is attributed ${r.chain} without a declared reason`);
  });
  // Every distinct projected cell of the oracle is a row: a cell whose projection is not among the rows fails the generator.
  const keyOfRow = (r) => JSON.stringify({ ...r, id: undefined }, (_k, v) => (typeof v === 'bigint' ? v.toString() : v));
  const present = new Set(all.map(keyOfRow));
  oracle.forEach((r) => { if (!present.has(keyOfRow(r))) throw new Error(`a mint cell of the oracle projects to a row that is not in the table (${r.lean})`); });

  // real replies
  const sn1 = parseCesr('ksn-sn1.cesr');
  const sn0 = parseCesr('ksn-sn0.cesr');
  const rr = realRows();
  const byPosition = (rs) => [...rs].sort((x, y) => x.ked.a.b.indexOf(x.verfer) - y.ked.a.b.indexOf(y.verfer));
  all.push(rr.make('real_sn1_all_six', sn1));
  all.push(rr.make('real_sn1_four', byPosition(sn1).slice(0, 4)));
  all.push(rr.make('real_sn1_one', [sn1[0]]));
  all.push(rr.make('real_sn1_file_order', sn1, { keepOrder: true, lean: 'duplicateWitness', expected: { kind: 'Refused', name: 'duplicateWitness' } }));
  all.push(rr.make('real_sn1_flipped_signature', sn1, { lean: 'replyNotHeld', flip: true, expected: { kind: 'Refused', name: 'replyNotHeld' } }));
  all.push(rr.make('real_sn0_against_sn0', sn0));
  const a1 = sn1[0].ked.a;
  all.push(rr.make('real_sn0_against_sn1', sn0, { lean: 'notCheckpointState', datum: datumOfKed(a1), expected: { kind: 'Refused', name: 'notCheckpointState' } }));
  all.push(rr.make('real_sn1_roster_differs', sn1, { lean: 'notCheckpointState', datum: datumOfKed(a1, { witnesses: [...a1.b].reverse().map(rawOf) }), list: [...a1.b].reverse(), expected: { kind: 'Refused', name: 'notCheckpointState' } }));
  all.push(rr.make('real_sn1_threshold_differs', sn1, { lean: 'notCheckpointState', datum: datumOfKed(a1, { toad: 3 }), expected: { kind: 'Refused', name: 'notCheckpointState' } }));
  all.push(...handRows());
  // the token a transaction mints with a row's replies: the name of the facts when they verify; otherwise the name the
  // minter would still submit, which only the facts guard may refuse
  all.forEach((r) => { r.claimed = r.expected.kind === 'Minted' ? nameOf(r.expected.facts) : hex(blake2b(Buffer.from(`claimed ${r.id}`), 32)); });
  const burns = burnRows(corpus);
  return { all, held, burns: burns.rows, burnHeld: burns.held };
};

// --- rendering ------------------------------------------------------------------------------------
const aikenBytes = (h) => `#"${h}"`;
const aikenText = (s) => (/^[\x20-\x7e]*$/.test(s) && !s.includes('"') && !s.includes('\\') ? `"${s}"` : aikenBytes(ascii(s)));
const aikenList = (xs, f) => `[${xs.map(f).join(', ')}]`;
const aikenOption = (x, f) => (x === null ? 'None' : `Some(${f(x)})`);
const aikenCarried = (c) => `Carried {
      s: ${aikenText(c.s)}, p: ${aikenText(c.p)}, d: ${aikenText(c.d)}, et: ${aikenText(c.et)}, kt: ${aikenText(c.kt)},
      k: ${aikenList(c.k, aikenText)}, nt: ${aikenText(c.nt)}, n: ${aikenList(c.n, aikenText)}, bt: ${aikenText(c.bt)},
      b: ${aikenList(c.b, aikenText)}, c: ${aikenText(c.c)}, ee_s: ${aikenText(c.ee_s)}, ee_d: ${aikenText(c.ee_d)},
      br: ${aikenText(c.br)}, ba: ${aikenText(c.ba)}, di: ${aikenText(c.di)},
    }`;
const aikenParts = (p) => `ReplyParts { position: ${p.position}, witness: ${aikenText(p.witness)}, said: ${aikenText(p.said)}, dt: ${aikenText(p.dt)}, f: ${aikenText(p.f)}, adt: ${aikenText(p.adt)}, signature: ${aikenBytes(p.signature)} }`;
const aikenKeys = (k) => `Keys { digests: ${aikenList(k.keys, aikenBytes)}, threshold: data(${aikenBytes(hex(ser(k.threshold)))}) }`;
const aikenFacts = (f) => `PresentedAttestation {
      registry: ${aikenBytes(f.registry)},
      aid: ${aikenBytes(f.aid)},
      attestation: Attestation { s: ${f.s}, d: ${aikenBytes(f.d)}, ee: ${f.ee}, k: ${aikenKeys(f.k)}, n: ${aikenKeys(f.n)}, attested_at: ${f.attestedAt}, count: ${f.count} },
    }`;
const aikenRefusal = (n) => n[0].toUpperCase() + n.slice(1);
const aikenExpected = (e) => (e.kind === 'Minted' ? `Minted(${aikenFacts(e.facts)})` : `Refused(${aikenRefusal(e.name)})`);
const aikenRow = (r) => `/// ${r.id}: Lean ${r.lean}${r.chain && r.chain !== r.lean ? `, chain ${r.chain}` : ''}${r.note ? `: ${r.note}` : ''}
pub fn row_${r.id}() -> MintRow {
  MintRow {
    redeemer: MintRedeemer {
      seed: OutputReference { transaction_id: ${aikenBytes(r.redeemer.seed.transactionId)}, output_index: ${r.redeemer.seed.outputIndex} },
      aid: ${aikenText(r.redeemer.aid)},
      carried: ${aikenCarried(r.redeemer.carried)},
      replies: ${aikenList(r.redeemer.replies, aikenParts)},
    },
    inputs: ${aikenList(r.inputs, (i) => `RowInput { asset: ${aikenOption(i.asset, aikenBytes)}, quantity: ${i.quantity}, datum: ${aikenOption(i.datum, aikenBytes)}, datum_hash: ${aikenOption(i.hash ?? null, aikenBytes)}, approval: ${aikenOption(i.approval ?? null, aikenBytes)} }`)},
    upper: ${aikenOption(r.upper, String)},
    inclusive: ${r.inclusive ? 'True' : 'False'},
    expected: ${aikenExpected(r.expected)},
    name: ${aikenBytes(r.expected.kind === 'Minted' ? nameOf(r.expected.facts) : '')},
    claimed: ${aikenBytes(r.claimed)},
  }
}

test row_${r.id}_verdict() {
  check_row(row_${r.id}())
}
`;

const tally = (rows) => {
  const counts = {};
  rows.forEach((r) => { counts[r.lean] = (counts[r.lean] || 0) + 1; });
  return Object.entries(counts).sort().map(([k, n]) => `${k.padEnd(22)} ${n}`);
};

const renderAiken = ({ all, held, burns, burnHeld }) => `//// GENERATED by scripts/freshness-mint-vectors.mjs from simulator/freshness/corpus.json (the Lean \`step\`, run by
//// FreshnessTraceDriver.lean), the real keripy replies of offchain/test/keri-fixtures/fixtures and hand-written date and
//// shape rows. DO NOT EDIT. \`node scripts/freshness-mint-vectors.mjs --check\` regenerates and rejects drift.
////
//// Rows by the Lean result of the cell they project (cells of the oracle before duplicates fold into one row:
${Object.entries(held).sort().map(([k, n]) => `//// ${k.padEnd(22)} ${n}`).join('\n')}
//// rows of this module):
${tally(all).map((l) => `//// ${l}`).join('\n')}
////
//// Burn cells by Lean result (cells before duplicates fold into one row, then rows):
${Object.entries(burnHeld).sort().map(([k, n]) => `//// ${k.padEnd(22)} ${n}`).join('\n')}
${tally(burns).map((l) => `//// ${l}`).join('\n')}
////
//// Projection of the Lean model onto bytes: see the header of the generator. The Lean \`disagreeingReplies\` is a
//// \`ReplyNotHeld\` on chain (replies are rebuilt from one carried record) and \`expiredValidity\` is a transaction
//// without a finite upper bound.

use aiken/builtin
use aiken/cbor
use aiken/collection/list
use aiken/interval.{Finite, Interval, IntervalBound}
use cardano/address.{Address, Script}
use cardano/assets
use cardano/transaction.{
  DatumHash, InlineDatum, Input, NoDatum, Output, OutputReference, ValidityRange,
}
use cardano_keri/freshness.{
  Attestation, Keys, PresentedAttestation, attestation_name,
}
use cardano_keri/freshness_mint.{
  Carried, DuplicateWitness, ExpiredValidity, FutureDated, MalformedReply,
  MintRedeemer, MintVerdict, Minted, NoReplies, NotCheckpointState,
  Refused, ReplyNotHeld, ReplyParts, UnlistedWitness, mint_verdict,
}

pub const state_policy: ByteArray = #"${hex(STATE_POLICY)}"

pub const application_policy: ByteArray = #"${hex(APPLICATION_POLICY)}"

pub const attestation_policy: ByteArray = #"${ATTESTATION_POLICY}"

/// One reference input of a row: the asset it holds under the state policy (none: no asset), its quantity, its inline
/// datum or the hash of one, and the termination approval it holds under the application policy at the application
/// address (none: the output is at the checkpoint's script address).
pub type RowInput {
  asset: Option<ByteArray>,
  quantity: Int,
  datum: Option<ByteArray>,
  datum_hash: Option<ByteArray>,
  approval: Option<ByteArray>,
}

pub type MintRow {
  redeemer: MintRedeemer,
  inputs: List<RowInput>,
  upper: Option<Int>,
  inclusive: Bool,
  expected: MintVerdict,
  name: ByteArray,
  claimed: ByteArray,
}

pub fn data(bytes: ByteArray) -> Data {
  expect Some(d): Option<Data> = cbor.deserialise(bytes)
  d
}

pub fn input(i: Int, h: RowInput) -> Input {
  Input {
    output_reference: OutputReference { transaction_id: builtin.integer_to_bytearray(True, 32, i), output_index: i },
    output: Output {
      address: Address {
        payment_credential: when h.approval is {
          Some(_) -> Script(application_policy)
          None -> Script(#"${'ee'.repeat(28)}")
        },
        stake_credential: None,
      },
      value: when h.asset is {
        Some(name) -> assets.from_asset(state_policy, name, h.quantity)
        None -> assets.zero
      } |> assets.merge(
        when h.approval is {
          Some(approval) -> assets.from_asset(application_policy, approval, 1)
          None -> assets.zero
        },
      ),
      datum: when (h.datum, h.datum_hash) is {
        (Some(d), _) -> InlineDatum(data(d))
        (None, Some(hash)) -> DatumHash(hash)
        (None, None) -> NoDatum
      },
      reference_script: None,
    },
  }
}

/// The validity range of a row: a finite upper bound, inclusive or not, or none.
pub fn range(upper: Option<Int>, inclusive: Bool) -> ValidityRange {
  when upper is {
    Some(u) ->
      if inclusive {
        interval.between(0, u)
      } else {
        Interval {
          lower_bound: IntervalBound {
            bound_type: Finite(0),
            is_inclusive: True,
          },
          upper_bound: IntervalBound {
            bound_type: Finite(u),
            is_inclusive: False,
          },
        }
      }
    None -> interval.after(0)
  }
}

pub fn run(r: MintRow) -> MintVerdict {
  mint_verdict(
    state_policy,
    application_policy,
    r.redeemer,
    list.indexed_map(r.inputs, input),
    range(r.upper, r.inclusive),
  )
}

pub fn check_row(r: MintRow) -> Bool {
  run(r) == r.expected && when r.expected is {
    Minted(p) -> attestation_name(p) == r.name
    Refused(_) -> True
  }
}

${all.map(aikenRow).join('\n')}
/// A burn: the name of the attestation whose token is burned, one unit.
pub type BurnRow {
  name: ByteArray,
}

${burns.map((r) => `/// ${r.id}: Lean ${r.lean}, chain burned${r.note ? `: ${r.note}` : ''}\npub fn ${r.id}() -> BurnRow {\n  BurnRow { name: ${aikenBytes(r.name)} }\n}\n`).join('\n')}
/// Every burn row.
pub fn burn_rows() -> List<BurnRow> {
  [
${burns.map((r) => `    ${r.id}(),`).join('\n')}
  ]
}

/// Every row.
pub fn rows() -> List<MintRow> {
  [
${all.map((r) => `    row_${r.id}(),`).join('\n')}
  ]
}
`;

const hsStr = (s) => JSON.stringify(s);
const hsList = (xs, f) => `[${xs.map(f).join(', ')}]`;
const hsMaybe = (x, f) => (x === null ? 'Nothing' : `Just ${f(x)}`);
const hsCarried = (c) => `RowCarried{rcS = ${hsStr(c.s)}, rcP = ${hsStr(c.p)}, rcD = ${hsStr(c.d)}, rcEt = ${hsStr(c.et)}, rcKt = ${hsStr(c.kt)}, rcK = ${hsList(c.k, hsStr)}, rcNt = ${hsStr(c.nt)}, rcN = ${hsList(c.n, hsStr)}, rcBt = ${hsStr(c.bt)}, rcB = ${hsList(c.b, hsStr)}, rcC = ${hsStr(c.c)}, rcEeS = ${hsStr(c.ee_s)}, rcEeD = ${hsStr(c.ee_d)}, rcBr = ${hsStr(c.br)}, rcBa = ${hsStr(c.ba)}, rcDi = ${hsStr(c.di)}}`;
const hsParts = (p) => `RowReply{rpPosition = ${p.position}, rpWitness = ${hsStr(p.witness)}, rpSaid = ${hsStr(p.said)}, rpDt = ${hsStr(p.dt)}, rpF = ${hsStr(p.f)}, rpAdt = ${hsStr(p.adt)}, rpSignature = ${hsStr(p.signature)}}`;
const hsKeys = (k) => `RowKeys{rkDigests = ${hsList(k.keys, hsStr)}, rkThreshold = ${hsStr(hex(ser(k.threshold)))}}`;
const hsFacts = (f) => `RowFacts{rfRegistry = ${hsStr(f.registry)}, rfAid = ${hsStr(f.aid)}, rfS = ${f.s}, rfD = ${hsStr(f.d)}, rfEe = ${f.ee}, rfK = ${hsKeys(f.k)}, rfN = ${hsKeys(f.n)}, rfAttestedAt = ${f.attestedAt}, rfCount = ${f.count}}`;
const hsExpected = (e) => (e.kind === 'Minted' ? `ExpectMinted ${hsFacts(e.facts)} ${hsStr(nameOf(e.facts))}` : `ExpectRefused ${hsStr(e.name)}`);
const hsRow = (r) => `MintRow
        { mrId = ${hsStr(r.id)}
        , mrLean = ${hsStr(r.lean)}
        , mrChain = ${hsStr(r.chain ?? (r.expected.kind === 'Minted' ? 'minted' : r.expected.name))}
        , mrNote = ${hsStr(r.note ?? '')}
        , mrSeed = (${hsStr(r.redeemer.seed.transactionId)}, ${r.redeemer.seed.outputIndex})
        , mrAid = ${hsStr(r.redeemer.aid)}
        , mrCarried =
            ${hsCarried(r.redeemer.carried)}
        , mrReplies = ${hsList(r.redeemer.replies, hsParts)}
        , mrListed = ${hsList(r.listed, hsStr)}
        , mrCodec = ${hsStr(r.codec)}
        , mrBodies = ${hsList(r.bodies, (b) => `RowBody{rbBody = ${hsStr(b.body)}, rbSignature = ${hsStr(b.signature)}, rbWitnessKey = ${hsStr(b.witnessKey)}}`)}
        , mrInputs = ${hsList(r.inputs, (i) => `RowInput{riAsset = ${hsMaybe(i.asset, hsStr)}, riQuantity = ${i.quantity}, riDatum = ${hsMaybe(i.datum, hsStr)}, riDatumHash = ${hsMaybe(i.hash ?? null, hsStr)}, riApproval = ${hsMaybe(i.approval ?? null, hsStr)}}`)}
        , mrUpper = ${hsMaybe(r.upper, String)}
        , mrInclusive = ${r.inclusive ? 'True' : 'False'}
        , mrExpected = ${hsExpected(r.expected)}
        , mrClaimed = ${hsStr(r.claimed)}
        }`;

const renderHaskell = ({ all, held, burns }) => `-- GENERATED by scripts/freshness-mint-vectors.mjs from simulator/freshness/corpus.json, the real keripy replies of
-- test/keri-fixtures/fixtures and hand-written date and shape rows. DO NOT EDIT.
-- \`node scripts/freshness-mint-vectors.mjs --check\` regenerates and rejects drift.
--
-- The same rows as onchain/lib/cardano_keri/freshness_mint_vectors.ak, as plain values (hex text, integers and
-- lists of them), with the signed bodies of each row for the codec.
--
-- Oracle cells by Lean result, then rows by Lean result:
${Object.entries(held).sort().map(([k, n]) => `-- ${k.padEnd(22)} ${n}`).join('\n')}
-- rows:
${tally(all).map((l) => `-- ${l}`).join('\n')}
module Cardano.KERI.AID.Freshness.MintVectors (
    MintRow (..),
    BurnRow (..),
    RowCarried (..),
    RowReply (..),
    RowBody (..),
    RowInput (..),
    RowExpected (..),
    stateRegistryPolicy,
    applicationPolicy,
    attestationPolicy,
    mintRows,
    burnRows,
) where

import Cardano.KERI.AID.Freshness.Vectors (RowFacts (..), RowKeys (..))

-- | The Singular state policy of the projection, as hex.
stateRegistryPolicy :: String
stateRegistryPolicy = ${hsStr(hex(STATE_POLICY))}

-- | The application policy of the projection, as hex.
applicationPolicy :: String
applicationPolicy = ${hsStr(hex(APPLICATION_POLICY))}

-- | The attestation policy of the projection, as hex.
attestationPolicy :: String
attestationPolicy = ${hsStr(ATTESTATION_POLICY)}

-- | What every reply of the transaction states, as the texts keripy writes.
data RowCarried = RowCarried
    { rcS :: String
    , rcP :: String
    , rcD :: String
    , rcEt :: String
    , rcKt :: String
    , rcK :: [String]
    , rcNt :: String
    , rcN :: [String]
    , rcBt :: String
    , rcB :: [String]
    , rcC :: String
    , rcEeS :: String
    , rcEeD :: String
    , rcBr :: String
    , rcBa :: String
    , rcDi :: String
    }

-- | What differs per reply; the signature is hex.
data RowReply = RowReply
    { rpPosition :: Integer
    , rpWitness :: String
    , rpSaid :: String
    , rpDt :: String
    , rpF :: String
    , rpAdt :: String
    , rpSignature :: String
    }

-- | A signed reply as the witness produced it: the body, the signature and the witness's verification key, as hex.
data RowBody = RowBody
    { rbBody :: String
    , rbSignature :: String
    , rbWitnessKey :: String
    }

-- | A reference input: the asset it holds under the state policy (hex name), its quantity, its inline datum (hex CBOR).
data RowInput = RowInput
    { riAsset :: Maybe String
    , riQuantity :: Integer
    , riDatum :: Maybe String
    , riDatumHash :: Maybe String
    -- ^ the hash of a datum held elsewhere (hex), when there is no inline datum
    , riApproval :: Maybe String
    -- ^ the termination approval (hex name under the application policy) held beside it: the output is at the application's address
    }

-- | The verdict of the chain: minted attestation and token name, or the refusal in the Lean's spelling.
data RowExpected
    = ExpectMinted RowFacts String
    | ExpectRefused String

-- | One mint cell, real reply set or hand-written row, projected.
data MintRow = MintRow
    { mrId :: String
    , mrLean :: String
    -- ^ the result the Lean recorded for the cell this row projects
    , mrChain :: String
    -- ^ the verdict of the chain: @minted@ or the refusal; it differs from the Lean's name only in the declared classes
    , mrNote :: String
    -- ^ the reason of such a difference, empty otherwise
    , mrSeed :: (String, Integer)
    , mrAid :: String
    , mrCarried :: RowCarried
    , mrReplies :: [RowReply]
    -- ^ the replies of the transaction, in position order
    , mrListed :: [String]
    -- ^ the raw keys of the checkpoint's witness list, as hex
    , mrCodec :: String
    -- ^ what the builder's codec decides of the signed replies: ok, or the Lean's name of the clause that refuses them
    , mrBodies :: [RowBody]
    -- ^ the signed replies in the order of the cell, when the row keeps them
    , mrInputs :: [RowInput]
    , mrUpper :: Maybe Integer
    , mrInclusive :: Bool
    -- ^ whether the finite upper bound is inclusive
    , mrExpected :: RowExpected
    , mrClaimed :: String
    -- ^ the name of the one unit a transaction mints with the replies of the row, as hex
    }

-- | A burn: the name of the attestation whose token is burned, one unit, as hex.
data BurnRow = BurnRow
    { brId :: String
    , brLean :: String
    , brNote :: String
    -- ^ why the chain accepts a burn the Lean refuses, empty otherwise
    , brName :: String
    }

-- | Every burn cell of the oracle the chain decides, once.
burnRows :: [BurnRow]
burnRows =
${burns.length ? '    [ ' + burns.map((r) => `BurnRow{brId = ${hsStr(r.id)}, brLean = ${hsStr(r.lean)}, brNote = ${hsStr(r.note ?? '')}, brName = ${hsStr(r.name)}}`).join('\n    , ') : '    []'}
    ]

-- | Every row.
mintRows :: [MintRow]
mintRows =
${all.length ? '    [ ' + all.map(hsRow).join('\n    , ') : '    []'}
    ]
`;

// Long literals that repeat are bound once and named: the same bytes, a smaller module to compile.
const hoist = (text, aiken) => {
  // every string literal, whole: a long one that repeats is bound once
  const re = aiken ? /#"[0-9a-f]*"|"[^"\n]*"/g : /"[^"\n]*"/g;
  const long = (lit) => lit.length >= 42;
  const count = new Map();
  for (const m of text.matchAll(re)) if (long(m[0])) count.set(m[0], (count.get(m[0]) || 0) + 1);
  const repeated = [...count].filter(([, n]) => n >= 3).map(([lit]) => lit);
  const names = new Map(repeated.map((lit, i) => [lit, `shared_${String(i + 1).padStart(3, '0')}`]));
  const body = text.replace(re, (lit) => names.get(lit) ?? lit);
  const defs = repeated.map((lit) => (aiken ? `const ${names.get(lit)}: ByteArray = ${lit}\n` : `${names.get(lit)} :: String\n${names.get(lit)} = ${lit}\n`)).join('\n');
  return { body, defs };
};

// --- main -----------------------------------------------------------------------------------------
const corpus = loadCorpus();
const built = buildAll(corpus);
const formatAiken = (text) => {
  try {
    return execFileSync('aiken', ['fmt', '--stdin'], { input: text, encoding: 'utf8', maxBuffer: 1 << 28 });
  } catch (e) {
    throw new Error(`the Aiken formatter is needed (aiken fmt --stdin): ${e.message}`);
  }
};
const withDefs = (text, aiken, marker) => {
  const { body, defs } = hoist(text, aiken);
  const at = body.indexOf(marker);
  if (at < 0) throw new Error('no place for the shared literals');
  return body.slice(0, at) + defs + '\n' + body.slice(at);
};
const renderHandlerTests = ({ all }) => `//// GENERATED by scripts/freshness-mint-vectors.mjs. DO NOT EDIT.
////
//// Every row of \`freshness_mint_vectors\` through the REAL \`freshness_attestation.freshness_attestation.mint\` handler on a
//// full transaction that mints one unit of the row's claimed token: the verdict of the facts guard decides it. A row the
//// facts accept is minted (and refused with a name other than the facts, with two units, with a second name); a row the
//// facts refuse is refused with the very quantities a minter submits, so the refusal is the facts guard's alone.

use aiken/collection/list
use cardano/assets.{Value, from_asset, merge}
use cardano/transaction.{Transaction, placeholder}
use cardano_keri/freshness_mint.{Minted}
use cardano_keri/freshness_mint_vectors.{
  MintRow, application_policy, attestation_policy, input, range, state_policy,
}
use freshness_attestation

fn handler(r: MintRow, mint: Value) -> Bool {
  freshness_attestation.freshness_attestation.mint(
    state_policy,
    application_policy,
    r.redeemer,
    attestation_policy,
    Transaction {
      ..placeholder,
      reference_inputs: list.indexed_map(r.inputs, input),
      validity_range: range(r.upper, r.inclusive),
      mint: mint,
    },
  )
}

fn one_unit(r: MintRow) -> Value {
  from_asset(attestation_policy, r.claimed, 1)
}

/// The row through the handler: minted with its claimed token if the facts accept it, and then refused with two units;
/// refused with its claimed token if the facts refuse it.
fn check_handler(r: MintRow) -> Bool {
  when r.expected is {
    Minted(_) ->
      handler(r, one_unit(r)) && !handler(
        r,
        from_asset(attestation_policy, r.claimed, 2),
      ) && !handler(
        r,
        merge(one_unit(r), from_asset(attestation_policy, #"00", 1)),
      )
    _ -> !handler(r, one_unit(r))
  }
}

${all.map((r) => `test row_${r.id}_through_the_handler() {
  check_handler(freshness_mint_vectors.row_${r.id}())
}
`).join('\n')}`;
const HANDLER_OUT = resolve(root, 'onchain/validators/freshness_attestation_rows_tests.ak');
const outputs = [
  [AIKEN_OUT, formatAiken(withDefs(renderAiken(built), true, '/// One reference input of a row'))],
  [HASKELL_OUT, withDefs(renderHaskell(built), false, '-- | The Singular state policy of the projection, as hex.')],
  [HANDLER_OUT, formatAiken(renderHandlerTests(built))],
];

// the mandate's counts of mint cells at the model revision the oracle was run at
const expectedHeld = { ok: 103, noReplies: 740, expiredValidity: 422, replyNotHeld: 14, duplicateWitness: 49, unlistedWitness: 5, notCheckpointState: 16, disagreeingReplies: 1, futureDated: 1 };
for (const [lean, n] of Object.entries(expectedHeld)) {
  if ((built.held[lean] || 0) !== n) throw new Error(`the oracle holds ${built.held[lean] || 0} mint cells for ${lean}; counted ${n}`);
  if (!built.all.some((r) => r.lean === lean && !r.real)) throw new Error(`no row for ${lean}`);
}

const expectedBurns = { ok: 15, noToken: 83 };
for (const [lean, n] of Object.entries(expectedBurns)) {
  if ((built.burnHeld[lean] || 0) !== n) throw new Error(`the oracle holds ${built.burnHeld[lean] || 0} burn cells for ${lean}; counted ${n}`);
  if (!built.burns.some((r) => r.lean === lean)) throw new Error(`no burn row for ${lean}`);
}

if (process.argv.includes('--check')) {
  let drift = false;
  for (const [path, text] of outputs) {
    let current = '';
    try { current = readFileSync(path, 'utf8'); } catch { /* absent: drift */ }
    if (current !== text) { console.error(`${path} differs from what the generator writes`); drift = true; }
  }
  if (drift) process.exit(1);
  console.log(`freshness mint vectors current: ${built.all.length} rows`);
} else {
  for (const [path, text] of outputs) writeFileSync(path, text);
  console.log(`wrote ${built.all.length} mint rows`);
}
