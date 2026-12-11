#!/usr/bin/env node
/* Stories, guarantees, refusal reconciliation, the page and the self-test controls for the
 * witness board. The separate trace gate performs fresh Lean generation and cold-copy replay. */
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, writeFileSync, mkdtempSync, cpSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { HERE, ROOT } from './witness-board-corpus.mjs';
import * as Core from './witness-board-core.mjs';
import * as Props from './witness-board-properties.mjs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';

const { REFUSALS, REFUSAL_NAMES, checkScenario, stepFn, equal, canonical } = Core;
const { STEP_ROWS, STATIC_ROWS, THEOREM_NAMES, stepProperties, staticProperties, realOracle, allCells } = Props;
const read = name => readFileSync(join(HERE, name), 'utf8');
const readRoot = name => readFileSync(join(ROOT, name), 'utf8');

export function loadStories() {
  const dir = join(HERE, 'witness-board-scenarios');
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

const SITES = {
  alreadyOnBoard: { decl: 'stepFn', text: 'if (b.get k).isSome then .error .alreadyOnBoard' },
  notOnBoard: { decl: 'stepFn', text: '| none => .error .notOnBoard' },
  badSignature: { decl: 'recordRefusal', text: 'if ev.verifies k r = false then some .badSignature' },
  otherWitness: { decl: 'recordRefusal', text: 'else if witnessId k ≠ some r.eid then some .otherWitness' },
  malformedDate: { decl: 'recordRefusal', text: 'else if (parseDt r.dt).isNone then some .malformedDate' },
  notNewer: { decl: 'stepFn', text: 'else .error .notNewer' },
};

export function declarationBody(source, name) {
  const start = source.search(new RegExp(`^def ${name}\\b`, 'm'));
  assert(start >= 0, 'declaration not found: ' + name);
  const rest = source.slice(start + 1);
  const next = rest.search(/^(?:\/--|def |structure |inductive |theorem |end )/m);
  return source.slice(start, next < 0 ? source.length : start + 1 + next);
}

export function reconcileRefusals(source, names = REFUSALS, sites = SITES) {
  const problems = [];
  const inductive = source.match(/inductive Refusal where\n([\s\S]*?)\n  deriving/)?.[1] ?? '';
  const constructors = [...inductive.matchAll(/\| (\w+)/g)].map(m => m[1]);
  const nameDef = source.match(/def Refusal\.name : Refusal → String\n([\s\S]*?)\n\n/)?.[1] ?? '';
  const leanNames = Object.fromEntries([...nameDef.matchAll(/\| \.(\w+) => "([^"]+)"/g)].map(m => [m[1], m[2]]));
  if (!equal(Object.keys(names).sort(), constructors.sort())) problems.push('refusal constructors differ from the table');
  for (const [k, v] of Object.entries(names)) if (leanNames[k] !== v) problems.push(`refusal name ${k}: lean ${leanNames[k]} table ${v}`);
  for (const [k, site] of Object.entries(sites)) {
    if (!declarationBody(source, site.decl).includes(site.text)) problems.push(`guard text of ${k} not found in ${site.decl}`);
  }
  for (const decl of ['stepFn', 'recordRefusal']) {
    const body = declarationBody(source, decl);
    const used = [...body.matchAll(/(?:\.error|some) \.(\w+)/g)].map(m => m[1]);
    const claimed = Object.entries(sites).filter(([, s]) => s.decl === decl).map(([k]) => k);
    const rest = used.filter(u => !claimed.includes(u));
    if (rest.length) problems.push(`${decl} refuses with unclaimed names: ${rest.join(', ')}`);
    const dupes = used.filter((u, i) => used.indexOf(u) !== i);
    if (dupes.length) problems.push(`${decl} refuses twice with ${dupes.join(', ')}`);
  }
  return problems;
}

function checkClauses(stories, theorems) {
  const problems = [];
  const seen = new Set();
  for (const sc of stories) {
    if (!sc.clauses?.length) problems.push(`story ${sc.id}: no clauses`);
    for (const c of sc.clauses ?? []) {
      if (seen.has(c.id)) problems.push(`duplicate clause id ${c.id}`);
      seen.add(c.id);
      if (!c.id.startsWith(sc.slug + '.')) problems.push(`clause ${c.id} is not named for story ${sc.slug}`);
      const t = c.tie;
      if (t.theorem !== undefined && !theorems.includes(t.theorem)) problems.push(`clause ${c.id}: no declaration ${t.theorem}`);
      if (t.refusal !== undefined) {
        if (!REFUSAL_NAMES.includes(t.refusal)) problems.push(`clause ${c.id}: unknown refusal ${t.refusal}`);
        else if (![...sc.steps, ...sc.forks.flatMap(f => f.steps)].some(s => s.expect.refused === t.refusal)) problems.push(`clause ${c.id}: the story never refuses ${t.refusal}`);
      }
      if (t.step !== undefined && !(t.step >= 0 && t.step < sc.steps.length)) problems.push(`clause ${c.id}: no step ${t.step}`);
      if (t.theorem === undefined && t.refusal === undefined && t.step === undefined) problems.push(`clause ${c.id}: no tie`);
    }
  }
  return problems;
}

function storyCoverage(stories, corpus) {
  const exhibited = new Set();
  for (const story of corpus.stories) for (const cell of [...story.cells, ...story.forks.flatMap(f => f.cells)])
    for (const [name, r] of Object.entries(stepProperties(cell))) if (r.exhibited) exhibited.add(name);
  const missing = STEP_ROWS.map(r => r.name).filter(n => !exhibited.has(n));
  const refused = new Set(stories.flatMap(sc => [...sc.steps, ...sc.forks.flatMap(f => f.steps)]).map(s => s.expect.refused).filter(Boolean));
  const unseen = REFUSAL_NAMES.filter(n => !refused.has(n));
  return { exhibited: exhibited.size, missing, unseen };
}

function storiesAgreeWithCorpus(stories, corpus) {
  const problems = [];
  for (const sc of stories) {
    const story = corpus.stories.find(s => s.id === sc.id);
    if (!story) { problems.push(`story ${sc.id}: absent from the corpus`); continue; }
    if (story.cells.length !== sc.steps.length) problems.push(`story ${sc.id}: ${story.cells.length} cells for ${sc.steps.length} steps`);
    sc.steps.forEach((step, i) => { if (!equal(story.cells[i]?.action, step.action)) problems.push(`story ${sc.id}/${i}: action differs from the corpus`); });
    for (const fork of sc.forks) {
      const f = story.forks.find(x => x.id === fork.id);
      if (!f) { problems.push(`story ${sc.id}/${fork.id}: absent from the corpus`); continue; }
      if (f.cells.length !== fork.steps.length) problems.push(`story ${sc.id}/${fork.id}: cell count`);
    }
  }
  return problems;
}

export function checkBoundaries() {
  const bad = [
    () => stepFn('x', [], { kind: 'enter', key: 'k', record: {} }),
    () => stepFn([], [{ key: 'k' }], { kind: 'enter', key: 'k', record: { dt: '', eid: '', scheme: '', signature: '', url: '' } }),
    () => stepFn([], [], { kind: 'remove', key: 'k', record: { dt: '', eid: '', scheme: '', signature: '', url: '' } }),
    () => stepFn([], [], { kind: 'enter', key: 5, record: { dt: '', eid: '', scheme: '', signature: '', url: '' } }),
    () => stepFn([], [], { kind: 'enter', key: 'k', record: { dt: 1, eid: '', scheme: '', signature: '', url: '' } }),
    () => stepFn([], [], { kind: 'enter', key: 'k', record: { dt: '', eid: '', scheme: '', signature: '', url: '', extra: 1 } }),
  ];
  bad.forEach((f, i) => assert.throws(f, /invalid-input/, `boundary ${i}`));
  const wellFormedRefusal = stepFn([], [], { kind: 'update', key: 'k', record: { dt: '', eid: '', scheme: '', signature: '', url: '' } });
  assert.deepEqual(wellFormedRefusal, { error: REFUSALS.notOnBoard });
  const extremes = { '9999-12-31T23:59:59.999999-23:59': '253402387199999999'.length, '0000-01-01T00:00:00.000000+23:59': 0 };
  for (const [text, len] of Object.entries(extremes)) assert(Core.instantText(text) !== null && (len === 0 || Core.instantText(text).length >= 17), text);
  assert.equal(Core.instantText('0000-01-01T00:00:00.000000+01:00'), '-3600000000');
  assert.equal(Core.instantText('9999-12-31T23:59:59.999999+00:00'), String(Core.instantOf('9999-12-31T23:59:59.999999+00:00')));
  assert(Core.instantOf('9999-12-31T23:59:59.999999-23:59') > BigInt(Number.MAX_SAFE_INTEGER), 'instants exceed the exact Number range and stay exact');
  return 6;
}

const fabOracles = {
  unix_epoch_is_719528_days: o => ({ ...o, instantOf: t => { const i = o.instantOf(t); return i === null ? null : i + 1n; } }),
  one_instant_at_two_offsets: o => ({ ...o, instantOf: t => { const d = o.parseDt(t); return d === null ? null : o.instantOf(t.slice(0, 26) + '+00:00') ; } }),
  text_order_and_instant_order_disagree: o => ({ ...o, instantOf: t => { const d = o.parseDt(t); return d === null ? null : o.instantOf(t.slice(0, 26) + '+00:00'); } }),
  text_order_is_instant_order_at_utc: o => ({ ...o, instantOf: t => { const i = o.instantOf(t); return i === null ? null : -i; } }),
  parsed_date_is_in_range: [o => ({ ...o, parseDt: t => (t.includes('-13-') ? { month: 13, day: 1, hour: 0, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0, negative: false, year: 2026 } : o.parseDt(t)) }),
    o => ({ ...o, parseDt: t => (t.startsWith('2026-04-31') ? { month: 4, day: 31, hour: 10, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0, negative: false, year: 2026 } : o.parseDt(t)) }),
    o => ({ ...o, parseDt: t => (t.startsWith('2026-02-29') ? { month: 2, day: 29, hour: 10, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0, negative: false, year: 2026 } : o.parseDt(t)) })],
  every_range_check_refuses: o => ({ ...o, parseDt: t => o.parseDt(t) ?? { year: 1, month: 1, day: 1, hour: 0, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0, negative: false } }),
  every_other_form_is_malformed: o => ({ ...o, parseDt: t => o.parseDt(t) ?? { year: 1, month: 1, day: 1, hour: 0, minute: 0, second: 0, micro: 0, offsetHour: 0, offsetMinute: 0, negative: false } }),
  every_refusal_name_is_reachable: o => ({ ...o, refusalsSeen: new Set([...o.refusalsSeen].filter(n => n !== 'not newer')) }),
  refusal_names_are_distinct: o => ({ ...o, refusalNames: [...o.refusalNames.slice(1), o.refusalNames[1]] }),
  witness_identifier_round_trips: o => ({ ...o, keyOfId: id => { const k = o.keyOfId(id); return k === null ? null : k.replace(/^./, c => (c === 'f' ? '0' : 'f')); } }),
  observed_witness_identifiers_round_trip: o => ({ ...o, witnessId: k => { const id = o.witnessId(k); return id === null ? null : 'D' + id.slice(1); } }),
  key_text_that_is_not_32_hex_bytes_has_no_identifier: o => ({ ...o, witnessId: k => o.witnessId(k) ?? 'Bx' }),
};

export function checkPage(html, exhaustive = true) {
  const w = createWindow(html, { search: '?selftest=1' }), d = w.document, $ = id => d.getElementById(id), WB = w.WB;
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  assert(w.__selftest?.ok, 'page selftest: ' + JSON.stringify(w.__selftest));
  assert(/^PASS/.test(d.title ?? w.document.title ?? ''), 'page title');
  for (const id of read('witness-board-page-ids.txt').trim().split('\n')) assert($(id), 'missing page id ' + id);
  assert.equal(html.match(/<style>([\s\S]*?)<\/style>/)[1].trim(), read('page-template/page.css').trim(), 'shared stylesheet changed');
  const pick = id => { $('story-picker').value = String(id); $('story-picker').dispatchEvent(new w.Event('change')); };
  const stories = WB.SCENARIOS;
  if (exhaustive) for (const sc of stories) {
    pick(sc.id);
    assert.equal(WB.app.story.id, sc.id, `story ${sc.id}: the picker did not switch`);
    const expectedNodes = 1 + sc.steps.length + sc.forks.reduce((n, f) => n + f.steps.length, 0);
    assert.equal($('tree').querySelectorAll('.node').length, expectedNodes, `story ${sc.id}: node census`);
    assert(d.querySelector('#tree .node.here'), 'cursor ring');
    for (const node of WB.app.nodes) {
      d.querySelector(`#tree .node[data-node="${node.id}"]`).dispatchEvent(new w.Event('click'));
      assert.equal(WB.app.cursor, node.id, 'tree click');
      { const trs = d.querySelectorAll('#board-table tr').length, want = node.session.board.length; assert.equal(want ? trs - 1 : trs, want, `story ${sc.id}/${node.id}: board rows`); }
      assert(!d.querySelector('#ledger .broken'), `story ${sc.id}/${node.id}: a guarantee is broken`);
      if (node.record) assert(/agrees/.test($('narration').textContent), `story ${sc.id}/${node.id}: the Lean verdict`);
    }
  }
  pick(1);
  $('hist-last').click();
  assert(WB.app.cursor !== 0, 'last');
  $('hist-first').click();
  assert.equal(WB.app.cursor, 0);
  $('hist-next').click(); $('hist-prev').click();
  $('scrub').value = '2'; $('scrub').dispatchEvent(new w.Event('input'));
  assert.equal(WB.pathFromRoot(WB.app.cursor).indexOf(WB.app.cursor), 2, 'scrub');
  $('btn-play').click(); $('btn-play').click();
  assert.equal(WB.app.playing, false, 'play stops');
  $('btn-reset').click();
  assert.equal(WB.app.nodes.length, 1);
  assert.equal($('story-picker').value, 'free');
  $('act-load').value = '0'; $('act-load').dispatchEvent(new w.Event('change'));
  assert(/^B/.test($('act-eid').value), 'observed record loaded');
  $('act-signer').value = 'none'; $('act-signer').dispatchEvent(new w.Event('change'));
  assert(/signature does not verify/.test($('act-verdict').textContent), 'an unsigned record is refused');
  $('act-kind').value = 'update'; $('act-kind').dispatchEvent(new w.Event('change'));
  $('act-signer').value = 'own'; $('act-signer').dispatchEvent(new w.Event('change'));
  $('act-submit').click();
  assert.equal(WB.node(WB.app.cursor).record?.result.error, 'not on board', 'an update of an absent key is refused');
  $('act-kind').value = 'enter'; $('act-kind').dispatchEvent(new w.Event('change'));
  $('act-signer').value = 'other'; $('act-signer').dispatchEvent(new w.Event('change'));
  assert(/signature does not verify/.test($('act-verdict').textContent), 'the choice "made by another key" is what is evaluated, whatever was tried before');
  $('act-submit').click();
  assert.equal(WB.node(WB.app.cursor).record.result.error, 'signature does not verify', 'submitting with another key signature is refused');
  assert.equal(WB.cur().board.length, 0);
  $('act-signer').value = 'own'; $('act-signer').dispatchEvent(new w.Event('change'));
  assert(/would be accepted/.test($('act-verdict').textContent), 'a signed record of a new key');
  $('act-submit').click();
  assert.equal(WB.cur().board.length, 1, 'enter accepted');
  $('act-kind').value = 'update'; $('act-kind').dispatchEvent(new w.Event('change'));
  $('act-dt').value = '2000-01-01T00:00:00.000000+00:00'; $('act-dt').dispatchEvent(new w.Event('input'));
  assert(/not newer/.test($('act-verdict').textContent), 'an older dt is refused');
  $('act-dt').value = '2999-01-01T00:00:00.000000+00:00'; $('act-dt').dispatchEvent(new w.Event('input'));
  assert(/instant/.test($('act-why').textContent), 'the instant is shown');
  $('act-submit').click();
  assert(WB.node(WB.app.cursor).record.result.ok, 'a later instant signed by the key replaces the entry');
  assert.equal(WB.cur().board[0].record.dt, '2999-01-01T00:00:00.000000+00:00', 'the entry now holds the later record');
  $('dt-input').value = '2026-12-11T09:30:00.000000-04:00'; $('dt-input').dispatchEvent(new w.Event('input'));
  $('dt-other').value = '2026-12-11T10:00:00.000000+00:00'; $('dt-other').dispatchEvent(new w.Event('input'));
  assert(/disagree/.test($('dt-verdict').textContent), 'text and instant orders disagree');
  $('dt-input').value = '2026-12-11t09:30:00.000000-04:00'; $('dt-input').dispatchEvent(new w.Event('input'));
  assert(/malformed/.test($('dt-readout').textContent), 'a malformed text is named');
  const theme = d.documentElement.dataset.theme;
  $('btn-theme').click();
  assert.notEqual(d.documentElement.dataset.theme, theme);
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  return { stories: stories.length, controls: 'picker/tree/playbar/form/dates/theme' };
}

const parseTexts = c => Core.parseDt(c.board[0].record.dt) !== null && Core.parseDt(c.action.record.dt) !== null;

function selftest(page) {
  const corpus = JSON.parse(read('witness-board-corpus.json'));
  const cells = allCells(corpus);
  const temp = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'witness-board-scenario-'));
  console.log('Preserved checker control: ' + temp);
  const names = THEOREM_NAMES;
  const goals = goalsTheorems(readRoot('lean/CardanoKeri/WitnessBoardGoals.lean'));
  assert(checkRowNames(goals, names).length === 0);
  assert(checkRowNames(goals.slice(1), names).some(p => /row naming no declaration/.test(p)), 'a deleted declaration is seen');
  assert(checkRowNames(goals, names.slice(1)).some(p => /declaration without a row/.test(p)), 'a deleted row is seen');
  assert(checkRowNames(goals, [...names.slice(1), 'renamed_row']).length === 2, 'a renamed row is seen');
  assert(checkRowNames(goals, [...names, names[0]]).some(p => /twice/.test(p)), 'a duplicated row is seen');
  for (const row of STEP_ROWS) {
    const exhibiting = cells.filter(c => row.ant(c));
    assert(exhibiting.length, `row ${row.name}: no exhibiting cell`);
    assert(exhibiting.every(c => row.concl(c)), `row ${row.name}: a real cell does not hold`);
    assert(exhibiting.some(c => { const lie = row.fab(c); return row.ant(lie) && !row.concl(lie); }), `row ${row.name}: the fabricated violation is not caught`);
  }
  const accepted = cells.find(c => c.action.kind === 'update' && c.result.ok && c.board.length === 1 && parseTexts(c));
  assert(accepted, 'an accepted update over one entry');
  const noInstant = { ...accepted, board: [{ key: accepted.board[0].key, record: { ...accepted.board[0].record, dt: 'garbage' } }] };
  for (const name of ['accepted_update_is_valid_and_later', 'every_accepted_step_is_a_guarded_case']) {
    const row = STEP_ROWS.find(r => r.name === name);
    assert(row.ant(noInstant) && !row.concl(noInstant), `row ${name}: an acceptance over a current record with no instant is not caught`);
  }
  const real = realOracle(corpus);
  for (const row of STATIC_ROWS) {
    const fabs = [].concat(fabOracles[row.name] ?? []);
    assert(fabs.length, `static row ${row.name}: no fabricated control`);
    assert(row.check(real).holds, `static row ${row.name}: real oracle`);
    fabs.forEach((fab, i) => assert(!row.check(fab(real)).holds, `static row ${row.name}: fabricated violation ${i} is not caught`));
  }
  const source = readRoot('lean/CardanoKeri/WitnessBoard.lean');
  assert.equal(reconcileRefusals(source).length, 0);
  const edit = (a, b) => { assert(source.includes(a), 'needle ' + a); return source.replace(a, b); };
  assert(reconcileRefusals(edit('then some .badSignature', 'then some .badSignatures')).length > 0, 'a renamed guard is seen');
  assert(reconcileRefusals(edit('else .error .notNewer', 'else .error .notNewer\n          | none => .error .notNewer')).length > 0, 'an extra site is seen');
  assert(reconcileRefusals(edit('"not newer"', '"stale"')).length > 0, 'a renamed refusal text is seen');
  assert(reconcileRefusals(edit('(parseDt r.dt).isNone', '(parseDt r.dt).isSome')).length > 0, 'an edited conjunct is seen');
  const stories = loadStories();
  const clauseTheorems = goals;
  assert.equal(checkClauses(stories, clauseTheorems).length, 0);
  const mut = structuredClone(stories);
  mut[0].clauses[0].tie = { theorem: 'no_such_theorem' };
  assert(checkClauses(mut, clauseTheorems).some(p => /no declaration/.test(p)), 'a re-anchored clause is seen');
  const dup = structuredClone(stories);
  dup[1].clauses[0].id = dup[0].clauses[0].id;
  assert(checkClauses(dup, clauseTheorems).some(p => /duplicate|not named/.test(p)), 'a duplicate clause is seen');
  const wrongStory = structuredClone(stories[2]);
  wrongStory.steps[2].expect = { ok: true };
  assert(!checkScenario(wrongStory).ok, 'a wrong expectation is seen');
  assert(storyCoverage(stories.map(s => ({ ...s, steps: s.steps.map(x => ({ ...x, expect: { ok: true } })), forks: [] })), corpus).unseen.length === 6, 'a refusal never asserted is seen');
  assert.throws(() => checkPage(page.replace('id="hist-next"', 'id="removed-next"'), false), /null|missing page id/, 'missing player control');
  const handler = "$('act-submit').addEventListener('click', submitPending);";
  assert(page.includes(handler), 'submit mutation target');
  assert.throws(() => checkPage(page.replace(handler, "$('act-submit').addEventListener('click', () => {});"), false), /absent key is refused/, 'disabled submit control');
  const picker = "picker.addEventListener('change', () => {";
  assert(page.includes(picker), 'picker mutation target');
  assert.throws(() => checkPage(page.replace(picker, "picker.addEventListener('change', () => { return;"), true), /story|picker|ring|census/i, 'dead story picker');
  const copy = join(temp, 'properties');
  cpSync(HERE, copy, { recursive: true, filter: src => !/witness-board\.html$|registry|checkpoint-simulator\.html|\.json$/.test(src) || /witness-board/.test(src) || /page-template/.test(src) });
  const path = join(copy, 'witness-board-properties.mjs'), text = readFileSync(path, 'utf8');
  const needle = "concl: c => c.result.error === REFUSALS.notNewer, fab: flipOk },";
  assert(text.includes(needle), 'property mutation target');
  writeFileSync(path, text.replace(needle, "concl: c => true, fab: flipOk },"));
  const control = execFileSync(process.execPath, ['--input-type=module', '-e', `import('${path}').then(async p => { const g = await import('${join(HERE, 'witness-board-corpus.mjs')}'); const rows = p.STEP_ROWS.filter(r => r.name === 'older_or_same_instant_refused'); const cell = ${JSON.stringify(cells.find(c => STEP_ROWS.find(r => r.name === 'older_or_same_instant_refused').ant(c)))}; const lie = rows[0].fab(cell); console.log(JSON.stringify({ holds: rows[0].concl(lie) })); })`], { encoding: 'utf8' });
  assert.equal(JSON.parse(control.trim().split('\n').pop()).holds, true, 'the lying property accepts the fabricated violation');
  writeFileSync(join(temp, 'lying-property.log'), control);
  console.log(`${STEP_ROWS.length} step rows and ${STATIC_ROWS.length} static rows each caught a fabricated violation; refusal reconciliation, clause ties, row names and three page controls detected; a lying property is visible to the control.`);
}

try {
  const corpus = JSON.parse(read('witness-board-corpus.json'));
  const stories = loadStories();
  const goals = goalsTheorems(readRoot('lean/CardanoKeri/WitnessBoardGoals.lean'));
  const rowProblems = checkRowNames(goals, THEOREM_NAMES);
  assert.deepEqual(rowProblems, [], rowProblems.join('; '));
  assert.equal(stories.length, 10);
  for (const sc of stories) { const r = checkScenario(sc); assert(r.ok, r.problems.join('; ')); }
  const agreement = storiesAgreeWithCorpus(stories, corpus);
  assert.deepEqual(agreement, [], agreement.join('; '));
  const clauseProblems = checkClauses(stories, goals);
  assert.deepEqual(clauseProblems, [], clauseProblems.join('; '));
  const reconcile = reconcileRefusals(readRoot('lean/CardanoKeri/WitnessBoard.lean'));
  assert.deepEqual(reconcile, [], reconcile.join('; '));
  const coverage = storyCoverage(stories, corpus);
  assert.deepEqual(coverage.missing, [], 'rows no story exhibits: ' + coverage.missing.join(', '));
  assert.deepEqual(coverage.unseen, [], 'refusal names no story asserts: ' + coverage.unseen.join(', '));
  const boundaries = checkBoundaries();
  const statics = staticProperties(realOracle(corpus));
  for (const [name, r] of Object.entries(statics)) assert(r.exhibited && r.holds, `static ${name}`);
  console.log(execFileSync(process.execPath, [join(HERE, 'witness-board-build.mjs'), '--check'], { encoding: 'utf8' }).trim());
  const page = read('witness-board.html');
  console.log(JSON.stringify(checkPage(page)));
  if (process.argv.includes('--selftest')) selftest(page);
  console.log(JSON.stringify({ ok: true, stories: stories.length, rows: THEOREM_NAMES.length, stepRows: STEP_ROWS.length, staticRows: STATIC_ROWS.length, boundaries, exhibited: coverage.exhibited }));
} catch (error) { console.error(error.stack); process.exitCode = 1; }
