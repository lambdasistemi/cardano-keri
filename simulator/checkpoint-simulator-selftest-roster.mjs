/* The roster of the checkpoint scenario gate's self-test, and how parts share it. */
import { readFileSync } from 'node:fs';

/** Names by section of checkpoint-simulator-selftest-roster.txt. */
export function roster() {
  const sections = { suite: [], negative: [], count: [] }, all = [];
  let section = null;
  for (const line of readFileSync(new URL('./checkpoint-simulator-selftest-roster.txt', import.meta.url), 'utf8').split('\n')) {
    const head = line.match(/^# (suite|negative|count) controls$/);
    if (head) { section = head[1]; continue; }
    if (!line || line.startsWith('#')) continue;
    sections[section].push(line);
    all.push(line);
  }
  return { ...sections, all };
}

/** The share of part k of n: every n-th name of the roster. `1/1` is the whole. */
export function share(names, part) {
  const [k, n] = part.split('/').map(Number);
  if (!(n >= 1 && k >= 1 && k <= n)) throw new Error('not a part: ' + part);
  return new Set(names.filter((_, i) => i % n === k - 1));
}

/** How a list of names differs from the roster's: missing, unknown, repeated. */
export function listProblems(what, expected, got) {
  const problems = [];
  for (const name of expected) if (!got.includes(name)) problems.push(`${what}: missing «${name}»`);
  for (const name of got) if (!expected.includes(name)) problems.push(`${what}: «${name}» is not in the roster`);
  if (new Set(got).size !== got.length) problems.push(`${what}: a name appears twice`);
  return problems;
}

/** What the parts' receipts together say against the roster. */
export function wholeProblems(names, receipts, parts) {
  const problems = listProblems('the parts together', names, receipts.flatMap(r => r.ran));
  if (receipts.length !== parts) problems.unshift(`${receipts.length} of ${parts} parts reported`);
  return problems;
}
