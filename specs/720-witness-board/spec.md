# The new board: witness addresses on chain (#720)

Model position: **Outside → Inside.** The Lean model is silent about witness addresses today. This
change states the board in Lean first (`lean/CardanoKeri/WitnessBoard*.lean`) and builds the
simulator page from that model. On-chain and off-chain code, vectors and preprod come after the
model has been played and accepted.

## The design, as agreed on 2026-12-11

- **Key:** the witness's public key. The same key verifies the record, so an entry needs no
  checkpoint to check it against.
- **Value:** the witness's latest signed location record (KERI `rpy` on route `/loc/scheme`:
  `eid`, `scheme`, `url`, `dt`), kept in the entry's datum.
- **Entering a witness:** a booking carries a location record signed by that witness key. The
  application validates the signature at booking.
- **Update:** spend the entry with a newer record. It is accepted only if the signature verifies
  against the key **and** its signed date is later than the date in the current datum (KERI's
  BADA rule), so nobody can push an old address over a new one.
- **Dates:** as the KERI protocol requires and nothing more. `dt` is an RFC-3339 date-time with
  microseconds and a UTC offset. Two dates with different offsets are compared as instants. Plain
  text order is right only when both are `+00:00`.

Precision taken from the protocol, not added to it:

- A `/loc/scheme` record from a non-transferable signer is accepted by KERI only when the signer is
  the record's `eid` (keripy `processReplyLocScheme`). So an entry's record describes the entry's
  own witness: its `eid` is the identifier of the entry key.
- An empty `url` is how KERI withdraws an address. Under BADA it is an ordinary newer record.

## Requirements

| id | requirement |
|---|---|
| R1 | Entering a key that is not on the board is accepted only with a record whose signature verifies against that key, whose `eid` is that key's identifier, and whose `dt` is well-formed. |
| R2 | Entering a key already on the board is refused. |
| R3 | Updating a key on the board is accepted only with a record that satisfies R1 for that key and whose `dt` denotes a strictly later instant than the current record's. |
| R4 | Updating a key that is not on the board is refused. |
| R5 | Two `dt` texts are compared as the instants they denote: the offset is applied before comparing. |
| R6 | A step on one key leaves every other key's entry unchanged. |
| R7 | Every refusal has a name. |

## Invariants

| name | fails when | holds when |
|---|---|---|
| entry verified by its key | a record on the board does not verify against its key | every record on the board verifies against its key |
| entry describes its witness | a record on the board names another `eid` | every record's `eid` is its key's identifier |
| newer instant replaces | an update with a later instant is refused while R1 holds | it is accepted and becomes the entry |
| older or same instant refused | an update whose instant is earlier or equal is accepted | it is refused, `not newer` |
| dates compared as instants | two texts of one instant at different offsets lead to different outcomes | the outcome depends on the instant only |
| text order agrees only at UTC | for two well-formed `+00:00` texts, text order and instant order differ | they agree; with other offsets a witness shows they can differ |
| malformed date refused | a record with a `dt` outside the accepted grammar enters or updates | it is refused, `malformed date` |
| instant never decreases | along any sequence of accepted steps a key's instant goes down or stays on a change | it strictly increases on every change |
| other entries untouched | a step on one key changes another key's entry | other entries are byte-identical |

## Stories to play

1. A GLEIF Root witness enters its record.
2. The same witness updates with a newer record.
3. An older record is refused.
4. The same instant written at another offset is refused; a later instant whose text sorts earlier
   (another offset) is accepted.
5. A record with a malformed date is refused.
6. A record signed by another key is refused.
7. A record that names another witness is refused.
8. A witness already on the board cannot enter again; a witness not on the board cannot be updated.
9. A witness's `http` and `tcp` records at the same `dt`: the second is refused (open question 1).
10. A record dated in the future blocks every honest update until a later date is signed.

## Open questions

1. One record per witness, or one per witness and scheme.
2. Which `dt` texts are well-formed.
3. Who owns an entry's deposit and whether an entry can be removed.

The model follows the agreed design until each is answered; the answers can change the model.
