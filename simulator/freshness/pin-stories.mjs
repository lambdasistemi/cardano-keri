#!/usr/bin/env node
// pin-stories.mjs — writes the expectation of every story step (its verdict and the theorems it exhibits) from the core,
// so the scenario gate can compare the core with a pinned record instead of with itself. Review the diff before committing.
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import * as M from './core.mjs';
import { loadStories, loadCorpus, evaluate, SCENARIOS, verdictOf } from './suite.mjs';

const stories = loadStories();
const ev = evaluate(M, loadCorpus(), stories, { grid: false, traces: false });
for (const st of stories) {
  const { file, ...body } = st;
  const sr = M.runOf(body.registration, body.steps.map(s => s.action));
  body.steps.forEach((s, i) => { s.expect = verdictOf(sr.steps[i].r); s.exhibits = ev.stepExhibits[file].trunk[i]; });
  for (const f of body.forks) {
    const run = M.runOf(body.registration, [...body.steps.slice(0, f.after).map(s => s.action), ...f.steps.map(s => s.action)]);
    f.steps.forEach((s, i) => { s.expect = verdictOf(run.steps[f.after + i].r); s.exhibits = ev.stepExhibits[file].forks[f.id][i]; });
  }
  writeFileSync(join(SCENARIOS, file), JSON.stringify(body, null, 1) + '\n');
}
console.log(`pinned ${stories.length} stories`);
