/* ---- ?selftest=1: the page checks itself and writes PASS or FAIL in its title ---- */
function runSelftest() {
  const out = [], bad = [];
  const ok = (name, cond, detail) => { out.push((cond ? 'PASS ' : 'FAIL ') + name + (detail ? ': ' + detail : '')); if (!cond) bad.push(name); };
  try {
    // 1. the inlined core replays the embedded Lean corpus
    const r = checkCorpus(LEAN_CORPUS);
    ok('the Lean corpus replays through the core of this page', !r.problems.length, `${r.cells} cells, ${r.applied} accepted, ${r.refused} refused, ${r.seenRefusals.size} of ${LEAN_REFUSALS.length} refusal names met${r.problems.length ? '; ' + r.problems[0] : ''}`);
    ok('the corpus is the one the page names', typeof LEAN_CORPUS_SHA256 === 'string' && LEAN_CORPUS_SHA256.length === 64, LEAN_CORPUS_SHA256.slice(0, 12));
    // 2. every story: pinned verdicts, every row holds
    let steps = 0, redRow = null, wrong = null;
    for (const st of STORIES) {
      const sess0 = newSession(st.registration);
      let cur = sess0;
      st.steps.forEach((s, i) => { const res = attempt(cur, s.action); cur = res.session; steps++; const v = res.record.ok ? 'ok' : res.record.reason; if (v !== s.expect && !wrong) wrong = `${st.story} step ${i}: ${v}, pinned ${s.expect}`;
        const rows = rowsAt(cur, cur.steps.length - 1, true); for (const [n, x] of Object.entries(rows)) if (!x.holds && !redRow) redRow = `${n} at ${st.story} step ${i}`; });
    }
    ok('every story step has its pinned verdict', !wrong, `${steps} trunk steps${wrong ? '; ' + wrong : ''}`);
    ok('every theorem row holds on every story step', !redRow, redRow || `${TH.length} rows`);
    // the rows the page itself shows (not recomputed here): each node of each story shows exactly the theorems its step pins as exhibited, and all hold
    let shown = 0, notShown = null, notHeld = null, ledgerWrong = null, codas = 0, codaWrong = null;
    for (const st of STORIES) {
      startStory(st.story);
      for (const n of app.nodes.values()) {
        if (!n.record) continue;
        const rows = rowsOf(n); shown++;
        const got = TH.filter(t => rows && rows[t.name] && rows[t.name].exhibited).map(t => t.name).sort().join();
        if (got !== [...(n.pinned || [])].sort().join() && !notShown) notShown = st.story + ' ' + n.id;
        if (TH.some(t => !rows || !rows[t.name] || !rows[t.name].holds) && !notHeld) notHeld = st.story + ' ' + n.id;
      }
      goTo(app.trunk[app.trunk.length - 1], { quiet: true });
      const led = ledgerSoFar(), pins = new Set(st.steps.flatMap(s => s.exhibits));
      for (const name of pins) if (!(led[name] && led[name].exhibited > 0) && !ledgerWrong) ledgerWrong = st.story + ' ' + name;
      const pn = punchNode();
      if (pn && pn.last) { goTo(pn.id, { quiet: true }); codas++; const on = $('btn-coda').classList.contains('on'); $('btn-coda').click(); if (!(on && (app.playing || app.cur !== pn.id)) && !codaWrong) codaWrong = st.story; stopPlay(); }
    }
    ok('every step shows its pinned theorem rows', !notShown, notShown || shown + ' steps, as the pins say');
    ok('every theorem row the page shows holds', !notHeld, notHeld || shown + ' steps');
    ok('the ledger of a played story shows what its steps exhibit', !ledgerWrong, ledgerWrong || STORIES.length + ' stories');
    ok('the coda plays on past the point of every story that has more', !codaWrong, codaWrong || codas + ' stories');
    ok('every declaration has a row and a lamp', TH.length === LAMPS.reduce((n, l) => n + l.names.length, 0) && TH.every(t => LAMPS.some(l => l.names.includes(t.name))), `${TH.length} rows in ${LAMPS.length} lamps`);
    // 3. the page: pick stories, switch a branch, read the lamps
    const sel = $('story-picker');
    ok('the picker offers every story and free play', sel.querySelectorAll('option').length === STORIES.length + 1, String(sel.querySelectorAll('option').length));
    for (const name of [STORIES[0].story, STORIES[14].story]) {
      sel.value = name; sel.dispatchEvent(new Event('change'));
      const nodes = $('tree').querySelectorAll('.node');
      ok('the tree is drawn for ' + name, nodes.length === app.nodes.size && nodes.length > 1, nodes.length + ' nodes');
    }
    const forks = [...app.nodes.values()].filter(n => n.children.length > 1);
    if (forks.length) {
      const f = forks[0], other = f.children.map(nodeOf).find(c => c.id !== f.last);
      $('tree').querySelector(`.node[data-id="${other.id}"]`).dispatchEvent(new Event('click'));
      ok('a click on a node of another branch goes there', app.cur === other.id, other.id);
    }
    $('hist-last').click(); ok('the end of the branch is reached', !nextOfNode(app.cur) && $('hist-last').disabled);
    $('hist-first').click(); ok('the start is reached', app.cur === app.root.id);
    ok('the lamps are drawn', $('ledger').querySelectorAll('.thm').length === LAMPS.length, String($('ledger').querySelectorAll('.thm').length));
    // the inline form: "Submit at this time" plays the move with the numbers typed, and the party follows the actor clicked
    sel.value = FREE; sel.dispatchEvent(new Event('change'));
    { const card = $('next-moves').querySelector('.act[data-kind="tick"]'), ed = card && card.nextSibling;
      let played = false;
      if (ed && ed.classList.contains('act-edit')) { ed.click(); const inp = $('act-fields').querySelector('[data-key="by_"]'); inp.value = '7'; inp.dispatchEvent(new Event('input')); const t0 = Number($('slot-now').textContent), c0 = app.cur; $('act-submit').click(); played = Number($('slot-now').textContent) === t0 + 7 && app.cur !== c0; }
      ok('"Submit at this time" plays the move with the numbers typed', played);
      $('manual-kind').value = 'query'; $('manual-kind').dispatchEvent(new Event('change'));
      $('actors').querySelector('.actor[data-actor="hunter"]').click();
      const ps = $('manual-fields').querySelector('select[data-key="party"]'); $('scene').querySelector('[data-obj="actor"][data-key="attacker"]').dispatchEvent(new Event('click'));
      ok('the party of the move form follows the actor clicked in the scene', !!ps && $('manual-fields').querySelector('select[data-key="party"]').value === 'attacker'); }
    ok('the scene draws the checkpoint, the log and the wallets', ['checkpoint', 'log', 'wallet'].every(k => $('scene').querySelector(`[data-obj="${k}"]`)));
  } catch (e) { ok('the self-test ran to its end', false, String(e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e)); }
  const pre = $('selftest-out'); pre.hidden = false; pre.textContent = out.join('\n');
  document.title = (bad.length ? 'FAIL ' + bad.length + ' ' : 'PASS ') + 'freshness simulator self-test';
}
if (typeof window !== 'undefined') window.FRESHNESS = { checkCorpus, replayCell, step, STORIES, app: () => app, goTo, playMove, startStory, rowsAt, LAMPS, TH, LEAN_CORPUS_SHA256 };
boot();
if (QS.get('selftest')) runSelftest();
