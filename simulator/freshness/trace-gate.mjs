#!/usr/bin/env node
/*
 * trace-gate.mjs — reproducibility and conformance of the Lean trace corpus.
 *
 * Fresh on every run it:
 *   1. builds the modules the committed driver imports and runs the driver in the repository's Lean environment;
 *   2. requires valid JSON of the expected schema with nonempty stories, traces and grid;
 *   3. compares the fresh output with the committed corpus.json by sha256 and by structure;
 *   4. replays EVERY cell — applied and refused — through the core: a refusal the core accepts, an acceptance it
 *      refuses, or a different post-state is RED (refusal parity with the Lean is a gate, not a reading);
 *   5. requires every Lean story to be covered by a story file, step for step, and every named refusal of the
 *      machine to be met by some cell;
 *   6. checks every theorem row on every applied step and every visited state (when the theorems slice is present).
 *
 *   node trace-gate.mjs [--write] [--selftest]
 *   --write      regenerate corpus.json from the driver
 *   --selftest   negative controls: each reds for its intended reason, then production GREEN
 */
import { readFileSync, writeFileSync, existsSync, mkdtempSync, rmSync, cpSync, readdirSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import * as core from './core.mjs';
import { runDriver, LEAN_DIR, DRIVER } from './lean-run.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const CORPUS = join(HERE, 'corpus.json');
const sha256 = b => createHash('sha256').update(b).digest('hex');
const SCHEMA = 'cardano-keri.freshness-trace';

export function checkCorpus(M, corpus, { properties } = {}) {
  const r = M.checkCorpus(corpus);
  if (properties) r.problems.push(...properties(M, corpus, r.stepsOf));
  return r;
}

async function freshCorpus(opts) { return runDriver(opts); }

async function main() {
  const selftest = process.argv.includes('--selftest');
  if (selftest) return (await import('./selftest.mjs')).traceSelftest({ checkCorpus, freshCorpus, CORPUS, sha256 });
  const fresh = await freshCorpus();
  if (process.argv.includes('--write')) { writeFileSync(CORPUS, fresh); console.log(`corpus.json written: ${fresh.length} bytes, sha256 ${sha256(fresh)}`); }
  const text = existsSync(CORPUS) ? readFileSync(CORPUS, 'utf8') : '';
  const problems = [];
  let corpus;
  try { corpus = JSON.parse(fresh); } catch (e) { console.error('RED: the driver output is not JSON: ' + e.message); process.exit(1); }
  if (sha256(fresh) !== sha256(text)) problems.push(`the committed corpus.json (sha256 ${sha256(text).slice(0, 12)}…) differs from the driver's fresh output (sha256 ${sha256(fresh).slice(0, 12)}…): regenerate with --write`);
  const r = checkCorpus(core, corpus);
  problems.push(...r.problems);
  console.log(`corpus sha256 ${sha256(fresh)}\n  Lean stories ${corpus.leanStories.length}, story files ${corpus.stories.length}, traces ${corpus.traces.length}, grid bases ${corpus.grid.bases.length}, grid cells ${corpus.grid.cells.length}\n  cells replayed ${r.cells} (accepted ${r.applied}, refused ${r.refused}); refusal names met ${r.seenRefusals.size} of ${core.LEAN_REFUSALS.length}`);
  if (problems.length) { console.error('RED:\n  ' + problems.slice(0, 25).join('\n  ') + (problems.length > 25 ? `\n  … ${problems.length - 25} more` : '')); process.exit(1); }
  console.log('GREEN: every cell of the Lean corpus replays in the core with the same verdict, refusal name and post-state');
}
if (import.meta.url === `file://${process.argv[1]}`) main();
