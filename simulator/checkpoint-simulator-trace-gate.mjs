#!/usr/bin/env node
/*
 * checkpoint-simulator-trace-gate.mjs — reproducibility and conformance
 * verifier for the Lean trace corpus embedded in checkpoint-simulator.html.
 *
 * Fresh on every run it:
 *   1. builds the repository modules the driver imports (`lake build
 *      CardanoKeri.Checkpoint`, a no-op when .lake/ is current, so a fresh
 *      clone or worktree with no ignored build output works) and runs the
 *      committed lean/CheckpointTraceDriver.lean in the repository's Lean
 *      environment (the durable producer; its JSON is disposable);
 *   2. requires valid JSON with the expected schema, nonempty traces and a
 *      nonempty grid;
 *   3. extracts the embedded LEAN_CORPUS fixture and its stated sha256 from
 *      the committed page, and compares fresh Lean output against both by
 *      hash and by structure (first structural difference reported);
 *   4. replays EVERY step of the fresh corpus — applied and refused — through
 *      the JavaScript core: seeded traces step by step, every grid cell from
 *      its seeded state, and the consumability probes; a refusal the core
 *      accepts, an acceptance it refuses, or a different flow / post-state
 *      is RED, so refusal parity with the Lean is a gate and not a reading;
 *   5. checks every theorem property T1–T16 on every applied step;
 *   6. executes the page's ACTUAL production script in the minimal DOM and
 *      replays the fresh corpus through the page's own inlined core
 *      (window.CK.replayCorpus) — never a copied transition implementation;
 *   7. prints counts and the fresh sha, GREEN only if everything agrees.
 *
 * Usage:
 *   node simulator/checkpoint-simulator-trace-gate.mjs
 *   node simulator/checkpoint-simulator-trace-gate.mjs --selftest
 *
 * --selftest proves the gate can fail: a mutated post-state in a scratch copy
 * of the embedded corpus, an emptied embedded corpus, a mutated stated sha,
 * and a core with a guard flipped (freeze without a short pool) — each RED
 * for its intended reason; then the cold control: a scratch copy of lean/
 * without .lake fails with the build step removed and, with it, produces
 * byte-identical output — then production GREEN.
 */

import { readFileSync, readdirSync, writeFileSync, mkdtempSync, rmSync, cpSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { createWindow } from './checkpoint-simulator-minidom.mjs';
import { countControls, each, executedAll, loopControls } from './gate-counts.mjs';
import { controlsOf } from './gate-count-controls.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const LEAN = join(HERE, '..', 'lean');
const HTML = join(HERE, 'checkpoint-simulator.html');
const CORE = join(HERE, 'checkpoint-simulator-core.mjs');
const sha256 = b => createHash('sha256').update(b).digest('hex');
const SCHEMA = 'cardano-keri.checkpoint-trace';

const DRIVER = 'CheckpointTraceDriver.lean';
const lake = (args, cwd) => execFileSync(process.env.LAKE_BIN || 'lake', args,
  { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024 });
// the repository modules the driver imports (its `import` lines minus Lean's
// own): `lake env lean` resolves them only from built .olean files
function driverImports(leanDir) {
  return readFileSync(join(leanDir, DRIVER), 'utf8').split('\n').map(l => l.match(/^import\s+(\S+)/)).filter(Boolean)
    .map(m => m[1]).filter(m => !/^(Lean|Init|Std|Lake)(\.|$)/.test(m));
}
// runDriver(opts) → the driver's stdout. Builds the imported modules first
// (`lake build CardanoKeri.Checkpoint`), so the gate works from a fresh clone
// or worktree with no ignored .lake/; opts.build === false skips that step
// (the selftest's cold control proves the step is load-bearing).
function runDriver(opts = {}) {
  const leanDir = opts.leanDir || LEAN;
  const mods = driverImports(leanDir);
  if (!mods.length) throw new Error(`${DRIVER} imports no repository module`);
  if (opts.build !== false) {
    try { lake(['build', ...mods], leanDir); }
    catch (e) { throw new Error(`lake build ${mods.join(' ')} failed — run \`cd lean && nix shell nixpkgs#lean4 -c lake build ${mods.join(' ')}\` to see why: ` + (String(e.stdout || '') + String(e.stderr || '')).slice(-600)); }
  }
  return lake(['env', 'lean', DRIVER], leanDir);
}

function extractEmbedded(doc) {
  const fm = doc.match(/const LEAN_CORPUS = (\{.*?\});\nconst LEAN_CORPUS_SHA256 = '([0-9a-f]{64})';\n/s);
  if (!fm) throw new Error('LEAN_CORPUS / LEAN_CORPUS_SHA256 not found in the page');
  return { fixtureText: fm[1], statedSha: fm[2] };
}

/* --- replay: the core's own checker (shared with the page's selftest) ----- */

const replayCorpus = (core, corpus) => core.checkCorpus(corpus);

/* --- one full gate evaluation --------------------------------------------- */

async function runGate(opts) {
  const html = opts.html || HTML;
  const reasons = [];
  let doc;
  try { doc = readFileSync(html, 'utf8'); } catch (e) { return { ok: false, reasons: ['page unreadable: ' + e.message] }; }
  let freshRaw = opts.freshRaw;
  if (!freshRaw) {
    try { freshRaw = runDriver(); }
    catch (e) { return { ok: false, reasons: ['the committed Lean driver fails: ' + (String(e.stdout || '') + String(e.stderr || '')).slice(-600)] }; }
  }
  const freshSha = sha256(freshRaw);
  if(readFileSync(join(HERE,'checkpoint-simulator-corpus.json'),'utf8')!==freshRaw)reasons.push('fresh/committed local corpus mismatch');
  let fresh;
  const lossy = (await import(pathToFileURL(opts.core || CORE).href + '?l=' + Date.now())).lossyJsonNumbers(freshRaw);
  if (lossy.length) return { ok: false, reasons: ['driver output has number literals beyond 2^53 − 1: ' + lossy.slice(0, 3).join(', ')] };
  try { fresh = JSON.parse(freshRaw); } catch (e) { return { ok: false, reasons: ['driver output is not valid JSON'] }; }
  if (fresh.schema !== SCHEMA || fresh.version !== 2) reasons.push('driver output has the wrong schema/version');
  if (!Array.isArray(fresh.traces) || !fresh.traces.length || [...each('fresh traces searched for one without steps', fresh.traces)].some(t => !t.steps || !t.steps.length))
    reasons.push('fresh corpus has no traces or a trace without steps');
  const played = readdirSync(join(HERE, 'checkpoint-simulator-scenarios')).filter(f => f.endsWith('.json')).length;
  if (!Array.isArray(fresh.stories) || fresh.stories.length !== played || [...each('fresh story cells searched for one without steps', fresh.stories)].some(s => !s.steps || !s.steps.length))
    reasons.push(`fresh corpus has no story cells for all ${played} played stories`);
  // embedded fixture and stated sha
  let emb;
  try { emb = extractEmbedded(doc); } catch (e) { return { ok: false, reasons: [...reasons, e.message] }; }
  if (emb.statedSha !== freshSha)
    reasons.push(`stated sha ≠ fresh driver output — stated=${emb.statedSha.slice(0, 12)}… fresh=${freshSha.slice(0, 12)}…`);
  let fixture;
  try { fixture = JSON.parse(emb.fixtureText); } catch (e) { reasons.push('embedded corpus is not valid JSON'); }
  if (fixture) {
    if (!Array.isArray(fixture.traces) || !fixture.traces.length || !fixture.grid || !fixture.grid.cells || !fixture.grid.cells.length)
      reasons.push('embedded corpus empty or without traces / grid');
    else {
      const a = fresh, b = fixture;
      outer: {
        if (a.traces.length !== b.traces.length) { reasons.push(`traces: ${a.traces.length} fresh vs ${b.traces.length} embedded`); break outer; }
        for (const t of each('traces compared with the embedded corpus', a.traces.keys())) {
          if (a.traces[t].steps.length !== b.traces[t].steps.length) { reasons.push(`trace ${a.traces[t].name}: ${a.traces[t].steps.length} fresh steps vs ${b.traces[t].steps.length} embedded`); continue; }
          let differs = false;
          for (const i of each('steps compared with the embedded corpus', a.traces[t].steps.keys()))
            if (!differs && JSON.stringify(a.traces[t].steps[i]) !== JSON.stringify(b.traces[t].steps[i])) {
              reasons.push(`trace ${a.traces[t].name} step ${i}: first structural difference — fresh=` +
                JSON.stringify(a.traces[t].steps[i]).slice(0, 160) + '… embedded=' + JSON.stringify(b.traces[t].steps[i]).slice(0, 160) + '…');
              differs = true;
            }
        }
        if (JSON.stringify(a.grid) !== JSON.stringify(b.grid)) { reasons.push('grid: fresh and embedded differ'); break outer; }
        if (JSON.stringify(a.stories) !== JSON.stringify(b.stories)) { reasons.push('story cells: fresh and embedded differ'); break outer; }
      }
    }
  }
  // replay through the core module
  const core = await import(pathToFileURL(opts.core || CORE).href + '?t=' + Date.now());
  const rp = replayCorpus(core, fresh);
  reasons.push(...rp.reasons.slice(0, 40));
  if (rp.reasons.length > 40) reasons.push(`… and ${rp.reasons.length - 40} more`);
  // the duplicity cases, compared here so that the number compared is counted: the core's own loop reports none
  for (const { input: { epoch, sn, context, rival, name }, accepted } of each('duplicity comparisons', fresh.duplicity || []))
    if (core.concreteDuplicityAt(epoch, sn, context, rival) !== accepted) reasons.push('duplicity ' + name + ': verdict differs from Lean');
  // every step of the fresh corpus: the seeded traces, the grid and the played stories
  const sum = list => (list || []).reduce((n, x) => n + (x.steps || []).length, 0);
  const found = sum(fresh.traces) + (fresh.grid?.cells || []).length + sum(fresh.stories);
  if (!rp.reasons.length) reasons.push(...executedAll('steps replayed', found, rp.applied + rp.refused),
    ...executedAll('consumability probes', (fresh.grid?.consumable || []).length, rp.cons));
  // replay through the page's own inlined core
  let pageSteps = 0;
  try {
    const win = createWindow(doc, { search: '' });
    if (win.__errors.length) reasons.push('page raised on load: ' + win.__errors.map(String).join(' | '));
    if (!win.CK || typeof win.CK.replayCorpus !== 'function') reasons.push('the page does not expose CK.replayCorpus: page execution not proved');
    else {
      const r = win.CK.replayCorpus(fresh);
      pageSteps = r.applied + r.refused;
      if (!r.reasons.length) reasons.push(...executedAll('steps replayed through the page', found, pageSteps),
        ...executedAll('consumability probes through the page', (fresh.grid?.consumable || []).length, r.cons));
      if (r.reasons.length) reasons.push('page replay RED: ' + r.reasons.slice(0, 5).join(' | '));
      if (!(r.applied > 0 && r.refused > 0)) reasons.push('page replay covered no applied or no refused steps');
    }
  } catch (e) { reasons.push('page execution failed: ' + (e && e.stack || e)); }
  if (reasons.length) return { ok: false, reasons };
  return { ok: true, freshSha, traces: fresh.traces.length, applied: rp.applied, refused: rp.refused,
    theoremChecks: rp.theoremChecks, cons: rp.cons, pageSteps, cells: fresh.grid.cells.length, storyCells: rp.storyCells || 0 };
}

function report(r, prefix) {
  console.log((prefix || '') + `GREEN: Lean regeneration identical (sha ${r.freshSha.slice(0, 12)}…); ${r.traces} traces + ${r.cells} grid cells + ${r.storyCells} story cells replayed through the core: ` +
    `${r.applied} applied, ${r.refused} refused, ${r.theoremChecks} theorem reports all holding, ${r.cons} consumability probes agree; ` +
    `${r.pageSteps} steps replayed through the page's inlined core`);
}

/* --- selftest --------------------------------------------------------------- */

async function selftest(work) {
  const doc = readFileSync(HTML, 'utf8');
  const coreText = readFileSync(CORE, 'utf8');
  const freshRaw = runDriver();
  const emb = extractEmbedded(doc);
  await countControls([...controlsOf.checkpointTrace, ...loopControls('checkpoint-simulator-trace-gate.mjs')], { jobs: 6 });
  const baseline=await runGate({freshRaw});
  if(!baseline.ok)throw Error('positive baseline: '+baseline.reasons.join('; '));
  const controls = [
    { name: 'recorded keep issue removed from the happy trace',
      expect: /^trace happy-path step \d+: Lean applied, the core refused \(no-witnessed-rotation\)/m,
      pageExpect: /^page replay RED: .*trace happy-path step \d+: Lean applied, the core refused \(no-witnessed-rotation\)/m,
      make: () => {
        const changed = JSON.parse(freshRaw);
        const trace = changed.traces.find(t => t.name === 'happy-path');
        const step = trace.steps.find(st => st.action?.rotate?.op === 'keep' && st.result);
        const {epoch, sn} = step.input.checkpointLive.l;
        const row = trace.env.mintTransactions.advances.find(r => r.kind === 'advance' &&
          r.epoch === epoch && r.sn === sn && r.next === step.action.rotate["sn'"]);
        row.observation.transaction.mint = [];
        return {freshRaw: JSON.stringify(changed)};
      } },
    { name: 'post-state mutated in the embedded corpus', expect: /structural difference|stated sha|grid: fresh and embedded differ|story cells: fresh and embedded differ/,
      make: () => ({ html: writeTmp('m1.html', doc.replace(emb.fixtureText, emb.fixtureText.replace('"pool":8', '"pool":9'))), freshRaw }) },
    { name: 'embedded corpus emptied', expect: /empty|not found|stated sha/,
      make: () => ({ html: writeTmp('m2.html', doc.replace(/const LEAN_CORPUS = \{.*?\};\n/s, 'const LEAN_CORPUS = {};\n')), freshRaw }) },
    { name: 'no consumability probe replayed through the page', expect: /consumability probes through the page: discovered \d+, executed 0/,
      make: () => {
        const needle = 'for (const c of g.consumable || [])';
        if (!doc.includes(needle)) throw new Error('selftest: probe loop not found in the page');
        return { html: writeTmp('m4.html', doc.replace(needle, 'for (const c of [])')), freshRaw };
      } },
    { name: 'stated sha mutated', expect: /stated sha ≠/,
      make: () => ({ html: writeTmp('m3.html', doc.replace(emb.statedSha, (emb.statedSha[0] === '0' ? '1' : '0') + emb.statedSha.slice(1))), freshRaw }) },
    { name: 'core guard flipped: freeze without a short pool', expect: /Lean refused, the core applied|theorem VIOLATED/,
      make: () => {
        const needle = "if (!(l.pool < p.P)) return refuse('pool-covers-premium');";
        if (!coreText.includes(needle)) throw new Error('selftest: freeze needle not found');
        return { core: writeTmp('core-m.mjs', coreText.replace(needle, '')), freshRaw };
      } },
  ];
  const writeTmp = (n, t) => { const p = join(work, n); writeFileSync(p, t); return p; };
  let ran = 0;
  for (const c of controls) {
    ran++;
    const r = await runGate(c.make());
    if (r.ok) { console.error(`SELFTEST RED: control «${c.name}» ACCEPTED by the gate`); return 1; }
    const text = r.reasons.join('\n');
    if (!c.expect.test(text) || (c.pageExpect && !c.pageExpect.test(text))) { console.error(`SELFTEST RED: «${c.name}» failed for the wrong reason:\n${text.slice(0, 600)}`); return 1; }
    console.log(`negative control «${c.name}»: RED as expected — ${text.split('\n').find(line=>c.expect.test(line)).slice(0,140)}`);
  }
  const short = executedAll('negative controls', controls.length, ran);
  if (short.length) { console.error('SELFTEST RED: ' + short.join('; ')); return 1; }
  // the cold control: a scratch copy of lean/ without .lake — with the build step
  // removed the driver cannot resolve its imports; with it, the output is
  // byte-identical to the warm run
  // (the driver also reads ../simulator/checkpoint-simulator-scenarios, so the
  // copy keeps the repository layout: <work>/repo/lean and <work>/repo/simulator)
  const cold = join(work, 'repo', 'lean');
  cpSync(LEAN, cold, { recursive: true, filter: src => !/[\\/]\.lake([\\/]|$)/.test(src) });
  cpSync(join(HERE, 'checkpoint-simulator-scenarios'), join(work, 'repo', 'simulator', 'checkpoint-simulator-scenarios'), { recursive: true });
  let coldFail = null;
  try { runDriver({ leanDir: cold, build: false }); } catch (e) { coldFail = String(e.stdout || '') + String(e.stderr || '') + String(e.message || ''); }
  if (coldFail === null) { console.error('SELFTEST RED: the cold copy ran the driver with the build step removed (is .lake really absent from the copy?)'); return 1; }
  if (!/unknown module prefix|No directory 'CardanoKeri'|\.olean|does not exist|unknown package/.test(coldFail)) { console.error('SELFTEST RED: the cold copy failed for the wrong reason:\n' + coldFail.slice(0, 600)); return 1; }
  console.log(`negative control «cold copy of lean/ without .lake, build step removed»: RED as expected — ${coldFail.split('\n')[0].slice(0, 140)}`);
  const coldRaw = runDriver({ leanDir: cold });
  if (sha256(coldRaw) !== sha256(freshRaw)) { console.error('SELFTEST RED: the cold copy built and ran, but its output differs from the warm run'); return 1; }
  console.log(`cold control GREEN: lake build ${driverImports(cold).join(' ')} then the driver, from a copy with no .lake — output sha ${sha256(coldRaw).slice(0, 12)}… identical to the warm run`);
  const green = await runGate({ freshRaw });
  if (!green.ok) { console.error('SELFTEST RED: production does not return GREEN:\n' + green.reasons.join('\n')); return 1; }
  report(green, `selftest GREEN: ${ran} negative controls RED for the expected reason, the cold control RED without the build and GREEN with it; `);
  return 0;
}

const work = mkdtempSync(join(tmpdir(), 'ck-trace-gate-'));
for (const dependency of ['attestation.mjs','checkpoint-conviction.mjs', 'registry-economic-core.mjs', 'registry-wire.mjs'])
  cpSync(join(HERE, dependency), join(work, dependency));
let code = 1;
try {
  if (process.argv.includes('--selftest')) code = await selftest(work);
  else {
    const r = await runGate({});
    if (r.ok) { report(r); code = 0; }
    else { console.error(`RED: ${r.reasons.length} problems`); r.reasons.forEach(x => console.error(' - ' + x)); code = 1; }
  }
} finally {
  // the scratch copies are evidence of a failure; a passing run leaves none behind
  if (code === 0) rmSync(work, { recursive: true, force: true });
  else console.log('Control artifacts: '+work);
}
process.exit(code);
