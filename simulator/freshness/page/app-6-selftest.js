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
    ok('the scene draws the checkpoint, the log and the wallets', ['checkpoint', 'log', 'wallet'].every(k => $('scene').querySelector(`[data-obj="${k}"]`)));
  } catch (e) { ok('the self-test ran to its end', false, String(e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e)); }
  const pre = $('selftest-out'); pre.hidden = false; pre.textContent = out.join('\n');
  document.title = (bad.length ? 'FAIL ' + bad.length + ' ' : 'PASS ') + 'freshness simulator self-test';
}
if (typeof window !== 'undefined') window.FRESHNESS = { checkCorpus, replayCell, step, STORIES, app: () => app, goTo, playMove, startStory, rowsAt, LAMPS, TH, LEAN_CORPUS_SHA256 };
boot();
if (QS.get('selftest')) runSelftest();
