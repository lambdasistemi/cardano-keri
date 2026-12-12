# The tip board: tips about identifiers, on chain (#722)

Model position: **Outside → Inside.** The Lean model is silent about tips today. This change states
the tip board in Lean first and builds the simulator page from that model. The minting policy,
`ckeri` commands, vectors and preprod come after the model has been played and accepted.

## The design, as agreed on 2026-12-11 and refined on 2026-12-12

- **The tip board carries no trust.** A tip is information about an identifier, keyed by the hash of
  that identifier. Its content is opaque to the board. An OOBI (a URL where the identifier's KEL is
  served, with a date) is one use of it, the one hunters read: they fetch what it points to, verify it
  themselves (KEL events and receipts are self-verifying) and ignore tips that do not check out.
  Nothing in the checkpoint machinery reads the tip board, and the tip board reads no checkpoint.
- **A tip asset is minted under the tip board's own policy**, not a Singular registry. Its name is
  the full hash of the target identifier, with no suffix. Several tips about one target are several
  units of one asset, in different outputs. Hunters look a target up by the full asset name.
- **Posting costs a fee.** The policy mints tip assets only when the transaction donates the posting
  fee to the treasury (`treasury_donation`, Aiken stdlib `cardano/transaction.ak:77`). The fee is
  fixed when the tip board is deployed. There is no deposit and no refund.
- **A tip lives in its holder's own wallet**, as the inline datum of the output holding the tip
  asset. There is no holding script.
- **Editing** is an ordinary wallet transaction that recreates the output with a new datum; no
  script runs.
- **Removing:** the policy lets whoever holds a tip asset burn it. Nothing is split; the holder keeps
  the output's minimum ADA, as with any output.
- **Whoever holds the asset controls the tip.** Sending it to another wallet hands it over, which is
  harmless: the tip claims nothing about who posted it.
- **The chain checks nothing in the datum**, nor that the content names the identifier whose hash is
  the asset name. The hunter checks what it reads.
- **Any identifier may be the subject of a tip**, witnesses included: a witness is listed with an
  ordinary tip about the witness's identifier.
- **The benefactor has no right whatsoever to write in the checkpoint.** The tip board is where
  anyone who pays the fee posts a tip; the checkpoint is untouched by it.

Precision taken from the ledger and the design, not added to them:

- A minting policy sees only its own transaction. It cannot see whether a tip about the same target
  already exists, so any number of tips per target can live at once.
- Spending an output needs its owner's authorization; that is the ledger's rule, not the policy's.
  It is what makes editing, handing over and burning a holder's acts.
- The policy runs only when tip assets are minted or burned. It cannot make a tip asset stay alone in
  its output or keep an inline datum: a holder's wallet may bundle several units in one output or
  drop the datum. The model covers tips as posted, one unit in one output with its content; other
  output shapes are outside its guarantees. What the chain does guarantee is that every unit was
  paid for. How a hunter discovers, reads and ranks tips is the hunter's business, outside the
  tip board's design.

## Requirements

| id | requirement |
|---|---|
| R1 | Posting is accepted only when the transaction's treasury donation is at least the fee for each tip asset it mints. Several tips may be posted in one step. The asset name, where the asset goes and the content are not judged. |
| R2 | Editing, handing over and burning a tip are accepted only when its holder authorizes the transaction. Editing may set any content; handing over may name any wallet; burning removes the tip and returns nothing beyond the output's own value. |
| R3 | A step never changes a tip it does not name. |
| R4 | Every refusal has a name. |
| R5 | The fee is a parameter fixed at deployment, and every requirement holds for every fee. |

## Invariants

| name | fails when | holds when |
|---|---|---|
| posting pays the fee | a post is accepted whose treasury donation is below the fee times the number of tip assets minted | the post is refused |
| every tip asset paid for | the live tip asset units exceed the units posted with their fees, or a burn removes a tip without burning its asset | each posted tip mints one unit and pays one fee; each burn removes one tip and one unit |
| tip content not judged | the outcome of a post or an edit depends on the content, or on whether it names the identifier whose hash is the asset name | only the fee, the donation and the holder's authorization decide |
| many tips per target | a post is refused because a tip asset with the same name exists | it is accepted as its own output |
| only the holder edits, hands over or burns | an edit, hand-over or burn without the holder's authorization is accepted | it is refused |
| a hand-over moves control | after a hand-over the old holder can still edit or burn the tip, or the new one cannot | control follows the asset |
| burning returns no fee | a burn pays anything beyond the output's own value back, or needs a donation | the holder keeps the output's value; nothing else moves |
| other tips untouched | a step changes a tip it does not name | other tips are identical |
| no checkpoint read or changed | a tip board step reads or changes a checkpoint | the tip board's state and steps hold no checkpoint |

## Stories to play

1. A controller posts a tip about its own identifier with its agent OOBI, paying the fee.
2. A benefactor posts a tip about another identifier with a witness OOBI.
3. A writer posts three tips in one transaction, donating three fees.
4. A post whose donation is below the fee is refused.
5. A post of three tips donating two fees is refused.
6. The holder edits its tip's content.
7. An edit by anyone but the holder is refused.
8. A tip whose content is not an OOBI at all (a malformed date, an unknown scheme, a target that does
   not match its asset name, or free text) is accepted; the hunter ignores it.
9. The holder hands its tip to another wallet; the new holder edits it and the old one cannot.
10. The holder burns its tip; it keeps the output's value and gets no fee back.
11. A burn by anyone but the holder is refused.
12. Two tips about one target, from two holders, live side by side as two units of one asset;
    editing one leaves the other.
13. A witness is listed with an ordinary tip about the witness's identifier.
