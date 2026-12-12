// suite.mjs — what the gates share: reading the story files, evaluating every theorem row over a machine (the real core
// or a mutant of it) on the stories, the seeded traces and the grid, and the corpus parity check.
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const SCENARIOS = join(HERE, 'scenarios');
export const CORPUS = join(HERE, 'corpus.json');
export const GOALS = join(HERE, '..', '..', 'lean', 'CardanoKeri', 'Freshness', 'Goals.lean');
export const MACHINE = join(HERE, '..', '..', 'lean', 'CardanoKeri', 'Freshness', 'Machine.lean');
export const SCENARIOS_LEAN = join(HERE, '..', '..', 'lean', 'CardanoKeri', 'Freshness', 'Scenarios.lean');
export const MUTANT_LEDGER = join(HERE, '..', '..', 'lean', 'FRESHNESS-MUTANTS.md');

export const loadStories = (dir = SCENARIOS) => readdirSync(dir).filter(f => f.endsWith('.json')).sort()
  .map(f => ({ file: f, ...JSON.parse(readFileSync(join(dir, f), 'utf8')) }));
export const loadCorpus = (path = CORPUS) => JSON.parse(readFileSync(path, 'utf8'));
export const goalNames = (path = GOALS) => [...readFileSync(path, 'utf8').matchAll(/^theorem\s+(\S+)/gm)].map(m => m[1]);

const verdictOf = r => (r.ok ? 'ok' : r.reason);
// the run of a story's trunk and of each fork (the trunk prefix plus the fork's steps)
export function storyRuns(M, st) {
  const acts = st.steps.map(s => s.action);
  const trunk = M.runOf(st.registration, acts);
  if (!trunk) return null;
  const forks = st.forks.map(f => ({ id: f.id, run: M.runOf(st.registration, [...acts.slice(0, f.after), ...f.steps.map(s => s.action)]), from: f.after }));
  return { trunk, forks };
}

// every row at every step: stories (deep), seeded traces, grid cells (the rows of one action and one state only)
export function evaluate(M, corpus, stories, { grid = true, traces = true } = {}) {
  const names = M.TH.map(t => t.name);
  const exhibited = Object.fromEntries(names.map(n => [n, new Set()]));
  const failures = Object.fromEntries(names.map(n => [n, []]));
  const stepExhibits = {}; // story file -> branch -> step index -> sorted names
  const note = (rep, label, sink) => {
    for (const n of names) {
      const r = rep[n];
      if (!r.holds) failures[n].push(label + (r.notes ? ' (' + r.notes + ')' : ''));
      if (r.exhibited) { exhibited[n].add(label.split(' #')[0]); if (sink) sink.push(n); }
    }
  };
  let steps = 0;
  for (const st of stories) {
    const sr = storyRuns(M, st);
    if (!sr) continue;
    const book = (stepExhibits[st.file] = { trunk: [], forks: {} });
    sr.trunk.steps.forEach((_, i) => { const sink = []; note(M.theoremReport(M.ctxAt(sr.trunk, i, true)), `story ${st.story} #${i}`, sink); book.trunk.push(sink.sort()); steps++; });
    sr.forks.forEach(f => {
      book.forks[f.id] = [];
      f.run.steps.forEach((_, i) => {
        if (i < f.from) return;
        const sink = []; note(M.theoremReport(M.ctxAt(f.run, i, true)), `story ${st.story} fork ${f.id} #${i - f.from}`, sink); book.forks[f.id].push(sink.sort()); steps++;
      });
    });
  }
  if (traces) for (const [ti, t] of corpus.traces.entries()) {
    const run = M.runOf(t.registration, t.cells.map(c => c.action));
    run.steps.forEach((_, i) => { note(M.theoremReport(M.ctxAt(run, i, false)), `trace ${ti} #${i}`); steps++; });
  }
  if (grid) {
    const local = M.TH.filter(t => t.kind === 'step' || t.kind === 'inversion');
    corpus.grid.cells.forEach((c, i) => {
      const b = corpus.grid.bases[c.base].state, r = M.step(b, c.action), s = r.ok ? r.state : b;
      const ctx = { b, a: c.action, r, s, run: { states: [b, s], steps: [{ b, a: c.action, r, s }] }, i: 0, deep: false };
      for (const t of local) {
        let x; try { x = t.row(ctx) || { x: false, h: true }; } catch (e) { x = { x: false, h: false, n: 'threw: ' + e.message }; }
        if (!x.h) failures[t.name].push(`grid ${i}`);
        if (x.x) exhibited[t.name].add('grid');
      }
      steps++;
    });
  }
  return { names, exhibited, failures, stepExhibits, steps };
}

// the red rows of an evaluation
export const redRows = ev => ev.names.filter(n => ev.failures[n].length);
// the existential rows must be exhibited in a witness story
export function witnessProblems(M, ev, stories) {
  const out = [];
  const files = new Set(stories.map(s => s.story));
  for (const t of M.TH) {
    if (!t.witness) continue;
    for (const w of t.witness) if (!files.has(w)) out.push(`${t.name}: witness story ${w} does not exist`);
    const hit = t.witness.some(w => (ev.exhibited[t.name] || new Set()).has('story ' + w));
    if (!hit) out.push(`${t.name}: not exhibited in its witness stories (${t.witness.join(', ')})`);
  }
  return out;
}
export const witnessRows = (M, ev, stories) => M.TH.filter(t => t.witness && !t.witness.some(w => (ev.exhibited[t.name] || new Set()).has('story ' + w))).map(t => t.name);
// the plain name of every guarantee: the bold sentence of its doc comment in Goals.lean; the inversions have none
export function titlesOf(goalsText) {
  const out = {};
  for (const m of goalsText.matchAll(/(?:\/--([\s\S]*?)-\/\s*)?theorem\s+(\w+)/g)) {
    const [, doc, name] = m;
    let title = null;
    const b = doc && doc.match(/\*\*([\s\S]+?)\*\*/);
    if (b) title = b[1].replace(/\s+/g, ' ').replace(/\.$/, '').replace(/`/g, '').trim();
    if (!title) {
      const base = name.replace(/_(ok_iff|refusals|never_refused)$/, '').replace(/([A-Z])/g, c => ' ' + c.toLowerCase()).replace(/_/g, ' ');
      title = /_ok_iff$/.test(name) ? `${base}: accepted exactly when its guards hold, with exactly its effect`
        : /_refusals$/.test(name) ? `${base}: each guard that fails is refused by its own name, in order`
        : `${base}: never refused`;
    }
    out[name] = title;
  }
  return out;
}

export const CLAUSE_PIN = join(HERE, 'clauses.json');
export const loadClausePin = (path = CLAUSE_PIN) => JSON.parse(readFileSync(path, 'utf8'));
// the clause ledger of a set of stories: what pin-stories writes and the scenario gate compares
export const clausesOf = stories => Object.fromEntries(stories.map(s => [s.story, s.bullets.flatMap(b => b.clauses.map(c => ({ id: c.id, label: b.label, text: c.text, note: c.note, tie: c.tie })))]));
export { verdictOf };
