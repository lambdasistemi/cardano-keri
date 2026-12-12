# The OOBI board: where it lives and what the model covers (#722)

## Where the board lives

The board is a minting policy of its own and one holding script address, beside the identity
registry and not inside it. An entry is one output at the board address holding one board token,
whose name is the full hash of the target, and the deposit, with an inline datum: the writer key
and opaque content (for an OOBI tip: target, URL, date).

| board step | on chain | what is checked there |
|---|---|---|
| mint | the board policy mints one or more tokens; each goes to the board address with its datum and the deposit | each output at the board address with one board token and exactly the deposit; the writer key in each datum signs |
| update | the entry's output is spent by the holding script and recreated at the same address with a new datum | the stored writer key signs; same token, same writer key, same deposit, same address; the content may change |
| burn | the entry's output is spent and its token burned by the board policy | the stored writer key signs; half the deposit paid to the writer key; the other half as the transaction's `treasury_donation` |
| read | an asset query for the full hash of a target, or one address query for every change since a block height | nothing: a hunter fetches what a tip points to, verifies it, and ignores bad tips |

The board never spends, reads or changes a checkpoint, and nothing in the checkpoint machinery
reads the board. The chain does not interpret the content, or check that it names the identifier
whose hash is the token name.

## Departure from Singular (principle XIII)

Principle XIII asks that a difference from Singular be a decision recorded with its reason. The
board is not a Singular registry, for the reasons the design gives:

- **The board carries no trust.** A tip is an unverified claim that a hunter checks against what it
  fetches, so the uniqueness and ordering a Singular registry provides buy nothing. Several tips for
  one target are harmless: a hunter fetches them all and ignores the bad ones.
- **The token name makes discovery one asset query.** The full hash of the target as the token name
  lets one query find every tip about a target, with no list of writers.
- **Writers do not take turns on a shared output.** A Singular registry serializes bookings through
  its fold; each tip is its own output, minted, updated and burned by its writer alone.

What stays consistent with Singular: the wallet, the ledger-provider interface, and the rules for
time and settlement used by the commands that will write and read the board. Only the registry,
its fold and its uniqueness are not used.

## What the Lean model covers

- The board state: a finite collection of entries, each identified by its output, with its token
  name, datum and deposit.
- The steps mint (one or many), update and burn, with a named refusal for every failed check.
- The token name and the datum's content as opaque values the board stores and never judges.
- Writer authentication: the Cardano key named in the datum signs the transaction. The signature
  check is an evidence premise: the model records that it passed, never restates Ed25519.
- The deposit as a deployment parameter (one even amount per board), and its split on burn.

## What the Lean model does not cover

- The bytes: CBOR datums, token-name encoding, the hash function, signatures.
- Minimum ADA and fees. That the deposit covers an entry output's minimum ADA is a condition on
  the deployment, outside the model.
- What the content means (an OOBI's URL, target and date), what a URL serves, and the hunter's
  checks. These are off chain.
- The identity registry and its checkpoints.

## Decisions

- 2026-12-11: minted tokens under the board's own policy; an entry per (target, writer); deposit
  split on burn between the writer and the treasury.
- 2026-12-12: the writer is a plain Cardano key named in the datum; the deposit is one even amount
  fixed at deployment; any identifier may be a target, and the board reads no checkpoint; the board
  is an anonymous tip line: the token name is the full hash of the target, and the chain checks only
  the writer key and the deposit; witnesses are listed with ordinary entries; a tip's content is
  opaque to the board, and an OOBI is one use of it.
