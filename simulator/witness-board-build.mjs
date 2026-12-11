#!/usr/bin/env node
/* Deterministic, dependency-free inlining of the board core, its properties, the stories,
 * the Lean corpus and the page script into the page template. Fresh Lean generation is a
 * separate trace gate. */
import { readFileSync, writeFileSync, readdirSync, mkdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { checkCorpus, checkScenario } from './witness-board-core.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const option = (flag, fallback) => { const i = process.argv.indexOf(flag); return i < 0 ? join(HERE, fallback) : process.argv[i + 1]; };
const HTML = option('--html', 'witness-board.html'), DOCS = option('--docs', '../docs/simulator/board/index.html');
const read = path => readFileSync(path, 'utf8');
const hash = value => createHash('sha256').update(value).digest('hex');
const sources = {};

function moduleBody(file, variable, dependencies, exports, override = null) {
  const raw = read(override || join(HERE, file));
  sources[file] = hash(raw);
  const body = raw.replace(/^import (.*?) from ['"]([^'"]+)['"];\n/gm, (_, names, specifier) => {
    const ref = dependencies[specifier];
    if (!ref) throw Error('unknown inline dependency ' + specifier);
    return names.startsWith('{') ? `const ${names} = ${ref};\n` : `const ${names} = ${ref};\n`;
  }).replace(/^export (?=(?:const|function|class)\b)/gm, '').replace(/^export \{[^}]+\};?\s*$/gm, '');
  if (/^import |^export /m.test(body)) throw Error('unsupported inline module syntax ' + file);
  return `/* @@MODULE:${variable}@@ sha256=${sources[file]} */\nconst ${variable} = (() => {\n${body}\nreturn { ${exports.join(', ')} };\n})();\n/* @@MODULE:${variable}:END@@ */\n`;
}

const modules = [
  ['witness-board-core.mjs', 'Core', {}, ['SCHEMA', 'VERSION', 'REFUSALS', 'REFUSAL_NAMES', 'canonical', 'equal', 'daysInMonth', 'parseDt', 'instantOfParsed', 'instantOf', 'instantText', 'renderAtOffset', 'witnessId', 'keyOfId', 'verifies', 'entryOf', 'recordRefusal', 'newerThan', 'stepFn', 'checkCell', 'checkDates', 'checkCorpus', 'checkScenario'], option('--core', 'witness-board-core.mjs')],
  ['witness-board-properties.mjs', 'Props', { './witness-board-core.mjs': 'Core' }, ['STEP_ROWS', 'STATIC_ROWS', 'THEOREM_NAMES', 'OBSERVED_WITNESSES', 'stepProperties', 'realOracle', 'staticProperties', 'allCells', 'storyCells'], option('--properties', 'witness-board-properties.mjs')],
];
let script = "'use strict';\n" + modules.map(args => moduleBody(...args)).join('\n');

const dir = option('--scenarios', 'witness-board-scenarios');
const scenarios = readdirSync(dir).filter(f => f.endsWith('.json')).sort().map(f => JSON.parse(read(join(dir, f))));
if (scenarios.length !== 10 || scenarios.some((sc, i) => sc.id !== i + 1)) throw Error('incomplete story roster');
for (const sc of scenarios) { const r = checkScenario(sc); if (!r.ok) throw Error(r.problems.join('; ')); }
const rawCorpus = read(option('--corpus', 'witness-board-corpus.json')).trim();
const corpus = JSON.parse(rawCorpus);
const report = checkCorpus(corpus);
if (!report.ok) throw Error(report.reasons.join('; '));
script += `const SCENARIOS = ${JSON.stringify(scenarios)};\nconst BOARD_LEAN_CORPUS = ${rawCorpus};\nconst BOARD_LEAN_CORPUS_SHA256 = '${hash(rawCorpus)}';\nconst BOARD_CORPUS = BOARD_LEAN_CORPUS;\n`;

const page = read(join(HERE, 'witness-board-page.mjs'));
sources['witness-board-page.mjs'] = hash(page);
script += '\n' + page;

const template = read(option('--template', 'witness-board-page-template.html'));
sources['witness-board-page-template.html'] = hash(template);
if (template.split('<!-- @@BOARD_SCRIPT@@ -->').length !== 2) throw Error('template marker missing or repeated');
const rendered = template.replace('<!-- @@BOARD_SCRIPT@@ -->', `<script>\n/* Source bindings: ${JSON.stringify(sources)} */\n${script.replace(/<\/script/gi, '<\\/script')}\n</script>`);
if (process.argv.includes('--check')) {
  for (const target of [HTML, DOCS]) if (!existsSync(target) || read(target) !== rendered) throw Error('stale generated page: ' + target);
  console.log(`PASS: ${Object.keys(sources).length} bound sources; ${scenarios.length} stories; ${report.cells} complete corpus cells; byte-identical published page.`);
} else {
  for (const target of [HTML, DOCS]) { mkdirSync(dirname(target), { recursive: true }); writeFileSync(target, rendered); }
  console.log(`Generated the witness board page: ${report.cells} corpus cells.`);
}
