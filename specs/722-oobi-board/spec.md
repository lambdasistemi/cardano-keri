# The OOBI board: a tip line about identifiers, on chain (#722)

Model position: **Outside → Inside.** The Lean model is silent about OOBIs today. This change
states the board in Lean first (`lean/CardanoKeri/OobiBoard*.lean`) and builds the simulator page
from that model. The minting policy, the holding validator, `ckeri` commands, vectors and preprod
come after the model has been played and accepted.

## The design, as agreed on 2026-12-11 and refined on 2026-12-12

- **The board carries no trust.** An entry is an anonymous tip: information about an identifier,
  keyed by the hash of that identifier, posted by a Cardano key with a deposit. Its content is opaque
  to the board. An OOBI (a URL where the identifier's KEL is served) is one use of it, the one hunters
  read: they fetch what it points to, verify it themselves (KEL events and receipts are
  self-verifying) and ignore tips that do not check out. Nothing in the checkpoint
  machinery reads the board, and the board reads no checkpoint.
- **Minted tokens under the board's own policy, not a Singular registry.** Every entry is its own
  output at one script address; writers do not take turns on a shared output.
- **The token name is the full hash of the target**, with no suffix. Several tips about one target
  are several units of the same asset in different outputs; an entry is identified by its output.
  Hunters look a target up by the full asset name.
- **The writer is a plain Cardano key** named in the datum. It signs the mint, the update and the
  burn. There is no signed KERI introduction.
- **The chain checks only what it needs itself:** the writer key (to authorize) and the deposit
  (locked while the entry lives, split on burn). The datum is the writer key and the content; the
  chain does not interpret the content at all, nor check that it names the identifier whose hash is
  the token name. For an OOBI tip the content carries the target, the URL and a date, and the hunter
  checks them.
- **Minting is expensive:** the deposit is the price of an entry. It is one amount fixed when the
  board is deployed; it covers an entry output's minimum ADA, and a deployment with an odd amount is
  refused, so a burn always splits it into two equal halves.
- **Update is free for the writer:** the entry's output is spent and recreated at the board address
  with new content, signed by the writer key; the token and the deposit stay. The writer pays the
  fee and any extra minimum ADA longer content needs. The identifier a tip is about cannot change: it is the one whose hash is
  the token name, and the token stays. The content is never compared with it.
- **Burning is painful:** only the writer key burns; half the deposit is paid to the writer key, half
  goes to the treasury as the transaction's `treasury_donation` (Aiken stdlib
  `cardano/transaction.ak:77`).
- **Any identifier may be the subject of a tip**, witnesses included: a witness is listed with an
  ordinary entry whose target is the witness's identifier. There is no special witness kind.
- **The benefactor has no right whatsoever to write in the checkpoint.** The board is where anyone
  with a key and a deposit posts a tip; the checkpoint is untouched by it.

Precision taken from the ledger and the design, not added to them:

- A minting policy sees only its own transaction. It cannot see whether another entry for the same
  target already exists, so the board holds any number of tips per target, from one writer or many.
- The writer key and the token of an entry are fixed for its life (decided 2026-12-12): the key that
  minted it is the key that updates and burns it and receives the writer's half. The key is the lock on
  the deposit and on edits, not ownership; a writer that changes wallet burns the tip and posts it
  again.

## Requirements

| id | requirement |
|---|---|
| R1 | Minting is accepted only when each new output sits at the board address, holds one board token and exactly the deposit, and the writer key named in its datum signs the transaction. Several entries may be minted in one step. The token name and the content are not judged. |
| R2 | Updating an entry is accepted only when its writer key signs the transaction and the recreated output stays at the board address with the same token, the same writer key and the same deposit. The new content is not judged. |
| R3 | Burning an entry is accepted only when its writer key signs the transaction, the token is burned, half the deposit is paid to the writer key and the other half is the transaction's treasury donation. |
| R4 | A step never changes an entry it does not name. |
| R5 | Every refusal has a name. |
| R6 | The deposit is a parameter: any even amount fixed at deployment; an odd amount is refused at deployment. Every requirement holds for every accepted deposit. |

## Invariants

| name | fails when | holds when |
|---|---|---|
| entry written by its writer | an entry is minted, updated or burned without the signature of its writer key | every accepted step is signed by the writer key of each entry it touches |
| writer key and token fixed | an update changes an entry's writer key or token | they are unchanged |
| deposit kept while the entry lives | an entry is minted without exactly the deposit, or an update changes it | every live entry holds the deposit |
| burn splits the deposit | a burn pays the writer key more or less than half, pays the writer's half anywhere else, or gives the treasury less than half | the writer key and the treasury each receive half |
| only the writer updates and burns | an update or burn without the writer key's signature is accepted | it is refused |
| tip content not judged | the outcome of a mint or update depends on the content, or on whether it names the identifier whose hash is the token name | only the writer key, the token, the address and the deposit decide |
| many tips per target | a mint is refused because an entry with the same token name exists | it is accepted as its own output |
| other entries untouched | a step changes an entry it does not name | other entries are identical |
| no checkpoint read or changed | a board step reads or changes a checkpoint | the board's state and steps hold no checkpoint |
| deposit is even | a board is deployed with an odd deposit | the deployment is refused |

## Stories to play

1. A controller posts a tip for its own identifier with its agent URL.
2. A benefactor posts a tip for another identifier with a witness URL.
3. A writer posts three tips in one step.
4. The writer updates its tip with a new URL and date; token and deposit stay.
5. An update signed by another key is refused.
6. An update that changes the writer key, the token or the deposit is refused.
7. A tip whose content is not an OOBI at all (a malformed date, an unknown scheme, a target that does
   not match its token name, or free text) is accepted; the hunter ignores it.
8. A mint without the deposit is refused.
9. The writer burns its tip: half the deposit to the writer key, half to the treasury.
10. A burn signed by another key is refused.
11. A burn with the wrong split, or with the writer's half paid to another key, is refused.
12. Two tips about one target, from two writers, live side by side as two units of one asset;
    updating one leaves the other.
13. A witness is listed with an ordinary tip whose target is the witness's identifier.
14. A board deployed with an odd deposit is refused.
