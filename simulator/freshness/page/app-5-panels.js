/* ---- the lamps: eight groups, one checker row per declaration inside each ---- */
function renderLedger() {
  const sofar = ledgerSoFar(), node = nodeOf(app.cur), rows = node.record ? rowsOf(node) : null;
  const box = clear($('ledger'));
  let found = 0, total = 0;
  for (const lamp of LAMPS) {
    const names = lamp.names;
    const lit = rows ? names.filter(n => rows[n] && rows[n].exhibited) : [];
    const seen = names.filter(n => sofar[n].exhibited > 0), broken = names.filter(n => sofar[n].broken > 0);
    found += seen.length; total += names.length;
    const d = h('details', { class: 'thm' + (lit.length ? ' lit' : '') + (broken.length ? ' broken' : '') + (seen.length ? ' seen' : ''), dataset: { id: lamp.id } },
      h('summary', {}, h('span', { class: 'id' }, ''), h('span', { class: 'ttl' }, lamp.title), h('span', { class: 'st' }, broken.length ? 'BROKEN' : `${seen.length}/${names.length} shown`)));
    const body = h('div', { class: 'body' });
    for (const n of names) {
      const r = sofar[n], here = rows && rows[n] && rows[n].exhibited;
      body.append(h('div', { class: 'thm-row' + (here ? ' lit' : '') + (r.broken ? ' broken' : ''), dataset: { name: n } },
        h('span', { class: 'dot' }, r.broken ? '✗' : rows && rows[n] && rows[n].notEvaluated ? '–' : here ? '●' : r.exhibited ? '◐' : '○'), ' ', titleOf(n), ' ', h('span', { class: 'lean' }, `(${n}${r.exhibited ? ' · shown ' + r.exhibited + '×' : ''}${rows && rows[n] && rows[n].notEvaluated ? ' · not evaluated here' : ''})`)));
    }
    d.append(body);
    box.append(d);
  }
  const unevaluated = rows && Object.values(rows).some(r => r.notEvaluated);
  $('found').textContent = `discovered in this run: ${found} of ${total}` + (unevaluated ? ' · the rows are not evaluated at this step: a number is beyond 2^50, where they cannot add and ask in the exact range (the machine itself is exact to 2^53 − 1); this is no verdict' : '');
}

/* ---- the rooms: where a checkpoint can be, and the glossary ---- */
function renderPots() {
  const hub = clear($('hub')), s = sessionState(nodeOf(app.cur).session), here = stateClass(s);
  hub.setAttribute('viewBox', '0 0 640 150');
  const room = (cls, x, label, sub) => hub.append(sv('g', {}, sv('rect', { class: 'room' + (here === cls ? ' on' : ''), x, y: 40, width: 170, height: 60, rx: 10 }),
    sv('text', { class: here === cls ? 'on' : '', x: x + 85, y: 66 }, label), sv('text', { class: 'elbl', x: x + 85, y: 84 }, sub)));
  room('following', 10, 'Following the log', 'consumers read it'); room('claimed', 235, 'A claim is open', 'its keys are refused'); room('suspended', 460, 'Suspended', 'every consumer refuses it');
  const arrow = (x0, x1, y, text) => hub.append(sv('path', { class: 'edge', d: `M${x0},${y} H${x1}` }), sv('text', { class: 'elbl', x: (x0 + x1) / 2, y: y - 4 }, text));
  arrow(180, 235, 56, 'claim'); arrow(405, 460, 56, 'settle'); arrow(235, 180, 92, 'refute · advance'); hub.append(sv('path', { class: 'edge', d: 'M545,100 V128 H95 V100' }), sv('text', { class: 'elbl', x: 320, y: 124 }, 'lift: the quorum receipts, and the freeze bond posted again'));
  const dl = clear($('pots-dl'));
  const def = (t, d) => dl.append(h('dt', {}, t), h('dd', {}, d));
  def('checkpoint', 'the Cardano output that follows the identifier\'s log: it stands at one establishment event, whose keys it reads as current');
  def('witnesses', 'they receipt the controller\'s events and report what they have receipted; one that has not seen the latest event honestly reports an older state');
  def('attestation', 'a token minted from dated, witness-signed replies the minter holds, that all agree with the checkpoint\'s state; it records how many witnesses and the oldest date, and stops matching when the checkpoint advances');
  def('consumer', 'a contract with its own requirement: a number of witnesses and a maximum age, or none at all; keys are read from the checkpoint, anchored content is read from the log');
  def('establishment · interaction', 'events that change the keys, and events that only anchor seals (a delegation, an issued or revoked credential)');
  def('advance', 'anyone moves the checkpoint to a later establishment event, but only through rotations the outgoing roster\'s quorum receipted');
  def('claim · stake · window', 'anyone shows the rotation after the checkpoint, signed by the committed next keys, and locks a stake; until it settles anyone can refute it with the quorum receipts, and take the stake');
  def('suspension', 'an unrefuted claim settles after its window: the freeze bond is paid to the claimant, the stake returned, and every consumer refuses the checkpoint until the quorum receipts lift it');
  def('willing · public', 'a willing controller acts for Cardano; public witnesses answer outsiders, otherwise a third party sees only what the controller\'s agent serves');
}

/* ---- the numbers ---- */
function renderNumbers() {
  const node = nodeOf(app.cur), s = sessionState(node.session), ks = cpKeyState(s);
  $('state-name').textContent = stateWord(s);
  const dat = clear($('datum'));
  const cell = (k, v) => dat.append(h('div', {}, h('div', { class: 'tiny' }, k), h('div', { class: 'v' }, String(v))));
  cell('time', s.now); cell('log length', s.kel.length); cell('checkpoint event', s.checkpoint); cell('current key', ks ? ks.key : '—'); cell('next key', ks ? ks.next : '—');
  cell('roster', ks ? list(ks.witnesses) : '—'); cell('threshold', ks ? ks.threshold : '—'); cell('fault bound', s.faultBound); cell('window', s.window); cell('claim stake', s.bond);
  cell('freeze bond', s.freezeBond); cell('settled at', s.settled === null ? 'none' : s.settled); cell('keys leaked', list(s.leaked)); cell('witness keys taken', list(s.compromised));
  cell('controller', s.willing ? 'willing' : 'unwilling'); cell('witnesses', s.witnessesPublic ? 'public' : 'private'); cell('served', s.served);
  const bars = clear($('bars')), mx = Math.max(1, s.freezeBond, s.bond, ...s.payouts.map(p => p[1]));
  const bar = (cls, label, n) => bars.append(h('div', { class: 'bar ' + cls }, h('span', {}, label), h('div', { class: 'track' }, h('div', { class: 'fill', style: `width:${Math.min(100, (100 * n) / mx)}%` })), h('span', { class: 'n' }, String(n))));
  bar('b', 'freeze bond held', s.bondHeld ? s.freezeBond : 0); bar('pool', 'stake held', s.stakeHeld); bar('dreg', 'paid out', s.payouts.reduce((n, p) => n + p[1], 0));
  const lv = lastVerdict(node), v = $('verdict'), cj = clear($('conjuncts'));
  if (!lv) { v.className = ''; v.textContent = 'No consumer has been asked yet on this branch.'; return; }
  v.className = lv.ok ? 'ok' : 'no';
  const rec = lv.node.record;
  v.textContent = lv.ok ? `Accepted: ${describeAction(rec.action, rec.before)}.` : `Refused (${lv.reason}): ${cap(explain(lv.reason))}.`;
  for (const [text, yes] of conjunctsOf(rec)) cj.append(h('span', { class: yes ? 'yes' : 'nope' }, (yes ? '✓ ' : '✗ ') + text));
}
// the consumer's conjuncts, read off the state the move was tried from
function conjunctsOf(rec) {
  const b = rec.before, [k, d] = ctorOf(rec.action), out = [];
  const ks = checkpointState(b), att = d.a, r = d.c.requirement;
  if (k === 'spend') { out.push(['the checkpoint is not suspended', !b.suspended], ['no claim is open', !b.claim], ['the transaction\'s bound is not past', b.now + 1 <= d.upper],
    ['the signer can sign', canSign(b, d.party, d.signer)], ['the signer is the checkpoint\'s key', !!ks && ks.key === d.signer]); }
  else { out.push(['the checkpoint is not suspended', !b.suspended], ['the transaction\'s bound is not past', b.now + 1 <= d.upper], ['the view is in the log', d.view < b.kel.length], ['the view is not before the checkpoint', b.checkpoint <= d.view],
    ['no later establishment event in the view', !laterEstablishment(b.kel, b.checkpoint, d.view)], ['the party can obtain the view', obtains(b, d.party, d.view + 1)], ['the content is anchored', queryHolds(d.query, b.kel.slice(0, d.view + 1))]); }
  if (r === null) out.push(['the consumer requires no freshness', true]);
  else {
    out.push(['an attestation is presented', att !== null], ['it is a token on chain', !!att && b.tokens.some(t => eq(t.attestation, att))], ['it names the checkpoint\'s event and keys', !!att && !!ks && namesState(att, b.checkpoint, ks)]);
    if (k === 'consume' && d.c.comparison === 'latestEvent') out.push(['it names the latest event shown', !!att && namesLatest(att, b.kel, d.view)]);
    out.push([`it counts ${r.minCount} witnesses`, !!att && r.minCount <= att.count], [`it is at most ${r.maxAge} old at the bound`, !!att && d.upper <= att.attestedAt + r.maxAge]);
  }
  return out;
}

/* ---- the value chart, the balances, the HUD ---- */
function renderChart() {
  const cv = $('value-chart'), ctx = cv.getContext('2d'), W = cv.width, H = cv.height;
  ctx.clearRect(0, 0, W, H);
  const p = [...currentPath(), ...forwardPath(app.cur).slice(1)];
  const series = p.map(n => { const s = sessionState(n.session); return { b: s.bondHeld ? s.freezeBond : 0, pool: s.stakeHeld, paid: s.payouts.reduce((x, q) => x + q[1], 0), id: n.id }; });
  const mx = Math.max(1, ...series.flatMap(x => [x.b, x.pool, x.paid])), x0 = 36, y0 = H - 24, w = W - 50, hh = H - 44;
  const px = i => x0 + (series.length < 2 ? 0 : (w * i) / (series.length - 1)), py = v => y0 - (hh * v) / mx;
  ctx.strokeStyle = '#999'; ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x0 + w, y0); ctx.moveTo(x0, y0); ctx.lineTo(x0, y0 - hh); ctx.stroke();
  for (const [key, color] of [['b', '#2a9d8f'], ['pool', '#d98c1f'], ['paid', '#6a4c93']]) {
    ctx.strokeStyle = color; ctx.lineWidth = 2; ctx.beginPath();
    series.forEach((x, i) => { if (i === 0) ctx.moveTo(px(i), py(x[key])); else { ctx.lineTo(px(i), py(series[i - 1][key])); ctx.lineTo(px(i), py(x[key])); } });
    ctx.stroke();
  }
  const here = Math.max(0, series.findIndex(x => x.id === app.cur));
  ctx.strokeStyle = '#0f6e8c'; ctx.setLineDash && ctx.setLineDash([4, 3]); ctx.beginPath(); ctx.moveTo(px(here), y0); ctx.lineTo(px(here), y0 - hh); ctx.stroke(); ctx.setLineDash && ctx.setLineDash([]);
  ctx.fillStyle = '#666'; ctx.fillText && ctx.fillText(String(mx), 4, y0 - hh + 8);
}
function renderMoney() {
  const s = sessionState(nodeOf(app.cur).session), bal = clear($('balances'));
  const t = h('table', {}, h('tr', {}, h('th', {}, 'party'), h('th', { class: 'n' }, 'freeze bond won'), h('th', { class: 'n' }, 'stake won'), h('th', { class: 'n' }, 'stake lost'), h('th', { class: 'n' }, 're-posted'), h('th', { class: 'n' }, 'locked now')));
  for (const p of PARTIES) t.append(h('tr', {}, h('td', {}, partyName(p)), h('td', { class: 'n' }, String(s.payouts.filter(q => q[0] === p).reduce((n, q) => n + q[1], 0))),
    h('td', { class: 'n' }, String(s.slashed.filter(q => q.refuter === p).reduce((n, q) => n + q.amount, 0))), h('td', { class: 'n' }, String(s.slashed.filter(q => q.suspender === p).reduce((n, q) => n + q.amount, 0))),
    h('td', { class: 'n' }, String(s.reposts.filter(q => q[0] === p).reduce((n, q) => n + q[1], 0))), h('td', { class: 'n' }, String(s.claim && s.claim.suspender === p ? s.claim.bond : 0))));
  bal.append(t);
  const fl = clear($('flows')); let i = 0;
  const flow = txt => fl.append(h('div', { class: 'flow' }, h('span', { class: 'i' }, String(++i)), txt));
  s.payouts.forEach(p => flow(`settlement: ${partyName(p[0])} is paid ${p[1]} (the freeze bond and the stake back)`));
  s.slashed.forEach(p => flow(`refutation: the stake of ${partyName(p.suspender)} (${p.amount}) goes to ${partyName(p.refuter)}`));
  s.reposts.forEach(p => flow(`lifting: ${partyName(p[0])} posts the freeze bond again (${p[1]})`));
  if (s.claim) flow(`claim open: ${partyName(s.claim.suspender)} has locked ${s.claim.bond}`);
  if (!i) fl.append(h('div', { class: 'empty' }, 'No value has moved yet.'));
}
function renderHud() {
  const hud = $('hud'), s = sessionState(nodeOf(app.cur).session), where = $('where');
  const off = typeof window !== 'undefined' && window.scrollY > 380;
  hud.classList.toggle('on', !!off);
  if (off) hud.textContent = `${stateWord(s)} · checkpoint at event ${s.checkpoint} · time ${s.now} · paid out ${s.payouts.reduce((n, p) => n + p[1], 0)}`;
}

/* ---- the story picker, the theme, reset ---- */
function renderPicker() {
  const sel = clear($('story-picker'));
  for (const ch of Object.keys(CHAPTERS)) {
    const g = h('optgroup', { label: CHAPTERS[ch] });
    for (const st of STORIES.filter(x => String(x.chapter) === ch)) g.append(h('option', { value: st.story }, `${STORY_NUMBER[st.story]}. ${st.title}`));
    sel.append(g);
  }
  sel.append(h('option', { value: FREE }, 'Free play: a fresh registration, every move yours'));
}
function startStory(name) {
  stopPlay(); cancelFx();
  const st = name === FREE ? FREE_STORY : storyByName(name) || STORIES[0];
  buildApp(st);
  $('story-picker').value = st.story;
  renderManualActors();
  goTo(app.root.id, { quiet: true });
}
const renderManualActors = () => { renderActors(); renderManual(); };
function initTheme() {
  const saved = (() => { try { return localStorage.getItem('freshness-theme'); } catch (e) { return null; } })();
  if (saved) document.documentElement.dataset.theme = saved;
  $('btn-theme').addEventListener('click', () => {
    const dark = document.documentElement.dataset.theme === 'dark' || (!document.documentElement.dataset.theme && typeof matchMedia === 'function' && matchMedia('(prefers-color-scheme: dark)').matches);
    const next = dark ? 'light' : 'dark';
    document.documentElement.dataset.theme = next;
    try { localStorage.setItem('freshness-theme', next); } catch (e) { /* private mode */ }
    $('btn-theme').textContent = next === 'dark' ? '☀ theme' : '☾ theme';
  });
}

/* ---- render everything, wire everything ---- */
function render() {
  renderHeader(); renderStoryBar(); renderTree(); renderPlaybar(); renderWhere(); renderNarration(); renderNext(); drawScene(); renderLedger(); renderPots(); renderNumbers(); renderChart(); renderMoney(); renderActors(); renderHud();
}
function wire() {
  wirePlaybar(); wireForm(); wireSlot(); wireManual(); initTheme();
  $('story-picker').addEventListener('change', () => startStory($('story-picker').value));
  $('btn-reset').addEventListener('click', () => startStory($('story-picker').value));
  $('act-drawer').addEventListener('toggle', () => { if ($('act-drawer').open) fillManualFields(); });
  $('chart-drawer').addEventListener('toggle', renderChart);
  if (typeof window !== 'undefined') window.addEventListener('scroll', renderHud);
}
function boot() {
  renderPicker(); wire();
  const q = QS.get('story');
  const pick = q ? (STORIES[Number(q) - 1] || storyByName(q) || (q === 'free' ? FREE_STORY : null)) : null;
  startStory(pick ? pick.story : STORIES[0].story);
}
