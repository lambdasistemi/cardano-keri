#!/usr/bin/env bash
# Controls of the acceptance. Each mutation of a copy of the receipts of this very run must make the normal reporting
# path (the comparison script that reads the receipt, and the matrix that decides acceptance) exit non-zero with
# the stated reason, and the unmodified receipts must pass. Called by live.sh after the matrix, with the interpreter
# of the keripy environment in PYTHON.
#   bash controls.sh <receipt directory of a run>
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EV="$(cd "${1:?receipt directory of a run}" && pwd)"
PY=("${PYTHON:-python}")
fail=0
n=0

# run <name> <expected phrase> <env dir> -- command...   (expects exit non-zero and the phrase on stderr)
expect_reject() {
  local name="$1" phrase="$2" dir="$3"; shift 4
  local err; n=$((n + 1))
  if err="$(ADMISSION_OUT="$dir" "$@" 2>&1 >/dev/null)"; then echo "FAIL  $name: accepted"; fail=1
  elif grep -q -F "$phrase" <<<"$err"; then echo "ok    $name"
  else echo "FAIL  $name: rejected for another reason: $(tail -1 <<<"$err" | cut -c1-110)"; fail=1; fi
}

# mutate <file> <python statements over d (json) or lines (text)>; prints the new directory
copy() { local t; t="$(mktemp -d)"; cp -r "$EV"/. "$t"/; echo "$t"; }
json_edit() { "${PY[@]}" -c "
import json
p='$1/$2'
d=json.load(open(p))
$3
json.dump(d,open(p,'w'))" > /dev/null; }
text_edit() { "${PY[@]}" -c "
p='$1/$2'
lines=open(p).read().split('\n')
$3
open(p,'w').write('\n'.join(lines))" > /dev/null; }
jsonl_edit() { text_edit "$1" "$2" "$3"; }

REG=("${PY[@]}" "$HERE/registration.py" compare)
ADV=("${PY[@]}" "$HERE/advance.py" compare)
THR=("${PY[@]}" "$HERE/compare_thresholds.py")
CMP=("${PY[@]}" "$HERE/compare.py")
MAT=("${PY[@]}" "$HERE/matrix.py")

# the unmodified evidence passes every reporting path
t="$(copy)"; n=$((n + 1))
if ADMISSION_OUT="$t" "${CMP[@]}" >/dev/null 2>&1 && ADMISSION_OUT="$t" "${REG[@]}" "$t/aiken-registration.txt" >/dev/null 2>&1 \
   && ADMISSION_OUT="$t" "${ADV[@]}" "$t/aiken-advance.txt" >/dev/null 2>&1 && ADMISSION_OUT="$t" "${THR[@]}" >/dev/null 2>&1 \
   && ADMISSION_OUT="$t" "${MAT[@]}" "$t" "$t/matrix-rerun" >/dev/null 2>&1; then echo "ok    unmodified evidence passes every reporting path"; else echo "FAIL  unmodified evidence"; fail=1; fi

# 1. a threshold row removed from the comparison: the matrix reports the missing fixture
t="$(copy)"; json_edit "$t" thresholds-comparison.json "d=[r for r in d if r['id']!='T01']"
expect_reject "threshold fixture T01 missing from the comparison (matrix)" "threshold rows: missing ['T01']" "$t" -- "${MAT[@]}" "$t" "$t/o"

# 2. a model output removed: the comparison reports it instead of calling the case not comparable
t="$(copy)"; jsonl_edit "$t" lean-output.jsonl "lines=[l for l in lines if '\"case\":\"R01\"' not in l]"
expect_reject "model output for R01 removed (comparison)" "model results differ" "$t" -- "${CMP[@]}"

# 3. a typed verdict replaced by an unknown marker
t="$(copy)"; text_edit "$t" aiken-registration.txt "
i=[k for k,l in enumerate(lines) if 'reg_I02' in l][0]
j=[k for k in range(i,len(lines)) if lines[k].strip().startswith('│ |')][0]
lines[j]='    │ | Mystery'"
expect_reject "unknown verdict for I02 (registration comparison)" "unrecognized verdict 'Mystery'" "$t" -- "${REG[@]}" "$t/aiken-registration.txt"
expect_reject "unknown verdict for I02 (matrix)" "unrecognized verdict 'Mystery'" "$t" -- "${MAT[@]}" "$t" "$t/o"

# 4. an evaluation receipt removed (the empty signer subset of T01)
t="$(copy)"; text_edit "$t" aiken-thresholds.txt "lines=[l for l in lines if 'ev_T01_none' not in l]"
expect_reject "evaluation of T01 with no signer removed (threshold comparison)" "no result for ev_T01_none" "$t" -- "${THR[@]}"
expect_reject "evaluation of T01 with no signer removed (matrix)" "no result for ev_T01_none" "$t" -- "${MAT[@]}" "$t" "$t/o"

# 5. a context step keeps its accepted status while its stored bytes contradict the log
t="$(copy)"; json_edit "$t" keripy-results.json "
c=[c for c in d['cases'] if c['id']=='R01'][0]
c['steps'][0]['readback']['storedBytesEqual']=False"
expect_reject "context readback of R01's inception contradicts its status (matrix)" "R01: step icp is accepted without a consistent log readback" "$t" -- "${MAT[@]}" "$t" "$t/o"

# 6. a second, conflicting typed verdict under one test
t="$(copy)"; text_edit "$t" aiken-registration.txt "
i=[k for k,l in enumerate(lines) if 'reg_I02' in l][0]
j=[k for k in range(i,len(lines)) if lines[k].strip().startswith('│ |')][0]
lines.insert(j+1,'    │ | R6EventNotCanonical')"
expect_reject "two verdicts under I02 (registration comparison)" "reg_I02 has 2 verdict traces" "$t" -- "${REG[@]}" "$t/aiken-registration.txt"
expect_reject "two verdicts under I02 (matrix)" "reg_I02 has 2 verdict traces" "$t" -- "${MAT[@]}" "$t" "$t/o"

# 7. the completion summary removed from a suite
t="$(copy)"; text_edit "$t" aiken-registration.txt "lines=[l for l in lines if ' tests | ' not in l]"
expect_reject "no completion summary (registration comparison)" "no completion summary" "$t" -- "${REG[@]}" "$t/aiken-registration.txt"
expect_reject "no completion summary (matrix)" "no completion summary" "$t" -- "${MAT[@]}" "$t" "$t/o"
t="$(copy)"; text_edit "$t" aiken-advance.txt "lines=[l for l in lines if ' tests | ' not in l]"
expect_reject "no completion summary (advance comparison)" "no completion summary" "$t" -- "${ADV[@]}" "$t/aiken-advance.txt"

# further: an unexpected extra result, a missing advance result, a model threshold subset missing
t="$(copy)"; text_edit "$t" aiken-advance.txt "
i=[k for k,l in enumerate(lines) if 'adv_W09' in l][0]
lines=lines[:i]+lines[i+3:]"
expect_reject "advance result for W09 removed (advance comparison)" "no result for adv_W09" "$t" -- "${ADV[@]}" "$t/aiken-advance.txt"
t="$(copy)"; jsonl_edit "$t" lean-thresholds.jsonl "
import json
r=json.loads(lines[0]); r['satisfied'].pop('0'); lines[0]=json.dumps(r)"
expect_reject "model threshold result misses a signer subset (threshold comparison)" "does not hold exactly its" "$t" -- "${THR[@]}"
t="$(copy)"; json_edit "$t" keripy-results.json "d['cases']=[c for c in d['cases'] if c['id']!='W13']"
expect_reject "a corpus case missing from the keripy receipt (matrix)" "keripy results: missing ['W13']" "$t" -- "${MAT[@]}" "$t" "$t/o"

# the comparison itself: flip the model's verdict for R01 and require a disagreement to be reported
t="$(copy)"; text_edit "$t" lean-output.jsonl "lines=[l.replace('\"rotationValid\":true','\"rotationValid\":false') if '\"case\":\"R01\"' in l else l for l in lines]"
n=$((n + 1))
if ADMISSION_OUT="$t" "${CMP[@]}" 2>/dev/null | grep -q "^R01 subject WE-REFUSE"; then echo "ok    a flipped model verdict for R01 is reported as a disagreement"; else echo "FAIL  flipped verdict not reported"; fail=1; fi

# the acceptance itself: a flipped verdict of an ordinary case is a disagreement that is not a named exception,
# and flipping a named exception's verdict makes the exception stale
flip_chain() { # <aiken transcript> <test> <old verdict> <new verdict>: a copy of the receipts with that verdict replaced; prints its directory
  local t file="$1" test="$2" old="$3" new="$4"
  t="$(copy)"; text_edit "$t" "$file" "
i=[k for k,l in enumerate(lines) if '$test' in l][0]
j=[k for k in range(i,len(lines)) if lines[k].strip().startswith('│ |')][0]
assert lines[j].strip().endswith('$old'), lines[j]
lines[j]='    │ | $new'"
  echo "$t"
}
t="$(flip_chain aiken-registration.txt reg_I02 Valid R6EventNotCanonical)"
if ADMISSION_OUT="$t" "${REG[@]}" "$t/aiken-registration.txt" >/dev/null 2>&1; then
  expect_reject "I02 answered R6EventNotCanonical instead of Valid: not a named exception (acceptance)" "disagreement is not a named exception: I02 at Aiken registration_predicate" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the flipped registration verdict was not readable"; fail=1; fi
# a named exception whose row now agrees is stale: the codec admits the unreduced weights of T11 as keripy does, so an
# exception naming that refusal (the repaired #597) is stale
t="$(copy)"; "${PY[@]}" -c "
s=open('$HERE/matrix.py').read()
a='EXCEPTIONS = {\n'
assert a in s
open('$t/matrix_stale.py','w').write(s.replace(a, a+'    (\"T11\", THRESHOLD_CODEC): (\"#597\", \"admits (weighted)\", \"well_formed refuses\"),\n'))"
expect_reject "T11 admitted by the codec as by keripy: an exception for it is stale (acceptance)" "named exception #597 is stale" "$t" -- env PYTHONPATH="$HERE" "${PY[@]}" "$t/matrix_stale.py" "$t" "$t/o"
t="$(copy)"; jsonl_edit "$t" lean-output.jsonl "lines=[l.replace('\"rotationValid\":true','\"rotationValid\":false') if '\"case\":\"R01\"' in l else l for l in lines]"
if ADMISSION_OUT="$t" "${CMP[@]}" >/dev/null 2>&1; then
  expect_reject "R01 refused by the model: not a named exception (acceptance)" "disagreement is not a named exception: R01 at model" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the flipped model verdict was not readable"; fail=1; fi

# the chain itself with one thing wrong: live.sh compiled and evaluated a copy of the onchain project whose advance predicate tallies the
# receipts against the witness set before the rotation. W01 removes one witness, adds one and is receipted by the set after it
t="$(copy)"
if cp "$EV/other-witness-set/aiken-advance.txt" "$t/aiken-advance.txt" && ADMISSION_OUT="$t" "${ADV[@]}" "$t/aiken-advance.txt" >/dev/null 2>&1; then
  expect_reject "changed program: the advance predicate tallies the witness set before the rotation, W01 is refused (acceptance)" "disagreement is not a named exception: W01 at Aiken advance_predicate (keripy: accepted; layer: AdvReceiptQuorumUnsatisfied)" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the changed program's verdicts were not readable"; fail=1; fi

# the exact boundary of a named exception: another difference under the same ticket, or another verdict of the same engine, is not covered
t="$(copy)"; jsonl_edit "$t" lean-thresholds.jsonl "
import json
for k,l in enumerate(lines):
    if not l.strip():
        continue
    r=json.loads(l)
    if r['id']=='T11':
        assert r['satisfied']['01'] is True
        r['satisfied']['01']=False
        lines[k]=json.dumps(r)"
if ADMISSION_OUT="$t" "${THR[@]}" >/dev/null 2>&1; then
  expect_reject "T11 evaluated differently by the model: not a named exception (acceptance)" "disagreement is not a named exception: T11 at threshold: model Threshold.satisfied" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the changed model threshold result was not readable"; fail=1; fi

# the weight of 3/2 (T15) is refused by keripy and by the model's admission: a model that admitted it would disagree, and no exception names that
t="$(copy)"; jsonl_edit "$t" lean-thresholds.jsonl "
import json
for k,l in enumerate(lines):
    if not l.strip():
        continue
    r=json.loads(l)
    if r['id']=='T15':
        assert r['admitted'] is False
        r['admitted']=True
        lines[k]=json.dumps(r)"
if ADMISSION_OUT="$t" "${THR[@]}" >/dev/null 2>&1; then
  expect_reject "T15 admitted by the model although keripy refuses it: not a named exception (acceptance)" "disagreement is not a named exception: T15 at threshold: model Threshold.satisfied" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the changed model threshold admission was not readable"; fail=1; fi

# the fourth named refusal (non-ASCII threshold text): it is a refusal while the chain refuses and keripy accepts, with the verdict named, and while
# the ASCII twin of the same value is admitted by both; each of the three is checked by flipping one receipt
t="$(flip_chain aiken-registration.txt reg_I31 R6EventNotCanonical Valid)"
if ADMISSION_OUT="$t" "${REG[@]}" "$t/aiken-registration.txt" >/dev/null 2>&1; then
  expect_reject "I31 admitted by the chain: the named refusal OP4 is stale (acceptance)" "named refusal OP4 non-ASCII numeric text (A-012, A-014) is stale" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the flipped registration verdict was not readable"; fail=1; fi
t="$(flip_chain aiken-registration.txt reg_I31 R6EventNotCanonical R6PrefixMismatch)"
if ADMISSION_OUT="$t" "${REG[@]}" "$t/aiken-registration.txt" >/dev/null 2>&1; then
  expect_reject "I31 refused for another reason than the named one (acceptance)" "disagreement differs from its named refusal OP4 non-ASCII numeric text (A-012, A-014): I31" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the flipped registration verdict was not readable"; fail=1; fi
t="$(flip_chain aiken-registration.txt reg_I34 Valid R6EventNotCanonical)"
if ADMISSION_OUT="$t" "${REG[@]}" "$t/aiken-registration.txt" >/dev/null 2>&1; then
  expect_reject "the ASCII twin I34 of I31 refused: the named refusal has no admitted twin (acceptance)" "its ASCII twin I34 is not admitted by both" "$t" -- "${MAT[@]}" "$t" "$t/o"
else echo "FAIL  the flipped registration verdict was not readable"; fail=1; fi

# the lineage inventory: a case whose predecessor receipt is absent is rejected by the model reader and by the acceptance
t="$(copy)"; json_edit "$t" keripy-results.json "
c=[c for c in d['cases'] if c['id']=='R01'][0]
c['steps']=[s for s in c['steps'] if s['role']!='context']"
expect_reject "R01 without its predecessor receipt (model comparison)" "R01: step inventory differs from the corpus definition: missing ['icp']" "$t" -- "${CMP[@]}"
expect_reject "R01 without its predecessor receipt (acceptance)" "R01: step inventory differs from the corpus definition: missing ['icp']" "$t" -- "${MAT[@]}" "$t" "$t/o"

echo "$n controls, $([ $fail = 0 ] && echo all passed || echo FAILURES)"
exit $fail
