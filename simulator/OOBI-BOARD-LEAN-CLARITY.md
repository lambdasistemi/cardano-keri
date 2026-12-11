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
| The step functions, the date grammar and instant, the writer authentication, the threshold and the refusal names | transcribed from `lean/CardanoKeri/OobiBoard.lean`, `OobiBoardDate.lean` and the repository's `Duplicity.lean` |
| The value of the token-name prefix | not in the model (it is opaque); the driver and the page use the first six characters of the target, a stand-in |
| The deposit of the stories | not in the model; two million lovelace, a free parameter the page lets the reader set (even values only) |
| Identifiers and OOBIs | real ones from the GLEIF Root, its delegator, the Cardano Foundation issuer and wallet, and a preprod witness; the page shows them as given |
| The keys and thresholds of the writers | numbers standing for the current keys of a checkpoint; the thresholds are examples (a count, a weighted pair, a two-of-three), not claims about those identifiers |
| The plain-language reasons of each refusal, the stories' prose, the money line | page text, checked against the refusal names of the Lean, never against a Lean string |
| The Cardano key a datum names under the second writer rule | a stand-in text derived from the writer |

## Decisions the Lean did not make, and what was done

1. **Entry identity.** An entry is addressed by its own identity, allocated from a counter on
   the board, kept through an update and never given again after a burn. On chain an update
   spends the output and recreates it under another output reference; the model keeps the
   entry's identity across it and does not state the new reference.
2. **Several outputs in one mint** are checked in order and the first refusal names the step;
   the whole mint is all or nothing. A mint of no output is refused.
3. **The deposit is exact.** An output pays the deposit, no more. Extra minimum ADA is outside
   the model. An update keeps the entry's deposit.
4. **The deposit is even.** How an odd deposit splits on a burn is not decided, so no parameter
   record has one; the page refuses to take one.
5. **Writer authentication under the introduction rule** is a threshold of the writer's
   checkpoint satisfied by the keys whose signature over the datum is present, as the
   repository's `Threshold.satisfied` evaluates it: a count, or weights that must total one.
   A key counts once. For an update the datum checked is the new one; the target, writer and
   named key are fixed.
6. **Writer authentication under the named-key rule** is the signature of the Cardano key the
   datum names, on the transaction. Nothing ties that key to the target's checkpoint, so the
   rule lets a named key publish for a target that has no checkpoint, including a target equal
   to the writer. This is switch behaviour and is carried as an open question.
7. **A burn** observes four things: the board token is burned, the transaction's treasury
   donation, the amount paid to the writer and the destination of that payment. The treasury
   half paid as an ordinary output is not a donation and is refused. The deposit is split in
   half; the writer's half goes to a single named destination.
8. **The writer's authorization of a burn** under the introduction rule is a signature over a
   withdrawal message: the entry's identity, the date its datum holds at that moment and the
   destination of the writer's half. It is a different message from the datum that published
   the entry, so the publication evidence never authorizes a burn, and a withdrawal signed
   before an update does not survive it. Under the named-key rule the named key signs the burn
   transaction. This encoding is a model choice. Where the writer's half goes under the
   introduction rule is an open question; the destination is one field, so the answer is local.
9. **Witness address records** are an entry kind, off by default. Their target and writer are
   the witness's identifier and the witness's own signature on the record is the only
   authority; anyone may post it, and it updates only with a later date and the witness's
   signature. Their token name starts with the ordinary prefix of the witness identifier, which
   may not be the layout the witness-record design settles on. Burning one is refused with its
   own name until the question of who may burn it is answered.
10. **The writers' view** (identifier, current keys, threshold, live) is read by every board
    step and written by none. An environment move books, rotates or retires a writer. The view
    holds only checkpoints the registry would admit: a non-empty roster of distinct keys with a
    threshold well formed for it (`onchain/lib/cardano_keri/checkpoint/threshold.ak`,
    `well_formed`). Booking or rotating to anything else is refused with a name.
11. **Guard order.** A mint checks the switch, the token prefix, the date, the deposit, the
    board address and the writer, in that order; an update checks the kind, token, target,
    writer, date, deposit, board address, writer authentication and finally the later instant;
    a burn checks the kind, the token, the writer's authorization and the two payments.
12. **Dates.** The accepted form is the one of the earlier witness board: six fraction digits,
    an upper-case `T` and a numeric offset. A trailing `Z` and the leap second are not in it.

## Where prose and definition could part

- The specification says "the writer is authenticated"; the Lean names the rule and the
  evidence it reads, and the page says which signatures are present.
- The specification says burning splits the deposit "in half"; the Lean needs the amounts the
  transaction pays, and the page asks for them.
- The specification says "update is free"; nothing in the model charges for it (the writer
  pays the fee outside the model).

## What the page checks about itself

Every theorem of `OobiBoardGoals.lean` has one executable row. Fifty rows quantify over the
steps of the corpus; sixteen concern the date, the examples and the refusal names. Each is
exhibited by at least one story or grid step, holds on every cell of the Lean corpus and goes red
on a fabricated violation. The rows and the model were written by one author; the oracles of the
rows (for instance the independent re-statement of "authenticated") are a second statement of
the same rule, not an independent derivation of it.
