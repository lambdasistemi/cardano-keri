# Exact consumer identity

Singular defines the [public registry wire types](https://lambdasistemi.github.io/singular/docs/offchain-wire-types/). The checks below bind a KERI identifier and its checkpoint to one particular registry.

A relying contract wants Alice's eligible checkpoint in one chosen registry.
A valid checkpoint elsewhere must not authorize its payment. The reviewed
model makes that choice explicit before it examines a candidate holding.

## Identity and authority

The model binds to the public Singular revision
[`d69ab005c3b710aeebf033d3c5cd08c56feb5643`](https://github.com/lambdasistemi/singular/tree/d69ab005c3b710aeebf033d3c5cd08c56feb5643).
It imports the actual
[application-held identity declarations](https://github.com/lambdasistemi/singular/blob/d69ab005c3b710aeebf033d3c5cd08c56feb5643/models/singular-application-held/lean/SingularApplicationHeld/Core.lean)
from that same pinned tree. This nested model coexists with Singular's reduced
economic model; importing it does not establish a production implementation.

```mermaid
flowchart TD
  S["Seed, application and release<br/>state policy"] -->|derive State asset| R["Registry asset"]
  R -->|add encoded AID key| A["Active preimage"]
  A -->|selected codec and hash| H["Representative asset"]
```

`stateAsset` returns the release's state policy and the hash of the encoded
State preimage containing the creation seed and the application's policy. `activeAsset` uses that full
registry asset and the encoded AID key in its Active preimage. The active
asset's policy is the registry's policy. These are the imported functions,
not a second naming algorithm copied into KERI.

The checkpoint validator recognises a checkpoint the same way: the spent input
holds exactly one representative asset, the active asset of the validator's
registry and the datum's identifier, and every successor holds that asset
again; no arm of the validator mints or burns it.

The consumer definitions live in `CardanoKeri.ConsumerIdentity`; their exact
source identities and theorem statements are recorded in the repository's
consumer bindings and theorem-story ledger. The preserved custody baseline is
KERI revision `ff78b1c0d87a29d2f856cb32f1261591f84831db`.
All existing lifecycle eligibility, custody and economic contracts remain in
force. The new holding predicate adds identity and observation requirements.

| Choice | Alternative excluded | Reason |
|---|---|---|
| Independently fixed context | Let the candidate select its registry or release | Self-consistency does not authenticate the intended identity |
| Imported complete State and Active identities | Treat the reduced model's raw key or registry label as the asset name | The two representations have different purposes |
| Explicit finite codec and collision premises | Assume a finite cryptographic hash is globally injective | Separation claims need stated, bounded assumptions |
| Actual economic fold plus identity fold | Replace economic routing with the identity-only fold | The identity fold does not route request money |
| Preserved state eligibility inside the holding check | Treat any retained token or active leaf as consumable | Convicted holdings must refuse |

## The bounded registration bridge

The connected model begins at actual genesis and executes both folds. It
never starts by declaring that a final holding is valid.

```mermaid
flowchart TD
  G["Imported genesis"] -->|then| B["Actual booking"]
  B -->|then| F["Economic fold"]
  F -->|then| I["Identity fold"]
  I -->|compare both| J["Identity, datum<br/>and money agreement"]
  J -->|receipt and origin| C["Checkpoint registration"]
  C -->|initial holding| T["Treasury eligibility"]
```

`createRegistry` checks configuration correspondence and actual imported
genesis. `registerJoint` executes booking, the preserved economic fold, the
full-identity fold and Checkpoint registration. It checks the selected
outputs' key, reference, credential, datum, quantity, deposit and trie
mapping, then constructs the stored registration origin.

`moneyAgreementB` compares complete spent references, input reference/value
pairs, ordered output amounts, fee, donation and validity interval between
the two fold observations. The bridge also requires the registry's deposit to be
the checkpoint's deposit plus freeze bond, and the declared carrier to be exactly
the lovelace the registered checkpoint holds, so the initial pool is what the
carrier holds above the minimum ADA, the deposit and the freeze bond (see [the
checkpoint output's value](#the-checkpoint-outputs-value)).

The proofs establish inversion, completeness under the explicit component
premises, delivered-origin correspondence and preservation of the old
eligibility predicate. The connected fixture continues through all four
rotation branches, freeze and recovery, poison and clearing, concrete
conviction, booking and matching completion. It executes a
full-identity terminal fold against the same state reference and money
observations. A valid foreign request cannot complete the stored pending
request; a mixed fold that consumes that request can.

## What the interpretation must establish

The byte interpretation supplies a codec, a hash, an AID-to-key function and a
release-indexed datum decoder. The full interpretation also gives the registry
and checkpoint terms for each published release. A booker and a consumer running
the same release for the same registry use the same terms. The finite separation
theorems expose the
codec and collision premises in their types. Distinct AID labels do not
imply distinct encoded keys without a corresponding mapping premise.

The executable corpus publishes its finite preimage tables and checks every
pair in the declared domain. Constant codecs, constant hashes and a constant
reduced-registry map fail their respective premises. These controls use a
fixture codec and hash; the concrete bytes follow in the next section.

| Boundary still owed | Effect on a real consumer |
|---|---|
| Hash collision freedom | Rely on BLAKE2b-256 having no collision over the identity domain; this is assumed, not proved |
| Published scripts | Bind actual policy application and script hashes to an authenticated release manifest |
| Network, release and checkpoint credential resolution | Obtain them independently; missing or conflicting evidence refuses |
| Physical value | Read the premium pool from the output's value and require at least the minimum ADA, the deposit and the freeze bond the datum says are held (see [the checkpoint output's value](#the-checkpoint-outputs-value)); the validator in the source tree checks the amounts through `onchain/lib/cardano_keri/checkpoint/value.ak` (`with_value` and `held_value`, used in `checkpoint_register.ak`; issue [#339](https://github.com/lambdasistemi/cardano-keri/issues/339), closed), separately from the consumer predicate |
| Current reference and holding movement | Verify current unspentness and observation fidelity; registration Origin is immutable metadata |
| Reduced registry identifier | Establish the explicit finite faithful mapping when separation relies on that representation |
| Discovery and settlement | Do not infer absence or terminality from an empty lookup or a provider failure; [what a reader answers](#what-a-reader-answers-about-an-identifier) states which evidence decides each |

`realizesState` checks the credential, representative quantity, decoded AID and
datum facts, and the output's lovelace: the decoded state is compared with the
intended state, both with the pool set to zero, because the pool is an amount
held in the value and not a fact in the datum; the lovelace must be exactly
what the intended state holds. It has no current-reference or unspentness check. Local fixture
observations are explicitly selected model interpretations, not a production
observer. No checkpoint expiry or renewal behavior is supplied by the model.

## The concrete bytes

The model declares one concrete interpretation in
`CardanoKeri.ConsumerIdentity.Bytes`. The registry key of an AID is the
AID's qualified CESR text bytes. The codec is the Plutus Data serialisation of
the `Preimage` type in Singular's
[`singular_state/preimage` module](https://github.com/lambdasistemi/singular/blob/d69ab005c3b710aeebf033d3c5cd08c56feb5643/onchain/lib/singular_state/preimage.ak)
at the pinned revision. The hash is BLAKE2b-256, as in that module. The datum
decoder is declared in [the checkpoint datum](#the-checkpoint-datum).

The upstream model carries byte strings such as transaction ids, policies,
asset names and keys as natural numbers. Each such field carries its bytes
through a bijective base-256 numeral, so empty strings and leading zero bytes
keep their identity. Output indices and deposits are plain integers.

| Premise of the consumer statements | Status for the concrete bytes |
|---|---|
| Finite encoding over the identity domain | Proved for every pair of contexts: reading the serialisation back recovers the seed, the registry and the key |
| Finite collision freedom over the identity domain | Reduced to BLAKE2b-256 having no collision over the same four preimages, which stays an explicit assumption |
| Distinct AIDs have distinct keys | Proved: the key is the AID's CESR text, so equal keys mean equal AIDs |

A 256-bit digest of inputs of any length cannot be injective, so no proof of
collision freedom exists; the statements name the assumption in their types.
With it, the theorems for different AIDs, different seeds and a rival seed's
registry hold for the concrete bytes.

The [vector table](https://github.com/lambdasistemi/cardano-keri/blob/a17ab42a1482b6515406a361dedfb4297c69ac04/lean/consumer-identity-vectors.json)
lists, for each state policy, seed and AID, the key, both serialised
preimages, both names and the representative asset a genuine holding
carries. The Lean emits the table and checks the committed copy. Each row runs
the consumer predicate: the committed asset is accepted, and a changed state
policy, transaction id, output index, AID or asset name is refused. Changing
any committed field of the table fails the check. The same code reproduces
every preimage and name of Singular's own table at the pinned revision,
across its five roles.

These checks cover the listed inputs only. The registration approval role
splices an already serialised holding address and is outside the consumer
statements. The Aiken consumer predicate reproduces the table, as described
in [the concrete identity bytes in Aiken](#the-concrete-identity-bytes-in-aiken).

## The checkpoint datum

A contract author holds a candidate checkpoint output with an inline datum.
The consumer must read that datum exactly as the checkpoint writes it: which
AID it belongs to, whether it is live or awaiting termination, whether it is
poisoned, whether its bond is frozen and when it was born. A datum that does
not have that shape is refused. The model declares this datum, version 2, in
`CardanoKeri.CheckpointDatum`, together with the decoder the consumer runs.

```mermaid
flowchart LR
  D["CheckpointDatum<br/>V2 = constructor 1"] -->|form 0| L["Live: aid, sn, epoch,<br/>poisoned, frozen, born_at,<br/>refund_to, topped_up, keys"]
  D -->|form 1| P["CheckpointConvicted:<br/>aid, sn, epoch"]
  L -->|decoder| S["checkpointLive state,<br/>pool set to zero"]
  P -->|decoder| T["checkpointConvicted state"]
  O["version 1 or any<br/>other shape"] -->|decoder| R["refused"]
  S -->|consumer| V{"unpoisoned, unfrozen,<br/>born_at + W ≤ now?"}
  V -->|yes| A["accepted"]
  V -->|no| R
  T -->|consumer| R
```

Version 1, constructor 0, is the layout the earlier deployed checkpoint validator wrote.
It carries keys, thresholds, witnesses and counters, but no poison, no freeze,
no birth slot and no convicted form, so a poisoned checkpoint and a
clean one would be byte-identical. The decoder refuses it. Version 2 is
written by the model first; the validator in the source tree writes it.

| Position | Field | Kind | Lean state | What the consumer does with it |
|---|---|---|---|---|
| Live 0, Convicted 0 | `aid` | byte string: the qualified CESR text | `DecodedDatum.aid` | Requires it to equal the AID the relying contract fixed |
| Live 1, Convicted 1 | `sn` | non-negative integer | `Live.sn`, `Hash.sn` | Nothing |
| Live 2, Convicted 2 | `epoch` | non-negative integer | `Live.epoch`, `Hash.epoch` | Nothing |
| Live 3 | `poisoned` | Boolean | `Live.poisoned` | Refuses when true |
| Live 4 | `frozen` | Boolean | `Live.frozen` | Refuses when true: the bond is not held |
| Live 5 | `born_at` | non-negative integer | `Live.bornAt` | Refuses until `born_at + W ≤ now` |
| Live 6 | `refund_to` | byte string | `Live.refundTo` | Nothing |
| Live 7 | `topped_up` | Boolean: this key state was already topped up; every rotation clears it | `Live.toppedUp` | Nothing; a second top-up of the key state is refused by the checkpoint |
| Live 8 | `keys` | key material; not in the convicted form | none | Checks its shape only |
| none | the premium pool | not in the datum | `Live.pool`, decoded as zero | Nothing; the amount is held in the value |

The key material is constructor 0 with six fields, in the version 1 types:
current keys (a list of byte strings), current threshold, next keys, next
threshold, witnesses (a list of byte strings) and `toad` (an integer). A
threshold is constructor 0 over an integer (unweighted) or constructor 1 over
a list of clauses, each a list of weights; a weight is constructor 0 over a
numerator and a denominator. A Boolean is Aiken's: false is constructor 0 and
true is constructor 1, both without fields.

| Decision | Chosen | Rejected | Why |
|---|---|---|---|
| Which datum the consumer reads | Version 2, declared in the Lean first | Decoding version 1, the layout of the earlier deployed design | Version 1 carries none of the facts the consumer needs |
| How the AID is carried | Its qualified CESR text, the registry key of [the concrete bytes](#the-concrete-bytes) | The 32 raw digest bytes | The key is the text; rebuilding it from a digest needs a derivation code the datum does not carry |
| Where the pool and the bonds live | In the output's value | In the datum | The datum carries facts, the value carries amounts |
| What the decoder validates | Every shape in the whole datum; the values of the fields it reads | The full well-formedness of the key material | Key widths, threshold ranges, witness duplicates and `toad` are the checkpoint validator's obligation when it writes the datum |
| What the convicted form carries | `aid`, `sn` and `epoch`: at most 72 bytes serialised for a 44-byte AID with `sn` and `epoch` below 2^64 (`checkpointConvictedSizeBound`, `checkpoint_convicted_size_le_bound`) | The key material as well | The output holds the fixed minimum ADA `Mc`, and the ledger minimum grows with the datum while the key material is unbounded; no step reads the keys in that state, and the key state at conviction stays readable in the spent live output |

The serialisation is Plutus Data's: constructors 0 to 6 as tags 121 to 127,
7 to 127 as tags 1280 to 1400, any other index as tag 102 over the index and
the fields; non-empty lists indefinite; maps definite; byte strings definite up
to 64 bytes, otherwise in chunks of 64; integers plain below 2^64, otherwise
tagged big numbers. A raw application datum is these bytes carried through the
same bijective numeral as the identity bytes. The reader also accepts the other
well-formed encodings of the same Data. One layout serves every release at this
model revision; a new layout is a new version constructor.

What the Lean proves about it:

- Reading back: every Data, read from its serialisation with any rest, returns
  with that rest (`parse_cbor`), and every serialised element is a byte, so the
  raw carrier is faithful (`decode_raw`).
- Written datums decode: for every AID, key material and state with an output,
  the decoder returns that AID and the state's facts (`decodeData_datum`,
  `decode_written`).
- Nothing else decodes: an accepted Data is exactly a written datum
  (`decodeData_complete`). A wrong version, version 1 included, a wrong number
  of fields, an unknown form and a field of the wrong kind are each refused
  (`wrong_version_refused`, `version_one_refused`, `version_arity_refused`,
  `unknown_form_refused`, `live_arity_refused`, `checkpoint_convicted_arity_refused`,
  `live_fields_typed`, `checkpoint_convicted_fields_typed`).
- The decoder is a function of the raw datum alone: one datum, one result,
  under every release (`decode_deterministic`, `decode_release_independent`).
- The consumer: with this decoder in the concrete interpretation, a holding
  carrying the datum written for any state, funded pools included, is accepted
  exactly when that state is consumable (`written_holding_iff`). A funded
  registration passes the registration bridge's datum check
  (`funded_registration_agrees`), and a version 1 datum is refused
  (`version_one_holding_refused`).

The twenty-six consumer statements are proved for every interpretation, so they
hold with this one. Their wording is unchanged; the three that compare a
decoded state with an intended one, through `realizesState` and the
registration bridge, compare the datum's facts and the output's lovelace, so
they apply to funded registrations too.

The vector table `lean/checkpoint-datum-vectors.json` lists eight written
datums with the decoder's result and the consumer's verdict on a genuine
holding (registered and funded, juvenile, rotated with weighted thresholds and
witnesses, topped up, poisoned, frozen, convicted, numbers beyond 2^64), and
thirty-two datums the decoder refuses, each a named change: version 1, an
unknown version, every wrong arity, every field of the wrong kind, a trailing
byte, a truncated datum. The Lean emits the table and checks the committed
copy against the decoder and the consumer predicate. Changing any committed
field fails the check, and every node of every accepted datum, replaced by a
node of another kind, is refused.

These checks cover the listed inputs; the theorems cover all inputs. The
Aiken consumer decodes version 2 ([the datum decoder in
Aiken](#the-datum-decoder-in-aiken)); the validator in the source tree writes version 2. Reading the pool and the bonds from the value is modelled in
[the checkpoint output's value](#the-checkpoint-outputs-value). This code is
not for mainnet.

The correspondence between the Haskell library and this model is stated over
datums the ledger admits: the model accepts one unbroken 65-byte string that
the ledger and the library refuse (see entry 16 of the
[Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435)).

## The checkpoint output's value

A contract author holds a candidate checkpoint output and has read its datum.
The datum says the checkpoint is live and its bond is not frozen, but it
carries no amounts. The author wants to know the bonds are really there: the
output's lovelace must be what that state holds, and a holding missing part of
a bond must be refused. The model states this amount in
`CardanoKeri.CheckpointValue` as `State.heldValue`.

```mermaid
stateDiagram-v2
  [*] --> Live: register<br/>Mc + D + B + pool0
  Live --> Live: rotate, poison,<br/>top-up
  Live --> Frozen: freeze<br/>B to the payee it names
  Frozen --> Live: deposit<br/>rotation, B in
  Frozen --> Frozen: rotate,<br/>poison,<br/>top-up
  Live --> Convicted: convict<br/>D, B, pool out
  Frozen --> Convicted: convict<br/>D, pool out
  Convicted --> [*]: booking<br/>takes Mc
```

The diagram reads in words: a registration delivers the minimum ADA, the
deposit, the freeze bond and the initial pool the registrant chooses. Every
later step moves exactly the amounts its flow names. A freeze pays the freeze bond to the payee it names, a rotation with a deposit brings it back, and a conviction pays the deposit to the payee of its commitment and the freeze bond still held and the pool to the refund address. Each payee is paid by one output holding only ada and a small inline datum that names the spent checkpoint; this is the code after issue 757, not release 0.12.0 or an earlier one ([how a payment arrives](../what-it-does.md#how-a-payment-arrives)).
The convicted output keeps only the minimum ADA, which the termination booking
consumes.

| State | Lovelace the output holds | Floor: below it the holding is refused |
|---|---|---|
| Live, not frozen | `Mc + D + B + pool` | `Mc + D + B` |
| Live, frozen | `Mc + D + pool` | `Mc + D` |
| Checkpoint convicted | `Mc` | `Mc` |
| Key unknown or key terminal | no output | none |

Here `Mc` is the registry's minimum ADA, `D` the deposit and `B` the freeze bond
of the checkpoint's parameters, and `pool` the premium pool. The datum's facts
and the lovelace together give back the whole state: the pool is the lovelace
above the floor (`withValue_iff`, `realizes_determines_state`).

- Every step keeps the amounts: what the input holds plus what the step takes
  in equals what the output holds plus what it pays out
  (`held_amounts_conserved`, `held_value_conserved`); a registration holds the
  minimum ADA plus everything it takes in (`registration_holds_carrier`).
- A conviction pays out everything the live checkpoint held except the minimum
  ADA, and the convicted output holds exactly the minimum ADA the termination
  booking requires (`conviction_pays_out_every_amount`,
  `checkpoint_convicted_holds_minimum_ada`).
- A holding below the floor realizes no state with those facts, whatever its
  pool (`short_holding_refused`, `missing_bond_lovelace_refused`).
- The registry books a carrier of at least `Mc + D_registry`, where the
  registry's deposit is the checkpoint's deposit plus freeze bond; one lovelace
  short is refused (`short_carrier_registration_refused`). A successful joint
  registration delivers exactly `Mc + D + B + pool0` (`registerJoint_value`). The application's initial state additionally requires the initial pool to cover at least one premium (`Application.initialState`, `Checkpoint.Step.register`): a carrier whose pool is below `P` passes the registry's floor and its request is refused when it is folded.

| Decision | Chosen | Rejected | Why |
|---|---|---|---|
| The minimum ADA | Separate from the deposit, and the registry's `Mc` | Part of the deposit; a checkpoint parameter of its own | A conviction pays the whole deposit out, yet the convicted output exists until the termination booking, which requires `Mc` of it |
| What registration delivers | A carrier of `Mc + D + B + pool0`, the pool chosen per registration | A fixed carrier; a pool or bond paid outside the carrier | The registry's fold delivers exactly the declared carrier to the output |
| Where the amounts live | In the output's value | In the datum | The datum carries facts; the value carries amounts |

The vector table `lean/checkpoint-value-vectors.json` takes the eight states of
the datum vectors and gives, for each, the lovelace its output holds, its floor
and what a holding with those datum facts reads as at lovelace values around
them: the state itself only at the lovelace it holds. It also books
registration carriers with initial pools of 0, 3 and five million, refuses one
carrier short by one lovelace, and records the connected registration fixture,
whose carrier of 17 is the minimum ADA 4, the deposit 8, the freeze bond 2 and
the pool 3. The Lean emits the table and checks the committed copy; changing
any committed field fails the check.

These checks cover the listed inputs; the theorems cover all inputs. The
consumer predicate itself does not read the value: a relying contract that
needs the bonds checks the lovelace against the floor, and the validator in the source tree checks the amounts through `onchain/lib/cardano_keri/checkpoint/value.ak` (`with_value` and `held_value`, used in `checkpoint_register.ak`; issue [#339](https://github.com/lambdasistemi/cardano-keri/issues/339), closed). How an
honest owner recovers the deposit, the freeze bond or the pool is not settled
by the model.

## The consumer predicate in Aiken

`onchain/lib/cardano_keri/consumer.ak` is `consumableHoldingB` clause for
clause, in the Lean order: authenticated network, complete release and checkpoint
credential, the holding at the checkpoint validator's address (its credential with no stake
credential, not the application's), a total quantity of one for the
representative asset, and a decoded datum for the intended AID in a consumable
state (live, unfrozen, unpoisoned, at least `W` old). The registry and
representative asset names follow `registryAsset` and `representativeAsset`.
The network, release, checkpoint credential, seed and AID are arguments fixed by
the relying contract; the environment carries the credential the integration
resolved, and an unresolved one refuses.
The Aiken predicate receives the four functions of the byte interpretation
and checks eligibility at the checkpoint parameters supplied to it. In Lean,
`consumableForReleaseB` obtains those parameters from the selected release.
That release fixes the waiting time `W` for every reader: 5 minutes, 300,000
milliseconds, the same on every network. Every reader applies it as a floor.

| Lean | Aiken |
|---|---|
| `registryAsset` | `registry_asset` |
| `representativeAsset` | `representative_asset` |
| `decoded` | `decoded` (an inline datum goes to the decoder; any other datum is `None`) |
| `authenticatedContextB` | `authenticated_context` |
| `Checkpoint.consumableStateB` | `consumable_state` |
| `consumableHoldingB` | `consumable_holding` |

The generator projects all 36 field queries in
`simulator/consumer-corpus.json` into `consumer_corpus_vectors.ak`, one test per
expected result. At birth, the release with `W = 0` accepts its holding. A
reader presenting `W = 0` for the release with `W = 5` is refused. Four rows
with incomplete or ambiguous interpretation tables require a lookup failure. Property tests
(`consumer_tests.ak`) run each clause beside its refusal over generated
variations and name the theorem they mirror (CI01 to CI16). The vectors are
regenerated and compared by `node scripts/consumer-vectors.mjs --check`.

### Asking for a longer wait

The release's `W` of 5 minutes is a floor that every reader applies, and it is the
only waiting time the shared readers know. An application that needs protection
against an outage of the KEL, as the [trust model](trust-model.md#discovery-lag)
describes, asks for a longer wait of its own on top of it:

- Through the registry service, with `window_ms` at 300,000 or more on the identity
  route: the answer is the release's verdict with the client's age added, and a
  shorter value is refused.
- In Haskell, `consumableForRelease` reads the release's waiting time and takes none
  from the caller; `consumableForReleaseWith` refuses a window that is not the
  release's.
- In an Aiken contract, `consumable_for_release` refuses a contract parameterised
  with a window that is not the release's, and the shipped example applies nothing
  longer. A contract that needs a longer wait states that age as its own condition
  beside the release's check; the library offers no such condition.

### The connected example

`consumer_identity_example` is a spending validator for a relying contract. It
is parameterised by the consumer context (network, release, checkpoint credential, seed, AID) and the
checkpoint parameters, and it spends only if some reference input is a
consumable holding for that context, on the concrete identity bytes and the
datum decoder of the Lean model. The end-to-end specification
(`ConsumerE2ESpec`) runs it on a local test chain against the checkpoints the
production validators delivered. The consumer's context (network, application
policy and credential, state program and policy, seed, the AID as its qualified
CESR text, the checkpoint credential) is taken from the registry environment of
the devnet. The example applies the release's window of 300,000 milliseconds and refuses a
contract parameterised with any other. Its end-to-end specification runs a separate
test release of the example, a project of its own whose window is 3 seconds, so
that the specification need not wait five minutes: the registry and the checkpoints
are the shipped ones, and only the consumer's own release differs.
The following spends exercise the example on the local chain.

| Holding the consumer references | Verdict |
|---|---|
| the checkpoint a registration booked through the application and folded by another party delivered, read at `born_at + W` | settles |
| the same checkpoint, read one slot before `born_at + W` | refused: juvenile |
| the same checkpoint, read by a consumer that fixes another checkpoint credential | refused: not at the credential |
| the same checkpoint, read by a consumer that fixes another registry seed | refused: that registry's token is not held |
| the checkpoint a controller's honest freeze rotation left | refused: frozen |
| the checkpoint the controller's deposit rotation then restored | settles |
| the identity standing, then the convicted output its conviction left | settles, then refused: checkpoint convicted |

After the terminating fold no output at the checkpoint validator holds the
token, so the consumer has nothing to reference. Each refusal carries no other
script and passes the ledger rules, so the rejection is the consumer's own
verdict; each reading also checks that the story and the Lean predicate
evaluated over the output the chain holds name the same failing clauses, and
that the node settles the spend exactly when none fails. The datums are the
ones the validators wrote, version 2, the AID as its qualified CESR text.

The Lean writes no datum for a state in which the key is unknown or terminal
(`CheckpointDatum.datum` is `none` for both), so the holding of a terminal key with a
version 2 datum does not exist; those two arms of `consumable_state` stay
covered by the Aiken predicate tests.

Labels bound what this proves.

- **Seeded fixture cases.** Three cases are not reachable by any registry
  transaction on `main` and stay seeded: a poisoned checkpoint (no transaction
  writes the poison flag), a holding carrying a version 1 datum (the checkpoint
  datum has no such form), and a holding carrying the representative token
  twice (the registry mints it once). A test-only policy mints them at a test
  checkpoint credential. They prove the consumer's decoder and quantity clauses
  over those bytes and say nothing of a registration journey.
- **One registry.** The refusal of another registry's holding is shown by a
  consumer that fixes another seed and reads the genuine holding; a holding of
  a second, honestly created registry is not built.

Declared limits of the example. A script cannot observe the network or resolve
a release, so the example's environment is the context it is parameterised with
(the trusted integration's observation). `now` is the lower bound of the
transaction's validity interval, in the same unit as the datum's birth time and
the release's waiting time; a transaction with no finite lower bound is refused.
A datum the decoder does not accept makes the consumer refuse the holding; it
never makes the script fail. The pool and the bond amounts are held in the
output's value and are not read from it (the datum decodes with a pool of 0). The
datum a holding carries is read from the chain; no check ties it to the
registration record that produced it
([#514](https://github.com/lambdasistemi/cardano-keri/issues/514)).

### The concrete identity bytes in Aiken

`onchain/lib/cardano_keri/consumer_identity_bytes.ak` computes, in Aiken, the
names the Lean concrete interpretation computes. It is plugged into the
predicate through the existing function arguments; the predicate is unchanged.

| Lean (`CardanoKeri.ConsumerIdentity.Bytes`) | Aiken (`consumer_identity_bytes`) |
|---|---|
| `hash` | `hash`: BLAKE2b-256 |
| `code` of a State preimage | `code`: constructor 0 holding the seed's output reference and the application's policy, serialised as Plutus Data |
| `code` of an Active preimage | `code`: constructor 1 holding the registry (state policy, registry name) and the key, serialised as Plutus Data |
| `keyOf` of an AID, through the carrier `unpack` | `key_of`: the bytes the AID's number carries, which are its qualified CESR text |
| `aidOfCesr`, `pack` | `aid_of_cesr`, `pack` |

The relying contract fixes the state policy, the seed, the application and the AID. The AID is
the Lean `aidOfCesr` of its CESR text: the bijective base-256 number of the
text's UTF-8 bytes. Only the State and Active preimages are computed, because
the predicate uses only those two roles.

Three executable layers check it.

- **The Lean vectors.** `consumer_identity_vectors.ak` is generated by
  `scripts/consumer-identity-vectors.mjs` from
  `lean/consumer-identity-vectors.json` (`just gen-consumer-identity-vectors`).
  `just check-consumer-identity-vectors` rejects any drift and runs in the
  Onchain CI job beside the corpus vectors check. For each of the eight
  vectors there is one test per claim: the state preimage, the registry name,
  the key (and the AID back from the key), the active preimage, the active
  name and the representative asset, each compared with the Lean bytes.
- **Properties** (`consumer_identity_tests.ak`): the byte carrier laws, every
  width of the output index, the change of the active name under each
  committed field (seed transaction id, seed output index, state policy, AID)
  over a grid of seventy-two contexts, and the predicate itself accepting the
  holding named by the concrete bytes and refusing every rival's.
- **Connected.** `ConsumerE2ESpec` recomputes the names from the Lean layout,
  checks them against the vectors, and on the local test chain settles a spend
  that references the genuine holding so named and refuses, in the consumer
  script, a spend that references it with another credential or another seed
  fixed, and the frozen and the convicted checkpoints.

What stays a declared test choice: the environment (the contract's own context
stands for the trusted integration's observation) and the three seeded fixture
cases above. These
checks cover the vectors and the generated variations only: byte strings of
more than 64 bytes would be serialised in chunks, which no vector reaches (a
CESR text is 44 bytes). This code is not for mainnet.

### The datum decoder in Aiken

`onchain/lib/cardano_keri/consumer_checkpoint_datum.ak` is
`CardanoKeri.CheckpointDatum.decodeData` and `decode` over the inline datum as
Plutus data, with the Lean's field readers under the same names. The consumer
validator passes the concrete identity bytes and this decoder to the predicate.

| Lean (`CardanoKeri.CheckpointDatum`) | Aiken (`consumer_checkpoint_datum`) |
|---|---|
| `decodeData` | `decode_data` |
| `decode` (ignores the release) | `decode`, the predicate's decoder argument |
| `bool?`, `nat?`, `byteString?` | `bool`, `nat`, `byte_string` |
| `bytesList?`, `weight?`, `clause?` | `bytes_list`, `weight`, `clause` |
| `threshold?`, `keyMaterial?` | `threshold`, `key_material` |
| `pack` of the `aid` and `refund_to` bytes | `consumer_identity_bytes.pack` |
| the pool decoded as 0 | `pool: 0` |
| `parse`, `ofBytes?`, `cbor` (the raw bytes layer) | none on chain; see below |

**Raw bytes are the ledger's.** The Lean reads the datum's serialised bytes.
On chain the ledger delivers the inline datum to the script already as plutus
data, so the Aiken decoder starts at the data and has no counterpart of
`parse`. This is a representation boundary, declared here: nothing in this
repository runs the ledger's parse, and the connected test above is the only
evidence that the data the ledger delivers is the data the Lean describes. In
the Aiken tests, `aiken/cbor.deserialise` of a vector's datum bytes stands in
for the ledger's parse; bytes that are not one whole datum never reach the
decoder, as the Lean's `ofBytes?` refuses them. The one vector with tagged big
numbers (`large-numbers`) cannot be read that way, because that function stops
the whole test run on a tagged big number. Its tests use data the generator
builds, and require that this data serialises, with the plutus serialiser, to
the vector's bytes, so the bytes of that row are checked against the Lean's
inside the suite.

**The decoder never fails.** Every unwrap of plutus data follows a test of its
kind, so a datum the decoder does not accept is `None`, never an abort: a
contract that scans reference inputs skips an unrelated output's datum instead
of failing on it.

Two executable layers check it, beside the connected run.

- **The Lean vectors.** `consumer_checkpoint_datum_vectors.ak` is generated by
  `scripts/checkpoint-datum-vectors.mjs` from
  `lean/checkpoint-datum-vectors.json` (`just gen-checkpoint-datum-vectors`).
  Each of the forty rows has a test that the decoder returns the row's
  result and a test that the consumer predicate, on the concrete identity bytes
  and this decoder, returns the row's verdict; each test is named after the
  row. The Lean CI job runs `node scripts/checkpoint-datum-vectors.mjs --check`
  as the last step of `scripts/check-consumer-design.sh` and fails on any
  drift; `just check-checkpoint-datum-vectors` runs the same check locally.
- **Properties** (`consumer_checkpoint_datum_tests.ak`): the decoder never
  fails on arbitrary data; every value of each field it reads decodes to the
  Lean's result; and every other kind of node in each position, including each
  component of the key material, is refused.

These checks cover the vectors and the generated variations only. This code is
not for mainnet.

## What a reader answers about an identifier

A relying party asks a reader about Alice's identifier at a stated chain point.
It wants one of seven answers: `checkpoint-live`, `checkpoint-claimed`,
`checkpoint-suspended`, `checkpoint-convicted`, `key-terminal`, `never-registered` or
`read-unavailable`. A terminal key must never look like an unknown one, a failed
read must never look like an absence, and an identity whose keys the model
refuses under a claim must never be answered `checkpoint-live`. The consumer
predicate above judges one output; `CardanoKeri.ReaderStatus` states the answer
about the identifier.

The reader fixes the same context as the consumer: network, release, registry
seed, identifier and checkpoint credential. For the chain point it answers at
it holds the resolved environment and two observations. The first is every
unspent output that holds the identifier's representative asset. The second is
the history of the registry: the changes of every fold, in order, from the
registry's creation through the point. Of each change the reader keeps the key
it registers or the key it terminates. Each observation names the chain point
and the asset, or the registry, it is about; one made at another point, or
about another asset or registry, establishes nothing for this question. The one
exception, described below, is a history that refutes itself. An observation
that is absent, stale, failed or incomplete is not established.
The model has no clock: it compares chain points for equality only, and holds
no lag, no age and no number of slots. How fresh a read must be is a setting of
each deployment.

The leaf of the identifier's key is not observed. It is replayed from the
history. The registry starts with no member. Each fold's changes are applied in
order: a registration binds a key the registry does not know as active, and a
termination makes an active key terminal. After a replay that succeeds the key
reads unknown exactly when no change of any fold names it, and terminal exactly
when some fold terminates it (`replayed_leaf`). Only a complete history
establishes a leaf. A history that starts late or misses a fold establishes
none.

A history can refute itself. It does when no registry before the supplied
folds makes them replay. For a history that says it is complete the registry
before is the empty one. For an incomplete history it is any registry, because
the folds the reader misses may have made any change. A fold with no change,
or a key registered twice, terminated twice or registered after its
termination, fails its replay from every registry, so no missing fold explains
it (`unreplayable_iff`). A history that says it is complete and starts with a
termination fails from the empty registry. Such a history is the history of no
registry. Beside it the answer is `read-unavailable` whatever the holders show,
complete or not, and whatever chain point and registry it names
(`broken_history_read_unavailable`).

A history of the identifier's registry through the asked point can also
contradict a holder. It does when no registry before its folds makes them
replay and leave the identifier's key active. Beyond a history that refutes
itself, that is a complete history whose replayed leaf is not active
(`leaf_allows_holder_iff`), or an incomplete history that holds the
termination of the identifier's key (`incomplete_admits_active_iff`). On a
reachable history of the registry, under the two identity assumptions of this
page, a key that is not active has no holder (`holders_follow_leaf`), so the
two observations cannot both be true of one chain. The answer is `read-unavailable`
(`holder_against_history_read_unavailable`,
`incomplete_history_refusing_read_unavailable`).

An honest history does neither. Take a history that replays from the
registry's creation, and an observation that holds some of its folds, in order,
and all of them when it says it is complete. Some registry, the empty one when
the observation says it is complete, makes the observed folds replay, so the
observation does not refute itself
(`honest_history_does_not_refute_itself`). That registry need not be the one
the real registry was before the first observed fold: when a fold is missing in
the middle, the replay succeeds from a registry that already holds what the
missing fold did. The model does not rebuild the earlier registry from a
partial history; it asks only whether one could exist. When the full history
leaves the identifier's key active, an incomplete observation of some of its
folds admits that key and does not refuse a holder
(`part_of_history_admits_active`, `honest_partial_history_allows_holder`). An
incomplete history that does not refuse the holder gives the answer the reader
gives with no history at all (`incomplete_history_is_a_gap`). A history about
another point or another registry that does not refute itself establishes
nothing for this question (`history_not_established`).

One observation suffices. In an authenticated context a recognised holder
decides `checkpoint-live`, `checkpoint-claimed`, `checkpoint-suspended` or
`checkpoint-convicted` when the history is missing, or is incomplete and does not
refuse it, and a complete history decides `key-terminal` or `never-registered`
when the holders are not established. Each rests on a statement about a
reachable history of the
registry, under the two identity assumptions of this page. If the holders the
reader lists are every holder, an answer of `checkpoint-live`, `checkpoint-claimed`,
`checkpoint-suspended` or `checkpoint-convicted` means the key's leaf is active and
the holder named is the only one, whatever the history observation holds
(`holder_decides_alone`). If a complete history the reader holds is the
registry's own folds, an answer of `key-terminal` or
`never-registered` means the leaf is as answered and no output holds the asset,
whatever the holding observation holds (`history_decides_alone`). A gap in the
observation an answer does not need does not make the read unavailable.

The diagram shows the whole decision for an authenticated context. The reader
reads who holds the asset and what the history says. Each status has one
path, and every other combination, an unauthenticated context included, ends in
`read-unavailable`.

```mermaid
flowchart LR
  H{"Who holds the<br/>representative asset,<br/>and what does the<br/>history say?"}
  H -->|"one live checkpoint;<br/>the history does not refuse it"| A["checkpoint-live"]
  H -->|"one checkpoint with an open claim;<br/>the history does not refuse it"| C["checkpoint-claimed"]
  H -->|"one suspended checkpoint;<br/>the history does not refuse it"| S["checkpoint-suspended"]
  H -->|"one convicted checkpoint<br/>or termination request;<br/>the history does not refuse it"| P["checkpoint-convicted"]
  H -->|"nobody, or not established;<br/>leaf terminal"| T["key-terminal"]
  H -->|"nobody, or not established;<br/>leaf unknown"| N["never-registered"]
  H -->|"anything else"| U["read-unavailable"]
```

Each status has one observation that decides it and one that must not
contradict it.

| Answer | What decides it | What must not contradict it |
|---|---|---|
| `checkpoint-live` | exactly one holder: at the checkpoint credential, the asset exactly once, a live datum of the identifier | the history, when the reader holds one, does not refuse the holder |
| `checkpoint-claimed` | exactly one holder: at the checkpoint credential, the asset exactly once, a claimed datum of the identifier | the history, when the reader holds one, does not refuse the holder |
| `checkpoint-suspended` | exactly one holder: at the checkpoint credential, the asset exactly once, a suspended datum of the identifier | the history, when the reader holds one, does not refuse the holder |
| `checkpoint-convicted` | exactly one holder: the convicted checkpoint, with a convicted datum of the identifier, or the termination request of the identifier's key | the history, when the reader holds one, does not refuse the holder |
| `key-terminal` | a complete history whose replay reads the key terminal | the holders, when established, are none |
| `never-registered` | a complete history whose replay reads the key unknown | the holders, when established, are none |
| `read-unavailable` | everything else: an unauthenticated context, no deciding observation, observations that contradict each other, or a history that refutes itself | |

Every evidence value gets exactly one of the seven answers
(`exactly_one_answer`), and the executable classifier is the relation
(`classify_iff_answers`). The six answers other than `read-unavailable` are each
characterised in both directions (`checkpointLive_iff`, `checkpointClaimed_iff`, `checkpointSuspended_iff`,
`checkpointConvicted_iff`, `keyTerminal_iff`, `neverRegistered_iff`).

Claimed and suspended are the two states a claim puts a checkpoint in.
[A claim](checkpoint-freshness.md#the-claim-as-the-checkpoint-enforces-it)
presents a rotation later than the checkpoint, signed by the keys the
checkpoint commits as next, and funds a stake. Both states take the model's own
names. The reader reads them from the recorded datum at the holder, which
carries a later version than the one of a checkpoint without a claim. The consumer's decoder refuses
that version, and the reader's second decoder is bound to it by one law: it
reads a state without a claim exactly when the consumer's decoder reads that state, so
no datum is live for one and claimed or suspended for the other.

| Answer | Keys | Content the checkpoint anchors |
|---|---|---|
| `checkpoint-claimed` | refused | judged as for the ordinary checkpoint with the same live record, so refused when that record is poisoned, frozen or young |
| `checkpoint-suspended` | refused | refused |

The keys column is what the consumer predicate, `consumableHolding`, decides:
it reads the ordinary version of the datum, so it refuses both states, and it
is the test for relying on an identifier's keys. It is not the test for
anchored content. That has a read of its own, `decodeAnchorData`, which reads
an ordinary and a claimed checkpoint and nothing from a suspended one; the
verdict on what it reads is the last column (`anchorsRead_holds`).

A claimed or suspended identifier is never answered `checkpoint-live`, whatever history is
beside it (`claimed_or_suspended_holder_never_checkpoint_live`). The holder a claimed or
suspended answer names is one `consumableHolding` refuses, and the keys and
anchors are as in the table (`checkpoint_claimed_holder_refused`,
`checkpoint_suspended_holder_refused`). A suspension is not a conviction: the identifier
stays in the registry.

`checkpoint-convicted` covers both stages after a conviction. Before the
termination is booked the holder is the convicted checkpoint; after it, the
termination request at the application's credential, which carries no datum.
The answer names the holder, and the custody it read says which of the two it
is (`checkpoint_convicted_custody`). In the checkpoint system the identifier's
state is checkpoint convicted on both sides of the booking. On evidence that
realizes a reachable system, with an authenticated context and both
observations established, the reader answers `checkpoint-convicted` on both
sides, and after the booking the holder it names is the request the booking
placed: its reference is the one the system records for the
termination (`booked_termination_is_checkpoint_convicted`).

Eligibility is not a status. The consumer predicate decides it for one output.
In an authenticated context a live checkpoint of the identifier is accepted
exactly when it is not frozen, not poisoned and old enough
(`checkpoint_live_holder_eligibility`), so a young, a frozen and a poisoned checkpoint
are each answered `checkpoint-live` and refused by the consumer. Claimed and
suspended are answers of their own and not a kind of ineligibility: they are
other states of the checkpoint, read from another version of its datum, and a
claimed or suspended checkpoint can itself be poisoned, young or frozen. An output the consumer
accepts is answered `checkpoint-live` when the evidence establishes it as the one holder
and the history does not refuse it (`eligible_holder_is_checkpoint_live`); beside a
history that refuses it the same output is answered `read-unavailable`
(`holder_against_history_read_unavailable`). When the
answer is `checkpoint-convicted` or `key-terminal`, the consumer refuses every holder
the evidence establishes (`checkpoint_convicted_or_key_terminal_holder_refused`). On a
reachable history of the registry, under the two identity assumptions, a chain
state that warrants `checkpoint-convicted` or `key-terminal` has no unspent output the
consumer accepts, in any environment and at any time
(`checkpoint_convicted_or_key_terminal_never_consumable`).

A missing token decides nothing. When no output holds the asset and no leaf is
established, the answer is `read-unavailable` (`missing_token_alone_read_unavailable`). The
registry's history shows why: on a reachable history, under the two identity
assumptions, the asset has exactly one holder while the leaf is active and none
under every other leaf (`holders_follow_leaf`), so an
identifier that was never registered and one that is terminal look the same to
a reader that only counts tokens. The connected lifecycle example has both: at
the registry's creation identifier 11 has no fold, and after its conviction,
booking and terminating fold its history registers and terminates its key;
neither has a holder, and only the history tells them apart
(`missing_token_fits_two_lifecycles`).

`key-terminal` comes from the history alone. The evidence has no place for an
observed burn, so a burn cannot be read as a termination. The registry's
history gives the reason the replay is enough: on a reachable history, under
the two identity assumptions, a transaction that burns the identifier's asset
is a fold of its registry that terminates its key and leaves the leaf terminal
(`burn_is_the_terminating_fold`). The burn of another
registry's asset, or of another key's, is a burn of another asset.

The replay is the registry's own rule. Along a history of the public registry
model, replaying a registry's folds from no member gives exactly that
registry's members (`registry_members_are_replayed`), because the replay of an
accepted fold is the fold's own effect (`applyFold_of_accepted`). So when a
complete history the reader holds of the registry through the point is the
registry's own folds, the leaf it replays is the registry's leaf
(`replayed_leaf_is_registry_leaf`), and such a history always establishes it
(`complete_history_establishes_the_leaf`).

The answer is stated against the two models of the system. The first is the
public registry's history, with its complete unspent set and every registry's
members. Evidence is faithful to it (`Faithful`) when the holders it lists are
every holder and a complete history it holds of the registry through the point
is the registry's own folds; nothing is asked of an incomplete history. On
faithful evidence a status the reader gives is one the state of the
identifier's registry in that history warrants (`status_is_warranted`). In the
other direction, on a reachable history with an authenticated context, faithful
evidence that establishes both the holders and a leaf gets the status the state
warrants (`warranted_status_is_answered`), and the six statuses a chain state
warrants exclude one another (`warrants_exclusive`). These two statements rest on the two identity
assumptions of this page, a faithful finite encoding and collision freedom,
taken over the preimages the history holds and the identifier's active
preimage. Without them two keys could share an asset name, and a holder would
say nothing about a leaf.

The second model is the checkpoint system, with the lifecycle state of every
identifier. On evidence that realizes a reachable system (`Realizes`), an
answer other than `read-unavailable` is the status of the identifier's state:
`never-registered` for key unknown, `checkpoint-live` for checkpoint live,
`checkpoint-convicted` for checkpoint convicted, `key-terminal` for key terminal (`status_follows_lifecycle`). That
system has no claim, so evidence that realizes it is never answered
`checkpoint-claimed` or `checkpoint-suspended`. When the
context is also authenticated and the evidence establishes both the holders
and a leaf, the answer is that status (`lifecycle_status_is_answered`).
Evidence that establishes neither observation realizes every system and is
answered `read-unavailable`.

| Choice | Alternative excluded | Reason |
|---|---|---|
| Claimed and suspended are answers of their own, in the model's two words | Answer `checkpoint-live` and leave the refusal to the consumer predicate, as for a frozen or poisoned checkpoint; or one word for both | Keys are refused in both, so an answer of `checkpoint-live` would invite a caller to rely on them; anchored content is refused in one and judged on the live record in the other. Neither is a failed read: everything was read |
| The recorded datum is read by a second decoder bound to the consumer's by one law | Add the two forms to the consumer's decoder | The consumer predicate, its tables and its vectors stay as they are |
| The holder decides `checkpoint-live`, `checkpoint-claimed`, `checkpoint-suspended` and `checkpoint-convicted`; the leaf is optional and must not contradict | Require the leaf for every status | On a reachable history, under the identity assumptions, the asset has a holder only while the leaf is active (`holders_follow_leaf`), so one recognised holder already implies it; a reader that has not followed the registry can still answer these four |
| The replayed leaf decides `key-terminal` and `never-registered`; the holders are optional and must not contradict | Infer either from a missing token, or from an observed burn | A missing token fits both; the registry's history is where the difference is recorded |
| The leaf is replayed from the registry's complete history, and the model states the replay | Take the established leaf as an input of the trusted integration | The replay says what never registered means: no fold names the key; and it is checked against the registry's own fold |
| An incomplete history establishes no leaf | Use the folds the reader happens to hold | A missed registration would read as never registered |
| An incomplete history that no registry could have, or that terminates the identifier's key, refuses a holder | Read every incomplete history as a gap | A fold with no change, or a key registered twice, fails its replay from every registry, so no missing fold explains it; some of the folds of a real history that leaves the key active, in order, never refuse (`honest_partial_history_allows_holder`) |
| One observation suffices when it decides | `read-unavailable` on any known gap in the other observation | Under the premises of `holder_decides_alone` and `history_decides_alone` the deciding observation alone warrants the answer; a live identity would read as a failed read whenever the registry had not been followed |
| Contradicting observations give `read-unavailable`, and so does a history that refutes itself, complete or not, whatever the holder shows and whatever point or registry it names | Prefer one observation over the other, or ignore a history that is not about this question | On a reachable history, under the identity assumptions, a list of every holder and a complete history that is the registry's own folds never contradict (`warranted_status_is_answered`); some of a real registry's folds, in order, neither refute themselves nor refuse the holder of an active key (`honest_history_does_not_refute_itself`, `honest_partial_history_allows_holder`). A contradiction therefore means the reader's data is not what it claims |
| A chain point is an identity compared for equality | A freshness bound in slots inside the model | The tolerated lag is a setting of each deployment; the answer at a point does not depend on it |
| `read-unavailable` is an answer about the evidence | A further status for a failed read, or a default status on failure | A failed read must never be collapsed into absence |
| The booked termination is answered `checkpoint-convicted`, with the request named | `read-unavailable` until the fold, or a further status of its own | The identity is on its way out and completely observed; a termination request has no deadline, so the wait for its fold has no bound |

| Boundary still owed | Effect on a real reader |
|---|---|
| Observation fidelity | Establish outside the model that the holders listed are every unspent output holding the asset, that the history holds every fold of the registry from its creation through the point with no gap, and that both are of the canonical chain at the point they name. The model takes this as premises and states what follows. `Faithful` asks that the holders listed are the world's holders and that a complete history of the registry through the point is the registry's folds; it asks nothing of an incomplete history. The statements about an honest incomplete history take their own premise: its folds are some of the folds of a history that replays from the creation, in order |
| Where the asset sits | The registry's history proves how many outputs hold the asset, not their form; that it is a checkpoint or a termination request is stated per transaction by the application and the checkpoint models, and by `Realizes` as a refinement premise. For a booked termination the holder named is bound to the request the booking placed; for a live or convicted checkpoint the checkpoint system records no current output reference, so the model says what kind of output holds the asset, not which one |
| Identity assumptions | A faithful finite encoding and collision freedom over the history's preimages are assumed, as for the consumer predicate, not proved. Eight statements take them, and each names them: how many outputs hold the asset under each leaf, that a holder found is the only one, the two statements that one observation suffices, the exclusion of the statuses, that a warranted status is answered, that checkpoint convicted and key terminal are never consumable, and the burn. That the replay gives the registry's members, and that a status given on faithful evidence is warranted, do not take them |
| The registry's history premises | The eight statements above, and the statement that the replay gives the registry's members, take a reachable history of the registry as a hypothesis, as the application theorems do; this repository exhibits no such history |
| The output's value | The status does not read the lovelace; reading the amounts stays the [value obligation](#the-checkpoint-outputs-value) |

`lean/reader-status-vectors.json` carries 90 rows on the concrete identity
bytes, the version 2 datum and the claimed and suspended datums: for each, the
evidence, the status, the custody read, the leaf replayed, whether the history
admits a holder, the holder named and the consumer's verdict on it. Thirty-one
rows end in a status and fifty-nine in `read-unavailable`. Eight of the thirty-one
answer from the holder beside a history that is not complete. Nineteen of the
fifty-nine hold a history that refuses a holder and establishes no leaf: seven
complete ones that fail their replay, two of them beside a holder; nine
incomplete ones, eight of them beside a holder, of which two hold the
termination of the identifier's key and the others are histories no registry
could have; and three that refute themselves and name another point or another
registry.
`ReaderStatusDriver.lean --check` recomputes every row from its own committed
evidence and requires every changed field to fail;
`--run` answers one scenario read from standard input. Seventy
mutant executions, of sixty-six distinct single-site changes of the classifier
and of the replay, are each detected by the row bound to them, and each breaks
the proof of the theorems named for it
(`lean/retained-parking/reader-status-mutants.json`).
These are model checks. A reader implementation needs its own two layers of
tests against these vectors and against a chain.

## Evidence and implementation acceptance

The source includes twenty-six proved consumer statements with bound
Given/When/Then stories. The model driver emits the complete accepted and
refused queries, connected certificate events and actual fold observations.
The browser and command-line simulator use the same pure consumer function;
their replay gates compare those observations with freshly generated Lean
output. Mutation controls change executable decision sites and retain setup
failures separately from detected behavioral faults.

This establishes a local model and simulator candidate. Independent acceptance,
hosted checks and publication are separate evidence. Production completion
under [the consumer implementation ticket](https://github.com/lambdasistemi/cardano-keri/issues/343)
requires both real implementation properties and connected ledger-boundary
tests, including the observation obligations above. Neither layer is supplied
by proving the model or replaying its corpus. This code is not for mainnet.

Start with the [consumer checklist](../user/consumer-checklist.md), then
[play the treasury story](../simulator/index.html?story=11).
