#!/usr/bin/env node
// Mutation controls for the listed clauses of the conviction predicate (draft
// #582, Lean `rotationValid` and `CheckpointConviction.accepts`), over the flat
// decoded domain the rival tests exercise, nested groups included. The list is not an exhaustive
// decomposition of the predicate: a clause with no entry is not claimed.
//
//   nix shell github:NixOS/nixpkgs/<pin>#aiken github:NixOS/nixpkgs/<pin>#nodejs \
//     github:NixOS/nixpkgs/<pin>#util-linux --command node scripts/check-rival-mutants.mjs [predicate|evidence]
//
// `predicate` (the default) edits checkpoint/rival.ak, the flat decoded
// predicate; `evidence` edits checkpoint/rival_evidence.ak, the signed-byte
// opening over real keripy events. Both run every rival test.
// `--sets` prints the names of the sets, one a line.
//
// Each mutant is a copy of `onchain/` with exactly one listed edit applied to
// `checkpoint/rival.ak` (a clause removed or weakened), and the rival tests are
// run over it. A mutant is KILLED when the copy still compiles and a test fails; it
// SURVIVES when every test passes; a copy that does not compile proves nothing
// and is an error. The harness is controlled: the unmutated copy must pass, an
// edit that changes no behaviour must survive, and every edit must change one
// place (its text must occur exactly once).
//
// Excluded as equivalent, with the reason: `toad <= |witnesses|` (the receipted
// witnesses are a subset of the witnesses, so the receipted bound implies it).
// The count rule (at least one, at most the key count, that many signers) and the partition of the keys by the
// clauses and the positive denominators of a weighted rule's clauses are checked by `threshold.evaluate`, shared and exercised through the
// `satisfied` rows, not by a line of rival.ak; before the rule was group-aware rival.ak
// repeated both, and the two mutants of those repeats are no longer listed. Lean's
// `Weight.wellFormed` is likewise not a separate line here: an empty group, a group
// member or an outer weight with a zero denominator already fails the member total or the
// clause total (see `clause_admitted`).
// Equivalent since the corrected rule (#595, #596, #598) and no longer listed: the
// nonempty checks of the previous commitments and of the rival keys (a count of
// zero is never satisfied and a weighted rule must partition the keys), and the
// repeated-addition guard of the witness derivation (an addition of a present
// witness is refused before the derivation).
// Also equivalent since #595: the positive-denominator check of the declared next
// rule (a zero denominator makes the clause total's denominator zero, so the rule
// does not fit its next keys; the model keeps both checks, the flat domain needs one).
//
// The compiler prints no diagnostics without a terminal, so the harness needs
// `script` (util-linux) to name the failed tests, and stops without it rather
// than degrade. Every run must also select exactly the tests written in
// the rival modules of the checkpoint directory (every file whose name starts with `rival`); a different count is an
// error. RIVAL_MUTANT_COMPILE_ONLY=1 only checks that every edit applies once and compiles (no verdict).
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { availableParallelism, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const onchain = join(root, 'onchain');
const SET = process.argv[2] ?? 'predicate';
const RIVAL = SET === 'evidence' ? 'lib/cardano_keri/checkpoint/rival_evidence.ak' : 'lib/cardano_keri/checkpoint/rival.ak';

const drop = (line) => ({ from: `${line}\n`, to: '' });
const predicateMutants = [
  { name: 'rotation-kind', clause: 'kind = rotation', ...drop('    rival.is_rotation,') },
  { name: 'structure-verified', clause: 'structureVerified', ...drop('    rival.structure_ok,') },
  { name: 'previous-weights-natural', clause: 'Fraction fields are Nat (representation boundary): the previous next rule', ...drop('    numerators_are_natural(previous.next_threshold),') },
  { name: 'rival-weights-natural', clause: 'Fraction fields are Nat: the rival signing rule', ...drop('    numerators_are_natural(rival.threshold),') },
  { name: 'rival-next-weights-natural', clause: 'Fraction fields are Nat: the declared next rule', ...drop('    numerators_are_natural(rival.next_threshold),') },
  { name: 'numerators-natural', clause: 'Fraction numerators are Nat, a group outer weight and a member alike', from: 'fn(f) { f.num >= 0 }', to: 'fn(_) { True }' },
  { name: 'previous-weights-at-most-one', clause: 'prior.nextThreshold.weightsAtMostOne', ...drop('    weights_at_most_one(previous.next_threshold),') },
  { name: 'rival-weights-at-most-one', clause: 'event.threshold.weightsAtMostOne', ...drop('    weights_at_most_one(rival.threshold),') },
  { name: 'rival-next-weights-at-most-one', clause: 'event.nextThreshold.weightsAtMostOne', ...drop('    weights_at_most_one(rival.next_threshold),') },
  { name: 'same-identifier', clause: 'event.aid = prior.aid', ...drop('    rival.aid == previous.aid,') },
  { name: 'later-sequence', clause: 'prior.sn < event.sn', from: 'previous.sn < rival.sn', to: 'previous.sn <= rival.sn' },
  { name: 'receipts-checked', clause: 'receiptsValid', ...drop('    receipts_valid(previous, rival),') },
  { name: 'signing-checked', clause: 'signingValid', ...drop('    signing_valid(previous, rival),') },
  { name: 'receipt-threshold-met', clause: 'witnessThreshold <= receipted', ...drop('    rival.toad <= list.length(receipted),') },
  { name: 'receipt-threshold-natural', clause: 'witnessThreshold : Nat', ...drop('    rival.toad >= 0,') },
  { name: 'previous-witnesses-distinct', clause: 'distinct prior.witnesses', ...drop('    distinct(previous.witnesses),') },
  { name: 'cuts-distinct', clause: 'distinct event.cuts', ...drop('    distinct(rival.cuts),') },
  { name: 'adds-distinct', clause: 'distinct event.adds', ...drop('    distinct(rival.adds),') },
  { name: 'previous-commitments-distinct', clause: 'distinct prior.nextKeys', ...drop('    distinct(previous.next_keys),') },
  { name: 'rival-keys-distinct', clause: 'distinct event.keys', ...drop('    distinct(rival.keys),') },
  { name: 'cuts-removed', clause: 'derivedWitnesses cuts', from: 'fn(w) { !list.has(rival.cuts, w) }', to: 'fn(_) { True }' },
  { name: 'adds-appended', clause: 'derivedWitnesses adds', from: 'list.concat(witnesses, [add])', to: 'witnesses' },
  { name: 'receipts-from-derived-witnesses', clause: 'witnesses.filter receipts', from: 'list.filter(witnesses, fn(w) { list.has(rival.receipts, w) })', to: 'list.filter(previous.witnesses, fn(w) { list.has(rival.receipts, w) })' },
  { name: 'previous-quorum-from-signers-not-revealed-keys', clause: 'signers.filter exposed.contains', from: 'list.filter(rival.keys, fn(key) { list.has(rival.signers, key) }),\n        next_key_digest,', to: 'rival.keys,\n        next_key_digest,' },
  { name: 'previous-threshold-met', clause: 'prior.nextThreshold.satisfied', from: '      satisfied(\n        previous.next_threshold,', to: '      satisfied(\n        Unweighted(0),' },
  { name: 'own-threshold-met', clause: 'event.threshold.satisfied', from: '    satisfied(\n      rival.threshold,', to: '    satisfied(\n      Unweighted(0),' },
  { name: 'next-rule-fits-checked', clause: 'fitsNextKeys (#595)', ...drop('    fits_next_keys(rival.next_threshold, rival.next_key_count),') },
  { name: 'next-count-fits-keys', clause: 'fitsNextKeys count width (#595)', from: 'Unweighted(m) -> m >= 0 && m <= key_count', to: 'Unweighted(m) -> m >= 0' },
  { name: 'next-weighted-width-fits-keys', clause: 'fitsNextKeys weighted width (#595)', from: 'Weighted(clauses) -> width(clauses) <= key_count && admitted(threshold)', to: 'Weighted(clauses) -> admitted(threshold)' },
  { name: 'next-weighted-rule-admitted', clause: 'fitsNextKeys: every group earnable, clause totals (#595)', from: 'Weighted(clauses) -> width(clauses) <= key_count && admitted(threshold)', to: 'Weighted(clauses) -> width(clauses) <= key_count' },
  { name: 'next-width-counts-group-members', clause: 'fitsNextKeys: width counts the members of a group', from: 'fn(weight, sum) { sum + weight_width(weight) }', to: 'fn(_, sum) { sum + 1 }' },
  { name: 'cuts-are-members', clause: 'cuts are prior witnesses (#598)', ...drop('    list.all(rival.cuts, fn(w) { list.has(previous.witnesses, w) }),') },
  { name: 'adds-are-new', clause: 'adds are not prior witnesses (#598)', ...drop('    list.all(rival.adds, fn(w) { !list.has(previous.witnesses, w) }),') },
  { name: 'nonempty-set-needs-threshold', clause: 'nonempty resulting set has positive receipt threshold (#598)', ...drop('    list.is_empty(witnesses) || rival.toad > 0,') },
  { name: 'weight-ceiling', clause: 'weightsAtMostOne', from: 'fn(weight) { list.all(fractions(weight), fn(f) { f.num <= f.den }) }', to: 'fn(_) { True }' },
  { name: 'member-weight-ceiling', clause: 'weightsAtMostOne of the members of a group', from: 'fn(weight) { list.all(fractions(weight), fn(f) { f.num <= f.den }) }', to: 'fn(weight) { list.all([outer_of(weight)], fn(f) { f.num <= f.den }) }' },
  { name: 'outer-weight-ceiling-and-denominator', clause: 'weightsAtMostOne and positiveDenominators of the outer weight of a group', from: 'Group { outer, members } -> [outer, ..members]', to: 'Group { members, .. } -> members' },
  { name: 'member-denominators-positive', clause: 'positiveDenominators of the members of a group', from: 'fn(weight) { list.all(fractions(weight), fn(f) { f.den > 0 }) }', to: 'fn(weight) { list.all([outer_of(weight)], fn(f) { f.den > 0 }) }' },
  { name: 'denominators-positive', clause: 'positiveDenominators', from: 'fn(weight) { list.all(fractions(weight), fn(f) { f.den > 0 }) }', to: 'fn(_) { True }' },
  { name: 'group-width-counts-members', clause: 'Weight.width of a group is its member count', from: 'Group { members, .. } -> list.length(members)', to: 'Group { .. } -> 1' },
  { name: 'group-must-be-earnable', clause: 'Weight.earnable', from: 'Group { members, .. } -> sum_at_least_one(members)', to: 'Group { .. } -> True' },
  { name: 'outer-weights-total-one', clause: 'clauseAdmitted: the outer weights total at least one', from: 'list.all(clause, earnable) && sum_at_least_one(list.map(clause, outer_of))', to: 'list.all(clause, earnable)' },
  { name: 'groups-counted-by-outer-weight', clause: 'Weight.outer', from: 'Group { outer, .. } -> outer', to: 'Group { members, .. } -> Fraction { num: list.length(members), den: 1 }' },
  { name: 'admission-needs-a-clause', clause: 'clausesAdmitted: a clause exists', from: '!list.is_empty(clauses) && list.all(clauses, clause_admitted)', to: 'list.all(clauses, clause_admitted)' },
  { name: 'satisfied-is-admitted', clause: 'clausesSatisfied = clausesAdmitted && clausesAuthorized', from: 'admitted(threshold) && evaluate(threshold, key_count, signed)', to: 'evaluate(threshold, key_count, signed)' },
  { name: 'satisfied-is-authorized', clause: 'clausesAuthorized', from: 'admitted(threshold) && evaluate(threshold, key_count, signed)', to: 'admitted(threshold)' },
  { name: 'never-rotated-refused', clause: 'previous = none', from: '    None -> False', to: '    None -> True' },
  { name: 'rotated-epoch', clause: 'epoch != 0', ...drop('        tip.epoch != 0,') },
  { name: 'tip-identifier', clause: 'tip.aid = rival.aid', ...drop('        tip.aid == rival.aid,') },
  { name: 'tip-position', clause: 'tip.sn = rival.sn', ...drop('        tip.sn == rival.sn,') },
  { name: 'digest-differs', clause: 'writer eventDigest != rival eventDigest', ...drop('        tip.writer_digest != rival.event_digest,') },
  { name: 'rival-valid-against-previous', clause: 'rotationValid previous rival', from: '        rotation_valid(previous, rival),\n      }', to: '        True,\n      }' },
];

const evidenceMutants = [
  { name: 'hash-limit', clause: 'bytes over 1024 are not hashed', from: 'size > hash_limit || ', to: '' },
  { name: 'prior-qualified', clause: 'p is a qualified digest', from: 'aid_digest(claim.prior) != None,', to: 'True,' },
  { name: 'structure-prefix', clause: 'every claimed value sits in its canonical top-level field', from: 'bytearray.take(dress(event_bytes, d_off), prefix) == expected,', to: 'True,' },
  { name: 'anchors-open', clause: 'the anchors are a list', from: 'bytearray.at(event_bytes, prefix) == 91,', to: 'True,' },
  { name: 'anchors-close', clause: 'the anchors close the event', from: 'bytearray.drop(event_bytes, size - 2) == "]}",', to: 'True,' },
  { name: 'structure-checked-at-the-opener', clause: 'the structure is established where the digest is opened', from: 'if canonical_structure(claim, event_bytes) {', to: 'if True {' },
  { name: 'said-dressing', clause: 'the d value is dressed before hashing', from: '|> bytearray.concat(dummy_span)', to: '|> bytearray.concat("")' },
  { name: 'declared-digest-refused', clause: 'the carried d is the recomputed digest', from: 'if slice_matches(event_bytes, d_off, qb64_aid(digest)) {', to: 'if True {' },
  { name: 'signatures-verified', clause: 'controller signatures verified over the bytes', from: 'verified_indices(claim.cur_keys, event_bytes, ctrl_sigs)', to: 'list.range(0, list.length(claim.cur_keys) - 1)' },
  { name: 'receipts-verified', clause: 'witness receipts verified over the bytes', from: 'verified_indices(witnesses, event_bytes, wit_receipts)', to: 'list.range(0, list.length(witnesses) - 1)' },
  { name: 'receipts-against-derived-witnesses', clause: 'receipts index the derived witness set', from: 'let witnesses = derived_witnesses(previous, skeleton)', to: 'let witnesses = previous.witnesses' },
  { name: 'own-digest-carried', clause: 'the rival carries its own digest', from: 'event_digest: digest,', to: 'event_digest: claim.aid,' },
];
const sets = { predicate: predicateMutants, evidence: evidenceMutants };
if (SET === '--sets') { console.log(Object.keys(sets).join('\n')); process.exit(0); }
if (!Object.hasOwn(sets, SET)) { console.error(`set is ${Object.keys(sets).join(' or ')}, not "${SET}"`); process.exit(2); }
const mutants = sets[SET];

const survivorControl = SET === 'evidence'
  ? { name: 'comment-only-edit', from: 'pub fn open_digest(', to: '// an edit that changes no behaviour\npub fn open_digest(' }
  : { name: 'comment-only-edit', from: 'pub fn derived_witnesses(', to: '// an edit that changes no behaviour\npub fn derived_witnesses(' };

const WORKERS = Math.max(1, Number(process.env.RIVAL_MUTANT_WORKERS ?? Math.min(4, availableParallelism())));
if (spawnSync('script', ['--version'], { encoding: 'utf8' }).status !== 0) {
  console.error('script (util-linux) is required: without a terminal the pinned compiler names no failed test');
  process.exit(2);
}
const countTests = (file) => (readFileSync(join(onchain, file), 'utf8').match(/^test /gm) ?? []).length;
// every module the filter `checkpoint/rival` selects: each file of the checkpoint directory whose name starts with `rival`
const expectedChecks = readdirSync(join(onchain, 'lib/cardano_keri/checkpoint')).filter((f) => f.startsWith('rival') && f.endsWith('.ak')).map((f) => countTests(`lib/cardano_keri/checkpoint/${f}`)).reduce((a, b) => a + b, 0);

// `script -qec <command>` runs the command through $SHELL, and a runner's user may have a shell that refuses ("This account is
// currently not available."), so the shell is resolved here and never inherited: the bash on the PATH, else the system sh.
const realShell = [...(process.env.PATH ?? '').split(':').map((d) => join(d, 'bash')), '/bin/sh'].find((f) => { try { return statSync(f).isFile(); } catch { return false; } });
if (!realShell) { console.error('no bash on the PATH and no /bin/sh'); process.exit(2); }

const aiken = (cwd, filter) => new Promise((done) => {
  const child = spawn('script', ['-qec', `aiken check -m '${filter}'`, '/dev/null'], { cwd, env: { ...process.env, SHELL: realShell } });
  let out = '';
  child.stdout.on('data', (chunk) => { out += chunk; });
  child.on('close', (status) => {
    const text = out.replace(/\x1b\[[0-9;]*[A-Za-z]/g, '');
    done({ status, text, failed: [...text.matchAll(/FAIL \[[^\]]*\] (\S+)/g)].map((m) => m[1]), checks: /Summary (\d+) checks/.exec(text)?.[1] });
  });
});

const source = readFileSync(join(onchain, RIVAL), 'utf8');
const occurrences = (text, part) => text.split(part).length - 1;

async function run(edit) {
  if (edit.from !== undefined && occurrences(source, edit.from) !== 1) return { error: `edit text occurs ${occurrences(source, edit.from)} times` };
  const dir = mkdtempSync(join(tmpdir(), 'rival-mutant-'));
  try {
    const copy = join(dir, 'onchain');
    cpSync(onchain, copy, { recursive: true });
    if (edit.from !== undefined) writeFileSync(join(copy, RIVAL), source.replace(edit.from, () => edit.to));
    const compiled = await aiken(copy, 'checkpoint/__no_such_test__');
    if (compiled.status !== 0) return { error: 'does not compile', detail: compiled.text };
    if (process.env.RIVAL_MUTANT_COMPILE_ONLY === '1') return { failed: [], checks: 'not run', status: 0, compileOnly: true };
    const tests = await aiken(copy, 'checkpoint/rival');
    if (Number(tests.checks) !== expectedChecks) return { error: `selected ${tests.checks} tests, expected ${expectedChecks}` };
    if (tests.status !== 0 && tests.failed.length === 0) return { error: 'the run failed and names no failed test' };
    return { failed: tests.failed, checks: tests.checks, status: tests.status };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const jobs = [{ name: 'unmutated', control: 'pass', edit: {} }, { name: survivorControl.name, control: 'pass', edit: survivorControl }, ...mutants.map((m) => ({ name: m.name, clause: m.clause, edit: m }))];
const results = new Array(jobs.length);
let next = 0;
await Promise.all(Array.from({ length: WORKERS }, async () => {
  while (next < jobs.length) {
    const i = next++;
    results[i] = await run(jobs[i].edit);
  }
}));

let bad = 0;
let printedDetail = false;
jobs.forEach((job, i) => {
  const r = results[i];
  let verdict;
  if (r.detail && !printedDetail) {
    // the compiler's own words, once: the first copy that fails to compile (the unmutated one when the toolchain or the staged tree is at fault)
    printedDetail = true;
    console.log(`compiler output of ${job.name}:\n${r.detail.split('\n').filter((l) => l.trim()).slice(-40).join('\n')}\n--`);
  }
  if (r.error) verdict = `ERROR ${r.error}`;
  else if (r.compileOnly) verdict = 'COMPILES';
  else if (job.control) verdict = r.status === 0 && r.failed.length === 0 ? 'PASSES (control ok)' : `FAILS (control broken: ${r.failed.join(', ')})`;
  else verdict = r.failed.length > 0 ? `KILLED by ${r.failed.length} (${r.failed[0]})` : (r.status === 0 ? 'SURVIVES' : 'ERROR no test failed but the run did');
  if (r.error || (!r.compileOnly && (job.control ? !verdict.startsWith('PASSES') : !verdict.startsWith('KILLED')))) bad++;
  console.log(`${job.name}${job.clause ? ` [${job.clause}]` : ''}: ${verdict}`);
});
console.log(`${jobs.length - 2} listed edits over ${expectedChecks} selected tests, ${bad} not killed or broken`);
process.exit(bad === 0 ? 0 : 1);
