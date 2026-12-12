# The OOBI board: addresses for identifiers, on chain (#722)

Model position: **Outside → Inside.** The Lean model is silent about OOBIs today. This change
states the board in Lean first (`lean/CardanoKeri/OobiBoard*.lean`) and builds the simulator page
from that model. The minting policy, the holding validator, `ckeri` commands, vectors and preprod
come after the model has been played and accepted.

## The design, as agreed on 2026-12-11

- **Minted tokens under the board's own policy, not a Singular registry.** Hunters store every
  entry and rank them, so one entry per key is not needed; the board's own token names make
  discovery a prefix query; writers do not take turns on a shared output.
- **An entry is (target identifier, writer key).**
- **The writer is a plain Cardano key** (decided 2026-12-12). The datum names the key; the key signs
  the mint, the update and the burn. There is no signed KERI introduction and no checkpoint is read
  for the writer. On a burn the writer's half is paid to that key.
- **The value is an OOBI.** The datum is self-contained: target, OOBI, writer key, date.
- **Minting is expensive:** the deposit is the price of an entry, paid by every writer. It is fixed
  when the board is deployed, one amount for every entry (decided 2026-12-12); it covers the entry
  output's minimum ADA, and a deployment with an odd amount is refused, so a burn always splits it
  into two equal halves.
- **Burning is painful:** only the writer burns; half the deposit returns to the writer, half goes
  to the treasury (the validator sees `treasury_donation`, Aiken stdlib `cardano/transaction.ak:77`).
- **Update is free for the writer:** the entry is spent and recreated in place with the same
  deposit, signed by the writer, with a later date. The writer pays the transaction fee and any
  extra minimum ADA a longer URL needs.
- **Small queries for hunters:** every entry at one script address; a self-contained datum; a writer
  can mint many entries in one transaction; the token name starts with a hash of the target, so one
  prefix query finds a target's entries.
- **An entry may name any identifier** (decided 2026-12-12). The board reads no checkpoint, the
  target's included. An entry claims only that its writer key says the identifier's KEL is served at
  the URL. A checkpoint check at mint would guarantee nothing later: a conviction removes the
  checkpoint and the entry no longer refers to a live identifier anyway.
- **The benefactor has no right whatsoever to write in the checkpoint.** The board is where a writer
  publishes an OOBI for an identifier; the checkpoint is untouched by it.

Precision taken from the ledger and the design, not added to them:

- A minting policy sees only its own transaction. It cannot see whether another entry for the same
  (target, writer) already exists, so the board can hold several entries for one pair. This is the
  "one entry per key is not needed" of the design: each entry is its own output and is updated or
  burned on its own.
- An OOBI is a URL; what it serves is checked against the checkpoint by whoever fetches it. The
  board checks who wrote an entry and when, never what the URL serves.
- Dates are compared as instants (the RFC-3339 date-time with microseconds and a UTC offset that
  KERI uses for `dt`): the offset is applied before comparing.

## Open point, modelled as a switch and not decided

| open point | what the model does meanwhile |
|---|---|
| Whether a witness's own signed address record is a kind of entry that anyone may post | an optional entry kind, off by default, switchable in the simulator; such a record is authorized by the witness's own signature on it instead of a writer key, and its burn is refused until this is decided |

## Requirements

| id | requirement |
|---|---|
| R1 | Minting an entry is accepted only when its token name starts with the target prefix, its datum names target, OOBI, writer key and a well-formed date, the writer key named in the datum signs the transaction, the output sits at the board address and it carries the deposit. Several entries may be minted in one step. |
| R2 | Updating an entry is accepted only when the writer key named in the datum signs the transaction, target and writer and token are unchanged, the output stays at the board address with the same deposit, and the new date is a strictly later instant than the entry's date. |
| R3 | Burning an entry is accepted only when the writer key named in the datum signs the transaction, the token is burned, and the deposit is split: half paid to the writer key, half to the treasury as the transaction's treasury donation. |
| R4 | A step never changes an entry it does not name. |
| R5 | Two date texts are compared as the instants they denote. |
| R6 | Every refusal has a name. |
| R7 | The deposit (any even amount fixed at deployment) and the witness-record kind are parameters of the model, and every requirement holds under each of their values. |

## Invariants

| name | fails when | holds when |
|---|---|---|
| entry found by its target | an entry on the board has a token name without its target's prefix | every token name starts with its datum target's prefix |
| entry written by its writer | an entry is minted, updated or burned without the signature of the writer key in its datum | every accepted step is signed by the entry's writer key |
| later instant replaces | an update with a later instant is refused while the other conditions hold | it is accepted and becomes the entry |
| older or same instant refused | an update whose instant is earlier or equal is accepted | it is refused |
| dates compared as instants | two texts of one instant at different offsets lead to different outcomes | the outcome depends on the instant only |
| malformed date refused | a date outside the accepted grammar enters the board | it is refused |
| target and writer fixed | an update changes an entry's target, writer or token | they are unchanged |
| deposit kept while the entry lives | an update changes the deposit, or an entry is minted without it | every live entry holds the deposit |
| burn splits the deposit | a burn pays the writer key more than half, pays the writer's half anywhere else, or gives the treasury less than half | the writer key and the treasury each receive half |
| only the writer burns | a burn without the writer key's signature is accepted | the burn is refused |
| other entries untouched | a step changes an entry it does not name | other entries are identical |
| instant never decreases | along accepted steps an entry's date goes back or stays on an update | it strictly increases on every update |
| no checkpoint changes | a board step reads or changes a checkpoint | the board's state and steps hold no checkpoint |

## Stories to play

1. A controller mints an entry for its own identifier with its agent OOBI, signed by its Cardano key.
2. A benefactor mints an entry for a target it does not control, with a witness OOBI.
3. A writer mints three entries for three targets in one step.
4. The writer updates its entry with a later date and a new OOBI.
5. An update with an older date is refused.
6. An update with the same instant written at a different offset is refused.
7. An update signed by another key is refused.
8. A mint whose token name does not start with the target prefix is refused.
9. A mint without the deposit is refused.
10. The writer burns its entry: half the deposit to the writer, half to the treasury.
11. A burn by someone else, or with the wrong split, is refused.
12. Two entries for the same pair live side by side; updating one leaves the other.
13. A burn signed by the writer key whose writer half is paid to another key is refused.
14. With witness records switched on, anyone posts a witness's own signed address record.
15. A malformed date is refused.
