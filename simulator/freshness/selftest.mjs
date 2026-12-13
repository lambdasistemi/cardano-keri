// selftest.mjs — proof that the gates can fail, for the right reason: corrupted copies of every input the gates read, and
// every mutant of the core (the twin of each mutant of lean/freshness-mutants/mutants.tsv). Run through
// `scenario-gate.mjs --selftest` and `trace-gate.mjs --selftest`.
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, rmSync, cpSync, existsSync } from 'node:fs';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { MUTANTS, applyMutant } from './mutants.mjs';
import { MUTANT_LEDGER } from './suite.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const run = promisify(execFile);
const clone = v => JSON.parse(JSON.stringify(v));
const WORK = process.env.TMPDIR || tmpdir();

// the mutated copies of the core, one directory each, and what each did to the gates
async function runMutants(mutants, concurrency = 24) {
  const root = mkdtempSync(join(WORK, 'freshness-mutants-'));
  const text = readFileSync(join(HERE, 'core.mjs'), 'utf8');
  const results = {};
  const queue = mutants.slice();
  const worker = async () => {
    for (let m; (m = queue.shift());) {
      const dir = join(root, m.id);
      mkdirSync(dir);
      writeFileSync(join(dir, 'core.mjs'), applyMutant(text, m));
      try {
        const { stdout } = await run('node', [join(HERE, 'mutant-run.mjs'), join(dir, 'core.mjs')], { maxBuffer: 64 * 1024 * 1024 });
        results[m.id] = JSON.parse(stdout.trim().split('\n').pop());
      } catch (e) { results[m.id] = { crashed: String(e.message).slice(0, 200), parity: 0, red: [] }; }
    }
  };
  await Promise.all(Array.from({ length: concurrency }, worker));
  rmSync(root, { recursive: true, force: true });
  return results;
}

export async function scenarioSelftest({ stories, corpus, texts, ev, results, red, allChecks, evaluateAll, core }) {
  const { checkStories, checkLeanCoverage, checkRows, checkRefusals, checkClauses, checkNarration, checkLabels, checkNat } = await import('./scenario-gate.mjs');
  const { goalNames, GOALS } = await import('./suite.mjs');
  const problems = [];
  if (red) problems.push('the production gate is not green: the controls below mean nothing');
  const expectRed = (name, found, substring) => {
    if (!found.length) problems.push(`control ${name}: stayed GREEN`);
    else if (!found.some(p => p.includes(substring))) problems.push(`control ${name}: red for another reason (wanted "${substring}"): ${found[0]}`);
    else console.log(`  red as intended  ${name}`);
  };
  const goals = goalNames(GOALS);
  const ctx = { pin: texts.clausePin, titles: texts.titles, synth: texts.synth };
  // --- the rows
  expectRed('a row deleted', checkRows({ ...core, TH: core.TH.filter(t => t.name !== 'tick_ok_iff') }, goals, ev, stories), 'tick_ok_iff has no executable row');
  expectRed('a row renamed', checkRows({ ...core, TH: core.TH.map(t => (t.name === 'tick_ok_iff' ? { ...t, name: 'tick_ok_iff2' } : t)) }, goals, ev, stories), 'tick_ok_iff has no executable row');
  expectRed('a name dropped from its lamp', checkRows({ ...core, LAMPS: core.LAMPS.map(l => ({ ...l, names: l.names.filter(n => n !== 'tick_ok_iff') })) }, goals, ev, stories), 'tick_ok_iff: listed 0 times');
  expectRed('a name listed twice', checkRows({ ...core, LAMPS: core.LAMPS.map((l, i) => (i === 0 ? { ...l, names: [...l.names, 'tick_ok_iff'] } : l)) }, goals, ev, stories), 'tick_ok_iff: listed 2 times');
  expectRed('an existential row with no witness story', checkRows({ ...core, TH: core.TH.map(t => (t.name === 'lagging_witnesses_satisfy_a_low_minimum' ? { ...t, witness: ['leaked-old-key-stale-checkpoint'] } : t)) }, goals, ev, stories), 'not exhibited in its witness stories');
  const lessEv = clone({ ...ev, runs: undefined });
  Object.assign(lessEv, { exhibited: Object.fromEntries(Object.entries(ev.exhibited).map(([k, v]) => [k, k === 'no_spend_while_claimed' ? new Set() : v])), failures: ev.failures });
  expectRed('a theorem no story step exhibits', checkRows(core, goals, lessEv, stories), 'no_spend_while_claimed: no story step exhibits');
  // --- the stories
  const bad = f => { const s = clone(stories); f(s); return s; };
  const gate = (s, e = ev) => checkStories(core, s, corpus, { ...e, runs: ev.runs });
  expectRed('a pinned verdict corrupted', gate(bad(s => { s[0].steps[0].expect = 'noAttestation'; })), 'pinned noAttestation');
  expectRed('pinned exhibits corrupted', gate(bad(s => { s[0].steps[3].exhibits = ['tick_ok_iff']; })), 'pinned exhibits drifted');
  expectRed('a story without bullets', checkClauses(core, bad(s => { s[0].bullets = []; }), ev, ctx), 'no labelled bullets');
  expectRed('an unknown bullet label', checkClauses(core, bad(s => { s[0].bullets[0].label = 'Anything'; }), ev, ctx), 'is not one of');
  expectRed('a clause tied to a refusal the story does not meet', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].tie = { refusal: 'noToken', step: 0 }; }), ev, ctx), 'not refused noToken');
  expectRed('a clause tied to a theorem the story does not exhibit', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].tie = { theorem: 'no_spend_while_suspended', step: 3 }; }), ev, ctx), 'does not exhibit no_spend_while_suspended');
  expectRed('a clause tied to a step with another verdict', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].tie = { step: 0, verdict: 'tooOld' }; }), ev, ctx), 'the step is ok');
  expectRed('a clause id used twice', checkClauses(core, bad(s => { s[0].bullets[0].clauses.push({ ...s[0].bullets[0].clauses[0] }); }), ev, ctx), 'twice');
  expectRed('a clause tied to nothing', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].tie = {}; }), ev, ctx), 'the tie names nothing');
  expectRed('a clause deleted', checkClauses(core, bad(s => { s[0].bullets[0].clauses.pop(); }), ev, ctx), 'is gone');
  expectRed('a clause copied under another identity', checkClauses(core, bad(s => { const cs = s[0].bullets[0].clauses; cs.push({ ...cs[0], id: cs[0].id + '-copy' }); }), ev, ctx), 'the identity is made from');
  expectRed('a clause retied to a theorem the story exhibits but the words do not say', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].tie = { theorem: 'tick_never_refused', step: 1 }; }), ev, ctx), 'the claim is not the wording of the Lean');
  expectRed('a clause reworded', checkClauses(core, bad(s => { s[0].bullets[0].clauses[0].text += ' (and more)'; }), ev, ctx), 'differs from its pin');
  expectRed('the same words under two clauses of a story', checkClauses(core, bad(s => { const cs = s[0].bullets.flatMap(b => b.clauses); cs[1].text = cs[0].text; }), ev, ctx), 'the same words stand');
  expectRed('the clause ledger missing', checkClauses(core, stories, ev, undefined), 'cannot be checked');
  expectRed('a rotation narrated with the key it commits', checkNarration(core, bad(s => { s[5].steps[0].say = s[5].steps[0].say.replace('key 61 takes over, committing key 62 as the next', 'to key 62'); }), ev), 'the narration of a rotation');
  expectRed('the guards of a move read from another branch', checkLabels({ ...core, ACTION_GUARDS: { ...core.ACTION_GUARDS, settle: ['obtains', 'acts s'] } }, texts.machine, corpus), 'settle: the guards of Machine.lean are');
  expectRed('the words about an attestation not following the consumer', checkLabels({ ...core, presents: a => (Object.keys(a)[0] === 'spend' ? core.presents(a) + '; ' + core.GUARD_READING['fresh s'] : core.presents(a)) }, texts.machine, corpus), 'the label of an accepted spend is');
  for (const kind of ['leak', 'mint', 'query', 'burn']) expectRed('an unrelated replacement of the label of ' + kind, checkLabels({ ...core, presents: a => (Object.keys(a)[0] === kind ? 'something unrelated' : core.presents(a)) }, texts.machine, corpus), 'the label of an accepted ' + kind);
  expectRed('an accepted move that does not satisfy its label', checkLabels({ ...core, obtains: () => false }, texts.machine, corpus), 'does not satisfy what its label says');
  expectRed('a log label with no accepted cell to check', checkLabels(core, texts.machine, { ...corpus, stories: [], grid: { bases: [], cells: [] } }, ), 'ran on nothing');
  {
    // a clause re-tied to an unrelated theorem the step also exhibits, and the clause ledger regenerated as the tool would
    const { clausesOf } = await import('./suite.mjs');
    const x = bad(s => { const c = s[0].bullets[0].clauses[0]; c.tie = { ...c.tie, theorem: 'spend_keeps_tokens' }; c.id = c.id.replace('leaked_key_spends_without_freshness', 'spend_keeps_tokens'); });
    expectRed('a clause re-tied to an unrelated theorem and re-pinned', checkClauses(core, x, ev, { synth: texts.synth, pin: clausesOf(x), titles: texts.titles }), 'the claim is not the wording of the Lean');
    const y = bad(s => { s[0].bullets[0].clauses[0].tie.step = 0; });
    expectRed('a clause tied to a step that does not exhibit its theorem', checkClauses(core, y, ev, { synth: texts.synth, pin: clausesOf(y), titles: texts.titles }), 'the step is not the one whose transition creates');
    { const y = bad(s => { const i = s.findIndex(x => x.order === 25), st = s[i], k = st.steps.findIndex(x => x.action.setPublic); st.steps.splice(k + 1, 0, { action: { tick: { by_: 0 } }, who: 'clock', say: 'time: time +0', expect: 'ok', exhibits: [] }); st.forks.forEach(f => { if (f.after > k) f.after += 1; }); st.bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'controller_refutes_when_the_endpoint_is_down').tie = { theorem: 'controller_refutes_when_the_endpoint_is_down', step: k + 1 }; });
      const { evaluate, storyRuns } = await import('./suite.mjs'); const e2 = evaluate(core, corpus, y, { grid: false, traces: false }); e2.runs = Object.fromEntries(y.map(s => [s.file, storyRuns(core, s)]));
      expectRed('an existential tie moved to a clock moved by zero', checkClauses(core, y, e2, { synth: texts.synth, pin: clausesOf(y), titles: texts.titles }), 'the step is not the one whose transition creates'); }
    const z = bad(s => { const c = s[30].bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'fresh_spend_signer_was_current'); c.text = 'A consumer accepts a retired key only when its minimum is high enough'; });
    expectRed('a claim in prose of ours in place of the Lean\'s title', checkClauses(core, z, ev, { synth: texts.synth, pin: clausesOf(z), titles: texts.titles }), 'the claim is not the wording of the Lean');
    const w = bad(s => { const c = s[0].bullets.flatMap(b => b.clauses).find(c => c.tie.theorem === 'leaked_key_spends_without_freshness'); c.tie.step = c.tie.step + 1; });
    expectRed('an existential clause tied to a step after its witness appeared', checkClauses(core, w, ev, { synth: texts.synth, pin: clausesOf(w), titles: texts.titles }), 'the step is not the one whose transition creates');
  }
  {
    const mod = (f) => ({ ...core, presents: a => f(a, core.presents(a)) });
    expectRed('a wording changed in a constant (compromise)', checkLabels(mod((a, s) => (Object.keys(a)[0] === 'compromise' ? 'the attacker\'s own act: it must already hold the witness key' : s)), texts.machine, corpus), 'the label of an accepted compromise');
    expectRed('a wording changed at one key only (leak 10)', checkLabels(mod((a, s) => (a.leak && a.leak.key === 10 ? 'a key the attacker must already hold' : s)), texts.machine, corpus), 'the label of an accepted leak');
    const { stepsOf } = core.checkCorpus(corpus), accepted = stepsOf.filter(x => x.cell.result.ok);
    const fab = (name, kind, pick, f) => { const x = clone(accepted.find(y => Object.keys(y.cell.action)[0] === kind && pick(y))); f(x.before, x.cell.action[kind]); expectRed('a fabricated success: ' + name, checkLabels({ ...core, checkCorpus: () => ({ problems: [], stepsOf: [x] }) }, texts.machine, corpus), 'does not satisfy what its label says'); };
    fab('forge without a compromised witness', 'forge', () => true, b => { b.compromised = []; });
    fab('settle with the window open', 'settle', () => true, b => { b.window = 100000; });
    fab('a spend that needs an attestation, with none', 'spend', y => y.cell.action.spend.c.requirement, (b, d) => { d.a = null; });
    fab('a query by an unwilling controller', 'query', () => true, (b, d) => { b.willing = false; d.party = 'controller'; });
    fab('a spend whose held attestation names another establishment event', 'spend', y => y.cell.action.spend.c.requirement, (b, d) => { const a = { ...d.a, ee: d.a.ee + 1 }; d.a = a; b.tokens = [...b.tokens, { attestation: a, holder: d.party }]; });
    { const y = clone(accepted.find(z => z.cell.action.burn)), d = y.cell.action.burn, other = { attestation: { ...d.a, attestedAt: d.a.attestedAt + 1 }, holder: d.party };
      y.before.tokens = [{ attestation: d.a, holder: d.party }, other]; const after = { ...y.before, tokens: [{ attestation: d.a, holder: d.party }] };
      y.cell.result = { ok: Object.fromEntries(Object.entries(after).filter(([k, v]) => JSON.stringify(y.before[k]) !== JSON.stringify(v))) };
      expectRed('a burn that removes a different token', checkLabels({ ...core, checkCorpus: () => ({ problems: [], stepsOf: [y] }) }, texts.machine, corpus), 'does not satisfy what its label says'); }
    { const y = clone(accepted.find(z => z.cell.action.mint)), after = { ...y.before, ...y.cell.result.ok }, other = y.cell.action.mint.party === 'hunter' ? 'attacker' : 'hunter';
      after.tokens = [...y.before.tokens, { ...after.tokens.at(-1), holder: other }]; y.cell.result = { ok: Object.fromEntries(Object.entries(after).filter(([k, v]) => JSON.stringify(y.before[k]) !== JSON.stringify(v))) };
      expectRed('a mint that credits a different holder', checkLabels({ ...core, checkCorpus: () => ({ problems: [], stepsOf: [y] }) }, texts.machine, corpus), 'does not satisfy what its label says'); }
  }
  {
    // a claim about money: flipped, or tied to a step with no payout, with the ledger regenerated as the tool would
    const { clausesOf, evaluate, storyRuns } = await import('./suite.mjs');
    const judge = y => { const e2 = evaluate(core, corpus, y, { grid: false, traces: false }); e2.runs = Object.fromEntries(y.map(s => [s.file, storyRuns(core, s)])); return checkClauses(core, y, e2, { synth: texts.synth, pin: clausesOf(y), titles: texts.titles }); };
    const of22 = y => y.find(s => s.order === 22).bullets.find(b => b.label === 'Money').clauses.find(c => c.tie.step !== undefined && !c.tie.theorem);
    const flip = bad(s => { const c = of22(s); c.text = c.text.replace('keeps', 'loses'); });
    expectRed('a money claim flipped (keeps to loses), the ledger regenerated', judge(flip), 'not the words of the money claim');
    const moved = bad(s => { const c = of22(s); c.tie.step = 3; c.id = c.id.replace(/step-\d+$/, 'step-3'); });
    expectRed('a money claim tied to a step where nothing was paid, the ledger regenerated', judge(moved), 'do not show payout-kept');
    const none = bad(s => { delete of22(s).money; });
    expectRed('a money claim that names no kind of money movement', judge(none), 'names no kind of money movement');
  }
  // --- the observed verdict: a refused spend recorded as accepted must turn its row red
  {
    const { storyRuns } = await import('./suite.mjs');
    const st = stories.find(s => s.order === 16), sr = storyRuns(core, st);
    const run = clone([sr.trunk, ...sr.forks.map(z => z.run)].find(y => y.steps.some(z => z.a.spend && z.r.reason === 'suspendedCheckpoint')));
    const i = run.steps.findIndex(z => z.a.spend && z.r.reason === 'suspendedCheckpoint'), x = run.steps[i];
    x.s = { ...x.b, now: x.b.now + 1 }; x.r = { ok: true, state: x.s }; run.states[i + 1] = x.s;
    const rows = core.theoremReport(core.ctxAt(run, i, true));
    expectRed('an accepted spend where the checkpoint is suspended', rows.no_spend_while_suspended.holds ? [] : ['no_spend_while_suspended: red on the fabricated acceptance'], 'no_spend_while_suspended: red');
  }
  // --- the Lean stories
  expectRed('a Lean story dropped', checkLeanCoverage(corpus, stories.filter(s => s.story !== 'forged-roster-refused')), 'has no story file');
  expectRed('a Lean fork dropped', checkLeanCoverage(corpus, bad(s => { s.find(x => x.story === 'handover-with-both-quorums').forks = []; })), 'is not played');
  expectRed('a Lean trunk step changed', checkLeanCoverage(corpus, bad(s => { s[0].steps[0].action.rotate.said = 999; })), 'trunk step 0 differs');
  // --- the refusals
  expectRed('a refusal missing from the machine text', checkRefusals(core, texts.machine.replace('  | noToken\n', ''), texts.core, stories), 'noToken');
  expectRed('a decision site renamed in the machine text', checkRefusals(core, texts.machine.replace('throw .noToken', 'throw .noTokenX'), texts.core, stories), 'noToken: 0 decision sites in Machine.lean, 1 in the core');
  expectRed('a decision site dropped from the core', checkRefusals(core, texts.machine, texts.core.replace("if (!has(s.tokens, t)) refuse('noToken');", ''), stories), 'noToken: 1 decision sites in Machine.lean, 0 in the core');
  expectRed('a refusal no story meets', checkRefusals(core, texts.machine, texts.core, bad(s => s.forEach(st => { st.forks = st.forks.filter(f => !f.steps.some(x => x.expect === 'noToken')); }))), 'noToken: no story step is refused with it');
  // --- the natural numbers: a core that does not validate its inputs, and one that rounds a sum
  const infra = [
    ['no-validation', 'const bad = validateState(s) || validateAction(action);', 'const bad = null;', checkNat, 'invalid'],
    ['successor-unchecked', "const addN = (a, b, field) => { const r = a + b; if (!isNat(r)) throw new Boundary(field); return r; };", 'const addN = (a, b, field) => a + b;', checkNat, 'invalid-nat/now'],
    ['attacker-reads-bypass-suspension', "if (s.suspended) refuse('suspendedCheckpoint');\n      if (!(s.now <= d.upper)) refuse('expiredValidity');", "if (s.suspended && d.party !== 'attacker') refuse('suspendedCheckpoint');\n      if (!(s.now <= d.upper)) refuse('expiredValidity');", (M2, sts) => {
      const st = sts.find(s => s.order === 32), a = st.forks[0].steps[0].action;
      const run = M2.runOf(st.registration, [...st.steps.map(t => t.action), { consume: { ...a.consume, party: 'attacker' } }]);
      const rows = M2.theoremReport(M2.ctxAt(run, run.steps.length - 1, true));
      return run.steps.at(-1).r.ok && !rows.no_anchor_while_suspended.holds ? ['no_anchor_while_suspended: red when only the attacker\'s read passes'] : [];
    }, 'no_anchor_while_suspended: red'],
    ['replay-origin-unchecked', "  if (bad) return { ok: false, reason: bad, at: -1, state: s };\n  if (!Array.isArray(actions))", "  if (false) return { ok: false, reason: bad, at: -1, state: s };\n  if (!Array.isArray(actions))", checkNat, 'replay of an empty list'],
  ];
  const text = readFileSync(join(HERE, 'core.mjs'), 'utf8');
  const scratch = mkdtempSync(join(WORK, 'freshness-infra-'));
  for (const [id, needle, repl, check, want] of infra) {
    const n = text.split(needle).length - 1;
    if (n !== 1) { problems.push(`control ${id}: needle occurs ${n} times`); continue; }
    const dir = join(scratch, id); mkdirSync(dir);
    writeFileSync(join(dir, 'core.mjs'), text.replace(needle, () => repl));
    const M2 = await import(join(dir, 'core.mjs'));
    expectRed(`the core: ${id}`, check(M2, stories), want);
  }
  rmSync(scratch, { recursive: true, force: true });
  // --- every mutant of the core
  console.log(`running ${MUTANTS.length} mutants of the core`);
  const mr = await runMutants(MUTANTS);
  const { ledgerPairs } = await import('./scenario-gate.mjs');
  const ledger = ledgerPairs(readFileSync(MUTANT_LEDGER, 'utf8'));
  let parityRed = 0, anyRed = 0;
  const rowsKilled = {};
  for (const m of MUTANTS) {
    const r = mr[m.id];
    if (r.crashed) { problems.push(`mutant ${m.id}: crashed: ${r.crashed}`); continue; }
    if (r.parity > 0) parityRed++;
    if (r.red.length) anyRed++;
    if (!r.parity && !r.red.length) problems.push(`mutant ${m.id}: SURVIVED: neither the corpus parity nor any theorem row went red`);
    for (const n of r.red) (rowsKilled[n] ||= []).push(m.id);
  }
  console.log(`  ${MUTANTS.length} mutants: corpus parity red for ${parityRed}, a theorem row red for ${anyRed}, both for ${MUTANTS.filter(m => mr[m.id].parity > 0 && mr[m.id].red.length).length}`);
  // a mutant of a helper that only the theorems use (the machine never calls it) is seen by the rows alone
  const SPEC_ONLY = ['joint-by-untimed'];
  for (const m of MUTANTS) if (mr[m.id] && !mr[m.id].crashed && !(mr[m.id].parity > 0) && !SPEC_ONLY.includes(m.id)) problems.push(`mutant ${m.id}: the Lean corpus does not catch it (parity stayed green)`);
  // the Lean ledger, both directions: every (theorem, mutant) pair of the ledger is red here, every row is red for some mutant
  let pairs = 0;
  for (const [thm, ids] of Object.entries(ledger.theorem)) {
    for (const id of ids) {
      if (!mr[id]) { problems.push(`ledger: ${thm} names the mutant ${id}, which the core has no twin of`); continue; }
      pairs++;
      if (!mr[id].red.includes(thm)) problems.push(`ledger: the mutant ${id} does not turn the row ${thm} red`);
    }
  }
  for (const [act, { rows, ids }] of Object.entries(ledger.action)) {
    for (const id of ids) {
      if (!mr[id]) { problems.push(`ledger: ${act} names the mutant ${id}, which the core has no twin of`); continue; }
      pairs++;
      if (!(mr[id].parity > 0) && !mr[id].red.length) problems.push(`ledger: the mutant ${id} of ${act} turns neither the corpus nor any row red`);
    }
  }
  const unkilled = core.TH.map(t => t.name).filter(n => !rowsKilled[n]);
  for (const n of unkilled) problems.push(`row ${n}: no mutant of the core turns it red (an "exhibits only" row)`);
  console.log(`  ledger pairs checked ${pairs}; rows turned red by some mutant ${core.TH.length - unkilled.length} of ${core.TH.length}`);
  if (problems.length) { console.error('RED (selftest):\n  ' + problems.slice(0, 60).join('\n  ') + (problems.length > 60 ? `\n  … ${problems.length - 60} more` : '')); process.exit(1); }
  console.log('GREEN (selftest): every control red for its intended reason; production GREEN');
}

export async function traceSelftest({ checkCorpus, freshCorpus, CORPUS, sha256 }) {
  const core = await import('./core.mjs');
  const corpus = JSON.parse(readFileSync(CORPUS, 'utf8'));
  const problems = [];
  const expectRed = (name, probs, substring) => {
    if (!probs.length) problems.push(`control ${name}: stayed GREEN`);
    else if (!probs.some(p => p.includes(substring))) problems.push(`control ${name}: red for another reason (wanted "${substring}"): ${probs[0]}`);
    else console.log(`  red as intended  ${name}`);
  };
  const c = () => clone(corpus);
  if (checkCorpus(core, corpus).problems.length) problems.push('the production corpus is not green');
  { const x = c(); x.traces[0].cells.find(k => k.result.ok).result.ok.now += 1; expectRed('a post-state corrupted', checkCorpus(core, x).problems, 'post-state differs'); }
  { const x = c(); const k = x.grid.cells.find(k => k.result.err); k.result = { err: 'noClaim' === k.result.err ? 'tooOld' : 'noClaim' }; expectRed('a refusal renamed', checkCorpus(core, x).problems, 'the Lean refused'); }
  { const x = c(); const k = x.grid.cells.find(k => k.result.err); k.result = { ok: {} }; expectRed('a refusal turned into an acceptance', checkCorpus(core, x).problems, 'the Lean accepted'); }
  { const x = c(); x.grid.cells = []; expectRed('an emptied grid', checkCorpus(core, x).problems, 'no grid'); }
  { const x = c(); x.traces = []; expectRed('no traces', checkCorpus(core, x).problems, 'no traces'); }
  { const x = c(); x.leanStories = []; expectRed('no Lean stories', checkCorpus(core, x).problems, 'no leanStories'); }
  { const x = c(); x.stories[0].initial.now = 5; expectRed('an initial state corrupted', checkCorpus(core, x).problems, 'initial state differs'); }
  { const x = c(); x.grid.cells = x.grid.cells.filter(k => k.result.err !== 'noToken'); x.traces.forEach(t => { t.cells = t.cells.filter(k => k.result.err !== 'noToken'); });
    x.leanStories.forEach(s => { s.forks = s.forks.filter(f => f.cell.result.err !== 'noToken'); }); x.stories.forEach(s => s.forks.forEach(f => { f.cells = f.cells.filter(k => k.result.err !== 'noToken'); }));
    expectRed('a refusal name no cell is refused with', checkCorpus(core, x).problems, 'no corpus cell is refused noToken'); }
  { const x = c(); x.schema = 'something-else'; expectRed('a wrong schema', checkCorpus(core, x).problems, 'schema'); }
  { const x = c(); const k = x.grid.cells.find(k => k.result.err); k.result = { err: k.result.err, ok: { now: 2 ** 53 } }; expectRed('a refusal with an added success holding an unsafe number', checkCorpus(core, x).problems, 'not exactly err or ok'); }
  { const x = c(); x.grid.cells.find(k => k.result.ok).result = {}; expectRed('a result with no success tag', checkCorpus(core, x).problems, 'not exactly err or ok'); }
  { const x = c(); x.grid.cells.find(k => k.result.ok && k.result.ok.now !== undefined).result.ok.now = 2 ** 53; expectRed('a success leaving the exact domain', checkCorpus(core, x).problems, 'outside the Lean domain'); }
  { const x = c(); x.grid.bases.push({ state: { ...x.grid.bases[0].state, now: 2 ** 53 }, story: 'extra', after: 0 }); expectRed('an unused malformed grid state', checkCorpus(core, x).problems, 'every base state is checked'); }
  { const x = c(); x.grid.cells.find(k => k.result.err).action = { tick: { by_: 1, extra: 1 } }; expectRed('an action that is not a value of the Lean type', checkCorpus(core, x).problems, 'outside the Lean domain'); }
  { const mk = f => { const x = c(); const reg = { ...x.stories[0].registration, window: 0 }; x.stories.push({ story: 'non-enrolled', registration: reg, registered: false, initial: core.initial(reg), trunk: [], forks: [] }); f(x); return x; };
    if (checkCorpus(core, mk(() => {})).problems.length) problems.push('control a valid non-enrolment story: refused'); else console.log('  a valid non-enrolment story is accepted');
    expectRed('a non-enrolled initial state past the exact domain', checkCorpus(core, mk(x => { x.stories.at(-1).initial.now = 2 ** 53; })).problems, 'initial state is outside');
    expectRed('a non-enrolled initial state that is a string', checkCorpus(core, mk(x => { x.stories.at(-1).initial = 'x'; })).problems, 'initial state is outside');
    expectRed('a non-enrolled initial state the machine does not give', checkCorpus(core, mk(x => { x.stories.at(-1).initial.checkpoint = 1; })).problems, 'initial state differs');
    expectRed('a base of the non-enrolled story with another time', checkCorpus(core, mk(x => { x.stories.at(-1).story = 'non-enrolled'; x.grid.bases.push({ story: 'non-enrolled', state: { ...core.initial(x.stories.at(-1).registration), now: 1 }, after: 0 }); })).problems, 'is not the one story');
    expectRed('a base that names a story nobody replays', checkCorpus(core, mk(x => { x.grid.bases.push({ story: 'no-such-story', state: core.initial(x.stories.at(-1).registration), after: 0 }); })).problems, 'does not');
    expectRed('a used base relabelled with the non-enrolled name', checkCorpus(core, mk(x => { const i = x.grid.bases.findIndex((b, j) => x.grid.cells.some(cc => cc.base === j) && !/^\(seeded/.test(b.story)); x.grid.bases[i].story = 'non-enrolled'; x.grid.bases[i].after = 0; })).problems, 'is not the one story');
    expectRed('a seeded base relabelled as the other seeded state', checkCorpus(core, mk(x => { const s = x.grid.bases.filter(b => /^\(seeded/.test(b.story)); s[0].story = s[1].story; })).problems, 'is not (seeded');
    const k = c().grid.bases.findIndex(b => c().stories.some(s => s.story === b.story));
    { const x = c(); x.grid.bases[k].after = Number.MAX_SAFE_INTEGER; expectRed('a grid offset past its own story', checkCorpus(core, x).problems, 'offset'); }
    { const x = c(); x.grid.bases[0].after = 5; expectRed('a grid offset that is not a point of the Lean trunk (2 moved to 5)', checkCorpus(core, x).problems, 'offset'); }
    { const x = c(); x.grid.bases[0].after = x.grid.bases[0].after === 2 ? 4 : 2; expectRed('a grid base that is another step of its story', checkCorpus(core, x).problems, 'is not the one story'); }
    { const x = c(); x.grid.bases.at(-1).after = Number.MAX_SAFE_INTEGER; expectRed('a seeded base at a maximum-safe offset', checkCorpus(core, x).problems, 'stands at offset 0'); }
    { const x = c(); x.leanStories[0].forks[0].cell = null; expectRed('a null Lean fork cell', checkCorpus(core, x).problems, 'not an object'); } }
  { const x = c(); x.stories[0].registered = 'false'; expectRed('a flag that is a string', checkCorpus(core, x).problems, 'not true or false'); }
  { const x = c(); const f = x.stories.find(s => s.forks.length).forks[0]; f.after = []; expectRed('a fork offset that is an array', checkCorpus(core, x).problems, 'offset'); }
  { const x = c(); x.grid.cells[0].base = x.grid.bases.length; expectRed('a grid index past its list', checkCorpus(core, x).problems, 'base index'); }
  { const x = c(); x.grid.bases[0].after = 2 ** 53; expectRed('an unsafe base offset', checkCorpus(core, x).problems, 'offset'); }
  { const x = c(); x.stories[0].registered = false; x.stories[0].registration.window = 2 ** 53; expectRed('an unregistered story with an unsafe window', checkCorpus(core, x).problems, 'no non-enrolment'); }
  { const x = c(); x.stories[0].registered = false; expectRed('an unregistered story that the machine admits', checkCorpus(core, x).problems, 'the machine admits it'); }
  { const init = core.register(c().stories[0].registration).state;
    if (core.replay(init, {}).ok) problems.push('control replay of an object for the action list: stayed GREEN'); else console.log('  red as intended  replay of an object for the action list');
    let threw = false; try { core.initial({ ...c().stories[0].registration, window: 2 ** 53 }); } catch { threw = true; }
    if (!threw) problems.push('control initial with an oversized window: stayed GREEN'); else console.log('  red as intended  initial with an oversized window'); }
  { const text = readFileSync(join(HERE, 'core.mjs'), 'utf8'); const dir = mkdtempSync(join(WORK, 'freshness-trace-'));
    writeFileSync(join(dir, 'core.mjs'), applyMutant(text, MUTANTS.find(m => m.id === 'settle-ignores-window')));
    const M2 = await import(join(dir, 'core.mjs')); expectRed('a core with a guard removed', checkCorpus(M2, corpus).problems, 'the Lean refused'); rmSync(dir, { recursive: true, force: true }); }
  // the cold control: a copy of lean/ without .lake and without the built modules fails with the build step removed, and with it is byte-identical
  const { runDriver, LEAN_DIR } = await import('./lean-run.mjs');
  const tmp = mkdtempSync(join(WORK, 'freshness-cold-'));
  const leanCopy = join(tmp, 'lean');
  cpSync(LEAN_DIR, leanCopy, { recursive: true, filter: p => !/[\\/]\.lake([\\/]|$)/.test(p) });
  cpSync(join(HERE, '..', 'freshness'), join(tmp, 'simulator', 'freshness'), { recursive: true, filter: p => !/node_modules/.test(p) });
  const driver = join(tmp, 'simulator', 'freshness', 'FreshnessTraceDriver.lean');
  let coldFailed = false;
  try { runDriver({ leanDir: leanCopy, driver, build: false }); } catch { coldFailed = true; }
  if (!coldFailed) problems.push('the cold control: the driver ran without its modules built');
  else console.log('  red as intended  the cold copy fails with the build step removed');
  const withBuild = runDriver({ leanDir: leanCopy, driver, build: true });
  const fresh = await freshCorpus();
  if (withBuild !== fresh) problems.push('the cold copy with the build step is not byte-identical with the production output');
  else console.log('  cold copy with the build step is byte-identical: sha256 ' + sha256(fresh).slice(0, 12));
  rmSync(tmp, { recursive: true, force: true });
  if (problems.length) { console.error('RED (selftest):\n  ' + problems.join('\n  ')); process.exit(1); }
  console.log('GREEN (selftest): every control red for its intended reason; production GREEN');
}
