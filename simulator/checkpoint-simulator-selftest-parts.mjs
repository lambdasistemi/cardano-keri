#!/usr/bin/env node
/*
 * The checkpoint scenario gate's self-test, cut into parts run side by side.
 * Each part runs its share of the roster and writes down what it ran; the whole
 * is green only when every part is green and together they ran the roster, each
 * entry once. A green run removes the receipts; a red one keeps them and says where.
 *
 *   node simulator/checkpoint-simulator-selftest-parts.mjs
 */
import { spawn } from 'node:child_process';
import { readFileSync, existsSync, mkdtempSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { roster, wholeProblems } from './checkpoint-simulator-selftest-roster.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const GATE = join(HERE, 'checkpoint-simulator-scenario-gate.mjs');
const PARTS = 6;
const dir = mkdtempSync(join(tmpdir(), 'ck-selftest-parts-'));

const run = k => new Promise(resolve => {
  const receipt = join(dir, `part-${k}.json`);
  const child = spawn(process.execPath, [GATE, '--selftest', '--part', `${k}/${PARTS}`, '--receipt', receipt]);
  let output = '';
  child.stdout.on('data', chunk => { output += chunk; });
  child.stderr.on('data', chunk => { output += chunk; });
  child.on('close', status => resolve({ k, status, output, receipt }));
});

const results = await Promise.all(Array.from({ length: PARTS }, (_, i) => run(i + 1)));
const problems = [], receipts = [];
for (const { k, status, output, receipt } of results) {
  console.log(`--- part ${k}/${PARTS}: exit ${status}\n${output.trimEnd()}`);
  if (status !== 0) problems.push(`part ${k}/${PARTS} failed with exit ${status}`);
  if (existsSync(receipt)) receipts.push(JSON.parse(readFileSync(receipt, 'utf8')));
}
const names = roster().all;
problems.push(...wholeProblems(names, receipts, PARTS));
// the control of the line above: without any one part the whole must be red
if (!receipts.every((_, i) => wholeProblems(names, receipts.filter((_, j) => j !== i), PARTS).length))
  problems.push('control: a missing part was not noticed');
if (problems.length) { console.error(`SELFTEST RED: ${problems.join('\n')}\nReceipts: ${dir}`); process.exit(1); }
rmSync(dir, { recursive: true, force: true });
console.log(`selftest GREEN in ${PARTS} parts: ${names.length} controls of the roster, each run once`);
