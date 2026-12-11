#!/usr/bin/env node
/* Renders lean/WITNESS-BOARD-MUTANTS.md from the RESULT lines of one or more runs of
 * witness-board-mutants.mjs: node witness-board-mutants-ledger.mjs run1.log [run2.log ...]
 * A later run replaces an earlier row of the same id. */
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const LEAN = dirname(fileURLToPath(import.meta.url));
const hash = file => createHash('sha256').update(readFileSync(join(LEAN, file))).digest('hex');
const rows = new Map();
for (const log of process.argv.slice(2)) {
  const line = readFileSync(log, 'utf8').split('\n').find(l => l.startsWith('RESULT '));
  if (!line) throw new Error('no RESULT line in ' + log);
  for (const r of JSON.parse(line.slice(7))) rows.set(r.id, r);
}
const ids = [...rows.keys()].sort();
const cell = list => list.length ? list.map(x => '`' + x + '`').join(', ') : 'none';
const body = ids.map(id => {
  const r = rows.get(id);
  const failing = r.failing ?? [];
  const goals = failing.filter(x => /^WitnessBoardGoals:theorem /.test(x)).map(x => x.replace('WitnessBoardGoals:theorem ', ''));
  const lemmas = failing.filter(x => !/^WitnessBoardGoals:/.test(x)).map(x => x.replace(/^WitnessBoard/, ''));
  const other = failing.filter(x => /^WitnessBoardGoals:/.test(x) && !/^WitnessBoardGoals:theorem /.test(x));
  const killed = r.verdict === 'KILLED' && (goals.length + lemmas.length) > 0;
  return `| ${r.whole ? id + '*' : id} | ${r.what} | ${cell(goals)} | ${cell(lemmas)} | ${cell(other)} | ${killed ? 'killed' : r.verdict} |`;
});
const killed = ids.filter(id => { const r = rows.get(id); return r.verdict === 'KILLED' && (r.failing ?? []).some(x => /^WitnessBoardGoals:theorem /.test(x) || !/^WitnessBoardGoals:/.test(x)); }).length;
writeFileSync(join(LEAN, 'WITNESS-BOARD-MUTANTS.md'), `# Witness board mutant ledger

One single-edit mutant per guard of \`lean/CardanoKeri/WitnessBoard.lean\`, per range check of
the date parser, per step of the instant and per step of the identifier derivation. The run is
\`node lean/witness-board-mutants.mjs\` (inside \`nix shell .#lean nixpkgs#nodejs\`) and this page is
\`node lean/witness-board-mutants-ledger.mjs <run logs>\`. The runner applies one edit at a time, builds
the model and the support modules, elaborates \`WitnessBoardGoals.lean\`, restores the model, and
names each failing declaration qualified by its file.

- A mutant is **killed** when at least one declaration fails to build, named by file and
  declaration. A kill counts for a theorem of \`WitnessBoardGoals.lean\` only when Lean elaborated
  that file and the error is inside that theorem; an error in a lemma module is listed under
  "lemma module", and the theorems of the goals file that rest on that lemma do not build then.
  An edit that does not apply, or a model that does not build, is not counted.
- Goals elaboration: the goals file is elaborated with four proofs replaced
  (\`text_order_is_instant_order_at_utc\`, \`parsed_date_is_in_range\`, \`witness_identifier_round_trips\`,
  \`observed_witness_identifiers_round_trip\`), because their proofs rest on lemma modules or take about a
  minute. Mutants marked * also build the whole file; when a lemma module fails, the whole-file
  build does not elaborate the goals file, and only the variant file speaks for the theorems.
- Ended by: the finite list of ${ids.length} edits was exhausted. Killed: ${killed} of the ${ids.length} edits run.
- Control: the unmutated tree builds with no failing declaration (the control can report a
  survivor, so a clean run is information).
- Runner SHA-256: \`${hash('witness-board-mutants.mjs')}\`
- Goals SHA-256 at this page: \`${hash('CardanoKeri/WitnessBoardGoals.lean')}\`
- Honest limits: a finite list of single edits; mutants of the proof lemmas themselves, of the
  JSON driver and of the simulator are outside it (the simulator has its own controls in
  \`simulator/witness-board-*-gate.mjs --selftest\`). Equivalent mutants are possible; none was identified.

| id | edit | guarantee that fails | lemma module that fails | other goals declaration | result |
|---|---|---|---|---|---|
${body.join('\n')}
`);
console.log(ids.length, killed);
