"""Signed exports of the live admission corpus' events that spell a count or a threshold in a way keripy admits.

Each export is what `kli export` writes: the event, then its attachment group (the controller's indexed signatures), and for a
rotation the inception before it. The events and the signatures are the corpus' own (the same bytes the live keripy admission
check runs through keripy, the model and the Aiken predicates), so the production importers, the booking and the advance input
paths read events that were not changed for them.

    ADMISSION_OUT=/tmp SODIUM_LIB=<libsodium.so> python gen_spelling_exports.py <output directory>
"""
import hashlib
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "admission"))
import keripy_admission as ka  # noqa: E402
from keri.core import eventing  # noqa: E402

INCEPTIONS = ["I20", "I21", "I22", "I23", "I25", "I26", "I27", "I28", "I29", "I30", "I31", "I32", "I33", "I34", "I35", "I36", "I37", "I38", "I39", "I44", "I45"]
LONG_DENOMINATOR_DIGITS = 700
ROTATIONS = ["R19", "R20", "R21", "R22", "R23", "R24", "R25", "R26", "R27", "R28", "R29", "R30", "R31", "R32", "R33", "R34"]


def message(step):
    serder = ka.serdering.SerderKERI(raw=step["raw"])
    sigers = [ka.sign_with(t, serder.raw) for t in step["sig_by"]]
    return bytes(eventing.messagize(serder, sigers=sigers, pipelined=True))


def export(case_id):
    case = next(c for c in ka.CASES if c["id"] == case_id)
    steps = case["build"]()
    return b"".join(message(step) for step in steps)


# an inception of a basic prefix (the identifier is its one key) whose signing threshold spells the number one in a way keripy admits
# (keripy refuses any other value for a basic prefix, so the other values are made from these in the tests)
BASIC_PREFIX_THRESHOLDS = [("bp01", "01"), ("bpnum", 1), ("bphex", "0x1"), ("bpsp", " 1")]


def basic_prefix(kt):
    key = ka.signers("basic-prefix", 1)
    raw = ka.icp([s.verfer.qb64 for s in key], kt=kt, ndigs=[], nt="0", wits=[], toad=0, basic=True)
    return message({"raw": raw, "sig_by": ka.idx(key, [0])})


def long_denominator(digits):
    """An inception of two keys whose current threshold is the weight 1 beside a zero weight over a denominator of `digits` nines.

    The event is the longest shape the 1,024-byte event cap admits for a denominator (no next keys, no witnesses), signed by the first
    key, which alone satisfies the threshold. It is not part of the admission corpus: the booking journey books it, and refuses
    one of 800 digits, which it makes itself, because that booking needs more memory than a transaction may use.
    """
    cur = ka.signers("long-denominator-cur", 2)
    raw = ka.icp([s.verfer.qb64 for s in cur], kt=["1", "0/" + "9" * digits], ndigs=[], nt="0", wits=[], toad=0)
    return message({"raw": raw, "sig_by": ka.idx(cur, [0])}), len(raw)


def main(out):
    os.makedirs(out, exist_ok=True)
    lines = []
    for case_id in INCEPTIONS + ROTATIONS:
        stream = export(case_id)
        name = "spelling-export-%s.cesr" % case_id.lower()
        with open(os.path.join(out, name), "wb") as handle:
            handle.write(stream)
        lines.append("%s  %s" % (hashlib.sha256(stream).hexdigest(), name))
    for name, kt in BASIC_PREFIX_THRESHOLDS:
        stream = basic_prefix(kt)
        with open(os.path.join(out, "spelling-export-%s.cesr" % name), "wb") as handle:
            handle.write(stream)
        lines.append("%s  spelling-export-%s.cesr" % (hashlib.sha256(stream).hexdigest(), name))
    stream, size = long_denominator(LONG_DENOMINATOR_DIGITS)
    name = "long-denominator-inception.cesr"
    with open(os.path.join(out, name), "wb") as handle:
        handle.write(stream)
    lines.append("%s  %s" % (hashlib.sha256(stream).hexdigest(), name))
    print("%s: event of %d bytes, denominator of %d digits" % (name, size, LONG_DENOMINATOR_DIGITS))
    with open(os.path.join(out, "spelling-exports.sha256"), "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1])
