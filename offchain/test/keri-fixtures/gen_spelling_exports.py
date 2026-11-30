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

INCEPTIONS = ["I20", "I21", "I22", "I23", "I25", "I26", "I27", "I28", "I29", "I30", "I31", "I32", "I33", "I34", "I35", "I38", "I39"]
ROTATIONS = ["R19", "R20", "R21", "R22", "R23", "R24", "R25", "R26", "R27", "R30"]


def message(step):
    serder = ka.serdering.SerderKERI(raw=step["raw"])
    sigers = [ka.sign_with(t, serder.raw) for t in step["sig_by"]]
    return bytes(eventing.messagize(serder, sigers=sigers, pipelined=True))


def export(case_id):
    case = next(c for c in ka.CASES if c["id"] == case_id)
    steps = case["build"]()
    return b"".join(message(step) for step in steps)


def main(out):
    os.makedirs(out, exist_ok=True)
    lines = []
    for case_id in INCEPTIONS + ROTATIONS:
        stream = export(case_id)
        name = "spelling-export-%s.cesr" % case_id.lower()
        with open(os.path.join(out, name), "wb") as handle:
            handle.write(stream)
        lines.append("%s  %s" % (hashlib.sha256(stream).hexdigest(), name))
    with open(os.path.join(out, "spelling-exports.sha256"), "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1])
