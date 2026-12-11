# Design note: where the board lives and how it binds to Singular (#720)

## Where the board lives

**In a Singular registry of its own, beside the identity registry, not inside it.**

- Its keys are witness public keys, not identifiers. A witness that serves several identifiers
  (every GLEIF Root witness does) has one entry, read by every identifier that lists it.
- It shares no state with the identity registry or the checkpoints. An entry needs no checkpoint
  to be checked: the key in the entry verifies the record in the entry.
- One board per deployment. A reader finds it the way it finds any Singular registry: by its
  locator.

## How it binds to Singular (design E)

The board is built on Singular's design E (singular #856), which cardano-keri adopts in
#698 / PR 704. Design E is what lets a second application stand beside KERI's without either
rebuilding the other's script bytes: the state script takes no parameter, the state token name
commits to the application, and the locator records the seed and the application.

| board step | Singular shape | what the board's application adds |
|---|---|---|
| create the board | genesis: state token `State { seed, application }`, locator, the application's configuration token minted once | nothing beyond the reference application (`open-datum`) |
| enter a witness | a registration booking, then Singular's fold, which delivers the held entry | at booking, the application mint checks the record: signature against the key, `eid` is the key's identifier, `dt` well-formed |
| keep the record | the held entry's datum (`live control payload`); the payload is the signed record | — |
| update a witness | a live update: the held entry is spent and recreated at the application with the same assets | the spend checks the new record as at booking, and that its instant is later than the current one; the controller's signature that `open-datum` asks for is replaced by the witness's signature on the record |
| read | Singular's reader: locator, configuration, then entries by asset | the reader can re-verify each record against its key without trusting anyone |

Consequences, all within the constitution:

- **The folder stays ignorant of KERI** (principle XII). It folds board bookings as it folds any
  Singular registration; the record was validated at booking.
- **The update needs no fold.** The registry's root records which keys are on the board; the
  record lives in the entry's datum, so changing it does not touch the root.
- **Nothing passes between roles off chain.** Whoever posts an update posts a record the witness
  signed; the signature is the authority, not the poster.

## The Lean model in this phase

The board model is self-contained: it states the board's own machine (enter, update under BADA,
the refusals) and the date comparison, and imports nothing from Singular. Binding it to Singular's
model (registration booking, fold, live update) is stated when the Singular pin moves to design E
with PR 704, so that the repository never carries two Singular pins.

The signature check is a premise the model takes as evidence (what the validator verifies over
bytes); the model does not restate Ed25519. The date comparison is computed in the model: the
text is parsed, the offset applied, and instants compared.

## Open questions

1. **One record per witness, or one per witness and scheme.** KERI keeps a record per witness and
   scheme and applies BADA per pair. Every observed witness publishes `http` and `tcp` records,
   most with the same `dt`. With one record per witness, the second is refused as "same instant",
   so the board shows one scheme per witness, picked by whoever books first.
2. **Which `dt` texts are well-formed.** The protocol's example form only (six fraction digits,
   numeric offset), or more of RFC-3339 (`Z`, lower case, other fraction lengths, a leap second).
3. **Who owns an entry's deposit, and whether an entry can be removed.** A Singular registration
   names a controller, a deposit and a refund address, and Singular can terminate an entry. The
   agreed design names entering and updating only.

## Not decided here

On-chain and off-chain code, generated vectors from the observed records, measured cost per entry
and per update, and the preprod journey come after the model has been played.
