#!/usr/bin/env node
// One mutation control per thing the rule of refutation asks and does not ask.
//
//   nix shell github:NixOS/nixpkgs/<pin>#aiken github:NixOS/nixpkgs/<pin>#nodejs \
//     --command node scripts/check-refutation-mutants.mjs
//
// While a claim is open every accepted rotation refutes it, whatever its number
// and whatever its event; the refuted stake is split at each of them; a settled
// suspension is lifted only by the rotation it was settled on, keeping the bond
// option. A copy of `onchain/` has exactly one of those checks added, removed or
// weakened. Each mutant names the tests that must kill it: it is KILLED when the
// copy compiles and every named test fails, and SURVIVES when any of them passes.
// A copy that does not compile proves nothing and is an error.
//
// The harness is itself controlled: on the unmutated copy every named test must
// exist once and pass, an edit that changes no behaviour (a comment) must
// survive, and every edit must change exactly one place in the source.
//
// The compiler is run without a terminal, where it reports the tests as JSON; a
// copy that does not compile reports none. The runs go in parallel working
// copies (at most four, fewer on a machine with fewer cores;
// REFUTATION_MUTANT_WORKERS overrides).
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { availableParallelism, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const onchain = join(root, 'onchain');

const REGISTER = 'validators/checkpoint_register.ak';
const DATUM = 'lib/cardano_keri/checkpoint/datum.ak';
const CHANGE = 'lib/cardano_keri/checkpoint/attest.ak';

// The tests of the checkpoint validator and of the change policy that name a killer.
const spend = (name) => ({ module: 'checkpoint_register_suspension_tests', name });
const change = (name) => ({ module: 'advance_split_tests', name });

// A refutation's test at each of the three places a rotation can take against the claimed number.
const places = ['', '_below_the_claimed_number', '_above_the_claimed_number'];
const atEachPlace = (what) => places.map((place) => spend(`a_refutation${place}_${what}`));
const paysAt = (place) => spend(`a_refutation${place}_pays_the_refuter_and_donates_the_treasury_amount`);
const [AT, BELOW, ABOVE] = places;

// The rule of the number, as it stands in the source.
const NUMBER = '      RotationRecorded(rotation) -> new_sn == rotation.sn && bond == Keep\n      _ -> True\n';
// The same rule with a number asked under a claim as well.
const underClaim = (relation) => `      ClaimRecorded(claim) -> new_sn ${relation} claim.sn\n${NUMBER}`;
// The rule with the suspension's arm asking only `asked`.
const suspensionAsks = (asked) => `      RotationRecorded(rotation) -> ${asked}\n      _ -> True\n`;

// The stake split asks the donation and the count of redeemers together.
const SPLIT = `        tx.treasury_donation == Some(treasury_amount) && list.length(
          tx.redeemers,
        ) == 3
`;

const mutants = [
  { name: 'claim-number-asked-equal', premise: 'a rotation below or above the claimed number refutes the claim', file: REGISTER, from: NUMBER, to: underClaim('=='), killedBy: [paysAt(BELOW), paysAt(ABOVE)] },
  { name: 'claim-number-asked-lower', premise: 'a rotation at or above the claimed number refutes the claim', file: REGISTER, from: NUMBER, to: underClaim('<'), killedBy: [paysAt(AT), paysAt(ABOVE)] },
  { name: 'claim-number-asked-at-most', premise: 'a rotation above the claimed number refutes the claim', file: REGISTER, from: NUMBER, to: underClaim('<='), killedBy: [paysAt(ABOVE)] },
  { name: 'suspension-number-not-asked', premise: 'a suspension is lifted at the settled number only', file: REGISTER, from: NUMBER, to: suspensionAsks('bond == Keep'), killedBy: [spend('a_lift_refuses_a_rotation_below_the_settled_number'), spend('a_lift_refuses_a_rotation_above_the_settled_number')] },
  { name: 'lift-keep-not-asked', premise: 'a lift keeps the bond option', file: REGISTER, from: NUMBER, to: suspensionAsks('new_sn == rotation.sn'), killedBy: [spend('a_lift_refuses_a_signed_deposit')] },
  { name: 'claim-digest-asked', premise: 'another event at the claimed number refutes the claim', file: DATUM, from: '    if form == 0 {\n      (live_data, -1, "")\n', to: '    if form == 0 {\n      let claim =\n        builtin.tail_list(builtin.snd_pair(builtin.un_constr_data(record_data)))\n      (\n        live_data,\n        builtin.un_i_data(builtin.head_list(claim)),\n        builtin.un_b_data(builtin.head_list(builtin.tail_list(claim))),\n      )\n', killedBy: [change('claimed_advance_with_another_event_at_the_claimed_number_accepts'), change('a_claimed_checkpoint_takes_another_event_at_the_claimed_number')] },
  { name: 'suspension-digest-not-asked', premise: 'a suspension is lifted by the settled event only', file: CHANGE, from: '    new_sn != at_sn || blake2b_256(evidence.event_bytes) == recorded,\n', to: '', killedBy: [change('suspended_advance_with_another_event_at_the_recorded_number_is_refused'), change('a_suspended_checkpoint_refuses_another_event_at_the_settled_number')] },
  { name: 'donation-not-asked', premise: 'a refuted stake donates the treasury amount', file: REGISTER, from: SPLIT, to: '        list.length(tx.redeemers) == 3\n', killedBy: [...atEachPlace('refuses_no_donation'), ...atEachPlace('refuses_a_donation_one_lovelace_short'), ...atEachPlace('refuses_a_donation_one_lovelace_over')] },
  { name: 'redeemer-count-not-asked', premise: 'no other spend counts the refuter\'s payment', file: REGISTER, from: SPLIT, to: '        tx.treasury_donation == Some(treasury_amount)\n', killedBy: atEachPlace('refuses_a_fourth_script_in_its_transaction') },
];

// Control on the harness itself.
const survivorControl = { name: 'comment-only-edit', file: REGISTER, from: 'fn validate_advance(', to: '// an edit that changes no behaviour\nfn validate_advance(' };

const key = ({ module, name }) => `${module}.{${name}}`;
const allKillers = [...new Set(mutants.flatMap((m) => m.killedBy.map(key)))];

const WORKERS = Math.max(1, Number(process.env.REFUTATION_MUTANT_WORKERS ?? Math.min(4, availableParallelism())));

// Run the tests named, and give the statuses each one had. `null`: the copy does not compile.
const aiken = (cwd, filters) =>
  new Promise((done, failed) => {
    const child = spawn('aiken', ['check', ...filters.flatMap((f) => ['-m', f])], { cwd, stdio: ['ignore', 'pipe', 'ignore'] });
    let out = '';
    child.stdout.on('data', (chunk) => { out += chunk; });
    child.on('error', failed);
    child.on('close', () => {
      let report;
      try {
        report = JSON.parse(out);
      } catch {
        done(null);
        return;
      }
      const statuses = new Map();
      for (const module of report.modules) {
        for (const test of module.tests) {
          const k = key({ module: module.name, name: test.title });
          statuses.set(k, [...(statuses.get(k) ?? []), test.status]);
        }
      }
      done(statuses);
    });
  });

// Working copies, one per worker: the dependencies compile in each, and each
// edit is undone before the next. They are removed at the end, whatever happens.
const dirs = Array.from({ length: WORKERS }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'refutation-mutant-'));
  cpSync(onchain, dir, { recursive: true });
  return dir;
});
process.on('exit', () => dirs.forEach((dir) => rmSync(dir, { recursive: true, force: true })));

// Every edit must apply exactly once before any compiler runs.
for (const edit of [survivorControl, ...mutants]) {
  const occurrences = readFileSync(join(dirs[0], edit.file), 'utf8').split(edit.from).length - 1;
  if (occurrences !== 1) throw new Error(`${edit.name}: the edit's text occurs ${occurrences} times in ${edit.file}, expected exactly once`);
}

const withEdit = async (dir, edit, body) => {
  if (!edit) return body();
  const path = join(dir, edit.file);
  const text = readFileSync(path, 'utf8');
  const mutated = text.replace(edit.from, () => edit.to);
  if (mutated === text) throw new Error(`${edit.name}: the edit changed nothing`);
  writeFileSync(path, mutated);
  try {
    return await body();
  } finally {
    writeFileSync(path, text);
  }
};

// The tasks: the two controls, then every mutant over the tests it names.
const tasks = [
  { filters: allKillers },
  { edit: survivorControl, filters: allKillers },
  ...mutants.map((mutant) => ({ edit: mutant, filters: mutant.killedBy.map(key) })),
];
const results = new Array(tasks.length);
let next = 0;
await Promise.all(
  dirs.map(async (dir) => {
    for (;;) {
      const index = next++;
      if (index >= tasks.length) return;
      const task = tasks[index];
      results[index] = await withEdit(dir, task.edit, () => aiken(dir, task.filters));
    }
  }),
);

// A name that selects no test, or more than one, judges nothing.
const statusOf = (statuses, filter, run) => {
  const found = statuses.get(filter) ?? [];
  if (found.length !== 1) throw new Error(`${run}: ${filter} selected ${found.length} tests, expected exactly one`);
  return found[0];
};
const passing = (statuses, filters, run) => filters.filter((f) => statusOf(statuses, f, run) === 'pass');

for (const [i, run] of [[0, 'the unmutated copy'], [1, 'the comment-only copy']]) {
  if (results[i] === null) throw new Error(`control: ${run} does not compile`);
  const failing = allKillers.filter((f) => statusOf(results[i], f, run) !== 'pass');
  if (failing.length > 0) throw new Error(`control: ${run} fails ${failing.join(', ')}`);
}

const failures = [];
const rows = [['unmutated', `passes ${allKillers.length} tests`], [survivorControl.name, 'survives, as it must']];
mutants.forEach((mutant, i) => {
  const statuses = results[2 + i];
  const filters = mutant.killedBy.map(key);
  let verdict = 'DOES NOT COMPILE';
  if (statuses !== null) {
    const survived = passing(statuses, filters, mutant.name);
    verdict = survived.length === 0
      ? `killed  by ${filters.length} test(s), first: ${mutant.killedBy[0].name}`
      : `SURVIVED  passing: ${survived.join(', ')}`;
  }
  rows.push([mutant.name, `${verdict}  (${mutant.premise})`]);
  if (!verdict.startsWith('killed')) failures.push(`${mutant.name}: ${verdict}`);
});

const width = Math.max(...rows.map(([n]) => n.length));
for (const [name, verdict] of rows) console.log(`${name.padEnd(width)}  ${verdict}`);
if (failures.length > 0) {
  console.error(`\n${failures.length} of ${mutants.length} mutants were not killed:\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log(`\nall ${mutants.length} mutants killed; controls behave (the unmutated copy passes, a comment-only edit survives)`);
