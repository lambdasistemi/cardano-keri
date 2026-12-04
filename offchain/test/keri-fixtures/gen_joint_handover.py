"""Export the signed full replacement and second rotation with keripy 1.3.5.

Run in the existing keri-fixtures Nix shell. An explicit first-seen clock
keeps the replay metadata deterministic. Receipts come from the Lean corpus.
"""
import ctypes.util
from datetime import datetime, timezone
import json
import os
from pathlib import Path
from unittest.mock import patch

system_library = ctypes.util.find_library
def find_library(name):
    if name in ("sodium", "libsodium") and "SODIUM_LIB" in os.environ:
        return os.environ["SODIUM_LIB"]
    return system_library(name)

ctypes.util.find_library = find_library

from keri import __version__, core
from keri.core import eventing, serdering
from keri.db import basing, dbing

directory = Path(__file__).resolve().parent
corpus = directory / "fixtures" / "joint-witness.json"
events = next(row for row in json.loads(corpus.read_text())['rotations'] if row['name'] == 'second-with-three')['events']
def indexed(pairs):
    return [core.Siger(raw=bytes.fromhex(signature), index=index) for index, signature in pairs]

clock = datetime(2026, 1, 1, tzinfo=timezone.utc)
with patch("keri.help.helping.nowUTC", return_value=clock), basing.openDB() as db:
    ev = eventing.Kevery(db=db)
    exports = []
    for n, item in enumerate(events):
        body = serdering.SerderKERI(raw=bytes.fromhex(item['bytes']))
        ev.processEvent(body, indexed(item['controllers']), wigers=indexed(item['incoming']))
        key = dbing.dgKey(body.pre, body.said)
        couples = []
        if n == 1:
            previous = events[n-1]
            for i, raw in item['outgoing']:
                signer = core.Verfer(raw=bytes.fromhex(previous['roster'][i]), code=core.MtrDex.Ed25519N)
                cigar = core.Cigar(raw=bytes.fromhex(raw), code=core.MtrDex.Ed25519_Sig, verfer=signer)
                assert signer.verify(cigar.raw, body.raw)
                ev.processReceipt(eventing.receipt(pre=body.pre, sn=body.sn, said=body.said), cigars=[cigar])
                couples.append(signer.qb64b + cigar.qb64b)
            assert set(couples) == {bytes(x) for x in db.getRcts(key)}
        wire = bytes(db.cloneEvtMsg(pre=body.preb, fn=n, dig=body.saidb))
        assert all(c in wire for c in couples)
        exports.append(wire)
        print(f'keripy {__version__} sn={n} said={body.said} incoming={len(item["incoming"])} stored-removed={len(couples)} exported={len(wire)}')
    (directory.parents[1] / 'deployment-test' / 'fixtures' / 'keripy-joint-handover.cesr').write_bytes(b''.join(exports))
