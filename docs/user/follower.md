# The follower — indexed chain state from a node socket

!!! note "What ships, and the accepted design"
    Unless a paragraph below is marked as preprod or `main` today, it
    describes the accepted design (D-036 to D-040). In that design an
    identity is **active** until it is convicted: there is no owner exit, no
    parking and no revival. A duplicity proof enters pending custody; its
    associated Registry fold makes it **convicted** (terminal); there is no
    withdraw; a `deposit` rotation is the
    unfreeze; and the **poison**, the owner's own lock on the checkpoint,
    lasts one epoch and is cleared by rotation. Play the
    [checkpoint simulation](../simulator/index.html).
    What ships today is the V1 checkpoint with role addresses.


Asking a Cardano node "what UTxOs sit at this address?" over its local socket
walks the whole UTxO set: it stalls the node and does not scale. The follower
library is what every watcher process (relayer, hunter — anyone paid to land
rotations — and the future hosted
endpoint) uses instead — an in-process component that follows the chain block
by block over a **node socket alone** and keeps a local table of the
checkpoints that are live right now, converging on the canonical chain when
the chain forks.

## What it indexes

The follower always registers the deployment's checkpoint address, plus every
configured funding address and the optional board address, with the upstream
`Cardano.Node.Client.UTxOIndexer.Follower.withChainSyncFollower` bring-up. The
upstream store then holds the live UTxOs at those addresses. The UTxOs at the
checkpoint address are the live-checkpoint candidates. An indexed output is
recognised as a checkpoint at read time, not at index time: it carries an asset
of the manifest's checkpoint policy id whose asset name is the AID-derived
name, and whose inline datum decodes as `CheckpointDatumV1`. This repo owns the
derived view
(`Cardano.KERI.Indexer.Reads`) and its codecs
(`Cardano.KERI.Indexer.Codecs`); it does not own chain-sync, the reconnect
loop, or the rollback engine — those are consumed from
`cardano-node-clients`, not written here.

## The D1 derived-view decision

Story #175 was written expecting this repo to own an `IndexerHandler` and
its exact inverse (the code that decides what a block adds and removes from
the store). Measurement showed that seam is not reachable: the upstream
follower's `ChainSyncConfig.csHandlers` is typed
`NonEmpty (IndexerHandler Cols [UtxoOp])`, monomorphic in a closed
four-constructor `Cols` GADT and a fixed inverse payload. A second consumer
(`cardano-mpfs-offchain`) hit the same wall and hand-rolled a 321-line
follower rather than reuse the upstream one.

The ruling (design **D1**) is: index every checkpoint-address UTxO with the
upstream's existing `liveUtxoHandler`, and derive the checkpoint-shaped view
as a pure read over that store. `Cardano.KERI.Indexer.Reads.checkpointForAid`
decodes the live checkpoint set on every read rather than maintaining a
precomputed AID-keyed index — at M1 scale (tens to hundreds of registered
AIDs) that is not a cost worth engineering around.

**Rollback exactness is inherited and verified at the KERI seam.** Every
mutation for a block commits in one store transaction together with its
rollback point. The upstream engine owns that boundary; KERI registers only
its upstream `liveUtxoHandler` inside it and derives checkpoint and payer
views directly from the committed store. A deterministic test first proves
its instrument by putting the crash outside that transaction and observing
partial derived state with no rollback point. It then injects the same failure
as a second handler inside KERI's production composition and observes an
empty store, empty derived views, and no rollback point. The succeeding run
commits all three together. There is no KERI side cache, derived file, memo,
or `IORef` that could survive the failed transaction or a rollback.

A consumer-local live fork drill that tried to re-prove the engine by
snapshotting and restoring a real node's database duplicated upstream
machinery in the wrong repository; it has been retired (see
[`chain-follower#29`](https://github.com/lambdasistemi/chain-follower/issues/29)).

## Configuring the library

A host creates an `IndexerConfig`, passes it with the deployment `Manifest` to
`Cardano.KERI.Indexer.Follower.mkChainSyncConfig`, opens the configured store
with the upstream indexer, and supplies both to
`withChainSyncFollower`.
[`cardano-keri#188`](https://github.com/lambdasistemi/cardano-keri/issues/188)
built exactly this composition into a runnable proof; the `ckeri-query`
service (#176) and the packaged `ckeri status` command's local backend (#177)
are its production consumers today.

`IndexerConfig` has an `opt-env-conf` surface for the node socket, network
magic, Byron epoch size, security parameter `k`, store path, funding
addresses, optional board address, and optional cold-boot start point. Its
start point uses the paired `--start-slot` / `--start-block-hash` options or
`CKERI_START_SLOT` / `CKERI_START_BLOCK_HASH`; the socket environment field is
`CKERI_NODE_SOCKET`. A host needs no HTTP index, third-party service, or extra
credential: it points the library at a reachable `cardano-node` N2C socket,
and the follower indexes from genesis or the configured cold start.

### Cold-only start point — the young-store fail-closed case

`--start-slot`/`--start-block-hash` is a **cold-boot start only**. Once the
store has retained rollback rows from a prior run, a warm boot offers only
the store's own `getResumePoints` — the persisted intersection candidates,
newest first — and resumes from there, ignoring the configured start point.
A *young* warm store, whose few retained rows do not intersect the node
(for example, after the node itself was rolled back further than the
store's retention), **fails closed**: it does not silently fall back to
re-using the configured cold-boot point. This is correct but underdocumented
upstream warm-boot behaviour, tracked for documentation and clearer
diagnostics as
[`cardano-node-clients#198`](https://github.com/lambdasistemi/cardano-node-clients/issues/198)
— not a request for a behaviour change and not something this repo works
around locally. If you hit it, the safe recovery is a fresh store with a
configured cold start, not a warm-boot fallback that the store cannot justify.

## Reading it: no node round trip

Once running, a consumer reads the local store directly:

- `checkpointForAid` — the current checkpoint for one AID, or `Nothing`;
- `liveCheckpoints` / `liveCheckpointsWithRejects` — every live checkpoint,
  the latter also returning outputs that failed to decode and why;
- `storePoint` — the store's current chain point, when non-empty;
- `payerUtxos` — every live UTxO at an operator-controlled funding address.

### Payer / funding UTxOs

The relayer and the hunter do not only watch — they **act**, and building a
transaction needs inputs for fees, collateral, and min-ADA. Funding addresses
join the follower's interest set the same way the checkpoint address does —
operators may configure more than one — and `payerUtxos` returns the raw
`(TxIn, TxOut)` pairs a coin selector needs.

The endpoint-board write commands (`board post`, `board update`, `board retire`)
require a local follower store through `--store` or `CKERI_STORE`. The five
`registry` commands take neither the store nor a funding address and open no
follower store. The board commands read no checkpoint: `board post` reads the
board's reference output and the payer UTxOs of the funding address, and
`board update` and `board retire` also read the board catalog, all from the
indexed store. They use those UTxOs to select inputs, reserve collateral, build
and sign in process, and submit through local transaction submission. The payment key must derive the payment
credential in `--funding-address`; a mismatch fails before construction. The
older V1 operator path used Koios for funding discovery; it is preserved in
the [historical preprod cast](../demos/preprod-v1-baseline.md), not the
requirement for the current write path.

## What the follower observes, and when a read is unavailable

A person who reads an answer from the follower's store, directly or through
the [query endpoint](query-endpoint.md), needs to know how far that answer
can be trusted and what an answer that is not given means. This section
declares the technical boundary of the follower as it runs today.

The follower observes one node. It connects to the `cardano-node` reachable
at the configured node socket and follows that node's chain block by block,
including the rollbacks the node announces. It does not verify the chain
itself, does not compare it with a second node, and has no other source. What
it stores is the node's chain, from the configured start point, restricted to
the outputs at the addresses it is told to watch. An output created before the
start point, or at an address that is not watched, is not seen.

The follower also records the tip the node last announced. Two numbers
describe how far an answer reaches. `as_of_slot` is the latest slot the store
had committed inside the read's own transaction; it is null when the store has
recorded nothing yet. `tip_lag_slots` is the distance from that slot to the
last announced tip; it is null when no tip has been observed, or when the
store's slot is ahead of the observed tip. A successful data answer of the
query endpoint carries both, and both are set. The local `ckeri status` read
opens the store without a node connection: it reports `as_of_slot` and no
`tip_lag_slots`.

```mermaid
flowchart LR
  N["Configured node"] -->|"blocks, rollbacks, tip"| F["Follower"]
  F -->|"one committed transaction"| S["Store at as_of_slot"]
  S --> G{"Readiness check"}
  G -->|"ready: answer with as_of_slot and lag"| A["Data answer"]
  G -->|"not ready: reason, no data"| U["503 on the data routes"]
```

The readiness check says ready only when all of these hold at once: the
connection to the node is up, the store has a committed slot, a tip has been
observed, the tip is not behind the store's slot, and the tip lag is **at most
60 slots**. The limit is inclusive: a lag of exactly 60 slots is ready, and a
lag of 61 slots is not. The follower library is configured with the same
60-slot threshold.

| What the follower sees | The readiness check says |
| --- | --- |
| Node connected, tip lag 0 to 60 slots | ready |
| Node connected, tip lag 61 slots or more | not ready, the reason names the lag limit |
| Node disconnected | not ready, whatever the store holds |
| No committed slot yet, or no tip observed yet | not ready |
| Store slot ahead of the observed tip | not ready |

The query endpoint applies the check in two ways. `GET /ready` always answers
with HTTP status 200 and reports `ready` as true or false with the reason. The
data routes, `/checkpoint`, `/board` and `/watchability`, answer with HTTP
status 503 and the readiness fields, and with no data at all, whenever the
check says not ready. The documentation routes, `/swagger.json` and
`/swagger-ui`, are served whether or not the check says ready.

A not-ready answer is not an absence. A 503 from a data route says nothing
about whether the output exists, and its body carries no payload, not even an
empty one, so an empty answer cannot be mistaken for "nothing is there". Only
a ready data answer can say that nothing was found, and then it says only that
the store, as of its slot, holds no such output. That is weaker than "no such
output exists": an output created in the last 60 slots may not be indexed yet,
and an output created before the configured start point is never indexed. The
local `ckeri status` read applies no readiness check at all. An empty answer
from it says only that the store holds nothing as of the slot it reports, and
it cannot say how far that slot is behind the chain.

## The registry reader

The same follower also serves the registry design. A reader started with a release
identity file, in place of a deployment manifest, follows the checkpoint validator of
that release, plus the configured funding and board addresses. It classifies each
output at the validator under that release: a live checkpoint, a pending termination,
or an output that is none of those, which is refused. The registry service's routes
answer from that classification. The identity route gives an AID's live holding only
when exactly one live checkpoint of the registry is held for it. A ready service that
holds no live checkpoint, or more than one, answers `unavailable` with its reason, and
a service that is not ready answers that it is unavailable. Neither is a statement
that the identity is absent.

How far behind the node's tip the store may be before the registry reader stops
answering is not a number of this project. It is a setting of the deployment, given
when the reader is started, and it applies to every answer that reader gives from its store, `/ready` included; the documentation of the interface (`/swagger.json`) is served regardless and carries no lag. The
reason is the network: how long a slot lasts and how often blocks arrive decide what
lag is normal for a healthy store, so no single figure suits every network. A reader
whose lag is within its ceiling answers; a reader beyond it, or without a connection to
the node, or without a tip, answers that it is not ready. Each answer states its lag, and
the ceiling in force is stated by `/ready` and by the identity route, so a relying party
that needs a narrower tolerance applies its own to the lag it reads. The
[ceiling is described with the query endpoint](query-endpoint.md#the-registry-services-ceiling).
Judging whether an observation is current enough to consume is, in the model of the
registry, the integration's: the design page records that boundary in its row
[current reference and holding movement](../design/consumer-identity.md#what-the-interpretation-must-establish).

The registry reader keeps its own store directory, which starts empty and is never the
store of the version 1 follower, and it is served at its own endpoint. The reader
refuses a store recorded for another release or for the other design, before it reads
anything. The [identity route](query-endpoint.md#get-identityaid-the-registry-services-live-holding)
describes what it answers.

## What it deliberately does not do

- No chain-sync client, reconnect loop, or rollback engine of its own —
  those are `cardano-node-clients` responsibilities, consumed not written.
- No HTTP index, no Koios, no third-party data source of any kind. The
  packaged `ckeri status` command's local backend is a thin batch reader
  over this library's store, added separately in `specs/177-backends`.
- No node database snapshot/restore, no process signalling, and no
  hand-rolled N2C chain-sync recorder/intersector — the retired
  consumer-local fork drill duplicated upstream machinery this repo does
  not own; its audit and follow-ups are recorded in
  [`chain-follower#29`](https://github.com/lambdasistemi/chain-follower/issues/29)
  and [`cardano-node-clients#197`](https://github.com/lambdasistemi/cardano-node-clients/issues/197).
- No standalone interactive process of its own: the temporary follower
  executable and its interactive local-store prompt existed only while
  story #175/#188 needed a runnable proof and have been retired now that the
  packaged `ckeri status` command and the `ckeri-query` service (#176)
  are the production surfaces reading this store.

## Proof: the live composition smoke

Unit and property tests exercise the derived view and rollback exactness
against the real upstream store and handler path, without a live node. One
additional live-boundary smoke closes the gap those tests cannot see: it
brings up a real `cardano-node` devnet, posts a real checkpoint registration
transaction, starts the production follower — the same
`Cardano.KERI.Indexer.Follower.mkChainSyncConfig` +
`withChainSyncFollower` composition described above — from a configured,
non-`Origin` point over the real N2C socket the devnet exposes, and reads the
registered checkpoint back through `checkpointForAid`, asserting the decoded
datum matches what was registered. No Koios, no mock follower, no seeded
store: the read genuinely comes from the node the test itself drove.

Run it explicitly with:

```console
$ just ci-live
```

`ci-live` is Linux/x86_64-only (it spawns a real `cardano-node`); on any
other platform it fails immediately with an explicit unsupported-platform
message rather than silently doing nothing. It is proved able to fail: the
live datum assertion was deliberately broken, `just ci-live` was run and
captured a non-zero exit against the full live path, and only then was the
correct assertion restored and the same command captured green.
