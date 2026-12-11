#!/usr/bin/env node
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, writeFileSync, mkdtempSync, cpSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { HERE, ROOT } from './oobi-board-corpus.mjs';
import * as Core from './oobi-board-core.mjs';
import * as Props from './oobi-board-properties.mjs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';

const { REFUSALS, REFUSAL_NAMES, checkScenario, stepWorld, equal } = Core;
const { STEP_ROWS, STATIC_ROWS, THEOREM_NAMES, stepProperties, staticProperties, defaultOps, resolvedCells, storyCells, resolveCell } = Props;
const read = name => readFileSync(join(HERE, name), 'utf8');
const readRoot = name => readFileSync(join(ROOT, name), 'utf8');

export function loadStories() {
  const dir = join(HERE, 'oobi-board-scenarios');
  return readdirSync(dir).filter(f => f.endsWith('.json')).sort().map(f => JSON.parse(readFileSync(join(dir, f), 'utf8')));
}
export function goalsTheorems(text) { return [...text.matchAll(/^theorem (\w+)/gm)].map(m => m[1]); }

export function checkRowNames(goals, rows) {
  const g = new Set(goals), r = new Set(rows);
  const problems = [];
  for (const n of g) if (!r.has(n)) problems.push(`declaration without a row: ${n}`);
  for (const n of r) if (!g.has(n)) problems.push(`row naming no declaration: ${n}`);
  if (rows.length !== r.size) problems.push('a row name appears twice');
  return problems;
}

export function reconcileRefusals(source, names = REFUSALS) {
  const problems = [];
  const inductive = source.match(/inductive Refusal where\n([\s\S]*?)\n  deriving/)?.[1] ?? '';
  const constructors = [...inductive.matchAll(/\| (\w+)/g)].map(m => m[1]);
  const nameDef = source.match(/def Refusal\.name : Refusal → String\n([\s\S]*?)\n\n/)?.[1] ?? '';
  const leanNames = Object.fromEntries([...nameDef.matchAll(/\| \.(\w+) => "([^"]+)"/g)].map(m => [m[1], m[2]]));
  if (!equal(Object.keys(names).sort(), [...constructors].sort())) problems.push('refusal constructors differ from the table');
  for (const [k, v] of Object.entries(names)) if (leanNames[k] !== v) problems.push(`refusal name ${k}: lean ${leanNames[k]} table ${v}`);
  const outside = source.slice(source.indexOf('def Refusal.name'));
  for (const k of Object.keys(names)) {
    const uses = [...outside.matchAll(new RegExp(`(?:some|error|=>) \\.${k}\\b`, 'g'))].length;
    const sites = [...outside.matchAll(new RegExp(`(?:some \\.${k}\\b|\\.error \\.${k}\\b)`, 'g'))].length;
    if (sites < 1) problems.push(`no guard of the model refuses with ${k}`);
    void uses;
  }
  return problems;
}

export function checkClauses(stories, theorems) {
  const problems = [];
  const seen = new Set();
  for (const sc of stories) {
    if (!sc.clauses?.length) problems.push(`story ${sc.id}: no clauses`);
    for (const c of sc.clauses ?? []) {
      if (seen.has(c.id)) problems.push(`duplicate clause id ${c.id}`);
      seen.add(c.id);
      if (!c.id.startsWith(sc.slug + '.')) problems.push(`clause ${c.id} is not named for story ${sc.slug}`);
      if (!theorems.includes(c.tie?.theorem)) problems.push(`clause ${c.id}: no declaration ${c.tie?.theorem}`);
    }
  }
  return problems;
}

function storyCoverage(stories, corpus) {
  const exhibited = new Set();
  for (const story of corpus.stories) for (const cell of storyCells(story)) for (const [name, r] of Object.entries(stepProperties(resolveCell(corpus, cell)))) if (r.relevant) exhibited.add(name);
  const missing = STEP_ROWS.map(r => r.name).filter(n => !exhibited.has(n));
  const refused = new Set(stories.flatMap(sc => [...sc.steps, ...sc.forks.flatMap(f => f.steps)]).map(s => s.expect.refused).filter(Boolean));
  return { exhibited: exhibited.size, missing, refusedByStories: refused.size };
}

function storiesAgreeWithCorpus(stories, corpus) {
  const problems = [];
  for (const sc of stories) {
    const story = corpus.stories.find(s => s.id === sc.id);
    if (!story) { problems.push(`story ${sc.id}: absent from the corpus`); continue; }
    if (story.cells.length !== sc.steps.length) problems.push(`story ${sc.id}: ${story.cells.length} cells for ${sc.steps.length} steps`);
    sc.steps.forEach((step, i) => { if (!equal(story.cells[i]?.m, step.move)) problems.push(`story ${sc.id}/${i}: move differs from the corpus`); });
    for (const fork of sc.forks) {
      const f = story.forks.find(x => x.id === fork.id);
      if (!f) { problems.push(`story ${sc.id}/${fork.id}: absent from the corpus`); continue; }
      if (f.cells.length !== fork.steps.length) problems.push(`story ${sc.id}/${fork.id}: cell count`);
      fork.steps.forEach((step, i) => { if (!equal(f.cells[i]?.m, step.move)) problems.push(`story ${sc.id}/${fork.id}/${i}: move differs from the corpus`); });
    }
  }
  return problems;
}

export function checkBoundaries(C = Core) {
  const stepWorld = C.stepWorld;
  const P = { rule: 'introduction', deposit: 2, witnessRecords: false, prefixLength: 4 };
  const E = { burnVerifies: [], txSigned: [], verifies: [], witnessSigned: [] };
  const W = { board: { entries: [], next: 0 }, view: [] };
  const bad = [
    () => stepWorld('x', E, W, { kind: 'mint', outs: [] }),
    () => stepWorld({ ...P, deposit: 3 }, E, W, { kind: 'mint', outs: [] }),
    () => stepWorld(P, { ...E, extra: 1 }, W, { kind: 'mint', outs: [] }),
    () => stepWorld(P, E, { ...W, board: { entries: [{ ref: 0 }], next: 1 } }, { kind: 'mint', outs: [] }),
    () => stepWorld(P, E, W, { kind: 'remove', ref: 0 }),
    () => stepWorld(P, E, W, { kind: 'burn', ref: 0, burn: { tokenBurned: true } }),
    () => stepWorld(P, E, W, { kind: 'book', aid: 'E', keys: ['x'], threshold: { kind: 'count', required: 1 } }),
    () => stepWorld(P, E, W, { kind: 'mint', outs: [{ kind: 'address', name: 'x', datum: { target: 'a', oobi: 'b', writer: 'c', date: 'd' }, paid: 2, atBoard: true }] }),
  ];
  bad.forEach((f, i) => assert.throws(f, /invalid-input/, `boundary ${i}`));
  const out = { kind: 'address', name: 'x', datum: { target: 'a', oobi: 'o', writer: 'w', date: 'd', key: null }, paid: 2, atBoard: true };
  const at = next => ({ board: { entries: [], next }, view: [] });
  const numeric = [
    () => stepWorld(P, E, at(-1), { kind: 'mint', outs: [out] }),
    () => stepWorld(P, E, at(1.5), { kind: 'mint', outs: [out] }),
    () => stepWorld(P, E, at(Number.MAX_SAFE_INTEGER), { kind: 'mint', outs: [out] }),
    () => stepWorld(P, E, at(Number.MAX_SAFE_INTEGER - 1), { kind: 'mint', outs: [out, out, out] }),
    () => stepWorld({ ...P, deposit: Number.MAX_SAFE_INTEGER + 1 }, E, at(0), { kind: 'mint', outs: [] }),
    () => stepWorld(P, E, at(0), { kind: 'mint', outs: [{ ...out, paid: -2 }] }),
    () => stepWorld(P, E, { board: { entries: [{ ref: 0, kind: 'address', name: 'x', datum: out.datum, deposit: 2 }, { ref: 0, kind: 'address', name: 'x', datum: out.datum, deposit: 2 }], next: 2 }, view: [] }, { kind: 'mint', outs: [] }),
  ];
  const withRef = ref => ({ ...E, burnVerifies: [{ key: 1, withdrawal: { ref, date: 'd', destination: 'x' } }] });
  for (const ref of [-1, 0.5, Number.MAX_SAFE_INTEGER + 1]) numeric.push(() => stepWorld(P, withRef(ref), at(0), { kind: 'mint', outs: [] }));
  numeric.forEach((f, i) => assert.throws(f, /invalid-input/, `numeric boundary ${i}`));
  const okOut = { ...out, name: 'a-1', datum: { ...out.datum, key: 'k', date: '2026-12-11T10:00:00.000000+00:00' } };
  const near = stepWorld({ ...P, rule: 'namedKey' }, { ...E, txSigned: ['k'] }, at(Number.MAX_SAFE_INTEGER - 2), { kind: 'mint', outs: [okOut, okOut] });
  assert.deepEqual(near.ok.board.entries.map(e => e.ref), [Number.MAX_SAFE_INTEGER - 2, Number.MAX_SAFE_INTEGER - 1], 'refs stay distinct and exact up to the largest safe counter');
  assert.deepEqual(stepWorld(P, E, W, { kind: 'mint', outs: [] }), { error: REFUSALS.emptyMint });
  assert.deepEqual(stepWorld(P, E, W, { kind: 'burn', ref: 0, burn: { tokenBurned: true, donation: 1, toWriter: 1, destination: 'd' } }), { error: REFUSALS.noSuchEntry });
  assert.equal(Core.instantText('0000-01-01T00:00:00.000000+01:00'), '-3600000000');
  assert(Core.instantOf('9999-12-31T23:59:59.999999-23:59') > BigInt(Number.MAX_SAFE_INTEGER), 'instants exceed the exact Number range and stay exact');
  return bad.length + numeric.length + 4;
}

const fire = (w, el, type) => el.dispatchEvent(new w.Event(type));
export function checkPage(html, exhaustive = true) {
  const w = createWindow(html, { search: '?selftest=1' }), d = w.document, $ = id => d.getElementById(id), OB = w.OB;
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  assert(w.__selftest?.ok, 'page selftest: ' + JSON.stringify(w.__selftest));
  assert(/^PASS/.test(d.title ?? ''), 'page title');
  for (const id of read('oobi-board-page-ids.txt').trim().split('\n')) assert($(id), 'missing page id ' + id);
  assert.equal(html.match(/<style>([\s\S]*?)<\/style>/)[1].trim(), read('page-template/page.css').trim(), 'shared stylesheet changed');
  const pick = id => { $('story-picker').value = String(id); fire(w, $('story-picker'), 'change'); };
  const stories = OB.SCENARIOS;
  if (exhaustive) for (const sc of stories) {
    pick(sc.id);
    assert.equal(OB.app.story.id, sc.id, `story ${sc.id}: the picker did not switch`);
    for (const key of ['rule', 'deposit', 'witnessRecords']) assert.equal(OB.app.params[key], sc.switches[key], `story ${sc.id}: switch ${key}`);
    const expectedNodes = 1 + sc.steps.length + sc.forks.reduce((n, f) => n + f.steps.length, 0);
    assert.equal($('tree').querySelectorAll('.node').length, expectedNodes, `story ${sc.id}: node census`);
    assert(d.querySelector('#tree .node.here'), 'cursor ring');
    for (const node of OB.app.nodes) {
      fire(w, d.querySelector(`#tree .node[data-node="${node.id}"]`), 'click');
      assert.equal(OB.app.cursor, node.id, 'tree click');
      const trs = d.querySelectorAll('#board-table tr').length, want = node.session.world.board.entries.length;
      assert.equal(want ? trs - 1 : trs, want, `story ${sc.id}/${node.id}: board rows`);
      assert(!d.querySelector('#ledger .broken'), `story ${sc.id}/${node.id}: a guarantee is broken`);
      if (node.record) assert(/agrees/.test($('narration').textContent), `story ${sc.id}/${node.id}: the Lean verdict`);
    }
  }
  pick(1);
  $('hist-last').click();
  assert(OB.app.cursor !== 0, 'last');
  $('hist-first').click();
  assert.equal(OB.app.cursor, 0);
  $('hist-next').click(); $('hist-prev').click();
  $('hist-last').click();
  $('scrub').value = '1'; fire(w, $('scrub'), 'input');
  assert.equal(OB.pathFromRoot(OB.app.cursor).indexOf(OB.app.cursor), 1, 'scrub');
  $('btn-play').click(); $('btn-play').click();
  assert.equal(OB.app.playing, false, 'play stops');
  /* the three switches change what the same play does */
  pick(1);
  $('hist-last').click();
  assert(OB.node(OB.app.cursor).record.result.ok, 'story 1 is accepted under the introduction rule');
  $('sw-rule').value = 'namedKey'; fire(w, $('sw-rule'), 'change');
  assert.equal(OB.app.params.rule, 'namedKey', 'the rule switch');
  assert.equal(OB.node(OB.app.cursor).record.result.error, REFUSALS.noNamedKey, 'the same move under the named-key rule names no key');
  assert(/no Cardano key named/.test($('narration').textContent), 'the refusal is written out');
  $('sw-rule').value = 'introduction'; fire(w, $('sw-rule'), 'change');
  assert(OB.node(OB.app.cursor).record.result.ok, 'back under the introduction rule');
  $('sw-deposit').value = '4000000'; fire(w, $('sw-deposit'), 'change');
  assert.equal(OB.node(OB.app.cursor).record.result.error, REFUSALS.depositNotPaid, 'a dearer deposit refuses the output that pays the old one');
  $('sw-deposit').value = '3'; fire(w, $('sw-deposit'), 'change');
  assert.equal(OB.app.params.deposit, 4000000, 'an odd deposit is not taken');
  assert(/even/.test($('sw-note').textContent), 'the odd deposit is explained');
  $('sw-deposit').value = '2000000'; fire(w, $('sw-deposit'), 'change');
  pick(14);
  $('hist-last').click();
  assert(OB.node(OB.app.cursor).record.result.ok, 'story 14 accepts the witness record');
  $('sw-witness').checked = false; fire(w, $('sw-witness'), 'change');
  assert.equal(OB.app.params.witnessRecords, false, 'the witness switch');
  $('hist-first').click(); $('hist-next').click();
  assert.equal(OB.node(OB.app.cursor).record.result.error, REFUSALS.witnessRecordsOff, 'witness records switched off');
  /* a deposit the page cannot hold exactly is refused with a message, not replaced */
  $('sw-deposit').value = '9007199254740993'; fire(w, $('sw-deposit'), 'change');
  assert.equal(OB.app.params.deposit, 2000000, 'an inexact deposit is not applied');
  assert(/cannot be held exactly/.test($('sw-note').textContent), 'the inexact deposit is explained');
  $('sw-deposit').value = '-4'; fire(w, $('sw-deposit'), 'change');
  assert.equal(OB.app.params.deposit, 2000000, 'a negative deposit is not applied');
  $('sw-deposit').value = '2000000'; fire(w, $('sw-deposit'), 'change');
  /* a computed amount keeps every digit */
  $('sw-deposit').value = '9007199254740986'; fire(w, $('sw-deposit'), 'change');
  assert.equal(OB.app.params.deposit, 9007199254740986, 'a large even deposit is held exactly');
  $('btn-reset').click();
  $('sw-deposit').value = '9007199254740986'; fire(w, $('sw-deposit'), 'change');
  $('act-kind').value = 'mint'; fire(w, $('act-kind'), 'change');
  $('act-load').value = '0'; fire(w, $('act-load'), 'change');
  $('act-paid').value = '9007199254740986'; fire(w, $('act-paid'), 'input');
  $('act-copies').value = '3'; fire(w, $('act-copies'), 'input');
  $('act-submit').click();
  assert.equal(OB.cur().world.board.entries.length, 3, 'three large outputs are minted');
  assert(/27021597764222958/.test($('money').textContent), 'the batch total keeps every digit: ' + $('money').textContent);
  $('act-copies').value = '1'; fire(w, $('act-copies'), 'input');
  $('sw-deposit').value = '2000000'; fire(w, $('sw-deposit'), 'change');
  $('act-paid').value = '2000000'; fire(w, $('act-paid'), 'input');
  /* free play with typed values */
  $('btn-reset').click();
  assert.equal(OB.app.nodes.length, 1);
  assert.equal($('story-picker').value, 'free');
  $('act-load').value = '0'; fire(w, $('act-load'), 'change');
  assert(/^E/.test($('act-target').value), 'an observed identifier is loaded');
  $('act-signer').value = 'none'; fire(w, $('act-signer'), 'change');
  assert(/signers do not satisfy/.test($('act-verdict').textContent), 'an unsigned introduction is refused');
  $('act-signer').value = 'all'; fire(w, $('act-signer'), 'change');
  assert(/would be accepted/.test($('act-verdict').textContent), 'a signed mint');
  $('act-oobi').value = 'http://typed.example/oobi/hand'; fire(w, $('act-oobi'), 'input');
  $('act-submit').click();
  assert.equal(OB.cur().world.board.entries.length, 1, 'mint accepted');
  assert.equal(OB.cur().world.board.entries[0].datum.oobi, 'http://typed.example/oobi/hand', 'the typed OOBI is on the board');
  assert(/Where the deposit goes/.test($('money').textContent), 'where the deposit goes');
  $('act-kind').value = 'update'; fire(w, $('act-kind'), 'change');
  $('act-date').value = '2000-01-01T00:00:00.000000+00:00'; fire(w, $('act-date'), 'input');
  assert(/not a later instant/.test($('act-verdict').textContent), 'an older date is refused');
  $('act-date').value = '2999-01-01T00:00:00.000000+00:00'; fire(w, $('act-date'), 'input');
  assert(/instant/.test($('act-why').textContent), 'the instant is shown');
  $('act-submit').click();
  assert(OB.node(OB.app.cursor).record.result.ok, 'a later date signed by the writer replaces the entry');
  assert.equal(OB.cur().world.board.entries[0].datum.date, '2999-01-01T00:00:00.000000+00:00', 'the entry now holds the later date');
  $('act-kind').value = 'burn'; fire(w, $('act-kind'), 'change');
  $('act-signer').value = 'publication'; fire(w, $('act-signer'), 'change');
  assert(/signers do not satisfy/.test($('act-verdict').textContent), 'the publication signatures do not authorize a burn');
  $('act-signer').value = 'all'; fire(w, $('act-signer'), 'change');
  $('act-submit').click();
  assert(OB.node(OB.app.cursor).record.result.ok, 'the writer burns');
  assert.equal(OB.cur().world.board.entries.length, 0, 'the entry is gone');
  assert(/treasury/.test($('money').textContent), 'the burn says where the deposit goes');
  $('dt-input').value = '2026-12-11T09:30:00.000000-04:00'; fire(w, $('dt-input'), 'input');
  $('dt-other').value = '2026-12-11T10:00:00.000000+00:00'; fire(w, $('dt-other'), 'input');
  assert(/disagree/.test($('dt-verdict').textContent), 'text and instant orders disagree');
  $('dt-input').value = '2026-12-11t09:30:00.000000-04:00'; fire(w, $('dt-input'), 'input');
  assert(/malformed/.test($('dt-readout').textContent), 'a malformed text is named');
  /* the missing-entry choice names an entry that is not there, after ten mints */
  $('btn-reset').click();
  $('act-kind').value = 'mint'; fire(w, $('act-kind'), 'change');
  $('act-signer').value = 'all'; fire(w, $('act-signer'), 'change');
  $('act-load').value = '0'; fire(w, $('act-load'), 'change');
  $('act-copies').value = '10'; fire(w, $('act-copies'), 'input');
  $('act-submit').click();
  assert.equal(OB.cur().world.board.entries.length, 10, 'ten copies are minted');
  $('act-kind').value = 'update'; fire(w, $('act-kind'), 'change');
  const missing = [...$('act-ref').options].find(o => /no such entry/.test(o.textContent));
  assert(missing, 'the missing-entry choice is offered');
  assert(![...$('act-ref').options].some(o => o !== missing && o.value === missing.value), 'it shares no value with a live choice');
  $('act-ref').value = missing.value; fire(w, $('act-ref'), 'change');
  $('act-date').value = '2999-01-01T00:00:00.000000+00:00'; fire(w, $('act-date'), 'input');
  $('act-submit').click();
  assert.equal(OB.node(OB.app.cursor).record.result.error, REFUSALS.noSuchEntry, 'the missing-entry choice is refused as missing');
  assert.equal(OB.cur().world.board.entries.length, 10, 'no live entry changed');
  $('act-copies').value = '99999999999999999999'; fire(w, $('act-copies'), 'input');
  $('act-kind').value = 'mint'; fire(w, $('act-kind'), 'change');
  assert(/cannot be read/.test($('act-why').textContent), 'a number the page cannot hold is refused with a message');
  const theme = d.documentElement.dataset.theme;
  $('btn-theme').click();
  assert.notEqual(d.documentElement.dataset.theme, theme);
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  return { stories: stories.length, controls: 'picker/tree/playbar/switches/form/dates/theme' };
}

async function selftest(page) {
  const corpus = JSON.parse(read('oobi-board-corpus.json'));
  const cells = resolvedCells(corpus);
  const temp = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'oobi-board-scenario-'));
  console.log('Preserved checker control: ' + temp);
  const goals = goalsTheorems(readRoot('lean/CardanoKeri/OobiBoardGoals.lean'));
  assert(checkRowNames(goals, THEOREM_NAMES).length === 0);
  assert(checkRowNames(goals.slice(1), THEOREM_NAMES).some(p => /row naming no declaration/.test(p)), 'a deleted declaration is seen');
  assert(checkRowNames(goals, THEOREM_NAMES.slice(1)).some(p => /declaration without a row/.test(p)), 'a deleted row is seen');
  assert(checkRowNames(goals, [...THEOREM_NAMES.slice(1), 'renamed_row']).length === 2, 'a renamed row is seen');
  assert(checkRowNames(goals, [...THEOREM_NAMES, THEOREM_NAMES[0]]).some(p => /twice/.test(p)), 'a duplicated row is seen');
  let discovered = 0, executed = 0;
  for (const row of STEP_ROWS) {
    discovered += 1;
    const exhibiting = cells.filter(c => row.ant(c));
    assert(exhibiting.length, `row ${row.name}: no exhibiting cell`);
    assert(exhibiting.every(c => row.concl(c)), `row ${row.name}: a real cell does not hold`);
    assert(exhibiting.some(c => { const lie = row.fab(c); return row.ant(lie) && !row.concl(lie); }), `row ${row.name}: the fabricated violation is not caught`);
    executed += 1;
  }
  assert.equal(executed, discovered, 'every row discovered was executed');
  assert(discovered > 0, 'an empty run is red');
  for (const row of STATIC_ROWS) {
    assert(row.check(defaultOps, corpus), `static row ${row.name}: real operations`);
    const lieOps = { ...defaultOps, ...(row.fab ?? {}) };
    const lieCorpus = row.fabCorpus ? row.fabCorpus(corpus) : corpus;
    assert(!row.check(lieOps, lieCorpus), `static row ${row.name}: the fabricated violation is not caught`);
  }
  const source = readRoot('lean/CardanoKeri/OobiBoard.lean');
  assert.equal(reconcileRefusals(source).length, 0);
  const edit = (a, b) => { assert(source.includes(a), 'needle ' + a); return source.replace(a, b); };
  assert(reconcileRefusals(edit('else some .belowThreshold', 'else some .belowThresholds')).length > 0, 'a renamed guard is seen');
  assert(reconcileRefusals(edit('"nothing to mint"', '"mint of nothing"')).length > 0, 'a renamed refusal text is seen');
  assert(reconcileRefusals(edit('  | thresholdNotWellFormed\n  deriving', '  | thresholdNotWellFormed\n  | extraRefusal\n  deriving')).length > 0, 'an extra constructor is seen');
  const stories = loadStories();
  assert.equal(checkClauses(stories, goals).length, 0);
  const mut = structuredClone(stories);
  mut[0].clauses[0].tie = { theorem: 'no_such_theorem' };
  assert(checkClauses(mut, goals).some(p => /no declaration/.test(p)), 'a re-anchored clause is seen');
  const dup = structuredClone(stories);
  dup[1].clauses[0].id = dup[0].clauses[0].id;
  assert(checkClauses(dup, goals).some(p => /duplicate|not named/.test(p)), 'a duplicate clause is seen');
  const wrongStory = structuredClone(stories[4]);
  wrongStory.steps[2].expect = { ok: true };
  assert(!checkScenario(wrongStory).ok, 'a wrong expectation is seen');
  const coreSource = readFileSync(join(HERE, 'oobi-board-core.mjs'), 'utf8');
  const lax = coreSource.replace('export const isNat = n => Number.isSafeInteger(n) && n >= 0;', 'export const isNat = n => Number.isInteger(n);').replace("need(isNat(board.next + move.outs.length), 'board.counter');", '');
  assert.notEqual(lax, coreSource, 'the lax core differs');
  writeFileSync(join(temp, 'lax-core.mjs'), lax);
  const laxCore = await import(pathToFileURL(join(temp, 'lax-core.mjs')).href);
  assert.throws(() => checkBoundaries(laxCore), /numeric boundary|refs stay|Expected|AssertionError/, 'a core that rounds or lets the counter run away is seen');
  assert(page.includes('(BigInt(m.outs.length) * BigInt(d)).toString()'), 'batch total mutation target');
  assert.throws(() => checkPage(page.replace('(BigInt(m.outs.length) * BigInt(d)).toString()', '(m.outs.length * d)'), false), /every digit/, 'a batch total computed as a float');
  const dupRows = STEP_ROWS.find(r => r.name === 'reachable_entries_have_distinct_identities');
  const dupCell = cells.find(c => dupRows.ant(c));
  assert(dupRows.concl(dupCell) && !dupRows.concl(dupRows.fab(dupCell)), 'duplicate references are caught');
  assert.throws(() => checkPage(page.replace('id="hist-next"', 'id="removed-next"'), false), /null|missing page id/, 'missing player control');
  const handler = "$('act-submit').addEventListener('click', submitPending);";
  assert(page.includes(handler), 'submit mutation target');
  assert.throws(() => checkPage(page.replace(handler, "$('act-submit').addEventListener('click', () => {});"), false), /mint accepted|board|large outputs/, 'disabled submit control');
  const missingOption = "h('option', { value: MISSING }";
  assert(page.includes(missingOption), 'missing-option mutation target');
  assert.throws(() => checkPage(page.replace(missingOption, "h('option', { value: String(Math.max(...cur().world.board.entries.map(e => e.ref), 0)) }"), false), /shares no value|refused as missing/, 'a missing-entry choice that names a live entry');
  const inexact = "natural($('sw-deposit').value, 'The deposit')";
  assert(page.includes(inexact), 'deposit mutation target');
  assert.throws(() => checkPage(page.replace(inexact, "Number($('sw-deposit').value)"), false), /inexact|exactly|applied/, 'a deposit rounded through a float');
  const sw = "$('sw-rule').addEventListener('change', () => setSwitch({ rule: $('sw-rule').value }));";
  assert(page.includes(sw), 'switch mutation target');
  assert.throws(() => checkPage(page.replace(sw, "$('sw-rule').addEventListener('change', () => {});"), false), /rule switch|named-key/, 'dead rule switch');
  const picker = "picker.addEventListener('change', () => {";
  assert(page.includes(picker), 'picker mutation target');
  assert.throws(() => checkPage(page.replace(picker, "picker.addEventListener('change', () => { return;"), true), /story|picker|ring|census/i, 'dead story picker');
  const copy = join(temp, 'properties');
  cpSync(HERE, copy, { recursive: true, filter: src => /oobi-board|page-template/.test(src) && !/\.html$|\.json$/.test(src) || src === HERE });
  const path = join(copy, 'oobi-board-properties.mjs'), text = readFileSync(path, 'utf8');
  const needle = "refusalRow('mint_of_nothing_refused', c => isMint(c) && c.move.outs.length === 0, REFUSALS.emptyMint),";
  assert(text.includes(needle), 'property mutation target');
  writeFileSync(path, text.replace(needle, "{ name: 'mint_of_nothing_refused', ant: c => isMint(c) && c.move.outs.length === 0, concl: c => true, fab: flip },"));
  const row = STEP_ROWS.find(r => r.name === 'mint_of_nothing_refused');
  const cell = cells.find(c => row.ant(c));
  const control = execFileSync(process.execPath, ['--input-type=module', '-e', `import('${path}').then(async p => { const row = p.STEP_ROWS.find(r => r.name === 'mint_of_nothing_refused'); const cell = ${JSON.stringify(cell, (k, v) => (typeof v === 'bigint' ? v.toString() : v))}; const lie = row.fab(cell); console.log(JSON.stringify({ holds: row.concl(lie) })); })`], { encoding: 'utf8' });
  assert.equal(JSON.parse(control.trim().split('\n').pop()).holds, true, 'the lying property accepts the fabricated violation');
  writeFileSync(join(temp, 'lying-property.log'), control);
  console.log(`${STEP_ROWS.length} step rows and ${STATIC_ROWS.length} static rows each caught a fabricated violation (${executed} of ${discovered} rows executed); refusal reconciliation, clause ties, row names and four page controls detected; a lying property is visible to the control.`);
}

try {
  const corpus = JSON.parse(read('oobi-board-corpus.json'));
  const stories = loadStories();
  const goals = goalsTheorems(readRoot('lean/CardanoKeri/OobiBoardGoals.lean'));
  const rowProblems = checkRowNames(goals, THEOREM_NAMES);
  assert.deepEqual(rowProblems, [], rowProblems.join('; '));
  assert.equal(stories.length, 15);
  for (const sc of stories) { const r = checkScenario(sc); assert(r.ok, r.problems.join('; ')); }
  const agreement = storiesAgreeWithCorpus(stories, corpus);
  assert.deepEqual(agreement, [], agreement.join('; '));
  const clauseProblems = checkClauses(stories, goals);
  assert.deepEqual(clauseProblems, [], clauseProblems.join('; '));
  const reconcile = reconcileRefusals(readRoot('lean/CardanoKeri/OobiBoard.lean'));
  assert.deepEqual(reconcile, [], reconcile.join('; '));
  const coverage = storyCoverage(stories, corpus);
  assert.deepEqual(coverage.missing, [], 'rows no story exhibits: ' + coverage.missing.join(', '));
  const boundaries = checkBoundaries();
  const all = resolvedCells(corpus);
  let rowRuns = 0;
  for (const row of STEP_ROWS) {
    const relevant = all.filter(c => row.ant(c));
    assert(relevant.length > 0, `row ${row.name}: no cell of the corpus exhibits it`);
    for (const c of relevant) assert(row.concl(c), `row ${row.name}: a cell of the corpus breaks it`);
    rowRuns += 1;
  }
  assert.equal(rowRuns, STEP_ROWS.length, 'every step row was run');
  const statics = staticProperties(corpus);
  assert.equal(Object.keys(statics).length, STATIC_ROWS.length);
  for (const [name, r] of Object.entries(statics)) assert(r.holds, `static ${name}`);
  console.log(execFileSync(process.execPath, [join(HERE, 'oobi-board-build.mjs'), '--check'], { encoding: 'utf8' }).trim());
  const page = read('oobi-board.html');
  console.log(JSON.stringify(checkPage(page)));
  if (process.argv.includes('--selftest')) await selftest(page);
  console.log(JSON.stringify({ ok: true, stories: stories.length, rows: THEOREM_NAMES.length, stepRows: STEP_ROWS.length, staticRows: STATIC_ROWS.length, cells: all.length, boundaries, exhibited: coverage.exhibited }));
} catch (error) { console.error(error.stack); process.exitCode = 1; }
