# What is KERI, and what does Cardano add?

This is the recommended starting point for understanding `cardano-keri`. It covers what KERI is, how it works, what Veridian is, and what Cardano brings to the picture.

!!! note "The specification these pages link"
    KERI 1.1, as published by the Trust over IP KERI working group at
    [trustoverip.github.io/kswg-keri-specification](https://trustoverip.github.io/kswg-keri-specification/). The
    [watcher conformance review](design/watcher-conformance.md) pins it at
    source commit `fbdd4a6` of 28 August 2026 (DOI 10.5281/zenodo.18887102);
    the links on this page and on every story page point at the published
    rendering's sections. cardano-keri is a projection of KERI, so where a
    page and the specification disagree, the specification wins and the page
    is wrong. The preprod witnesses run KERIpy 1.3.5.

---

## The problem KERI solves

Digital identity today relies on trusted intermediaries: certificate authorities issue your TLS certificate, domain registrars control your domain, platforms control your username. If any of them revoke your credentials — or get hacked — your identity is gone or compromised.

[KERI](https://trustoverip.github.io/kswg-keri-specification/#key-event-receipt-infrastructure-keri) (Key Event Receipt Infrastructure) removes the intermediary. Your identity is derived directly from your cryptographic key material. No issuer, no registrar, no permission required.

But there is a harder problem underneath: **what happens when your key is compromised?** In traditional PKI you call the CA and get a new certificate. In a self-certifying system there is no CA to call. KERI's answer is pre-rotation.

---

## Pre-rotation: the core mechanism

Specification: [pre-rotation](https://trustoverip.github.io/kswg-keri-specification/#pre-rotation), [inception event pre-rotation](https://trustoverip.github.io/kswg-keri-specification/#inception-event-pre-rotation), [rotation using pre-rotation](https://trustoverip.github.io/kswg-keri-specification/#rotation-using-pre-rotation), [security properties of pre-rotation](https://trustoverip.github.io/kswg-keri-specification/#security-properties-of-pre-rotation).

At inception you commit to two things simultaneously:

```
cur_pubkey  — the key you will use right now
next_digest — hash(next_pubkey), where next_pubkey stays secret
```

The `next_digest` is a binding commitment to your next key, made before anyone — including an attacker — knows what that key is.

When you rotate, you **reveal** `next_pubkey` (proving you knew it all along) and simultaneously commit to the key after that:

```
rotation:
  reveal_key  — the next_pubkey you committed to at inception
  new_next    — hash(new_next_pubkey), the next commitment
```

**A thief who steals your current key cannot rotate your identity.** They do not know `next_pubkey` — only its hash is public. Pre-image resistance on the hash function is the security assumption.

This means key theft is recoverable: you rotate before the attacker can, revoking the stolen key and installing a new one, all without any third party.

---

## The Key Event Log (KEL)

Specification: [labelling key events in a KEL](https://trustoverip.github.io/kswg-keri-specification/#labelling-key-events-in-a-kel); the [inception](https://trustoverip.github.io/kswg-keri-specification/#inception-event-message-body), [rotation](https://trustoverip.github.io/kswg-keri-specification/#rotation-event-message-body) and [interaction](https://trustoverip.github.io/kswg-keri-specification/#interaction-event-message-body) event bodies.

Every key event — inception, rotation, interaction — is appended to the Key Event Log. It is an append-only, hash-chained log of everything that has ever happened to a KERI identity.

```
inception  →  rotation  →  rotation  →  interaction
[seq=0]       [seq=1]       [seq=2]       [seq=3]
  │              │              │
  └──hash────────┘              │
                 └──hash────────┘
```

Each event references the hash of the previous event. The log is tamper-evident: you cannot alter an earlier event without breaking every subsequent hash. The KEL is the full proof of an identity's history, self-contained and verifiable by anyone.

---

## The AID: a self-certifying identifier

Specification: [self-certifying identifier](https://trustoverip.github.io/kswg-keri-specification/#self-certifying-identifier-scid), [autonomic identifier](https://trustoverip.github.io/kswg-keri-specification/#autonomic-identifier-aid).

A qualified Autonomic Identifier carries its derivation code. B and D identifiers encode an Ed25519 public key. For an E identifier, replace the self-referential fields of the serialized inception with their fixed-width placeholders, hash those dressed bytes with BLAKE3-256, then qualify the digest in CESR. The verifier can reproduce that identifier from the inception. [AID model](design/aid-model.md)

```mermaid
sequenceDiagram
    participant A as Controller
    participant V as Verifier
    A->>V: Inception with current key and next key commitment
    A->>V: Signed rotation revealing the committed key
    V->>V: Check commitment, event sequence and signatures
```

!!! note "Digest agility"
    KERI supports digest agility; Blake3 (`E` prefix) is Veridian's chosen algorithm. Other KERI implementations may use different hash functions.

In Veridian and KERI generally, AIDs are encoded in [CESR](https://github.com/WebOfTrust/ietf-cesr) format — a compact Base64-based encoding that encodes the hash algorithm alongside the value.

---

## Witnesses: solving duplicity

Specification: [duplicity](https://trustoverip.github.io/kswg-keri-specification/#duplicity), [witness designation](https://trustoverip.github.io/kswg-keri-specification/#witness-designation), [witnessing policy](https://trustoverip.github.io/kswg-keri-specification/#witnessing-policy), [receipt messages](https://trustoverip.github.io/kswg-keri-specification/#receipt-messages), [KERI's algorithm for witness agreement](https://trustoverip.github.io/kswg-keri-specification/#keris-algorithm-for-witness-agreement-kawa).

The KEL alone has one remaining vulnerability: you could broadcast two conflicting events at the same sequence number to different parties — "I rotated to key A" to Alice, "I rotated to key B" to Bob. This is called **duplicity**.

KERI solves duplicity with witnesses. At inception you declare a witness set and a threshold:

```
inception:
  witnesses: [W1, W2, W3]
  threshold: 2-of-3
```

Every event must be receipted by at least 2 of your 3 witnesses before it is valid. Witnesses:

- Receive your events
- Refuse to receipt a conflicting event at a sequence number they've already receipted
- Return signed receipts
- Host your KEL publicly

An honest witness does not sign a conflicting event. Two conflicting events can both reach the threshold only if some witnesses sign both: with two receipts out of three witnesses, one dishonest witness is enough. A cardano-keri registry has a rule of its own for this: [joint witness confirmation](design/joint-witness-confirmation.md).

---

## Watchers: independent verification

Specification: [indirect exchange via witnesses and watchers](https://trustoverip.github.io/kswg-keri-specification/#indirect-exchange-via-witnesses-and-watchers), [validator](https://trustoverip.github.io/kswg-keri-specification/#validator), [validator roles and event locality](https://trustoverip.github.io/kswg-keri-specification/#validator-roles-and-event-locality), [first-seen policy](https://trustoverip.github.io/kswg-keri-specification/#first-seen-policy).

Verifiers (parties relying on your identity) run **watchers** — independent monitors that observe the witness pool and look for duplicity across your entire KEL history. If your witnesses collude and try to show different KELs to different parties, watchers detect it.

```
You (Veridian / Signify)        ← key custodian, sole signer
     ↓ signs events
KERIA (your cloud agent)        ← network relay, KEL storage, no keys
     ↓ submits to witnesses
Witnesses (threshold quorum)    ← receipt providers, duplicity detection
     ↓ signed receipts + KEL hosting
Watchers (run by verifiers)     ← independent duplicity monitoring
     ↓
Verifier trusts the result
```

---

## Veridian: signing at the edge

Veridian is a consumer KERI wallet built on [Signify](https://github.com/WebOfTrust/signify-ts) (TypeScript). Its defining principle: **private keys never leave the device**. 

The [KERIA](https://github.com/WebOfTrust/keria) server handles networking, KEL storage, and witness interaction — but it cannot sign anything. It has no keys. Veridian is the sole signing oracle. A compromised server cannot forge events on your behalf.

This makes Veridian suitable for real-world identity use cases — [GLEIF vLEI](https://www.gleif.org/en/organizational-identity/introducing-the-verifiable-lei-vlei) credentials, legal entity identifiers, verifiable credentials — where key custody must stay with the controller.

---

## What KERI is good for

**No infrastructure lock-in.** Your AID is not tied to any domain, CA, or company. Migrate witnesses, change your agent, and your identity stays the same.

**Recoverable key compromise.** Stolen key → rotate → same identity, new key. No reissuing certificates, no notifying every relying party.

**Portable verifiable history.** Present your KEL to anyone; they verify your complete key history without trusting any intermediary. Self-contained proof.

**Threshold multi-signature.** N-of-M keys required for any event ([fractionally weighted threshold](https://trustoverip.github.io/kswg-keri-specification/#fractionally-weighted-threshold)). Natural for organisations, DAOs, legal entities.

**Delegation.** A KERI delegated AID lets a parent retain establishment control
over a child through [cooperative delegation](https://trustoverip.github.io/kswg-keri-specification/#cooperative-delegation): the
delegator anchors a [seal](https://trustoverip.github.io/kswg-keri-specification/#seals) of the child's event in its own log. In vLEI this is used in the issuer
infrastructure (GLEIF Root → GLEIF External → QVI). The QVI → Legal Entity →
officer authority hierarchy is primarily an **ACDC credential chain**; those
holder AIDs need not be KERI-delegated.

---

## Where Cardano fits

KERI solves identity portability and key rotation. It does not solve:

| Gap | Cardano adds |
|---|---|
| Approximate event ordering (witness timestamps) | Exact global slot ordering |
| Duplicity detection (watchers after the fact) | One live checkpoint for an identifier in a registry, and a conviction when two valid rotations conflict |
| No composability with contracts | Smart contract integration, DeFi, governance |
| Off-chain only | On-chain data anchoring via MPFS value cages |

The `cardano-keri` bridge reuses the same Ed25519 keys Veridian already manages. No re-keying. The same signing operation that advances the KERI KEL also advances the Cardano registry. Cardano becomes an additional witness — one with stronger ordering and composability guarantees than any witness pool.

## Blake3: the Cardano path is native

The registry proves the digest of an inception of up to 2,048 bytes; one over 1,024 bytes is proved [in two parts](architecture/chunk-certificate-costs.md). The [archived Blake2b proposal](design/blake2b256-requirement.md) records an earlier design.

---

*Next: [Architecture overview](architecture/overview.md) | [Veridian bridge](architecture/veridian-bridge.md) | [Identity operations](architecture/identity-ops.md)*
