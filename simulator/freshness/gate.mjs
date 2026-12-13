#!/usr/bin/env node
/*
 * gate.mjs — the one command that runs every check of the freshness simulator, each with a receipt: its command, the head,
 * the worktree state before and after, the exit status and the duration.
 *
 *   nix shell --no-write-lock-file ./lean#lean --command node simulator/freshness/gate.mjs [--receipts <dir>] [--selftest]
 *
 * Without --selftest: syntax, build check, corpus replay against the Lean, scenario gate, page smoke. With it, each gate's
 * own self-test as well (every control red for its intended reason, every mutant of the core, the cold copy of the Lean tree).
 */
import { spawnSync, execFileSync } from 'node:child_process';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url)), ROOT = join(HERE, '..', '..');
const arg = f => { const i = process.argv.indexOf(f); return i >= 0 ? process.argv[i + 1] : null; };
const receipts = arg('--receipts');
const git = (...a) => execFileSync('git', a, { cwd: ROOT, encoding: 'utf8' }).trim();
const gates = [
  ['syntax', ['--check', join(HERE, 'core.mjs')]],
  ['build', [join(HERE, 'build.mjs'), '--check']],
  ['trace-gate', [join(HERE, 'trace-gate.mjs')]],
  ['scenario-gate', [join(HERE, 'scenario-gate.mjs')]],
  ['page-gate', [join(HERE, 'page-gate.mjs')]],
  ['repair-controls', [join(HERE, 'repair-controls.mjs')]],
  ['repair-controls-8', [join(HERE, 'repair-controls-8.mjs')]],
  ['repair-controls-9', [join(HERE, 'repair-controls-9.mjs')]],
  ['repair-controls-10', [join(HERE, 'repair-controls-10.mjs')]],
  ['repair-controls-11', [join(HERE, 'repair-controls-11.mjs')]],
  ...(process.argv.includes('--selftest') ? [['trace-gate-selftest', [join(HERE, 'trace-gate.mjs'), '--selftest']], ['scenario-gate-selftest', [join(HERE, 'scenario-gate.mjs'), '--selftest']],
    ['page-gate-selftest', [join(HERE, 'page-gate.mjs'), '--selftest']],
    ['repair-controls-before-the-repair', [join(HERE, 'repair-controls.mjs'), '--before', '61b3a842']],
    ['repair-controls-8-before-the-repair', [join(HERE, 'repair-controls-8.mjs'), '--before', '09e4c8ba']],
    ['repair-controls-9-before-the-repair', [join(HERE, 'repair-controls-9.mjs'), '--before', '38e01476']],
    ['repair-controls-10-before-the-repair', [join(HERE, 'repair-controls-10.mjs'), '--before', '7907bdf3']],
    ['repair-controls-11-before-the-repair', [join(HERE, 'repair-controls-11.mjs'), '--before', '2c93d53b']]] : []),
];
if (receipts) mkdirSync(receipts, { recursive: true });
let red = 0;
for (const [name, args] of gates) {
  const before = git('status', '--porcelain'), t0 = Date.now();
  const r = spawnSync('node', args, { cwd: ROOT, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  const ms = Date.now() - t0, after = git('status', '--porcelain');
  const tail = (r.stdout + r.stderr).trim().split('\n').slice(-3).join(' | ');
  console.log(`${r.status === 0 ? 'GREEN' : 'RED  '} ${name} (${(ms / 1000).toFixed(1)} s): ${tail}`);
  if (r.status !== 0) { red++; console.log((r.stdout + r.stderr).split('\n').slice(-25).join('\n')); }
  if (receipts) writeFileSync(join(receipts, name + '.json'), JSON.stringify({ gate: name, command: 'node ' + args.map(a => a.replace(ROOT + '/', '')).join(' '), head: git('rev-parse', 'HEAD'), worktreeBefore: before.split('\n').filter(Boolean),
    worktreeAfter: after.split('\n').filter(Boolean), exit: r.status, ms, output: (r.stdout + r.stderr).split('\n').slice(-40) }, null, 1) + '\n');
}
if (red) { console.error(`RED: ${red} of ${gates.length} gates`); process.exit(1); }
console.log(`GREEN: ${gates.length} gates`);
