# The KEL reader admits the indexed signature codes of a partial rotation

Issue: https://github.com/lambdasistemi/cardano-keri/issues/917

## Story

As a benefactor or controller registering and advancing an identifier whose rotations are partial (the GLEIF Root's), I want `ckeri` to read the key event log its witnesses answer with, so that the identifier can be booked with a fault bound and its rotations advanced.

## Facts the slice builds on

- `ckeri registry register --kli-export <the GLEIF Root's witness answer>` with `--max-equivocators` set is refused before any transaction: `kli-export-invalid: gleif-root.cesr: unsupported CESR indexed signature code`. The joint replay (`replayJointExport`, offchain/deployment/Cardano/KERI/Deployment/KEL.hs; called from `readExport`, offchain/registry-commands/.../Command/Common.hs, and the qualified read, .../Command/Read.hs) parses every event, and `parseIndexedSignatures` (offchain/keri-event-log/KERI/EventLog/Stream.hs) admits only the small code `A`.
- The GLEIF Root's answer (`GET http://102.37.159.99:5623/oobi/EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2/witness`, 10,639 bytes) holds the inception (controller signatures `A`), four rotations s 1 to 4 whose controller signatures are `2A` (Ed25519, big, two indices: the current one and the prior-next one, which differ in a partial rotation) and `A`, with one `B` (Ed25519, current index only) on s 3, witness receipts `A`, and five `rpy` messages. One `rpy` carries the time of the request, so the bytes after the key event log change from one fetch to the next; the events do not.
- The model admits a partial rotation by key identity: `signingValid` (lean/CardanoKeri/Duplicity.lean) checks the prior next threshold over the prior event's next keys with the signers among the keys the rotation exposes, and the rotation's own threshold over its keys; "keys and key digests share an abstract identity after a verified digest opening" and the raw-to-decoded correspondence is a declared technical obligation (same file, header). The advance validator identifies signers by raw verification key, maps them onto the new keys by equality and onto the committed next keys by digest (onchain/lib/cardano_keri/checkpoint/message.ak; the GLEIF Root's partial rotation shape is tested at message_tests.ak "Partial (reserve) rotation"). Signature indices are wire representation only.

## Requirements

- **indexed-codes-read**: the reader admits the Ed25519 indexed signature codes keripy writes: `A` and `B` (small) and `2A` and `2B` (big), with their index fields as the CESR table defines them (for `A` and `2A` the prior-next index; for `B` and `2B` none). Any other indexed code is refused by name, as today, with the event that carries it (below).
- **index-semantics**: a controller signature's current index selects the signing key among the event's own keys; for a rotation, a signature carrying a prior-next index counts toward the prior next threshold only when that index names the prior event's next-key digest that the signing key opens; a current-only signature (`B`, `2B`) counts toward the event's own threshold and never toward the prior next threshold. A prior-next index that names a digest the key does not open is refused, naming the event and the index. Nothing a signature's index says can make a key count that the model would not count.
- **refusal-names-event**: an unsupported or inconsistent signature is refused naming the event (its type and sequence number) and the code or index, in place of today's bare `unsupported CESR indexed signature code`.
- **gleif-root-reads**: the GLEIF Root's witness answer, committed as a test fixture with its source and fetch date, replays under the joint replay through s 4 (with fault bound 0) and its inception opening is what `register` books; a test shows it, and a test with one `2A` prior-next index altered shows the refusal.
- **gleif-root-advances**: each GLEIF Root rotation s 1 to 4, given to `ckeri registry advance --rotation-export` in turn, builds an advance whose signer evidence the advance validator accepts (an evaluation of the built transaction against the checkpoint scripts, without a devnet). The live journey on a local devnet (book, fold, advance s 1 to 4) is the evidence target after this slice; booking the GLEIF Root's inception currently stops for another reason (issue 918), recorded there.

## Model position

Inside the model, in its declared technical boundary: the reader's index handling is the raw-to-decoded correspondence `Duplicity.lean` declares; which signatures count, and the thresholds, are the model's (`signingValid`) and unchanged. No validator, Lean or vector change.

## Out of scope

- Non-Ed25519 indexed codes (ECDSA, Ed448): still refused, now by name and event.
- The booking of the GLEIF Root's inception over the memory margin (issue 918).
- A preprod run: it follows the devnet evidence, as its own step.
