# Preprod record: registering events over 1,024 bytes

The receipts of the runs on the public preprod network (network magic 1) behind the
[Preprod section of the costs page](chunk-certificate-costs.md). They hold addresses and transaction ids only: no key,
passphrase or provider token. Every transaction id can be looked up on any preprod explorer.

```mermaid
flowchart LR
    D[Deploy a registry] --> C[Mint one certificate per chunk]
    C --> P[Premint the proof token]
    P --> B[Book the inception]
    B --> F[Fold]
    F --> R[Read the checkpoint back]
```

Each run below follows these steps. The registries of these runs were created with the scripts of the registry design before 0.7.0, which 0.7.0 does not read.

This is a record kept beside the documentation, not a transcript checked by the `m1-register` job: that check pins the version 1
generation's captured text (`ckeri 0.4.0`) and a transcript of this generation cannot satisfy it without changing what it checks.

- Program: `ckeri 0.6.0`, built from this branch; Singular `1.1.0` for the vault, signing and submission.
- Registry deployed for these runs, named by its state token: `454107569c46d8abdb1fdbbf5d497ebdb096ae1b3579038e051b0e83.ff2d756ad0ab85e3adf61558464e9fcc31fe0a2a1f507c90cecfb974b5e04939`. Its terms: registration cost 1,000,000, minimum tip 500,000,
  process time 360,000 ms, booking width 210,000 ms, minimum ada 2,000,000, at most 1 equivocator.
- Controller wallet (deploys, books the group, advances it): `addr_test1vzek7q4xwc3mjt8shsq6a83vupql0j0n52egjnj20n5pppqhrkknp`.
- Folder wallet (folds the group; books the second event as a wallet other than the controller): `addr_test1vp23qt92qrqe7p3wfjagysq7wc29wd9x8fap5mvkydacy4q5ay2qa`.
- Every command read the chain through Koios with a token file named by its path.

## 1. Deploy

`ckeri registry deploy --vault controller.vault --passphrase-fd 3 --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --minimum-ada 2000000 --max-equivocators 1`

```json
{
  "command": "registry deploy",
  "outcome": "success",
  "stateToken": "454107569c46d8abdb1fdbbf5d497ebdb096ae1b3579038e051b0e83.ff2d756ad0ab85e3adf61558464e9fcc31fe0a2a1f507c90cecfb974b5e04939",
  "transactions": [
    "d9eb820be5f4ac0c7cf335a65de800585f54e62e47e09b1f42baccb6e9e45092",
    "b0a996ebc15ee695db42cc8ae1b751bb1ddc3a07a27f67fca0f11499eacf494d",
    "cf1ef78ea190a96f4fa7ee7322d527bc7925984557758e3c869deaed60318874",
    "c2feea7c9edc1004511229fded83f8eb9ae14f34c30a7f3962bcd4ec3fb166e8",
    "b60550bba67f3ae42bd843f7c3d3d29db65126012648cfa43538adc9e13f3eaf",
    "e82a57c5e78027c9c9f4bc2159f393e3ac401d23fc50c2e8d7db66c93d963b22",
    "6fa230990c864c57a43482f3b16d316992fdfb18c05d766f1ba8c995717a2d18",
    "733212f25cc347db6e0f20edd920993ce3a30bd5416b650861ec6b91c181caec",
    "f398eb0a21ead1a6144a9b8d4e030f5b92da453d2996089c59529e7210385413",
    "e9b15f1c54d814db0fe8bcabaf2a563b325fd1974debe54e9964f0075fbe8251"
  ]
}
```

## 2. The 2-of-3 group of twelve witnesses

The group `EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7`: three members, signing threshold 2 of 3, next threshold 2, twelve witnesses with threshold 8. Its inception is
1,050 bytes and was made with KERIA and signify-ts the way a wallet makes a group; the members and the twelve witnesses are a local
stack. The export is the inception with the witness receipts, taken from a witness; the rotation export holds the inception and the rotation.

### Register (four transactions: two certificates, the premint, the booking)

`ckeri registry register --vault controller.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --kli-export EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7-kel.cesr --deposit 77000000`

```json
{
  "booking-evaluated-units": "9534717 memory, 4264734861 steps",
  "booking-fee": "1883824",
  "booking-output": "7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73#0",
  "booking-transaction": "7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73",
  "certificate-0-evaluated-units": "10097898 memory, 5450429907 steps",
  "certificate-0-fee": "1652773",
  "certificate-0-output": "c4875c3f6d4550183c5ddba51da946c7edeb049cdd6303642ce1e58b5eef0d11#0",
  "certificate-0-transaction": "c4875c3f6d4550183c5ddba51da946c7edeb049cdd6303642ce1e58b5eef0d11",
  "certificate-1-evaluated-units": "684306 memory, 375212158 steps",
  "certificate-1-fee": "607281",
  "certificate-1-output": "c5b118c1282f5d16878628200249bea83c61abe6db96043ebe9855c718413964#0",
  "certificate-1-transaction": "c5b118c1282f5d16878628200249bea83c61abe6db96043ebe9855c718413964",
  "command": "registry register",
  "deadline-ms": "1796949000000",
  "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
  "outcome": "success",
  "premint-evaluated-units": "1603734 memory, 641935336 steps",
  "premint-fee": "830890",
  "premint-transaction": "769c159a8c702391e1392f9a0a111366f06041bd0a01dafc7e9e0281916f81ac",
  "proof-output": "769c159a8c702391e1392f9a0a111366f06041bd0a01dafc7e9e0281916f81ac#0",
  "time-left-ms": "558037",
  "validity-interval-ms": "1796948430000..1796948640000"
}
```

### Fold

`ckeri registry fold --vault folder.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --pending 7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73#0`

```json
{
  "command": "registry fold",
  "fold-fee": "737959",
  "fold-outputs": [
    "1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8#0",
    "1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8#1",
    "1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8#2"
  ],
  "fold-transaction": "1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8",
  "folded": [
    {
      "key": "454576734a4b65544e525074784a57565642546c5045745868783551344c7738346139334b75622d41315037",
      "kind": "registration",
      "output": "7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73#0"
    }
  ],
  "left": "0",
  "outcome": "success",
  "registry-state": "rebuilt from the public history of its state token",
  "skipped": []
}
```

### Advance after the group rotates

`ckeri registry advance --vault controller.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --aid EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7 --rotation-export EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7-rot1-kel.cesr`

```json
{
  "advance-fee": "2131352",
  "advance-transaction": "98ef0cfaa3fe7543d0fa87171c9f2c5bb8b6bd074845cabfbfc3c9929643b38b",
  "checkpoint-output": "98ef0cfaa3fe7543d0fa87171c9f2c5bb8b6bd074845cabfbfc3c9929643b38b#0",
  "checkpoint-spent": "1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8#1",
  "command": "registry advance",
  "outcome": "success",
  "sequence": "0 -> 1"
}
```

### Read the checkpoint back

`ckeri checkpoint --koios-token-file TOKEN_FILE --aid EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7`

```text
source: https://preprod.koios.rest/api/v1
identifier: EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7
current-key: DDm8qjrxHPd8WIgAzn6A0cmSVlWcfbDW6U7YpTUrR_Po
current-key: DOP9DLS0F-IX9nbxgXZodXT3FnajvOr5y2ge23ceM7lJ
current-key: DBuyoNY3iMY0BqPWaGgsrTcytLOOC9atdyw9_FTQ8M14
checkpoint-output: 98ef0cfaa3fe7543d0fa87171c9f2c5bb8b6bd074845cabfbfc3c9929643b38b#0
checkpoint-token-policy: 454107569c46d8abdb1fdbbf5d497ebdb096ae1b3579038e051b0e83
checkpoint-token-name: f971916b456fe406eccb6ed1a40baca4d03e0e7e1e4838517baaf72b0d855f50
fold-transaction: 1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8
fold-chain-point: slot 141265446 block 71408a9b78948335d6a08d1c576ee2944cbe8daaa4fcdc336eda059443f82cfe
advance-transaction: 98ef0cfaa3fe7543d0fa87171c9f2c5bb8b6bd074845cabfbfc3c9929643b38b
pending-output: 7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73#0
booking-transaction: 7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73
booking-output-index: 0
inception-digest: EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7
links: complete
```

## 3. The 1,050-byte event that was refused before

`EBT_97p1V4wph6vAWfZHW9Vny3UmSEVvR72EJjixs4Q5`, a 2-of-3 group inception of twelve witnesses, 1,050 bytes: the event that
`ckeri` used to refuse with the length error. Booked by the folder wallet (not the controller's), then folded by the controller's wallet.
No rotation was made for it.

`ckeri registry register --vault folder.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --kli-export EBT_97p1V4wph6vAWfZHW9Vny3UmSEVvR72EJjixs4Q5-kel.cesr --deposit 77000000`

```json
{
  "booking-evaluated-units": "9658961 memory, 4300309993 steps",
  "booking-fee": "1894531",
  "booking-output": "5744db6310098f465565f5f859915f95ee5fdb2a9d1f7dac45cfebfc764b21da#0",
  "booking-transaction": "5744db6310098f465565f5f859915f95ee5fdb2a9d1f7dac45cfebfc764b21da",
  "certificate-0-evaluated-units": "10097898 memory, 5450429907 steps",
  "certificate-0-fee": "1652773",
  "certificate-0-output": "708fb7421fe0587c30fb9bf849558fda53928fbbc309db6662eab6e20ec3f14d#0",
  "certificate-0-transaction": "708fb7421fe0587c30fb9bf849558fda53928fbbc309db6662eab6e20ec3f14d",
  "certificate-1-evaluated-units": "684306 memory, 375212158 steps",
  "certificate-1-fee": "607281",
  "certificate-1-output": "42673a78aa494e3e05ca5d9980ae185ccf4d26d1515676a21ded67b2f7aa7c97#0",
  "certificate-1-transaction": "42673a78aa494e3e05ca5d9980ae185ccf4d26d1515676a21ded67b2f7aa7c97",
  "command": "registry register",
  "deadline-ms": "1796949537000",
  "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
  "outcome": "success",
  "premint-evaluated-units": "1631924 memory, 649600659 steps",
  "premint-fee": "833288",
  "premint-transaction": "6c09919275213b1da5c1e30096401acb84eec563d3c0cf3affab86aed1e1d7b5",
  "proof-output": "6c09919275213b1da5c1e30096401acb84eec563d3c0cf3affab86aed1e1d7b5#0",
  "time-left-ms": "546941",
  "validity-interval-ms": "1796948967000..1796949177000"
}
```

`ckeri registry fold --vault controller.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --pending 5744db6310098f465565f5f859915f95ee5fdb2a9d1f7dac45cfebfc764b21da#0`

```json
{
  "command": "registry fold",
  "fold-fee": "746394",
  "fold-outputs": [
    "9268d9d46cdee7fccea9e7372b39a2329058f2621dcd850fd63d0f7582dd4991#0",
    "9268d9d46cdee7fccea9e7372b39a2329058f2621dcd850fd63d0f7582dd4991#1",
    "9268d9d46cdee7fccea9e7372b39a2329058f2621dcd850fd63d0f7582dd4991#2"
  ],
  "fold-transaction": "9268d9d46cdee7fccea9e7372b39a2329058f2621dcd850fd63d0f7582dd4991",
  "folded": [
    {
      "key": "4542545f39377031563477706836764157665a485739566e7933556d53455676523732454a6a697873345135",
      "kind": "registration",
      "output": "5744db6310098f465565f5f859915f95ee5fdb2a9d1f7dac45cfebfc764b21da#0"
    }
  ],
  "left": "0",
  "outcome": "success",
  "registry-state": "rebuilt from the public history of its state token",
  "skipped": []
}
```

## 4. The GLEIF Root inception

The 1,181-byte inception of the GLEIF Root (`EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2`), as GLEIF's public witness serves it
(`http://65.21.253.212:5623/oobi/EINmHd5g7iV-UldkkkKyBIH052bIyxZNBn9pq-zNrYoS/controller`, the answer also holds the log of the
identifier delegated by the Root), with its receipts. The event carries the configuration trait `"c":["EO"]`.

Before the booking read the configuration list as signed, `ckeri` refused it at booking, with nothing submitted and nothing spent:
`writer-unreadable: ... R6EventNotCanonical`. These runs use a registry deployed with the scripts that read the list as signed
and `ckeri 0.6.0` built from the same sources. One wallet, the funding wallet, signed every transaction below; its key is named by path only.

### Deploy a registry with the new scripts

`ckeri registry deploy --wallet-skey KEY_FILE --koios-token-file TOKEN_FILE --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --minimum-ada 2000000 --max-equivocators 1`

State token: `b0ccf477f9d2c2f7989f9047918568e4dbc7292962c5c2d3d364b540.5ee78b2d02418c4420d44621e2ef1f41d37dfcff6990bce81ffa6a01651a80fb`.
Ten transactions, all included:

| Step | Transaction |
|---|---|
| Publish the state template | `f2e77a13785571b30794cde59d3bc178392fe3f5ebf8e4da63b415b87de61d79` |
| Publish the booking attestation | `228bfb33c50314289c302b01882a059b4b0c33d6b8403042d0d0777ddcc7363f` |
| Publish the application | `f48d855700f487b4dcbc78d3703070d5f00043b625fd05a25fd51bb0649b6baa` |
| Publish the state script | `2bdfac5f2326db875cea1e0bcceac50564956a39b87549fc3c070ac58e94feac` |
| Publish the hash proof | `6516825166f7a02fc43ca07dd7ca024054f10f97fb4f8a07857bf3ef6843223f` |
| Publish the chunk certificate policy | `a9ece2e8e00782d0758d850bb7ae08990d0755f19c5ad5efd9b46bb3aac4d39a` |
| Publish the fact policy | `f6b6fa1414f694db3398e92f28c1915c2d072351ed6f7fbc226cf96d66a6d71c` |
| Publish the change policy | `c8b72193a06a9c9c5a8fec451c06a754f79237f9deb6e821be1a5b7787ab55be` |
| Publish the checkpoint validator | `068973e692f9b725edeb9b7b9628f7ff75cdc2d507e3adc19dcb74e58e5c68e3` |
| Create the registry | `7effd7a59da617820c8614cdbe37da8c2c609b7d35bfe3ae57a55200900e4c5e` |

### Register the Root (four transactions: two certificates, the premint, the booking)

`ckeri registry register --wallet-skey KEY_FILE --koios-token-file TOKEN_FILE --kli-export EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2-kel.cesr --deposit 77000000`

```json
{
  "actual-width-ms": "210000",
  "booking-evaluated-units": "15033563 memory, 5727451048 steps",
  "booking-fee": "2345266",
  "booking-output": "238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1#0",
  "booking-transaction": "238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1",
  "certificate-0-evaluated-units": "10097898 memory, 5450429907 steps",
  "certificate-0-fee": "1652773",
  "certificate-0-output": "9d32f5ad5577c0723f68178ae0f9f50c7f33ffa743558f36ce427b1ab8f58c9c#0",
  "certificate-0-transaction": "9d32f5ad5577c0723f68178ae0f9f50c7f33ffa743558f36ce427b1ab8f58c9c",
  "certificate-1-evaluated-units": "1939450 memory, 1051899660 steps",
  "certificate-1-fee": "746641",
  "certificate-1-output": "d534581f1cc0531990349b99187abb878d1327872ee7b78e64d1070727f50a4d#0",
  "certificate-1-transaction": "d534581f1cc0531990349b99187abb878d1327872ee7b78e64d1070727f50a4d",
  "command": "registry register",
  "deadline-ms": "1796974134000",
  "intended-width-ms": "210000",
  "outcome": "success",
  "premint-evaluated-units": "1633853 memory, 649714103 steps",
  "premint-fee": "839359",
  "premint-transaction": "284a046df99bd42c979ff540b72fd6521c55aaf6bd1b2a33a4ac71bccce50c59",
  "proof-output": "284a046df99bd42c979ff540b72fd6521c55aaf6bd1b2a33a4ac71bccce50c59#0",
  "time-left-ms": "558158",
  "validity-interval-ms": "1796973564000..1796973774000",
  "validity-interval-slots": "141290364..141290574"
}
```

### Fold

`ckeri registry fold --wallet-skey KEY_FILE --koios-token-file TOKEN_FILE --pending 238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1#0`

```json
{
  "command": "registry fold",
  "fold-fee": "755171",
  "fold-outputs": [
    "a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d#0",
    "a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d#1",
    "a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d#2"
  ],
  "fold-transaction": "a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d",
  "folded": [
    {
      "key": "45445031764863775f7763344d5f5f466a35332d634a61426e5a5a4153642d614d546153795745512d504332",
      "kind": "registration",
      "output": "238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1#0"
    }
  ],
  "left": "0",
  "outcome": "success",
  "registry-state": "rebuilt from the public history of its state token",
  "skipped": []
}
```

### Read the checkpoint back

`ckeri checkpoint --koios-token-file TOKEN_FILE --aid EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2`

```text
source: https://preprod.koios.rest/api/v1
identifier: EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2
current-key: DFkI8OSUd9fnmdDM7wz9o6GT_pJIvw1K_S21AKZg4VwK
current-key: DA-vW9ynSkvOWv5e7idtikLANdS6pGO2IHJy7v0rypvE
current-key: DLWJrsKIHrrn1Q1jy2oEi8Bmv6aEcwuyIqgngVf2nNwu
current-key: DD6JYvXBsVAmEtirgwKPQBHFwVQfX4f_CZQmBsOh_1hT
current-key: DOOyxiELz2xqQCebeimJC4PW9Xv_5xgRkW7q_TC2lToN
current-key: DGoS9UZrs0u2jiCMlMGAG5xpUwQQ66NyqEoxmq8OiFUT
current-key: DBaAts7zYaRUNMkWIgWN5TL85cp61mHk_wlWzsIM-cc_
checkpoint-output: a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d#1
checkpoint-token-policy: b0ccf477f9d2c2f7989f9047918568e4dbc7292962c5c2d3d364b540
checkpoint-token-name: 2ffdbea00379e60226c5df26f65448c0aeba475354aac3340d02bc60e93d0086
fold-transaction: a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d
fold-chain-point: slot 141290484 block cee39637f5d1973c7a2fca3f29da0aa48196497684ab22edbc07c06a3ddb65d3
pending-output: 238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1#0
booking-transaction: 238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1
booking-output-index: 0
inception-digest: EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2
links: complete
```

### Transactions that did not give a registry

- The deployment first stopped before any transaction: its funds check counted 35,000,000 lovelace of the funding wallet, which held one output of 3,636,967,889 lovelace and smaller ones. That output was split into three of 1,000,000,000 lovelace and a change output, by `cardano-cli` (`492e6a850d1f9bdd570704d2c4510dfe56226bede06e49318cb99880b8e7afdc`, 307 bytes, fee 200,000 lovelace).
- A deployment with the first form of the new scripts landed its first publication (the state template, `c54b6ddbcce55b1954e54693b9c449dc4107c9670c7ac55fc079484dedf752a3`, 8,247 bytes, fee 518,249 lovelace) and then the node refused the publication of the booking attestation: 16,486 bytes against the limit of 16,384. Its registry was abandoned; the lovelace of that publication and the fee are spent, and nothing else was submitted. The scripts were shortened (the booking attestation is 16,076 bytes, against 16,023 before the traits and 16,190 in the form that was refused) and the deployment above was made from the shorter scripts.
