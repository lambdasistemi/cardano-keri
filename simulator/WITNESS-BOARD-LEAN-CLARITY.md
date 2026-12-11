# Witness board: what the Lean carried and what it left open

One author wrote the Lean model and the simulator. The measurement "a simulator built from
the Lean alone shows what the Lean carries to a reader" is therefore void for this board. What
remains is the record of every decision the Lean left open and every disagreement between a
sentence of `specs/720-witness-board/spec.md` and a definition.

First comparison: the simulator core was transcribed from `WitnessBoard.lean` and replayed
against the Lean driver's corpus (127 date texts, 504 grid cells, 53 story cells). Every date,
every verdict and every board agreed with no change to the core after the comparison.

## Decisions the Lean left open

| point | decision | source |
|---|---|---|
| which guard names a refusal when several fail | the order is written in `recordRefusal`: signature, identifier, date; for an update, the entry's presence first and the instant last | `WitnessBoard.lean` |
| the text of a refusal name | `Refusal.name`; the simulator's table is checked against it by the scenario gate | `WitnessBoard.lean` |
| the witness key as text | lowercase hexadecimal of the 32 public key bytes; a text of any other form has no identifier, so no record can name it | `WitnessBoard.lean`; the protocol's fixed-size encoding of a non-transferable prefix |
| the identifier of a key | the 32 bytes pre-padded with one zero byte, written in base64url, the padding character replaced by `B`; checked against all 17 observed witnesses and proved to be inverted by `keyOfId` for every key | keripy `coring.py`; the published GLEIF Root, Cardano Foundation and preprod records |
| what the instant is | microseconds since `0000-01-01T00:00:00Z`, proleptic Gregorian, offset applied; instants reach 3.2e17, beyond the exact range of a JavaScript number, so the corpus carries them as decimal strings and the core computes with big integers | `WitnessBoard.lean` |
| a leap second | second 60 has no instant on this calendar, so it is a malformed date (open question 2 of the specification) | specification, open question 2 |
| `Z`, lower case, other fraction lengths | malformed (open question 2); the accepted form is exactly the protocol's example | specification, open question 2 |
| an update of an entry whose own date has no parse | refused `not newer`; the case cannot arise on a reachable board and the theorems say so | `newerThan` |
| one entry per witness key | the key type `WitnessKey` is the single place that changes if a record per witness and scheme is chosen (open question 1) | specification, open question 1 |
| the evidence | a table of pairs of a key and a record that verify; nothing is said about Ed25519 | `Evidence.ofTable` |
| removal and deposits | not modelled (open question 3) | specification, open question 3 |

## Choices outside the Lean

- Story records are the observed records. A GLEIF Root or Cardano Foundation signature is the
  observed signature text. A preprod record carries the text "observed on preprod" because the
  signature was verified when decoded and is not kept. A record marked "constructed signature"
  is written for the story (a second offset of one instant, a record dated in the future, a
  record signed by another key); the model treats its signature as the evidence says.
- For each story the latest observed record of a witness is the one that enters; older observed
  records of the same witness are the earlier values that updates replace.
- The punchline of a story is its last accepted trunk step.
- In free play a signature fact is added by the choice "verifies against this key" or "was made
  by another key" when a move is submitted; facts are never removed in a session, which is the
  fixed evidence of the model's reachable boards.
- The refusal wording shown to a reader (`REASONS` in the page) is plain language written for
  the page; the names are the Lean's.

## Where a sentence and a definition disagreed

- Specification row "instant never decreases": "goes down or stays on a change". The theorem
  states what the machine does: after a run a key's entry is the same record or has a strictly
  later instant.
- Specification row "text order agrees only at UTC": the failing case is "for two well-formed
  `+00:00` texts text order and instant order differ". The theorem states the agreement
  (`text_order_is_instant_order_at_utc`) and a separate witness states the disagreement at other
  offsets (`text_order_and_instant_order_disagree`).
- The first draft of the model derived the identifier as `B` followed by the key text. The
  real identifier is the CESR encoding of the key; the real preprod record of
  `BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha` was refused by the first draft. The identifier
  is now computed as the protocol computes it and round-trips every observed witness.

## Not shown by the Lean

- Which of two schemes of one witness a reader should prefer: the board keeps one record, the
  first to be booked or the later dated (story 9).
- Whether a record dated in the future should be accepted at all: the model accepts any
  well-formed date, so a record dated far ahead blocks honest updates until a later date is
  signed (story 10).
