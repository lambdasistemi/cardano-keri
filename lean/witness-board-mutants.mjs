#!/usr/bin/env node
import { readFileSync, writeFileSync, copyFileSync, mkdtempSync } from 'node:fs';
import { execFileSync, spawnSync } from 'node:child_process';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';

const LEAN = dirname(fileURLToPath(import.meta.url));
const MODEL = join(LEAN, 'CardanoKeri/WitnessBoard.lean');
const GOALS = join(LEAN, 'CardanoKeri/WitnessBoardGoals.lean');
const LAKE = process.env.LAKE_BIN || 'lake';
const run = (args, cwd = LEAN) => spawnSync(LAKE, args, { cwd, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });

const MUTANTS = [
  ['WB-01', 'enter does not refuse a key already on the board', 'if (b.get k).isSome then .error .alreadyOnBoard', 'if false then .error .alreadyOnBoard'],
  ['WB-02', 'update of an absent key is accepted as an entry', '| none => .error .notOnBoard', '| none => .ok ((k, r) :: b)'],
  ['WB-03', 'signature guard removed from the record check', 'if ev.verifies k r = false then some .badSignature', 'if false then some .badSignature'],
  ['WB-04', 'identifier guard removed from the record check', 'else if r.eid ≠ witnessId k then some .otherWitness', 'else if false then some .otherWitness'],
  ['WB-05', 'date guard removed from the record check', 'else if (parseDt r.dt).isNone then some .malformedDate', 'else if false then some .malformedDate'],
  ['WB-06', 'an update with the same instant is accepted', '| some c, some n => decide (c < n)', '| some c, some n => decide (c ≤ n)'],
  ['WB-07', 'an update is accepted when its text sorts later', '| some c, some n => decide (c < n)', '| some _, some _ => decide (cur.dt < next.dt)'],
  ['WB-08', 'the offset is not applied to the instant', ': Int) - d.offsetMicros', ': Int) - 0'],
  ['WB-09', 'an entry with no parse is replaced', '| _, _ => false', '| _, _ => true'],
  ['WB-10', 'an update replaces every entry', 'if e.1 == k then (k, r) else e', 'if true then (k, r) else e'],
  ['WB-11', 'an enter files the record under its identifier', '| none => .ok ((k, r) :: b)', '| none => .ok ((r.eid, r) :: b)'],
  ['WB-12', 'a stale update is refused with another name', 'else .error .notNewer', 'else .error .malformedDate'],
  ['WB-13', 'month lower bound 0', '1 ≤ mo ∧', '0 ≤ mo ∧'],
  ['WB-14', 'month upper bound 13', 'mo ≤ 12', 'mo ≤ 13'],
  ['WB-15', 'day lower bound 0', '1 ≤ d ∧', '0 ≤ d ∧'],
  ['WB-16', 'day upper bound 31 for every month', 'd ≤ daysInMonth y mo', 'd ≤ 31'],
  ['WB-17', 'hour upper bound 24', '∧ h ≤ 23', '∧ h ≤ 24'],
  ['WB-18', 'minute upper bound 60', 'mi ≤ 59', 'mi ≤ 60'],
  ['WB-19', 'second upper bound 60', '∧ s ≤ 59', '∧ s ≤ 60'],
  ['WB-20', 'offset hour upper bound 24', '∧ oh ≤ 23', '∧ oh ≤ 24'],
  ['WB-21', 'offset minute upper bound 60', 'om ≤ 59', 'om ≤ 60'],
  ['WB-22', 'the century rule of the leap year dropped', '(y % 100 != 0 || y % 400 == 0)', 'true'],
  ['WB-23', 'the 400-year rule of the leap year dropped', '(y % 100 != 0 || y % 400 == 0)', '(y % 100 != 0)'],
  ['WB-24', 'the sign - is read as +', "else if sg = '-' then some true", "else if sg = '-' then some false"],
  ['WB-25', 'any character in the place of T', "'-', d1, d2, 'T', h1", "'-', d1, d2, _, h1"],
  ['WB-26', 'any character in the place of the offset sign', "else if sg = '-' then some true else none", "else if sg = '-' then some true else some false"],
  ['WB-27', 'any character in the place of the offset colon', "o1, o2, ':', p1, p2]", 'o1, o2, _, p1, p2]'],
  ['WB-28', 'March starts one day late in a common year', '| 3 => if leap then 60 else 59', '| 3 => if leap then 60 else 60'],
  ['WB-29', 'the century count of the year formula is off by one', '(y + 99) / 100', '(y + 100) / 100'],
  ['WB-30', 'the offset sign of the instant is inverted', '(if d.negative then -1 else 1)', '(if d.negative then 1 else -1)'],
  ['WB-31', 'the instant ignores the fraction', ' + d.micro : Nat)', ' + 0 : Nat)'],
  ['WB-32', 'the instant ignores the second', '((d.hour * 60 + d.minute) * 60 + d.second) * 1000000', '((d.hour * 60 + d.minute) * 60) * 1000000'],
];

function theoremAt(goalsText, line) {
  const lines = goalsText.split('\n');
  let name = null;
  for (let i = 0; i < Math.min(line, lines.length); i++) {
    const m = lines[i].match(/^(?:theorem|def) (\w+)/);
    if (m) name = m[1];
  }
  return name;
}

function errorsOf(text, file) {
  const out = [];
  for (const m of text.matchAll(/(?:error: )?(CardanoKeri\/\w+\.lean):(\d+):\d+:(?: error)?[^\n]*/g)) if (/error/.test(m[0])) out.push({ file: m[1], line: +m[2], message: m[0] });
  return out;
}

function variantGoals(goals) {
  let g = goals.replace('import CardanoKeri.WitnessBoardCalendar', 'import CardanoKeri.WitnessBoard');
  for (const name of ['text_order_is_instant_order_at_utc', 'parsed_date_is_in_range']) {
    const re = new RegExp('(theorem ' + name + '[\\s\\S]*?:= by\\n)[\\s\\S]*?(\\n\\n)', 'm');
    if (!re.test(g)) throw new Error('variant: theorem not found ' + name);
    g = g.replace(re, '$1  sorry$2');
  }
  return g;
}

function evaluate() {
  const model = run(['build', 'CardanoKeri.WitnessBoard']);
  if (model.status !== 0) return { setup: (model.stdout + model.stderr).slice(-2000) };
  const calendar = run(['build', 'CardanoKeri.WitnessBoardCalendar']);
  const calText = calendar.stdout + calendar.stderr;
  const goalsText = readFileSync(GOALS, 'utf8');
  const variantPath = join(LEAN, 'CardanoKeri/WitnessBoardGoalsVariant.lean');
  writeFileSync(variantPath, variantGoals(goalsText));
  const variant = run(['env', 'lean', 'CardanoKeri/WitnessBoardGoalsVariant.lean']);
  const varText = variant.stdout + variant.stderr;
  const failing = new Set();
  const calendarSource = readFileSync(join(LEAN, 'CardanoKeri/WitnessBoardCalendar.lean'), 'utf8');
  for (const e of errorsOf(calText)) failing.add('calendar:' + theoremAt(calendarSource, e.line));
  const variantSource = readFileSync(variantPath, 'utf8');
  for (const e of errorsOf(varText)) failing.add(theoremAt(variantSource, e.line));
  return { failing: [...failing].sort(), calendarExit: calendar.status, goalsExit: variant.status };
}

const original = readFileSync(MODEL, 'utf8');
const only = process.argv.slice(2).filter(a => !a.startsWith('--'));
const results = [];
try {
  const control = evaluate();
  console.log('CONTROL', JSON.stringify(control));
  if (control.setup || control.failing.length) throw new Error('control is not clean');
  for (const [id, what, needle, replacement] of MUTANTS) {
    if (only.length && !only.includes(id)) continue;
    const count = original.split(needle).length - 1;
    if (count !== 1) { results.push({ id, what, verdict: 'NEEDLE-' + count }); console.log(id, 'NEEDLE-' + count); continue; }
    writeFileSync(MODEL, original.replace(needle, replacement));
    const r = evaluate();
    const verdict = r.setup ? 'SETUP-FAILURE' : (r.failing.length ? 'KILLED' : 'SURVIVED');
    results.push({ id, what, needleCount: count, verdict, failing: r.failing ?? [], setup: r.setup });
    console.log(id, verdict, JSON.stringify(r.failing ?? r.setup));
  }
} finally {
  writeFileSync(MODEL, original);
  try { execFileSync('rm', ['-f', join(LEAN, 'CardanoKeri/WitnessBoardGoalsVariant.lean')]); } catch {}
  run(['build', 'CardanoKeri.WitnessBoardGoals']);
}
console.log('RESULT ' + JSON.stringify(results));
