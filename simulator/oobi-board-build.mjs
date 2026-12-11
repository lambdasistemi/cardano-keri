#!/usr/bin/env node
import { readFileSync, writeFileSync, readdirSync, mkdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { checkCorpus, checkScenario } from './oobi-board-core.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const option = (flag, fallback) => { const i = process.argv.indexOf(flag); return i < 0 ? join(HERE, fallback) : process.argv[i + 1]; };
const HTML = option('--html', 'oobi-board.html'), DOCS = option('--docs', '../docs/simulator/oobi-board/index.html');
const read = path => readFileSync(path, 'utf8');
const hash = value => createHash('sha256').update(value).digest('hex');
const sources = {};

function exportsOf(raw) { return [...raw.matchAll(/^export (?:const|function|class) (\w+)/gm)].map(m => m[1]); }
function moduleBody(file, variable, dependencies, override = null) {
  const raw = read(override || join(HERE, file));
  sources[file] = hash(raw);
  const exported = exportsOf(raw);
  const body = raw.replace(/^import (.*?) from ['"]([^'"]+)['"];\n/gms, (_, names, specifier) => {
    const ref = dependencies[specifier];
    if (!ref) throw Error('unknown inline dependency ' + specifier);
    return `const ${names.replace(/\s+/g, ' ')} = ${ref};\n`;
  }).replace(/^export (?=(?:const|function|class)\b)/gm, '').replace(/^export \{[^}]+\};?\s*$/gm, '');
  if (/^import |^export /m.test(body)) throw Error('unsupported inline module syntax ' + file);
  const alsoExported = [...raw.matchAll(/^export \{([^}]+)\};?\s*$/gm)].flatMap(m => m[1].split(',').map(x => x.trim()));
  const all = [...new Set([...exported, ...alsoExported])];
  const inherited = alsoExported.filter(x => !exported.includes(x));
  return `/* @@MODULE:${variable}@@ sha256=${sources[file]} */\nconst ${variable} = (() => {\n${body}\nreturn { ${all.join(', ')} };\n})();\n/* @@MODULE:${variable}:END@@ */\n` + (inherited.length ? '' : '');
}

const modules = [
  ['oobi-board-core.mjs', 'Core', {}, option('--core', 'oobi-board-core.mjs')],
  ['oobi-board-properties.mjs', 'Props', { './oobi-board-core.mjs': 'Core' }, option('--properties', 'oobi-board-properties.mjs')],
];
let script = "'use strict';\n" + modules.map(([file, variable, deps, path]) => moduleBody(file, variable, deps, path)).join('\n');

const dir = option('--scenarios', 'oobi-board-scenarios');
const scenarios = readdirSync(dir).filter(f => f.endsWith('.json')).sort().map(f => JSON.parse(read(join(dir, f))));
if (scenarios.length !== 15 || scenarios.some((sc, i) => sc.id !== i + 1)) throw Error('incomplete story roster');
for (const sc of scenarios) { const r = checkScenario(sc); if (!r.ok) throw Error(r.problems.join('; ')); }
const rawCorpus = read(option('--corpus', 'oobi-board-corpus.json')).trim();
const corpus = JSON.parse(rawCorpus);
const report = checkCorpus(corpus);
if (!report.ok) throw Error(report.reasons.join('; '));
script += `const SCENARIOS = ${JSON.stringify(scenarios)};\nconst BOARD_LEAN_CORPUS = ${rawCorpus};\nconst BOARD_LEAN_CORPUS_SHA256 = '${hash(rawCorpus)}';\n`;

const page = read(join(HERE, 'oobi-board-page.mjs'));
sources['oobi-board-page.mjs'] = hash(page);
script += '\n' + page;

const template = read(option('--template', 'oobi-board-page-template.html'));
sources['oobi-board-page-template.html'] = hash(template);
if (template.split('<!-- @@BOARD_SCRIPT@@ -->').length !== 2) throw Error('template marker missing or repeated');
const rendered = template.replace('<!-- @@BOARD_SCRIPT@@ -->', () => `<script>\n/* Source bindings: ${JSON.stringify(sources)} */\n${script.replace(/<\/script/gi, '<\\/script')}\n</script>`);
if (process.argv.includes('--check')) {
  for (const target of [HTML, DOCS]) if (!existsSync(target) || read(target) !== rendered) throw Error('stale generated page: ' + target);
  console.log(`PASS: ${Object.keys(sources).length} bound sources; ${scenarios.length} stories; ${report.cells} complete corpus cells; byte-identical published page.`);
} else {
  for (const target of [HTML, DOCS]) { mkdirSync(dirname(target), { recursive: true }); writeFileSync(target, rendered); }
  console.log(`Generated the OOBI board page: ${report.cells} corpus cells.`);
}
