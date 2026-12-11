const { stepFn, parseDt, instantOf, instantText, renderAtOffset, witnessId, keyOfId, verifies, entryOf, canonical, equal, REFUSALS, checkCell, checkCorpus } = Core;
const { STEP_ROWS, STATIC_ROWS, stepProperties, staticProperties, realOracle, allCells } = Props;
const $ = id => document.getElementById(id);
function h(tag, attrs, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'dataset') for (const [dk, dv] of Object.entries(v)) el.dataset[dk] = dv;
    else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'hidden' || k === 'disabled' || k === 'selected' || k === 'open') { if (v) el.setAttribute(k, ''); }
    else el.setAttribute(k, String(v));
  }
  for (const c of kids.flat()) if (c !== null && c !== undefined && c !== false) el.append(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
  return el;
}
const SVGNS = 'http://www.w3.org/2000/svg';
function s(tag, attrs, ...kids) {
  const el = document.createElementNS(SVGNS, tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'dataset') for (const [dk, dv] of Object.entries(v)) el.setAttribute('data-' + dk, dv);
    else el.setAttribute(k, String(v));
  }
  for (const c of kids.flat()) if (c !== null && c !== undefined && c !== false) el.append(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
  return el;
}
const clear = el => { el.replaceChildren(); return el; };
const put = (el, ...kids) => { el.append(...kids.flat().filter(k => k !== null && k !== undefined && k !== false)); return el; };
const shortKey = key => key.slice(0, 6);

const REASONS = {
  'already on board': 'This key already has an entry. Entering is for new keys; the witness updates its entry instead.',
  'not on board': 'This key has no entry. An update needs an entry to replace; the witness enters first.',
  'signature does not verify': 'The record does not verify against this key. Only the witness holding the key can sign its own address.',
  'names another witness': "The record's eid is not this key's identifier. An entry describes its own witness.",
  'malformed date': 'The dt is outside the accepted form: YYYY-MM-DDTHH:MM:SS.ffffff with six fraction digits, then +HH:MM or -HH:MM.',
  'not newer': "The record's instant is not later than the current record's. The board compares instants, not text.",
};

/* ---- the lean index: every cell the Lean produced, keyed by its inputs ---- */
const LEAN_INDEX = new Map();
for (const c of allCells(BOARD_CORPUS)) LEAN_INDEX.set(canonical({ e: c.evidence, b: c.board, a: c.action }), c.result);
function leanVerdict(cell) {
  const found = LEAN_INDEX.get(canonical({ e: cell.evidence, b: cell.board, a: cell.action }));
  return found === undefined ? { found: false } : { found: true, agrees: equal(found, cell.result) };
}

/* ---- sessions and the tree ------------------------------------------------ */
const app = { nodes: [], cursor: 0, story: null, punch: null, playing: false, timer: null, broken: {}, seen: new Set() };
const node = id => app.nodes[id];
function newTree(session, say) {
  app.nodes = [{ id: 0, parent: null, children: [], last: null, session, record: null, who: null, say, kind: 'start', branch: null }];
  app.cursor = 0;
}
function addChild(parentId, entry) {
  const n = { id: app.nodes.length, parent: parentId, children: [], last: null, record: null, who: null, say: '', kind: 'move', branch: null, ...entry };
  app.nodes.push(n);
  node(parentId).children.push(n.id);
  node(parentId).last = n.id;
  return n;
}
function pathTo(id) { const out = []; for (let n = id; n !== null; n = node(n).parent) out.unshift(n); return out; }
function forwardPath(id) { const out = [id]; let n = node(id); while (n.children.length) { const next = n.last ?? n.children[0]; out.push(next); n = node(next); } return out; }
const currentPath = () => forwardPath(0).length && pathFromRoot(app.cursor);
function pathFromRoot(id) { const up = pathTo(id); return [...up, ...forwardPath(id).slice(1)]; }
const cur = () => node(app.cursor).session;

function signedAs(action, signer) {
  if (signer === 'given') return { action, fact: null };
  const key = action.key;
  if (signer === 'none') return { action: { ...action, record: { ...action.record, signature: 'unsigned' } }, fact: null };
  const other = signer === 'other' ? (allKeys().find(k => k !== key) ?? 'anotherkey') : key;
  const record = { ...action.record, signature: 'signed by ' + shortKey(other) };
  return { action: { ...action, record }, fact: { key: other, record } };
}
function attempt(session, given, signer, note) {
  const { action, fact } = signedAs(given, signer);
  const key = action.key;
  const evidence = fact === null ? session.evidence : [...session.evidence, fact];
  const cell = { label: note, evidence, board: session.board, action, result: stepFn(evidence, session.board, action) };
  const board = cell.result.ok ?? session.board;
  const knownKeys = session.knownKeys.includes(key) ? session.knownKeys : [...session.knownKeys, key];
  return { cell, session: { board, evidence, knownKeys } };
}
function pushMove(action, signer, note, who) {
  const { cell, session } = attempt(cur(), action, signer, note);
  const parent = node(app.cursor);
  const existing = parent.children.map(node).find(c => c.record && equal(c.record.action, cell.action) && equal(c.record.evidence, cell.evidence));
  if (existing) { goTo(existing.id); return existing; }
  const n = addChild(app.cursor, { session, record: cell, who: who ?? `${action.kind} ${shortKey(action.key)}`, say: note, kind: 'move' });
  goTo(n.id);
  return n;
}
function goTo(id) { app.cursor = id; let n = node(id); while (n.parent !== null) { node(n.parent).last = n.id; n = node(n.parent); } render(); }

/* ---- stories become trees ------------------------------------------------- */
function sessionFor(evidence) { return { board: [], evidence, knownKeys: [...new Set(evidence.map(e => e.key))] }; }
function buildStoryTree(sc) {
  newTree(sessionFor(sc.evidence), sc.goal);
  const trunk = [0];
  sc.steps.forEach(step => {
    const { cell, session } = attempt(node(trunk.at(-1)).session, step.action, 'given', step.note);
    const n = addChild(trunk.at(-1), { session, record: cell, who: `${step.action.kind} ${shortKey(step.action.key)}`, say: step.note, kind: 'move', expect: step.expect });
    trunk.push(n.id);
  });
  for (const fork of sc.forks) {
    let from = trunk[fork.at];
    const base = node(from).session;
    let session = { ...base, evidence: [...base.evidence, ...(fork.evidence ?? [])] };
    fork.steps.forEach((step, i) => {
      const { cell, session: next } = attempt(session, step.action, 'given', step.note);
      const n = addChild(from, { session: next, record: cell, who: `${step.action.kind} ${shortKey(step.action.key)}`, say: step.note, kind: 'move', branch: { id: fork.id, title: fork.title }, expect: step.expect });
      from = n.id; session = next;
    });
  }
  for (const id of trunk) node(id).last = trunk[trunk.indexOf(id) + 1] ?? null;
  const accepted = trunk.filter(id => node(id).record?.result.ok);
  app.punch = accepted.length ? accepted.at(-1) : null;
  return trunk;
}
function playStory(id) {
  const sc = SCENARIOS.find(x => String(x.id) === String(id));
  stopPlay();
  if (!sc) { startFresh(); render(); return null; }
  app.story = sc;
  const trunk = buildStoryTree(sc);
  app.cursor = 0;
  app.broken = {}; app.seen = new Set();
  render();
  return { trunk, nodes: app.nodes };
}
function startFresh() {
  newTree({ board: [], evidence: [], knownKeys: [] }, 'An empty board and no signatures. Choose a witness, load one of its observed records and enter it.');
  app.story = null; app.punch = null; app.broken = {}; app.seen = new Set();
}

/* ---- rendering ------------------------------------------------------------ */
function treeLayout() {
  const col = {}, row = {};
  let rows = 0, cols = 0;
  const place = (id, depth) => { col[id] = depth; cols = Math.max(cols, depth + 1); };
  const walk = (id, depth, r) => {
    place(id, depth); row[id] = r;
    const kids = node(id).children;
    if (!kids.length) { rows = Math.max(rows, r + 1); return r; }
    const first = node(id).children.slice().sort((a, b) => (b === node(id).last ? 1 : 0) - (a === node(id).last ? 1 : 0)).reverse();
    let next = r;
    first.forEach((k, i) => { const used = walk(k, depth + 1, i === 0 ? r : next + 1); next = Math.max(next, used); });
    return next;
  };
  walk(0, 0, 0);
  rows = Math.max(rows, ...Object.values(row).map(v => v + 1));
  return { col, row, rows, cols };
}
function nodeVerb(n) { return n.record ? (n.record.result.ok ? n.record.action.kind : 'refused') : ''; }
function renderTree() {
  const svg = $('tree');
  const { col, row, rows, cols } = treeLayout();
  const dx = 74, dy = 44, x0 = 36, y0 = 22;
  const W = x0 * 2 + (cols - 1) * dx, H = y0 * 2 + (rows - 1) * dy + 22;
  svg.setAttribute('viewBox', `0 0 ${W} ${H}`); svg.setAttribute('width', W); svg.setAttribute('height', H);
  const X = id => x0 + col[id] * dx, Y = id => y0 + row[id] * dy;
  const onPath = new Set(pathFromRoot(app.cursor));
  const parts = [];
  for (const n of app.nodes) {
    if (n.parent === null) continue;
    const px = X(n.parent), py = Y(n.parent), x = X(n.id), y = Y(n.id);
    const d = py === y ? `M ${px} ${py} L ${x} ${y}` : `M ${px} ${py} L ${px + dx * .45} ${py} L ${px + dx * .45} ${y} L ${x} ${y}`;
    parts.push(s('path', { class: 'edge' + (onPath.has(n.id) && onPath.has(n.parent) ? ' taken' : ''), d }));
  }
  for (const n of app.nodes) {
    const cls = ['node', n.record ? (n.record.result.ok ? 'ok' : 'no') : n.kind, n.id === app.cursor ? 'here' : ''].join(' ');
    const g = s('g', { class: cls, dataset: { node: n.id, branch: n.branch ? n.branch.id : '' }, transform: `translate(${X(n.id)},${Y(n.id)})`, role: 'button', tabindex: 0, onclick: () => goTo(n.id) });
    g.append(s('title', {}, (n.id === app.punch ? '★ the punchline of this story\n' : '') + (n.who ? n.who + '\n' : '') + (n.say || '')));
    g.append(s('circle', { r: 8 }));
    g.append(s('text', { y: 3.5 }, n.id === 0 ? '·' : (n.record.result.ok ? '✓' : '✗')));
    g.append(s('text', { class: 'who', y: 20 }, n.id === 0 ? 'start' : n.who));
    if (n.id !== 0) g.append(s('text', { class: 'verb', y: 31 }, n.record.result.ok ? 'accepted' : n.record.result.error));
    if (n.children.length > 1) g.append(s('text', { class: 'fork', x: 12, y: -8 }, '⋔'));
    if (n.id === app.punch) { g.classList.add('punch'); g.append(s('text', { class: 'star', x: -14, y: -8 }, '★')); }
    parts.push(g);
  }
  clear(svg).append(...parts);
}
function renderPlaybar() {
  const path = pathFromRoot(app.cursor);
  const idx = path.indexOf(app.cursor);
  const here = node(app.cursor);
  $('hist-first').disabled = app.cursor === 0;
  $('hist-prev').disabled = here.parent === null;
  $('hist-next').disabled = !here.children.length;
  $('hist-last').disabled = !here.children.length;
  const scrub = $('scrub'); scrub.max = String(path.length - 1); scrub.value = String(idx);
  $('pos').textContent = idx + ' / ' + (path.length - 1);
  $('btn-play').textContent = app.playing ? '❚❚' : '▶';
}
function instantLine(text) {
  const i = instantText(text);
  return i === null ? 'no instant: not in the accepted form' : `${i} µs, ${renderAtOffset(BigInt(i), 0)} as UTC`;
}
function renderWhere() {
  const here = node(app.cursor), board = here.session.board;
  const before = here.parent === null ? [] : node(here.parent).session.board;
  const table = h('table', { class: 'board-table', id: 'board-table' },
    h('tr', {}, ...['key', 'eid', 'scheme', 'url', 'dt', 'instant'].map(t => h('th', {}, t))),
    ...board.map(e => h('tr', { class: equal(entryOf(before, e.key), e.record) ? '' : 'changed', dataset: { key: e.key } },
      h('td', { class: 'mono' }, e.key), h('td', { class: 'mono' }, e.record.eid), h('td', {}, e.record.scheme), h('td', { class: 'mono' }, e.record.url),
      h('td', { class: 'mono' }, e.record.dt), h('td', { class: 'mono' }, instantLine(e.record.dt)))));
  put(clear($('where')), h('div', { class: 'tiny' }, board.length ? `${board.length} entr${board.length === 1 ? 'y' : 'ies'} on the board` : 'the board is empty'),
    board.length ? table : null);
  $('where').dataset.entries = String(board.length);
}
function renderNarration() {
  const n = node(app.cursor);
  const out = clear($('narration'));
  if (n.record === null) { out.append(h('div', { class: 'say' }, n.say)); return; }
  const lean = leanVerdict(n.record);
  const ok = n.record.result.ok;
  put(out, h('div', { class: 'say' }, h('span', { class: 'who' }, n.who), ' — ', n.say),
    h('div', { class: 'result ' + (ok ? 'ok' : 'no') }, ok ? 'accepted' : 'refused: ', ok ? null : h('b', {}, n.record.result.error), ok ? null : ' — ' + REASONS[n.record.result.error]),
    h('div', { class: 'tiny' }, lean.found ? (lean.agrees ? "The Lean's own verdict on this exact board and move agrees." : "The Lean's own verdict on this exact board and move DISAGREES.") : 'The Lean was not asked about this exact board and move.'));
  if (n.expect) out.append(h('div', { class: 'tiny' }, 'story expects: ' + (n.expect.ok ? 'accepted' : n.expect.refused)));
}
function renderBranches() {
  const here = node(app.cursor), box = clear($('branches'));
  if (!here.children.length) { box.append(h('div', { class: 'tiny' }, 'No continuation recorded here. Type a move below.')); return; }
  for (const id of here.children) {
    const c = node(id);
    box.append(h('button', { type: 'button', class: 'branch' + (id === here.last ? ' on' : ''), dataset: { node: id, fork: c.branch ? c.branch.id : '' }, onclick: () => goTo(id) },
      h('span', { class: 'go' }, id === here.last ? '› next' : '⋔'), h('span', { class: 'who' }, c.who), ' ',
      h('span', { class: 'txt' }, c.branch && id !== here.last ? c.branch.title + ': ' + c.say : c.say), ' ',
      h('span', { class: 'res ' + (c.record.result.ok ? 'ok' : '') }, c.record.result.ok ? '✓' : '✗ ' + c.record.result.error)));
  }
}
function allKeys() {
  const keys = new Set(cur().knownKeys);
  for (const sc of SCENARIOS) for (const e of sc.evidence) keys.add(e.key);
  return [...keys];
}
function observedRecords() {
  const out = new Map();
  for (const sc of SCENARIOS) for (const e of sc.evidence) out.set(canonical(e.record), e.record);
  return [...out.values()].filter(r => !/^constructed/.test(r.signature));
}
function renderForm(keepValues) {
  const kind = $('act-kind').value, keySel = $('act-key'), load = $('act-load');
  const keep = { key: keySel.value, load: load.value };
  clear(keySel).append(...allKeys().map(k => h('option', { value: k }, `${shortKey(k)}… ${entryOf(cur().board, k) ? '(on the board)' : '(not on the board)'}`)));
  if (keep.key) keySel.value = keep.key;
  if (!load.childNodes.length) {
    load.append(h('option', { value: '' }, '(none)'));
    observedRecords().forEach((r, i) => load.append(h('option', { value: String(i) }, `${r.url} · ${r.dt}`)));
  }
  void kind; void keepValues;
}
function currentAction() {
  const key = $('act-key').value;
  return { kind: $('act-kind').value, key, record: { eid: $('act-eid').value, scheme: $('act-scheme').value, url: $('act-url').value, dt: $('act-dt').value, signature: 'typed by hand' } };
}
function loadRecord() {
  const i = $('act-load').value;
  if (i === '') return;
  const r = observedRecords()[Number(i)];
  $('act-key').value = keyOfId(r.eid);
  $('act-eid').value = r.eid; $('act-scheme').value = r.scheme; $('act-url').value = r.url; $('act-dt').value = r.dt;
  renderWhy();
}
function renderWhy() {
  const action = currentAction();
  const signer = $('act-signer').value;
  const { cell } = attempt(cur(), action, signer, 'dry run');
  const box = clear($('act-why'));
  const text = action.record.dt, own = entryOf(cur().board, action.key);
  const parsed = parseDt(text);
  box.append(h('div', { class: 'cmp ' + (cell.result.ok ? 'ok' : 'no'), id: 'act-verdict' }, cell.result.ok ? 'This move would be accepted.' : 'This move would be refused: ' + cell.result.error + '. ' + REASONS[cell.result.error]));
  box.append(h('div', { class: 'tiny' }, 'dt: ' + (parsed === null ? 'no parse' : instantLine(text))));
  if (own && parsed !== null) {
    const a = instantOf(own.dt), b = instantOf(text);
    box.append(h('div', { class: 'tiny' }, `current entry: ${own.dt}. Compared as instants the new dt is ${b > a ? 'later' : b < a ? 'earlier' : 'the same'}; as text it sorts ${text > own.dt ? 'after' : text < own.dt ? 'before' : 'equal to'} the current one.`));
  }
}
function submitPending() {
  const action = currentAction();
  pushMove(action, $('act-signer').value, `${action.kind === 'enter' ? 'enters' : 'updates'} with dt ${action.record.dt}`, null);
}
function renderLedger() {
  const path = pathFromRoot(app.cursor).slice(0, pathFromRoot(app.cursor).indexOf(app.cursor) + 1).map(node).filter(n => n.record);
  const counts = Object.fromEntries(STEP_ROWS.map(r => [r.name, { shown: 0, broken: 0 }]));
  let last = {};
  for (const n of path) {
    last = stepProperties(n.record);
    for (const [name, r] of Object.entries(last)) { if (r.exhibited) counts[name].shown += 1; if (!r.holds) counts[name].broken += 1; }
  }
  const led = clear($('ledger'));
  for (const row of STEP_ROWS) {
    const c = counts[row.name], lit = last[row.name]?.exhibited && last[row.name]?.holds;
    led.append(h('details', { class: 'thm' + (lit ? ' lit' : '') + (c.broken ? ' broken' : '') + (c.shown ? ' seen' : ''), dataset: { id: row.name } },
      h('summary', {}, h('span', { class: 'ttl' }, row.name.replace(/_/g, ' ')), h('span', { class: 'st' }, c.broken ? 'broken' : lit ? 'shown by this step' : c.shown ? 'shown earlier' : 'not shown yet')),
      h('div', { class: 'body' }, h('div', { class: 'lean' }, 'WitnessBoardGoals.lean: ' + row.name))));
  }
  $('found').textContent = 'shown in this play: ' + Object.values(counts).filter(c => c.shown).length + ' of ' + STEP_ROWS.length;
  const st = staticProperties(realOracle(BOARD_CORPUS));
  clear($('statics')).append(h('div', {}, 'Facts about the date and the refusals, checked on all ' + BOARD_CORPUS.dates.length + ' date texts of the Lean corpus: '),
    ...STATIC_ROWS.map(r => h('div', { class: 'static-row', dataset: { id: r.name } }, (st[r.name].holds ? '✓ ' : '✗ ') + r.name.replace(/_/g, ' '))));
}
function renderEvidence() {
  const box = clear($('ev-rows'));
  const ev = cur().evidence;
  box.append(h('div', { class: 'tiny' }, ev.length + ' signature facts'));
  for (const e of ev) box.append(h('div', { class: 'ev-line' }, `${e.key} verifies ${e.record.eid} · ${e.record.scheme} · ${e.record.dt}`));
}
function renderDates() {
  const a = $('dt-input').value, b = $('dt-other').value;
  const pa = parseDt(a);
  const lines = [pa === null ? `${JSON.stringify(a)}: malformed date (outside YYYY-MM-DDTHH:MM:SS.ffffff then +HH:MM or -HH:MM)` : `${a}\n  fields ${JSON.stringify(pa)}\n  instant ${instantLine(a)}`];
  $('dt-readout').textContent = lines.join('\n');
  const ia = instantOf(a), ib = instantOf(b), box = clear($('dt-compare'));
  if (ia === null || ib === null) { box.append(h('div', { class: 'cmp no' }, 'One of the two texts is malformed; the board refuses it before comparing.')); return; }
  const byText = a < b ? 'first sorts before second' : a > b ? 'first sorts after second' : 'equal texts';
  const byInstant = ia < ib ? 'first is earlier' : ia > ib ? 'first is later' : 'the same instant';
  const agree = (a < b) === (ia < ib) && (a === b) === (ia === ib);
  box.append(h('div', { class: 'cmp ' + (agree ? 'ok' : 'no'), id: 'dt-verdict' }, `As text: ${byText}. As instants: ${byInstant}. ${agree ? 'The orders agree here.' : 'The orders disagree: the board uses the instants.'}`));
}
function render() {
  renderTree(); renderPlaybar(); renderWhere(); renderNarration(); renderBranches(); renderForm(); renderWhy(); renderLedger(); renderEvidence(); renderDates();
  const picker = $('story-picker');
  $('story-goal').textContent = app.story ? app.story.goal : '';
  if (picker.value !== (app.story ? String(app.story.id) : 'free')) picker.value = app.story ? String(app.story.id) : 'free';
}

/* ---- play ----------------------------------------------------------------- */
function stopPlay() { app.playing = false; if (app.timer) { clearTimeout(app.timer); app.timer = null; } }
function stepForward() {
  const here = node(app.cursor);
  if (!here.children.length) { stopPlay(); renderPlaybar(); return false; }
  goTo(here.last ?? here.children[0]);
  if (!node(app.cursor).children.length || app.cursor === app.punch) stopPlay();
  return true;
}
function togglePlay() {
  if (app.playing) { stopPlay(); renderPlaybar(); return; }
  app.playing = true;
  const tick = () => { if (!app.playing) return; if (!stepForward()) return; if (app.playing) app.timer = setTimeout(tick, 700); };
  tick(); renderPlaybar();
}
function initTheme() {
  let saved = null;
  try { saved = localStorage.getItem('witness-board-theme'); } catch (e) { saved = null; }
  if (saved) document.documentElement.dataset.theme = saved;
}
function toggleTheme() {
  const dark = document.documentElement.dataset.theme === 'dark' || (document.documentElement.dataset.theme !== 'light' && window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  const next = dark ? 'light' : 'dark';
  document.documentElement.dataset.theme = next;
  try { localStorage.setItem('witness-board-theme', next); } catch (e) { /* storage may be unavailable */ }
}

/* ---- self-test ------------------------------------------------------------ */
function runSelftest() {
  const problems = [];
  const report = checkCorpus(BOARD_CORPUS);
  if (!report.ok) problems.push(...report.reasons.slice(0, 5));
  for (const sc of SCENARIOS) {
    playStory(sc.id);
    for (const n of app.nodes) {
      if (!n.record) continue;
      const want = n.expect;
      if (want && (want.ok ? !n.record.result.ok : n.record.result.error !== want.refused)) problems.push(`story ${sc.id} node ${n.id}: expectation`);
      const lean = leanVerdict(n.record);
      if (!lean.found || !lean.agrees) problems.push(`story ${sc.id} node ${n.id}: no agreeing Lean cell`);
      for (const [name, r] of Object.entries(stepProperties(n.record))) if (!r.holds) problems.push(`story ${sc.id} node ${n.id}: ${name} fails`);
    }
  }
  const st = staticProperties(realOracle(BOARD_CORPUS));
  for (const [name, r] of Object.entries(st)) if (!r.holds) problems.push('static ' + name + ' fails');
  playStory(1);
  window.__selftest = { ok: problems.length === 0, problems, stories: SCENARIOS.length, cells: report.cells };
  document.title = (problems.length ? 'FAIL' : 'PASS') + ' — the witness board self-test';
  const out = $('selftest-out'); out.hidden = false; out.textContent = JSON.stringify(window.__selftest, null, 1);
}

/* ---- wiring --------------------------------------------------------------- */
function wire() {
  const picker = $('story-picker');
  picker.append(h('option', { value: 'free' }, 'Free play: an empty board'));
  for (const sc of SCENARIOS) picker.append(h('option', { value: String(sc.id) }, `${sc.id}. ${sc.title}`));
  picker.addEventListener('change', () => { if (picker.value === 'free') { stopPlay(); startFresh(); render(); } else playStory(picker.value); });
  $('hist-first').addEventListener('click', () => { stopPlay(); goTo(0); });
  $('hist-prev').addEventListener('click', () => { stopPlay(); const p = node(app.cursor).parent; if (p !== null) goTo(p); });
  $('hist-next').addEventListener('click', () => { stopPlay(); stepForward(); });
  $('hist-last').addEventListener('click', () => { stopPlay(); const path = forwardPath(app.cursor); goTo(path.at(-1)); });
  $('btn-play').addEventListener('click', togglePlay);
  $('scrub').addEventListener('input', () => { stopPlay(); const path = pathFromRoot(app.cursor); const t = path[Number($('scrub').value)]; if (t !== undefined) goTo(t); });
  $('btn-theme').addEventListener('click', toggleTheme);
  $('btn-reset').addEventListener('click', () => { stopPlay(); picker.value = 'free'; startFresh(); render(); });
  for (const id of ['act-kind', 'act-key', 'act-signer']) $(id).addEventListener('change', renderWhy);
  for (const id of ['act-eid', 'act-scheme', 'act-url', 'act-dt']) $(id).addEventListener('input', renderWhy);
  $('act-load').addEventListener('change', loadRecord);
  $('act-submit').addEventListener('click', submitPending);
  $('dt-input').addEventListener('input', renderDates);
  $('dt-other').addEventListener('input', renderDates);
  const params = new URLSearchParams(window.location.search);
  const want = params.get('story');
  playStory(SCENARIOS.some(sc => String(sc.id) === want) ? want : 1);
  if (params.get('selftest') === '1') runSelftest();
}
window.WB = { app, node, playStory, pushMove, attempt, currentAction, goTo, cur, leanVerdict, SCENARIOS, BOARD_CORPUS, Core, Props, startFresh, render, runSelftest, pathFromRoot };
initTheme();
wire();
