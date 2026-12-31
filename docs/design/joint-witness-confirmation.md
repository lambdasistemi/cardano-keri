# Checking an old AID in a new registry

A verifier can qualify a historical tip by replaying the AID from a witnessed inception in a registry created with a fixed fault bound. An old registry is abandoned. Its recorded tips convey no eligibility in the new registry.

## What the verifier checks

```mermaid
flowchart TD
    R[Signed rotation with receipts] --> P[Signed by the keys the previous event committed to]
    P -->|passes| O["Receipts from floor((N + F) / 2) + 1 of the N previous witnesses"]
    O -->|passes| I[Receipts meet the new roster's threshold]
    I -->|passes| A[Checkpoint advances]
    P -->|fails| X[Refused]
    O -->|fails| X
    I -->|fails| X
```

N is the number of distinct witnesses of the previous roster and F the fault bound the registry's creator fixed at deployment. The same three questions are asked of every rotation when a whole history is qualified.


The creator chooses the maximum number of historical witnesses assumed able to sign conflicting rotations, F. For each ordinary rotation, the verifier obtains the N distinct witnesses from the authenticated predecessor. It requires at least floor((N + F) / 2) + 1 of them to have signed the candidate event. It also checks ordinary KERI rotation validity, including the resulting witness tally. Each receipt binds its signer to the same event bytes. A witness in both rosters can count toward both requirements.

As an example with a larger fault bound, for five witnesses and F = 1, the outgoing minimum is four. Even a previous tally of five permits a handover with four outgoing receipts. A new tally of one still requires four outgoing receipts on that rotation. A complete replacement can qualify. If fewer than four former witnesses can supply receipts, a genuine handover can remain ineligible. A history starting with zero witnesses is ineligible from inception.

Two sets of M old signers overlap in at least 2M − N witnesses. The minimum ensures that this exceeds F. The guarantee depends on at most F historical witnesses ever signing both conflicting events, including through later key compromise. It protects a genuine rotation that received its quorum. Availability with F unavailable witnesses additionally requires M ≤ N − F. [Smith, §§11 and 11.5.2](https://raw.githubusercontent.com/SmithSamuelM/Papers/master/whitepapers/KERI_WP_2.x.web.pdf#page=101)

## Evidence available today

Across the sampled GLEIF Root, Internal and External histories there were five rotations. The recovered Provenant history adds one. All six kept the same five witnesses, with a tally of four and five verified witness signatures. Ten other QVI records lacked a verified public binding and retrievable history in the survey. These observations leave the availability of removed-witness receipts in production unresolved. Provenant and GLEIF Internal use delegation, whose separate authorization and supersession rules lie outside the ordinary-rotation proof. [GLEIF discovery](https://gleif-it.github.io/.well-known/oobi/index.json), [Provenant discovery](https://provenant.net/.well-known/keri/oobi/)

In keripy 1.3.5, indexed witness signatures refer to the effective roster for the event. A removed signer has no such index. A separately supplied non-transferable receipt couple identifies its signer and can be verified and stored outside that roster. Export serializes stored couples alongside indexed receipts. This establishes an export path for an already collected receipt. The source and sample leave automatic collection from removed witnesses unverified. [Receipt processing, lines 4013–4051](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/core/eventing.py), [export, lines 1583–1686](https://github.com/WebOfTrust/keripy/blob/95c1ba6ccb7abe07428494a7843224daddb1af6a/src/keri/db/basing.py)

## Model and implementation boundaries

| User action | Model or implementation boundary |
|---|---|
| Create a registry and enroll an AID | The Lean profile carries the creation policy on each tip and checks the decoded inception. Deployment and booking must bind that policy to the selected registry on chain. |
| Replay or advance a checkpoint | Replay calls the same advance decision for every rotation. The checkpoint validator and client must supply byte-bound receipts and authenticate old and resulting rosters. |
| Present a rival | A rival is judged as a rotation is: by ordinary KERI validity and by the outgoing minimum of the same predecessor. A rival this registry would not have admitted convicts nobody, even when it is a KERI duplicity. A failed admission alone supplies no conviction evidence. This is the model's rule: the checkpoint validator does not yet ask a rival for the outgoing minimum ([#573](https://github.com/lambdasistemi/cardano-keri/issues/573)). |
| Use an AID-bound credential | A consumer must authenticate the registry and qualified prefix. An ineligible successor gives no evidence that the earlier tip is current. Certificate spending and freshness require their own authorization evidence. |

The Lean checkpoint machine fixes the profile at creation. Its booking and registration checks require an inception tally between one and the roster size. The certificate for a rotation checks the installed predecessor. Every stored writer in a reachable protected checkpoint replays to that exact tip.

The converse starts with the empty protected checkpoint for one deployment, fault bound, AID, and ledger interpretation. At registration it requires the funded booking terms (slot, refund address, bonds, carrier value and pool), the ordinary registration step, an executed fold receipt delivering the tagged output, and a datum opening that binds the same signed inception and witness roster to that origin. Each rotation spends the state produced by the previous step. Its inputs supply the live state, the ordinary local step at the specified slot (including attestation, payout and any deposit authorization), and the signed rotation opened at the spent epoch and sequence. Given these transaction inputs, successful replay constructs a connected registration and rotation history ending at the exact stored writer. The proof derives the spent writer, epoch and sequence from reachability. It supplies every protected system edge; none is a premise. A funded example constructs the three edges for registration, a full handover, and a second paid rotation.

The design applies to the base checkpoint's event history in Lean. Decoding, byte-level receipt verification, deployment identity binding, simulator and validator conformance, and client and consumer integration remain implementation obligations. [Validator correspondence](https://github.com/lambdasistemi/cardano-keri/blob/061c9c2ca8ee3b7528d631c515c11269a49a88be/lean/VALIDATOR-CONFORMANCE.md), [design issue](https://github.com/lambdasistemi/cardano-keri/issues/627)

## Reproducing a witness replacement

The controlled keripy 1.3.5 export contains a witnessed inception and two ordinary rotations. On the first rotation all five old witnesses leave. Four of them provide nontransferable receipt couples over the exact rotation bytes. One replacement witness supplies the incoming indexed receipt. On the next rotation three members of the replacement roster sign. With the fixture registry's F of one, the outgoing minimum is four for the first rotation and three for the second.

From the repository root, reproduce the export and compare it with the distributed fixture.

```bash
(cd offchain/test/keri-fixtures && nix develop -c python gen_joint_handover.py)
git diff --exit-code -- offchain/deployment-test/fixtures/keripy-joint-handover.cesr
just deployment-unit 'qualifies a full keripy handover'
```

The generator obtains signed event bodies, controller signatures and receipts from the signed Lean-derived fixture. It verifies each removed signer's signature with its verification key, passes the receipt to keripy, checks the receipt couples in keripy's event database and exports each stored event with its attachments. The observed counts of indexed receipts are 5, 1 and 3. The second message also carries four removed-signer couples. A public exporter needs access to those former signers' receipts. Automatic collection during a public handover remains unverified.

## Why the guides deploy with a fault bound of 0

The deploy guides use `--max-equivocators 0`, and 0 is the recommended value. With F = 0 the outgoing requirement floor((N + F) / 2) + 1 is a plain majority of the outgoing pool: three of five, four of six. Two plain majorities of the same pool share a witness. So two conflicting rotations cannot both gather their outgoing receipts unless a historical witness has signed both, and the guarantee holds as long as no historical witness signs both of two conflicting rotations, including through a later key compromise. That is all that 0 assumes: it does not tolerate any such witness. A larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; where it asks for more, more of the former witnesses must answer for a genuine handover. A creator who picks a larger F states the reason beside the deploy command.

## Public registry verification

A creator supplies `--max-equivocators` at deployment. The release identity records the bound. A relying party selects the registry it trusts and obtains its release identity, reference record and matching blueprint. For `ckeri checkpoint` and `ckeri status`, supplying `--qualified-export FILE` requests verification of the signed establishment history against the active checkpoint. The provider must expose the configuration, checkpoint and producing transactions. The reader checks the configured bound on chain, replays the inception and rotations, and compares the writer bytes and projected datum with the installed checkpoint. A missing receipt, a historical deployment, an uninstalled successor or an unavailable producing transaction leaves the requested prefix unverified.

For a new registration, `ckeri registry register --kli-export FILE` checks the supplied protected history before submitting a booking. The booked output commits the inception. Singular's fold delivers that inception. Each subsequent ordinary rotation needs its own successful advance. A live advance takes its predecessor from the authenticated spent output and checks the successor's receipts. A relying party can use a verified installed prefix as one input to an AID-bound credential check. Evidence for the credential, freshness beyond the installed tip and authorization to spend must come from their respective protocols.
