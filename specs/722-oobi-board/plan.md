# The OOBI board: where it lives and what the model covers (#722)

## Where the board lives

The board is a minting policy of its own and one holding script address, beside the identity
registry and not inside it. An entry is one output at the board address holding one board token
and the deposit, with an inline datum (target, OOBI, writer key, date).

| board step | on chain | what is checked there |
|---|---|---|
| mint | the board policy mints one or more tokens; each goes to the board address with its datum and the deposit | token name starts with the hash of the datum's target; the writer key in the datum signs; date well-formed; deposit present; output at the board address |
| update | the entry's output is spent by the holding script and recreated at the same address | the writer key signs; target, writer key and token unchanged; same deposit; new date strictly later as an instant |
| burn | the entry's output is spent and its token burned by the board policy | the writer key signs; half the deposit paid to the writer key; the other half as the transaction's `treasury_donation` |
| read | a prefix query on the board policy for a target's hash, or one address query for every change since a block height | nothing: a hunter checks what an OOBI serves against the checkpoint |

The board never spends, reads or changes a checkpoint: the writer is a Cardano key named in the
datum, checked by the transaction's signatures.

## Departure from Singular (principle XIII)

Principle XIII asks that a difference from Singular be a decision recorded with its reason. The
board is not a Singular registry, for the reasons the design gives:

- **Hunters store every entry and rank them**, so the one-entry-per-key uniqueness that a Singular
  registry provides is not needed. Several entries for one (target, writer) pair are harmless: a
  hunter keeps them all and ranks what each OOBI serves.
- **The board's own token names make discovery a prefix query.** A token name that starts with a
  hash of the target lets one query find every entry for a target, with no list of writers.
- **Writers do not take turns on a shared output.** A Singular registry serializes bookings through
  its fold; each board entry is its own output, minted, updated and burned by its writer alone, so
  writers never contend.

What stays consistent with Singular: the wallet, the ledger-provider interface, and the rules for
time and settlement used by the commands that will write and read the board. Only the registry,
its fold and its uniqueness are not used.

## What the Lean model covers

- The board state: a finite collection of entries, each with its token name, datum and deposit.
- The steps mint (one or many), update and burn, with a named refusal for every failed check.
- The token-name prefix rule as a function of the target (the hash is a parameter of the model,
  never restated as bytes).
- The date rule: the accepted date text, the instant it denotes, and the comparison of instants.
- Writer authentication: the Cardano key named in the datum signs the transaction. The signature
  check is an evidence premise: the model records that it passed, never restates Ed25519.
- The deposit as a deployment parameter (one even amount per board), and its split on burn.
- Witness address records as an optional entry kind, off by default.

## What the Lean model does not cover

- The bytes: CBOR datums, token-name encoding, the hash function, signatures.
- Minimum ADA and fees. That the deposit covers an entry output's minimum ADA is a condition on
  the deployment, outside the model. The writer pays the fee and any extra minimum ADA a longer URL needs; the
  model treats an entry's value as its deposit.
- What an OOBI serves, and the hunter's ranking. These are off chain and are checked against the
  checkpoint by the hunter.
- The identity registry and its checkpoints.

## Open points

One point is open, modelled as a switch of the simulator and a parameter of the model: whether a
witness's own signed address record is a kind of entry that anyone may post.

Decided 2026-12-12: the writer is a plain Cardano key named in the datum; the deposit is one even
amount fixed at deployment; an entry may name any identifier, and the board reads no checkpoint.
