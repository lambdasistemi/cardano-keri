#!/usr/bin/env node
// One mutation control per premise of the one-step freeze.
//
//   nix shell github:NixOS/nixpkgs/<pin>#aiken github:NixOS/nixpkgs/<pin>#nodejs \
//     --command node scripts/check-freeze-mutants.mjs
//
// For each premise the Lean's `freeze` step names (a witnessed rotation, a later
// sequence number, a pool below the premium, not frozen, not poisoned) and for
// each further fact the validator checks (the successor datum, the successor
// value, the hunter's bond, the hunter output not being the successor, no mint),
// a copy of `onchain/` has exactly that check removed and the freeze tests are
// run over it. A mutant is KILLED when the copy still compiles and a freeze test
// fails; it SURVIVES when every test passes; a copy that does not compile proves
// nothing and is an error.
//
// The harness is itself controlled: the unmutated copy must pass, an edit that
// changes no behaviour (a comment) must survive, and every edit must change
// exactly one place in the source (it is rejected if its text is absent or
// occurs more than once).
//
// Only exit codes are read: the packaged compiler prints no diagnostics
// without a terminal, so a compile error and a failed test are told apart by
// running the same copy once with a filter that selects no test (compile
// only) and once with the freeze tests.
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { availableParallelism, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const onchain = join(root, 'onchain');

const REGISTER = 'validators/checkpoint_register.ak';
const OBSERVER = 'lib/cardano_keri/checkpoint/observer.ak';
const MESSAGE = 'lib/cardano_keri/checkpoint/message.ak';
const ATTEST = 'lib/cardano_keri/checkpoint/attest.ak';
const SPLIT = 'lib/cardano_keri/checkpoint/split.ak';

// The Lean's premises first, then the facts the validator also checks.
const mutants = [
  { name: 'short-pool', premise: 'l.pool < P', file: REGISTER, from: '  expect pool < premium\n', to: '  expect pool >= 0\n' },
  { name: 'unfrozen', premise: 'l.frozen = false', file: REGISTER, from: '        poisoned: False,\n        frozen: False,\n        born_at,\n        refund_to,\n        topped_up,\n        keys,\n      }\n    = old', to: '        poisoned: False,\n        frozen: _,\n        born_at,\n        refund_to,\n        topped_up,\n        keys,\n      }\n    = old' },
  { name: 'unpoisoned', premise: 'l.poisoned = false', file: REGISTER, from: '        poisoned: False,\n        frozen: False,\n        born_at,\n        refund_to,\n        topped_up,\n        keys,\n      }\n    = old', to: '        poisoned: _,\n        frozen: False,\n        born_at,\n        refund_to,\n        topped_up,\n        keys,\n      }\n    = old' },
  { name: 'successor-datum', premise: 'the successor is the same live state frozen', file: REGISTER, from: '  expect state_output.datum == InlineDatum(datum.write(frozen))\n', to: '' },
  { name: 'successor-value', premise: 'the successor holds Mc + D + pool', file: REGISTER, from: 'held_value(checkpoint_min_ada, d_reg, freeze_bond, frozen, pool)', to: 'held_value(checkpoint_min_ada, d_reg, freeze_bond, old, pool)' },
  { name: 'hunter-bond', premise: 'the hunter receives B', file: REGISTER, from: '  ) >= freeze_bond && repays(hunter, own_ref)\n}\n\n/// Convict', to: '  ) >= 0 && repays(hunter, own_ref)\n}\n\n/// Convict' },
  { name: 'hunter-is-not-the-successor', premise: 'the hunter output holds no token', file: REGISTER, from: 'quantity_of(hunter.value, registry.policy, aid_name) == 0 && lovelace_of(', to: 'True && lovelace_of(' },
  { name: 'mints-nothing', premise: 'a freeze mints and burns nothing', file: REGISTER, from: '  expect quantity_of(mint, registry.policy, aid_name) == 0\n  let frozen = CheckpointLive {', to: '  let frozen = CheckpointLive {' },
  { name: 'binding-action-tag', premise: 'the attestation names the action of this spend', file: REGISTER, from: '    tag: "cardano-keri/advance/v1",\n    action,\n', to: '    tag: "cardano-keri/advance/v1",\n    action: 1,\n' },
  { name: 'binding-policy', premise: 'the attestation names this checkpoint policy', file: REGISTER, from: '    checkpoint_policy,\n    spent: own_ref,\n', to: '    checkpoint_policy: #"",\n    spent: own_ref,\n' },
  { name: 'binding-spent-output', premise: 'the attestation names the spent output', file: REGISTER, from: '    spent: own_ref,\n    successor_index,\n  }\n  quantity_of', to: '    spent: OutputReference { transaction_id: #"", output_index: 0 },\n    successor_index,\n  }\n  quantity_of' },
  { name: 'binding-successor-index', premise: 'the attestation names the successor index of this spend', file: REGISTER, from: '    successor_index,\n  }\n  quantity_of', to: '    successor_index: 0,\n  }\n  quantity_of' },
  { name: 'binding-asset-present', premise: 'the change attestation is in the mint field', file: REGISTER, from: 'blake2b_256(builtin.serialise_data(claim))) == 1\n}\n\ntype Claimed', to: 'blake2b_256(builtin.serialise_data(claim))) >= 0\n}\n\ntype Claimed' },
  { name: 'binding-exactly-one', premise: 'the change attestation is at exactly +1', file: REGISTER, from: 'blake2b_256(builtin.serialise_data(claim))) == 1\n}\n\ntype Claimed', to: 'blake2b_256(builtin.serialise_data(claim))) >= 1\n}\n\ntype Claimed' },
  { name: 'successor-address', premise: 'the successor is at the checkpoint address', file: REGISTER, from: '  expect state_output.address == from_script(own_hash)\n  expect state_output.datum == InlineDatum(datum.write(frozen))', to: '  expect state_output.datum == InlineDatum(datum.write(frozen))' },
  { name: 'successor-by-claimed-index', premise: 'the successor is the output at the claimed index', file: REGISTER, from: '  expect Some(state_output) = list.at(outputs, successor_index)\n  expect state_output.address == from_script(own_hash)\n  expect state_output.datum == InlineDatum(datum.write(frozen))', to: '  expect Some(state_output) = list.at(outputs, 0)\n  expect state_output.address == from_script(own_hash)\n  expect state_output.datum == InlineDatum(datum.write(frozen))' },
  { name: 'change-freeze-successor-frozen', premise: 'the change policy requires the frozen copy at the claimed index', file: ATTEST, from: '        frozen: True,', to: '        frozen: False,' },
  { name: 'change-freeze-successor-index', premise: 'the change policy reads the output at the claimed index', file: ATTEST, from: '  expect Some(state_output) = list.at(tx.outputs, successor_index)\n  expect state_output.address == from_script(claim.checkpoint_policy)\n  expect\n    state_output.datum == InlineDatum(', to: '  expect Some(state_output) = list.at(tx.outputs, 0)\n  expect state_output.address == from_script(claim.checkpoint_policy)\n  expect\n    state_output.datum == InlineDatum(' },
  { name: 'change-freeze-successor-address', premise: 'the change policy requires the checkpoint address', file: ATTEST, from: '  expect state_output.address == from_script(claim.checkpoint_policy)\n  expect\n    state_output.datum == InlineDatum(', to: '  expect\n    state_output.datum == InlineDatum(' },
  { name: 'fact-rotation-signatures', premise: 'the rotation is signed at the current threshold', file: SPLIT, from: '    evaluate(\n      f.cur_threshold,\n      list.length(f.cur_keys),\n      positions_in(f.cur_keys, controlled),\n    ),', to: '    True,' },
  { name: 'fact-rotation-receipts', premise: 'the rotation is receipted by the witnesses', file: SPLIT, from: '      list.length(verified_indices(f.witnesses, f.event_bytes, f.wit_receipts)) >= f.toad', to: '      list.length(verified_indices(f.witnesses, f.event_bytes, f.wit_receipts)) >= 0' },
  { name: 'fact-reveal', premise: 'the rotation reveals the committed next keys', file: SPLIT, from: '    evaluate(\n      f.spent_next_threshold,', to: '    True || evaluate(\n      f.spent_next_threshold,' },
  { name: 'change-later-sequence-number', premise: "l.sn < sn'", file: SPLIT, from: 'new.native_sn > spent.native_sn', to: 'new.native_sn >= spent.native_sn' },
];

// Controls on the harness itself.
const survivorControl = { name: 'comment-only-edit', file: REGISTER, from: 'fn validate_freeze(', to: '// an edit that changes no behaviour\nfn validate_freeze(' };

const modules = ['checkpoint_register_freeze_tests', 'checkpoint_register_freeze_corpus_tests', 'advance_split_tests'];

// Each compiler run over the freeze modules takes minutes (the corpus alone is
// 150 transactions with signature checks), so the runs go in parallel, each in
// a working copy of its own: the controls and every mutant are independent.
const WORKERS = Math.max(1, Number(process.env.FREEZE_MUTANT_WORKERS ?? Math.min(4, availableParallelism())));

// With a terminal the compiler names the tests that fail, so a failed test (a
// name) is told from a copy that does not compile (no name) by the run itself;
// without one `script` is absent and a separate compile-only run tells them apart.
const haveScript = spawnSync('script', ['--version'], { encoding: 'utf8' }).status === 0;

const aiken = (cwd, filter) =>
  new Promise((done) => {
    const [command, args] = haveScript
      ? ['script', ['-qec', `aiken check -m '${filter}'`, '/dev/null']]
      : ['aiken', ['check', '-m', filter]];
    const child = spawn(command, args, { cwd });
    let out = '';
    child.stdout.on('data', (chunk) => { out += chunk; });
    child.on('close', (status) => {
      const text = out.replace(/\x1b\[[0-9;]*[A-Za-z]/g, '');
      done({ status, failing: [...text.matchAll(/FAIL \[[^\]]*\] (\S+)/g)].map((m) => m[1]) });
    });
  });

const compiles = async (cwd) => (await aiken(cwd, 'checkpoint_register_freeze_tests.{no_such_test_selects_nothing}')).status === 0;

// The first module whose run fails ends the verdict; a failing run that names no
// test is a copy that does not compile, never a kill.
const freezeTests = async (cwd) => {
  for (const m of modules) {
    const run = await aiken(cwd, `${m}.{..}`);
    if (run.status === 0) continue;
    const built = haveScript ? run.failing.length > 0 : await compiles(cwd);
    return { ok: false, compiles: built };
  }
  return { ok: true, compiles: true };
};

// Working copies, one per worker: the dependencies compile in each, and each
// edit is undone before the next. They are removed at the end, whatever happens.
const dirs = Array.from({ length: Math.max(1, WORKERS) }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'freeze-mutant-'));
  cpSync(onchain, dir, { recursive: true });
  return dir;
});
process.on('exit', () => dirs.forEach((dir) => rmSync(dir, { recursive: true, force: true })));

const occurrencesIn = (dir, edit) => readFileSync(join(dir, edit.file), 'utf8').split(edit.from).length - 1;

const withEdit = async (dir, edit, body) => {
  if (!edit) return body();
  const path = join(dir, edit.file);
  const text = readFileSync(path, 'utf8');
  const occurrences = text.split(edit.from).length - 1;
  if (occurrences !== 1) throw new Error(`${edit.name}: the edit's text occurs ${occurrences} times in ${edit.file}, expected exactly once`);
  const mutated = text.replace(edit.from, () => edit.to);
  if (mutated === text) throw new Error(`${edit.name}: the edit changed nothing`);
  writeFileSync(path, mutated);
  try {
    return await body();
  } finally {
    writeFileSync(path, text);
  }
};

// Every edit must apply exactly once before any compiler runs.
for (const edit of [survivorControl, ...mutants]) {
  const occurrences = occurrencesIn(dirs[0], edit);
  if (occurrences !== 1) throw new Error(`${edit.name}: the edit's text occurs ${occurrences} times in ${edit.file}, expected exactly once`);
}

// The tasks: the two controls, then every mutant.
const tasks = [
  { kind: 'control-unmutated', name: 'unmutated' },
  { kind: 'control-comment', name: survivorControl.name, edit: survivorControl },
  ...mutants.map((mutant) => ({ kind: 'mutant', name: mutant.name, edit: mutant })),
];
const results = new Array(tasks.length);
let next = 0;
await Promise.all(
  dirs.map(async (dir) => {
    for (;;) {
      const index = next++;
      if (index >= tasks.length) return;
      const task = tasks[index];
      results[index] = await withEdit(dir, task.edit, () => freezeTests(dir));
    }
  }),
);

const failures = [];
const rows = [];

// Control 1: the unmutated copy compiles and the freeze tests pass.
if (!results[0].compiles) throw new Error('control: the unmutated copy does not compile');
if (!results[0].ok) throw new Error('control: the freeze tests fail on the unmutated copy');
rows.push(['unmutated', 'passes']);

// Control 2: an edit that changes no behaviour survives.
if (!results[1].compiles) throw new Error('control: the comment-only copy does not compile');
if (!results[1].ok) throw new Error('control: a comment-only edit made a freeze test fail; the harness cannot tell a kill from a break');
rows.push([survivorControl.name, 'survives, as it must']);

mutants.forEach((mutant, i) => {
  const run = results[2 + i];
  const verdict = !run.compiles ? 'DOES NOT COMPILE' : run.ok ? 'SURVIVED' : 'killed';
  rows.push([mutant.name, `${verdict}  (${mutant.premise})`]);
  if (verdict !== 'killed') failures.push(`${mutant.name}: ${verdict}`);
});

const width = Math.max(...rows.map(([n]) => n.length));
for (const [name, verdict] of rows) console.log(`${name.padEnd(width)}  ${verdict}`);
if (failures.length > 0) {
  console.error(`\n${failures.length} of ${mutants.length} mutants were not killed:\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log(`\nall ${mutants.length} mutants killed; controls behave (the unmutated copy passes, a comment-only edit survives)`);
