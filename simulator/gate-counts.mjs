/*
 * gate-counts.mjs — a verdict counts for nothing when nothing ran.
 *
 * executedAll is the rule each simulator gate applies to its loops: what it
 * found must be more than zero, and it must have executed all of it. `each` is
 * a loop that applies it to itself.
 *
 * mutantRed is the self-test's control of that rule: a changed copy of a gate,
 * with its list emptied or its loop suppressed, is really run and must turn red
 * and say why. `loopControls` writes one such control for every `each` loop.
 */
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { spawn } from 'node:child_process';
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

/**
 * The items of a verdict's loop, counted as the loop takes them: `for (const x of each('name', list))`.
 * Finding nothing is a failure, and so is leaving the loop, by its end or by `break` or `return`, without having been handed all that was found. An error thrown in the body stays the error reported.
 * The name is the loop's own, one call site each. A filter belongs in the list, not in the body, so that what ran is what was judged.
 */
export function* each(what, items) {
  const found = [...items];
  if (!found.length) throw new Error(`${what}: nothing discovered`);
  let ran = 0;
  try { for (const item of found) { ran++; yield item; } }
  finally {
    const short = executedAll(what, found.length, ran);
    if (short.length) throw new Error(short.join('; '));
  }
}
// The same count for a check that reports its findings and goes on: a list may be empty under a wrong program, and the
// checks after it still have to run. The shortfall is one more entry of the check's own problems.
each.noting = function* (what, items, problems) {
  const found = [...items];
  let ran = 0;
  try { for (const item of found) { ran++; yield item; } }
  finally { problems.push(...executedAll(what, found.length, ran)); }
};
// the control's form of a loop: the same loop handed nothing
each.noting.none = (what, _items, problems) => each.noting(what, [], problems);
each.none = what => each(what, []);

/** One control for every `each` loop of `file`, run through `script` (the gate that imports the file, or the file itself).
 * A loop that only one mode of the script reaches names that mode's arguments in `modes`. */
export function loopControls(file, { script = file, args = [], modes = {} } = {}) {
  const names = [...readFileSync(join(HERE, file), 'utf8').matchAll(/\beach(?:\.noting)?\('([^'\n]+)',/g)].map(match => match[1]);
  const problems = executedAll(`${file}: loops that count themselves`, names.length, new Set(names).size);
  problems.push(...Object.keys(modes).filter(name => !names.includes(name)).map(name => `${file}: a mode for «${name}», which is no loop of the file`));
  if (problems.length) throw new Error(problems.join('; '));
  return names.map(name => {
    const form = readFileSync(join(HERE, file), 'utf8').includes(`each.noting('${name}',`) ? 'each.noting' : 'each';
    const edits = [[`${form}('${name}',`, `${form}.none('${name}',`]];
    return { name: `${file}: loop «${name}» handed nothing`, script, args: modes[name] ?? args, reason: new RegExp(`${name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}: nothing discovered`),
      ...(file === script ? { edits } : { modules: { [file]: edits } }) };
  });
}

// a copy outside this folder must still read its neighbours and the same repository
function relocated(file, source, replaced) {
  const original = JSON.stringify(pathToFileURL(join(HERE, file)).href);
  const resolve = name => replaced[name] || pathToFileURL(join(HERE, name)).href;
  return Object.entries(replaced).reduce((text, [name, href]) => text.replaceAll(`join(HERE, '${name}')`, JSON.stringify(fileURLToPath(href))), source)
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
 * The copy's temporary folders are inside the control's own, which is removed when the control was red for its reason and kept otherwise.
 */
export async function mutantRed({ name, script, edits = [], modules = {}, args = [], reason }) {
  const dir = mkdtempSync(join(tmpdir(), 'gate-control-'));
  const replaced = {};
  for (const [module, moduleEdits] of Object.entries(modules)) {
    const path = join(dir, module);
    writeFileSync(path, relocated(module, changed(module, moduleEdits), {}));
    replaced[module] = pathToFileURL(path).href;
  }
  const path = join(dir, basename(script));
  writeFileSync(path, relocated(basename(script), changed(basename(script), edits), replaced));
  const { status, output } = await new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [path, ...args], { env: { ...process.env, TMPDIR: dir } });
    let text = '';
    child.stdout.on('data', chunk => { text += chunk; });
    child.stderr.on('data', chunk => { text += chunk; });
    child.on('error', reject);
    child.on('close', code => resolve({ status: code, output: text }));
  });
  writeFileSync(join(dir, 'output.log'), output);
  if (status === 0) throw new Error(`control «${name}» ACCEPTED: the changed gate exits 0 (${dir}/output.log)`);
  const hit = output.split('\n').find(line => reason.test(line));
  if (!hit) throw new Error(`control «${name}» failed for the wrong reason (exit ${status}, ${dir}/output.log)`);
  rmSync(dir, { recursive: true, force: true });
  console.log(`count control «${name}»: RED as expected — ${hit.trim().slice(0, 160)}`);
}

/**
 * Run every control, report each, and fail if any was accepted or if fewer ran than were listed.
 * The result is the names of the controls that ran.
 * `jobs` controls run side by side: more than one only once the gate has built what its copies read.
 */
export async function countControls(controls, { jobs = 1 } = {}) {
  let next = 0;
  const ran = [], failures = [];
  const worker = async () => {
    while (next < controls.length) {
      const control = controls[next++];
      try { await mutantRed(control); } catch (error) { failures.push(error.message); }
      ran.push(control.name);
    }
  };
  await Promise.all(Array.from({ length: jobs }, worker));
  failures.push(...executedAll('count controls', controls.length, ran.length));
  if (failures.length) throw new Error(failures.join('\n'));
  return ran;
}
