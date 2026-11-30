#!/usr/bin/env python3
"""Join the comparison outputs of one run into the matrix, and fail the run when anything is missing.

    python matrix.py <evidence directory> <output directory>

Inputs (all written by run.sh): keripy-results.json, comparison.json, advance-comparison.json,
registration-comparison.json, thresholds-comparison.json, aiken-*.txt.
Outputs: MATRIX.md, matrix.json, completeness.txt. Nothing is written when a completeness check fails.

Relations: "same verdict" (keripy and the layer admit, or both do not), "DISAGREEMENT" (different verdicts on
matching inputs), "no like surface" (the layer has no admission predicate for that kind of event).
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import keripy_admission as K  # noqa: E402  (the corpus definitions: the expected cases)
import thresholds as T  # noqa: E402
import registration as R  # noqa: E402
import advance as A  # noqa: E402
from receipts import threshold_results, verdicts  # noqa: E402

ev, outdir = sys.argv[1], sys.argv[2]
load = lambda n: json.load(open(os.path.join(ev, n)))
keripy = load("keripy-results.json")["cases"]
model = load("comparison.json")
advance_list = load("advance-comparison.json")
registration_list = load("registration-comparison.json")
advance = {r["case"]: r for r in advance_list}
registration = {r["case"]: r for r in registration_list}
thresholds = load("thresholds-comparison.json")
# The disagreements the repository knows and tracks. An exception is bound to one engine (the layer), one case, the exact
# keripy outcome and the exact verdict of that engine, which together are the comparison boundary of the ticket. A
# disagreement not listed fails the run; so does a listed one whose keripy outcome or engine verdict is anything other
# than the named one, and a listed one that no longer disagrees (the repair landed: delete the entry).
MODEL, REGISTRATION, ADVANCE = "model (Lean, decoded inputs)", "Aiken registration_predicate", "Aiken advance_predicate"
THRESHOLD_MODEL, THRESHOLD_CODEC = "threshold: model Threshold.satisfied", "threshold: Aiken codec"
# The refusals the operator ruled, which keripy does not make: a row the chain refuses and keripy accepts is not a disagreement when it is
# one of these, each bound to one case, one engine, the exact keripy outcome and the exact verdict, and paired with the case that
# writes the same value in ASCII, which both must admit. OP4 is the fourth named refusal (operator, 29 November; A-012, widened by A-014 on
# 30 November): the text of a numeric field (s, bt, kt, nt or a weight inside them: every field keripy reads with int() or Fraction())
# holds a character outside ASCII, such as a non-ASCII space or a digit of another script.
OP4 = "OP4 non-ASCII numeric text (A-012, A-014)"
REFUSALS = {
    ("I31", REGISTRATION): (OP4, "accepted", "R6EventNotCanonical", "I34"),
    ("I32", REGISTRATION): (OP4, "accepted", "R6EventNotCanonical", "I35"),
    ("R24", ADVANCE): (OP4, "accepted", "AEEventNotCanonical", "R26"),
    ("R25", ADVANCE): (OP4, "accepted", "AEEventNotCanonical", "R27"),
    ("I36", REGISTRATION): (OP4, "accepted", "R6EventNotCanonical", "I44"),
    ("I37", REGISTRATION): (OP4, "accepted", "R6EventNotCanonical", "I45"),
    ("R28", ADVANCE): (OP4, "accepted", "AEEventNotCanonical", "R31"),
    ("R29", ADVANCE): (OP4, "accepted", "AEEventNotCanonical", "R32"),
}
# The differences that no ruling covers yet, each under its ticket. None stands: the rows of #615 became named refusals (A-014).
EXCEPTIONS = {
}
problems = []


def exact(what, found, expected):
    """The found identifiers are exactly the expected ones, each once."""
    dups = sorted({x for x in found if list(found).count(x) > 1})
    missing = sorted(set(expected) - set(found))
    extra = sorted(set(found) - set(expected))
    if dups:
        problems.append("%s: repeated %s" % (what, dups))
    if missing:
        problems.append("%s: missing %s" % (what, missing))
    if extra:
        problems.append("%s: unexpected %s" % (what, extra))


# the fixtures every layer must answer for, taken from the corpus definitions themselves
EXPECTED_EVENTS = [c["id"] for c in K.CASES]
EXPECTED_THRESHOLDS = [c[0] for c in T.CASES]
EXPECTED_MODEL = [(c["id"], "subject") for c in K.CASES]
EXPECTED_REGISTRATION = [c["id"] for c, st, sad in R.cases()]
EXPECTED_ADVANCE = [c["id"] for c, st, icp in A.rows()]


def relation(direction):
    if direction.startswith("agree"):
        return "same verdict"
    if direction.startswith("not comparable"):
        return "no like surface"
    if direction.startswith("WE-"):
        return "DISAGREEMENT"
    problems.append("unrecognized direction: " + direction)
    return "unrecognized"


rows = []
# 1. the keripy receipts hold exactly the corpus; every step it persisted has an exact log readback (context steps included)
exact("keripy results", [c["id"] for c in keripy], EXPECTED_EVENTS)
problems.extend(K.inventory_problems(keripy))
for c in keripy:
    for st in c["steps"]:
        if st["outcome"] == "accepted":
            rb = st.get("readback") or {}
            if not (rb.get("logged") and rb.get("saidAtSn") == st["said"] and rb.get("storedBytesEqual")):
                problems.append("%s: step %s is accepted without a consistent log readback" % (c["id"], st["label"]))
        elif st["role"] == "context":
            problems.append("%s: context step %s was not persisted: the case is not a valid positive control" % (c["id"], st["label"]))
        elif st["outcome"] == "escrowed" and "escrowIndex" not in st:
            problems.append("%s: escrowed without an escrow index entry" % c["id"])
    if c["steps"][-1]["role"] != "subject":
        problems.append("%s: no subject step" % c["id"])


def kdesc(r):
    return r["keripy"] + (": " + r["keripyClass"] if r["keripyClass"] else "")


# 2. the model layer: one row per subject step
by_case = {c["id"]: c for c in keripy}
exact("model rows", [(m["case"], m["role"]) for m in model], EXPECTED_MODEL)
for m in model:
    rows.append({"case": m["case"], "layer": MODEL, "input": "%s sn %s %s" % (m["ilk"], m["sn"], (m["said"] or "")[:12]),
                 "what": m["title"], "keripy": kdesc(m), "layer_result": m["model"], "relation": relation(m["direction"]), "tracker": ""})

for m in model:  # the model asks for rotations only: a rotation without a model verdict, or an inception with one, is a defect of the run
    if m["case"] in by_case and (relation(m["direction"]) == "no like surface") != (by_case[m["case"]]["family"] == "inception"):
        problems.append("%s: the model row is %s" % (m["case"], m["direction"][:60]))

# 3. the chain layers: every inception and every first rotation has a typed verdict
exact("registration rows", [r["case"] for r in registration_list], EXPECTED_REGISTRATION)
exact("advance rows", [r["case"] for r in advance_list], EXPECTED_ADVANCE)
exact("threshold rows", [t["id"] for t in thresholds], EXPECTED_THRESHOLDS)
# the transcripts again, read here and compared with the verdicts the comparison carried
for fname, prefix, src, allowed in (("aiken-registration.txt", "reg_", registration, ["Valid", "R4InceptionInvalid"] + R.ERRORS),
                                    ("aiken-advance.txt", "adv_", advance, ["Valid", "AdvReceiptQuorumUnsatisfied", "Eq8CreatedIllFormed"] + A.MSG + A.EVT)):
    try:
        seen = verdicts(os.path.join(ev, fname), prefix, list(src), allowed)
    except SystemExit as exc:
        problems.append(str(exc))
        continue
    for cid, r in src.items():
        if seen.get(cid) != r["chain"]:
            problems.append("%s: the comparison carries %s, the transcript %s" % (cid, r["chain"], seen.get(cid)))
try:
    threshold_results(os.path.join(ev, "aiken-thresholds.txt"), load("thresholds.json")["cases"])
except SystemExit as exc:
    problems.append(str(exc))
for tag, src, layer in (("reg", registration, REGISTRATION), ("adv", advance, ADVANCE)):
    for cid, r in src.items():
        if r["chain"] in ("", "no evidence built"):
            problems.append("%s: %s has no typed verdict" % (cid, layer))
        rows.append({"case": cid, "layer": layer, "input": "", "what": r["title"], "keripy": kdesc(r), "layer_result": r["chain"],
                     "relation": relation(r["direction"]), "tracker": ""})
for cid, c in by_case.items():
    fam = c["family"]
    if fam == "inception" and cid not in registration:
        problems.append("%s: inception without a registration verdict" % cid)
    if fam == "rotation" and cid not in advance and not any(s["role"] == "context" and s["ilk"] == "rot" for s in c["steps"]):
        problems.append("%s: rotation without an advance verdict" % cid)

# 4. thresholds: keripy, model, codec
for t in thresholds:
    if not t["lean"] or t["lean"] == "no row":
        problems.append("%s: no model result" % t["id"])
    if not t["aiken"] or "not representable" in t["aiken"]:
        problems.append("%s: not held by the codec" % t["id"])
    for layer, result, direction in ((THRESHOLD_MODEL, t["lean"], t["leanDirection"]), (THRESHOLD_CODEC, t["aiken"], t["aikenDirection"])):
        rows.append({"case": t["id"], "layer": layer, "input": json.dumps(t["sith"]) + " over %d keys" % t["n"], "what": "",
                     "keripy": t["keripy"], "layer_result": result,
                     "relation": "same verdict" if direction == "agree" else "DISAGREEMENT", "tracker": ""})

# 5. acceptance: every disagreement is a named exception, and every named exception still disagrees
seen = {}
for r in rows:
    key = (r["case"], r["layer"])
    seen[key] = r
    if r["relation"] == "DISAGREEMENT":
        if key in REFUSALS:
            rule, k_expected, l_expected, twin = REFUSALS[key]
            if (r["keripy"], r["layer_result"]) == (k_expected, l_expected):
                r["relation"] = "NAMED REFUSAL"
                r["tracker"] = rule
            else:
                problems.append("disagreement differs from its named refusal %s: %s at %s (expected keripy: %s, layer: %s; observed keripy: %s, layer: %s)" % (
                    rule, r["case"], r["layer"], k_expected, l_expected, r["keripy"], r["layer_result"]))
        elif key in EXCEPTIONS:
            issue, k_expected, l_expected = EXCEPTIONS[key]
            if (r["keripy"], r["layer_result"]) == (k_expected, l_expected):
                r["tracker"] = issue
            else:
                problems.append("disagreement differs from its named exception %s: %s at %s (expected keripy: %s, layer: %s; observed keripy: %s, layer: %s)" % (
                    issue, r["case"], r["layer"], k_expected, l_expected, r["keripy"], r["layer_result"]))
        else:
            problems.append("disagreement is not a named exception: %s at %s (keripy: %s; layer: %s)" % (r["case"], r["layer"], r["keripy"], r["layer_result"]))
for key, (rule, _k, _l, twin) in REFUSALS.items():
    if key not in seen:
        problems.append("named refusal %s has no row: %s at %s" % (rule, key[0], key[1]))
    elif seen[key]["relation"] != "NAMED REFUSAL":
        problems.append("named refusal %s is stale, the row is %s now: %s at %s" % (rule, seen[key]["relation"], key[0], key[1]))
    # the same value written in ASCII is admitted by both
    twin_row = seen.get((twin, key[1]))
    if twin_row is None:
        problems.append("named refusal %s: its ASCII twin %s has no row at %s" % (rule, twin, key[1]))
    elif twin_row["relation"] != "same verdict" or twin_row["layer_result"] not in ("Valid",) or twin_row["keripy"] != "accepted":
        problems.append("named refusal %s: its ASCII twin %s is not admitted by both at %s (keripy: %s; layer: %s)" % (
            rule, twin, key[1], twin_row["keripy"], twin_row["layer_result"]))
for key, (issue, _k, _l) in EXCEPTIONS.items():
    if key not in seen:
        problems.append("named exception %s has no row: %s at %s" % (issue, key[0], key[1]))
    elif seen[key]["relation"] != "DISAGREEMENT":
        problems.append("named exception %s is stale, the row agrees now: %s at %s" % (issue, key[0], key[1]))

if problems:
    sys.stderr.write("matrix: acceptance failed\n" + "\n".join(" - " + p for p in problems) + "\n")
    sys.exit(1)

os.makedirs(outdir, exist_ok=True)
tally = {}
for r in rows:
    tally[r["relation"]] = tally.get(r["relation"], 0) + 1
md = ["# Ordinary admission matrix (generated by matrix.py from one run; do not edit)\n",
      "Event cases: %d. Threshold cases: %d. Rows: %d. Tally by relation: %s\n" % (len(keripy), len(thresholds), len(rows), json.dumps(tally, sort_keys=True)),
      "| case | layer | input | what it tests | keripy 1.3.5 | layer result | relation | ticket |", "|---|---|---|---|---|---|---|---|"]
for r in rows:
    md.append("| %s | %s | %s | %s | %s | %s | %s | %s |" % (r["case"], r["layer"], r["input"], r["what"], r["keripy"], r["layer_result"], r["relation"], r["tracker"]))
open(os.path.join(outdir, "MATRIX.md"), "w").write("\n".join(md) + "\n")
json.dump({"tally": tally, "rows": rows}, open(os.path.join(outdir, "matrix.json"), "w"), indent=1)
open(os.path.join(outdir, "completeness.txt"), "w").write("acceptance passed\nevent cases %d, threshold cases %d, rows %d, named exceptions %d\n" % (len(keripy), len(thresholds), len(rows), len(EXCEPTIONS)))
print(json.dumps(tally, sort_keys=True))
