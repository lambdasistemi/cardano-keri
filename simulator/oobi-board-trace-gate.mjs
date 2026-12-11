#!/usr/bin/env node
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, cpSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { freshCorpus, HERE, sha256, sourceBindings } from './oobi-board-corpus.mjs';
import { checkCorpus, equal } from './oobi-board-core.mjs';
import { stepProperties, resolvedCells } from './oobi-board-properties.mjs';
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
  const cells = resolvedCells(fresh);
  assert.equal(cells.length, report.cells, 'every cell was resolved');
  for (const [i, cell] of cells.entries()) for (const [id, p] of Object.entries(stepProperties(cell))) assert(p.holds, `cell ${i}: ${id}`);
  const w = createWindow(page);
  assert.equal(w.__errors.length, 0, w.__errors.map(e => e.stack).join('\n'));
  const fromPage = w.OB.Core.checkCorpus(emb);
  assert(fromPage.ok, fromPage.reasons.join('; '));
  assert.equal(fromPage.cells, report.cells, 'page replays every cell');
  return report;
}

async function selftest(fresh, page) {
  const temp = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'oobi-board-trace-'));
  console.log('Preserved control directory: ' + temp);
  const reject = (name, mutate, pattern) => {
    const bad = structuredClone(fresh);
    mutate(bad);
    const report = checkCorpus(bad);
    writeFileSync(join(temp, name + '.json'), JSON.stringify(bad));
    assert(!report.ok && report.reasons.some(r => pattern.test(r)), `${name}: wrong result ${JSON.stringify(report).slice(0, 300)}`);
    console.log('REJECTED ' + name + ': ' + report.reasons.find(r => pattern.test(r)).slice(0, 160));
  };
  reject('empty', c => { c.dates = []; c.grid = []; c.stories = []; }, /empty/);
  reject('wrong-version', c => { c.version = 99; }, /schema/);
  reject('flipped-verdict', c => { const cell = c.grid.find(x => x.r.ok !== undefined); cell.r = { error: 'not a later instant' }; }, /result mismatch/);
  reject('forged-board', c => { const cell = c.stories[1].cells[0]; c.worlds[cell.r.ok] = structuredClone(c.worlds[cell.r.ok]); c.worlds[cell.r.ok].board.entries[0].datum.oobi += 'x'; }, /result mismatch/);
  reject('forged-instant', c => { c.dates.find(d => d.instant !== null).instant = '1'; }, /instant mismatch/);
  reject('forged-parse', c => { c.dates.find(d => d.parse !== null).parse.month += 1; }, /parse mismatch/);
  reject('dangling-table-reference', c => { c.grid[0].e = 99999; }, /table reference/);
  reject('dropped-refusal-name', c => { for (const cell of [...c.grid, ...c.stories.flatMap(s => [...s.cells, ...s.forks.flatMap(f => f.cells)])]) if (cell.r.error === 'the board token is not burned') cell.r = { ok: cell.w }; }, /result mismatch|never refused/);
  const forged = structuredClone(fresh);
  const victim = forged.grid.find(c => c.r.ok !== undefined);
  forged.worlds[victim.r.ok] = structuredClone(forged.worlds[victim.r.ok]);
  forged.worlds[victim.r.ok].board.entries[0].deposit += 2;
  const raw = JSON.stringify(forged);
  const forgedPage = page.replace(/const BOARD_LEAN_CORPUS = [\s\S]*?;\nconst BOARD_LEAN_CORPUS_SHA256 = '[a-f0-9]{64}';/, () => `const BOARD_LEAN_CORPUS = ${raw};\nconst BOARD_LEAN_CORPUS_SHA256 = '${sha256(raw)}';`);
  assert.throws(() => verify(forged, forged, forgedPage), /result mismatch|replays|holds|cell/, 'coherent hashes must not hide a false result');
  writeFileSync(join(temp, 'coherent-forged-page.html'), forgedPage);
  console.log('REJECTED coherent false result by replay');
  assert.throws(() => embedded(page.replace(/BOARD_LEAN_CORPUS_SHA256 = '[a-f0-9]{64}'/, "BOARD_LEAN_CORPUS_SHA256 = '" + '0'.repeat(64) + "'")), /embedded digest/);
  const mutant = join(temp, 'mutant');
  mkdirSync(mutant);
  cpSync(join(HERE, 'oobi-board-core.mjs'), join(mutant, 'oobi-board-core.mjs'));
  const path = join(mutant, 'oobi-board-core.mjs'), source = readFileSync(path, 'utf8');
  const mutate = async (name, needle, replacement, tag) => {
    assert(source.includes(needle), name + ': mutation target');
    writeFileSync(path, source.replace(needle, replacement));
    const core = await import(pathToFileURL(path) + '?' + tag);
    assert(!core.checkCorpus(fresh).ok, name + ' survived the corpus');
    console.log('REJECTED ' + name);
  };
  await mutate('strict-order guard weakened', 'return c !== null && n !== null && c < n;', 'return c !== null && n !== null && c <= n;', 'a');
  await mutate('threshold ignored', 'return metBy(c, ok) ? null : REFUSALS.belowThreshold;', 'return null;', 'b');
  await mutate('withdrawal does not name the destination', '({ ref: e.ref, date: e.datum.date, destination })', "({ ref: e.ref, date: e.datum.date, destination: '' })", 'c');
  await mutate('burn authorized by the publication evidence', 'k => evBurnVerifies(ev, k, withdrawalOf(e, destination))', 'k => evVerifies(ev, k, e.datum)', 'd');
  await mutate('roster not checked', 'if (new Set(keys).size !== keys.length) return REFUSALS.duplicateKey;', '', 'e');
  await mutate('donation not checked', 'if (BigInt(bu.donation) !== halfOf(e.deposit)) return REFUSALS.donationNotHalf;', '', 'f');
  await mutate('token kept accepted', 'if (!bu.tokenBurned) return REFUSALS.tokenKept;', '', 'g');
  await mutate('board step changes the view', "return r.ok ? { ok: { board: r.ok, view: world.view } } : r;", "return r.ok ? { ok: { board: r.ok, view: [] } } : r;", 'h');
}

if (process.argv[1] === new URL(import.meta.url).pathname) {
  try {
    const fresh = freshCorpus(), committed = JSON.parse(readFileSync(join(HERE, 'oobi-board-corpus.json'))), page = readFileSync(join(HERE, 'oobi-board.html'), 'utf8');
    const report = verify(fresh, committed, page);
    if (process.argv.includes('--selftest')) await selftest(fresh, page);
    console.log(JSON.stringify({ ok: true, ...report, sha256: sha256(JSON.stringify(fresh)), sources: sourceBindings() }));
  } catch (e) { console.error(e.stack); process.exitCode = 1; }
}
