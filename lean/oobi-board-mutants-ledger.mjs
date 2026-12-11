#!/usr/bin/env node
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { MUTANTS } from './oobi-board-mutants.mjs';

const LEAN = dirname(fileURLToPath(import.meta.url));
const hash = file => createHash('sha256').update(readFileSync(join(LEAN, file))).digest('hex');
const checking = process.argv.includes('--check');
if (checking) {
  const text = readFileSync(join(LEAN, 'OOBI-BOARD-MUTANTS.md'), 'utf8');
  const problems = [];
  for (const [id, , , , , owner] of MUTANTS) {
    const row = text.split('\n').find(l => l.startsWith('| ' + id + ' |'));
    if (!row) { problems.push(id + ': no row'); continue; }
    if (!row.includes('`' + owner + '`')) problems.push(id + ': owner differs');
    if (!/\| killed \|$/.test(row)) problems.push(id + ': not killed');
  }
  const rowCount = text.split('\n').filter(l => /^\| OB-/.test(l)).length;
  if (rowCount !== MUTANTS.length) problems.push('the ledger has ' + rowCount + ' rows for ' + MUTANTS.length + ' mutants');
  if (problems.length) { console.error(problems.join('\n')); process.exit(1); }
  console.log('ledger rows match the runner: ' + MUTANTS.length + ' killed');
  process.exit(0);
}
const rows = new Map();
for (const log of process.argv.slice(2).filter(a => !a.startsWith('--'))) {
  const line = readFileSync(log, 'utf8').split('\n').find(l => l.startsWith('RESULT '));
  if (!line) throw new Error('no RESULT line in ' + log);
  for (const r of JSON.parse(line.slice(7))) rows.set(r.id, r);
}
const cell = list => list.length ? list.map(x => '`' + x + '`').join(', ') : 'none';
const body = MUTANTS.map(([id, what, , , , owner]) => {
  const r = rows.get(id);
  if (!r) return `| ${id} | ${what} | \`${owner}\` | pending | pending | pending |`;
  const failing = r.failing ?? [];
  const goals = failing.filter(x => /^OobiBoardGoals:theorem /.test(x)).map(x => x.replace('OobiBoardGoals:theorem ', ''));
  const others = failing.filter(x => !/^OobiBoardGoals:theorem /.test(x));
  const killed = r.verdict === 'KILLED' && failing.length > 0;
  return `| ${id} | ${what} | \`${owner}\` | ${cell(goals)} | ${cell(others)} | ${killed ? 'killed' : r.verdict} |`;
});
const killed = [...rows.values()].filter(r => r.verdict === 'KILLED' && (r.failing ?? []).length > 0).length;
const status = rows.size === 0
  ? 'No run yet: every row is pending.'
  : `Ended by: the finite list of ${MUTANTS.length} edits was exhausted. Killed: ${killed} of the ${rows.size} edits run.`;
writeFileSync(join(LEAN, 'OOBI-BOARD-MUTANTS.md'), `# OOBI board mutant ledger

One single-edit mutant per guard of \`lean/CardanoKeri/OobiBoard.lean\` and per range check and
step of the date of \`lean/CardanoKeri/OobiBoardDate.lean\`. The run is
\`node lean/oobi-board-mutants.mjs\` (inside \`nix shell .#lean nixpkgs#nodejs\`) and this page is
\`node lean/oobi-board-mutants-ledger.mjs <run logs>\`. The runner applies one edit at a time,
builds the model and the support modules, elaborates \`OobiBoardGoals.lean\` and names each failing
declaration qualified by its file; the unedited tree is the control.

- A mutant is **killed** when at least one declaration fails to build, named by file and
  declaration. An edit that does not apply once, or a model that does not build, is not counted.
- The column "owner" is the theorem the mutant is expected to redden; "guarantee that fails" is
  what the run observed in \`OobiBoardGoals.lean\`; "other declaration" is a failing declaration of
  another module.
- ${status}
- Runner SHA-256: \`${hash('oobi-board-mutants.mjs')}\`
- Goals SHA-256 at this page: \`${hash('CardanoKeri/OobiBoardGoals.lean')}\`
- Re-runs: OB-26, OB-27, OB-43, OB-44 and OB-D16 were run again after the runner's own variant writer was repaired (it cut a statement at a \`:=\` inside it and the variant did not build); the first run of each is not counted.
- Limits: a finite list of single edits; mutants of the proof lemmas, of the JSON driver and of
  the simulator are outside it (the simulator has its own controls in
  \`simulator/oobi-board-*-gate.mjs --selftest\`). Equivalent mutants are possible.

| id | edit | owner | guarantee that fails | other declaration | result |
|---|---|---|---|---|---|
${body.join('\n')}
`);
console.log(MUTANTS.length, killed);
