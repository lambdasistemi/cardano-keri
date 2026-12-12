# The OOBI board: what the Lean left open

One author wrote the model, the statements and the simulator. The measurement this record
normally makes, what a simulator built from the Lean alone has to guess, is therefore void
here: nothing below shows what the Lean carries to a reader who never saw the design. What the
record still holds is every decision the Lean did not make for the simulator, every place where
a sentence of the specification and a definition could part, and every value the model leaves
free.

## Where each thing comes from

| What the page uses | Source |
| --- | --- |
| The step functions, the date grammar and instant, the writer check and the refusal names | transcribed from `lean/CardanoKeri/OobiBoard.lean` and `OobiBoardDate.lean` |
| The value of the token-name prefix | not in the model (it is opaque); the driver and the page use the first six characters of the target, a stand-in |
| The deposit of the stories | the deployment's one even amount, not in the model's behaviour; two million lovelace, a parameter the page lets the reader set (even values only) |
| Identifiers and OOBIs | real ones from the GLEIF Root, its delegator, the Cardano Foundation issuer and wallet, and a preprod witness; the page shows them as given |
| The writer keys | stand-in texts shaped like payment key hashes (the first 56 hex characters of a hash of a label); no claim that any real identifier is controlled by such a key |
| The plain-language reasons of each refusal, the stories' prose, the money line | page text, checked against the refusal names of the Lean, never against a Lean string |

## Decided and carried as such

- **The writer is a plain Cardano key** named in the datum. It signs the mint, the update and
  the burn, and the writer's half of a burn is paid to it. No KERI introduction, no checkpoint
  and no rotation exist in the model.
- **An entry may name any identifier.** The board reads no checkpoint, the target's included. An
  entry claims only that its writer key says the identifier's KEL is served at the URL. The model
  accepts any target; the only conditions on it are the token-name prefix and the writer key's
  signature.
- **The deposit** is one even amount fixed when the board is deployed; a deployment with an odd
  amount is refused, so a burn always splits into two equal halves. That the deposit covers an
  entry output's minimum ADA is a condition of the deployment, outside the model. The page keeps
  a control for "the deployment's deposit" and refuses an odd amount.
- **No checkpoint changes** holds by construction: no checkpoint appears in the board's state,
  in `stepFn` or in any definition it uses. It has no theorem of its own; the goals file says so.

## Still open

- **Witness address records as an entry kind**, off by default. A record is authorized by the
  witness's own signature on it instead of a writer key; anyone may post it; it updates only
  with a later date and the witness's signature; its burn is refused with its own name until the
  question of who may burn it is answered.

## Decisions the Lean did not make, and what was done

1. **Entry identity.** An entry is addressed by its own identity, allocated from a counter on
   the board, kept through an update and never given again after a burn. On chain an update
   spends the output and recreates it under another output reference; the model keeps the
   entry's identity across it and does not state the new reference.
2. **Several outputs in one mint** are checked in order and the first refusal names the step;
   the whole mint is all or nothing. A mint of no output is refused.
3. **The deposit is exact.** An output pays the deposit, no more. An update keeps the entry's
   deposit.
4. **A signature belongs to one transaction.** The evidence of a step is the signatures of that
   transaction. The page and the stories give each step its own evidence; a signature of an
   earlier step does not carry over.
5. **A burn** observes four things: the board token is burned, the transaction's treasury
   donation, the amount paid as the writer's half and the key whose payment credential that
   output carries. The treasury half paid as an ordinary output is not a donation and is
   refused. The deposit is split in half; the writer's half goes to the writer key and to no
   other key.
6. **Witness address records** carry the witness's identifier in the datum's writer field
   (target and writer are equal), so one datum type serves both kinds. Their token name starts
   with the ordinary prefix of the witness identifier, which may not be the layout the
   witness-record design settles on.
7. **Guard order.** A mint checks the switch, the token prefix, the date, the deposit, the board
   address and the writer, in that order; an update checks the kind, token, target, writer key,
   date, deposit, board address, the signature and finally the later instant; a burn checks the
   kind, the token, the signature, the donation, the writer's amount and the writer's
   destination. A burn that is wrong in two ways is refused for the first.
8. **Dates.** The accepted form is the one of the earlier witness board: six fraction digits,
   an upper-case `T` and a numeric offset. A trailing `Z` and the leap second are not in it.

## Where prose and definition could part

- The specification says "the writer key signs"; the Lean reads the key among the signatures of
  the transaction, and the page lets the reader choose who signs, including a typed key.
- The specification says burning splits the deposit "in half" with the writer's half "paid to
  that key"; the Lean needs the amounts the transaction pays and the key that receives the
  writer's half, and the page asks for them.
- The specification says "update is free"; nothing in the model charges for it (the writer
  pays the fee outside the model).

## What the page checks about itself

Every theorem of `OobiBoardGoals.lean` has one executable row. Forty-seven rows quantify over
the steps of the corpus; eleven concern the date, the examples and the refusal names. Each is
exhibited by at least one story or grid step, holds on every cell of the Lean corpus and goes red
on a fabricated violation. The rows and the model were written by one author; the oracles of the
rows (for instance the independent re-statement of "authenticated") are a second statement of
the same rule, not an independent derivation of it.
