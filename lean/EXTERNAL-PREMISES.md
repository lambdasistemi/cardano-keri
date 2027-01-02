# Who supplies the evidence?

A theorem about an accepted transaction can depend on evidence that Lean treats as an input. The following discharges apply to the modeled operations. A reader can check a ledger observation independently. A fixture table describes one set of observations and has no authority over the ledger.

| Model input | Who uses it and where |
| --- | --- |
| Booking attestation in the application and registry | The controller presents the inception event with signatures and receipts in the registration booking. The booking evidence policy checks these in the controller’s booking transaction. The application mint requires its +1 asset for the request index, initial datum and committed deposit before issuing the approval. The Singular folder reads that approval and the public holding instructions. |
| The hash that names a booking claim (`NamesBookings`) | The attestation policy computes the name as BLAKE2b-256 of the serialised claim (`application/attestation.ak`). The theorems take the hash as a parameter. A refusal for a different booking asks that the hash give the two preimages in question different names, which no transaction establishes, and that the mint hold no token of the policy at quantity one but the named other one. The refusal of a mint under another policy takes any hash and asks that no entry of the mint be under the required policy. The names are stated for data whose bytes are below 256. A negative output index or deposit is outside the statements. That the model's `cbor` is the ledger's serialisation is shown by the contract's vectors for their data. |
| A minted fact: `checked`, `digest` and `History` | A fact policy's program verifies a fact over its evidence when it mints the token. `checked` stands for what it verified; the minting transaction discharges it, and anybody holding the evidence may submit it. The results on a checked fact and on where a token came from ask that no other checked fact have the name of the fact at hand. That a fact whose token does not move is not presented uses the zero quantity alone. `History` covers ledgers that start without a token of the policy, whose mint fields hold one net quantity per asset and whose policy runs when its assets are minted or burned. |
| `Application.Interpretation.hash`, `code`, `keyOf` | Genesis derives the registry identity from the deployer's seed. The application mint derives approval names during booking and their burns during processing or return. Each policy computes its names over the transaction's preimages. |
| `decode`, `decodeConfiguration`, `decodeCheckpoint`, `refundTo` | The controller's booking mint decodes the request, referenced configuration and initial datum, including the refund address. At termination booking the booker spends the convicted holding and the policy reads its key. The folder and returner spend public requests and the application verifies their outputs. |
| `Registry.Params` and `Checkpoint.Params` | The release fixes the checkpoint amounts and waiting period. The registry creator writes the minimum tip in the configuration at genesis. Registration and termination bookings read that authenticated configuration by reference. The creator's deployment checks that the termination carrier plus this tip fits in the convicted checkpoint before building genesis (`RegistryDeploy.refuseTerms`, `Registry.deriveFoundation`). Any later booker can check this funding premise from the configuration and the applied release amounts. No validator enforces the bound. The configuration mint does not receive the carrier amounts. The funded reap decomposition assumes the bound. |
| `SystemEnv`, local `rotationTo` | The party submitting a keep or deposit rotation, or a hunter submitting a freeze, supplies the later witnessed rotation for the identifier of the input. The advance policy checks the event, controller signatures and witness receipts in that spend. Keep and deposit require the same advance-kind asset for the spent output. Freeze requires the freeze kind under the same policy. Public witnesses are a source the submitting party may consult itself. |
| `depositAuthorized`, `Observed`, `ReadsDeposit`, `Verify` | The scoped lifecycle lookup is a Boolean. Its concrete correspondence is a hypothesis of `ReadsDeposit`. At the deposit spend the successor keys sign the deposit intent. The checkpoint spending script verifies these signatures separately from the advance policy. A valid advance token alone cannot authorize a deposit. The checkpoint spending script derives the identifier, spent reference, network, policy, sequence, epoch and amount from the transaction and validates the indexed signatures. The transfer-refusal theorem requires an actual contributing signature and its stated threshold assumptions. |
| `quorum` for poison | The scoped lifecycle lookup is a Boolean. In the modeled poison spend the controller presents the current-key quorum for the spent identifier. The current validator has no poison spend. |
| Conviction enforcement and entitlement | The convictor supplies the signed rival and the mature commitment in the transaction spending the checkpoint. The enforcement policy verifies the rival. In a registry with a fault bound it is also meant to read the bound from the registry's configuration record and to check the rival's receipts of the predecessor's witnesses against the outgoing minimum, with neither the convictor nor the rival supplying the bound or that roster; no validator does this yet ([#573](https://github.com/lambdasistemi/cardano-keri/issues/573)). The entitlement policy verifies the reservation. The checkpoint requires +1 under each distinct policy, with the conviction kind, its relying script and the spent input reference. The custody history binds the decoded read for the indexed convicted output to the actual spend's input, script and mint. |
| Commitment opening and reveal | The opener submits the marker, bounded opening interval, deposit and commitment. The commitment program checks the opening. The revealer supplies the opening data and nonce, signs and presents the commitment input, and the conviction transaction checks the applicable window and bindings. An expired commitment is spent by the sweeper. |
| Application deployment and public transaction views | The deployer publishes the release, seed and configuration. The controller, folder or returner submits its own funding and transaction. The ledger supplies spent and referenced outputs, validity bounds, mint, fee, donation and signatures to the validators. For the fold income result, the folder's ordinary input and output destinations must actually satisfy the named routing hypotheses. |
| Consumer context, interpretation and environment | At a consuming transaction the relying contract fixes the network, release, registry seed, AID and checkpoint credential, derives the asset and checks the reference output and decoded datum. For an independent read there is no transaction. The reader must authenticate the expected deployment, resolve its chain view and apply its own freshness requirement. |
| Finite encoding, hash collision freedom, approval-preimage uniqueness, signature binding | The approval, conviction and consumer calculations check concrete names and signatures. No transaction establishes the cryptographic assumptions over all inputs in a theorem's domain. Faithful key, datum and registry mappings are obligations of the interpretation used by the proof. |
| Realized checkpoint inputs and public history | The termination booker consumes the convicted carrier. A theorem about what preceded it requires the reader to establish that the input belongs to the proved history. Receipt replay checks the supplied prefix and actual model steps. It cannot establish the completeness or freshness of a provider's ledger view. |
| Seal walk, TEL digest, delegation event digest and credential policy | In the statements models the presenter supplies the event and receipts for the consuming seal walk. A delegation certificate minter supplies the child event and the approval walk. At credential admission the presenter supplies the chain and seal walks, and the verifier supplies its root, schemas, link predicates, depth, witness floor and freshness policy. A relying-party read has no transaction and the reader establishes this context independently. |

The booking evidence policy reads the signed inception and initial witness list from
the same admitted datum. `Env.inceptionWriter aid datum` models that joint read
(the original registration predicate is in `checkpoint/observer.ak` 65–111 and `checkpoint/registration.ak` 310–352, 363–410). At an advance, `Env.rotationWriter` reads the proposed signed event
for the spent identifier and position (`checkpoint/observer.ak` 121–158,
214–231). The system computes the preceding keys and witnesses from the installed
history. Signature verification, opening key digests and binding witness data to the
signed bytes are interpretation obligations of the decoded model. The immediate
prior link has the separate, undischarged premise described below.

The decoded writer datum carries the current writer, its established witnesses
and one previous commitment set. A rotation copies the current next keys,
threshold and witnesses into the successor. An inception carries no previous
set. The proof history may grow while this datum retains only one predecessor.
The checkpoint carries the current writer’s own KERI event digest (`d`).
A rotation’s signed prior link (`p`) names its claimed immediately preceding event.
The conflict comparison uses the installed digest and the rival’s digest.

The controller’s registration booking and the submitter’s keep or deposit
advance must bind the installed SAID to the exact signed inception or rotation
bytes, including seals. At conviction the enforcement policy must check the
convictor’s hash proof of the rival’s signed bytes and read the writer digest
from the spent checkpoint. KERI SAID derivation uses its prescribed digest-field
substitution and serialization. `opened_digest_conflict_iff_signed_bytes_differ`
names both openings and the collision-resistance premise for these two bodies.
The old content comparison also needs a single decoder of the signed bytes
for all twelve fields, including the extension. For otherwise eligible rivals,
`accepts_iff_old_conflict_or_collapsed_bodies` preserves every old conflict and
characterizes the extra case when different signed bodies decode alike.
`digest_conflict_iff_faithful_old_conflict` gives exact agreement when that old
opening distinguishes the two byte strings. Verified signatures and receipts
must refer to the actual signed body of the event being graded. Lean checks decoded transitions under these premises. Production authentication
of the complete writer opening at registration and advance remains open.

For an ordinary rotation the relayer or convictor presents the signed next
threshold. Its width must fit the number of next digests, every weighted clause
must total at least one, and each nested member list must independently total
at least one. A numeric next threshold of zero permits abandonment. Cuts must
belong to the previous witness list and additions must be new to it. The
result requires a positive receipt threshold exactly when witnesses remain.
Both the writer and the rival use this rotation judgment. [keripy rotation construction](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/eventing.py#L857-L907)
and [weighted threshold construction](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/coring.py#L4026-L4062).

Ordinary inception has no signed prior link, cuts or adds. The controller's
booking decoder must detect even an empty forbidden field before projecting it
to the empty decoded value. For registration, advance and rival grading,
keripy’s event profile requires positive denominators and individual weights
at most one in both threshold fields. This ceiling extends to group outer and
member weights and is stricter than KERI 1.1 line 1419. Preserve signed
fraction spellings. The model checks the decoded bounds. Production raw event
parsing and complete wire equivalence with keripy remain separate obligations.

The decoded conviction tip uses the complete KERI threshold type for the
current keys and next commitments, including nested weighted groups. It can
present every writer with symbolic key identities. For concrete bytes the
verification-key and commitment encoders must round trip through their
respective reads. The existing V2 datum codec covers counts and flat weights.
The writer must be available in public chain data to the convictor. An inline
opening can include it directly. A digest requires public event bytes and an
binding to those exact signed bytes, including seals, with collision resistance on the compared pair. The convictor binds this
opening to the spent input in the conviction transaction. A faithful production
wire representation remains open. `MeasureCheckpointWriter.lean` measures a
previous illustrative inline layout, which omitted the writer’s own digest, with the model's Plutus Data serializer. The
one-key live examples occupy 220 bytes at inception and 313 after either of
two rotations. The grouped example with 64 seal bytes occupies 412. List
lengths are variable. Transaction size and validator budgets remain unmeasured.

## A rotation’s immediate prior link

For an ordinary rotation, `Duplicity.rotationValid` consumes
`SignedEvent.structureVerified`. Its interpretation assumes that the signed
field `p` equals the digest of the event immediately before the rotation in
the key event log. Neither the advance policy when a submitter advances the
checkpoint nor the conviction policy when a convictor presents a rival
discharges that premise on chain. The carried predecessor contains the last
establishment’s commitments. An interaction can be the immediate predecessor.

The chain checks signatures against the pre-committed next keys and their
threshold, the rotation’s own signing threshold, and receipts against the
resulting witness set and threshold, and, for an advance in a registry with a
fault bound, against the outgoing minimum of the preceding set. The same
minimum of a rival is a duty of the conviction policy that no validator
discharges yet: the checkpoint validator judges a rival without the registry's
bound ([#573](https://github.com/lambdasistemi/cardano-keri/issues/573)). The signatures and receipts cover the
signed value of `p`. An honest witness running keripy checks the link against
its log before issuing a receipt. That external check stands in for the missing
on-chain check only if the required receipts include such a witness. With a
zero witness threshold or a colluding quorum there is no such assurance.

`Checkpoint.reachable_writer_authenticated` and
`Checkpoint.stored_rotation_valid` establish the decoded advance result.
`Checkpoint.rotated_duplicity_iff_rival_valid`,
`Checkpoint.rotated_conviction_is_duplicity` and
`Checkpoint.conviction_establishes_duplicity` give the corresponding
comparison and conviction results. Interpreting these results as validity in a
well-formed KERI log requires the prior-link premise for each relevant
rotation. A chain reader cannot infer that log history or which interactions
the installed rotation ratifies. The security impact is open.
[Design discussion](../docs/design/key-compromise.md#the-unchecked-link-to-the-previous-event)
and [Lean correspondence register, entry 17](https://github.com/lambdasistemi/cardano-keri/issues/435).

The offline measurement *Measuring an interaction link beside a rotation*
(27 November 2026, SHA-256
`0d44ae4dc169493e3a5149eae975e170836aef4138ead181f3f2b994e84ccd16`)
combined separately evaluated link-walk and two-key rotation scripts. For
314–316-byte interactions the estimate fits one BLAKE3 link beside the rotation,
or 29 links using BLAKE2b-256, SHA3-256 or SHA2-256. The 100-link BLAKE3
estimate is 41.870605 ADA in 21 transactions including the rotation. It assumes
published reference scripts and authenticated intermediate results. The cost of
authenticating those results and the integrated transaction were unmeasured.

## Mint observations

`Attestation.NetMintField` names the ledger premise that each asset has one net
quantity. The public Singular transaction view represents the field as a list.
`Assets.mintQty` sums the entries for the exact policy and name. The relying
script requires the sum to be +1, so a canceled mint and burn cannot serve.
`Attestation.InvokesMintPolicies` records that a nonzero net quantity invokes
that policy in the same transaction. Holding an asset in an input, in a
continuing output or in change supplies no mint. Burning a token later requires
no new signature or receipt evidence. A cleanup that only spends ordinary
holdings and creates ordinary change retains every checkpoint UTxO.

The application booking reads its own ordered outputs and mint directly.
The economic registry instead asks `bookingTx` for the mint indexed by the
request's creating transaction. At booking the controller's application mint
must read that ledger transaction and its actual request at the stated index.
The registry's booking, reachability and fold-admission results inherit this
projection. In the connected example the indexed mint equals transaction
100's mint and the request is its output zero.

At a local checkpoint step the relayer (rotation), hunter (freeze) or
convictor supplies the transaction consuming the live checkpoint.
`Step`, `LocalEvent` and their system-history consequences use a decoded
environment. Reading one of these as a ledger fact requires matching the
selected input, its script and the observed mint to the executing spend. At
conviction the selected convicted output must also be the indexed output that
spend creates. The registry's economic conviction read requires the same
correspondence. `AdvanceAt` takes the matching named input and advance
correspondence as hypotheses. `CarrierHistory.spend` additionally relates a
ledger transition and its created output to the executed step. The connected
examples establish these matches for the rotation in 103 and conviction in
105. A free-standing local trace alone supplies only the projected read.

The application can check multiple indexed bookings in one transaction.
For two checkpoint inputs, `two_checkpoint_spends_need_two_attestations`
assumes both local steps accept and each input carries its own decoded
state, active token and lovelace. It proves the two distinct mint entries
under the stated naming premise. A joint ledger history producing and
spending both checkpoints remains open. The system's local transition
updates one identifier per event.

A transaction whose entire mint field is negative supplies no fresh claim.
A top-up checks the pool contribution and the existing top-up flag regardless
of evidence reads. Releasing a convicted checkpoint still requires the
termination approval. Burns under a distinct policy leave that check intact.
A cleanup preserves the outputs of a checkpoint script when it consumes and
creates none there. Burns may also accompany changes to checkpoints.

Each relying script is parameterized by its published attestation policy.
The booking claim binds the application policy, output index in this
transaction, initial datum and committed lovelace. The advance, freeze and
conviction claims bind their kind, the relying checkpoint script and the
reference of the input actually consumed. The convicted output index selects the
conviction transaction's observation. Including the creating transaction's
own hash in a booking claim is unnecessary. The claim digest and the distinct
policy identifiers belong to the deployment. `FaithfulNames` states the
collision assumption for the particular two preimages being distinguished.

`Policy.authorizes` takes the evidence verification for this transaction and
claim as an input. For booking the controller supplies inception signatures and
receipts to the booking policy. For advance the relayer, or the hunter for a
freeze, supplies the witnessed rotation to the advance policy. For deposit the
checkpoint additionally verifies the deposit intent signed by the successor
keys. The convictor supplies the rival and the commitment to the separate
enforcement and entitlement policies. A positive mint requires a verified
claim, a nonempty name and exactly +1. The burn branch permits only negative
entries of its policy without evidence. The earlier hash proof in a booking
has its own lifetime.

In the connected custody example, transaction 105 consumes 103#0 and creates
the convicted checkpoint at 105#0. Its mint contains both conviction attestations
and both appear in ordinary change. This is a checked ledger observation inside
Lean. Production policy execution, faithful bytes, the deployed scripts and a
settled local-chain conviction remain implementation obligations. The
never-rotated refusal is proved in Lean; on-chain validator evidence remains
outstanding.

For the custody proof, the ledger supplies the spending inputs, transaction
identity, output indices and UTxO changes at every observed step. A reader
must establish the completeness of that history. The checkpoint spend reads
its old holding and writes the new datum and active token
(`validators/checkpoint_register.ak` 508–538). The termination booker spends
the named convicted input and places the approval at the request output
(`application/termination.ak` 76–92 and 107–144). Public registry history
and the assumed finite encoding and collision freedom supply the one-token
bound. Under these premises, `Custody.approval_spends_conviction_output`
identifies the minted approval's input and the exact checkpoint edge that
created it. A bare economic registry replay records its decoded observations. A reader
establishes the carrier history by following the active token through the ledger.

The termination booker supplies the convicted reference and the request index in
the mint transaction. The ledger identifies the transaction that created each
output. `Transaction.bookingSpend` reads the request at that index, matches its
reference and lovelace, and uses the configured checkpoint credential and the
named input to recover its native position. With the public registry history
and the observed carrier history, `booking_receipt_provenance` identifies both
the producing conviction and its authenticated live writer. The economic entry stores the input reference, identifier, epoch and sequence.

In the model, at the checkpoint spend, the conviction mint reads the rival and the carried predecessor.
The local, the claimed and suspended, and the registry machine take the spent
tip as it is given: its bound and its earlier roster are compared with the
registry's record by the system machine only.
For the outgoing minimum the conviction mint is also meant to read the
predecessor's witnesses and the registry's bound, which it does not do yet
([#573](https://github.com/lambdasistemi/cardano-keri/issues/573)).
The ledger assigns the transaction and index of its convicted output.
`Env.convictionSpend` represents these reads together. The system retains
the record as history, and the carrier path checks the index and creating
transaction against its actual output. The booking certificate compares that
record with the economic history of the same spend. The termination mint
reads the convicted input, and the Singular folder processes the admitted
request under its existing custody rule. See
`Custody.booked_carrier_shares_observation` for the joined history.


For a recorded termination, `ReceiptMatches` identifies the stored association,
the pending entry immediately before the fold and its actual consumed input.
The folder submits the public fold. The ledger supplies its inputs and outputs.
The system proof follows the association through intervening events to its
booking and the earlier conviction. A reader must supply a faithful path from
deployment. Acceptance of the earlier spent-tip comparison is the conclusion
about evidence that the recorded leaf supports.

## Ordinary inception prefix at booking

The controller supplies the signed inception and its attachments in the booking
transaction. The inception attestation policy reads them for the request at the
specified output index. In `Application.InceptionPrefix.Reads`, `decodeEvidence`
decodes the event, the original witness list and the seals from that body and
checks the attachments against its exact signed bytes. A valid structure includes
verification of the event's own SAID. Qualified keys and AIDs retain their CESR
codes when interpreted as model identities. The CESR decoder supplies the hard
code of the full qualified identifier. For a self-addressing identifier,
`deriveIdentifier` computes the qualified digest of the prescribed serialization
using the identifier's own code. The event SAID and identifier can use different
digest codes. [keripy 1.3.5 digest derivation](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/serdering.py#L745-L770)

The booking policy opens the writer in the committed initial datum using the
same evidence. The technical implementation of `openTip` must verify the
datum's commitment against that opening. Lean compares the opened writer, AID,
keys, thresholds and witnesses and runs the signature and witness quorum checks.
The one basic prefix it admits is a non-transferable one: it checks the sole
qualified key and the numeric threshold one, and requires empty next
commitments, witnesses and seals. A transferable basic prefix is refused,
whatever its inception promises: it fixes its first key alone, so whoever holds
that key can sign another inception under the same identifier, with next keys
and witnesses of their own
([issue 1006](https://github.com/lambdasistemi/cardano-keri/issues/1006)).
Main's validator still admits it; the conformance report says so.

A self-addressing identifier is bound to its body by a digest. That two bodies
with one digest are one body is a premise. Lean does not claim it:
`self_addressing_bookings_derive_one_digest` concludes only that the bytes of
two bookings of one identifier both derive it.
The numeric signing threshold must be positive. The next threshold's width
must fit the signed list of next digests. A weighted declaration must have at
least one clause. Each clause and each nested group of members must reach
one. For example, two `1/3` weights in a single clause fail, and two signed
`2/4` weights satisfy it. A numeric zero is permitted for the next declaration. [keripy 1.3.5 threshold construction](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/eventing.py#L694-L716)

The configuration traits of an inception (its `c` list, for example `EO`, `DND`,
`NB`) are part of the signed bytes and of the event's own digest, and are not
part of the model's event content. The registry binds them as signed: the
booking's binding reads the list from the event bytes, and the registry does not
interpret it. A list that is not a list of strings is refused like any other
spelling of the inception that is not the canonical one. A trait that would
restrict later events (establishment only, do not delegate) is not enforced by
the registry; a reader that relies on such a trait reads it from the event
bytes, which the event digest fixes.

System registration reads the booking evidence indexed by the identifier and
initial datum through `Env.inceptionBytes`. Its issuer and system readers both
apply `OpeningReads.accepts` to the same decoded fields. `admitted_initial_history`
states the correspondence when both readers open the same indexed bytes with
the same public decoders. The simulator interprets prefix codes and
digests from finite public read tables. A trace without such a table uses
synthetic digest identifiers, each recorded inception deriving its own.

The model puts no size limit on the signed inception: `decodeEvidence` and
`deriveIdentifier` are functions of the event bytes alone. The implementation
does. A registration, a booking, an advance and an enforcement refuse an event
above 2,048 bytes (two BLAKE3 chunks) with the length error. This bound is a
technical limit of the transaction budget, not a rule of the model: an
inception above it is registrable by no deployed program, and raising the bound
changes no theorem. The earlier bound, 1,024 bytes (one chunk), is replaced.

An event over 1,024 bytes has its BLAKE3 digest computed as a tree of
1,024-byte chunks, one chunk per transaction. A transaction that computes a
chunk's chaining value mints one certificate token whose asset name is
`blake2b_256(index ‖ chunk ‖ value)`, the index as eight big-endian bytes and
the value as the 32 bytes just computed; the certificate policy mints nothing
else and permits every burn. The premint cuts the digest preimage into chunks
itself and requires, for each chunk, a certificate for (index, chunk, claimed
value) in a reference input or burned in its own transaction, and the digest
combined from the claimed values to equal the event's own digest. A forged
certificate needs two different (index, chunk, value) triples with one
BLAKE2b-256 name: a collision. That is the collision-freedom premise of the
finite-encoding and collision-freedom row of the table above, extended by name to the names of certificate
tokens. The certificates are public chain data any role can read, so nothing
passes between roles off chain.

The booking and advance bindings of an event cost memory in proportion to the length of its anchor, about 14,150 per byte
measured, against a limit of 16.5 million per transaction. An event whose anchor is longer than about 1,030 bytes is
therefore refused by cost at booking and advance, below the size bound. This is a measured limit of the implementation, not a
rule of the model; `docs/architecture/chunk-certificate-costs.md` gives the numbers and the command that prints them.

After the fold, the reader decodes the kind from the AID of the delivered datum.
[keripy 1.3.5 prefix classes](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/coring.py#L610-L683)
and [inception checks](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/serdering.py#L1564-L1610).

## Checkpoint freshness

The freshness model (`CardanoKeri/Freshness/`, design page
`docs/design/checkpoint-freshness.md`) takes four facts from outside the chain.

| Premise | Who discharges it, and where |
| --- | --- |
| A witness whose key the attacker does not hold reports, when queried, the log up to the last event it receipted, dated with the current time (`Action.query`). It may be behind the log: an event is accepted once `bt` of its roster receipt it, and a witness cut by a rotation need never see it. The model represents that lag (`State.seen`, `Event.receipts`). | The witness operator, by running an honest witness and keeping its non-transferable key secret, including after the witness is retired from the log. The mint transaction verifies only the signatures, against the witness list the checkpoint holds. |
| Witness publicity (`State.witnessesPublic`). | The witnesses' operators, off chain; it can change after registration. A third party (hunter, benefactor, consumer) that obtains replies and events relies on it in its own query, mint and advance transactions. A benefactor checks it before paying for an unwilling identifier's checkpoint. No transaction can check it. |
| What the controller's agent serves while the witnesses are private (`Action.serve`). | The controller's agent. A third party advancing the checkpoint or presenting anchors uses what it was served, and nothing proves that it was the whole log. |
| The token name is the digest of the attested facts. | The attestation policy computes `blake2b_256` of the facts at mint; the consumer recomputes it from the facts in its redeemer. The model identifies the token with its facts, which assumes collision freedom for the pair of facts compared. |

The controller's agent obtains the replies of a willing controller's own
witnesses whatever their publicity (#725, step 1). The consumer never contacts
a witness: the mint verifies signatures against the witness keys the
checkpoint already holds, and the consumer reads the token by reference.

A suspension claim (`Action.suspend`) is presented by any party that
obtains the rotation following the checkpoint's establishment event: from the
public witnesses, from what the controller's agent serves, or as the willing
controller. The claim transaction checks that the rotation is signed by the
keys whose digest the checkpoint commits as next and locks the bond. It cannot
check that the rotation lacks the outgoing quorum, since the claimant chooses
the receipts it shows. A refuter (`Action.refute`) obtains the outgoing-quorum
receipts over the same rotation from the witnesses that issued them, at any
time before the claim settles; the refutation transaction checks them against the checkpoint's roster
and the registry's fault bound. A lifter (`Action.lift`) obtains the same
receipts at any later time and re-posts the freeze bond. A settlement pays the
freeze bond to the claimant and returns the claimant's own stake with it.

Receipts carry the instant they were given (`Event.receipts`). A witness may
receipt an event after it was made (`Action.receipt`), from the roster that
accepts it or, for a rotation, from the outgoing roster: later evidence may
complete a missing quorum (principle XIV). The relayer, refuter or lifter
obtains those receipts from the witnesses that issued them.

The progress of a suspension claim is an external premise: once its window has
elapsed, some party submits the settlement transaction. The model states only
that the settlement is then enabled (`settlement_enabled`); until a settlement
is submitted, a refutation remains possible and the two race.

Witness publicity is logged with its instant (`State.publicity`), so a promise
about publicity covers the interval it relies on, not only the final state.

Every observation of the model takes its own instant: a reply, a receipt, a
publicity change and every transaction happen strictly after what precedes
them, so time is the total order of the model (the chain orders transactions;
KERI orders events by first-seen). Ages and windows are measured on that time.
