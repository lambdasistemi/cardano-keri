# A witnessed rotation on Cardano preprod

!!! note "History"
    This page is a record of an earlier design or deployment, kept as it was written.
    It is not a description of the released system:
    [What the release does](what-it-does.md) says what exists today.

On 5 December 2026 a controller registered a witnessed KERI inception and advanced its checkpoint to sequence 1. An independent folder discovered the first booking from the registry’s approval assets and folded it before its deadline. A separate wallet later returned the expired duplicate. The final checkpoint read linked the booking, fold and advance and verified the signed KERI history through the installed output. [Public KERI export](assets/preprod-rotation-2026-12-05.cesr)

## Registry and identity

| Field | Observed value |
| --- | --- |
| Network | Cardano preprod, magic 1, Conway, epoch 329, protocol 11.0 |
| Implementation | [Cardano KERI revision dc4648c7](https://github.com/lambdasistemi/cardano-keri/tree/dc4648c768a9534f7bd527ead804f4a8542c311b) |
| Singular registry | `singular_preprod10kq2fujwl5g3w8vvhw5663k077d5gj73x9jrp0qq7r2hl40ajdm2sjhkahlvus2nmuv0vdg56v0xfv09de3mc9dnl906nvy00yfea7` |
| Registry state address | `addr_test1wp7cpf8jfm73z9ca3ja6nt2xelmek3zt6yckgv9uqrcd2lcknasu3` |
| State token | `7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.d5fd9376a84af6edfece4153df18f63514d31e64b1e56e63bc15b3f95fa9b08f` |
| AID and inception SAID | `EIDLSP3dkp2ELBSW4yI59eFPReqgE-loba9zrIBcynp0` |
| Rotation SAID | `EIJARdhjFLBpxhnwjhKkHoNYkOCNm5n9TlHGXrhZOQxH` |
| Installed key | `DHGL5OjTao_dP5dzvjL6MpQb9APJ0aeAIU4bdAuLgWfI` |

The registry bound the maximum number of equivocating witnesses to **F = 1**. The predecessor had three witnesses, so the rotation required three distinct outgoing signatures on its event bytes. The resulting roster retained those same witnesses and its ordinary threshold of two. All three endpoints were reachable immediately before rotation. All three indexed signatures and the controller signature verified over the rotation. [Joint confirmation rule](design/joint-witness-confirmation.md) · [Preprod witness pool](user/preprod-witness-pool.md)

| Witness | Public identifier |
| --- | --- |
| 1 | `BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLI` |
| 2 | `BBkK9o9mMm_nIu5yl3x3L7ti8cYoKg-AoxpqQapMcE5B` |
| 3 | `BNP31dFWbqS_oUe2CUu24Ct7cQjpk3DscLzbpGT5OEz4` |

## Transactions in ledger order

The funding transfer landed on 4 December. For the registry operations, the relevant role inspected each staged body before signing with its own vault. “Singular” denotes submission through Singular’s Koios provider. “Direct” denotes posting signed CBOR to Koios. The linked transaction IDs identify the bodies on preprod.

| Slot | Transaction ID | Role and submission route | Ledger result |
| ---: | --- | --- | --- |
| 140726244 | [`f527ad3434253bb34055b7755126543b011a31beb3ce5d4d932219edbdabaa65`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bf527ad3434253bb34055b7755126543b011a31beb3ce5d4d932219edbdabaa65%7D&_inputs=true) | Funding wallet, direct | Four controller outputs of 148 tADA each and one returner output of 5 tADA. |
| 140748104 | [`62da7dab680beb0a71a6f91c5d495eea760fbb68b1b8384f40b4e015e3f89464`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B62da7dab680beb0a71a6f91c5d495eea760fbb68b1b8384f40b4e015e3f89464%7D&_inputs=true) | Controller, Singular | Published the state template. |
| 140748112 | [`2518c9ad13fcb9715662128268f2d5db996637b0fe1170e60fda26fb6ac52049`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B2518c9ad13fcb9715662128268f2d5db996637b0fe1170e60fda26fb6ac52049%7D&_inputs=true) | Controller, Singular | Published the booking attestation. |
| 140748336 | [`74572370151dab657ee9972bce439ce03aabd96d9ce505a8d3cb8888c113689a`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B74572370151dab657ee9972bce439ce03aabd96d9ce505a8d3cb8888c113689a%7D&_inputs=true) | Controller, direct | Published the application script. |
| 140748416 | [`95552239188399e593f0d30fb3000df365dea92ff0e9035e84712e0b6b12d76f`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B95552239188399e593f0d30fb3000df365dea92ff0e9035e84712e0b6b12d76f%7D&_inputs=true) | Controller, direct | Published the state script. |
| 140748494 | [`cfa6f4e563c67e436748a625f87b37b0c5187fc8bead6881d5f614c8d76b2747`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bcfa6f4e563c67e436748a625f87b37b0c5187fc8bead6881d5f614c8d76b2747%7D&_inputs=true) | Controller, direct | Published the hash proof. |
| 140748508 | [`8a50937bb8dee5d290a51619527daff6c3f93067c5b3d36d9c2f80be06537cda`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B8a50937bb8dee5d290a51619527daff6c3f93067c5b3d36d9c2f80be06537cda%7D&_inputs=true) | Controller, direct | Published the fact policy. |
| 140748539 | [`f7dc19efef75abe98162cd02f5c40fb49bbec43eaa9a5744dc27e6d0299b5b10`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bf7dc19efef75abe98162cd02f5c40fb49bbec43eaa9a5744dc27e6d0299b5b10%7D&_inputs=true) | Controller, direct | Published the change policy. |
| 140748563 | [`edf840705eecacd8f698e1eb7db4a28413bb16c2c20c38cacfc1e44f3fde97c1`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bedf840705eecacd8f698e1eb7db4a28413bb16c2c20c38cacfc1e44f3fde97c1%7D&_inputs=true) | Controller, direct | Published the checkpoint validator. |
| 140748583 | [`13353273bc1ba7172222630ae6da79ff8ff516e14993fb53d49152dce3f38abf`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B13353273bc1ba7172222630ae6da79ff8ff516e14993fb53d49152dce3f38abf%7D&_inputs=true) | Controller, direct | Created the registry with one state token at output 0. |
| 140748869 | [`ee5a11722cf1e3c686053cd7024d1712163460e9b220d5749b1b6c9ac66c1495`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bee5a11722cf1e3c686053cd7024d1712163460e9b220d5749b1b6c9ac66c1495%7D&_inputs=true) | Controller, Singular | Created a 5 tADA proof output at index 0. Its booking expired before inclusion. |
| 140749083 | [`84986f6b3424fc21c2c3180b811ec6166bbcb8bae24f19e28450e5f62cfb235a`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B84986f6b3424fc21c2c3180b811ec6166bbcb8bae24f19e28450e5f62cfb235a%7D&_inputs=true) | Controller, direct | Created the proof used by the first completed booking. |
| 140749095 | [`14f7c8fd62babc79e7a4ff2876a9b00e21b7c8939722be1653351a5ac9a468eb`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B14f7c8fd62babc79e7a4ff2876a9b00e21b7c8939722be1653351a5ac9a468eb%7D&_inputs=true) | Controller, direct | Booked the inception at output 0 with 60.5 tADA. |
| 140749242 | [`d8701b6984fc249d893448e53e4e8c44ddf6a177f3c5047d0ebaf84041fae5f6`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bd8701b6984fc249d893448e53e4e8c44ddf6a177f3c5047d0ebaf84041fae5f6%7D&_inputs=true) | Controller, Singular | Created the proof used by the duplicate booking. |
| 140749254 | [`12656630843f931cab4ef2813239451d999bd4cee165f90ec0d1ec8aa502622d`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B12656630843f931cab4ef2813239451d999bd4cee165f90ec0d1ec8aa502622d%7D&_inputs=true) | Controller, Singular | Booked the same inception a second time at output 0. |
| 140749317 | [`047e214eb1ef9df540c2ccf68daa3bc63cb7185910e80356ffbbaf178dc04a13`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B047e214eb1ef9df540c2ccf68daa3bc63cb7185910e80356ffbbaf178dc04a13%7D&_inputs=true) | Folder, Singular | Consumed the first booking at slot 140749317, before upper slot 140749333. Output 1 held the sequence-0 checkpoint. |
| 140749488 | [`b6f5dc346543912de0f1985000391e939bfd16d613c1f273baaf22d2bbec1045`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7Bb6f5dc346543912de0f1985000391e939bfd16d613c1f273baaf22d2bbec1045%7D&_inputs=true) | Controller, Singular | Spent the fold’s output 1. Output 0 held the sequence-1 checkpoint. |
| 140749660 | [`7b9058b84bef868b3356ffaaaed763c3ace19716595a67f13bd797d663b3161f`](https://preprod.koios.rest/api/v1/tx_info?_tx_hashes=%7B7b9058b84bef868b3356ffaaaed763c3ace19716595a67f13bd797d663b3161f%7D&_inputs=true) | Returner, Singular | Consumed the expired duplicate and refunded 60 tADA to the registrant. |

## Submission and settlement

Koios returned `TxCmdTxSubmitConnectionError` on deployment body 3 after the first two transactions had landed. Singular’s second submission of the original bundle stopped at a spent funding input. The remaining seven original bodies were assembled with their existing witnesses, checked against their original transaction IDs and posted directly in order. Each confirmed before the next submission.

There were three signed attempts at the first registration. On the first attempt the premint submission hit the socket error and both bodies expired without appearing on chain. On the second attempt the premint landed, but the booking hit the socket error and expired. Its 5 tADA proof at `ee5a11722cf1e3c686053cd7024d1712163460e9b220d5749b1b6c9ac66c1495#0` remained unspent at the end of the run. On the third attempt the premint again hit the socket error. Koios accepted the identical signed premint through direct submission and then accepted its signed booking. The folder discovered the booking through the provider’s policy and asset UTxO tables, using the public registry identity and its own wallet.

The return consumed the duplicate’s 60.5 tADA and a 5 tADA returner input. Output 0 paid 60 tADA to the registrant. Output 1 paid 5.050378 tADA to the returner. The 0.5 tADA tip less the 0.449622 tADA transaction fee left a net gain of 0.050378 tADA.

## Verification scope

A checkpoint query with the public export reported complete links and a qualified prefix through the sequence-1 output. The witness roster stayed the same throughout. A rotation replacing witnesses requires separate handover evidence. Off-chain freshness remained unresolved, and credential spending requires separate authorization. [Checkpoint verification procedure](user/registry-journey.md#verify-the-installed-historical-prefix)
