/* ---- words for the current state ---- */
const stateWord = s => (s.suspended ? 'Suspended' : s.claim ? 'A claim is open' : 'Following the log');
const stateClass = s => (s.suspended ? 'suspended' : s.claim ? 'claimed' : 'following');
const cpKeyState = s => checkpointState(s);
const shortVerb = a => {
  const [k, d] = ctorOf(a);
  switch (k) {
    case 'tick': return 'time +' + d.by_;
    case 'rotate': return 'rotate'; case 'interact': return 'anchor'; case 'receipt': return 'late receipt'; case 'serve': return 'serve';
    case 'setPublic': return d.pub ? 'go public' : 'go private'; case 'leak': return 'key leaks'; case 'compromise': return 'take key';
    case 'query': return 'ask ' + d.w; case 'forge': return 'forge ' + d.w; case 'advance': return 'advance'; case 'suspend': return 'claim';
    case 'refute': return 'refute'; case 'settle': return 'settle'; case 'lift': return 'lift'; case 'mint': return 'mint'; case 'burn': return 'burn';
    case 'spend': return 'spend'; case 'consume': return 'read'; default: return k;
  }
};
const shortWho = w => ({ controller: 'Alice', hunter: 'Hal', attacker: 'Mallory', witnesses: 'witnesses', clock: 'time' })[w] || '';
// what a step changed, in words
function effectWords(rec) {
  if (!rec.ok) return [];
  const b = rec.before, a = rec.after, out = [];
  if (a.kel.length > b.kel.length) { const e = a.kel[a.kel.length - 1]; out.push(`event ${a.kel.length - 1} joins the log (${keyStateOf(e) ? 'a rotation' : 'an interaction'}, receipted by ${list(receiptors(e))})`); }
  else if (!eq(a.kel, b.kel)) out.push('late receipts are added to the log');
  if (a.checkpoint !== b.checkpoint) out.push(`the checkpoint now stands at event ${a.checkpoint}, keys ${cpKeyState(a).key} / next ${cpKeyState(a).next}`);
  if (a.tokens.length > b.tokens.length) { const t = a.tokens[a.tokens.length - 1].attestation; out.push(`an attestation is minted: event ${t.ee}, ${plural(t.count, 'witness', 'witnesses')}, as of time ${t.attestedAt}`); }
  if (a.tokens.length < b.tokens.length) out.push('an attestation is burned');
  if (a.replies.length > b.replies.length) { const r = a.replies[a.replies.length - 1].reply; out.push(`witness ${r.witness} signs a reply dated ${r.dt}: the log up to event ${r.facts.s}, checkpoint event ${r.facts.ee}`); }
  if (a.accepted.length > b.accepted.length) { const x = a.accepted[a.accepted.length - 1]; out.push(`${consumerName(x.consumer)} accepts it${x.attestation ? ', reading the attestation dated ' + x.attestation.attestedAt : ''}`); }
  if (!b.claim && a.claim) out.push(`a claim on rotation ${a.claim.rotation} is open and its stake of ${a.claim.bond} is locked`);
  if (b.claim && !a.claim && !a.suspended) out.push('the claim is closed without a suspension');
  if (!b.suspended && a.suspended) out.push(`the checkpoint is suspended at rotation ${a.settled}`);
  if (b.suspended && !a.suspended) out.push('the suspension is lifted');
  if (a.payouts.length > b.payouts.length) { const p = a.payouts[a.payouts.length - 1]; out.push(`${partyName(p[0])} is paid ${p[1]}: the freeze bond with the stake back`); }
  if (a.slashed.length > b.slashed.length) { const p = a.slashed[a.slashed.length - 1]; out.push(`the stake of ${partyName(p.suspender)} (${p.amount}) is paid to ${partyName(p.refuter)}`); }
  if (a.reposts.length > b.reposts.length) { const p = a.reposts[a.reposts.length - 1]; out.push(`${partyName(p[0])} posts the freeze bond again (${p[1]})`); }
  if (a.leaked.length > b.leaked.length) out.push(`key ${a.leaked[a.leaked.length - 1]} is in the attacker's hands`);
  if (a.compromised.length > b.compromised.length) out.push(`witness ${a.compromised[a.compromised.length - 1]} signs for the attacker`);
  if (a.witnessesPublic !== b.witnessesPublic) out.push(a.witnessesPublic ? 'the witnesses answer outsiders' : 'the witnesses answer only the controller');
  if (a.served !== b.served) out.push(`the controller's agent serves the first ${a.served} events`);
  if (a.now !== b.now && !out.length) out.push(`time moves to ${a.now}`);
  return out;
}

/* ---- the header, the story bar, the play bar ---- */
function renderHeader() {
  const s = sessionState(nodeOf(app.cur).session);
  $('slot-now').textContent = String(s.now);
  $('slot-input').value = String(s.now);
  $('slot-msg').textContent = ''; $('slot-msg').className = 'tiny';
}
function renderStoryBar() {
  const st = app.story;
  $('story-goal').textContent = st.story === FREE ? st.goal : st.goal;
}
function renderPlaybar() {
  const p = currentPath(), fp = forwardPath(app.cur);
  const total = p.length - 1 + fp.length - 1, here = p.length - 1;
  $('hist-first').disabled = here === 0; $('hist-prev').disabled = here === 0;
  $('hist-next').disabled = here >= total; $('hist-last').disabled = here >= total;
  const sc = $('scrub'); sc.setAttribute('max', String(total)); sc.value = String(here);
  $('pos').textContent = here + ' / ' + total;
  $('btn-play').textContent = app.playing ? '❚❚' : '▶';
  $('btn-play').classList.toggle('on', app.playing);
  const pn = punchNode();
  const showCoda = app.cur === pn.id && !!pn.last && app.story.story !== FREE;
  $('btn-coda').classList.toggle('on', showCoda);
}
function renderWhere() {
  const node = nodeOf(app.cur), s = sessionState(node.session), ks = cpKeyState(s);
  const last = lastVerdict(node);
  const box = clear($('where'));
  box.append(
    h('span', { class: 'state ' + stateClass(s) }, stateWord(s)),
    h('span', {}, 'checkpoint at event ', h('b', { class: 'mono' }, String(s.checkpoint)), ks ? ` · keys ${ks.key} / next ${ks.next} · roster ${list(ks.witnesses)} (threshold ${ks.threshold})` : ''),
    h('span', {}, `log of ${plural(s.kel.length, 'event', 'events')}`),
    h('span', {}, plural(s.tokens.length, 'attestation', 'attestations')),
    h('span', {}, h('i', { class: 'lamp ' + (last ? (last.ok ? 'ok' : 'no') : '') }), last ? (last.ok ? 'last consumer accepted' : 'last consumer refused: ' + last.reason) : 'no consumer asked yet'),
    h('span', { class: 'sum b' }, 'freeze bond ' + (s.bondHeld ? s.freezeBond : 0)),
    h('span', { class: 'sum pool' }, 'stake ' + s.stakeHeld),
    h('span', { class: 'sum dreg' }, 'paid out ' + s.payouts.reduce((n, p) => n + p[1], 0)),
    h('span', { class: 'step' }, `time ${s.now} · step ${node.session.steps.length}`));
  box.dataset.state = stateWord(s);
}
// the last consumer decision (a spend or a read) on the way to this node
function lastVerdict(node) {
  const p = pathTo(node.id);
  for (let i = p.length - 1; i > 0; i--) { const k = ctorOf(p[i].record.action)[0]; if (k === 'spend' || k === 'consume') return { ok: p[i].record.ok, reason: p[i].record.reason, node: p[i] }; }
  return null;
}

/* ---- the tree of the play ---- */
function treeLayout() {
  const pos = new Map(); let nextRow = 1, maxDepth = 0, maxRow = 0;
  const place = (n, depth, row) => {
    pos.set(n.id, { x: 44 + depth * 76, y: 36 + row * 64, depth, row });
    maxDepth = Math.max(maxDepth, depth); maxRow = Math.max(maxRow, row);
    const same = n.children.find(c => c === n.last);
    if (same) place(nodeOf(same), depth + 1, row);
    for (const c of n.children) if (c !== n.last) place(nodeOf(c), depth + 1, nextRow++);
  };
  place(app.root, 0, 0);
  return { pos, w: 44 + maxDepth * 76 + 70, h: 36 + maxRow * 64 + 56 };
}
function renderTree() {
  const svg = clear($('tree')), { pos, w, h: ht } = treeLayout();
  svg.setAttribute('viewBox', `0 0 ${w} ${ht}`); svg.setAttribute('width', String(w)); svg.setAttribute('height', String(ht));
  const inPath = new Set(currentPath().map(n => n.id));
  const pn = punchNode().id;
  for (const n of app.nodes.values()) {
    if (!n.parent) continue;
    const a = pos.get(n.parent), b = pos.get(n.id);
    const d = a.row === b.row ? `M${a.x},${a.y} H${b.x}` : `M${a.x},${a.y} V${b.y} H${b.x}`;
    svg.append(sv('path', { class: 'edge' + (inPath.has(n.id) ? ' taken' : ''), d }));
  }
  for (const n of app.nodes.values()) {
    const p = pos.get(n.id);
    const cls = ['node', n.kind, n.id === app.cur ? 'here' : '', n.id === pn && app.story.story !== FREE ? 'punch' : ''].filter(Boolean).join(' ');
    const g = sv('g', { class: cls, dataset: { id: n.id, kind: n.kind }, transform: `translate(${p.x},${p.y})`, tabindex: 0, role: 'button', 'aria-label': (n.record ? shortWho(n.who) + ' ' + shortVerb(n.record.action) : 'the start') + (n.kind === 'no' ? ', refused' : '') });
    // the whole node, label included, is the target of a click: a transparent rectangle under the drawing
    g.append(sv('rect', { class: 'hit', x: -30, y: -20, width: 60, height: 66, fill: 'transparent' }), sv('circle', { r: 11 }), sv('text', { y: 4 }, n.kind === 'ok' ? '✓' : n.kind === 'no' ? '✗' : n.kind === 'time' ? 't' : '●'));
    if (n.id === pn && app.story.story !== FREE) g.append(sv('text', { class: 'star', x: 0, y: -15 }, '★'));
    if (n.children.length > 1) g.append(sv('text', { class: 'fork', x: 15, y: -8 }, '⋔'));
    g.append(sv('text', { class: 'who', y: 26 }, n.record ? shortWho(n.who) : 'start'));
    if (n.record) g.append(sv('text', { class: 'verb', y: 38 }, shortVerb(n.record.action)));
    g.addEventListener('click', () => { stopPlay(); goTo(n.id); });
    g.addEventListener('keydown', ev => { if (ev.key === 'Enter' || ev.key === ' ') { stopPlay(); goTo(n.id); } });
    svg.append(g);
  }
}

/* ---- the narration of the step we are at ---- */
function renderNarration() {
  const node = nodeOf(app.cur), box = clear($('narration'));
  if (!node.record) {
    box.append(h('div', { class: 'say' }, h('div', { class: 'who' }, app.story.story === FREE ? 'free play' : 'the story'), app.story.goal));
    if ((app.story.bullets || []).length) {
      const d = h('details', { class: 'bullets', open: true }, h('summary', { class: 'tiny' }, 'What this story shows'));
      for (const b of app.story.bullets) d.append(h('div', { class: 'blurb' }, h('b', {}, b.label + ': '), b.clauses.map(c => c.text + (c.note ? ' (here: ' + c.note + ')' : '')).join('; ') + '.'));
      box.append(d);
    }
    return;
  }
  const rec = node.record;
  box.append(h('div', { class: 'say' }, h('div', { class: 'who' }, ACTOR_NAME[node.who] || ''), node.say.replace(/^[^:]+: /, '')));
  if (node.title) box.append(h('div', { class: 'blurb' }, node.title));
  if (rec.ok) {
    const fx = effectWords(rec);
    box.append(h('div', { class: 'result ok' }, h('b', {}, '✓ accepted'), fx.length ? ': ' + fx.join('; ') : ''));
  } else box.append(h('div', { class: 'result no' }, h('b', {}, '✗ refused: ' + rec.reason), ' — ' + cap(explain(rec.reason)) + '.'));
  const lv = leanVerdict(rec);
  box.append(h('div', { class: 'tiny' }, lv.kind === 'agrees' ? `The Lean's own verdict on this exact state and move agrees (${lv.lean}).`
    : lv.kind === 'differs' ? `The Lean's own verdict differs: ${lv.lean}.` : 'The Lean was not asked about this exact step.'));
  const rows = rowsOf(node);
  const lit = Object.entries(rows).filter(([, r]) => r.exhibited).map(([n]) => n);
  if (lit.length) {
    const ex = h('div', { class: 'exh' });
    for (const n of lit.slice(0, 8)) ex.append(h('span', { class: 'tchip', title: n }, titleOf(n)));
    if (lit.length > 8) ex.append(h('span', { class: 'tchip' }, `and ${lit.length - 8} more`));
    box.append(ex);
  }
}

/* ---- going to a node, playing ---- */
function goTo(id, opts) {
  const prev = app.cur;
  app.cur = id;
  const n = nodeOf(id);
  const forward = n.parent === prev;
  render();
  if (forward && !(opts && opts.quiet) && n.record) playFx(n);
}
function stopPlay() { if (!app) return; app.playing = false; if (app.timer) { clearTimeout(app.timer); app.timer = null; } renderPlaybar(); }
function togglePlay() {
  if (app.playing) return stopPlay();
  app.playing = true;
  if (!nextOfNode(app.cur)) { app.playing = false; return renderPlaybar(); }
  const tick = () => {
    if (!app.playing) return;
    const nx = nextOfNode(app.cur);
    if (!nx) return stopPlay();
    goTo(nx.id);
    const hold = app.story.story !== FREE && !app.past && nx.id === punchNode().id;
    if (hold) { stopPlay(); toast(recapOf(nx)); return; }
    if (!nextOfNode(app.cur)) return stopPlay();
    app.timer = setTimeout(tick, 900);
  };
  renderPlaybar();
  tick();
}
function recapOf(n) {
  const fx = effectWords(n.record);
  return `${shortWho(n.who)} · ${n.record.ok ? (fx[0] || shortVerb(n.record.action)) : 'refused: ' + n.record.reason}`;
}
let toastTimer = null;
function toast(msg) {
  const t = $('toast'); t.textContent = msg; t.classList.add('on');
  if (toastTimer) clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('on'), 3600);
}
function wirePlaybar() {
  $('hist-first').addEventListener('click', () => { stopPlay(); goTo(app.root.id); });
  $('hist-prev').addEventListener('click', () => { stopPlay(); const n = nodeOf(app.cur); if (n.parent) goTo(n.parent); });
  $('hist-next').addEventListener('click', () => { stopPlay(); const nx = nextOfNode(app.cur); if (nx) goTo(nx.id); });
  $('hist-last').addEventListener('click', () => { stopPlay(); goTo(leafOf(app.cur).id); });
  $('btn-play').addEventListener('click', togglePlay);
  $('btn-coda').addEventListener('click', () => { app.past = true; togglePlay(); });
  $('scrub').addEventListener('input', () => {
    const want = Number($('scrub').value);
    stopPlay();
    const full = [...currentPath(), ...forwardPath(app.cur).slice(1)];
    const i = Math.max(0, Math.min(full.length - 1, want));
    goTo(full[i].id, { quiet: true });
  });
}
