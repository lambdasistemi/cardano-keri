const { isNat, halfOf, stepWorld, parseDt, instantOf, instantText, renderAtOffset, canonical, equal, REFUSALS, REFUSAL_NAMES, checkCorpus, normalizeEvidence, mergeEvidence, emptyEvidence, entryOf, checkpointOf, withdrawalOf, thresholdWellFormed } = Core;
const { STEP_ROWS, STATIC_ROWS, stepProperties, staticProperties, resolvedCells } = Props;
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
const short = aid => (aid.length > 12 ? aid.slice(0, 6) + '…' : aid);
const natural = (text, what, ceiling = Number.MAX_SAFE_INTEGER) => {
  const t = String(text).trim();
  if (!/^\d+$/.test(t)) throw new Error(what + ' must be a natural number written in digits');
  const n = Number(t);
  if (!isNat(n) || String(n) !== t.replace(/^0+(?=\d)/, '')) throw new Error(what + ' cannot be held exactly: the largest number this page keeps exactly is ' + Number.MAX_SAFE_INTEGER);
  if (n > ceiling) throw new Error(what + ' is at most ' + ceiling + ' here');
  return n;
};
const MISSING = 'missing';
const refOf = () => ($('act-ref').value === MISSING ? cur().world.board.next : natural($('act-ref').value, 'the entry'));
const cardanoKey = writer => 'cardano-key-' + Array.from(writer).slice(0, 6).join('');
const DEFAULT_SWITCHES = BOARD_LEAN_CORPUS.switches[0];
const FREE_VIEW = BOARD_LEAN_CORPUS.worlds.find(w => w.board.entries.length === 0 && w.view.length === 4)?.view ?? [];

const REASONS = {
  [REFUSALS.witnessRecordsOff]: 'Witness address records are switched off: this board takes address entries only.',
  [REFUSALS.wrongTokenPrefix]: "The token name does not start with the prefix of the target. A hunter finds a target's entries by that prefix, so a token without it would hide the entry.",
  [REFUSALS.malformedDate]: 'The date is outside the accepted form: YYYY-MM-DDTHH:MM:SS.ffffff with six fraction digits, then +HH:MM or -HH:MM.',
  [REFUSALS.depositNotPaid]: 'The output does not hold exactly the deposit. Minting is the price of an entry, paid by every writer.',
  [REFUSALS.notAtBoard]: 'The output is not at the board address, so no hunter would find it with one query.',
  [REFUSALS.unknownWriter]: 'The writer has no checkpoint the board can read, so its introduction cannot be checked.',
  [REFUSALS.writerNotLive]: "The writer's checkpoint is not live.",
  [REFUSALS.belowThreshold]: "The keys whose signatures are present do not satisfy the writer's checkpoint threshold (a count, or weights that must total one). One key of a two-of-two does not speak for it; a light key does not speak for a weighted checkpoint.",
  [REFUSALS.noNamedKey]: 'Under this rule the datum must name a Cardano key, and it names none.',
  [REFUSALS.namedKeyDidNotSign]: 'Under this rule the Cardano key named in the datum must sign the transaction, and it did not.',
  [REFUSALS.recordNotOfItsWitness]: "A witness address record is about its own witness: its target and writer are the witness's identifier.",
  [REFUSALS.witnessDidNotSign]: "A witness address record carries the witness's own signature; without it anyone could write any address for a witness.",
  [REFUSALS.emptyMint]: 'A mint creates at least one entry.',
  [REFUSALS.noSuchEntry]: 'No live entry has that identity.',
  [REFUSALS.kindChanged]: "An update keeps the entry's kind.",
  [REFUSALS.tokenChanged]: "An update keeps the entry's token name.",
  [REFUSALS.targetChanged]: "The target of an entry is fixed: an update cannot move it to another identifier.",
  [REFUSALS.writerChanged]: "The writer of an entry is fixed: an update cannot hand it to another writer or another named key.",
  [REFUSALS.depositChanged]: "An update keeps the entry's deposit.",
  [REFUSALS.notNewer]: "The new date is not a later instant than the entry's date. The board compares instants, never text.",
  [REFUSALS.witnessRecordBurnOpen]: 'Who may burn a witness address record is not decided, so the burn is refused.',
  [REFUSALS.tokenKept]: 'The transaction does not burn the board token. Withdrawing an entry means burning its token.',
  [REFUSALS.donationNotHalf]: "The transaction's treasury donation is not half of the entry's deposit. Paying the treasury half as an ordinary output is not a donation.",
  [REFUSALS.writerNotPaidHalf]: "The writer is not paid exactly half of the entry's deposit.",
  [REFUSALS.emptyRoster]: 'A checkpoint has at least one key.',
  [REFUSALS.duplicateKey]: 'A checkpoint lists each key once: a repeated key would count twice towards its threshold.',
  [REFUSALS.thresholdNotWellFormed]: "The threshold is not well formed for these keys: a count lies between one and the number of keys; weighted clauses cover the keys, no weight exceeds one and every clause totals at least one.",
};

const LEAN_INDEX = new Map();
for (const c of resolvedCells(BOARD_LEAN_CORPUS)) LEAN_INDEX.set(canonical({ p: c.params, e: c.evidence, w: c.world, m: c.move }), canonical(c.result));
function leanVerdict(rec) {
  const found = LEAN_INDEX.get(canonical({ p: rec.params, e: rec.evidence, w: rec.world, m: rec.move }));
  return found === undefined ? { found: false } : { found: true, agrees: found === canonical(rec.result) };
}

const app = { nodes: [], cursor: 0, story: null, punch: null, playing: false, timer: null, params: { ...DEFAULT_SWITCHES }, base: null };
const node = id => app.nodes[id];
const emptyWorld = view => ({ board: { entries: [], next: 0 }, view });
function newTree(view, evidence, say) {
  app.base = { view, evidence: normalizeEvidence(evidence) };
  app.nodes = [{ id: 0, parent: null, children: [], last: null, record: null, who: null, say, kind: 'start', branch: null, session: { world: emptyWorld(view), evidence: app.base.evidence }, extra: emptyEvidence(), move: null }];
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
function pathFromRoot(id) { const up = pathTo(id); return [...up, ...forwardPath(id).slice(1)]; }
const cur = () => node(app.cursor).session;

function attempt(session, move, extra) {
  const evidence = mergeEvidence(session.evidence, normalizeEvidence(extra));
  let result;
  try { result = stepWorld(app.params, evidence, session.world, move); } catch (e) { result = { error: 'invalid input: ' + e.message }; }
  const record = { params: { ...app.params }, evidence, world: session.world, move, result };
  return { record, session: { world: result.ok ?? session.world, evidence } };
}
function recompute() {
  for (const n of app.nodes) {
    if (n.parent === null) { n.session = { world: emptyWorld(app.base.view), evidence: app.base.evidence }; continue; }
    const { record, session } = attempt(node(n.parent).session, n.move, n.extra);
    n.record = record; n.session = session;
  }
}
function moveLabel(m) {
  if (m.kind === 'mint') return m.outs.length ? `mint ${m.outs.length > 1 ? '×' + m.outs.length : short(m.outs[0].datum.target)}` : 'mint nothing';
  if (m.kind === 'update') return `update #${m.ref}`;
  if (m.kind === 'burn') return `burn #${m.ref}`;
  return `${m.kind} ${short(m.aid)}`;
}
function pushMove(move, extra, note, who) {
  const { record, session } = attempt(cur(), move, extra);
  const parent = node(app.cursor);
  const existing = parent.children.map(node).find(c => equal(c.move, move) && equal(c.extra, normalizeEvidence(extra)));
  if (existing) { goTo(existing.id); return existing; }
  const n = addChild(app.cursor, { session, record, move, extra: normalizeEvidence(extra), who: who ?? moveLabel(move), say: note, kind: 'move' });
  goTo(n.id);
  return n;
}
function goTo(id) { app.cursor = id; let n = node(id); while (n.parent !== null) { node(n.parent).last = n.id; n = node(n.parent); } render(); }

/* ---- the form's evidence: what each choice of signatures puts in front of the validator ---- */
function evidenceFor(session, move, mode) {
  const ev = emptyEvidence();
  if (mode === 'none') return ev;
  const view = session.world.view;
  const keysOf = aid => checkpointOf(view, aid)?.keys ?? [];
  const signDatum = (d, kind) => {
    let ks = keysOf(d.writer);
    if (mode === 'first') ks = ks.slice(0, 1);
    if (mode === 'other') ks = view.find(e => e.aid !== d.writer)?.checkpoint.keys ?? [];
    for (const key of ks) ev.verifies.push({ key, datum: d });
    if (mode === 'all') {
      if (d.key !== null) ev.txSigned.push(d.key);
      if (kind === 'witnessRecord') ev.witnessSigned.push(d);
    }
    if (mode === 'first' && kind === 'witnessRecord') ev.witnessSigned.push(d);
  };
  if (move.kind === 'mint') move.outs.forEach(o => signDatum(o.datum, o.kind));
  else if (move.kind === 'update') signDatum(move.out.datum, move.out.kind);
  else if (move.kind === 'burn') {
    const e = entryOf(session.world.board, move.ref);
    if (e === null) return ev;
    const w = withdrawalOf(e, move.burn.destination);
    let ks = keysOf(e.datum.writer);
    if (mode === 'first') ks = ks.slice(0, 1);
    if (mode === 'other') ks = view.find(x => x.aid !== e.datum.writer)?.checkpoint.keys ?? [];
    if (mode === 'publication') ev.verifies.push(...keysOf(e.datum.writer).map(key => ({ key, datum: e.datum })));
    else for (const key of ks) ev.burnVerifies.push({ key, withdrawal: w });
    if ((mode === 'all' || mode === 'publication') && e.datum.key !== null) ev.txSigned.push(e.datum.key);
  }
  return ev;
}

/* ---- stories become trees ------------------------------------------------- */
function buildStoryTree(sc) {
  app.params = { ...sc.switches };
  newTree(sc.view, sc.evidence, sc.goal);
  const trunk = [0];
  sc.steps.forEach(step => {
    const { record, session } = attempt(node(trunk.at(-1)).session, step.move, step.evidence);
    const n = addChild(trunk.at(-1), { session, record, move: step.move, extra: normalizeEvidence(step.evidence), who: moveLabel(step.move), say: step.note, kind: 'move', expect: step.expect });
    trunk.push(n.id);
  });
  for (const fork of sc.forks) {
    let from = trunk[fork.at];
    let session = node(from).session;
    fork.steps.forEach((step, i) => {
      const extra = i === 0 ? mergeEvidence(normalizeEvidence(fork.evidence), normalizeEvidence(step.evidence)) : normalizeEvidence(step.evidence);
      const { record, session: next } = attempt(session, step.move, extra);
      const n = addChild(from, { session: next, record, move: step.move, extra, who: moveLabel(step.move), say: step.note, kind: 'move', branch: { id: fork.id, title: fork.title }, expect: step.expect });
      from = n.id; session = next;
    });
  }
  for (const id of trunk) node(id).last = trunk[trunk.indexOf(id) + 1] ?? null;
  const accepted = trunk.filter(id => node(id).record?.result.ok);
  app.punch = accepted.length ? accepted.at(-1) : null;
  return trunk;
}
function syncSwitches() {
  $('sw-rule').value = app.params.rule;
  $('sw-deposit').value = String(app.params.deposit);
  $('sw-witness').checked = app.params.witnessRecords;
}
function playStory(id) {
  const sc = SCENARIOS.find(x => String(x.id) === String(id));
  stopPlay();
  if (!sc) { startFresh(); render(); return null; }
  app.story = sc;
  const trunk = buildStoryTree(sc);
  app.cursor = 0;
  syncSwitches();
  render();
  return { trunk, nodes: app.nodes };
}
function startFresh() {
  app.params = { ...DEFAULT_SWITCHES };
  newTree(FREE_VIEW, emptyEvidence(), 'An empty board and four writers with checkpoints. Choose a move below, or load an identifier observed on the network.');
  app.story = null; app.punch = null;
  syncSwitches();
}

/* ---- rendering ------------------------------------------------------------ */
function treeLayout() {
  const col = {}, row = {};
  let rows = 0, cols = 0;
  const walk = (id, depth, r) => {
    col[id] = depth; cols = Math.max(cols, depth + 1); row[id] = r;
    const kids = node(id).children;
    if (!kids.length) { rows = Math.max(rows, r + 1); return r; }
    const first = kids.slice().sort((a, b) => (b === node(id).last ? 1 : 0) - (a === node(id).last ? 1 : 0)).reverse();
    let next = r;
    first.forEach((k, i) => { const used = walk(k, depth + 1, i === 0 ? r : next + 1); next = Math.max(next, used); });
    return next;
  };
  walk(0, 0, 0);
  rows = Math.max(rows, ...Object.values(row).map(v => v + 1));
  return { col, row, rows, cols };
}
function renderTree() {
  const svg = $('tree');
  const { col, row, rows, cols } = treeLayout();
  const dx = 92, dy = 50, x0 = 44, y0 = 22;
  const W = x0 * 2 + (cols - 1) * dx, H = y0 * 2 + (rows - 1) * dy + 24;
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
    if (n.id !== 0) g.append(s('text', { class: 'verb', y: 31 }, n.record.result.ok ? 'accepted' : n.record.result.error.slice(0, 20)));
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
const thresholdText = t => (t.kind === 'count' ? `${t.required} signatures` : 'weights ' + t.clauses.map(c => c.map(w => (w.key ? w.key.join('/') : `${w.group.join('/')} of ${w.members.map(m => m.join('/')).join('+')}`)).join(' + ')).join(' and '));
function renderWhere() {
  const here = node(app.cursor), world = here.session.world;
  const before = here.parent === null ? { board: { entries: [] } } : node(here.parent).session.world;
  const entries = world.board.entries;
  const table = h('table', { class: 'board-table', id: 'board-table' },
    h('tr', {}, ...['id', 'kind', 'token name', 'target', 'writer', 'OOBI', 'date', 'instant', 'deposit'].map(t => h('th', {}, t))),
    ...entries.map(e => h('tr', { class: equal(before.board.entries.find(x => x.ref === e.ref), e) ? '' : 'changed', dataset: { ref: e.ref } },
      h('td', { class: 'mono' }, '#' + e.ref), h('td', {}, e.kind === 'address' ? 'address' : 'witness record'), h('td', { class: 'mono' }, e.name),
      h('td', { class: 'mono', title: e.datum.target }, short(e.datum.target)), h('td', { class: 'mono', title: e.datum.writer }, short(e.datum.writer)),
      h('td', { class: 'mono' }, e.datum.oobi), h('td', { class: 'mono' }, e.datum.date), h('td', { class: 'mono' }, instantText(e.datum.date) ?? 'none'), h('td', { class: 'mono' }, String(e.deposit)))));
  put(clear($('where')), h('div', { class: 'tiny' }, entries.length ? `${entries.length} entr${entries.length === 1 ? 'y' : 'ies'} on the board` : 'the board is empty'),
    entries.length ? h('div', { class: 'scroll-x' }, table) : null);
  $('where').dataset.entries = String(entries.length);
  const view = clear($('view'));
  view.append(h('div', { class: 'tiny', style: 'margin-top:8px' }, 'writers the board reads (current keys, threshold, live): the board never changes them'));
  for (const e of world.view) view.append(h('div', { class: 'cp-line', dataset: { aid: e.aid } }, `${short(e.aid)} · keys ${e.checkpoint.keys.join(', ')} · ${thresholdText(e.checkpoint.threshold)} · ${e.checkpoint.live ? 'live' : 'not live'}`));
}
function renderNarration() {
  const n = node(app.cursor);
  const out = clear($('narration'));
  if (n.record === null) { out.append(h('div', { class: 'say' }, n.say)); return; }
  const lean = leanVerdict(n.record);
  const ok = n.record.result.ok;
  put(out, h('div', { class: 'say' }, h('span', { class: 'who' }, n.who), ' — ', n.say),
    h('div', { class: 'result ' + (ok ? 'ok' : 'no') }, ok ? 'accepted' : 'refused: ', ok ? null : h('b', {}, n.record.result.error), ok ? null : ' — ' + (REASONS[n.record.result.error] ?? '')),
    h('div', { class: 'tiny' }, lean.found ? (lean.agrees ? "The Lean's own verdict on this exact world, signatures and move agrees." : "The Lean's own verdict on this exact world, signatures and move DISAGREES.") : 'The Lean was not asked about this exact world, signatures and move (a switch was changed, or the move was typed).'));
  if (n.expect) out.append(h('div', { class: 'tiny' }, 'story expects: ' + (n.expect.ok ? 'accepted' : n.expect.refused)));
}
function renderMoney() {
  const n = node(app.cursor), box = clear($('money'));
  box.className = '';
  if (n.record === null) return;
  const m = n.record.move, ok = n.record.result.ok, d = n.record.params.deposit;
  box.classList.add(ok ? 'ok' : 'no');
  if (!ok) { box.textContent = 'Where the deposit goes: nowhere. The step is refused, nothing moves.'; return; }
  if (m.kind === 'mint') box.textContent = `Where the deposit goes: ${m.outs.length} output${m.outs.length === 1 ? '' : 's'} at the board address, each holding the deposit of ${d} lovelace (${(BigInt(m.outs.length) * BigInt(d)).toString()} in all). It stays there while the entry lives.`;
  else if (m.kind === 'update') box.textContent = `Where the deposit goes: it stays with the entry (${d} lovelace). The writer pays the transaction fee and any extra minimum ADA a longer URL needs, outside the model.`;
  else if (m.kind === 'burn') box.textContent = `Where the deposit goes: ${m.burn.donation} lovelace to the treasury as the transaction's donation, ${m.burn.toWriter} lovelace to the writer at ${m.burn.destination}.`;
  else box.textContent = 'Where the deposit goes: nothing is paid. This happens outside the board; the board only reads the checkpoint.';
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

/* ---- the move form --------------------------------------------------------- */
function observed() {
  const out = new Map();
  for (const sc of SCENARIOS) for (const st of [...sc.steps, ...sc.forks.flatMap(f => f.steps)]) {
    const outs = st.move.kind === 'mint' ? st.move.outs : st.move.kind === 'update' ? [st.move.out] : [];
    for (const o of outs) out.set(o.datum.target + '|' + o.datum.oobi, { target: o.datum.target, writer: o.datum.writer, oobi: o.datum.oobi, kind: o.kind });
  }
  return [...out.values()];
}
const OBSERVED = observed();
function showFields() {
  const kind = $('act-kind').value;
  for (const el of document.querySelectorAll('#act-fields [data-for]')) el.hidden = !el.dataset.for.split(' ').includes(kind);
}
function fillFromEntry() {
  const kind = $('act-kind').value;
  const e = $('act-ref').value === MISSING ? null : entryOf(cur().world.board, Number($('act-ref').value));
  if (kind === 'update' && e) {
    $('act-entrykind').value = e.kind; $('act-target').value = e.datum.target; $('act-writer').value = e.datum.writer; $('act-oobi').value = e.datum.oobi;
    $('act-token').value = e.name; $('act-paid').value = String(e.deposit);
  }
  if (kind === 'burn' && e) { $('act-donation').value = String(halfOf(e.deposit)); $('act-towriter').value = String(halfOf(e.deposit)); }
}
function renderForm() {
  const refSel = $('act-ref'), load = $('act-load');
  const keepRef = refSel.value;
  clear(refSel).append(...cur().world.board.entries.map(e => h('option', { value: String(e.ref) }, `#${e.ref} ${short(e.datum.target)} · ${e.name}`)), h('option', { value: MISSING }, `#${cur().world.board.next} (no such entry)`));
  const optionValues = [...refSel.options].map(o => o.value);
  refSel.value = keepRef && keepRef !== MISSING && optionValues.includes(keepRef) ? keepRef : optionValues[0];
  if (!load.childNodes.length) {
    load.append(h('option', { value: '' }, '(none)'));
    OBSERVED.forEach((r, i) => load.append(h('option', { value: String(i) }, `${short(r.target)} · ${r.oobi}`)));
  }
  showFields();
}
function loadObserved() {
  const i = $('act-load').value;
  if (i === '') return;
  const r = OBSERVED[Number(i)];
  $('act-entrykind').value = r.kind; $('act-target').value = r.target; $('act-writer').value = r.writer; $('act-oobi').value = r.oobi;
  $('act-token').value = Array.from(r.target).slice(0, app.params.prefixLength).join('') + '-01';
  renderWhy();
}
function parseThreshold(text) {
  const parts = text.split(',').map(x => x.trim()).filter(x => x !== '');
  if (parts.length === 1 && /^\d+$/.test(parts[0])) return { kind: 'count', required: natural(parts[0], 'the threshold') };
  return { kind: 'weighted', clauses: [parts.map(p => { const [n, d] = p.includes('/') ? p.split('/') : [p, '1']; return { key: [natural(n, 'a weight'), natural(d, 'a weight')] }; })] };
}
function currentMove() {
  const kind = $('act-kind').value;
  const rule = app.params.rule;
  const keyOf = writer => (rule === 'namedKey' ? cardanoKey(writer) : null);
  if (kind === 'mint' || kind === 'update') {
    const target = $('act-target').value, writer = $('act-writer').value;
    const entry = kind === 'update' ? entryOf(cur().world.board, refOf()) : null;
    const out = { kind: $('act-entrykind').value, name: $('act-token').value, datum: { target, oobi: $('act-oobi').value, writer, date: $('act-date').value, key: entry ? entry.datum.key : keyOf(writer) }, paid: natural($('act-paid').value, 'the value paid'), atBoard: $('act-atboard').checked };
    if (kind === 'update') return { kind, ref: refOf(), out };
    return { kind, outs: Array.from({ length: natural($('act-copies').value, 'the number of copies', 1000) }, () => out) };
  }
  if (kind === 'burn') return { kind, ref: refOf(), burn: { tokenBurned: $('act-burned').checked, donation: natural($('act-donation').value, 'the treasury donation'), toWriter: natural($('act-towriter').value, 'the payment to the writer'), destination: $('act-destination').value } };
  if (kind === 'retire') return { kind, aid: $('act-aid').value };
  return { kind, aid: $('act-aid').value, keys: $('act-keys').value.split(',').map(x => x.trim()).filter(x => x !== '').map(x => natural(x, 'a key')), threshold: parseThreshold($('act-threshold').value) };
}
function renderWhy() {
  const kind = $('act-kind').value, box = clear($('act-why'));
  showFields();
  let move;
  try { move = currentMove(); } catch (e) { box.append(h('div', { class: 'cmp no' }, 'The move cannot be read: ' + e.message)); return; }
  const extra = evidenceFor(cur(), move, $('act-signer').value);
  const { record } = attempt(cur(), move, extra);
  box.append(h('div', { class: 'cmp ' + (record.result.ok ? 'ok' : 'no'), id: 'act-verdict' }, record.result.ok ? 'This move would be accepted.' : 'This move would be refused: ' + record.result.error + '. ' + (REASONS[record.result.error] ?? '')));
  if (kind === 'mint' || kind === 'update') {
    const text = $('act-date').value, parsed = parseDt(text);
    box.append(h('div', { class: 'tiny' }, 'date: ' + (parsed === null ? 'no parse' : instantLine(text))));
    const own = kind === 'update' ? ($('act-ref').value === MISSING ? null : entryOf(cur().world.board, Number($('act-ref').value))) : null;
    if (own && parsed !== null) {
      const a = instantOf(own.datum.date), b = instantOf(text);
      box.append(h('div', { class: 'tiny' }, `current entry: ${own.datum.date}. Compared as instants the new date is ${b > a ? 'later' : b < a ? 'earlier' : 'the same'}; as text it sorts ${text > own.datum.date ? 'after' : text < own.datum.date ? 'before' : 'equal to'} the current one.`));
    }
  }
}
function defaultsFor(kind) {
  if (kind === 'mint' || kind === 'update') {
    const o = OBSERVED[0];
    if (!$('act-target').value) { $('act-target').value = o.target; $('act-writer').value = o.writer; $('act-oobi').value = o.oobi; $('act-token').value = Array.from(o.target).slice(0, app.params.prefixLength).join('') + '-01'; }
    if (!$('act-date').value) $('act-date').value = '2026-12-11T10:00:00.000000+00:00';
  }
  if (!$('act-aid').value) $('act-aid').value = FREE_VIEW[0]?.aid ?? '';
  $('act-paid').value = $('act-paid').value || String(app.params.deposit);
}
function submitPending() {
  let move;
  try { move = currentMove(); } catch (e) { put(clear($('act-why')), h('div', { class: 'cmp no', id: 'act-verdict' }, 'The move cannot be read: ' + e.message)); return; }
  const extra = evidenceFor(cur(), move, $('act-signer').value);
  pushMove(move, extra, `typed move: ${moveLabel(move)}`, null);
}

function renderLedger() {
  const path = pathFromRoot(app.cursor).slice(0, pathFromRoot(app.cursor).indexOf(app.cursor) + 1).map(node).filter(n => n.record);
  const counts = Object.fromEntries(STEP_ROWS.map(r => [r.name, { shown: 0, broken: 0 }]));
  let last = {};
  for (const n of path) {
    last = stepProperties(n.record);
    for (const [name, r] of Object.entries(last)) { if (r.relevant) counts[name].shown += 1; if (!r.holds) counts[name].broken += 1; }
  }
  const led = clear($('ledger'));
  for (const row of STEP_ROWS) {
    const c = counts[row.name], lit = last[row.name]?.relevant && last[row.name]?.holds;
    led.append(h('details', { class: 'thm' + (lit ? ' lit' : '') + (c.broken ? ' broken' : '') + (c.shown ? ' seen' : ''), dataset: { id: row.name } },
      h('summary', {}, h('span', { class: 'ttl' }, row.name.replace(/_/g, ' ')), h('span', { class: 'st' }, c.broken ? 'broken' : lit ? 'shown by this step' : c.shown ? 'shown earlier' : 'not shown yet')),
      h('div', { class: 'body' }, h('div', { class: 'lean' }, 'OobiBoardGoals.lean: ' + row.name))));
  }
  $('found').textContent = 'shown in this play: ' + Object.values(counts).filter(c => c.shown).length + ' of ' + STEP_ROWS.length;
  const st = staticProperties(BOARD_LEAN_CORPUS);
  clear($('statics')).append(h('div', {}, 'Facts about dates, thresholds, rosters and refusal names, checked on the whole Lean corpus (' + BOARD_LEAN_CORPUS.dates.length + ' date texts): '),
    ...STATIC_ROWS.map(r => h('div', { class: 'static-row', dataset: { id: r.name } }, (st[r.name].holds ? '✓ ' : '✗ ') + r.name.replace(/_/g, ' '))));
}
function renderEvidence() {
  const box = clear($('ev-rows'));
  const ev = cur().evidence;
  box.append(h('div', { class: 'tiny' }, `${ev.verifies.length} introduction signatures · ${ev.burnVerifies.length} withdrawal signatures · ${ev.txSigned.length} transaction signatures · ${ev.witnessSigned.length} witness signatures`));
  for (const e of ev.verifies) box.append(h('div', { class: 'ev-line' }, `key ${e.key} signed the datum of ${short(e.datum.target)} written by ${short(e.datum.writer)} dated ${e.datum.date}`));
  for (const e of ev.burnVerifies) box.append(h('div', { class: 'ev-line' }, `key ${e.key} signed the withdrawal of entry #${e.withdrawal.ref} dated ${e.withdrawal.date} to ${e.withdrawal.destination}`));
  for (const k of ev.txSigned) box.append(h('div', { class: 'ev-line' }, `the transaction is signed by ${k}`));
  for (const d of ev.witnessSigned) box.append(h('div', { class: 'ev-line' }, `the witness ${short(d.writer)} signed its record dated ${d.date}`));
}
function renderDates() {
  const a = $('dt-input').value, b = $('dt-other').value;
  const pa = parseDt(a);
  $('dt-readout').textContent = pa === null ? `${JSON.stringify(a)}: malformed date (outside YYYY-MM-DDTHH:MM:SS.ffffff then +HH:MM or -HH:MM)` : `${a}\n  fields ${JSON.stringify(pa)}\n  instant ${instantLine(a)}`;
  const ia = instantOf(a), ib = instantOf(b), box = clear($('dt-compare'));
  if (ia === null || ib === null) { box.append(h('div', { class: 'cmp no' }, 'One of the two texts is malformed; the board refuses it before comparing.')); return; }
  const byText = a < b ? 'first sorts before second' : a > b ? 'first sorts after second' : 'equal texts';
  const byInstant = ia < ib ? 'first is earlier' : ia > ib ? 'first is later' : 'the same instant';
  const agree = (a < b) === (ia < ib) && (a === b) === (ia === ib);
  box.append(h('div', { class: 'cmp ' + (agree ? 'ok' : 'no'), id: 'dt-verdict' }, `As text: ${byText}. As instants: ${byInstant}. ${agree ? 'The orders agree here.' : 'The orders disagree: the board uses the instants.'}`));
}
function renderSwitchNote() {
  $('sw-note').textContent = (app.story ? `This story set the switches to its own values (${app.story.switches.rule === 'introduction' ? 'signed introduction' : 'named key'}, deposit ${app.story.switches.deposit}, witness records ${app.story.switches.witnessRecords ? 'on' : 'off'}); change them to replay it under others. ` : '') + `Prefix of a target in a token name: its first ${app.params.prefixLength} characters (a stand-in: the model leaves the hash opaque). Changing a switch replays the current play under the new value.`;
}
function render() {
  renderTree(); renderPlaybar(); renderWhere(); renderNarration(); renderMoney(); renderBranches(); renderForm(); renderWhy(); renderLedger(); renderEvidence(); renderDates(); renderSwitchNote();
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
  try { saved = localStorage.getItem('oobi-board-theme'); } catch (e) { saved = null; }
  if (saved) document.documentElement.dataset.theme = saved;
}
function toggleTheme() {
  const dark = document.documentElement.dataset.theme === 'dark' || (document.documentElement.dataset.theme !== 'light' && window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  const next = dark ? 'light' : 'dark';
  document.documentElement.dataset.theme = next;
  try { localStorage.setItem('oobi-board-theme', next); } catch (e) { /* storage may be unavailable */ }
}
function setSwitch(patch) {
  stopPlay();
  app.params = { ...app.params, ...patch };
  recompute();
  render();
}

/* ---- self-test ------------------------------------------------------------ */
function runSelftest() {
  const problems = [];
  const report = checkCorpus(BOARD_LEAN_CORPUS);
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
  const st = staticProperties(BOARD_LEAN_CORPUS);
  for (const [name, r] of Object.entries(st)) if (!r.holds) problems.push('static ' + name + ' fails');
  playStory(1);
  window.__selftest = { ok: problems.length === 0, problems, stories: SCENARIOS.length, cells: report.cells };
  document.title = (problems.length ? 'FAIL' : 'PASS') + ' — the OOBI board self-test';
  const out = $('selftest-out'); out.hidden = false; out.textContent = JSON.stringify(window.__selftest, null, 1);
}

/* ---- wiring --------------------------------------------------------------- */
function wire() {
  const picker = $('story-picker');
  picker.append(h('option', { value: 'free' }, 'Free play: an empty board'));
  for (const sc of SCENARIOS) picker.append(h('option', { value: String(sc.id) }, `${sc.id}. ${sc.title}`));
  picker.addEventListener('change', () => { if (picker.value === 'free') { stopPlay(); startFresh(); defaultsFor('mint'); render(); } else playStory(picker.value); });
  $('hist-first').addEventListener('click', () => { stopPlay(); goTo(0); });
  $('hist-prev').addEventListener('click', () => { stopPlay(); const p = node(app.cursor).parent; if (p !== null) goTo(p); });
  $('hist-next').addEventListener('click', () => { stopPlay(); stepForward(); });
  $('hist-last').addEventListener('click', () => { stopPlay(); goTo(forwardPath(app.cursor).at(-1)); });
  $('btn-play').addEventListener('click', togglePlay);
  $('scrub').addEventListener('input', () => { stopPlay(); const path = pathFromRoot(app.cursor); const t = path[Number($('scrub').value)]; if (t !== undefined) goTo(t); });
  $('btn-theme').addEventListener('click', toggleTheme);
  $('btn-reset').addEventListener('click', () => { stopPlay(); picker.value = 'free'; startFresh(); defaultsFor('mint'); render(); });
  $('sw-rule').addEventListener('change', () => setSwitch({ rule: $('sw-rule').value }));
  $('sw-deposit').addEventListener('change', () => {
    let v;
    try { v = natural($('sw-deposit').value, 'The deposit'); if (v % 2 !== 0) throw new Error('The deposit must be an even number of lovelace: how an odd deposit splits on a burn is not decided, so the model has none.'); }
    catch (e) { $('sw-note').textContent = e.message; $('sw-deposit').value = String(app.params.deposit); return; }
    setSwitch({ deposit: v });
  });
  $('sw-witness').addEventListener('change', () => setSwitch({ witnessRecords: $('sw-witness').checked }));
  $('act-kind').addEventListener('change', () => { defaultsFor($('act-kind').value); fillFromEntry(); renderWhy(); });
  $('act-ref').addEventListener('change', () => { fillFromEntry(); renderWhy(); });
  for (const id of ['act-entrykind', 'act-signer', 'act-atboard', 'act-burned']) $(id).addEventListener('change', renderWhy);
  for (const id of ['act-target', 'act-writer', 'act-oobi', 'act-date', 'act-token', 'act-paid', 'act-copies', 'act-donation', 'act-towriter', 'act-destination', 'act-aid', 'act-keys', 'act-threshold']) $(id).addEventListener('input', renderWhy);
  $('act-load').addEventListener('change', loadObserved);
  $('act-submit').addEventListener('click', submitPending);
  $('dt-input').addEventListener('input', renderDates);
  $('dt-other').addEventListener('input', renderDates);
  const params = new URLSearchParams(window.location.search);
  const want = params.get('story');
  $('act-atboard').checked = true; $('act-burned').checked = true;
  defaultsFor('mint');
  playStory(SCENARIOS.some(sc => String(sc.id) === want) ? want : 1);
  if (params.get('selftest') === '1') runSelftest();
}
window.OB = { app, node, playStory, pushMove, attempt, currentMove, evidenceFor, goTo, cur, leanVerdict, SCENARIOS, BOARD_LEAN_CORPUS, Core, Props, startFresh, render, runSelftest, pathFromRoot, setSwitch, recompute };
initTheme();
wire();
