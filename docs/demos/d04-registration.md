# Registry backed registration — 2026-12-07 target

!!! info "Plan"
    This page describes work that cardano-keri 0.7.0 does not do. It is a plan,
    not a description of the released system: see [What 0.7.0 does](../what-it-does.md).

**Story.** As an identity controller, I want my witnessed inception to establish one on-chain checkpoint, so that another party cannot register the same identity as a second live incarnation.

**Planned release tag:** Cardano KERI `v1.0.0` (identity core). This names the milestone target; intermediate plays use release candidates, and the tag waits for the release gate of the preprod release journey and its preprod evidence.

This is a dated review target from the [live project card](https://github.com/orgs/lambdasistemi/projects/4/views/5). **Not yet playable as the connected target.** No confirmed ledger outcome or release acceptance is claimed by this page.

## Planned play and evidence

Given a valid KERI inception and a registry state in which the AID has no live incarnation, after the CK-to-Singular model mapping is accepted; when a registration request is folded and a second registration for the same live AID is attempted; then the connected transaction creates the checkpoint and registry effect required by the accepted model, while the duplicate attempt is refused on chain.

```mermaid
sequenceDiagram
    participant A as Story actor
    participant M as Accepted model
    participant C as Cardano boundary
    A->>M: Prepare the stated evidence
    M-->>A: Check expected transition and refusal
    A->>C: Submit the connected action when implemented
    C-->>A: Read back the actual result or refusal
```

The intended positive observation is: A registry fold and checkpoint mint share one inception proof. The relevant refusal is: A duplicate registration refuses after the first live AID. These are acceptance criteria, not observed results.

## A recorded rehearsal

A rehearsal of this play on a local development network, with a newcomer and a guide, is recorded in [Registration rehearsal](registration-rehearsal.md). It is a rehearsal on test money, not the confirmed preprod outcome this page waits for.

## Preprod operator play

Book the signed inception with `ckeri registry register --kli-export`, have a second wallet run `ckeri registry fold` and read the resulting checkpoint. For this planned preprod recording, capture the original booking, fold and refusal of the duplicate. The [worked private-chain journey](../user/registry-journey.md) supplies the full commands and deployment inputs.

## Presenter path: 10–15 minutes when runnable

| Time | Presenter action | Evidence to inspect |
| --- | --- | --- |
| 0–2 min | State the actor's goal and identify all synthetic inputs. | Pin the exact accepted model and release revisions. |
| 2–5 min | Establish the card's given state through its connected prior operations. | Inspect the actual starting outputs and required evidence. |
| 5–8 min | Run the planned positive action. | Compare fresh readback with the bound model transition. |
| 8–11 min | Run the planned negative control. | Attribute the refusal to the actual boundary. |
| 11–15 min | Review receipts and gaps. | Identify transactions, scripts, witnesses, values and uncovered behavior. |

## Missing interface or receipt

The connected registration builder, the checkpoint mint (by the fold), the read-back of the checkpoint and the refusals at booking and at the fold exist as commands (`ckeri registry register`, `ckeri registry fold`, `ckeri checkpoint`): a booking is refused when a live checkpoint already holds the identifier, and two requests that are both pending are not screened out at booking, the fold stops the duplicate. The read goes through Koios, not a node socket. This page still lacks the record bound to the accepted model: the #324 CK to Singular mapping, the inception bytes and signatures, the registry proof and a confirmed outcome.

The model base visible in this checkout is Cardano KERI commit `0e638fadc987f0cd98f839edd3e3ecd5a09a1b91`. It is a source identity for planning, **not a claim that the later card is already modeled or accepted**. Each claim must bind the accepted model revision for that behavior before promotion. The [Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435) holds affected conflicts. A simulator or source fact cannot replace a confirmed transaction, and no cast of an accepted connected result is available here.

**Tracking:** [KERI #324](https://github.com/lambdasistemi/cardano-keri/issues/324), [Singular #154](https://github.com/lambdasistemi/singular/issues/154), [KERI #435](https://github.com/lambdasistemi/cardano-keri/issues/435) for any unresolved conflict.
