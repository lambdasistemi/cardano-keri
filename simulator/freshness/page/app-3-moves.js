/* ---- what can happen next: the moves the machine would be asked about, from the state we are at ---- */
const ACTOR_ORDER = ['controller', 'hunter', 'attacker', 'witnesses', 'clock'];
const INTEREST = {
  controller: 'holds the identifier\'s current key and its witnesses; wants to keep control, and to attest her own checkpoint',
  hunter: 'holds a connection to the witnesses while they answer outsiders; wants to advance a stale checkpoint, or claim or refute a suspension, for the bond',
  attacker: 'holds keys the controller rotated away from, and perhaps a witness key; wants a consumer to accept what they sign',
  witnesses: 'receipt the controller\'s events, sometimes late; an honest witness reports exactly what it has receipted',
  clock: 'time passes: attestations age, windows elapse',
};
const needsOf = a => ({ tag: needsTag(a), text: presents(a) });
const NEEDS_WORDS = { keys: 'signature', own: 'own act', public: 'public witness', held: 'held', log: 'log it can obtain', open: 'open to anyone' };
const maxOf = xs => xs.reduce((m, x) => Math.max(m, x), 0);
const freshDigest = s => { let d = 1000 + s.kel.length; while (s.kel.some(e => e.said === d)) d++; return d; };
const bestToken = (s, holder) => { const ts = s.tokens.filter(t => !holder || t.holder === holder); return (ts.find(t => t.attestation.ee === s.checkpoint) || ts[0] || { attestation: null }).attestation; };
const upperFor = (s, c, att) => {
  const base = s.now + 5;
  if (c.requirement && att) { const u = att.attestedAt + c.requirement.maxAge; return u >= s.now + 1 ? Math.min(u, base) : base; }
  return base;
};
function offersFor(s) {
  const out = [], seen = new Set();
  const add = a => { const k = canon(a); if (!seen.has(k)) { seen.add(k); out.push({ action: a, actor: actorOf(a), label: describeAction(a, s) }); } };
  const n = s.kel.length, lat = latestEstablishment(s.kel), ks = lat ? lat[1] : null, ros = ks ? ks.witnesses : [];
  const maxKey = maxOf(s.kel.flatMap(e => { const k = keyStateOf(e); return k ? [k.key, k.next] : []; }));
  const maxW = maxOf(s.kel.flatMap(e => [...(keyStateOf(e) ? keyStateOf(e).witnesses : []), ...receiptors(e)]));
  const said = freshDigest(s);
  // time
  add({ tick: { by_: 1 } }); add({ tick: { by_: 5 } }); add({ tick: { by_: s.window } });
  // the controller's log
  if (ks) {
    const thr = ks.threshold;
    add({ rotate: { said, next: maxKey + 1, witnesses: ros, threshold: thr, receipts: ros } });
    const fresh3 = [maxW + 1, maxW + 2, maxW + 3];
    add({ rotate: { said, next: maxKey + 1, witnesses: fresh3, threshold: 2, receipts: fresh3.slice(0, 2) } });
    add({ rotate: { said, next: maxKey + 1, witnesses: fresh3, threshold: 2, receipts: [...ros.slice(0, thr), ...fresh3.slice(0, 2)] } });
    add({ interact: { said, seals: [{ issue: { credential: 7 } }], receipts: ros } });
    add({ interact: { said, seals: [{ revoke: { credential: 7 } }], receipts: ros } });
    add({ interact: { said, seals: [{ delegate: { child: 9 } }], receipts: ros } });
  }
  add({ setPublic: { pub: !s.witnessesPublic } });
  add({ serve: { upTo: n } });
  if (s.served > 1) add({ serve: { upTo: s.served - 1 } });
  s.kel.forEach((e, i) => {
    const rr = eraseDups(receiptRoster(s.kel, i)).filter(w => !receiptors(e).includes(w));
    if (rr.length) add({ receipt: { i, ws: rr } });
  });
  // the attacker
  eraseDups(s.kel.flatMap(e => { const k = keyStateOf(e); return k ? [k.key] : []; })).filter(k => !s.leaked.includes(k)).slice(0, 3).forEach(k => add({ leak: { key: k } }));
  ros.filter(w => !s.compromised.includes(w)).slice(0, 2).forEach(w => add({ compromise: { w } }));
  const stale = factsOf(s.kel.slice(0, s.checkpoint + 1));
  s.compromised.forEach(w => { if (stale) add({ forge: { w, dt: s.now, facts: stale } }); });
  // anyone
  for (const p of PARTIES) {
    ros.slice(0, 12).forEach(w => add({ query: { party: p, w } }));
    const held = s.replies.filter(h => h.holder === p).map(h => h.reply);
    const groups = new Map();
    for (const r of held) { const k = canon(r.facts); if (!groups.has(k)) groups.set(k, []); const g = groups.get(k); if (!g.some(x => x.witness === r.witness)) g.push(r); }
    for (const g of groups.values()) add({ mint: { party: p, upper: s.now + 10, replies: g } });
    s.tokens.filter(t => t.holder === p).forEach(t => add({ burn: { party: p, a: t.attestation } }));
    s.kel.forEach((e, i) => { if (s.checkpoint < i && keyStateOf(e)) add({ advance: { party: p, to: i } }); });
    const nx = nextEstablishment(s.kel, s.checkpoint);
    if (nx !== null) add({ suspend: { party: p, rotation: nx } });
    if (s.claim) add({ refute: { party: p, rotation: s.claim.rotation } });
    add({ settle: { party: p } });
    add({ lift: { party: p } });
  }
  // consumers
  const cur = ks && checkpointState(s);
  const signers = eraseDups([...(cur ? [cur.key] : []), ...s.leaked]);
  for (const c of CONSUMERS) for (const p of PARTIES) for (const k of signers) {
    if (!canSign(s, p, k) && p !== 'attacker') continue;
    const att = bestToken(s, null);
    add({ spend: { c, party: p, signer: k, upper: upperFor(s, c, att), a: c.requirement ? att : null } });
  }
  const seals = eraseDups(anchors(s.kel).filter(z => ctorOf(z)[0] !== 'revoke').map(z => canon(z))).map(z => JSON.parse(z));
  const queries = seals.map(z => { const [k, d] = ctorOf(z); return k === 'delegate' ? { delegated: { child: d.child } } : { valid: { credential: d.credential } }; });
  for (const c of [lenient, anchorLatest, anchorEstablishment]) for (const p of ['hunter', 'controller']) for (const view of eraseDups([n - 1, Math.max(s.checkpoint, n - 2)])) for (const q of queries) {
    const att = bestToken(s, null);
    add({ consume: { c, party: p, view, query: q, upper: upperFor(s, c, att), a: c.requirement ? att : null } });
  }
  return out;
}
function classify(s, extra) {
  const all = offersFor(s);
  for (const e of extra) if (!all.some(o => eq(o.action, e))) all.push({ action: e, actor: actorOf(e), label: describeAction(e, s) });
  const ok = [], no = [];
  for (const o of all) { const r = step(s, o.action); (r.ok ? ok : no).push({ ...o, reason: r.ok ? null : r.reason }); }
  return { ok, no };
}
const sameAction = (a, b) => eq(a, b);

/* ---- the continuations already in the tree, the moves, the refused ---- */
function renderNext() {
  const node = nodeOf(app.cur), s = sessionState(node.session);
  const conts = node.children.map(nodeOf);
  const storyNext = nodeOf(app.cur).last ? nodeOf(nodeOf(app.cur).last) : null;
  const bx = clear($('branches'));
  conts.forEach(c => {
    const isNext = c.id === node.last;
    bx.append(h('button', { type: 'button', class: 'branch' + (isNext ? ' on' : ''), dataset: { id: c.id }, onclick: () => { stopPlay(); goTo(c.id); } },
      h('span', { class: isNext ? 'go' : 'fork-t' }, isNext ? '› next' : '⋔ ' + (c.title || 'another branch')),
      h('span', { class: 'who' }, shortWho(c.who)),
      h('span', { class: 'txt' }, describeAction(c.record.action, c.record.before)),
      h('span', { class: 'res ' + (c.record.ok ? 'ok' : 'no') }, c.record.ok ? '✓' : '✗ ' + c.record.reason)));
  });
  const nextAction = storyNext && storyNext.record ? storyNext.record.action : null;
  const { ok, no } = classify(s, nextAction ? [nextAction] : []);
  const grid = clear($('next-moves'));
  const storyMode = app.story.story !== FREE && !app.unfold && !!nextAction;
  const actors = ACTOR_ORDER.filter(a => ok.some(o => o.actor === a) || (storyMode && nextAction && actorOf(nextAction) === a));
  for (const a of actors) {
    const mine = ok.filter(o => o.actor === a);
    const spot = storyMode && nextAction && actorOf(nextAction) === a;
    const card = h('div', { class: 'mover' + (spot ? ' spot' : '') + (storyMode && !spot ? ' folded' : '') + (a === app.actor ? ' on' : ''), dataset: { actor: a } },
      h('button', { type: 'button', class: 'actor' + (a === app.actor ? ' on' : ''), dataset: { actor: a }, onclick: () => selectActor(a) }, ACTOR_NAME[a] === 'time' ? 'Time' : cap(ACTOR_NAME[a])),
      h('p', { class: 'interest' }, INTEREST[a]));
    const acts = h('div', { class: 'acts' });
    const moves = h('span', { class: 'inv-lbl' }, 'moves · each is a transaction or an off-chain act');
    acts.append(moves);
    for (const o of mine) {
      const nd = needsOf(o.action), glow = spot && nextAction && sameAction(o.action, nextAction);
      acts.append(h('button', { type: 'button', class: 'act' + (glow ? ' glow' : ''), dataset: { kind: ctorOf(o.action)[0], actor: a }, title: nd.text, onclick: () => playMove(o.action) },
        o.label, h('span', { class: 'needs ' + nd.tag }, NEEDS_WORDS[nd.tag])));
      acts.append(h('button', { type: 'button', class: 'ghost act-edit', title: 'set the numbers of this move', onclick: () => openForm(o.action) }, '✎'));
    }
    if (!mine.length) acts.append(h('span', { class: 'none' }, 'nothing the machine would accept from here'));
    card.append(acts);
    grid.append(card);
  }
  if (storyMode) grid.append(h('button', { type: 'button', class: 'ghost', id: 'unfold', onclick: () => { app.unfold = true; renderNext(); } },
    `${plural(actors.length - 1, 'other person could', 'other people could')} also move · show all`));
  // the refused, one line per reason
  const byReason = new Map();
  for (const o of no) { if (!byReason.has(o.reason)) byReason.set(o.reason, []); byReason.get(o.reason).push(o); }
  $('refused-summary').textContent = `what the machine refuses now: ${no.length} moves, ${byReason.size} reasons`;
  const rl = clear($('refused-list'));
  for (const [reason, os] of [...byReason.entries()].sort((a, b) => b[1].length - a[1].length)) {
    rl.append(h('div', { class: 'refused-row' }, h('b', { class: 'mono' }, reason), h('span', { class: 'why' }, cap(explain(reason)) + '.'),
      h('span', { class: 'tiny' }, os.slice(0, 4).map(o => shortWho(o.actor) + ' ' + shortVerb(o.action)).join(', ') + (os.length > 4 ? ` and ${os.length - 4} more` : ''))));
  }
}
// Choosing an actor (a pill, a move card, a figure of the scene) makes every open move form act as that actor: the party field of the
// composer and of the inline form follows the clicked actor, so what is submitted is what was chosen.
function selectActor(a) {
  app.actor = a;
  for (const sel of document.querySelectorAll('#manual-fields select[data-key="party"], #act-fields select[data-key="party"]')) if ([...sel.options].some(o => o.value === a)) sel.value = a;
  renderNext(); renderActors();
  if (!$('act-form').hidden) previewForm();
}
// a move: follow the branch that already tried it, or open a new one
// a number the page cannot compute exactly is not a move of the machine: nothing is played, no theorem is read
const RANGE_WORDS = 'outside the numbers this page computes exactly (0 to ' + Number.MAX_SAFE_INTEGER + '); the Lean has no such limit, so this page decides nothing and no theorem is read';
function rangeNote(reason) {
  const msg = RANGE_WORDS + ' (' + reason + ')';
  $('slot-msg').textContent = msg; $('slot-msg').className = 'tiny range-note'; toast(cap(msg));
}
function playMove(action) {
  stopPlay();
  const node = nodeOf(app.cur);
  const same = node.children.map(nodeOf).find(c => sameAction(c.record.action, action));
  if (same) return goTo(same.id);
  const child = addMove(node, action);
  if (!child) return rangeNote(app.outside);
  node.last = child.id;
  app.past = true;
  goTo(child.id);
}

/* ---- the numbers of one move: the inline form ---- */
const FORM_KEYS = ['by_', 'upper', 'view', 'to', 'rotation', 'i', 'said', 'next', 'threshold', 'upTo', 'key', 'w', 'dt', 'signer'];
function openForm(action) {
  const [k, d] = ctorOf(action);
  app.pending = { kind: k, data: JSON.parse(JSON.stringify(d)) };
  const f = clear($('act-fields'));
  for (const key of FORM_KEYS) if (typeof d[key] === 'number') f.append(h('label', {}, key === 'by_' ? 'time to pass' : key === 'upper' ? 'upper validity bound' : key, h('input', { type: 'number', min: 0, step: 1, value: d[key], dataset: { key } })));
  for (const key of ['party']) if (d[key]) f.append(h('label', {}, 'who', h('select', { dataset: { key } }, PARTIES.map(p => h('option', { value: p, selected: p === d[key] ? true : null }, partyName(p))))));
  $('act-form').hidden = false; $('act-why').textContent = ''; $('act-why').className = '';
  previewForm();
}
function formAction() {
  const p = app.pending; if (!p) return null;
  const d = JSON.parse(JSON.stringify(p.data));
  for (const inp of $('act-fields').querySelectorAll('[data-key]')) {
    const key = inp.dataset.key; d[key] = inp.localName === 'select' ? inp.value : Number(inp.value);
  }
  return { [p.kind]: d };
}
function previewForm() {
  const a = formAction(); if (!a) return;
  const s = sessionState(nodeOf(app.cur).session), r = step(s, a), why = $('act-why');
  why.className = r.ok ? 'ok' : 'no';
  why.textContent = r.ok ? 'The machine would accept this.' : outsideDomain(r.reason) ? cap(RANGE_WORDS) + ` (${r.reason}).` : `The machine would refuse: ${r.reason} — ${explain(r.reason)}.`;
}
function wireForm() {
  $('act-fields').addEventListener('input', previewForm);
  $('act-fields').addEventListener('change', previewForm);
  $('act-submit').addEventListener('click', () => { const a = formAction(); if (!a) return; $('act-form').hidden = true; app.pending = null; playMove(a); });
  $('act-cancel').addEventListener('click', () => { $('act-form').hidden = true; app.pending = null; });
}

/* ---- time ---- */
function moveSlot(target) {
  const s = sessionState(nodeOf(app.cur).session);
  const msg = $('slot-msg');
  if (!Number.isSafeInteger(target) || target < 0) { msg.textContent = 'a time is a natural number'; return; }
  if (target < s.now) { msg.textContent = 'time does not run back: use ‹ to go back along the play'; return; }
  msg.textContent = ''; msg.className = 'tiny';
  if (target === s.now) return;
  playMove({ tick: { by_: target - s.now } });
}
function wireSlot() {
  $('slot-plus1').addEventListener('click', () => playMove({ tick: { by_: 1 } }));
  $('slot-plusw').addEventListener('click', () => playMove({ tick: { by_: sessionState(nodeOf(app.cur).session).window } }));
  $('slot-input').addEventListener('change', () => moveSlot(Number($('slot-input').value)));
}

/* ---- the actors and the manual composer ---- */
function renderActors() {
  const box = clear($('actors'));
  for (const a of ['controller', 'hunter', 'attacker']) box.append(h('button', { type: 'button', class: 'actor' + (a === app.actor ? ' on' : ''), dataset: { actor: a }, onclick: () => selectActor(a) }, `${CAST[a].name}, ${CAST[a].role}`));
  const c = CAST[app.actor];
  $('actor-blurb').textContent = c ? `${c.name} holds ${c.holds}. ${c.name} wants ${c.wants}.` : '';
}
const ACTION_KINDS = Object.keys(ACTION_SCHEMA.sum);
function defaultAction(kind, s) {
  const lat = latestEstablishment(s.kel), ks = lat ? lat[1] : { key: 0, next: 1, witnesses: [1], threshold: 1 };
  const p = app.actor || 'hunter';
  const D = {
    tick: { by_: 1 }, rotate: { said: freshDigest(s), next: maxOf([ks.key, ks.next]) + 1, witnesses: ks.witnesses, threshold: ks.threshold, receipts: ks.witnesses },
    interact: { said: freshDigest(s), seals: [{ issue: { credential: 7 } }], receipts: ks.witnesses }, receipt: { i: 0, ws: [] }, serve: { upTo: s.kel.length },
    setPublic: { pub: !s.witnessesPublic }, leak: { key: ks.key }, compromise: { w: ks.witnesses[0] || 1 }, query: { party: p, w: ks.witnesses[0] || 1 },
    forge: { w: s.compromised[0] || 1, dt: s.now, facts: factsOf(s.kel) || { s: 0, d: 0, ee: 0, k: 0, n: 0, b: [], bt: 1 } },
    advance: { party: p, to: Math.max(s.checkpoint + 1, 1) }, suspend: { party: p, rotation: nextEstablishment(s.kel, s.checkpoint) ?? 1 }, refute: { party: p, rotation: s.claim ? s.claim.rotation : 1 },
    settle: { party: p }, lift: { party: p }, mint: { party: p, upper: s.now + 10, replies: s.replies.filter(x => x.holder === p).map(x => x.reply).slice(0, 3) },
    burn: { party: p, a: (s.tokens[0] || { attestation: { s: 0, d: 0, ee: 0, k: 0, n: 0, attestedAt: 0, count: 1 } }).attestation },
    spend: { c: lenient, party: p, signer: ks.key, upper: s.now + 5, a: null },
    consume: { c: lenient, party: p, view: Math.max(0, s.kel.length - 1), query: { valid: { credential: 7 } }, upper: s.now + 5, a: null },
  };
  return D[kind];
}
function renderManual() {
  const sel = $('manual-kind');
  if (!sel.options.length) for (const k of ACTION_KINDS) sel.append(h('option', { value: k }, describeKind(k)));
  fillManualFields();
}
const describeKind = k => ({ tick: 'let time pass', rotate: 'rotate the keys', interact: 'anchor seals', receipt: 'late receipt', serve: 'serve events to outsiders', setPublic: 'make the witnesses public or private',
  leak: 'a key leaks', compromise: 'take a witness key', query: 'ask a witness', forge: 'forge a witness reply', advance: 'advance the checkpoint', suspend: 'claim a suspension', refute: 'refute the claim',
  settle: 'settle the claim', lift: 'lift the suspension', mint: 'mint an attestation', burn: 'burn an attestation', spend: 'spend as keys', consume: 'read anchored content' })[k] || k;
function fillManualFields() {
  const kind = $('manual-kind').value || ACTION_KINDS[0];
  const d = defaultAction(kind, sessionState(nodeOf(app.cur).session)) || {};
  const f = clear($('manual-fields'));
  for (const [key, v] of Object.entries(d)) {
    const simple = typeof v === 'number' || typeof v === 'boolean' || PARTIES.includes(v);
    f.append(h('label', {}, key, simple
      ? (typeof v === 'boolean' ? h('select', { dataset: { key } }, h('option', { value: 'true', selected: v ? true : null }, 'yes'), h('option', { value: 'false', selected: v ? null : true }, 'no'))
        : typeof v === 'string' ? h('select', { dataset: { key } }, PARTIES.map(p => h('option', { value: p, selected: p === v ? true : null }, partyName(p))))
          : h('input', { type: 'number', min: 0, step: 1, value: v, dataset: { key } }))
      : h('textarea', { rows: 2, cols: 24, dataset: { key, json: '1' } }, JSON.stringify(v))));
  }
}
function manualAction() {
  const kind = $('manual-kind').value, d = {};
  for (const inp of $('manual-fields').querySelectorAll('[data-key]')) {
    const key = inp.dataset.key, v = inp.value;
    if (inp.dataset.json) { try { d[key] = JSON.parse(v); } catch (e) { return { error: key + ' is not valid JSON' }; } }
    else if (inp.localName === 'select') d[key] = v === 'true' ? true : v === 'false' ? false : v;
    else d[key] = Number(v);
  }
  return { action: { [kind]: d } };
}
function wireManual() {
  $('manual-kind').addEventListener('change', fillManualFields);
  $('manual-submit').addEventListener('click', () => {
    const m = manualAction();
    if (m.error) { $('manual-why').textContent = m.error; return; }
    const bad = validateAction(m.action);
    $('manual-why').textContent = bad ? `Not a move of the machine: ${bad}` : '';
    if (bad) return;
    playMove(m.action);
  });
}
