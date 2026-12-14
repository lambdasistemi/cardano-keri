# Preprod record: the freshness attestation, from the witnesses' replies to a burnt token

This page records one run on the public Cardano preprod network (network magic 1) on 14 December 2026 of the whole journey of [attesting the freshness of a checkpoint](../user/attestation-journey.md): a registry, a registered identifier, the policy published, an attestation minted from the replies of the identifier's witnesses, read back as current, burnt, and read back as gone. Every transaction is named by its id, was read back from the Koios preprod provider after it settled, and can be looked up on any preprod explorer. The page holds addresses, transaction ids and public key states only: no key, passphrase or provider token.

```mermaid
flowchart LR
    D[Deploy a registry] --> R[Register the identifier and advance it to its rotation]
    R --> P[Publish the policy]
    P --> A[Ask the witnesses through the agent]
    A --> M[Mint the attestation]
    M --> C[Read it: names the current state]
    C --> B[Burn it]
    B --> G[Read it: gone]
```

The story it records: the holder of an identifier registered in a registry asks its own agent for the replies of its six witnesses, gives them to `ckeri attestation mint`, and the chain holds a token. The holder reads it, then burns it. The design lets a lender's contract look for such a token beside the checkpoint; no contract did so in this run (see the limits below).

## What ran

- Program: `ckeri 0.7.0` built from commit `41837669b0a4d93229e4bb1bca50ed065348f167` of this repository (the program prints `0.7.0 (commit unknown)`, so the commit is stated here), with Singular as that build pins it, for the signing, the provider reads and the submission.
- One wallet signed and paid every transaction: `addr_test1vzdqjmt98smx8my6f5uum0szghuy8ff2hep2e64a9w2pehgnv4mdx`, with its payment key file named to the commands by path (`--wallet-skey`). It was the registry's creator, the controller who booked the identifier, the one who folded the booking, the one who advanced the checkpoint, the payer and holder of the attestation, and the burner. A real use has separate parties; this run does not show them.
- Provider: `https://preprod.koios.rest/api/v1` with a token file named by path.
- The identifier: `EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ`, created through KERIA and signify-ts the way Veridian creates identifiers, with six witnesses and a witness threshold of four, one rotation made before the run. The witnesses are keripy 1.1.26 processes on one host with private keys (`BEvUxhSc…`, `BFB-Mmz5…`, `BGDtoBEX…`, `BGFAu_bo…`, `BK34ucZm…`, `BKU9_r8Q…`); its agent is a KERIA of the `signed-key-state` branch of `lambdasistemi/keria`, the only agent that answers `/states/signed`.

## 1. The registry, and what it shares with 0.7.0

No registry created by the scripts of 0.7.0 was recorded in this repository: the earlier preprod registries were deployed before them and 0.7.0 does not read them. A registry was therefore deployed with this build.

`ckeri registry deploy --wallet-skey KEY_FILE --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --minimum-ada 2000000 --max-equivocators 1`

State token: `f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a.ebec1270f96a9fc7295c6c57f6f44456c7db1427f0f677b7fb84ac4b0a201a53`. The receipt is `outcome: success` with nine included transactions:

| Step | Transaction | Block | Slot |
|---|---|---:|---:|
| Publish the booking attestation | `bbe67407c7071688aa775a5c04a67dfc73b99c82e16853e657e99ab6bbaa8c7d` | 5527982 | 141562495 |
| Publish the application | `d55042eb06309eab8ba5e8a38ffe0449500d4e801a205f185e6c7123deda9482` | 5527983 | 141562519 |
| Publish the state script | `e97a14cf773c51ef8054fe6ec68628a255d0e9058610fb5c807fc857ca9469cf` | 5527984 | 141562551 |
| Publish the hash proof | `727adaee84d63b0e732b5ea981f1000ad5f4a88e9f5f5d73376f6bb3408d13f3` | 5527985 | 141562592 |
| Publish the chunk certificate policy | `123689597edbd70d9524614e60e6f25871bdc1a7c170aafbf38d306f655b21cd` | 5527986 | 141562605 |
| Publish the fact policy | `54246514e996fc08c4c9398a59ff9131051bf2df8c6468d07f35268b5c9e70c2` | 5527987 | 141562746 |
| Publish the change policy | `f51ea2564b4593a41b5b4ac4cd45ba45cf1d49bdcdb173f07eaa3557ac429c61` | 5527988 | 141562755 |
| Publish the checkpoint validator | `d4f344f3963600ba93b8f6bb21ee320624b66afb0ac5cfe60368e6caf14d3a7a` | 5527990 | 141562810 |
| Create the registry | `0359540cd9617cc65ae3d60c47fbb2df308032aafe97f28579e012c27e6c1f22` | 5527991 | 141562860 |

The attestation changed no script of the registry. Three checks show it:

| Check | Result |
|---|---|
| The blueprint of the tag `v0.7.0` and the blueprint of the commit that built this run, every validator compared by its compiled code | the 59 validators of 0.7.0 are in this blueprint with identical compiled code; the only two entries added are the two entry points of `freshness_attestation` |
| The tables of [the identities of this generation](registry-identities.md) at the tag and at this commit | the same, except the Lean revision and the two rows of the freshness policy |
| Every reference script of this registry, read back from the provider by its output, against the hash the deploy receipt records | eight of eight equal |

The state script (`f2eda709…`) and the fact policy (`af4e57a8…`) are the values of the identities page. The application (`968722f3…`) and the booking attestation (`c1d97797…`) of this registry are not. The page's rows for those two (and the others it derives) are those of the unprotected reference configuration; the registries `ckeri registry deploy` creates are protected, whose application is built on the witnessed booking attestation, so these two hashes differ, as the page explains for its freshness-policy row. The timing terms do not enter them. That the registry deployed here is protected is read from the hashes (they differ from the unprotected rows) and from the commands that made it, not from a separate check of its configuration.

## 2. Registering the identifier

The identifier's inception, with its controller signature and the receipts of its six witnesses (1,272 bytes), and its rotation (2,314 bytes in all), were cut from the log a witness serves at its introduction address (`/oobi/<identifier>/witness/<witness>`). They are the exports the registry commands read.

| Command | Transaction | Block | Slot | What it shows |
|---|---|---:|---:|---|
| `ckeri registry register … --kli-export inception.cesr --deposit 77000000`, the premint | `7709d7b1be046000ca129e588e72c74b953ac4a4cb37dbcb2496f160edd83de1` | 5528006 | 141563033 | mints one hash proof (the policy `dc3c1af1…`) into an output of the wallet; spends one wallet output |
| the same command, the booking | `8ac52b0cf4d6419fe861b51e66000754a280cc4cda0ccd7de34f2d68dc3d0557` | 5528007 | 141563116 | spends only the two wallet outputs of the premint (no script output); mints under three policies (the application and the booking attestation one unit each, the hash proof burnt); creates the request at output 0, a script output with an inline datum, 210,000 ms wide (the command's `actual-width-ms`) |
| `ckeri registry fold … --pending 8ac52b0c…#0` | `e5e998fce666ee8babf3165aca33122b1e4274f22f3f8e3ddd9515d026776c33` | 5528011 | 141563226 | spends the booking output, one output of the registry state and a wallet output; mints one unit under the state policy and burns one of the application's; creates the checkpoint at sequence 0 (the advance's receipt says `sequence: 0 -> 1`) and the registry state output |
| `ckeri registry advance … --rotation-export rotation.cesr` | `7798182a7b8389dd0963dc4a7929516b8ed0635fe4bc43f0bdb4ebca7f3d8d2d` | 5528014 | 141563272 | spends the checkpoint output and a wallet output; mints one unit each under the fact policy and the change policy; creates the checkpoint at sequence 1, as `ckeri checkpoint` reads it afterwards |

`ckeri checkpoint --aid EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ` then prints `links: complete`, `checkpoint-output: 7798182a…#0` and the current key `DIqqcdgzF8vt3QqBPVO7NaTIfPmdpIxqMdP9Rga-is8O`.

## 3. Publishing the policy

`ckeri attestation publish --wallet-skey KEY_FILE --attestation-reference-out attestation-reference.json`

| Transaction | Block | Slot | What it shows |
|---|---:|---:|---|
| `76fac9e6e4f52913e34ab4a576c5d2b92a2f92b356f533eb4388b18222b049ac` | 5528020 | 141563381 | the policy as a 9,879-byte reference script at output 0; policy id `ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6` |

The policy id is the one [the identities page](registry-identities.md) gives for registries created by `ckeri registry deploy`, and the id `publish` printed for this registry equals it. The identities page explains that this id is the one of the protected registries; this run observes the equal ids and does not vary the configuration.

## 4. The replies

The agent of the identifier's controller asked each of the six witnesses for its signed key state and kept the replies: `POST /states/signed` with the body `{"pre": "<identifier>"}`, then `GET /states/signed?pre=<identifier>`, done by the controller's own signify session (the passcode is read by the script from a file on the host and is never printed). The answer, at 11:09:59 UTC, took 1,098 ms: six replies, 6,438 bytes of one CESR stream.

Decoded, the stream holds six replies of six distinct witnesses, each followed by that witness's one signature, and all six state the same key state: latest event `EJ2Ent23-AM4TJbjZERpgQTPBBxAf1iBRb0maTkSDtzS` at sequence 1, which is also the latest establishment event; current key `DIqqcdgzF8vt3QqBPVO7NaTIfPmdpIxqMdP9Rga-is8O`; next-key commitment `EE6zgiwbe-R9bYGZu5ymRHSeGg-GzOP6y5Thv8kMt7yZ`; witness threshold four; and the same six witnesses the registered checkpoint lists. The oldest reply is dated 2026-12-14T11:09:58.994595Z.

## 5. Mint, and read it as current

`ckeri attestation mint --wallet-skey KEY_FILE --aid EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ --replies replies.cesr --attestation-reference attestation-reference.json`

| Transaction | Block | Slot | What it shows |
|---|---:|---:|---|
| `234151bf8a1f99584e7499ac9ee5cba899655d7d462556751084291d6fdbcc7e` | 5528021 | 141563418 | one unit of the token `6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7` at output 0 with the facts as its inline datum |

| Measure | On preprod | Limit |
|---|---|---|
| Transaction size | 2,916 bytes of signed CBOR (the provider's `tx_size` says 2,915) | 16,384 |
| Script memory, as declared in the redeemer | 5,405,132 | 17,500,000 |
| Script steps, as declared in the redeemer | 2,185,406,546 | 10,000,000,000 |
| Fee | 901,270 lovelace | |

The transaction reads two reference inputs, the published policy (`76fac9e6…#0`) and the checkpoint (`7798182a…#0`), and mints one unit. The provider reports the datum hash of the output equal to the token's name, as the name's definition says.

`ckeri attestation read --aid EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ` at 11:12:19 UTC prints, among its lines:

```text
checkpoint-sequence: 1
attestations: 1
attestation: 6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7
attestation-output: 234151bf8a1f99584e7499ac9ee5cba899655d7d462556751084291d6fdbcc7e#0
attestation-sequence: 1
attestation-digest: EJ2Ent23-AM4TJbjZERpgQTPBBxAf1iBRb0maTkSDtzS
attestation-establishment: 1
attestation-keys: DIqqcdgzF8vt3QqBPVO7NaTIfPmdpIxqMdP9Rga-is8O
attestation-next-keys: 4eb3822c1b7be47d6d8199bb9ca644749e1a0f86cce3facb94e1bfc90cb7bc99
attestation-attested-at: 1797246598994
attestation-replies: 6
attestation-names-current-state: yes
```

The minted facts are the replies' own. The latest event, the establishment event and the current key are the replies' text. The next-key commitment is the replies' `EE6zgiwb…` in the datum's raw form (`4eb3822c…` is its 32 bytes in hexadecimal). `attestation-attested-at` is the oldest reply's date, `2026-12-14T11:09:58.994595Z`, cut to the millisecond.

The first `read`, a few seconds after the mint's block, printed `attestations: 0`. The provider's list of the assets of a policy, which the read pages through first, showed nothing for the policy until about two minutes after the block, while its query for the unspent outputs of the name already returned the output with its datum. The same command printed the attestation at 11:12:19. `ckeri attestation read` does not wait for the provider: it prints what the provider lists at that moment, so a read that must see a token just minted is repeated until the provider lists it. What the run shows is that the output with its datum was on chain and visible by its asset while the list was empty; it does not show how long the lag lasts in general.

## 6. Burn, and read it as gone

`ckeri attestation burn --wallet-skey KEY_FILE --token-name 6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7 --attestation-reference attestation-reference.json`

| Transaction | Block | Slot | What it shows |
|---|---:|---:|---|
| `9eac78cd68508dd9356349dcf2b3806680c5b0019dfbb1ad5e91314eb65c07f9` | 5528027 | 141563604 | the token's unit burnt (mint of -1); 486 bytes of signed CBOR (the provider's `tx_size` says 485), fee 327,572; spends only the two wallet outputs of the mint; the one output holds lovelace only |

Afterwards the provider reports no unspent output of the name and a total supply of 0 with one mint and one burn, and `ckeri attestation read` prints `attestations: 0`. The mint's read printed `attestations: 1` for the same name with the same command and the same registry, so the zero is the burn's, not an unreachable index.

## What the run does not show

- **The witnesses are this host's private test witnesses**, six keripy processes with keys no one else holds, not a public network of independent witnesses. The run shows that replies of witnesses are minted and read as they are; it says nothing about how many independent parties would stand behind them.
- **The replies come from the patched agent only.** `/states/signed` exists only in the `signed-key-state` branch of `lambdasistemi/keria`; neither upstream KERIA nor the agent Veridian ships answers it. Fetching the replies through signify or a mailbox server is not built and not run.
- **No consumer contract ran on preprod.** The example consumer of the test release is a validator whose spending transaction the devnet journey builds in test code; `ckeri` and Singular have no command that locks funds at it and spends them, and a transaction built by hand is outside what this run was allowed to do. What was read is the consumer library's own check through `read` (`attestation-names-current-state: yes`), with no minimum count and no maximum age. The lender's contract is the lender's.
- **The identifier did not advance after the mint**, so the run does not show `attestation-names-current-state: no` on preprod. The identifier's agent and witnesses belong to another stack and were not rotated for this run; the devnet journey shows the `no`.
- **One wallet played every role.** The folder, the controller and the holder were the same signer, and no benefactor booked.
- **No independent replay of the replies with keripy was made in this run.** The signatures were checked twice by the commands themselves: `ckeri attestation mint` verifies each witness's Ed25519 signature over the reply before it builds the transaction, and the policy verifies them again on chain, which the mint transaction passed. An earlier report on this agent verified its replies with keripy; this run did not repeat that.
- **The provider's read lags a mint by about two minutes** (the section on reading it as current), and the run did not measure a longer lag or the lag of a burn.
- This software is for test networks only, not for mainnet.

## Where each statement is checked

| Statement of this page | The check that establishes it |
|---|---|
| each transaction was included, with its block and slot | the provider's transaction record, read back for every transaction named above |
| the registry shares every validator with 0.7.0 | the two blueprints compared validator by validator, and the two identities tables compared, as the first section says |
| the replies are one key state signed by the six listed witnesses | the stream decoded for this page and the policy's own check on chain |
| the minted facts are the replies' | the `read` lines against the decoded replies, as the fifth section says |
| the numbers of the mint | the provider's record of the mint transaction (`tx_size`, the redeemer's declared units, fee) and its signed CBOR (2,916 bytes), against the epoch's parameters (maximum size 16,384, 17,500,000 memory, 10,000,000,000 steps) |
| one wallet signed and paid every transaction | the provider's input addresses of the 16 transactions: each spends from the wallet address named in the second section (the fold and the advance also spend script outputs; the booking, the premint, the publications, the mint and the burn spend none) |
| the signatures were checked before and on chain | the mint command's own verification before it builds, and the on-chain policy, which the confirmed mint transaction passed; no keripy replay was made |
| the identifier, its witnesses and their agent | the identifier's key state served by a witness (six witnesses, threshold four) and the replies decoded for this page; the witnesses' software and the agent's branch are as the freshness report on that stack records them, which this run did not re-inspect |
| the provider lags a mint by about two minutes | the empty list of the policy's assets and the non-empty list of the name's outputs queried in the same minutes of the run, and the `read` before and after; one observation |
| the example consumer, an advance after the mint, and a lender's contract did not run | the complete list of the sixteen transactions above, which holds none |
