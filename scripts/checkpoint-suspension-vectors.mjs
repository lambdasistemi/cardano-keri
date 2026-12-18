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
// digests are the change policy's and the claim policy's. So the script states which conditions are the validator's
// own (`decidedHere`, below). A refused row that breaks one of them carries the attestation, and the validator itself
// refuses it. A refused row that breaks none is refused by those policies, and its transaction lacks the attestation.
// An accepted row must satisfy every one of them, and each accepted row that needs an attestation is also run without
// it, refused.
import { execFileSync } from 'node:child_process';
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

// The forms of a Lean state.
const formOf = (state) => {
  if (state.ordinary) {
    const inner = state.ordinary.state;
    if (inner.present) return { form: 'ordinary', l: inner.present.l };
    throw new Error(`a row starts from a state this module cannot spend: ${JSON.stringify(state)}`);
  }
  if (state.claimed) return { form: 'claimed', l: state.claimed.live, claim: state.claimed.claim };
  if (state.suspended) return { form: 'suspended', l: state.suspended.live, rotation: state.suspended.rotation };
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
  if (s.form === 'ordinary') return `ordinary(${liveExpr(s.l, role)})`;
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

// What the validator itself decides, from the state, the action and the slot.
const decidedHere = (s, a, slot, evidence) => {
  switch (a.name) {
    case 'suspend':
      return s.form === 'ordinary' && !s.l.frozen;
    case 'rotate':
      if (a.op === 'deposit' && !evidence.deposit) return false; // the signature of the new keys the validator verifies is absent
      if (s.form === 'claimed') return a["sn'"] === s.claim.rotation.sn;
      return s.form === 'ordinary';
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
      return s.form === 'ordinary' && s.l.pool < P && !s.l.frozen && !s.l.poisoned;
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
        form = { form: 'ordinary', l: rotated.live };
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
      const form = { form: 'ordinary', l: { ...s.l, frozen: true } };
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
  step: ['advanceClock', 'advanceRefutes', 'balance', 'convictedWhileClaimed', 'convictionInstance', 'duplicity', 'earlierRefused', 'earlierRefutation', 'earlierSelfRefutation', 'emptyPool', 'followingUnread', 'forgedSuspensionNeverSettles', 'lateLift', 'lateRefutation', 'maintenance', 'maturity', 'noReopen', 'oldPosition', 'open', 'ordinary', 'refuteClock', 'reserved', 'selfRefutation', 'topUpAmount', 'uncommitted', 'unsigned', 'wrongAdvance', 'wrongLift', 'wrongPhase', 'wrongRefutation'],
  read: ['advanceRefutes', 'convictedWhileClaimed', 'earlierRefutation', 'forgedSuspensionNeverSettles', 'keys', 'lateLift', 'lateRefutation', 'settledValue', 'stake'],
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
const counts = { accepted: 0, refusedHere: 0, refusedByPolicy: 0 };
rows.forEach((row, index) => {
  if (row.kind !== 'step') return;
  const line = index + 1;
  const a = actionOf(row.action);
  if (elsewhere[a.name]) {
    skipped.push(`row ${line} (${row.check}, ${a.name}): ${elsewhere[a.name]}`);
    return;
  }
  const s = formOf(row.state);
  const accepted = row.result !== null;
  assert(a.op !== 'deposit' || row.evidence.deposit === accepted, `row ${line}: a deposit is accepted exactly when the new keys signed it`);
  const own = decidedHere(s, a, row.slot, row.evidence);
  assert(!accepted || own, `row ${line} is accepted and breaks a condition the validator decides`);
  const { redeemer, attestation, tx } = transaction(row, s, a);
  const byPolicy = !accepted && own;
  assert(!byPolicy || attestation !== null, `row ${line} is refused and nothing here or in a policy refuses it`);
  const mint = attestation === null || byPolicy ? 'nothing()' : attestation;
  const verdict = accepted ? 'accepted' : (byPolicy ? 'unattested' : 'refused');
  const name = testName('row', line, row.check, a.name, verdict);
  const call = (minted) => `run_spend(${redeemer}, ${tx(minted)})`;
  tests.push(accepted ? `test ${name}() {\n  ${call(mint)}\n}` : `test ${name}() fail {\n  ${call(mint)}\n}`);
  if (accepted) counts.accepted += 1;
  else if (byPolicy) counts.refusedByPolicy += 1;
  else counts.refusedHere += 1;
  if (accepted && attestation !== null) {
    tests.push(`test ${name}_needs_its_attestation() fail {\n  ${call('nothing()')}\n}`);
  }
});

// A read row: what the two consumer decoders serve of the state at that slot. A slot is one waiting time, so the
// checkpoint born at slot 0 is served from slot 1.
const readExpr = (state) => {
  const pending = state.ordinary?.state.terminationPending;
  if (pending) return `ordinary(terminated(${pending.h.sn}, ${pending.h.epoch}))`;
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
const jointTests = [];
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
// on those policies with the evidence the row carries, beside the spend that lacks their attestation. They sit with the
// policies' own tests, whose helpers build the signed rotation. A row is one evidence table and one earlier rotation:
//   - the receipts of the outgoing quorum, the event they are over and the mint of the fact (earlierRefused, the keys
//     reused, the rotation at 2): the joint confirmation of the claim at 4;
//   - the rotation at the tip's own sequence number: the change policy's strict bound;
//   - the rotation at 1 unsigned or uncommitted: the fact policy.
const policyRows = { joint: 0, tip: 0, fact: 0 };
rows.forEach((row, index) => {
  if (row.kind !== 'step' || row.check !== 'earlierRefused') return;
  const a = actionOf(row.action);
  if (a.name !== 'refuteEarlier') return;
  const s = formOf(row.state);
  const e = row.evidence;
  const accepted = row.result !== null;
  if (s.form !== 'claimed') return;
  if (e.reused && e.signature && e.commitment && e.following && !e.permissive && a.rotation.sn === 2 && a.rotation.digest === 20 && s.claim.rotation.sn === 4) {
    const receipted = e.receipts !== null && e.receipts <= row.slot;
    const sameEvent = e.digest === a.rotation.digest;
    assert(accepted === (receipted && sameEvent && e.mint), `row ${index + 1}: the receipts, the event they are over and the mint do not decide it`);
    const receipts = !receipted ? '[]' : (sameEvent ? 'handover_receipts()' : 'receipts_of_another_event()');
    const call = `joint_earlier(${receipts}, ${bool(e.mint)})`;
    const name = testName('row', index + 1, row.check, a.name, 'joint', accepted ? 'holds' : 'refused');
    jointTests.push(accepted ? `test ${name}() {\n  ${call}\n}` : `test ${name}() fail {\n  ${call}\n}`);
    policyRows.joint += 1;
  } else if (e.permissive && a.rotation.sn === s.l.sn && s.claim.rotation.sn > a.rotation.sn) {
    assert(!accepted, `row ${index + 1}: a rotation at the tip's own sequence number is accepted`);
    const name = testName('row', index + 1, row.check, a.name, 'tip');
    jointTests.push(`test ${name}_refused() {\n  !advance_from(recorded_over(at_the_tip(), 0, ${s.claim.rotation.sn}, sv.two_key_fact_name))\n}`);
    jointTests.push(`test ${name}_one_above_holds() {\n  advance_from(recorded_at(0, ${s.claim.rotation.sn}, sv.two_key_fact_name))\n}`);
    policyRows.tip += 1;
  }
});
rows.forEach((row, index) => {
  if (row.kind !== 'step') return;
  const a = actionOf(row.action);
  if (a.name !== 'refuteEarlier' || a.rotation.sn !== 1 || ![10, 11, 12].includes(a.rotation.digest)) return;
  const s = formOf(row.state);
  if (s.form !== 'claimed' || s.claim.rotation.sn !== 4 || !row.evidence.reused) return;
  const accepted = row.result !== null;
  assert(accepted === (a.rotation.digest === 10), `row ${index + 1}: the earlier rotation at 1 is refused exactly when it is unsigned or uncommitted`);
  const edit = { 10: 'as_it_is', 11: 'flipped_signature', 12: 'uncommitted_keys' }[a.rotation.digest];
  const name = testName('row', index + 1, row.check, a.name, 'policies', accepted ? 'hold' : 'refused');
  jointTests.push(accepted ? `test ${name}() {\n  earlier_policies(${edit})\n}` : `test ${name}() {\n  !earlier_policies(${edit})\n}`);
  policyRows.fact += 1;
});
assert(policyRows.joint >= 4 && policyRows.tip >= 1 && policyRows.fact >= 3, `policy rows are missing: ${JSON.stringify(policyRows)}`);

// A replay row: the history in the order of its slots, each spend of it run as the step row of the same history and
// action runs it. The registration is the application's mint. The order of the slots is the ledger's on chain (an
// output is not spent before it exists), so it is compared here.
let replays = 0;
rows.forEach((row, index) => {
  if (row.kind !== 'replay') return;
  const slots = row.history.map(([at]) => at);
  const spends = row.history.slice(1).map(([, action], k) => {
    const step = rows.find((other) => other.kind === 'step' && other.result !== null
      && JSON.stringify(other.history) === JSON.stringify(row.history.slice(0, k + 1))
      && JSON.stringify(other.action) === JSON.stringify(action)
      && JSON.stringify(other.evidence) === JSON.stringify(row.evidence));
    assert(step, `row ${index + 1}: no accepted step row for the spend ${JSON.stringify(action)}`);
    const { redeemer, attestation, tx } = transaction(step, formOf(step.state), actionOf(step.action));
    return `run_spend(${redeemer}, ${tx(attestation)})`;
  });
  const ordered = slots.every((at, k) => k === 0 || slots[k - 1] <= at);
  assert(ordered === row.accepted, `row ${index + 1}: the order of the slots does not decide it`);
  const name = testName('row', index + 1, row.check, 'replay', row.accepted ? 'accepted' : 'refused');
  const order = `${row.accepted ? '' : '!'}in_order([${slots.join(', ')}])`;
  tests.push(`test ${name}() {\n  ${[order, ...spends].join(' && ')}\n}`);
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
//// ${counts.accepted} accepted, ${counts.refusedHere} refused by the validator, ${counts.refusedByPolicy} refused by the change or claim
//// policy (\`unattested\`: the transaction lacks the attestation those policies would not mint). Also
//// ${reads.length} reads and ${replays} replayed histories; the ${jointTests.length} joint confirmations are in
//// advance_split_tests.ak.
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
  live, mc, network_id, nothing, opening, ordinary, paid, premium, refute_earlier,
  rotation_attested, settle, signed_deposit, signed_new, signed_old, signed_sn,
  spending, spent_ref, stake, start, suspend, suspended, terminated, top_up,
  treasury_amount, unit, unsigned_deposit, window,
}`;

const helpers = `/// Whether the two consumer decoders serve of this datum, at slot \`at\`, what the row says.
fn reads(raw: Data, at: Int, keys: Bool, anchors: Bool) -> Bool {
  expect Some((registered, _)) =
    decode_recorded(ordinary(live(0, 0, False, False, False)))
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
    redeemer,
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
} else {
  writeFileSync(aikenOut, rendered);
  writeFileSync(jointOut, jointRendered);
  console.log(`${reads.length} reads, ${jointTests.length} joint, ${replays} replayed; spends:`,`${counts.accepted} accepted, ${counts.refusedHere} refused, ${counts.refusedByPolicy} unattested`);
}
