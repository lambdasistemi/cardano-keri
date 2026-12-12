#!/usr/bin/env node
/*
 * build.mjs — deterministic assembly of the single-file page: the stylesheet of the page template verbatim, the body, the
 * core slices of core.mjs inlined verbatim between their markers, the story files, the Lean corpus with its sha256, the
 * guarantees' plain names read off Goals.lean, and the page's own script. Writes docs/simulator/freshness/index.html.
 *
 *   node build.mjs           write the page
 *   node build.mjs --check   compare without writing; exit 1 listing what is stale
 *   node build.mjs --out <file>   write elsewhere (for the page gate's scratch copies)
 */
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadStories, GOALS } from './suite.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const arg = f => { const i = process.argv.indexOf(f); return i >= 0 ? process.argv[i + 1] : null; };
const OUT = arg('--out') || join(HERE, '..', '..', 'docs', 'simulator', 'freshness', 'index.html');
const CHECK = process.argv.includes('--check');
const sha256 = b => createHash('sha256').update(b).digest('hex');
const read = p => readFileSync(join(HERE, p), 'utf8');

const SLICES = ['model', 'session', 'words', 'theorems', 'suite'];
export function slicesOf(text) {
  const out = {};
  for (const id of SLICES) {
    const m = text.match(new RegExp(`/\\* @@CORE:${id}@@ \\*/\\n([\\s\\S]*?)/\\* @@CORE:${id}:END@@ \\*/`));
    if (!m) throw new Error(`core.mjs has no slice ${id}`);
    out[id] = m[1];
  }
  const ids = [...text.matchAll(/@@CORE:([a-z]+)@@/g)].map(m => m[1]);
  for (const id of ids) if (!SLICES.includes(id)) throw new Error(`core.mjs has a slice ${id} the build does not inline`);
  return out;
}
// the plain name of every guarantee: the bold sentence of its doc comment in Goals.lean; the inversions have none
export function titlesOf(goalsText) {
  const out = {};
  for (const m of goalsText.matchAll(/(?:\/--([\s\S]*?)-\/\s*)?theorem\s+(\w+)/g)) {
    const [, doc, name] = m;
    let title = null;
    const b = doc && doc.match(/\*\*([\s\S]+?)\*\*/);
    if (b) title = b[1].replace(/\s+/g, ' ').replace(/\.$/, '').replace(/`/g, '').trim();
    if (!title) {
      const base = name.replace(/_(ok_iff|refusals|never_refused)$/, '').replace(/([A-Z])/g, c => ' ' + c.toLowerCase()).replace(/_/g, ' ');
      title = /_ok_iff$/.test(name) ? `${base}: accepted exactly when its guards hold, with exactly its effect`
        : /_refusals$/.test(name) ? `${base}: each guard that fails is refused by its own name, in order`
        : `${base}: never refused`;
    }
    out[name] = title;
  }
  return out;
}

const core = read('core.mjs'), slices = slicesOf(core);
const scenarios = loadStories().map(({ file, ...s }) => s);
const corpusText = readFileSync(join(HERE, 'corpus.json'), 'utf8').trim();
const titles = titlesOf(readFileSync(GOALS, 'utf8'));
const app = ['app-1-base.js', 'app-2-play.js', 'app-3-moves.js', 'app-4-scene.js', 'app-5-panels.js', 'app-6-selftest.js'].map(f => read('page/' + f)).join('\n');
const block = (tag, body) => `/* @@${tag}@@ */\n${body}/* @@${tag}:END@@ */\n`;
const script = [
  ...SLICES.map(id => block('CORE:' + id, slices[id])),
  block('SCENARIOS', `const SCENARIOS = ${JSON.stringify(scenarios)};\n`),
  block('CORPUS', `const LEAN_CORPUS = ${corpusText};\nconst LEAN_CORPUS_SHA256 = '${sha256(corpusText + '\n')}';\n`),
  block('TITLES', `const THEOREM_TITLES = ${JSON.stringify(titles)};\n`),
  app].join('');
const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Checkpoint freshness · cardano-keri</title>
<style>
${read('page/page.css')}</style>
<style>
${read('page/extra.css')}</style>
</head>
<body>
${read('page/body.html')}<script>
${script}</script>
</body>
</html>
`;
const current = existsSync(OUT) ? readFileSync(OUT, 'utf8') : null;
if (CHECK) {
  if (current !== html) { console.error(`RED: ${OUT} is stale: rebuild with node simulator/freshness/build.mjs and commit it`); process.exit(1); }
  console.log(`GREEN: the page is the build of core.mjs (${SLICES.length} slices), ${scenarios.length} story files, the corpus (sha256 ${sha256(corpusText + '\n').slice(0, 12)}…) and the page sources; ${html.length} bytes`);
} else {
  mkdirSync(dirname(OUT), { recursive: true });
  writeFileSync(OUT, html);
  console.log(`page written: ${OUT} (${html.length} bytes), corpus sha256 ${sha256(corpusText + '\n').slice(0, 12)}…`);
}
