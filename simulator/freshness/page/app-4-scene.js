/* ---- the scene: KERI, the Cardano checkpoint, the readers and the payees ---- */
const ANCHORS = { controller: [62, 78], hunter: [214, 448], attacker: [62, 448], witnesses: [180, 140], log: [166, 330], checkpoint: [500, 150], validator: [500, 330],
  tokens: [500, 452], consumers: [835, 130], 'wallet:controller': [768, 408], 'wallet:hunter': [768, 458], 'wallet:attacker': [768, 508], clock: [930, 545] };
const posOf = key => ANCHORS[key] || [500, 280];
const actorKey = a => (a === 'clock' ? 'clock' : a);
function sceneG(cls, key, x, y) { return sv('g', { class: cls, dataset: { obj: cls.split(' ')[0], key }, transform: x === undefined ? null : `translate(${x},${y})` }); }
function drawActor(svg, who, x, y, sub, badge) {
  const g = sv('g', { class: 'actor' + (app.actor === who ? ' on' : ''), dataset: { obj: 'actor', key: who }, transform: `translate(${x},${y})`, onclick: () => selectActor(who) },
    sv('rect', { class: 'hit', x: -44, y: -30, width: 88, height: 98, fill: 'transparent' }), sv('circle', { class: 'avatar', r: 24 }), sv('text', { class: 'nm', y: 4 }, CAST[who].name), sv('text', { class: 'role', y: 40 }, sub), badge ? sv('text', { class: 'badge', y: 54 }, badge) : null);
  svg.append(g);
}
function drawScene() {
  const svg = clear($('scene')), node = nodeOf(app.cur), s = sessionState(node.session), ks = cpKeyState(s), lat = latestEstablishment(s.kel);
  svg.append(sv('rect', { class: 'region', x: 0, y: 0, width: 330, height: 560 }), sv('rect', { class: 'region chain', x: 330, y: 0, width: 340, height: 560 }), sv('rect', { class: 'region readers', x: 670, y: 0, width: 330, height: 560 }));
  svg.append(sv('text', { class: 'rlbl', x: 14, y: 20 }, 'KERI · off chain'), sv('text', { class: 'rlbl', x: 344, y: 20 }, 'Cardano · the checkpoint'), sv('text', { class: 'rlbl', x: 684, y: 20 }, 'consumers and wallets'));
  // Alice, her witnesses and her log
  drawActor(svg, 'controller', 62, 78, s.willing ? 'willing' : 'unwilling', lat ? `current key ${lat[1].key}` : '');
  const ws = eraseDups([...(lat ? lat[1].witnesses : []), ...listedAt(s, s.checkpoint), ...s.compromised]).slice(0, 12);
  ws.forEach((w, i) => {
    const frac = s.kel.length ? Math.min(1, seenBy(s.seen, w) / s.kel.length) : 0;
    const x = 130 + (i % 6) * 32, y = 62 + Math.floor(i / 6) * 40;
    svg.append(sv('g', { class: 'wit-g', dataset: { obj: 'witness', key: String(w) }, transform: `translate(${x},${y})` },
      sv('circle', { class: 'wit' + (s.compromised.includes(w) ? ' taken' : '') + (frac >= 1 ? ' full' : frac === 0 ? ' none' : ' part'), r: 12 }),
      sv('text', { class: 'witlbl', y: 3 }, String(w)), sv('text', { class: 'witlbl', y: 24 }, `${seenBy(s.seen, w)}/${s.kel.length}`)));
  });
  svg.append(sv('text', { class: 'hint', x: 130, y: 44 }, 'witnesses · seen / log'));
  svg.append(sv('text', { class: 'hint', x: 14, y: 168 }, `witnesses ${s.witnessesPublic ? 'answer outsiders' : 'answer only the controller'} · served ${s.served} of ${s.kel.length}`));
  svg.append(sv('text', { class: 'rlbl', x: 14, y: 196 }, 'the controller\'s log'));
  const logG = sv('g', { dataset: { obj: 'log', key: 'log' } });
  s.kel.slice(0, 16).forEach((e, i) => {
    const x = 14 + (i % 8) * 39, y = 206 + Math.floor(i / 8) * 64, est = keyStateOf(e), isCp = i === s.checkpoint;
    const keyLeaked = est && s.leaked.includes(est.key);
    logG.append(sv('g', { class: 'ev' + (est ? ' est' : ' int') + (isCp ? ' cp' : '') + (keyLeaked ? ' leaked' : ''), dataset: { obj: 'event', key: 'event:' + i }, transform: `translate(${x},${y})` },
      sv('rect', { width: 35, height: 46, rx: 5 }), sv('text', { x: 17, y: 13 }, String(i)), sv('text', { x: 17, y: 27 }, est ? 'E ' + est.key : 'I'), sv('text', { x: 17, y: 40, class: 'hint' }, 't' + e.madeAt)));
    if (isCp) logG.append(sv('text', { class: 'badge', x: x + 17, y: y + 60 }, '▲ checkpoint'));
  });
  svg.append(logG);
  svg.append(sv('text', { class: 'hint', x: 14, y: 360 }, 'E = establishment (keys), I = interaction (anchors); a red edge: its key has leaked'));
  drawActor(svg, 'attacker', 62, 448, s.leaked.length ? `holds keys ${list(s.leaked)}` : 'holds no key yet', s.compromised.length ? `and witnesses ${list(s.compromised)}` : '');
  drawActor(svg, 'hunter', 214, 448, s.witnessesPublic ? 'reads the public witnesses' : 'sees only what is served', `${s.replies.filter(h => h.holder === 'hunter').length} replies held`);
  // the checkpoint on Cardano
  const cls = 'utxo ' + stateClass(s);
  const cp = sv('g', { dataset: { obj: 'checkpoint', key: 'checkpoint' } });
  cp.append(sv('rect', { class: cls, x: 350, y: 40, width: 300, height: 220, rx: 10 }), sv('rect', { class: 'token' + (s.suspended ? ' parked' : ''), x: 362, y: 52, width: 56, height: 22, rx: 11 }), sv('text', { class: 'tk', x: 390, y: 67 }, 'token'),
    sv('text', { class: 'state-word ' + stateClass(s), x: 430, y: 70 }, stateWord(s)));
  const rows = [['checkpoint event', String(s.checkpoint)], ['keys', ks ? `${ks.key} / next ${ks.next}` : '—'], ['roster', ks ? `${list(ks.witnesses)} (threshold ${ks.threshold})` : '—'],
    ['claim', s.claim ? `rotation ${s.claim.rotation} by ${partyName(s.claim.suspender)} since ${s.claim.openedAt}` : s.settled !== null ? `settled at rotation ${s.settled}` : 'none'], ['window · stake', `${s.window} · ${s.bond}`]];
  rows.forEach(([k, v], i) => cp.append(sv('text', { class: 'datum-k', x: 362, y: 96 + i * 18 }, k), sv('text', { class: 'datum-v', x: 470, y: 96 + i * 18 }, v)));
  const coin = (cx, cy, kind, n) => { const g = sv('g'); for (let i = 0; i < Math.min(n, 6); i++) g.append(sv('circle', { class: 'coin ' + kind, cx, cy: cy - i * 5, r: 8 })); return g; };
  cp.append(coin(400, 238, 'b', s.bondHeld ? 6 : 0), sv('text', { class: 'pile-amt b', x: 400, y: 254 }, s.bondHeld ? String(s.freezeBond) : '0'), sv('text', { class: 'pile-lbl', x: 400, y: 268 }, 'freeze bond'),
    coin(560, 238, 'pool', s.stakeHeld ? 6 : 0), sv('text', { class: 'pile-amt pool', x: 560, y: 254 }, String(s.stakeHeld)), sv('text', { class: 'pile-lbl', x: 560, y: 268 }, 'stake held'));
  svg.append(cp);
  svg.append(sv('g', { dataset: { obj: 'validator', key: 'validator' } }, sv('rect', { class: 'validator', x: 440, y: 300, width: 120, height: 56, rx: 8 }), sv('text', { class: 'nm', x: 500, y: 325 }, 'validator'), sv('text', { class: 'hint', x: 500, y: 342, 'text-anchor': 'middle' }, 'admits only these moves')));
  svg.append(sv('rect', { class: 'tray', x: 350, y: 380, width: 300, height: 150, rx: 8 }), sv('text', { class: 'rlbl', x: 360, y: 396 }, 'attestations on chain, read by reference'));
  s.tokens.slice(0, 4).forEach((t, i) => {
    const a = t.attestation, x = 360 + i * 72, y = 404;
    svg.append(sv('g', { class: 'receipt', dataset: { obj: 'token', key: 'token:' + i }, transform: `translate(${x},${y})` }, sv('rect', { class: 'receipt', width: 66, height: 70, rx: 6 }),
      sv('text', { class: 'receipt-t', x: 4, y: 14 }, 'event ' + a.ee), sv('text', { class: 'receipt-t', x: 4, y: 28 }, a.count + (a.count === 1 ? ' witness' : ' witnesses')), sv('text', { class: 'receipt-t', x: 4, y: 42 }, 'as of ' + a.attestedAt), sv('text', { class: 'receipt-t', x: 4, y: 56 }, 'held: ' + shortWho(t.holder))));
  });
  if (!s.tokens.length) svg.append(sv('text', { class: 'hint', x: 360, y: 440 }, 'none minted'));
  // consumers and wallets
  const lv = lastVerdict(node);
  svg.append(sv('g', { dataset: { obj: 'consumers', key: 'consumers' } },
    sv('rect', { class: 'bank', x: 690, y: 40, width: 290, height: 180, rx: 8 }), sv('text', { class: 'nm', x: 835, y: 62 }, 'consumers'),
    sv('circle', { class: 'lamp ' + (lv ? (lv.ok ? 'ok' : 'no') : ''), cx: 710, cy: 62, r: 6 }),
    sv('text', { class: 'hint', x: 835, y: 80, 'text-anchor': 'middle' }, lv ? (lv.ok ? 'the last one asked accepted' : 'the last one asked refused: ' + lv.reason) : 'none asked yet')));
  s.accepted.slice(-4).forEach((x, i) => { const [k, d] = ctorOf(x.use);
    svg.append(sv('text', { class: 'wallet-t', x: 704, y: 106 + i * 26, dataset: { obj: 'acceptance', key: 'acceptance:' + i } }, `✓ t${x.time} ${k === 'keys' ? 'key ' + d.signer : 'read ' + d.view} · ${x.consumer.requirement ? x.consumer.requirement.minCount + 'w ≤' + x.consumer.requirement.maxAge : 'no freshness'}`)); });
  for (const p of PARTIES) {
    const paid = s.payouts.filter(q => q[0] === p).reduce((n, q) => n + q[1], 0), got = s.slashed.filter(q => q.refuter === p).reduce((n, q) => n + q.amount, 0);
    const lost = s.slashed.filter(q => q.suspender === p).reduce((n, q) => n + q.amount, 0), rep = s.reposts.filter(q => q[0] === p).reduce((n, q) => n + q[1], 0);
    const locked = s.claim && s.claim.suspender === p ? s.claim.bond : 0, [x, y] = posOf('wallet:' + p);
    svg.append(sv('g', { dataset: { obj: 'wallet', key: 'wallet:' + p }, transform: `translate(${x - 78},${y - 18})` }, sv('rect', { class: 'wallet', width: 290, height: 34, rx: 6 }),
      sv('text', { class: 'wallet-t', x: 8, y: 14 }, CAST[p].name + "'s wallet"), sv('text', { class: 'wallet-t hint', x: 8, y: 27 }, `paid ${paid} · won ${got} · lost ${lost} · re-posted ${rep} · locked ${locked}`)));
  }
  svg.append(sv('g', { dataset: { obj: 'clock', key: 'clock' } }, sv('text', { class: 'clock-t', x: 940, y: 540 }, 'time ' + s.now)));
  svg.append(sv('g', { id: 'fx', dataset: { obj: 'fx' } }));
}

/* ---- the fx: a move flies from its actor to the validator; value flies where the flow says ---- */
let fxToken = 0;
const raf = typeof requestAnimationFrame === 'function' ? requestAnimationFrame : (f => setTimeout(() => f(Date.now()), 16));
function animate(dur, frame, done) {
  const tok = fxToken; let t0 = null;
  const stepF = ts => {
    if (tok !== fxToken) return;
    if (t0 === null) t0 = ts;
    const p = Math.min(1, (ts - t0) / dur);
    frame(p);
    if (p < 1 && ts > t0) raf(stepF); else done && done();
  };
  raf(stepF);
}
const ease = p => p * p * (3 - 2 * p);
function fxLayer() { return document.getElementById('fx') || $('scene'); }
function fly(shape, from, to, dur, done) {
  const [x0, y0] = posOf(from), [x1, y1] = posOf(to);
  shape.setAttribute('transform', `translate(${x0},${y0})`); fxLayer().append(shape);
  animate(dur, p => shape.setAttribute('transform', `translate(${x0 + (x1 - x0) * ease(p)},${y0 + (y1 - y0) * ease(p)})`), () => { shape.remove(); done && done(); });
}
function floatText(key, text, cls) {
  const [x, y] = posOf(key), t = sv('text', { class: 'fx-float ' + (cls || ''), x, y: y - 14 }, text);
  fxLayer().append(t);
  animate(900, p => t.setAttribute('y', String(y - 14 - 26 * p)), () => t.remove());
}
function mark(key, ok, text) {
  const [x, y] = posOf(key), t = sv('text', { class: 'fx-mark ' + (ok ? 'ok' : 'no'), x, y: y - 6 }, ok ? '✓' : '✗ ' + (text || ''));
  fxLayer().append(t); animate(1100, () => {}, () => t.remove());
}
function pulse(key, bad) {
  const g = document.querySelector(`#scene [data-key="${key}"]`);
  if (g) { g.classList.add(bad ? 'pulse-bad' : 'pulse'); setTimeout(() => g.classList.remove('pulse', 'pulse-bad'), 800); }
}
function coin(kind, from, to, text) {
  const g = sv('g', {}, sv('circle', { class: 'fx-coin ' + kind, r: 8 }), sv('text', { class: 'fx-t', y: 3 }, text || ''));
  fly(g, from, to, 700, () => { pulse(to); floatText(to, '+' + (text || ''), kind); });
}
function cancelFx() { fxToken++; const l = document.getElementById('fx'); if (l) clear(l); }
function playFx(node) {
  cancelFx();
  const rec = node.record, a = rec.action, from = actorKey(node.who);
  const card = sv('g', {}, sv('rect', { class: 'fx-card', x: -34, y: -11, width: 68, height: 22, rx: 5 }), sv('text', { class: 'fx-t', y: 4 }, shortVerb(a)));
  const after = () => {
    mark('validator', rec.ok, rec.reason);
    if (!rec.ok) return pulse('validator', true);
    const b = rec.before, s = rec.after;
    if (s.checkpoint !== b.checkpoint) pulse('checkpoint');
    if (s.tokens.length > b.tokens.length) pulse('token:' + (s.tokens.length - 1));
    if (!b.claim && s.claim) coin('pool', 'wallet:' + s.claim.suspender, 'checkpoint', String(s.claim.bond));
    if (s.payouts.length > b.payouts.length) { const p = s.payouts[s.payouts.length - 1]; coin('b', 'checkpoint', 'wallet:' + p[0], String(p[1])); }
    if (s.slashed.length > b.slashed.length) { const p = s.slashed[s.slashed.length - 1]; coin('pool', 'checkpoint', 'wallet:' + p.refuter, String(p.amount)); }
    if (s.reposts.length > b.reposts.length) { const p = s.reposts[s.reposts.length - 1]; coin('b', 'wallet:' + p[0], 'checkpoint', String(p[1])); }
    if (!b.suspended && s.suspended) floatText('checkpoint', '☒ suspended', 'no');
    if (b.suspended && !s.suspended) floatText('checkpoint', 'lifted', 'ok');
    if (s.accepted.length > b.accepted.length) pulse('consumers');
  };
  const k = ctorOf(a)[0];
  if (k === 'tick') { floatText('clock', rec.after.now === rec.before.now ? '' : '+' + (rec.after.now - rec.before.now)); return; }
  fly(card, from, 'validator', 650, after);
}
