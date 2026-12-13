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
// Where the bold sentence of a doc comment is narrower than the statement under it, the page shows the whole statement (our reading of
// the statement, in the Lean's own terms; LEAN-CLARITY.md, section 4e). The bold title of fresh_spend_signer_was_current names one cause;
// its statement (Goals.lean, G117-127) has two, under a premise on the consumer's minimum.
export const TITLE_OVERRIDES = {
  fresh_spend_signer_was_current: 'When the consumer\'s minimum exceeds N - M plus the compromised witnesses, a consumer that requires freshness accepts a retired key only if the key was current within the maximum age before the transaction\'s bound, or the rotation retiring it, made by the cutoff (the bound minus the maximum age), still lacked the outgoing quorum at the cutoff' };
// the theorems that have no bold title in Goals.lean (the inversions): their words are a summary written for the page
export const SYNTHESIZED_PREFIX = 'A summary written for this page, not a title of the Lean: ';
export const synthesizedOf = goalsText => { const out = new Set(); for (const m of goalsText.matchAll(/(?:\/--([\s\S]*?)-\/\s*)?theorem\s+(\w+)/g)) if (!(m[1] && /\*\*([\s\S]+?)\*\*/.test(m[1]))) out.add(m[2]); return out; };
export const claimOf = (title, name, synth) => (synth.has(name) ? SYNTHESIZED_PREFIX + title : title);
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
    out[name] = TITLE_OVERRIDES[name] || title;
  }
  return out;
}

// Does the state reached after step j of a run satisfy an existential theorem? The row is evaluated at a step that changes nothing
// (a clock moved by zero) made from that state, with the run up to it as its history: the same row, on the state alone. j = -1 is the
// initial state. A step creates the witness when the state after it satisfies the theorem and the state before it did not.
export function witnessAfter(M, name, run, j) {
  const S = run.states[j + 1], tick0 = { tick: { by_: 0 } };
  const synthetic = { b: S, a: tick0, r: { ok: true, state: S }, s: S };
  const r2 = { states: [...run.states.slice(0, j + 2), S], steps: [...run.steps.slice(0, j + 1), synthetic] };
  return !!M.theoremReport(M.ctxAt(r2, j + 1, true))[name].exhibited;
}
export const createsWitness = (M, name, run, j) => witnessAfter(M, name, run, j) && !witnessAfter(M, name, run, j - 1);
export const CLAUSE_PIN = join(HERE, 'clauses.json');
export const loadClausePin = (path = CLAUSE_PIN) => JSON.parse(readFileSync(path, 'utf8'));
// the clause ledger of a set of stories: what pin-stories writes and the scenario gate compares
export const clausesOf = stories => Object.fromEntries(stories.map(s => [s.story, s.bullets.flatMap(b => b.clauses.map(c => ({ id: c.id, label: b.label, text: c.text, note: c.note, money: c.money, tie: c.tie })))]));
export { verdictOf };
