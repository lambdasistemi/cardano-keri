# Dated demo plays

!!! info "Plan"
    This page describes work that cardano-keri 0.7.0 does not do. It is a plan,
    not a description of the released system: see [What 0.7.0 does](../what-it-does.md).

The dates below are the original targets. A registration, an independent fold and an advance ran on preprod on 5 December 2026 ([Witnessed rotation on preprod](../preprod-rotation-demo.md), on the registry design before 0.7.0), and the registration of events over 1,024 bytes ran on preprod on 10 and 11 December 2026 ([preprod record](../architecture/chunk-certificate-preprod-record.md)). No page below is closed by those runs.

As an integrator, I want each dated identity demo to show a real preprod result from keripy `kli` and `ckeri`, so that I can inspect the KERI event, Cardano transaction and fresh readback together.

Every dated play targets **Cardano preprod**. Keripy owns the identity and exports CESR; `ckeri` consumes that export, submits the corresponding Cardano transaction and reads its settled state. A cast is attached only after that exact preprod journey has run. An executable Lean row or a Node simulator remains design evidence and is not a demo cast for this path.

## Indexer contract for the dated plays

The planned recordings use a synced follower and record its chain point and freshness. This is a recording requirement. Current registry commands take a provider and the public deployment records. A Koios fold uses named requests and their history. [Current registry journey](../user/registry-journey.md)

The [V1 baseline cast](preprod-v1-baseline.md) used the older `ckeri` 0.4.0 Koios path and remains an accurate historical recording. Its Koios-backed manifest verification does not certify an indexer-only future play. Singular's persistent registry follower is [Singular #107](https://github.com/lambdasistemi/singular/issues/107).

## Planned major release tags

| Milestone | Plays | Planned tag | Tag gate |
| --- | --- | --- | --- |
| Singular registry handoff | the Singular registry handoff play | Singular `v1.0.0` | Connected registry replay and released archive. |
| Singular naming and escrow | the registry mapping play and the Singular naming play in parallel | Singular `v2.0.0` | Connected acceptance of the Singular naming play. |
| Cardano KERI identity core | the registry mapping play, the plays from registration to the preprod release journey | Cardano KERI `v1.0.0` | The cutover of the preprod release journey, story suite and release artifact. |
| Cardano KERI credential gate | the plays from historical issuer keys to the gated transaction target | Cardano KERI `v2.0.0` | Valid and revoked preprod transactions. |

The table records the original scheduling targets. Singular has published [v1.0.0](https://github.com/lambdasistemi/singular/releases/tag/v1.0.0) and [v1.1.0](https://github.com/lambdasistemi/singular/releases/tag/v1.1.0). Consult the [Cardano KERI release record](https://github.com/lambdasistemi/cardano-keri/releases) separately for its binaries.

The [deployed version 1 checkpoint](../user/m1-preprod-deployment.md) supports a smaller preprod lifecycle. The [recorded keripy and ckeri baseline](preprod-v1-baseline.md) shows a confirmed registration and signed close. It has no Singular registry mapping or ACDC gate. A V1 transaction therefore cannot close a later card whose story requires those features.

| Target | Play | Current boundary |
| --- | --- | --- |
| 23 October 2026 | [Map the Singular registry to Cardano KERI](d02-registry-mapping.md) | Cross-model mapping under review; not yet playable as a connected integration. |

The [Singular naming story](https://github.com/lambdasistemi/singular/issues/174) is a parallel preprod target. Cardano KERI's identity path does not depend on naming or escrow.

## Later targets

A hunter below is anyone paid to land an owner's rotation, or to freeze a
checkpoint whose pool of advance funds cannot pay for one.

- 2026-12-07: [Registry backed registration](d04-registration.md) — connected target not yet playable.
- 2026-12-22: [Register then advance](d05-advance.md) — connected target not yet playable.
- 2027-01-06: [Hunter advance and short pool](d06-hunter.md) — connected target not yet playable.
- 2027-01-21: [Close and conviction](d07-close-convict.md) — connected target not yet playable.
- 2027-02-05: [Commands for identity roles](d08-roles.md) — connected target not yet playable.
- 2027-02-20: [Fifteen identity stories](d09-stories.md) — connected target not yet playable.
- 2027-03-07: [Preprod cutover rehearsal](d10-cutover.md) — connected target not yet playable.
- 2027-03-22: [Preprod release journey](d11-preprod.md) — connected target not yet playable.
- 2027-04-06: [Historical issuer keys](d12-history.md) — connected target not yet playable.
- 2027-04-21: [TEL seal walk](d13-tel.md) — connected target not yet playable.
- 2027-05-06: [Record a revocation](d14-revocation.md) — connected target not yet playable.
- 2027-05-21: [Non-revocation at the gate](d15-nonrevocation.md) — connected target not yet playable.
- 2027-06-05: [ACDC proof package](d16-proof-package.md) — connected target not yet playable.
- 2027-06-20: [Four-link chain and budget](d17-four-link.md) — connected target not yet playable.
- 2027-07-05: [Credential gated rehearsal](d18-gated-rehearsal.md) — connected target not yet playable.
- 2027-07-20: [Credential gated transaction target](d19-gated-target.md) — connected target not yet playable.
