# The tip board: where it lives and what the model covers (#722)

## Where the tip board lives

The tip board is one minting policy, beside the identity registry and not inside it. There is no
holding script. A tip is an output in its holder's own wallet holding one tip asset, whose name is
the full hash of the target identifier, with the tip's opaque content as its inline datum (for an
OOBI tip: target, URL, date).

| step | on chain | what is checked there |
|---|---|---|
| post | the tip board policy mints one or more tip assets | the transaction's `treasury_donation` is at least the fee for each tip asset minted |
| edit | an ordinary wallet transaction recreates the output with a new datum | nothing by the tip board; the ledger requires the holder's authorization to spend |
| hand over | an ordinary wallet transaction sends the output to another wallet | nothing by the tip board; the ledger requires the holder's authorization |
| burn | the policy burns the tip asset | nothing beyond the ledger's spending rule; any holder may burn |
| read | an asset query for the full hash of a target, or a policy query for every tip | nothing: a hunter fetches what a tip points to, verifies it, and ignores bad tips |

The tip board never spends, reads or changes a checkpoint, and nothing in the checkpoint machinery
reads it. The chain does not interpret the content, or check that it names the identifier whose hash
is the asset name.

## Departure from Singular (principle XIII)

Principle XIII asks that a difference from Singular be a decision recorded with its reason. The tip
board is not a Singular registry, for the reasons the design gives:

- **The tip board carries no trust.** A tip is an unverified claim that a hunter checks against what
  it fetches, so the uniqueness and ordering a Singular registry provides buy nothing. Several tips
  about one target are harmless: a hunter reads them all and ignores the bad ones.
- **The asset name makes discovery one asset query.** The full hash of the target as the asset name
  lets one query find every tip about a target, with no list of writers.
- **Writers do not take turns on a shared output.** A Singular registry serializes bookings through
  its fold; each tip is its holder's own output.

What stays consistent with Singular: the wallet, the ledger-provider interface, and the rules for
time and settlement used by the commands that will write and read the tip board. Only the registry,
its fold and its uniqueness are not used.

## What the Lean model covers

- The state: a finite collection of tips, each identified by its output, with its holder, asset name
  and content.
- The steps post (one or many), edit, hand over and burn, with a named refusal for every failed check.
- The asset name and the content as opaque values the tip board stores and never judges.
- The fee as a deployment parameter, and the treasury donation a post must carry.
- The holder's authorization as an evidence premise: the model records that the ledger's spending
  check passed, never restates signatures.

## What the Lean model does not cover

- The bytes: CBOR datums, asset-name encoding, the hash function, signatures.
- Minimum ADA and transaction fees.
- Wallet outputs that bundle several tip asset units, or hold one without an inline datum: the
  policy cannot prevent them.
- What the content means (an OOBI's URL, target and date), what a URL serves, and how a hunter
  discovers, reads and ranks tips. These are off chain and outside the tip board's design.
- The identity registry and its checkpoints.

## Decisions

- 2026-12-11: minted tokens under the board's own policy, not a Singular registry.
- 2026-12-12: the board carries no trust; any identifier may be a target and no checkpoint is read;
  the asset name is the full hash of the target; the content is opaque, an OOBI being one use of it;
  witnesses are listed with ordinary tips; the board is the tip board and its token the tip asset;
  posting donates a fee fixed at deployment to the treasury; a tip lives in its holder's wallet with
  no holding script; editing, handing over and burning are the holder's acts; there is no deposit.
