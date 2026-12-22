# gleif-root-witness.cesr

The key event log of the GLEIF Root, as one of its witnesses answers for it.

- Source: `GET http://102.37.159.99:5623/oobi/EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2/witness`
- Fetched: 2026-12-21, about 15:20 UTC
- Size: 10,639 bytes
- SHA-256: `3e1f56f36c05879b3d81b9a211c334d95c2bf06e984d8a5049eda949c64ef6a0`

Contents: the inception (s 0, controller signatures `A`), four rotations s 1 to 4 (controller signatures `2A`, with
the current and the prior-next index, and `A`; one `B` on s 3), witness receipts `A`, then five `rpy` messages.
One `rpy` carries the time of the request, so the bytes after the key event log differ from one fetch to the next;
the events do not. Its first 1,181 bytes are the inception event, byte for byte `gleif-root.icp`; the controller signatures and receipts follow.

Tests read this file and never fetch it again.
