#!/usr/bin/env node
// Generates the cross-language vectors of the freshness consumer check library (#731):
//
//   onchain/lib/cardano_keri/freshness_vectors.ak
//   offchain/test/Cardano/KERI/AID/Freshness/Vectors.hs
//
//   node scripts/freshness-vectors.mjs            # write both modules
//   node scripts/freshness-vectors.mjs --check    # exit 1 when either drifts
//
// Two tables, both written from sources that are neither the Aiken nor the Haskell library:
//
// * the verdict table: every spend and consume cell of simulator/freshness/corpus.json (the Lean `step` run
//   by FreshnessTraceDriver.lean) whose result is accepted or one of the six refusals of `fresh`, replayed by
//   simulator/freshness/core.mjs to the state the cell was taken from. The expected verdict of a row is the
//   result the Lean recorded for the cell; the inputs are the projection of the Lean state onto what the
//   library reads (see PROJECTION below). No expected value is computed by a library.
// * the name table: attestation facts and the token name of each, by the token-name encoding of the design page,
//   computed here by an independent canonical Plutus Data serialiser and BLAKE2b (scripts/application-support.mjs).
//
// PROJECTION of the Lean model onto bytes (written once, restated in the header of each generated module):
//   attestation policy             28 bytes of 0xa7
//   registry name                  32 bytes of 0xb8
//   identifier (aid)               the 44 characters "EAAAA..." of the oracle
//   Key n (k, n, the state's keys) one key digest, n as 32 bytes big-endian, threshold Unweighted 1
//   Digest d                       n as 32 bytes big-endian
//   checkpoint                     version 2 Live datum, `sn` = the checkpoint position, the key material of its
//                                  establishment event; no establishment event: a termination-pending datum
//                                  (which decodes as no Live checkpoint: `checkpointState = none`)
//   token                          one output holding one unit of the asset (policy, name of the token's
//                                  attestation); the holder picks the address and the row index the datum
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { blake2b, hex, unhex } from './application-support.mjs';
import { loadCorpus } from '../simulator/freshness/suite.mjs';
import * as M from '../simulator/freshness/core.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const AIKEN_OUT = resolve(root, 'onchain/lib/cardano_keri/freshness_vectors.ak');
const HASKELL_OUT = resolve(root, 'offchain/test/Cardano/KERI/AID/Freshness/Vectors.hs');

// --- Plutus Data and its canonical serialisation (the `serialiseData` builtin) ------------------
const I = (n) => ({ t: 'I', n: BigInt(n) });
const B = (h) => ({ t: 'B', h });
const L = (xs) => ({ t: 'L', xs });
const C = (i, xs) => ({ t: 'C', i, xs });

const head = (major, n) => {
  const m = major << 5;
  if (n < 24n) return Uint8Array.of(m | Number(n));
  const w = n < 0x100n ? 1 : n < 0x10000n ? 2 : n < 0x100000000n ? 4 : 8;
  const code = { 1: 24, 2: 25, 4: 26, 8: 27 }[w];
  const out = [m | code];
  for (let k = w - 1; k >= 0; k--) out.push(Number((n >> BigInt(8 * k)) & 0xffn));
  return Uint8Array.from(out);
};
const cat = (...ps) => Uint8Array.from(ps.flatMap((p) => [...p]));
const ser = (d) => {
  switch (d.t) {
    case 'I':
      if (d.n >= 0n && d.n < 1n << 64n) return head(0, d.n);
      if (d.n < 0n && -1n - d.n < 1n << 64n) return head(1, -1n - d.n);
      throw new Error(`integer ${d.n} needs a bignum, which these vectors never use`);
    case 'B': {
      const b = unhex(d.h);
      if (b.length <= 64) return cat(head(2, BigInt(b.length)), b);
      const chunks = [];
      for (let o = 0; o < b.length; o += 64) chunks.push(cat(head(2, BigInt(Math.min(64, b.length - o))), b.subarray(o, o + 64)));
      return cat(Uint8Array.of(0x5f), ...chunks, Uint8Array.of(0xff));
    }
    case 'L':
      return d.xs.length === 0 ? head(4, 0n) : cat(Uint8Array.of(0x9f), ...d.xs.map(ser), Uint8Array.of(0xff));
    case 'C': {
      const tag = d.i < 7 ? 121 + d.i : d.i < 128 ? 1280 + (d.i - 7) : null;
      if (tag === null) throw new Error('constructor index out of range');
      return cat(head(6, BigInt(tag)), ser(L(d.xs)));
    }
    default: throw new Error(`not Data: ${JSON.stringify(d)}`);
  }
};

// --- the token-name encoding of the design page -----------------------------------------------------------
const DOMAIN = 'cardano-keri/freshness-attestation/v1';
const DOMAIN_HEX = Buffer.from(DOMAIN, 'utf8').toString('hex');
const keysData = (k) => C(0, [L(k.keys.map(B)), k.threshold]);
const attestationData = (f) => C(0, [
  B(DOMAIN_HEX), B(f.registry), B(f.aid), I(f.s), B(f.d), I(f.ee), keysData(f.k), keysData(f.n), I(f.attestedAt), I(f.count),
]);
const nameOf = (f) => hex(blake2b(ser(attestationData(f)), 32));

// --- the projection of the Lean model onto bytes --------------------------------------------------
const POLICY = 'a7'.repeat(28);
const REGISTRY = 'b8'.repeat(32);
const AID_TEXT = 'E' + 'A'.repeat(43);
const AID = Buffer.from(AID_TEXT, 'ascii').toString('hex');
const be32 = (n) => BigInt(n).toString(16).padStart(64, '0');
const UNWEIGHTED_1 = C(0, [I(1)]);
const keysOf = (n) => ({ keys: [be32(n)], threshold: UNWEIGHTED_1 });
const factsOf = (a) => ({ registry: REGISTRY, aid: AID, s: a.s, d: be32(a.d), ee: a.ee, k: keysOf(a.k), n: keysOf(a.n), attestedAt: a.attestedAt, count: a.count });
const bool = (b) => C(b ? 1 : 0, []);
const keyMaterialData = (cur, next, witnesses, toad) => C(0, [L([B(be32(cur))]), UNWEIGHTED_1, L([B(be32(next))]), UNWEIGHTED_1, L(witnesses.map((w) => B(be32(w)))), I(toad)]);
const liveDatum = (sn, ks) => C(1, [C(0, [B(AID), I(sn), I(0), bool(false), bool(false), I(0), B('00'.repeat(29)), bool(false), keyMaterialData(ks.key, ks.next, ks.witnesses, ks.threshold)])]);
const pendingDatum = (sn) => C(1, [C(1, [B(AID), I(sn), I(0)])]);
const datumOf = (s) => {
  const ks = M.checkpointState(s);
  return ks ? liveDatum(s.checkpoint, ks) : pendingDatum(s.checkpoint);
};

const SIX = ['noAttestation', 'notMinted', 'notCheckpointState', 'notLatestEvent', 'tooFewWitnesses', 'tooOld'];
const HOLDERS = { controller: 0, hunter: 1, attacker: 2 };

const requirementOf = (c) => (c.requirement ? { minCount: c.requirement.minCount, maxAge: c.requirement.maxAge } : null);

const verdictRows = (corpus) => {
  const checked = M.checkCorpus(corpus);
  if (checked.problems.length) throw new Error(`the corpus does not replay through the core: ${checked.problems[0]}`);
  const rows = [];
  checked.stepsOf.forEach(({ before, cell }) => {
    const kind = Object.keys(cell.action)[0];
    if (kind !== 'spend' && kind !== 'consume') return;
    const result = cell.result.err ?? 'ok';
    if (result !== 'ok' && !SIX.includes(result)) return;
    const act = cell.action[kind];
    const comparison = kind === 'consume' && act.c.comparison === 'latestEvent'
      ? { view: act.view, said: act.view < before.kel.length ? be32(before.kel[act.view].said) : null }
      : null;
    rows.push({
      kind,
      requirement: requirementOf(act.c),
      comparison,
      upper: act.upper,
      presented: act.a ? factsOf(act.a) : null,
      checkpoint: hex(ser(datumOf(before))),
      held: before.tokens.map((t, i) => ({ holder: HOLDERS[t.holder], withDatum: i % 2 === 1, name: nameOf(factsOf(t.attestation)) })),
      expected: result === 'ok' ? 'Accepted' : result,
    });
  });
  // the cells the oracle holds, counted before the same cell reached by another trace is folded into one row
  const held = {};
  rows.forEach((r) => { held[r.expected] = (held[r.expected] || 0) + 1; });
  const seen = new Set();
  const unique = rows.filter((r) => { const key = JSON.stringify(r, (_k, v) => (typeof v === "bigint" ? v.toString() : v)); if (seen.has(key)) return false; seen.add(key); return true; });
  const counters = {};
  unique.forEach((r) => { counters[r.expected] = (counters[r.expected] || 0) + 1; r.id = `${r.kind}_${r.expected}_${String(counters[r.expected]).padStart(3, '0')}`; });
  return { unique, held };
};

// --- the name table -------------------------------------------------------------------------------
const BASE = { registry: REGISTRY, aid: AID, s: 4, d: be32(404), ee: 3, k: keysOf(11), n: keysOf(12), attestedAt: 1_764_000_000_000, count: 3 };
const WEIGHTED = C(1, [L([L([C(0, [I(1), I(2)]), C(0, [I(1), I(2)])]), L([C(0, [I(1), I(1)])])])]);
const nameFacts = () => {
  const rows = [['base', BASE]];
  const vary = (label, patch) => rows.push([label, { ...BASE, ...patch }]);
  vary('registry-changed', { registry: 'b9'.repeat(32) });
  vary('aid-changed', { aid: Buffer.from('E' + 'B'.repeat(43), 'ascii').toString('hex') });
  vary('s-changed', { s: 5 });
  vary('d-changed', { d: be32(405) });
  vary('ee-changed', { ee: 2 });
  vary('k-keys-changed', { k: keysOf(13) });
  vary('k-threshold-changed', { k: { keys: BASE.k.keys, threshold: C(0, [I(2)]) } });
  vary('n-keys-changed', { n: keysOf(14) });
  vary('n-threshold-changed', { n: { keys: BASE.n.keys, threshold: C(0, [I(2)]) } });
  vary('attested-at-changed', { attestedAt: 1_764_000_000_001 });
  vary('count-changed', { count: 4 });
  vary('k-and-n-swapped', { k: BASE.n, n: BASE.k });
  vary('several-keys', { k: { keys: [be32(21), be32(22), be32(23)], threshold: C(0, [I(2)]) }, n: { keys: [be32(24), be32(25)], threshold: C(0, [I(1)]) } });
  vary('weighted-threshold', { k: { keys: [be32(31), be32(32)], threshold: WEIGHTED }, n: keysOf(33) });
  vary('chunked-digest', { d: 'cd'.repeat(70) });
  vary('zero-values', { s: 0, ee: 0, attestedAt: 0, count: 0 });
  vary('large-time', { attestedAt: 4_294_967_296_000 });
  return rows;
};
const nameRows = (corpus) => {
  const rows = nameFacts().map(([id, f]) => ({ id: id.replaceAll('-', '_'), facts: f }));
  const seen = new Set(rows.map((r) => nameOf(r.facts)));
  // every distinct attestation the oracle's states hold or its cells present
  const atts = [];
  const note = (a) => { if (a && !atts.some((x) => M.eq(x, a))) atts.push(a); };
  const visit = (s) => s.tokens.forEach((t) => note(t.attestation));
  const checked = M.checkCorpus(corpus);
  checked.stepsOf.forEach(({ before, cell }) => { visit(before); const k = Object.keys(cell.action)[0]; if (k === 'spend' || k === 'consume') note(cell.action[k].a); });
  atts.forEach((a, i) => { const f = factsOf(a); const n = nameOf(f); if (!seen.has(n)) { seen.add(n); rows.push({ id: `oracle_${String(i + 1).padStart(3, '0')}`, facts: f }); } });
  return rows.map((r) => ({ ...r, serialised: hex(ser(attestationData(r.facts))), name: nameOf(r.facts) }));
};

// --- rendering: Aiken -----------------------------------------------------------------------------
const aikenBytes = (h) => `#"${h}"`;
const aikenOption = (x, f) => (x === null ? 'None' : `Some(${f(x)})`);
const aikenThreshold = (d) => aikenBytes(hex(ser(d)));
const aikenKeys = (k) => `Keys { digests: [${k.keys.map(aikenBytes).join(', ')}], threshold: data(${aikenThreshold(k.threshold)}) }`;
const aikenFacts = (f) => `PresentedAttestation {
      registry: ${aikenBytes(f.registry)},
      aid: ${aikenBytes(f.aid)},
      attestation: Attestation {
        s: ${f.s},
        d: ${aikenBytes(f.d)},
        ee: ${f.ee},
        k: ${aikenKeys(f.k)},
        n: ${aikenKeys(f.n)},
        attested_at: ${f.attestedAt},
        count: ${f.count},
      },
    }`;
const aikenVerdict = (e) => (e === 'Accepted' ? 'Accepted' : `Refused(${e[0].toUpperCase()}${e.slice(1)})`);
const aikenRow = (r) => `/// ${r.kind}, ${r.expected}
pub fn row_${r.id}() -> VerdictRow {
  VerdictRow {
    requirement: ${aikenOption(r.requirement, (q) => `Requirement { min_count: ${q.minCount}, max_age: ${q.maxAge} }`)},
    comparison: ${r.comparison ? `LatestEvent { view: ${r.comparison.view}, said: ${aikenOption(r.comparison.said, aikenBytes)} }` : 'Establishment'},
    upper: ${r.upper},
    presented: ${aikenOption(r.presented, aikenFacts)},
    checkpoint: ${aikenBytes(r.checkpoint)},
    held: [${r.held.map((h) => `Held { holder: ${h.holder}, with_datum: ${h.withDatum ? 'True' : 'False'}, name: ${aikenBytes(h.name)} }`).join(', ')}],
    expected: ${aikenVerdict(r.expected)},
  }
}

test row_${r.id}_verdict() {
  check_row(row_${r.id}())
}
`;
const aikenName = (r) => `/// ${r.id}
pub fn name_${r.id}() -> NameRow {
  NameRow {
    facts: ${aikenFacts(r.facts)},
    serialised: ${aikenBytes(r.serialised)},
    name: ${aikenBytes(r.name)},
  }
}

test name_${r.id}_agrees() {
  check_name(name_${r.id}())
}
`;

const renderAiken = (verdicts, names) => {
  const counts = {};
  verdicts.forEach((r) => { counts[r.expected] = (counts[r.expected] || 0) + 1; });
  const tally = ['Accepted', ...SIX].map((k) => `////   ${k.padEnd(20)} ${counts[k] || 0}`).join('\n');
  return `//// GENERATED by scripts/freshness-vectors.mjs from simulator/freshness/corpus.json (the Lean \`step\`, run by
//// FreshnessTraceDriver.lean) and the token-name encoding of the design page. DO NOT EDIT.
//// \`node scripts/freshness-vectors.mjs --check\` regenerates and rejects drift.
////
//// Verdict rows: every spend and consume cell of the corpus whose Lean result is accepted or one of the six
//// refusals of \`fresh\`, projected to the inputs of the library; the expected verdict is the Lean's recorded result.
//// Name rows: attestation facts and their token names, serialised and hashed by an independent implementation.
////
//// Rows by expected verdict:
${tally}
////
//// Projection of the Lean model onto bytes:
////   attestation policy        28 bytes of 0xa7
////   registry name             32 bytes of 0xb8
////   identifier                the 44 characters of "E" followed by 43 "A"
////   Key n                     one key digest, n as 32 bytes big-endian, threshold Unweighted 1
////   Digest d                  n as 32 bytes big-endian
////   checkpoint                version 2 Live datum at the checkpoint position with the key material of its
////                             establishment event; with none, a termination-pending datum (no Live checkpoint)
////   token                     one output holding one unit of the asset (policy, name of its attestation)

use aiken/builtin
use aiken/cbor
use aiken/collection/list
use cardano/address.{Address, VerificationKey}
use cardano/assets
use cardano/transaction.{InlineDatum, NoDatum, Output}
use cardano_keri/freshness.{
  Accepted, Attestation, Comparison, Establishment, Keys, LatestEvent,
  NoAttestation, NotCheckpointState, NotLatestEvent, NotMinted, PresentedAttestation,
  Refused, Requirement, TooFewWitnesses, TooOld, Verdict, attestation_name,
  fresh, serialise_attestation,
}

pub const policy: ByteArray = #"${POLICY}"

pub const registry: ByteArray = #"${REGISTRY}"

/// One token output of a row: who holds it, whether it carries a datum, the token's name.
pub type Held {
  holder: Int,
  with_datum: Bool,
  name: ByteArray,
}

pub type VerdictRow {
  requirement: Option<Requirement>,
  comparison: Comparison,
  upper: Int,
  presented: Option<PresentedAttestation>,
  checkpoint: ByteArray,
  held: List<Held>,
  expected: Verdict,
}

pub type NameRow {
  facts: PresentedAttestation,
  serialised: ByteArray,
  name: ByteArray,
}

pub fn data(bytes: ByteArray) -> Data {
  expect Some(d): Option<Data> = cbor.deserialise(bytes)
  d
}

/// The output of a held token: the holder picks the address, the row the datum.
pub fn output(h: Held) -> Output {
  Output {
    address: Address {
      payment_credential: VerificationKey(builtin.blake2b_224(builtin.integer_to_bytearray(True, 1, h.holder))),
      stake_credential: None,
    },
    value: assets.from_asset(policy, h.name, 1),
    datum: if h.with_datum {
      InlineDatum(data(#"d8799f01ff"))
    } else {
      NoDatum
    },
    reference_script: None,
  }
}

pub fn run(r: VerdictRow) -> Verdict {
  fresh(
    policy,
    registry,
    r.requirement,
    r.comparison,
    r.upper,
    r.presented,
    data(r.checkpoint),
    list.map(r.held, output),
  )
}

pub fn check_row(r: VerdictRow) -> Bool {
  run(r) == r.expected
}

pub fn check_name(n: NameRow) -> Bool {
  serialise_attestation(n.facts) == n.serialised && attestation_name(n.facts) == n.name
}

${verdicts.map(aikenRow).join('\n')}
${names.map(aikenName).join('\n')}
/// Every verdict row, in corpus order.
pub fn verdict_rows() -> List<VerdictRow> {
  [
${verdicts.map((r) => `    row_${r.id}(),`).join('\n')}
  ]
}

/// Every name row.
pub fn name_rows() -> List<NameRow> {
  [
${names.map((r) => `    name_${r.id}(),`).join('\n')}
  ]
}
`;
};

// --- rendering: Haskell ---------------------------------------------------------------------------
const hsStr = (h) => JSON.stringify(h);
const hsMaybe = (x, f) => (x === null ? 'Nothing' : `Just (${f(x)})`);
const hsKeys = (k) => `RowKeys{rkDigests = [${k.keys.map(hsStr).join(', ')}], rkThreshold = ${hsStr(hex(ser(k.threshold)))}}`;
const hsFacts = (f) => `RowFacts
                    { rfRegistry = ${hsStr(f.registry)}
                    , rfAid = ${hsStr(f.aid)}
                    , rfS = ${f.s}
                    , rfD = ${hsStr(f.d)}
                    , rfEe = ${f.ee}
                    , rfK = ${hsKeys(f.k)}
                    , rfN = ${hsKeys(f.n)}
                    , rfAttestedAt = ${f.attestedAt}
                    , rfCount = ${f.count}
                    }`;
const hsRow = (r) => `VerdictRow
        { vrId = ${hsStr(r.id)}
        , vrKind = ${hsStr(r.kind)}
        , vrRequirement = ${hsMaybe(r.requirement, (q) => `${q.minCount}, ${q.maxAge}`)}
        , vrComparison = ${hsMaybe(r.comparison, (c) => `${c.view}, ${c.said === null ? 'Nothing' : `Just ${hsStr(c.said)}`}`)}
        , vrUpper = ${r.upper}
        , vrPresented =${r.presented === null ? ' Nothing' : `
            Just
                ( ${hsFacts(r.presented)}
                )`}
        , vrCheckpoint = ${hsStr(r.checkpoint)}
        , vrHeld = [${r.held.map((h) => `(${h.holder}, ${h.withDatum ? 'True' : 'False'}, ${hsStr(h.name)})`).join(', ')}]
        , vrExpected = ${hsStr(r.expected)}
        }`;
const hsName = (r) => `NameRow
        { nrId = ${hsStr(r.id)}
        , nrFacts =
            ${hsFacts(r.facts).replaceAll('\n                ', '\n            ')}
        , nrSerialised = ${hsStr(r.serialised)}
        , nrName = ${hsStr(r.name)}
        }`;

const renderHaskell = (verdicts, names) => {
  const counts = {};
  verdicts.forEach((r) => { counts[r.expected] = (counts[r.expected] || 0) + 1; });
  const tally = ['Accepted', ...SIX].map((k) => `-- ${k.padEnd(20)} ${counts[k] || 0}`).join('\n');
  return `-- GENERATED by scripts/freshness-vectors.mjs from simulator/freshness/corpus.json and the token-name encoding of the
-- design page. DO NOT EDIT. \`node scripts/freshness-vectors.mjs --check\` regenerates and rejects drift.
--
-- The same rows as onchain/lib/cardano_keri/freshness_vectors.ak, as plain values: every field is hex text,
-- an integer or a list of them; the specification converts them to the library's types.
--
-- Rows by expected verdict:
${tally}
module Cardano.KERI.AID.Freshness.Vectors (
    VerdictRow (..),
    NameRow (..),
    RowFacts (..),
    RowKeys (..),
    policy,
    registry,
    verdictRows,
    nameRows,
) where

-- | The attestation policy of the projection: 28 bytes of 0xa7, as hex.
policy :: String
policy = ${hsStr(POLICY)}

-- | The registry name of the projection: 32 bytes of 0xb8, as hex.
registry :: String
registry = ${hsStr(REGISTRY)}

-- | Key digests and the hex of the Plutus Data of the threshold.
data RowKeys = RowKeys
    { rkDigests :: [String]
    , rkThreshold :: String
    }

-- | The facts of an attestation with the registry and the identifier they are for.
data RowFacts = RowFacts
    { rfRegistry :: String
    , rfAid :: String
    , rfS :: Integer
    , rfD :: String
    , rfEe :: Integer
    , rfK :: RowKeys
    , rfN :: RowKeys
    , rfAttestedAt :: Integer
    , rfCount :: Integer
    }

-- | One spend or consume cell of the Lean oracle, projected.
data VerdictRow = VerdictRow
    { vrId :: String
    , vrKind :: String
    , vrRequirement :: Maybe (Integer, Integer)
    -- ^ minimum count, maximum age
    , vrComparison :: Maybe (Integer, Maybe String)
    -- ^ the latest-event comparison: the view and the said of the event there; none is the establishment comparison
    , vrUpper :: Integer
    , vrPresented :: Maybe RowFacts
    , vrCheckpoint :: String
    -- ^ the Plutus Data of the checkpoint datum, as hex CBOR
    , vrHeld :: [(Integer, Bool, String)]
    -- ^ token outputs: holder, carries a datum, token name
    , vrExpected :: String
    -- ^ \`Accepted\` or the Lean's refusal name
    }

-- | One set of facts with its serialisation and token name.
data NameRow = NameRow
    { nrId :: String
    , nrFacts :: RowFacts
    , nrSerialised :: String
    , nrName :: String
    }

-- | Every verdict row, in corpus order.
verdictRows :: [VerdictRow]
verdictRows =
${verdicts.length ? '    [ ' + verdicts.map(hsRow).join('\n    , ') : '    []'}
    ]

-- | Every name row.
nameRows :: [NameRow]
nameRows =
${names.length ? '    [ ' + names.map(hsName).join('\n    , ') : '    []'}
    ]
`;
};

// --- main -----------------------------------------------------------------------------------------
const corpus = loadCorpus();
const { unique: verdicts, held: oracleCounts } = verdictRows(corpus);
const names = nameRows(corpus);
// The Aiken module is written as the formatter of the project leaves it, so that `aiken fmt --check` accepts it:
// the generator needs `aiken` on the path, in both modes.
const formatAiken = (text) => {
  try {
    return execFileSync('aiken', ['fmt', '--stdin'], { input: text, encoding: 'utf8', maxBuffer: 1 << 28 });
  } catch (e) {
    throw new Error(`the Aiken formatter is needed (aiken fmt --stdin): ${e.message}`);
  }
};
const outputs = [[AIKEN_OUT, formatAiken(renderAiken(verdicts, names))], [HASKELL_OUT, renderHaskell(verdicts, names)]];

const expectedCounts = { Accepted: 55, noAttestation: 25, notMinted: 3, notCheckpointState: 7, notLatestEvent: 4, tooFewWitnesses: 4, tooOld: 5 };
for (const [verdict, n] of Object.entries(expectedCounts)) {
  const got = oracleCounts[verdict] || 0;
  if (got !== n) throw new Error(`the oracle holds ${got} cells for ${verdict}; the mandate counted ${n}`);
  if (!verdicts.some((r) => r.expected === verdict)) throw new Error(`no verdict row for ${verdict}`);
}

if (process.argv.includes('--check')) {
  let drift = false;
  for (const [path, text] of outputs) {
    let current = '';
    try { current = readFileSync(path, 'utf8'); } catch { /* absent: drift */ }
    if (current !== text) { console.error(`${path} differs from what the generator writes`); drift = true; }
  }
  if (drift) process.exit(1);
  console.log(`freshness vectors current: ${verdicts.length} verdict rows, ${names.length} name rows`);
} else {
  for (const [path, text] of outputs) writeFileSync(path, text);
  console.log(`wrote ${verdicts.length} verdict rows and ${names.length} name rows`);
}
