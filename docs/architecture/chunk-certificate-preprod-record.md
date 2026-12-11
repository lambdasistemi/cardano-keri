# Preprod record: registering events over 1,024 bytes

The receipts of the runs on the public preprod network (network magic 1) behind the
[Preprod section of the costs page](chunk-certificate-costs.md). They hold addresses and transaction ids only: no key,
passphrase or provider token. Every transaction id can be looked up on any preprod explorer.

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

## 4. The GLEIF Root inception: refused at booking

The 1,181-byte inception of the GLEIF Root (`EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2`), as GLEIF's public witness serves it
(`http://65.21.253.212:5623/oobi/EINmHd5g7iV-UldkkkKyBIH052bIyxZNBn9pq-zNrYoS/controller`, the answer also holds the log of the
identifier delegated by the Root), with its receipts. The event carries the configuration trait `"c":["EO"]`.
The registration was refused at booking and is waiting on a ruling. Nothing was submitted and nothing was spent.

`ckeri registry register --vault folder.vault --passphrase-fd 3 --koios-token-file TOKEN_FILE --kli-export EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2-kel.cesr --deposit 77000000`

```json
{
  "command": "registry register",
  "outcome": "client-refusal",
  "reason": "kli-export-invalid: EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2-kel.cesr: writer-unreadable: the signed bytes that wrote the live checkpoint are not events this reader reads: R6EventNotCanonical",
  "spend": "nothing was submitted; nothing was spent"
}
```
