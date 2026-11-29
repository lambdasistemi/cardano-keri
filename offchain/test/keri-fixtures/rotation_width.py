#!/usr/bin/env python3
"""Rotations whose next threshold covers fewer, or more, positions than the next commitments they declare, as keripy 1.3.5
treats them, with the signed bytes and the indexed signatures of the ones it persists.

Run: nix develop --no-write-lock-file offchain/test/keri-fixtures --command python offchain/test/keri-fixtures/rotation_width.py <admission dir> <output json>

Each case is an inception and its first rotation, built by the admission corpus' own helpers (the same fixed test keys): the
inception commits to two next keys with threshold 2; the rotation reveals them and declares its own next commitments and
threshold. The keripy outcome is read from its key event log, as in the admission corpus. Nothing here touches a network.
"""
import json, os, sys

os.environ.setdefault("ADMISSION_OUT", "/tmp")
sys.path.insert(0, sys.argv[1])
import keripy_admission as ka
from keri.core import coring


def raw_of(qb64):
    return coring.Matter(qb64=qb64).raw.hex()


def digest_raw(signer):
    return coring.Diger(ser=signer.verfer.qb64b).raw.hex()


def case(cid, title, extra_digests, nt):
    L = ka.Line(cid, n=2)
    extra = ka.signers(cid + "-extra", 3)
    new_next = list(L.nn) + list(extra[:extra_digests])
    ndigs = [ka.digest(s) for s in new_next]
    rotation = ka.first_rot(L, ndigs=ndigs, nt=nt)
    steps = [ka.full_icp(L), ka.subject("rot", rotation, ka.sign_new(L))]
    results = ka.run_steps(steps)
    outcome = results[-1]
    from keri.core import serdering
    serder = serdering.SerderKERI(raw=rotation)
    sigs = [(i, ka.sign_with((s, i), serder.raw).raw.hex()) for s, i in ka.sign_new(L)]
    inception = ka.sad_of(L.raw_icp)
    return {
        "id": cid, "title": title, "keripy": outcome["outcome"], "keripy_class": outcome["class"],
        "aid": L.pre, "aid_raw": raw_of(L.pre),
        "inception_hex": L.raw_icp.hex(), "rotation_hex": rotation.hex(),
        "cur_keys": [s.verfer.qb64 for s in L.nxt], "cur_keys_raw": [s.verfer.raw.hex() for s in L.nxt], "cur_threshold": 2,
        "spent_next_keys_raw": [raw_of(d) for d in inception["n"]], "spent_next_threshold": int(inception["nt"]),
        "next_keys_raw": [digest_raw(s) for s in new_next], "next_threshold": nt,
        "ctrl_sigs": sigs,
    }


cases = [
    case("W01", "three next commitments, a threshold of two weights (1/2, 1/2)", 1, ["1/2", "1/2"]),
    case("W02", "three next commitments, a threshold of one weight (1)", 1, ["1"]),
    case("W03", "two next commitments, a threshold of three weights (1/2, 1/2, 1/2)", 0, ["1/2", "1/2", "1/2"]),
    case("W00", "two next commitments, a threshold of two weights (1/2, 1/2): the control", 0, ["1/2", "1/2"]),
]
with open(sys.argv[2], "w") as out:
    json.dump({"keripy": "1.3.5", "cases": cases}, out, indent=1)
    out.write("\n")
for c in cases:
    print(c["id"], c["keripy"], c["keripy_class"], c["title"])
