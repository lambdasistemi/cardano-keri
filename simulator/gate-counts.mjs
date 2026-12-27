/*
 * gate-counts.mjs — a verdict counts for nothing when nothing ran.
 *
 * executedAll is the rule each simulator gate applies to its loops: what it
 * found must be more than zero, and it must have executed all of it.
 *
 * mutantRed is the self-test's control of that rule: a changed copy of a gate,
 * with its list emptied or its loop suppressed, is really run and must turn red
 * and say why.
 */
import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { dirname, join, basename } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';

const HERE = dirname(fileURLToPath(import.meta.url));

/** The problems of one loop: [] when `executed` is all of a non-empty `discovered`. */
export function executedAll(what, discovered, executed) {
  if (!(discovered > 0)) return [`${what}: nothing discovered`];
  if (executed !== discovered) return [`${what}: discovered ${discovered}, executed ${executed}`];
  return [];
}

// a copy outside this folder must still read its neighbours and the same repository
function relocated(file, source, replaced) {
  const original = JSON.stringify(pathToFileURL(join(HERE, file)).href);
  const resolve = name => replaced[name] || pathToFileURL(join(HERE, name)).href;
  return source
    // the import statements of the file only: a gate may write an import line into a scratch file of its own, which must stay as written
    .replace(/^(import\s+(?:[^'";]*?\bfrom\s+)?)(['"])\.\/([^'"]+)\2/gm, (_, head, quote, name) => head + quote + resolve(name) + quote)
    .replaceAll('dirname(fileURLToPath(import.meta.url))', JSON.stringify(HERE))
    .replace(/,\s*import\.meta\.url\s*\)/g, () => `, ${original})`);
}

function changed(file, edits) {
  let source = readFileSync(join(HERE, file), 'utf8');
  for (const [needle, replacement] of edits) {
    const hits = source.split(needle).length - 1;
    if (hits !== 1) throw new Error(`control setup: ${file} holds ${hits} copies of ${JSON.stringify(needle)}, expected 1`);
    source = source.replace(needle, () => replacement);
  }
  return source;
}

/**
 * Run a changed copy of `script` and require it to fail for `reason`.
 * `edits` change the script; `modules` maps a sibling it imports to edits of that sibling.
 */
export function mutantRed({ name, script, edits = [], modules = {}, args = [], reason }) {
  const dir = mkdtempSync(join(tmpdir(), 'gate-control-'));
  const replaced = {};
  for (const [module, moduleEdits] of Object.entries(modules)) {
    const path = join(dir, module);
    writeFileSync(path, relocated(module, changed(module, moduleEdits), {}));
    replaced[module] = pathToFileURL(path).href;
  }
  const path = join(dir, basename(script));
  writeFileSync(path, relocated(basename(script), changed(basename(script), edits), replaced));
  const run = spawnSync(process.execPath, [path, ...args], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (run.error) throw run.error;
  const output = run.stdout + run.stderr;
  writeFileSync(join(dir, 'output.log'), output);
  if (run.status === 0) throw new Error(`control «${name}» ACCEPTED: the changed gate exits 0 (${dir}/output.log)`);
  const hit = output.split('\n').find(line => reason.test(line));
  if (!hit) throw new Error(`control «${name}» failed for the wrong reason (exit ${run.status}, ${dir}/output.log)`);
  console.log(`count control «${name}»: RED as expected — ${hit.trim().slice(0, 160)}`);
}

/** Run every control, report each, and fail if any was accepted or if fewer ran than were listed. */
export function countControls(controls) {
  let ran = 0;
  const failures = [];
  for (const control of controls) {
    ran++;
    try { mutantRed(control); } catch (error) { failures.push(error.message); }
  }
  failures.push(...executedAll('count controls', controls.length, ran));
  if (failures.length) throw new Error(failures.join('\n'));
  return ran;
}
