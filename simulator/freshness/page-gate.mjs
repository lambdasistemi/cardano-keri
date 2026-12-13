#!/usr/bin/env node
/*
 * page-gate.mjs — drives the built page in the minimal DOM and clicks every control, requiring a visible effect from each:
 * a dead control, an exception swallowed by a listener, a missing id or a stale build is red.
 *
 *   node page-gate.mjs             build check, smoke of every control, ?selftest=1 must PASS
 *   node page-gate.mjs --selftest  each seeded fault (a control unwired, an exception thrown, a panel removed, a stale build) is red
 */
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { createWindow } from './minidom.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const PAGE = join(HERE, '..', '..', 'docs', 'simulator', 'freshness', 'index.html');
const IDS = ['slot-now', 'slot-input', 'slot-plus1', 'slot-plusw', 'slot-msg', 'btn-theme', 'btn-reset', 'hud', 'toast', 'stage', 'story-picker', 'story-goal', 'tree-wrap', 'tree', 'playbar',
  'hist-first', 'hist-prev', 'btn-play', 'hist-next', 'hist-last', 'btn-coda', 'scrub', 'pos', 'where', 'challenge', 'pots', 'hub', 'pots-dl', 'narration', 'next-card', 'branches', 'next-moves',
  'act-form', 'act-fields', 'act-why', 'act-submit', 'act-cancel', 'refused-moves', 'refused-summary', 'refused-list', 'scene-drawer', 'scene', 'lamps', 'found', 'ledger', 'act-drawer', 'actors',
  'actor-blurb', 'manual-kind', 'manual-fields', 'manual-submit', 'manual-why', 'numbers-drawer', 'state-name', 'datum', 'bars', 'verdict', 'conjuncts', 'chart-drawer', 'value-chart',
  'money-drawer', 'balances', 'flows', 'about-drawer', 'selftest-out'];

export function smoke(html) {
  const out = [];
  const bad = (what) => out.push(what);
  let w;
  try { w = createWindow(html, { search: '?story=1' }); } catch (e) { return ['the page failed to load: ' + e.message]; }
  const d = w.document, $ = id => d.getElementById(id), Ev = w.Event || globalThis.Event;
  const ev = (el, t) => el.dispatchEvent(new w.Event(t));
  const errs = () => w.__errors.map(e => String(e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e));
  for (const id of IDS) if (!$(id)) bad('the page has no #' + id);
  if (out.length) return out;
  if (w.__errors.length) bad('the page raised on load: ' + errs()[0]);
  const F = w.FRESHNESS;
  if (!F) return [...out, 'the page exposes no FRESHNESS handle'];
  const nodes = () => d.querySelectorAll('#tree .node').length;
  const cur = () => F.app().cur;
  const check = (name, cond) => { if (!cond) bad('control ' + name + ' has no visible effect'); };
  // every button drawn has a click handler: a handler moved to another event leaves a button that looks alive and is not
  const deadButtons = where => { for (const b of d.querySelectorAll('button')) if (!(b._listeners.get('click') || []).length && !b.disabled) bad('the button "' + (b.id || (b.textContent || '').trim().slice(0, 30)) + '" (' + where + ') has no click handler'); };
  deadButtons('on load');
  // the picker
  const opts = $('story-picker').querySelectorAll('option');
  if (opts.length !== F.STORIES.length + 1) bad(`the picker has ${opts.length} options, expected ${F.STORIES.length + 1}`);
  for (const o of opts) {
    $('story-picker').value = o.value; ev($('story-picker'), 'change');
    if (!nodes() || $('story-goal').textContent === '') bad(`story ${o.value}: nothing drawn`);
    if (!d.querySelectorAll('#next-moves .act').length && o.value !== '__free') { /* a story may end where nothing moves */ }
    if (w.__errors.length) { bad(`story ${o.value} raised: ${errs()[0]}`); break; }
  }
  $('story-picker').value = F.STORIES[0].story; ev($('story-picker'), 'change');
  const n0 = nodes();
  // the coda: from the story's point, the button plays on past it
  let codas = 0;
  try {
    for (const st of F.STORIES) {
      F.startStory(st.story);
      const pn = F.app().nodes.get(F.app().trunk[F.app().punch]);
      if (!pn || !pn.last) continue;
      codas++;
      F.goTo(pn.id, { quiet: true }); check('the coda button is offered at the point of ' + st.story, $('btn-coda').classList.contains('on'));
      $('btn-coda').click(); check('what fails after › in ' + st.story, F.app().playing || F.app().cur !== pn.id); if (F.app().playing) $('btn-play').click();
      if (codas >= 3) break;
    }
    if (!codas) bad('no story has anything after its point: the coda was not exercised');
    F.startStory(F.STORIES[0].story);
  } catch (e) { bad('the page raised while its stories were played: ' + String(e && e.message)); return out; }
  deadButtons('in the first story');
  // the play bar
  $('hist-last').click(); const endId = cur(); check('⇥', !$('hist-last').disabled === false);
  $('hist-first').click(); check('⇤', cur() === F.app().root.id);
  $('hist-next').click(); check('›', cur() !== F.app().root.id);
  $('hist-prev').click(); check('‹', cur() === F.app().root.id);
  $('scrub').value = '2'; ev($('scrub'), 'input'); check('the scrubber', F.app().nodes.get(cur()).session.steps.length === 2);
  $('btn-play').click(); check('▶', F.app().playing || cur() !== F.app().root.id); if (F.app().playing) $('btn-play').click(); check('❚❚', !F.app().playing);
  // the tree
  const treeNode = d.querySelector('#tree .node[data-id="' + endId + '"]'); if (treeNode) treeNode.dispatchEvent(new w.Event('click')); check('a node of the tree', !!treeNode && cur() === endId);
  // the continuations and the moves
  $('hist-first').click();
  const br = d.querySelectorAll('#branches .branch'); if (br.length) { br[0].click(); check('a continuation', cur() !== F.app().root.id); }
  $('hist-last').click();
  $('btn-reset').click(); check('Reset', nodes() === n0 && cur() === F.app().root.id);
  const before = F.app().nodes.size, act = d.querySelector('#next-moves .act[data-kind="tick"]');
  if (!act) bad('no move is offered from the start of the first story');
  else { act.click(); check('a move', F.app().nodes.size > before || cur() !== F.app().root.id); }
  const edit = d.querySelector('#next-moves .act-edit');
  if (edit) { edit.click(); check('✎', !$('act-form').hidden && $('act-fields').querySelectorAll('input').length > 0); $('act-cancel').click(); check('Cancel', $('act-form').hidden); edit.click(); const sz = F.app().nodes.size; $('act-submit').click(); check('Submit', $('act-form').hidden && F.app().nodes.size >= sz); }
  // "Submit at this time" plays the move with the numbers typed: a tick of 7 moves the clock by 7
  { F.startStory('__free'); const tickCard = d.querySelector('#next-moves .act[data-kind="tick"]'); const ed = tickCard && tickCard.nextSibling;
    if (!ed || !ed.classList.contains('act-edit')) bad('free play offers no tick to edit'); else { ed.click(); const inp = $('act-fields').querySelector('[data-key="by_"]'); inp.value = '7'; ev(inp, 'input'); const t0 = Number($('slot-now').textContent), c0 = F.app().cur; $('act-submit').click();
      check('Submit at this time plays the move typed', Number($('slot-now').textContent) === t0 + 7 && F.app().cur !== c0); } }
  // the party of an open move form follows the actor clicked: in the composer and in the inline form, by a pill, a move card and a figure of the scene
  { F.startStory('__free'); $('manual-kind').value = 'query'; ev($('manual-kind'), 'change');
    const party = () => $('manual-fields').querySelector('select[data-key="party"]').value;
    d.querySelector('#actors .actor[data-actor="hunter"]').click(); check('the composer shows the hunter', party() === 'hunter');
    d.querySelector('#scene [data-obj="actor"][data-key="attacker"]').dispatchEvent(new w.Event('click')); check('a figure of the scene sets the party of the composer', party() === 'attacker');
    d.querySelector('#actors .actor[data-actor="hunter"]').click(); d.querySelector('#actors .actor[data-actor="attacker"]').click(); check('a pill sets the party of the composer', party() === 'attacker');
    d.querySelector('#actors .actor[data-actor="hunter"]').click(); const card = d.querySelector('#next-moves .mover .actor[data-actor="attacker"]'); if (card) { card.click(); check('a move card sets the party of the composer', party() === 'attacker'); }
    const q = d.querySelector('#next-moves .act[data-kind="query"]'); if (q) { d.querySelector('#actors .actor[data-actor="hunter"]').click(); const e2 = d.querySelector('#next-moves .act[data-kind="query"] + .act-edit'); if (e2) { e2.click(); d.querySelector('#actors .actor[data-actor="attacker"]').click(); const ps = $('act-fields').querySelector('select[data-key="party"]'); check('the inline form follows the actor too', !ps || ps.value === 'attacker'); $('act-cancel').click(); } } }
  F.startStory(F.STORIES[0].story);
  const unfold = $('unfold'); if (unfold) { unfold.click(); check('show all', d.querySelectorAll('#next-moves .mover:not(.folded)').length >= 2); }
  const pill = d.querySelector('#next-moves .mover .actor[data-actor="attacker"]'); if (pill) { pill.click(); check('an actor card', F.app().actor === 'attacker'); }
  // time
  const s0 = F.app().nodes.get(cur()).session.steps.length; $('slot-plus1').click(); check('+1', F.app().nodes.get(cur()).session.steps.length === s0 + 1);
  $('slot-plusw').click(); check('+window', F.app().nodes.get(cur()).session.steps.length === s0 + 2);
  const nowv = Number($('slot-now').textContent); $('slot-input').value = String(nowv + 3); ev($('slot-input'), 'change'); check('the time box', Number($('slot-now').textContent) === nowv + 3);
  $('slot-input').value = '0'; ev($('slot-input'), 'change'); check('time does not run back', $('slot-msg').textContent !== '');
  // the manual composer
  const kinds = $('manual-kind').querySelectorAll('option'); check('the move list', kinds.length === 19);
  for (const k of kinds) {
    $('manual-kind').value = k.value; ev($('manual-kind'), 'change');
    if (!$('manual-fields').querySelectorAll('[data-key]').length && !['settle', 'lift'].includes(k.value) === false) { /* settle, lift carry only a party */ }
    const n = F.app().nodes.size; $('manual-submit').click();
    if (F.app().nodes.size !== n + 1 && F.app().nodes.get(cur()).children.length === 0 && $('manual-why').textContent === '') bad('manual move ' + k.value + ' had no effect');
    if (w.__errors.length) { bad('manual move ' + k.value + ' raised: ' + errs()[0]); break; }
  }
  // the actors, the theme, the drawers, the lamps
  d.querySelector('#actors .actor[data-actor="controller"]').click(); check('an actor pill', F.app().actor === 'controller' && $('actor-blurb').textContent.includes('Alice'));
  const t0 = d.documentElement.dataset.theme; $('btn-theme').click(); check('the theme', d.documentElement.dataset.theme !== t0 && !!d.documentElement.dataset.theme);
  for (const id of ['act-drawer', 'numbers-drawer', 'chart-drawer', 'money-drawer', 'about-drawer', 'scene-drawer', 'pots', 'refused-moves']) { const el = $(id); el.open = true; ev(el, 'toggle'); }
  check('the lamps', d.querySelectorAll('#ledger .thm').length === F.LAMPS.length && d.querySelectorAll('#ledger .thm-row').length === F.TH.length);
  check('the scene', ['checkpoint', 'log', 'validator', 'wallet', 'consumers'].every(k => d.querySelector('#scene [data-obj="' + k + '"]')) && d.querySelectorAll('#scene [data-obj="actor"]').length === 3);
  check('the numbers', d.querySelectorAll('#datum > div').length >= 15 && $('state-name').textContent !== '');
  check('the hub', d.querySelectorAll('#hub .room').length === 3);
  const c = d.querySelector('#scene [data-obj="actor"][data-key="hunter"]'); c.dispatchEvent(new w.Event('click')); check('an actor of the scene', F.app().actor === 'hunter');
  // a move past the exact domain: said in words, nothing played, no lamp turned, and the words go when the play moves on
  F.startStory('__free'); $('slot-input').value = String(Number.MAX_SAFE_INTEGER); ev($('slot-input'), 'change');
  const nFree = F.app().nodes.size; $('slot-plus1').click();
  check('a move past the exact domain is refused in words', /exact/.test($('slot-msg').textContent) && F.app().nodes.size === nFree && !d.querySelectorAll('.thm-row.broken').length);
  $('hist-first').click(); check('the words about the exact domain go with the next move of the play', $('slot-msg').textContent === '');
  // at the limit every other move is played, and no lamp turns red from the page's own arithmetic: the rows say "not evaluated"
  F.startStory('__free'); $('slot-input').value = String(Number.MAX_SAFE_INTEGER); ev($('slot-input'), 'change');
  for (const kind of ['serve', 'query', 'leak', 'setPublic']) {
    $('manual-kind').value = kind; ev($('manual-kind'), 'change'); const n = F.app().nodes.size; $('manual-submit').click();
    check('a ' + kind + ' at the limit of the exact domain is played, and breaks no lamp', F.app().nodes.size >= n && !d.querySelectorAll('.thm-row.broken').length);
  }
  check('the lamps say they are not evaluated at the limit', /not evaluated/.test($('found').textContent) || /not evaluated/.test($('ledger').textContent));
  deadButtons('after every move');
  if (w.__errors.length) bad('an exception was raised: ' + errs()[0]);
  return out;
}
function selftestOf(html) {
  const w = createWindow(html, { search: '?selftest=1' });
  const title = w.document.title, pre = (w.document.querySelector('#selftest-out') || {}).textContent || '';
  return { errors: w.__errors.map(String), title, pre };
}

async function main() {
  const html = readFileSync(PAGE, 'utf8');
  if (process.argv.includes('--selftest')) {
    const problems = [], scratch = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'freshness-page-'));
    if (smoke(html).length) problems.push('the production page is not green');
    const controls = [
      ['a control unwired (the theme button)', "$('btn-theme').addEventListener('click', () => {", "$('btn-theme').addEventListener('mouseover', () => {", 'theme'],
      ['a control unwired (‹)', "$('hist-prev').addEventListener('click'", "$('hist-prev').addEventListener('mouseover'", '‹'],
      ['a control unwired (what fails after ›)', "$('btn-coda').addEventListener('click'", "$('btn-coda').addEventListener('mouseover'", 'btn-coda'],
      ['a control unwired (the next button)', "$('hist-next').addEventListener('click'", "$('hist-next').addEventListener('mouseover'", 'hist-next'],
      ['every row of a step empty', 'if (!node.rows) node.rows = rowsAt(node.session, node.session.steps.length - 1, app.story.story !== FREE);', 'if (!node.rows) node.rows = {};', 'every step shows its pinned theorem rows', 'selftest'],
      ['a theorem checker thrown (tick_ok_iff)', "IFF('tick_ok_iff', 'tick', () => true,", "IFF('tick_ok_iff', 'tick', () => { throw Error('seeded row'); },", 'every theorem row holds', 'selftest'],
      ['rows evaluated at the limit of the exact domain', 'const tooBig = !outside && (bigNat(ctx.b) || bigNat(ctx.a) || bigNat(ctx.s));', 'const tooBig = false;', 'at the limit of the exact domain'],
      ['Submit at this time without its move', "app.pending = null; playMove(a); });", "app.pending = null; });", 'Submit at this time plays the move typed'],
      ['Submit at this time without its move (the page self-test)', "app.pending = null; playMove(a); });", "app.pending = null; });", 'plays the move with the numbers typed', 'selftest'],
      ['an actor click that leaves the party of the form alone', "if ([...sel.options].some(o => o.value === a)) sel.value = a;", "", 'sets the party'],
      ['an actor click that leaves the party of the form alone (the page self-test)', "if ([...sel.options].some(o => o.value === a)) sel.value = a;", "", 'follows the actor clicked', 'selftest'],
      ['a control unwired (+window)', "$('slot-plusw').addEventListener('click'", "$('slot-plusw').addEventListener('mouseover'", '+window'],
      ['a control unwired (Reset)', "$('btn-reset').addEventListener('click'", "$('btn-reset').addEventListener('mouseover'", 'Reset'],
      ['a control unwired (the move composer)', "$('manual-submit').addEventListener('click'", "$('manual-submit').addEventListener('mouseover'", 'manual move'],
      ['an exception in a renderer', 'function renderLedger() {', "function renderLedger() { throw new Error('seeded'); ", 'seeded'],
      ['a panel removed (the tree)', 'function renderTree() {', 'function renderTree() { return;', 'a node of the tree'],
      ['an id removed from the markup', '<div id="where"></div>', '<div id="were"></div>', 'no #where'],
      ['the scene without its checkpoint', "dataset: { obj: 'checkpoint', key: 'checkpoint' }", "dataset: { obj: 'cp', key: 'checkpoint' }", 'the scene'],
      ['a picker option missing', "sel.append(h('option', { value: FREE }, 'Free play: a fresh registration, every move yours'));", '', 'the picker has'],
    ];
    const viaSelftest = h => { const r = selftestOf(h); const lines = r.pre.split('\n').filter(l => /^FAIL/.test(l)); return /^PASS/.test(r.title) && !r.errors.length ? [] : [...lines, ...r.errors, r.title]; };
    for (const [name, needle, repl, want, via] of controls) {
      const n = html.split(needle).length - 1;
      if (n !== 1) { problems.push(`control ${name}: needle occurs ${n} times`); continue; }
      const got = via === 'selftest' ? viaSelftest(html.replace(needle, () => repl)) : smoke(html.replace(needle, () => repl));
      if (!got.length) problems.push(`control ${name}: stayed GREEN`);
      else if (!got.some(p => p.includes(want))) problems.push(`control ${name}: red for another reason (wanted "${want}"): ${got[0]}`);
      else console.log('  red as intended  ' + name);
    }
    // a stale build: the page differs from the build of its sources
    const stale = join(scratch, 'index.html'); writeFileSync(stale, html.replace('Checkpoint freshness · cardano-keri', 'Checkpoint freshness · stale'));
    let staleRed = false;
    try { execFileSync('node', [join(HERE, 'build.mjs'), '--check', '--out', stale], { stdio: 'pipe' }); } catch { staleRed = true; }
    if (!staleRed) problems.push('control a stale page: build --check stayed GREEN'); else console.log('  red as intended  a stale page');
    // the page's own self-test must fail when the core it embeds is wrong
    const wrong = html.replace("if (!(s.checkpoint < d.to && stateAt(s.kel, d.to))) refuse('notLaterEstablishment');", "if (!(stateAt(s.kel, d.to))) refuse('notLaterEstablishment');");
    const st = selftestOf(wrong);
    if (/^PASS/.test(st.title)) problems.push('control a wrong core inside the page: its self-test stayed PASS'); else console.log('  red as intended  the page self-test with a wrong core: ' + st.title);
    rmSync(scratch, { recursive: true, force: true });
    if (problems.length) { console.error('RED (selftest):\n  ' + problems.join('\n  ')); process.exit(1); }
    console.log('GREEN (selftest): every control red for its intended reason; production GREEN');
    return;
  }
  try { execFileSync('node', [join(HERE, 'build.mjs'), '--check'], { stdio: 'pipe' }); } catch (e) { console.error('RED: ' + String(e.stderr || e.message).trim()); process.exit(1); }
  const problems = smoke(html);
  const st = selftestOf(html);
  if (!/^PASS/.test(st.title) || /^FAIL/m.test(st.pre)) problems.push('the page self-test does not PASS: ' + st.title + ' ' + st.pre.split('\n').filter(l => /^FAIL/.test(l)).join(' | '));
  if (st.errors.length) problems.push('the self-test page raised: ' + st.errors[0]);
  if (problems.length) { console.error('RED:\n  ' + problems.slice(0, 20).join('\n  ')); process.exit(1); }
  console.log(`GREEN: page smoke (every control clicked, every story loaded, ${$count(html)} bytes) and ?selftest=1 ${st.title}`);
}
const $count = h => h.length;
if (import.meta.url === `file://${process.argv[1]}`) main();
