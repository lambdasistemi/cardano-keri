/* ===================== the page ===================== */
// Everything above this line is the machine (the core slices, the stories, the Lean corpus). The page only draws and drives it.
const $ = id => document.getElementById(id);
const SVGNS = 'http://www.w3.org/2000/svg';
function setAttrs(e, attrs) {
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') e.setAttribute('class', v);
    else if (k === 'dataset') for (const [dk, dv] of Object.entries(v)) e.dataset[dk] = String(dv);
    else if (k.startsWith('on') && typeof v === 'function') e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? '' : String(v));
  }
  return e;
}
const addKids = (e, kids) => { for (const c of kids.flat(Infinity)) { if (c === null || c === undefined || c === false) continue; e.append(typeof c === 'object' ? c : String(c)); } return e; };
const h = (tag, attrs, ...kids) => addKids(setAttrs(document.createElement(tag), attrs), kids);
const sv = (tag, attrs, ...kids) => addKids(setAttrs(document.createElementNS(SVGNS, tag), attrs), kids);
const clear = e => { e.replaceChildren(); return e; };
const cap = s => s.charAt(0).toUpperCase() + s.slice(1);
const plural = (n, one, many) => n + ' ' + (n === 1 ? one : many);
const QS = new URLSearchParams(typeof location !== 'undefined' ? location.search : '');

/* ---- the stories, grouped in chapters, and free play ---- */
const CHAPTERS = {
  1: 'A leaked key against a stale checkpoint', 2: 'One attestation, many consumers', 3: 'An attestation names its checkpoint event',
  4: 'An unwilling authority: starved and dragged', 5: 'Public witnesses against private witnesses', 6: 'The suspension', 7: 'The log keeps its own books' };
const FREE = '__free';
const FREE_REGISTRATION = { said: 100, inception: { key: 10, next: 11, witnesses: [1, 2, 3], threshold: 2 }, receipts: [1, 2, 3], faultBound: 0, window: 10, bond: 5, freezeBond: 50, willing: false, witnessesPublic: true };
const STORIES = SCENARIOS.slice().sort((a, b) => a.order - b.order);
const STORY_NUMBER = Object.fromEntries(STORIES.map((s, i) => [s.story, i + 1]));
const storyByName = n => STORIES.find(s => s.story === n);
const FREE_STORY = { story: FREE, chapter: 0, order: 0, title: 'Free play', goal: 'A fresh registration with an unwilling controller and public witnesses. Every move is yours; the tree keeps every branch.',
  registration: FREE_REGISTRATION, steps: [], forks: [], bullets: [] };
const stepKey = a => canon(a);

/* ---- the lean corpus index: the Lean's own verdict on this exact state and move ---- */
let CELL_INDEX = null;
function leanCells() {
  if (CELL_INDEX) return CELL_INDEX;
  const idx = new Map();
  const put = (before, cell) => idx.set(canon(before) + '|' + canon(cell.action), cell.result);
  const fold = (st, cells) => { let cur = st; for (const c of cells) { put(cur, c); if (c.result.ok) cur = { ...cur, ...c.result.ok }; } return cur; };
  for (const st of LEAN_CORPUS.stories) {
    const states = [st.initial]; let cur = st.initial;
    for (const c of st.trunk) { put(cur, c); if (c.result.ok) cur = { ...cur, ...c.result.ok }; states.push(cur); }
    for (const f of st.forks) fold(states[f.after], f.cells);
  }
  for (const st of LEAN_CORPUS.leanStories) {
    let cur = st.initial;
    for (const c of st.trunk) { put(cur, c); if (c.result.ok) cur = { ...cur, ...c.result.ok }; }
    for (const f of st.forks) put(cur, f.cell);
  }
  LEAN_CORPUS.grid.cells.forEach(c => put(LEAN_CORPUS.grid.bases[c.base].state, c));
  return (CELL_INDEX = idx);
}
// 'agrees' | 'differs' | 'unasked' for one record
function leanVerdict(rec) {
  const r = leanCells().get(canon(rec.before) + '|' + canon(rec.action));
  if (!r) return { kind: 'unasked' };
  const mine = rec.ok ? { ok: 1 } : { err: rec.reason };
  if (r.err !== undefined) return rec.ok || rec.reason !== r.err ? { kind: 'differs', lean: r.err } : { kind: 'agrees', lean: r.err };
  if (!rec.ok) return { kind: 'differs', lean: 'accepted' };
  const want = { ...rec.before, ...r.ok };
  return eq(want, rec.after) ? { kind: 'agrees', lean: 'accepted' } : { kind: 'differs', lean: 'another post-state' };
}

/* ---- the tree of the play over immutable sessions ---- */
let app = null;
let nodeSeq = 0;
function newNode(parent, props) {
  const n = { id: 'n' + (++nodeSeq), parent: parent ? parent.id : null, children: [], last: null, ...props };
  app.nodes.set(n.id, n);
  if (parent) { parent.children.push(n.id); parent.last = n.id; }
  return n;
}
const nodeOf = id => app.nodes.get(id);
function pathTo(id) { const p = []; for (let n = nodeOf(id); n; n = n.parent ? nodeOf(n.parent) : null) p.unshift(n); return p; }
const currentPath = () => pathTo(app.cur);
function forwardPath(id) { const p = []; for (let n = nodeOf(id); n; n = n.last ? nodeOf(n.last) : null) p.push(n); return p; }
const leafOf = id => forwardPath(id).pop();
const nextOfNode = id => { const n = nodeOf(id); return n.last ? nodeOf(n.last) : null; };
function nodeKind(rec) { return rec ? (ctorOf(rec.action)[0] === 'tick' && rec.ok ? 'time' : rec.ok ? 'ok' : 'no') : 'start'; }
function addMove(parent, action, extra) {
  const { session, record, outside } = attempt(parent.session, action);
  if (!record) { app.outside = outside; return null; }
  const a = ctorOf(action)[0];
  return newNode(parent, { session, record, who: actorOf(action), say: (extra && extra.say) || (ACTOR_NAME[actorOf(action)] + ': ' + describeAction(action, sessionState(parent.session))),
    kind: nodeKind(record), branch: (extra && extra.branch) || null, title: (extra && extra.title) || null, expect: extra && extra.expect, story: !!extra, pinned: extra && extra.exhibits, rows: null, verb: a });
}
function buildApp(story) {
  app = { story, nodes: new Map(), root: null, cur: null, playing: false, timer: null, actor: 'hunter', found: new Set(), pending: null, unfold: false, past: false, rewinding: false };
  const session = newSession(story.registration);
  const root = newNode(null, { session, record: null, who: null, say: story.goal, kind: 'start', branch: null, title: null, rows: null });
  app.root = root;
  let cur = root; const trunk = [root];
  story.steps.forEach((s, i) => { cur = addMove(cur, s.action, { say: s.say, expect: s.expect, exhibits: s.exhibits, branch: 'trunk' }); trunk.push(cur); });
  story.forks.forEach(f => {
    let at = trunk[f.after];
    f.steps.forEach((s, i) => { at = addMove(at, s.action, { say: s.say, expect: s.expect, exhibits: s.exhibits, branch: f.id, title: i === 0 ? f.title : null }); });
    trunk[f.after].last = trunk[f.after].children[0] || null;
  });
  // the trunk is the branch taken by default
  trunk.forEach((n, i) => { if (i + 1 < trunk.length) n.last = trunk[i + 1].id; });
  app.trunk = trunk.map(n => n.id);
  app.punch = story.punchline !== undefined ? story.punchline + 1 : lastAcceptedIndex(trunk);
  app.cur = root.id;
  return app;
}
function lastAcceptedIndex(trunk) {
  for (let i = trunk.length - 1; i > 0; i--) if (trunk[i].record.ok) return i;
  return trunk.length - 1;
}
const punchNode = () => nodeOf(app.trunk[Math.min(app.punch, app.trunk.length - 1)]);

/* ---- the theorem rows along the current branch ---- */
function rowsOf(node) {
  if (!node.record) return null;
  if (!node.rows) node.rows = rowsAt(node.session, node.session.steps.length - 1, app.story.story !== FREE);
  return node.rows;
}
function ledgerSoFar() {
  const out = {};
  for (const t of TH) out[t.name] = { exhibited: 0, held: 0, broken: 0 };
  for (const n of currentPath()) {
    const rows = rowsOf(n);
    if (!rows) continue;
    for (const [name, r] of Object.entries(rows)) { if (r.exhibited) { out[name].exhibited++; if (r.holds) out[name].held++; } if (!r.holds) out[name].broken++; }
  }
  return out;
}
const titleOf = name => THEOREM_TITLES[name] || name.replace(/_/g, ' ');
