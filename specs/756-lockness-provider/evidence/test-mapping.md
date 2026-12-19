# Where each test of the removed Koios read path went

Every test of the three removed Koios specs and the Koios test stand-in is
accounted for. "Moved upstream" means the assertion is about the client that
Singular and haskell-lockness own (paging, wire decoding, recorded-body
hashes, network-time pinning of the client); it is exercised by their own
suites and cannot be asked of ckeri any more because ckeri holds no client.
Everything ckeri decides itself stays in this repository, over the
provider interface.

## The reads of a registry runtime (removed: the Koios reads spec)

| removed assertion | now |
|---|---|
| outputs at an address are the rows of every page | moved upstream (the provider pages) |
| an empty answer is an empty list | moved upstream |
| incomplete page, undecodable body, unrecorded request are refused | moved upstream |
| an output at another address than the one asked is refused by name | registry session reads spec (address check over the provider session) |
| the same, for an output an earlier staged transaction spends | registry session reads spec, staged view laid over the checked answer |
| exact references: one read of each, no other query, live ones only | registry session reads spec |
| no references: no session acquired | registry session reads spec |
| a missing reference is left out; another failure is refused by name | registry session reads spec |
| a booking is refused as reference-outputs-missing and nothing is sent | registry session reads spec, over a session that does not hold the published output |
| protocol parameters read from the node's JSON form; undecodable; unrecorded | moved upstream |
| a tip stated in another second than its slot; clock read once; clock beyond horizon; slot zero; undecodable tip; unrecorded tip | moved upstream (the provider validates the tip against the pinned network time); the window ckeri derives from the tip is in the validity end spec |
| network time refuses bytes other than the pinned ones | moved upstream |
| evaluation answers each purpose with positive units inside the maximum | registry session reads spec |
| evaluation equals the ledger's own evaluator over an independent era history | registry session reads spec |
| evaluation refuses an input the session does not hold, by the session's name | registry session reads spec |
| evaluation refuses protocol parameters of another major than the pinned one | registry session reads spec |
| evaluation reads its inputs through the session; no scripts means no purpose | registry session reads spec |
| nine recordings load under one schema revision; request, revision, time and hash kept; one changed byte is refused | moved upstream (the recordings loader is the provider test support's); the recordings kept here are listed with their provenance |
| tip from Koios, slot start and horizon from the pinned time | moved upstream |
| outputs of the recorded wallet addresses, with the reference script of the first output | recorded wallet spec: fifteen outputs, six carrying a reference script, read through the provider over the recording |
| the references of the other spent-or-not answer are unspent | moved upstream |

## The registry runtime over Koios (removed: the Koios registry runtime spec)

| removed assertion | now |
|---|---|
| the runtime reaches the part that reads it and no other | provider-runtime parts are exercised by every command spec over the provider |
| reads over the transport with the token from its file, shown nowhere | command spec over a provider: the token file is passed to construction and its content never appears in the output |
| a network whose time is not pinned is refused before any request | refused by Singular's construction; ckeri shows its refusal text (see behaviour changes) |
| an unreadable token file is refused before any request | same |
| an answer marked partial is a named failure | moved upstream |

## Other specs

| spec | change |
|---|---|
| derivation from recorded Koios answers through the wire decoders | removed: the decoders are upstream; derivation stays covered over provider sessions in the derivation spec |
| validity end | the tip is served by a loopback provider service; a refused or unavailable service is a node-unavailable refusal |
| replay, fold discovery, booking shape, golden receipt, readback | histories are served through the token path of a session |

## The recorded provider refuses a burned token

The recorded session of the specs answers `tokenPath` the way the provider does: a token that no
live output holds is refused as "no live output holds the token". An earlier version answered from
the whole recorded history and so showed the readback of a booked identifier working over the
approval token, which the fold burns; the development-network shard of registry register and fold
showed the provider refusing it. The readback specs that follow the booking through the approval
token are therefore red until the provider offers a read of a transaction by its id (open question to
the desk); they are not weakened to pass.

## Repair after the first review: four classes of assertion, now through the provider

| class | removed check | replacement (module, group) | each fails when |
|---|---|---|---|
| partial answers | validity end spec: a tip with status 206, and a range that starts after the first row, refused; the address page marked partial and the page that says more rows exist refused | `RegistryValidityEndSpec` "a tip the provider does not give, and a tip it gives with a partial marker": 503 and 400 refused, 206 and the partial range read as the tip, over the real provider; `RegistryProviderOpenerSpec` "an address page the service marks as partial": a page of one plain row announced as two rows, with the status 200 and with the status 206, each refused with Singular's unavailable refusal; the same row announced as the only one is read (the control); only that refusal passes, any other exception or a timeout fails | an address page answered partially is read as the whole wallet. The tip is one whole row, so a partial marker on the tip is not a refusal: those two shapes assert that the tip is read and the deployment goes on |
| observation | the tip, the slot starts, the horizon, the clock read once, the second of a tip, slot zero, slots of a tenth of a second | `RegistrySessionReadsSpec` "the observation": slots 100 to 109 of a tenth of a second, a tip one second off on both slot lengths, two tips on five-hundred-slot epochs with their horizons, slot zero with slots of twenty seconds, the clock read once, a clock beyond the horizon | the check of the second is off, the clock is read twice, or the horizon is not the last slot the ledger converts (mutants recorded below) |
| wallet | the six references that carry a script, a publication they do not pay, the refusal of a 980,000,000 lovelace publication, and the control without scripts | `RegistryRecordedWalletSpec` "the wallet outputs that carry a reference script": the six references are written down, read again from the rows of the recording without the provider, and checked against the provider's read; the three publications are run over the provider's outputs and over outputs built from the rows | a script is moved to another reference, or a scripted output is spent when the others do not cover the payment (mutant recorded below) |
| runtime | each field of the runtime reaches its own part and no other; the token is sent with every request; a provider that cannot be built asks the service nothing; an unpinned network is refused | `RegistryProviderOpenerSpec`: the sentinel parts, then the real provider over the recordings with a counted service; a network whose time is not pinned is refused by the missing network time (the observation read) and the same service answers the pinned network | a field reaches another part, the token is not sent, a request is made before the refusal of an unreadable token, or the refusal is not the network time's |

### Mutants each repaired class was seen to fail on

| mutant (in production code, restored after the run) | checks that went red |
|---|---|
| the check that a tip is stated in the second its slot starts in, switched off | 2 |
| the machine's clock read twice for one observation | 1 |
| the horizon taken as the first slot the ledger cannot convert, not the last one it can | 4 |
| both filters that keep an output carrying a reference script out of the payer's funds switched off | 4 |
| the runtime's clock field routed through another part | 1 |
| the booking window refusing when the clock is far past the tip | 1 |

## Repair after the second review: the provider's operations are in the command's trace

| removed or missing check | replacement (module, group) | fails when |
|---|---|---|
| each operation of the former request-by-request evidence appears in the command's own trace | trace spec, "the operations a command asks of the provider are in its trace": for none, one and three sessions of reads, the trace holds the profile, the network time and the outputs read of each session in order, one opening and one closing for each session, and each operation answered | the provider drops its events (the opener built without the command's trace), loses one operation, or reports an operation nobody asked for |

| mutant (in production code, restored after the run) | checks that went red |
|---|---|
| the opener that reports the provider's events to the trace of the command replaced by one that reports to no trace | 2 (the one-session and three-session cases; the none case stays green, which is the control that the count is of operations asked) |

## Repair after the third review: the read that finds the registry is in the command's trace

The read that finds the registry a command acts on (the locator, configuration and state outputs, read by asset) was made over a provider built with no trace, in every command that resolves before its write. Every provider the commands build is now built with the command's trace, except the read-only commands (status, checkpoint, attestation read), which keep no trace.

| removed or missing check | replacement (module, group) | fails when |
|---|---|---|
| the read of the registry appears in the command's own trace, for each command that makes it | trace spec, "the read that finds the registry a command acts on is in the command's trace": register, fold, return, advance, overlay, attestation publish, mint and burn are each run to the end of that read, over a service that replays the wallet's outputs, with the trace written to a file; the file holds the profile, the network time and the outputs read, in that order | a command resolves the registry over a provider built with no trace, or reports to another trace than the command's |

| mutant (the production code of the previous head, with the new group run over it) | checks that went red |
|---|---|
| the resolving read built with no trace (the state of the head before this repair) | 8 of 8 (each command expected the three operations and got none); the three provider-level cases stay green |

## Repair after the fourth review: the stop after a send keeps a service's text out

The groups of the provider refusal spec that stop a deploy and a register after a transaction was sent ("a stop after a transaction of the run was sent is never node-unavailable") asserted only the class of the stop. They now also require that no text a service sent is in the receipt or either output, and, for the failure that carries such text, that the receipt says it was withheld.

| removed or missing check | replacement (module, group) | fails when |
|---|---|---|
| a refused read after a send withholds the service's text, as a refused read before the first send does | provider refusal spec, "a stop after a transaction of the run was sent is never node-unavailable": deploy and register, for the network differing, the provider unavailable and the provider failing at its backend: the service's words are in no output; for the unavailable provider the receipt carries the withheld mark | a build prints the text a service sent in the refusal of a run that has already sent |

| mutant (in production code, restored after the run) | checks that went red |
|---|---|
| the one place the commands say a provider outage prints the withheld text beside the failure | 2 (deploy and register, the provider unavailable, after a send); the four cases whose failure carries no service text stay green |

## Merge of the checkpoint-suspension work (main at 281160f1)

The branch main carried changes to three specs this branch had replaced, and to the readback and derivation modules this branch moved. Each change lands in its replacement:

| change on main | where it lands here |
|---|---|
| the minimum ada of a deployment is 5 ADA in the command spec over Koios | the same value in the provider command spec (`RegistryLedgerCommandSpec`, already merged) |
| the same value in the recorded-wallet deployment spec over Koios | `RegistryRecordedWalletSpec` |
| a deployment hands over ten transactions, not nine | `RegistryValidityEndSpec`, every count and range |
| the claim policy is derived and published, the readback and the writer walk know the suspend, settle and refute moves | `registry-runtime` derivation and readback modules; the booking transaction is still read by its id |
| the suspension journey deploys a registry in process | `E2E.Registry.Suspension` opens the provider as the other journeys do (`withRegistryProvider`, `providerRuntimeOf`); no Koios outside construction (`scripts/check-koios-confined.sh`) |

## Booking transaction read by its id (Singular 3.1.0)

| behaviour | executable check |
|---|---|
| the booking transaction is read by the id the request names, even when the history of the approval token cannot be read at all | `RegistryReadbackSpec` "the booking transaction is read by the id the request names"; red on the previous readback (`ProviderUnreachable AtBookingTransaction`), green on this one |
| an id the provider's archive does not hold is a refusal naming the transaction, never its absence | `RegistryReadbackSpec` "the archive of the provider does not hold the booking transaction: the read is refused and names the transaction" |
| the outputs a booking spends, when its evidence is not inline, are read from the producing transactions by id | `RegistryWriterEvidenceSpec` (archive fixture serves the producing transactions) |

## Merge of the signer rules (main at bd9cb1b8)

Main added the payer's address to the overlay command and rules that judge the transactions the signer builds. One spec changed on both sides.

| change on main | where it lands here |
|---|---|
| `ckeri registry overlay` takes `--payer`, the address the burn pays from, and writes it into the overlay | `Command/Overlay.hs` and `Command/Line.hs` as merged; with a valid payer, blueprint and new output the command looks up the registry through the provider, as the other commands do, and an unavailable service stops it before it writes; the payer field adds no read of its own, and nothing outside provider construction names Koios |
| the overlay command spec reads the token text and the payer's key hashes | `RegistryOverlayCommandSpec` keeps this branch's token text (from the ledger's own hash types, not the Koios wire module) and main's payer checks; the imports of both are joined |
| the attestation journey writes its overlays with the payer and refuses an overlay without one | `E2E.Registry.InstalledBookFold` as merged; it runs in the attestation commands shard |
| the signer rules run over the devnet transactions as built and as altered | the `signer-rules` check main added, run at the merge head |
