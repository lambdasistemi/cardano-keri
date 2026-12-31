#!/usr/bin/env node
// Generates the checkpoint validator's tests of the Lean suspension rows:
//   onchain/validators/checkpoint_register_suspension_row_tests.ak
// from lean/checkpoint-suspension-rows.jsonl, the rows lean/CheckpointSuspensionDriver.lean prints.
//
//   node scripts/checkpoint-suspension-vectors.mjs            # write the module
//   node scripts/checkpoint-suspension-vectors.mjs --check    # exit 1 when the module drifts
//
// A step row is one action attempted on one state; `result: null` is a refusal. Each row the checkpoint validator
// spends becomes a transaction. For an accepted row the successor, its value and every payment are the Lean's `result`.
// For a refused row the transaction is the one the actor would build for that action.
//
// The checkpoint validator reads no signed event: signatures, the committed next keys, witness receipts and event
// digests are the change policy's, the fact policy's and the claim policy's. So the script states which conditions are
// the validator's own (`decidedHere`, below). A refused row that breaks one of them carries the attestation, and the
// validator itself refuses it. A refused row that breaks none is refused by those policies: it runs on the policy that
// decides it, over the transaction the row describes (its mint, its receipts, its facts and signatures), where the one
// condition the row names is the only one that fails; and the validator alone, given the attestation, accepts it. An
// accepted row must satisfy every condition, and each accepted row that needs an attestation is also run without it,
// refused.
import { execFileSync } from 'node:child_process';
import { createPrivateKey, sign } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const input = resolve(root, 'lean/checkpoint-suspension-rows.jsonl');
const aikenOut = resolve(root, 'onchain/validators/checkpoint_register_suspension_row_tests.ak');

const rows = readFileSync(input, 'utf8').trim().split('\n').map((line) => JSON.parse(line));
const params = rows[0];
const expected = { kind: 'parameters', D: 100, B: 5, P: 2, W: 1, window: 3, stake: 11, treasuryAmount: 7 };
for (const [key, value] of Object.entries(expected)) {
  if (params[key] !== value) throw new Error(`parameter ${key} is ${params[key]}, the fixture assumes ${value}`);
}
const { D, B, P, window, stake, treasuryAmount } = params;

const assert = (condition, message) => {
  if (!condition) throw new Error(message);
};
const bool = (b) => (b ? 'True' : 'False');

// Receipts of the outgoing quorum that are signatures of its witnesses over another event than the rotation: the
// witnesses of the two-key log (their seeds are the committed test fixtures) sign the bytes of another log's rotation.
// The control: signing the rotation's own bytes gives the committed receipts of the handover.
const receiptsOverAnotherEvent = () => {
  const vectors = readFileSync(resolve(root, 'onchain/lib/cardano_keri/checkpoint/advance_vectors.ak'), 'utf8');
  const eventOf = (name) => {
    const match = vectors.match(new RegExp(`pub const ${name}: AdvanceEvidence =\\s*AdvanceEvidence \\{\\s*event_bytes: #"([0-9a-f]+)"`));
    assert(match, `no evidence named ${name}`);
    return Buffer.from(match[1], 'hex');
  };
  const receiptOf = (name, index) => {
    const block = vectors.slice(vectors.indexOf(`pub const ${name}: AdvanceEvidence`));
    const receipts = block.slice(block.indexOf('wit_receipts'));
    const match = receipts.match(new RegExp(`\\(\\s*${index},\\s*#"([0-9a-f]+)"`));
    assert(match, `no receipt ${index} in ${name}`);
    return match[1];
  };
  const seeds = JSON.parse(readFileSync(resolve(root, 'offchain/test/keri-fixtures/fixtures/advance.json'), 'utf8')).adv_wit_2key.signer_seeds.witness_outgoing;
  const signWith = (seed, message) => sign(null, message, createPrivateKey({
    key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), Buffer.from(seed, 'hex')]),
    format: 'der',
    type: 'pkcs8',
  })).toString('hex');
  const rotation = eventOf('pos_adv_wit_2key_evidence');
  const another = eventOf('pos_adv_keep_evidence');
  // handover_receipts of advance_split_tests.ak: the cut witness's receipt at 0 and the retained one at 1.
  const control = [signWith(seeds[0].seed_hex, rotation), signWith(seeds[1].seed_hex, rotation)];
  assert(control[0] === receiptOf('v7_cut_witness_receipt_evidence', 0), 'the cut witness signs another message than the rotation bytes');
  assert(control[1] === receiptOf('pos_adv_wit_2key_evidence', 0), 'the retained witness signs another message than the rotation bytes');
  const signed = [signWith(seeds[0].seed_hex, another), signWith(seeds[1].seed_hex, another)];
  assert(signed[0] !== control[0] && signed[1] !== control[1], 'the other event is the rotation');
  return `/// Receipts of the outgoing quorum that its witnesses signed over the bytes of another event.
fn receipts_over_another_event() -> List<(Int, ByteArray)> {
  [(0, #"${signed[0]}"), (1, #"${signed[1]}")]
}`;
};

// The forms of a Lean state.
const formOf = (state) => {
  if (state.base) {
    const inner = state.base.state;
    if (inner.checkpointLive) return { form: 'base', l: inner.checkpointLive.l };
    throw new Error(`a row starts from a state this module cannot spend: ${JSON.stringify(state)}`);
  }
  if (state.checkpointClaimed) return { form: 'claimed', l: state.checkpointClaimed.live, claim: state.checkpointClaimed.claim };
  if (state.checkpointSuspended) return { form: 'suspended', l: state.checkpointSuspended.live, rotation: state.checkpointSuspended.rotation };
  throw new Error(`unknown state: ${JSON.stringify(state)}`);
};

// A deposit is signed by the keys of the successor, over an intent that names the spent output, the sequence number and
// the epoch of the rotation. Its rows run on the signed fixture (suspension_fixture.signed_old, signed_new, signed_sn):
// the spent state and its successor stand for the Lean's, and the claim names the signed rotation's number. `role` is
// `old` or `new` for such a row.
const liveExpr = (l, role) => {
  if (role) return `signed_${role}()`;
  assert(l.bornAt === 0 && l.refundTo === 6, `the fixture assumes born at 0 and refund to 6: ${JSON.stringify(l)}`);
  return `live(${l.sn}, ${l.epoch}, ${bool(l.poisoned)}, ${bool(l.frozen)}, ${bool(l.toppedUp)})`;
};
const claimExpr = (c, role) => {
  assert(c.stake === stake, `a claim with another stake than the parameter: ${JSON.stringify(c)}`);
  return `claim(${c.suspender}, ${role ? 'signed_sn()' : c.rotation.sn}, ${c.rotation.digest}, ${c.openedAt})`;
};
const dataExpr = (s, role) => {
  if (s.form === 'base') return `no_record(${liveExpr(s.l, role)})`;
  if (s.form === 'claimed') return `claimed(${liveExpr(s.l, role)}, ${claimExpr(s.claim, role)})`;
  return `suspended(${liveExpr(s.l, role)}, ${s.rotation.sn}, ${s.rotation.digest})`;
};
const bondHeld = (s) => (s.form === 'suspended' || s.l.frozen ? 0 : B);
const stakeHeld = (s) => (s.form === 'claimed' ? stake : 0);
const heldOf = (s) => D + bondHeld(s) + s.l.pool + stakeHeld(s);
const lovelace = (units) => `mc + ${units} * unit`;

const actionOf = (action) => {
  if (action === 'settle') return { name: 'settle' };
  if (action.base) {
    const inner = action.base.action;
    if (typeof inner === 'string') return { name: inner, base: true };
    const [name] = Object.keys(inner);
    return { name, base: true, ...inner[name] };
  }
  const [name] = Object.keys(action);
  return { name, ...action[name] };
};

// Actions that are not spends of the checkpoint validator, or whose transaction the hand-written tests build.
const elsewhere = {
  register: 'the application mints the checkpoint',
  convict: 'the conviction transaction is built by the hand-written suspension tests',
  poison: 'no checkpoint spend poisons',
};

// A rotation as the successor state a transaction would carry.
const rotatedLive = (l, sn, deposit) => {
  const paid = l.pool >= P;
  return {
    live: { ...l, sn, epoch: l.epoch + 1, poisoned: false, toppedUp: false, frozen: deposit ? false : l.frozen, pool: paid ? l.pool - P : l.pool },
    paid,
  };
};

// The model has one refutation: a rotation the checkpoint accepts without the claim refutes it (issue 997). Today's
// validators keep the earlier rule. A rotation below the claimed number is the validator's RefuteEarlier; above it, or
// at it with another digest, they refuse. Those rows are the open difference, listed here by name. The generator
// fails when a listed row is not accepted by the model or is no longer refused, and when a row that differs is not
// listed; the list can only get shorter.
const open997 = new Map([
  [40, { check: 'reusedKeysRefused', action: 'refute', refusedBy: 'validator' }],
  [42, { check: 'reusedKeysRefused', action: 'refute', refusedBy: 'policy' }],
  [72, { check: 'anyNumberAdvance', action: 'rotate', refusedBy: 'validator' }],
  [73, { check: 'anyNumberAdvance', action: 'rotate', refusedBy: 'policy' }],
]);

// The number and digest of the rotation a row presents on a claimed checkpoint. A plain rotation names no digest: the
// row says which confirmation its scenario has at the number it advances to. Where the scenario has none, the model
// refuses whatever is presented, and the transaction presents the claimed event, so that only the confirmation is missing.
const presentedBy = (row, claimed) => {
  const a = actionOf(row.action);
  if (a.rotation) return a.rotation;
  assert(row.confirmed?.sn === a["sn'"], `an advance without its confirmation: ${JSON.stringify(row.action)}`);
  if (row.confirmed.digest !== null) return { sn: a["sn'"], digest: row.confirmed.digest };
  assert(row.result === null, `an advance accepted without a confirmation: ${JSON.stringify(row.action)}`);
  return { sn: a["sn'"], digest: claimed.digest };
};

// The action as today's validator takes it: below the claimed number, the refutation by an earlier rotation.
const validatorAction = (row) => {
  const a = actionOf(row.action);
  if (!row.state.checkpointClaimed || !['rotate', 'refute'].includes(a.name)) return a;
  const claimed = row.state.checkpointClaimed.claim.rotation;
  const shown = presentedBy(row, claimed);
  if (shown.sn >= claimed.sn) return a;
  assert(a.op !== 'deposit', `a deposit below the claimed number has no redeemer: ${JSON.stringify(row.action)}`);
  return { name: 'refuteEarlier', rotation: shown, payee: a.payee };
};

// Which of today's validators refuses an accepted row of a claimed checkpoint, if one does.
const refusesAnAcceptedRow = (row, s, a) => {
  if (row.result === null || s.form !== 'claimed' || !['rotate', 'refute'].includes(a.name)) return null;
  const shown = presentedBy(row, s.claim.rotation);
  if (shown.sn > s.claim.rotation.sn) return 'validator';
  return shown.digest !== s.claim.rotation.digest ? 'policy' : null;
};

// What the validator itself decides, from the state, the action and the slot.
const decidedHere = (s, a, slot, evidence) => {
  switch (a.name) {
    case 'suspend':
      return s.form === 'base' && !s.l.frozen;
    case 'rotate':
      if (a.op === 'deposit' && !evidence.deposit) return false; // the signature of the new keys the validator verifies is absent
      if (s.form === 'claimed') return a["sn'"] === s.claim.rotation.sn;
      return s.form === 'base';
    case 'refute':
      return s.form === 'claimed' && a.rotation.sn === s.claim.rotation.sn;
    case 'refuteEarlier':
      return s.form === 'claimed' && a.rotation.sn < s.claim.rotation.sn;
    case 'lift':
      return s.form === 'suspended' && a.rotation.sn === s.rotation.sn;
    case 'settle':
      return s.form === 'claimed' && s.claim.openedAt + window <= slot;
    case 'topUp':
      return !s.l.toppedUp && a.x >= P;
    case 'freeze':
      return s.form === 'base' && s.l.pool < P && !s.l.frozen && !s.l.poisoned;
    default:
      throw new Error(`unknown action ${a.name}`);
  }
};

// The outputs an accepted flow pays, one per address.
const flowPayments = (flow) => {
  const owed = new Map();
  const add = (address, value) => owed.set(address, (owed.get(address) ?? 0) + value);
  const hunter = flow.base.hunter;
  if (hunter) add(hunter.addr, hunter.b + hunter.pool + hunter.dreg);
  if (flow.stakeOut) add(flow.stakeOut[0], flow.stakeOut[1]);
  assert(flow.base.refund === null && flow.base.convictor === null, 'a flow that convicts');
  assert(owed.size <= 1, `a flow that pays two addresses: ${JSON.stringify(flow)}`);
  return [...owed].filter(([, value]) => value > 0);
};

const transaction = (row, s, a) => {
  const slot = row.slot;
  const accepted = row.result !== null;
  const next = accepted ? formOf(row.result.state) : null;
  const input = lovelace(heldOf(s));
  assert(heldOf(s) === row.held, `the held amount of row ${JSON.stringify(row.state)} is ${row.held}, the form holds ${heldOf(s)}`);
  const own = (form, units) => `checkpoint_output(${dataExpr(form, signed)}, ${lovelace(units)})`;
  const payTo = (payments, more = []) => `[${[...payments.map(([address, value]) => `paid(${address}, ${value} * unit)`), ...more].join(', ')}]`;
  const donated = accepted ? row.result.flow.donation : (s.form === 'claimed' && ['rotate', 'refute', 'refuteEarlier'].includes(a.name) ? treasuryAmount : 0);
  const wrap = (tx) => (donated > 0 ? `donating(${tx}, ${donated} * unit)` : tx);
  const spend = (successor, others, mint, redeemers) =>
    `spending(${dataExpr(s, signed && 'old')}, ${input}, ${successor}, ${others}, ${mint}, ${redeemers})`;
  const redeemers = s.form === 'claimed' ? 3 : 2;
  const signed = a.op === 'deposit' ? 'new' : null;
  assert(a.op !== 'deposit' || s.form === 'claimed', `row ${JSON.stringify(row.state)}: a deposit on a state the signed fixture does not model`);

  switch (a.name) {
    case 'suspend': {
      const form = accepted ? next : { form: 'claimed', l: s.l, claim: { suspender: a.suspender, rotation: a.rotation, openedAt: slot, stake } };
      const units = accepted ? row.result.held : heldOf(s) + stake;
      return {
        redeemer: 'suspend()',
        attestation: 'claim_attested()',
        tx: (mint) => `opening(${spend(own(form, units), '[]', mint, 2)}, ${slot})`,
      };
    }
    case 'rotate':
    case 'refute':
    case 'refuteEarlier':
    case 'lift': {
      const sn = a.name === 'rotate' ? a["sn'"] : a.rotation.sn;
      const deposit = a.op === 'deposit';
      const payee = a.payee;
      const rotated = rotatedLive(s.l, sn, deposit);
      let form;
      let units;
      let payments;
      if (accepted) {
        form = next;
        units = row.result.held;
        payments = flowPayments(row.result.flow);
      } else {
        form = { form: 'base', l: rotated.live };
        // A suspended checkpoint is left only by posting the bond: a plain rotation or a refutation posts none.
        const posts = s.form === 'suspended' && a.name !== 'lift' ? 0 : (rotated.live.frozen ? 0 : B);
        units = D + posts + rotated.live.pool;
        const share = s.form === 'claimed' && a.name !== 'lift' ? stake - treasuryAmount : 0;
        const due = (rotated.paid ? P : 0) + share;
        payments = due > 0 ? [[payee, due]] : [];
      }
      return {
        redeemer: a.name === 'refuteEarlier' ? 'refute_earlier(1)' : (deposit ? (accepted ? 'signed_deposit()' : 'unsigned_deposit()') : 'advance(1, False)'),
        attestation: 'rotation_attested()',
        // a rotation is booked from the slot of its row: no refutation, advance or lift has a deadline
        tx: (mint) => `from_slot(${wrap(spend(own(form, units), payTo(payments), mint, redeemers))}, ${slot})`,
      };
    }
    case 'settle': {
      const suspender = s.form === 'claimed' ? s.claim.suspender : 4;
      const recorded = s.form === 'claimed' ? s.claim.rotation : (s.form === 'suspended' ? s.rotation : { sn: 2, digest: 20 });
      const form = accepted ? next : { form: 'suspended', l: s.l, rotation: recorded };
      const units = accepted ? row.result.held : D + s.l.pool;
      const payments = accepted ? flowPayments(row.result.flow) : [[suspender, B + stake]];
      return {
        redeemer: 'settle(1)',
        attestation: null,
        tx: (mint) => `from_slot(${spend(own(form, units), payTo(payments), mint, 1)}, ${slot})`,
      };
    }
    case 'topUp': {
      const form = accepted ? next : { ...s, l: { ...s.l, toppedUp: true, pool: s.l.pool + a.x } };
      const units = accepted ? row.result.held : heldOf(s) + a.x;
      return {
        redeemer: `top_up(${a.x} * unit)`,
        attestation: null,
        tx: (mint) => spend(own(form, units), '[]', mint, 1),
      };
    }
    case 'freeze': {
      assert(!accepted, 'no row accepts a freeze here');
      const form = { form: 'base', l: { ...s.l, frozen: true } };
      return {
        redeemer: 'freeze()',
        attestation: 'freeze_attested()',
        tx: (mint) => spend(own(form, D + s.l.pool), payTo([[a.payee, B]]), mint, 2),
      };
    }
    default:
      throw new Error(`unknown action ${a.name}`);
  }
};

// Every row kind and check name must be one this generator runs: a row added to the Lean fails here until it is mapped.
const mapped = {
  step: ['advanceClock', 'advanceRefutes', 'balance', 'convictedWhileClaimed', 'convictionInstance', 'duplicity', 'reusedKeysRefused', 'reusedKeysRefutation', 'reusedKeysSelfRefutation', 'emptyPool', 'followingUnread', 'forgedSuspensionNeverSettles', 'lateLift', 'lateRefutation', 'maintenance', 'maturity', 'noReopen', 'oldPosition', 'open', 'base', 'refuteClock', 'reserved', 'selfRefutation', 'topUpAmount', 'uncommitted', 'unsigned', 'wrongAdvance', 'anyNumberAdvance', 'wrongLift', 'wrongPhase', 'wrongRefutation'],
  read: ['advanceRefutes', 'convictedWhileClaimed', 'reusedKeysRefutation', 'forgedSuspensionNeverSettles', 'keys', 'lateLift', 'lateRefutation', 'settledValue', 'stake'],
  joint: ['advanceClock', 'confirmed', 'refuteClock'],
  replay: ['ordered'],
};
rows.slice(1).forEach((row, index) => {
  assert(Object.hasOwn(mapped, row.kind), `row ${index + 2}: a row kind this generator does not run: ${row.kind}`);
  assert(mapped[row.kind].includes(row.check), `row ${index + 2}: a ${row.kind} check this generator does not run: ${row.check}`);
});

const testName = (...parts) => parts.join('_').replace(/([a-z])([A-Z])/g, '$1_$2').toLowerCase();

const tests = [];
const skipped = [];
const counts = { accepted: 0, refusedHere: 0, refusedByPolicy: 0, differs: 0 };
const differing = new Set();
const plainAdvances = [];
// The tests that sit with the policies' own: the protected change policy and the fact policy over the two-key log
// (advance_split_tests.ak), and the claim policy (suspension_claim_tests.ak). `decidedBy` records, for every row a
// policy refuses, the test that runs it there.
const jointTests = [receiptsOverAnotherEvent()];
const claimTests = [];
const decidedBy = new Map();
// `--without-policy-test=<row>` leaves the policy tests of that row out: the completeness check below must then fail
// (the instrument's own control; the output is not written).
const withoutRow = Number((process.argv.find((arg) => arg.startsWith('--without-policy-test=')) ?? '').split('=')[1]) || null;
const policyTest = (line, section, text) => {
  if (line === withoutRow) return;
  (section === 'claim' ? claimTests : jointTests).push(text);
  decidedBy.set(line, [...(decidedBy.get(line) ?? []), text.match(/^test (\w+)\(/)[1]]);
};
const refusedTest = (name, call) => `test ${name}() fail {\n  ${call}\n}`;
const heldTest = (name, call) => `test ${name}() {\n  ${call}\n}`;

// A refusal of the protected change policy over a rotation in one form of the checkpoint (0 claimed, 1 suspended,
// 2 base): the receipts of the outgoing quorum, the event they are over, the recorded digest and the mint decide it.
const joint = (row, line, a, s, name) => {
  const e = row.evidence;
  assert(e.signature && e.commitment && e.following && !e.permissive, `row ${line}: a policy row whose rotation is not signed, committed, following`);
  const recorded = s.form === 'claimed' ? s.claim.rotation.digest : (s.form === 'suspended' ? s.rotation.digest : null);
  // the rotation presented: a refutation or lift names it; for a plain rotation, the confirmation the row states
  const presented = presentedBy(row, { digest: recorded ?? e.digest }).digest;
  const receipted = e.receipts !== null && e.receipts <= row.slot;
  const sameEvent = e.digest === presented;
  const matches = recorded === null || presented === recorded;
  assert(!(receipted && sameEvent && matches && e.mint), `row ${line}: nothing in the joint confirmation refuses it`);
  const receipts = !receipted ? '[]' : (sameEvent ? 'handover_receipts()' : 'receipts_over_another_event()');
  const form = { claimed: 0, suspended: 1, base: 2 }[s.form];
  policyTest(line, 'joint', refusedTest(`${name}_joint_refused`, `joint_run(${form}, ${receipts}, ${bool(matches)}, ${bool(e.mint)})`));
  return form;
};
const jointForms = new Set();

// A refusal of the claim policy or of the fact policy it relies on over the claim of a rotation.
const claim = (row, line, a, s, name) => {
  const e = row.evidence;
  const old = a.rotation.sn <= s.l.sn;
  assert([old, !e.signature, !e.commitment].filter(Boolean).length === 1, `row ${line}: a claim not refused for exactly one reason`);
  assert(e.following, `row ${line}: a claim row whose rotation does not follow`);
  if (old) {
    policyTest(line, 'claim', heldTest(`${name}_claim_refused`, '!claim_at_the_tip()'));
  } else if (!e.signature) {
    policyTest(line, 'claim', heldTest(`${name}_fact_refused`, '!fact_attests(unsigned_fact())'));
    policyTest(line, 'claim', heldTest(`${name}_claim_alone_holds`, 'claim_with_fact(unsigned_fact())'));
  } else {
    policyTest(line, 'claim', heldTest(`${name}_fact_refused`, 'let (_, f) = claim_of_unopened_keys()\n  !fact_attests(f)'));
    policyTest(line, 'claim', heldTest(`${name}_claim_alone_holds`, 'let (c, _) = claim_of_unopened_keys()\n  run(c)'));
  }
};
rows.forEach((row, index) => {
  if (row.kind !== 'step') return;
  const line = index + 1;
  const a = validatorAction(row);
  if (elsewhere[a.name]) {
    skipped.push(`row ${line} (${row.check}, ${a.name}): ${elsewhere[a.name]}`);
    return;
  }
  const s = formOf(row.state);
  const accepted = row.result !== null;
  assert(a.op !== 'deposit' || row.evidence.deposit === accepted, `row ${line}: a deposit is accepted exactly when the new keys signed it`);
  const own = decidedHere(s, a, row.slot, row.evidence);
  const by = refusesAnAcceptedRow(row, s, a);
  const listed = open997.get(line);
  assert((by === null) === (listed === undefined), `row ${line} (${row.check}, ${a.name}): ${by === null ? 'listed as an open difference, and nothing refuses it' : `refused by the ${by}, and not listed as an open difference`}`);
  if (listed) {
    assert(listed.check === row.check && listed.action === a.name && listed.refusedBy === by, `row ${line} is not the row the open difference lists: ${row.check}, ${a.name}, ${by}`);
    differing.add(line);
  }
  assert(!accepted || own || by === 'validator', `row ${line} is accepted and breaks a condition the validator decides`);
  const { redeemer, attestation, tx } = transaction(row, s, a);
  // The validator's earlier-refutation redeemer refuses a rotation that is not below the claim. These rows stated that
  // through the model's earlier action; the redeemer keeps its test on each.
  if (row.check === 'reusedKeysRefused' && a.name === 'refute') {
    const earlier = transaction(row, s, { ...a, name: 'refuteEarlier' });
    tests.push(`test ${testName('row', line, row.check, 'refute_earlier', by === null ? 'refused' : 'differs_997_refused')}() fail {\n  run_spend(${earlier.redeemer}, ${earlier.tx(earlier.attestation)})\n}`);
  }
  const byPolicy = !accepted && own;
  assert(!byPolicy || attestation !== null, `row ${line} is refused and nothing here or in a policy refuses it`);
  const mint = attestation === null ? 'nothing()' : attestation;
  const verdict = accepted ? 'accepted' : (byPolicy ? 'validator_alone_accepts' : 'refused');
  // below the claim the model's one action is the validator's other redeemer: the ordinary one refuses the transaction
  if (accepted && a.name === 'refuteEarlier') {
    tests.push(`test ${testName('row', line, row.check, actionOf(row.action).name, 'ordinary_redeemer_refused')}() fail {\n  run_spend(advance(1, False), ${tx(mint)})\n}`);
  }
  // With no claim open there is nothing to refute, which is all the model says: the transaction is the ordinary
  // advance, and the validator accepts it. Only the earlier-refutation redeemer, tested above, refuses it.
  if (!accepted && a.name === 'refute' && s.form === 'base') {
    assert(!byPolicy && by === null, `row ${line}: a refutation with no claim open is judged by a policy`);
    tests.push(`test ${testName('row', line, row.check, a.name, 'is_a_plain_advance')}() {\n  run_spend(${redeemer}, ${tx(mint)})\n}`);
    plainAdvances.push(line);
    return;
  }
  const name = testName('row', line, row.check, a.name, verdict);
  const call = (minted) => `run_spend(${redeemer}, ${tx(minted)})`;
  if (by === 'validator') {
    // the transaction the model accepts, and the validator refuses it. Two controls accept it: with the claim on the
    // presented rotation itself, and with only the claim's number moved to the presented one, so that the number alone
    // refuses it (the validator reads no digest here)
    const difference = testName('row', line, row.check, a.name, 'differs_997');
    const shown = presentedBy(row, s.claim.rotation);
    tests.push(`test ${difference}_validator_refuses() fail {\n  ${call(mint)}\n}`);
    for (const [control, rotation] of [
      ['claim_on_that_rotation', shown],
      ['claim_number_alone_moved', { ...s.claim.rotation, sn: shown.sn }],
    ]) {
      const at = transaction(row, { ...s, claim: { ...s.claim, rotation } }, a);
      tests.push(`test ${difference}_control_${control}_accepted() {\n  run_spend(${at.redeemer}, ${at.tx(at.attestation)})\n}`);
    }
    counts.differs += 1;
    return;
  }
  if (by === 'policy') {
    // the validator takes it; the joint policy refuses the digest, given the mint and the receipts of the model's row
    const e = row.evidence;
    assert(e.mint && e.receipts !== null && e.receipts <= row.slot && e.digest === presentedBy(row, s.claim.rotation).digest, `row ${line}: the policy would refuse it for another reason than the recorded digest`);
    tests.push(`test ${testName('row', line, row.check, a.name, 'differs_997_validator_alone_accepts')}() {\n  ${call(mint)}\n}`);
    jointForms.add(joint(row, line, a, s, testName('row', line, row.check, a.name, 'differs_997_policy')));
    counts.differs += 1;
    return;
  }
  // a row a policy refuses is accepted by the validator once the attestation is minted: the policy is the one refusing
  tests.push(accepted || byPolicy ? `test ${name}() {\n  ${call(mint)}\n}` : `test ${name}() fail {\n  ${call(mint)}\n}`);
  if (byPolicy) {
    const policyName = testName('row', line, row.check, a.name);
    if (a.name === 'suspend') claim(row, line, a, s, policyName);
    // the rows of an earlier refutation are run on their policies below
    else if (a.name !== 'refuteEarlier') jointForms.add(joint(row, line, a, s, policyName));
  }
  if (accepted) counts.accepted += 1;
  else if (byPolicy) counts.refusedByPolicy += 1;
  else counts.refusedHere += 1;
  if (accepted && attestation !== null) {
    tests.push(`test ${name}_needs_its_attestation() fail {\n  ${call('nothing()')}\n}`);
  }
});

for (const line of open997.keys()) assert(differing.has(line), `row ${line} is listed as an open difference and was not met`);

// A read row: what the two consumer decoders serve of the state at that slot. A slot is one waiting time, so the
// checkpoint born at slot 0 is served from slot 1.
const readExpr = (state) => {
  const convicted = state.base?.state.checkpointConvicted;
  if (convicted) return `no_record(terminated(${convicted.h.sn}, ${convicted.h.epoch}))`;
  return dataExpr(formOf(state));
};
const reads = rows.map((row, index) => ({ row, line: index + 1 })).filter(({ row }) => row.kind === 'read');
for (const { row, line } of reads) {
  const verdict = `${row.keys ? 'keys' : 'no_keys'}_${row.anchors ? 'anchors' : 'no_anchors'}`;
  tests.push(`test ${testName('row', line, row.check, 'read', verdict)}() {\n  reads(${readExpr(row.state)}, ${row.slot}, ${bool(row.keys)}, ${bool(row.anchors)})\n}`);
}
for (const served of ['keys', 'anchors']) {
  assert(reads.some(({ row }) => row[served]) && reads.some(({ row }) => !row[served]), `no read row serving and refusing ${served}`);
}

// A joint row: the protected change policy over a claimed checkpoint, given the receipts that exist at that slot, the
// mint and whether the claimed digest is the confirmed event's. Its tests sit with the joint policy's own, whose helper
// builds the signed rotation.
rows.forEach((row, index) => {
  if (row.kind !== 'joint') return;
  const e = row.evidence;
  assert(e.signature && e.commitment && e.following, `row ${index + 1}: a joint row without a signed, committed, following rotation`);
  const receipted = e.receipts !== null && e.receipts <= row.slot;
  const recorded = row.rotation.digest === e.digest;
  assert(row.holds === (receipted && recorded && e.mint), `row ${index + 1}: the receipts, the digest and the mint do not decide it`);
  const name = testName('row', index + 1, row.check, 'joint', row.holds ? 'holds' : 'refused');
  const call = `joint_row(${bool(receipted)}, ${bool(recorded)}, ${bool(e.mint)})`;
  jointTests.push(row.holds ? `test ${name}() {\n  ${call}\n}` : `test ${name}() fail {\n  ${call}\n}`);
});

// The rows of an earlier refutation that only the change policy, the fact policy and the joint confirmation decide run
// on those policies with the evidence the row carries. A row is one evidence table and one earlier rotation:
//   - the receipts of the outgoing quorum, the event they are over and the mint of the fact (earlierRefused, the keys
//     reused, the rotation at 2): the joint confirmation of the claim at 4, given the receipts of its signers;
//   - the rotation at the tip's own sequence number: the change policy's strict bound, under the protected policy;
//   - the rotation at 1 unsigned or uncommitted: the fact policy (and, for the commitments, the change policy).
const policyRows = { joint: 0, tip: 0, fact: 0 };
rows.forEach((row, index) => {
  // an advance at the tip's own number is the same spend below the claim as a refutation there
  if (row.kind !== 'step' || !['reusedKeysRefused', 'wrongAdvance'].includes(row.check)) return;
  const a = validatorAction(row);
  if (a.name !== 'refuteEarlier') return;
  const s = formOf(row.state);
  const e = row.evidence;
  const accepted = row.result !== null;
  const line = index + 1;
  if (s.form !== 'claimed') return;
  if (e.reused && e.signature && e.commitment && e.following && !e.permissive && a.rotation.sn === 2 && a.rotation.digest === 20 && s.claim.rotation.sn === 4) {
    const receipted = e.receipts !== null && e.receipts <= row.slot;
    const sameEvent = e.digest === a.rotation.digest;
    assert(accepted === (receipted && sameEvent && e.mint), `row ${line}: the receipts, the event they are over and the mint do not decide it`);
    const receipts = !receipted ? '[]' : (sameEvent ? 'handover_receipts()' : 'receipts_over_another_event()');
    const call = `joint_earlier(${receipts}, ${bool(e.mint)})`;
    const name = testName('row', line, row.check, a.name, 'joint', accepted ? 'holds' : 'refused');
    if (accepted) jointTests.push(heldTest(name, call));
    else policyTest(line, 'joint', refusedTest(name, call));
    policyRows.joint += 1;
  } else if (e.permissive && a.rotation.sn === s.l.sn && s.claim.rotation.sn > a.rotation.sn) {
    assert(!accepted, `row ${line}: a rotation at the tip's own sequence number is accepted`);
    const name = testName('row', line, row.check, a.name, 'tip');
    policyTest(line, 'joint', heldTest(`${name}_refused`, `!joint_at(recorded_over(at_the_tip(), 0, ${s.claim.rotation.sn}, sv.two_key_fact_name))`));
    jointTests.push(heldTest(`${name}_one_above_holds`, `joint_at(recorded_at(0, ${s.claim.rotation.sn}, sv.two_key_fact_name))`));
    policyRows.tip += 1;
  }
});
rows.forEach((row, index) => {
  if (row.kind !== 'step') return;
  const a = validatorAction(row);
  if (a.name !== 'refuteEarlier' || a.rotation.sn !== 1 || ![10, 11, 12].includes(a.rotation.digest)) return;
  const s = formOf(row.state);
  if (s.form !== 'claimed' || s.claim.rotation.sn !== 4 || !row.evidence.reused) return;
  const line = index + 1;
  const accepted = row.result !== null;
  assert(accepted === (a.rotation.digest === 10), `row ${line}: the earlier rotation at 1 is refused exactly when it is unsigned or uncommitted`);
  const name = testName('row', line, row.check, a.name);
  if (accepted) {
    jointTests.push(heldTest(`${name}_fact_holds`, 'earlier_fact(two_key(), as_it_is)'));
    jointTests.push(heldTest(`${name}_change_holds`, 'earlier_change(two_key(), as_it_is)'));
  } else if (a.rotation.digest === 11) {
    // the signature is the fact policy's: the change policy, given the fact, accepts the same rotation
    policyTest(line, 'joint', heldTest(`${name}_fact_refused`, '!earlier_fact(two_key(), flipped_signature)'));
    jointTests.push(heldTest(`${name}_change_holds`, 'earlier_change(two_key(), flipped_signature)'));
  } else {
    // the checkpoint commits to keys the signers do not open and the fact reveals those commitments: the fact policy
    // refuses, the change policy (which reads the fact's name, not its signatures) accepts the same rotation
    policyTest(line, 'joint', heldTest(`${name}_fact_refused`, '!earlier_fact(committing_to_unopened_keys(), revealing_unopened_keys)'));
    jointTests.push(heldTest(`${name}_change_holds`, 'earlier_change(committing_to_unopened_keys(), revealing_unopened_keys)'));
  }
  policyRows.fact += 1;
});
assert(policyRows.joint >= 4 && policyRows.tip >= 1 && policyRows.fact >= 3, `policy rows are missing: ${JSON.stringify(policyRows)}`);

// Every row a policy refuses runs on that policy, and the forms of the checkpoint it runs on each have an honest control.
// That is a row the model refuses with the validator's own conditions met, and a row of the open difference that only a
// policy refuses, whatever the model says of it.
rows.forEach((row, index) => {
  if (row.kind !== 'step') return;
  if (open997.get(index + 1)?.refusedBy !== 'policy') {
    if (row.result !== null) return;
    const a = validatorAction(row);
    if (elsewhere[a.name]) return;
    if (!decidedHere(formOf(row.state), a, row.slot, row.evidence)) return;
  }
  assert((decidedBy.get(index + 1) ?? []).length > 0, `row ${index + 1} is refused by a policy and no named test runs it there`);
});
// An omission the checks above did not refuse is itself a failure, and nothing is written.
assert(withoutRow === null, `no policy test of row ${withoutRow} was missed: the omission went unnoticed`);
for (const form of [...jointForms].sort()) {
  jointTests.push(heldTest(`joint_run_form_${form}_control_holds`, `joint_run(${form}, handover_receipts(), True, True)`));
}

// A replay row: the history in the order of its slots, each spend of it run as the step row of the same history and
// action runs it. The registration is the application's mint. The order of the slots is the ledger's on chain (an
// output is not spent before it exists), so it is compared here.
let replays = 0;
rows.forEach((row, index) => {
  if (row.kind !== 'replay') return;
  const slots = row.history.map(([at]) => at);
  const spends = row.history.slice(1).map(([at, action], k) => {
    const step = rows.find((other) => other.kind === 'step' && other.result !== null
      && JSON.stringify(other.history) === JSON.stringify(row.history.slice(0, k + 1))
      && JSON.stringify(other.action) === JSON.stringify(action)
      && JSON.stringify(other.evidence) === JSON.stringify(row.evidence));
    assert(step, `row ${index + 1}: no accepted step row for the spend ${JSON.stringify(action)}`);
    // each spend is run at the slot of the history, not at the slot of the step row it was found by
    assert(!open997.has(rows.indexOf(step) + 1), `row ${index + 1}: a history replays a row of the open difference`);
    const { redeemer, attestation, tx } = transaction({ ...step, slot: at }, formOf(step.state), validatorAction(step));
    return `run_spend(${redeemer}, ${tx(attestation)})`;
  });
  const ordered = slots.every((at, k) => k === 0 || slots[k - 1] <= at);
  assert(ordered === row.accepted, `row ${index + 1}: the order of the slots does not decide it`);
  const name = testName('row', index + 1, row.check, 'replay', row.accepted ? 'accepted' : 'refused');
  // the accepted history spends the claim at the slot it was opened at (equal slots are in order); the refused one spends
  // it before: each of its spends passes the validator alone, so that only the order refuses it
  assert(!row.accepted || slots.some((at, k) => k > 0 && slots[k - 1] === at), `row ${index + 1}: the accepted history never spends at the slot of the output it spends`);
  if (row.accepted) {
    tests.push(`test ${name}() {\n  ${[`in_order([${slots.join(', ')}])`, ...spends].join(' && ')}\n}`);
  } else {
    tests.push(`test ${name}_by_the_order() {\n  !in_order([${slots.join(', ')}])\n}`);
    tests.push(`test ${name}_each_spend_passes_alone() {\n  ${spends.join(' && ')}\n}`);
  }
  replays += 1;
});

// Non-vacuity: every action the validator decides has a row each way.
for (const action of ['suspend', 'rotate', 'refute', 'refuteEarlier', 'settle', 'lift', 'topUp']) {
  const mine = tests.filter((t) => t.includes(`_${action.replace(/([a-z])([A-Z])/g, '$1_$2').toLowerCase()}_`));
  assert(mine.some((t) => /_accepted\(\)/.test(t)), `no accepted row of ${action}`);
  assert(mine.some((t) => /_(refused|unattested)\(\) fail/.test(t)), `no refused row of ${action}`);
}

const header = `//// Generated by scripts/checkpoint-suspension-vectors.mjs from lean/checkpoint-suspension-rows.jsonl. Do not edit.
////
//// The Lean suspension rows run on the validators and the consumer decoders. The checkpoint validator:
//// ${counts.accepted} accepted, ${counts.refusedHere} refused by the validator, ${counts.refusedByPolicy} refused by a policy (the validator
//// alone accepts them given the attestation; the policy that refuses each runs in advance_split_tests.ak or
//// suspension_claim_tests.ak). Also
//// ${reads.length} reads and ${replays} replayed histories; the ${jointTests.length} policy tests of the joint and fact rows are in
//// advance_split_tests.ak, the ${claimTests.length} of the claim rows in suspension_claim_tests.ak.
////
//// Open difference, issue 997: the Lean accepts these rows and today's validators refuse them. A rotation above the
//// claimed number is refused by the checkpoint validator, one at it with another digest by the joint policy. Their
//// tests say \`differs_997\`; each fails on the day the validator it names accepts.
${[...open997].map(([line, d]) => `//// - row ${line} (${d.check}, ${d.action}): refused by the ${d.refusedBy}`).join('\n')}
////
//// The model refuses a refutation where no claim is open. On chain the same transaction is an ordinary advance, which
//// the validator accepts; the earlier-refutation redeemer refuses it. Rows: ${plainAdvances.join(', ')}.
////
//// Rows run elsewhere:
${skipped.map((s) => `//// - ${s}`).join('\n')}`;

const imports = `use aiken/cbor
use cardano/transaction.{Transaction}
use cardano_keri/consumer_checkpoint_datum.{decode_recorded}
use cardano_keri/consumer_checkpoint_datum_check.{params}
use cardano_keri/consumer_suspension_datum_check.{
  SuspensionVector, anchors_ok, keys_ok,
}
use cardano_keri/testing/registry_fixture.{
  application_policy, registry_name, state_policy,
}
use checkpoint_register
use suspension_fixture.{
  advance, change_policy, checkpoint_output, claim, claim_attested, claim_policy,
  claimed, d_reg, donating, freeze, freeze_attested, freeze_bond, from_slot,
  live, mc, network_id, nothing, no_record, opening, paid, premium, refute_earlier,
  rotation_attested, settle, signed_deposit, signed_new, signed_old, signed_sn,
  spending, spent_ref, stake, start, suspend, suspended, terminated, top_up,
  treasury_amount, unit, unsigned_deposit, window,
}`;

const helpers = `/// Whether the two consumer decoders serve of this datum, at slot \`at\`, what the row says.
fn reads(raw: Data, at: Int, keys: Bool, anchors: Bool) -> Bool {
  expect Some((registered, _)) =
    decode_recorded(no_record(live(0, 0, False, False, False)))
  let row = SuspensionVector {
    datum: cbor.serialise(raw),
    construction: Some(raw),
    decoded: None,
    aid: registered.aid,
    now: start + at * params().w,
    keys,
    anchors,
  }
  keys_ok(row) && anchors_ok(row)
}

fn in_order(slots: List<Int>) -> Bool {
  when slots is {
    [first, second, ..rest] -> first <= second && in_order([second, ..rest])
    _ -> True
  }
}`;

const runner = `fn run_spend(redeemer: Data, tx: Transaction) -> Bool {
  expect action: checkpoint_register.SpendRedeemer = redeemer
  checkpoint_register.checkpoint_register.spend(
    state_policy(),
    registry_name(),
    change_policy,
    #"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    #"ffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    network_id,
    d_reg,
    freeze_bond,
    premium,
    application_policy(),
    window,
    stake,
    treasury_amount,
    claim_policy,
    None,
    action,
    spent_ref(),
    tx,
  )
}`;

// The module as `aiken fmt` lays it out, so that formatting the tree changes nothing here.
const format = (text) => {
  const work = mkdtempSync(join(tmpdir(), 'suspension-fmt-'));
  try {
    const file = join(work, 'rows.ak');
    writeFileSync(file, text);
    execFileSync('aiken', ['fmt', file], { stdio: ['ignore', 'ignore', 'inherit'] });
    return readFileSync(file, 'utf8');
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
};
const rendered = format(`${[header, imports, runner, helpers, ...tests].join('\n\n')}\n`);

const jointOut = resolve(root, 'onchain/validators/advance_split_tests.ak');
const begin = '// Joint confirmation rows generated by scripts/checkpoint-suspension-vectors.mjs from the Lean suspension rows.';
const end = '// End of the generated joint confirmation rows.';
const jointSource = readFileSync(jointOut, 'utf8');
assert(jointSource.split(begin).length === 2 && jointSource.split(end).length === 2, 'the joint tests carry no section for the generated rows');
const [before, rest] = jointSource.split(begin);
const jointRendered = format(`${[before.trimEnd(), begin, ...jointTests, end].join('\n\n')}${rest.split(end)[1]}`);

const claimOut = resolve(root, 'onchain/validators/suspension_claim_tests.ak');
const claimBegin = '// Claim rows generated by scripts/checkpoint-suspension-vectors.mjs from the Lean suspension rows.';
const claimEnd = '// End of the generated claim rows.';
const claimSource = readFileSync(claimOut, 'utf8');
assert(claimSource.split(claimBegin).length === 2 && claimSource.split(claimEnd).length === 2, 'the claim tests carry no section for the generated rows');
const [claimBefore, claimRest] = claimSource.split(claimBegin);
const claimRendered = format(`${[claimBefore.trimEnd(), claimBegin, ...claimTests, claimEnd].join('\n\n')}${claimRest.split(claimEnd)[1]}`);

if (process.argv.includes('--check')) {
  let current = '';
  try {
    current = readFileSync(aikenOut, 'utf8');
  } catch {
    // a missing module is drift
  }
  if (current !== rendered) {
    console.error('checkpoint_register_suspension_row_tests.ak differs from the generator output');
    process.exit(1);
  }
  if (jointSource !== jointRendered) {
    console.error('the generated joint confirmation rows of advance_split_tests.ak differ from the generator output');
    process.exit(1);
  }
  if (claimSource !== claimRendered) {
    console.error('the generated claim rows of suspension_claim_tests.ak differ from the generator output');
    process.exit(1);
  }
} else {
  writeFileSync(aikenOut, rendered);
  writeFileSync(jointOut, jointRendered);
  writeFileSync(claimOut, claimRendered);
  console.log(`${reads.length} reads, ${jointTests.length} joint, ${claimTests.length} claim, ${replays} replayed; spends:`,`${counts.accepted} accepted, ${counts.refusedHere} refused by the validator, ${counts.refusedByPolicy} refused by a policy`);
}
