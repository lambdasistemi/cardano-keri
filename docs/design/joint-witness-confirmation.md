# Checking an old AID in a new registry

A verifier can qualify a historical tip by replaying the AID from a witnessed inception in a registry created with a fixed fault bound. An old registry is abandoned. Its recorded tips convey no eligibility in the new registry.

## What the verifier checks

The creator chooses the maximum number of historical witnesses assumed able to sign conflicting rotations, F. For each ordinary rotation, the verifier obtains the N distinct witnesses from the authenticated predecessor. It requires at least floor((N + F) / 2) + 1 of them to have signed the candidate event. It also checks ordinary KERI rotation validity, including the resulting witness tally. Each receipt binds its signer to the same event bytes. A witness in both rosters can count toward both requirements.

For five witnesses and F = 1, the outgoing minimum is four. Even a previous tally of five permits a handover with four outgoing receipts. A new tally of one still requires four outgoing receipts on that rotation. A complete replacement can qualify. If fewer than four former witnesses can supply receipts, a genuine handover can remain ineligible. A history starting with zero witnesses is ineligible from inception.

Two sets of M old signers overlap in at least 2M − N witnesses. The minimum ensures that this exceeds F. The guarantee depends on at most F historical witnesses ever signing both conflicting events, including through later key compromise. It protects a genuine rotation that received its quorum. Availability with F unavailable witnesses additionally requires M ≤ N − F. [Smith, §§11 and 11.5.2](https://raw.githubusercontent.com/SmithSamuelM/Papers/master/whitepapers/KERI_WP_2.x.web.pdf#page=101)

## Evidence available today

Across the sampled GLEIF Root, Internal and External histories there were five rotations. The recovered Provenant history adds one. All six kept the same five witnesses, with a tally of four and five verified witness signatures. Ten other QVI records lacked a verified public binding and retrievable history in the survey. These observations leave the availability of removed-witness receipts in production unresolved. Provenant and GLEIF Internal use delegation, whose separate authorization and supersession rules lie outside the ordinary-rotation proof. [GLEIF discovery](https://gleif-it.github.io/.well-known/oobi/index.json), [Provenant discovery](https://provenant.net/.well-known/keri/oobi/)

In keripy 1.3.5, indexed witness signatures refer to the effective roster for the event. A removed signer has no such index. A separately supplied non-transferable receipt couple identifies its signer and can be verified and stored outside that roster. Export serializes stored couples alongside indexed receipts. This establishes an export path for an already collected receipt. The source and sample leave automatic collection from removed witnesses unverified. [Receipt processing, lines 4013–4051](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/eventing.py), [export, lines 1583–1686](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/db/basing.py)

## Model and implementation boundaries

| User action | Model or implementation boundary |
|---|---|
| Create a registry and enroll an AID | The Lean profile carries the creation policy on each tip and checks the decoded inception. Deployment and booking must bind that policy to the selected registry on chain. |
| Replay or advance a checkpoint | Replay calls the same advance decision for every rotation. The checkpoint validator and client must supply byte-bound receipts and authenticate old and resulting rosters. |
| Present a rival | Ordinary KERI validity and the checkpoint conviction predicate retain their own evidence rules. A failed admission alone supplies no conviction evidence. |
| Use an AID-bound credential | A consumer must authenticate the registry and qualified prefix. An ineligible successor gives no evidence that the earlier tip is current. Certificate spending and freshness require their own authorization evidence. |

The Lean checkpoint machine fixes the profile at creation. Its booking and registration checks require an inception tally between one and the roster size. The certificate for a rotation checks the installed predecessor. Every stored writer in a reachable protected checkpoint replays to that exact tip.

The converse starts with the empty protected checkpoint for one deployment, fault bound, AID, and ledger interpretation. At registration it requires the funded booking terms (slot, refund address, bonds, carrier value and pool), the ordinary registration step, an executed fold receipt delivering the tagged output, and a datum opening that binds the same signed inception and witness roster to that origin. Each rotation spends the state produced by the previous step. Its inputs supply the live state, the ordinary local step at the specified slot (including attestation, payout and any deposit authorization), and the signed rotation opened at the spent epoch and sequence. Given these transaction inputs, successful replay constructs a connected registration and rotation history ending at the exact stored writer. The proof derives the spent writer, epoch and sequence from reachability. It supplies every protected system edge; none is a premise. A funded example constructs the three edges for registration, a full handover, and a second paid rotation.

The design applies to the ordinary checkpoint event history in Lean. Decoding, byte-level receipt verification, deployment identity binding, simulator and validator conformance, and client and consumer integration remain implementation obligations. [Validator correspondence](https://github.com/lambdasistemi/cardano-keri/blob/061c9c2ca8ee3b7528d631c515c11269a49a88be/lean/VALIDATOR-CONFORMANCE.md), [design issue](https://github.com/lambdasistemi/cardano-keri/issues/627)
