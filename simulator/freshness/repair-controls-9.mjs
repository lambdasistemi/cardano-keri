#!/usr/bin/env node
/*
 * repair-controls-9.mjs — one control per finding of the third independent audit of the freshness simulator (audit 9, F4, F5, F6, F8), each
 * written for the CLASS of the finding.
 * Each control reproduces the audit's witness against the simulator tree given by --root and says whether the defect is
 * PRESENT. It is run twice: against the tree before the repair, where every control must find its defect, and against the
 * repaired tree, where none may.
 *
 *   node repair-controls-9.mjs --root <repository root> [--expect-defects] [--receipt <file>]
 *
 * Without --expect-defects the exit status is 0 when no defect is present. With it, 0 only when every finding's defect is present
 * (the control can fail, and fails for the finding's own reason).
 */
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';

const arg = f => { const i = process.argv.indexOf(f); return i >= 0 ? process.argv[i + 1] : null; };
const HERE_ROOT = join(new URL('.', import.meta.url).pathname, '..', '..');
// --before <commit>: the tree of that commit, extracted from the history, is the subject, and every defect must be present in it
const BEFORE = arg('--before');
let beforeDir = null;
if (BEFORE) {
  beforeDir = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'repair-before-'));
  const tar = execFileSync('git', ['archive', BEFORE, 'simulator', 'docs/simulator', 'lean/CardanoKeri', 'lean/FRESHNESS-MUTANTS.md', 'lean/freshness-mutants'], { cwd: HERE_ROOT, maxBuffer: 512 * 1024 * 1024 });
  execFileSync('tar', ['-x', '-C', beforeDir], { input: tar });
}
const ROOT = resolve(beforeDir || arg('--root') || HERE_ROOT);
const SIM = join(ROOT, 'simulator', 'freshness');
const load = async f => import(pathToFileURL(join(SIM, f)).href);
const M = await load('core.mjs'), S = await load('suite.mjs');
const stories = S.loadStories(join(SIM, 'scenarios')), corpus = S.loadCorpus(join(SIM, 'corpus.json'));
const clone = structuredClone;
const scratch = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'repair-controls-'));
const results = [];
const finding = (id, what, f) => {
  let r;
  try { r = f(); } catch (e) { r = { defect: true, detail: 'the control itself raised: ' + (e && e.message) }; }
  results.push({ id, what, ...r });
};
const asyncFinding = async (id, what, f) => {
  let r;
  try { r = await f(); } catch (e) { r = { defect: true, detail: 'the control itself raised: ' + (e && e.message) }; }
  results.push({ id, what, ...r });
};
const storyByOrder = n => stories.find(s => s.order === n);
const byName = n => stories.find(s => s.story === n);

// ---- F4 (class): every state and every offset the corpus contains is validated, enrolled or not ----
finding('F4', 'a state or an offset of the corpus escapes validation', () => {
  const reg0 = clone(corpus.stories[0].registration), accepted = [];
  // a story the machine does not admit (window zero) with the state the Lean's initial gives and no cells: valid, and then corrupted
  const ne = { story: 'non-enrolled', registration: { ...reg0, window: 0 }, registered: false, initial: M.initial({ ...reg0, window: 0 }), trunk: [], forks: [] };
  const withNE = f => { const x = clone(corpus); x.stories.push(clone(ne)); f(x); return x; };
  const base = M.checkCorpus(withNE(() => {}));
  if (base.problems.length) return { defect: true, detail: 'a valid non-enrolment story is itself refused: ' + base.problems[0] };
  const probe = (name, x) => { let p; try { p = M.checkCorpus(x).problems; } catch (e) { p = ['threw: ' + e.message]; } if (!p.length) accepted.push(name); else if (p.some(s => /^threw/.test(s))) accepted.push(name + ' (threw)'); };
  const big = 2 ** 53;
  for (const [what, sections] of [['stories', corpus.stories.length], ['leanStories', corpus.leanStories.length], ['traces', corpus.traces.length]]) void sections;
  probe('non-enrolled initial.now = 2^53', withNE(x => { x.stories.at(-1).initial.now = big; }));
  probe('non-enrolled initial = "x"', withNE(x => { x.stories.at(-1).initial = 'x'; }));
  probe('non-enrolled initial.kel = 5', withNE(x => { x.stories.at(-1).initial.kel = 5; }));
  probe('non-enrolled initial differs from the machine\'s', withNE(x => { x.stories.at(-1).initial.checkpoint = 1; }));
  for (const [k, list] of [['stories', corpus.stories], ['leanStories', corpus.leanStories], ['traces', corpus.traces]]) {
    probe(k + ' initial.now = 2^53', (() => { const x = clone(corpus); x[k][0].initial.now = big; return x; })());
    probe(k + ' initial = "x"', (() => { const x = clone(corpus); x[k][0].initial = 'x'; return x; })());
  }
  // a grid offset past the length of its own story
  const i = corpus.grid.bases.findIndex(b => corpus.stories.some(s => s.story === b.story));
  probe('grid base offset = 2^53 - 1 for a short trunk', (() => { const x = clone(corpus); x.grid.bases[i].after = Number.MAX_SAFE_INTEGER; return x; })());
  probe('grid base offset past its story', (() => { const x = clone(corpus); const s = corpus.stories.find(s => s.story === corpus.grid.bases[i].story); x.grid.bases[i].after = s.trunk.length + 1; return x; })());
  // a null cell where a Lean fork has one
  probe('a Lean fork cell that is null', (() => { const x = clone(corpus); x.leanStories[0].forks[0].cell = null; return x; })());
  probe('a Lean fork cell with no result', (() => { const x = clone(corpus); delete x.leanStories[0].forks[0].cell.result; return x; })());
  return { defect: accepted.length > 0, detail: accepted.length ? `${accepted.length} corrupt corpora pass or throw: ${accepted.slice(0, 4).join('; ')}` : 'every state, every offset and every cell shape is checked: all corrupt corpora are refused' };
});

// ---- F5 (class): the words of a move are the reading of its guards, nothing the Lean does not say ----
await asyncFinding('F5', 'a label says what the Lean does not, or a check accepts an unrelated replacement', async () => {
  const sg = await load('scenario-gate.mjs'), found = [];
  const machine = readFileSync(S.MACHINE, 'utf8');
  const sample = { leak: { key: 1 }, compromise: { w: 1 }, forge: { w: 1, dt: 1, facts: {} }, mint: { party: 'hunter', upper: 1, replies: [] } };
  const leak = M.presents({ leak: sample.leak }), comp = M.presents({ compromise: sample.compromise }), mint = M.presents({ mint: sample.mint });
  if (/already holds/.test(leak)) found.push('leak is labelled "' + leak + '": the Lean adds the key to the leaked keys; the key must appear in the log, nothing is held beforehand');
  if (/already holds/.test(comp)) found.push('compromise is labelled "' + comp + '": the Lean requires nothing for it');
  if (/attestation (to|that)|and an attestation/.test(mint)) found.push('mint is labelled "' + mint + '": the attestation is its result, not its input');
  // an unrelated replacement of a label must be refused by the check
  const corpusNow = S.loadCorpus(join(SIM, 'corpus.json'));
  for (const kind of ['leak', 'mint', 'query', 'burn']) {
    const M2 = { ...M, presents: a => (Object.keys(a)[0] === kind ? 'something unrelated' : M.presents(a)) };
    let p; try { p = sg.checkLabels(M2, machine, corpusNow); } catch { p = ['threw']; }
    if (!p.length) found.push('the label check accepts an unrelated replacement for ' + kind);
  }
  return { defect: found.length > 0, detail: found.join('; ') || 'leak, compromise, forge and mint are worded from their guards, and an unrelated replacement of any label is refused' };
});

// ---- F6 (class): a clause's claim is the Lean's own sentence; prose of ours stays beside it and is stated as unchecked ----
await asyncFinding('F6', 'a clause carries prose of ours as its claim, so a re-tie with its title is a changed claim passing as the old one', async () => {
  const sg = await load('scenario-gate.mjs');
  const ev = S.evaluate(M, corpus, stories, { grid: false, traces: false });
  ev.runs = Object.fromEntries(stories.map(s => [s.file, S.storyRuns(M, s)]));
  const titles = S.titlesOf(readFileSync(S.GOALS, 'utf8')), found = [], synth = S.synthesizedOf ? S.synthesizedOf(readFileSync(S.GOALS, 'utf8')) : new Set(), claim = (n) => (S.claimOf ? S.claimOf(titles[n], n, synth) : titles[n]);
  // the claim of every theorem clause: our prose, or the title
  let prose = 0, total = 0;
  for (const st of stories) for (const c of st.bullets.flatMap(b => b.clauses)) if (c.tie.theorem) { total++; if (c.text.replace(/\s+/g, ' ').trim() !== claim(c.tie.theorem).replace(/\s+/g, ' ').trim()) prose++; }
  if (prose) found.push(`${prose} of ${total} theorem clauses claim prose of ours, not the Lean's sentence`);
  // the audit's witness: the story-1 retired-key assertion kept, its theorem, id and title rebound to spend_keeps_tokens, the ledger regenerated
  const x = clone(stories), st = x[0], c = st.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem);
  const was = c.tie.theorem, slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
  const prosePart = (c.text.match(/^(.*?)(?: \(the Lean:|$)/s) || [])[1];
  c.tie = { ...c.tie, theorem: 'spend_keeps_tokens' }; c.id = c.id.replace(was, 'spend_keeps_tokens'); c.text = prosePart + ' (the Lean: ' + titles.spend_keeps_tokens + ')';
  let p; try { p = sg.checkClauses(M, x, ev, { pin: S.clausesOf(x), titles, synth }); } catch { p = ['threw']; }
  if (!p.length) found.push('the retired-key assertion re-tied to spend_keeps_tokens, with theorem, id and title rebound and the ledger regenerated, is accepted');
  // story 31 states the premise of the guarantee and both of its causes; story 25 does not say that third parties are silenced
  const s31 = storyByOrder(31), t31 = s31.bullets.flatMap(b => b.clauses).filter(c => c.tie.theorem === 'fresh_spend_signer_was_current').map(c => c.text + ' ' + (c.note || '')).join(' ');
  if (!/premise/.test(t31) || !/maximum age/.test(t31) || !/(Below|below) the premise/.test(t31)) found.push('story 31 does not state the minimum as the premise of the guarantee with both causes and the case below the premise');
  if (/only when|only if/.test(t31) && /minimum/.test(t31) && !/premise/.test(t31)) found.push('story 31 makes the minimum necessary for acceptance');
  const t25 = storyByOrder(25).bullets.flatMap(b => b.clauses).map(c => c.text + ' ' + (c.note || '')).join(' ');
  if (/silences every third party/.test(t25)) found.push('story 25 says that taking the endpoint down silences every third party');
  return { defect: found.length > 0, detail: found.join('; ') || 'every theorem clause claims the Lean\'s title; the re-tie of its claim is a visible change; stories 31 and 25 say what the Lean says' };
});

// ---- F8 (class): what the page submits is what was chosen, and both gates see a dead Submit ----
await asyncFinding('F8', 'the party of a form does not follow the clicked actor; a dead Submit passes both gates', async () => {
  const { createWindow } = await load('minidom.mjs'), { smoke } = await load('page-gate.mjs');
  const html = readFileSync(join(ROOT, 'docs', 'simulator', 'freshness', 'index.html'), 'utf8'), found = [];
  const w = createWindow(html, { search: '?story=1' }), F = w.FRESHNESS, $ = id => w.document.getElementById(id), d = w.document;
  F.startStory('__free'); $('manual-kind').value = 'query'; $('manual-kind').dispatchEvent(new w.Event('change'));
  const party = () => $('manual-fields').querySelector('select[data-key="party"]').value;
  const route = (name, go) => { d.querySelector('#actors .actor[data-actor="hunter"]').click(); go(); if (party() !== 'attacker') found.push(`${name}: Mallory is chosen and the form still says ${party()}`); };
  route('a figure of the scene', () => d.querySelector('#scene [data-obj="actor"][data-key="attacker"]').dispatchEvent(new w.Event('click')));
  route('a pill of the drawer', () => d.querySelector('#actors .actor[data-actor="attacker"]').click());
  const card = d.querySelector('#next-moves .mover .actor[data-actor="attacker"]'); if (card) route('a move card', () => card.click());
  // a dead Submit: the move is not played
  const needle = "app.pending = null; playMove(a); });", n = html.split(needle).length - 1;
  if (n !== 1) found.push('the control needle for Submit occurs ' + n + ' times');
  else {
    const dead = html.replace(needle, () => "app.pending = null; });");
    const sm = smoke(dead), w2 = createWindow(dead, { search: '?selftest=1' });
    if (!sm.length && /^PASS/.test(w2.document.title)) found.push('Submit at this time without its move passes both the smoke and the page self-test');
    else if (!sm.length) found.push('the smoke does not see a dead Submit');
    else if (/^PASS/.test(w2.document.title)) found.push('the page self-test does not see a dead Submit');
  }
  if (/every row is checked on every step(?![^<]{0,200}2\^50)/.test(html)) found.push('the page says that every row is checked on every step without the abstention above 2^50');
  return { defect: found.length > 0, detail: found.join('; ') || 'the party follows the clicked actor by the scene, the pills and the cards; a dead Submit is red in both gates; the abstention above 2^50 is stated' };
});

rmSync(scratch, { recursive: true, force: true });
if (beforeDir) rmSync(beforeDir, { recursive: true, force: true });
const expect = process.argv.includes('--expect-defects') || !!BEFORE;
for (const r of results) console.log(`${r.defect ? 'DEFECT' : 'clean '} ${r.id}  ${r.what}\n         ${r.detail}`);
const receipt = arg('--receipt');
if (receipt) writeFileSync(receipt, JSON.stringify({ root: ROOT, expectDefects: expect, results }, null, 1) + '\n');
const present = results.filter(r => r.defect).length;
if (expect) { if (present !== results.length) { console.error(`RED: ${results.length - present} of ${results.length} findings show no defect before the repair: the control cannot fail`); process.exit(1); } console.log(`GREEN: all ${results.length} controls find their defect`); }
else { if (present) { console.error(`RED: ${present} of ${results.length} defects present`); process.exit(1); } console.log(`GREEN: none of the ${results.length} defects present`); }
