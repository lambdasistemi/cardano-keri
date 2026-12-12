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

const applyDiff = (s, diff) => ({ ...s, ...diff });
// replay one cell from `s` with the machine under test; returns {problem?, next}
function replayCell(M, s, cell, where) {
  const r = M.step(s, cell.action);
  const res = cell.result;
  if (res.err !== undefined) {
    if (r.ok) return { problem: `${where}: the Lean refused ${res.err}; the core accepted`, next: s };
    if (r.reason !== res.err) return { problem: `${where}: the Lean refused ${res.err}; the core refused ${r.reason}`, next: s };
    return { next: s, refused: res.err };
  }
  if (!r.ok) return { problem: `${where}: the Lean accepted; the core refused ${r.reason}`, next: s };
  const want = applyDiff(s, res.ok);
  if (!M.eq(want, r.state)) {
    const keys = [...new Set([...Object.keys(want), ...Object.keys(r.state)])].filter(k => !M.eq(want[k], r.state[k]));
    return { problem: `${where}: post-state differs in ${keys.join(', ')}`, next: s };
  }
  return { next: r.state, applied: true };
}

export function checkCorpus(M, corpus, { properties } = {}) {
  const problems = [], seenRefusals = new Set();
  let cells = 0, applied = 0, refused = 0;
  const count = r => { cells++; if (r.applied) applied++; if (r.refused) { refused++; seenRefusals.add(r.refused); } };
  const stepsOf = [];
  if (corpus.schema !== SCHEMA) problems.push('schema: ' + corpus.schema);
  for (const k of ['leanStories', 'stories', 'traces']) if (!Array.isArray(corpus[k]) || !corpus[k].length) problems.push(`corpus has no ${k}`);
  if (!corpus.grid || !corpus.grid.cells || !corpus.grid.cells.length) problems.push('corpus has no grid');
  if (problems.length) return { problems, cells, applied, refused, seenRefusals };
  const story = (st, label) => {
    const reg = M.register(st.registration);
    if (reg.ok !== !!st.registered) problems.push(`${label}: registration ${reg.ok ? 'admitted' : 'refused'} by the core, ${st.registered ? 'admitted' : 'refused'} by the Lean`);
    if (!reg.ok) return;
    if (!M.eq(reg.state, st.initial)) problems.push(`${label}: initial state differs`);
    let cur = reg.state; const states = [cur];
    st.trunk.forEach((c, i) => { const r = replayCell(M, cur, c, `${label} trunk ${i}`); if (r.problem) problems.push(r.problem); else count(r); cur = r.next; states.push(cur); stepsOf.push({ label: `${label} trunk ${i}`, before: states[i], cell: c, after: cur }); });
    return states;
  };
  for (const st of corpus.leanStories) {
    const states = story(st, 'lean story ' + st.name);
    if (!states) continue;
    const end = states[states.length - 1];
    st.forks.forEach((f, i) => {
      const r = replayCell(M, end, f.cell, `lean story ${st.name} fork ${i}`);
      if (r.problem) problems.push(r.problem); else count(r);
      if (f.cell.result.err !== f.expect) problems.push(`lean story ${st.name} fork ${i}: the Lean's own expectation ${f.expect} does not match its refusal ${JSON.stringify(f.cell.result)}`);
      stepsOf.push({ label: `lean story ${st.name} fork ${i}`, before: end, cell: f.cell, after: r.next });
    });
  }
  for (const st of corpus.stories) {
    const states = story(st, 'story ' + st.story);
    if (!states) continue;
    for (const f of st.forks) {
      let cur = states[f.after];
      f.cells.forEach((c, i) => { const r = replayCell(M, cur, c, `story ${st.story} fork ${f.id} step ${i}`); if (r.problem) problems.push(r.problem); else count(r); stepsOf.push({ label: `story ${st.story} fork ${f.id} ${i}`, before: cur, cell: c, after: r.next }); cur = r.next; });
    }
  }
  corpus.traces.forEach((t, ti) => {
    const reg = M.register(t.registration);
    if (!reg.ok || !M.eq(reg.state, t.initial)) { problems.push(`trace ${ti}: initial state differs`); return; }
    let cur = reg.state;
    t.cells.forEach((c, i) => { const r = replayCell(M, cur, c, `trace ${ti} (${t.story}, seed ${t.seed}) step ${i}`); if (r.problem) problems.push(r.problem); else count(r); stepsOf.push({ label: `trace ${ti} step ${i}`, before: cur, cell: c, after: r.next }); cur = r.next; });
  });
  corpus.grid.cells.forEach((c, i) => {
    const b = corpus.grid.bases[c.base];
    const r = replayCell(M, b.state, c, `grid cell ${i} (base ${c.base}: ${b.story} after ${b.after})`);
    if (r.problem) problems.push(r.problem); else count(r);
    stepsOf.push({ label: `grid ${i}`, before: b.state, cell: c, after: r.next });
  });
  for (const r of M.LEAN_REFUSALS) if (!seenRefusals.has(r)) problems.push(`no corpus cell is refused ${r}: the refusal's parity is not shown`);
  if (properties) problems.push(...properties(M, corpus, stepsOf));
  return { problems, cells, applied, refused, seenRefusals, stepsOf };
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
