#!/usr/bin/env node
/* Fresh complete Lean results, committed/embedded equality and actual replay through the
 * core and through the page's own inlined core. --selftest also checks corrupt corpora, a
 * live guard mutation of the core and a cold source copy. Compile or setup failures never
 * count as semantic controls. */
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, cpSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { freshCorpus, ROOT, HERE, sha256, sourceBindings } from './witness-board-corpus.mjs';
import { checkCorpus, equal } from './witness-board-core.mjs';
import { stepProperties, allCells } from './witness-board-properties.mjs';
import { createWindow } from './checkpoint-simulator-minidom.mjs';

export function embedded(html) {
  const m = html.match(/const BOARD_LEAN_CORPUS = ([\s\S]*?);\nconst BOARD_LEAN_CORPUS_SHA256 = '([a-f0-9]{64})';/);
  assert(m, 'missing embedded corpus');
  assert.equal(sha256(m[1]), m[2], 'embedded digest');
  return JSON.parse(m[1]);
}

function verify(fresh, committed, page) {
  assert(equal(fresh, committed), 'fresh/committed complete corpus mismatch');
  const emb = embedded(page);
  assert(equal(fresh, emb), 'fresh/embedded complete corpus mismatch');
  const report = checkCorpus(fresh);
  assert(report.ok, report.reasons.join('; '));
  for (const [i, cell] of allCells(fresh).entries()) for (const [id, p] of Object.entries(stepProperties(cell))) assert(p.holds, `cell ${i}: ${id}`);
  const w = createWindow(page);
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  const fromPage = w.WB.Core.checkCorpus(emb);
  assert(fromPage.ok, fromPage.reasons.join('; '));
  assert.equal(fromPage.cells, report.cells, 'page replays every cell');
  return report;
}

async function selftest(fresh, page) {
  const temp = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'witness-board-trace-'));
  console.log('Preserved control directory: ' + temp);
  const reject = (name, mutate, pattern) => {
    const bad = structuredClone(fresh);
    mutate(bad);
    const report = checkCorpus(bad);
    writeFileSync(join(temp, name + '.json'), JSON.stringify(bad));
    assert(!report.ok && report.reasons.some(r => pattern.test(r)), `${name}: wrong result ${JSON.stringify(report)}`);
    console.log('REJECTED ' + name + ': ' + report.reasons.find(r => pattern.test(r)));
  };
  reject('empty', c => { c.dates = []; c.grid = []; c.stories = []; }, /empty/);
  reject('wrong-version', c => { c.version = 99; }, /schema/);
  reject('flipped-verdict', c => { const cell = c.grid.find(x => x.result.ok); cell.result = { error: 'not newer' }; }, /result mismatch/);
  reject('forged-board', c => { const cell = c.stories[1].cells[1]; cell.result.ok[0].record.url += 'x'; }, /result mismatch/);
  reject('forged-instant', c => { c.dates.find(d => d.instant !== null).instant = '1'; }, /instant mismatch/);
  reject('forged-parse', c => { c.dates.find(d => d.parse !== null).parse.month += 1; }, /parse mismatch/);
  reject('dropped-refusal-name', c => {
    for (const cell of [...c.grid, ...c.stories.flatMap(s => [...s.cells, ...s.forks.flatMap(f => f.cells)])]) if (cell.result.error === 'not newer') cell.result = { ok: cell.board };
  }, /result mismatch|never refused/);
  const forged = structuredClone(fresh);
  forged.grid.find(c => c.result.ok).result.ok[0].record.eid = 'Bforged';
  const raw = JSON.stringify(forged);
  const forgedPage = page.replace(/const BOARD_LEAN_CORPUS = [\s\S]*?;\nconst BOARD_LEAN_CORPUS_SHA256 = '[a-f0-9]{64}';/, `const BOARD_LEAN_CORPUS = ${raw};\nconst BOARD_LEAN_CORPUS_SHA256 = '${sha256(raw)}';`);
  assert.throws(() => verify(forged, forged, forgedPage), /result mismatch|replays/, 'coherent hashes must not hide a false result');
  writeFileSync(join(temp, 'coherent-forged-page.html'), forgedPage);
  console.log('REJECTED coherent false result by replay');
  assert.throws(() => embedded(page.replace(/BOARD_LEAN_CORPUS_SHA256 = '[a-f0-9]{64}'/, "BOARD_LEAN_CORPUS_SHA256 = '" + '0'.repeat(64) + "'")), /embedded digest/);
  const mutant = join(temp, 'mutant');
  mkdirSync(mutant);
  for (const file of ['witness-board-core.mjs']) cpSync(join(HERE, file), join(mutant, file));
  const path = join(mutant, 'witness-board-core.mjs'), source = readFileSync(path, 'utf8');
  const needle = 'return c !== null && n !== null && c < n;';
  assert(source.includes(needle), 'guard mutation target');
  writeFileSync(path, source.replace(needle, 'return c !== null && n !== null && c <= n;'));
  const core = await import(pathToFileURL(path));
  assert(!core.checkCorpus(fresh).ok, 'guard mutation survived the corpus');
  console.log('REJECTED strict-order guard weakened: an equal instant is accepted by the mutant');
  const needle2 = 'if (witnessId(key) !== record.eid) return REFUSALS.otherWitness;';
  writeFileSync(path, source.replace(needle2, ''));
  const core2 = await import(pathToFileURL(path) + '?2');
  assert(!core2.checkCorpus(fresh).ok, 'identifier guard mutation survived the corpus');
  console.log('REJECTED identifier guard removed');
  const cold = join(temp, 'cold');
  cpSync(join(ROOT, 'lean'), join(cold, 'lean'), { recursive: true, filter: src => !src.split('/').includes('.lake') });
  cpSync(join(HERE, 'witness-board-scenarios'), join(cold, 'simulator', 'witness-board-scenarios'), { recursive: true });
  let failure = '';
  try { freshCorpus(cold, false); } catch (e) { failure = String(e.stdout ?? '') + String(e.stderr ?? '') + e.message; }
  writeFileSync(join(temp, 'cold-without-build.log'), failure);
  assert(/unknown module prefix|does not exist|\.olean|unknown package|no such file|could not|failed/i.test(failure), 'cold failure must name missing compiled imports');
  const rebuilt = freshCorpus(cold, true);
  writeFileSync(join(temp, 'cold-rebuilt.json'), JSON.stringify(rebuilt));
  assert(equal(rebuilt, fresh), 'cold complete output mismatch');
  console.log('PASS cold rebuild equals fresh output; no-build attempt rejected');
}

if (process.argv[1] === new URL(import.meta.url).pathname) {
  try {
    const fresh = freshCorpus(), committed = JSON.parse(readFileSync(join(HERE, 'witness-board-corpus.json'))), page = readFileSync(join(HERE, 'witness-board.html'), 'utf8');
    const report = verify(fresh, committed, page);
    if (process.argv.includes('--selftest')) await selftest(fresh, page);
    console.log(JSON.stringify({ ok: true, ...report, sha256: sha256(JSON.stringify(fresh)), sources: sourceBindings() }));
  } catch (e) { console.error(e.stack); process.exitCode = 1; }
}
