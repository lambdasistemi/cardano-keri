# Preprod record: one payment through `ckeri wallet`

This page records one run on the public Cardano preprod network (network magic 1) on 16 December 2026: a payment of 2 ada from the wallet to its own address, made with the three commands of the mounted wallet tree. The page holds an address, paths and a transaction id; no key, passphrase or provider token.

```mermaid
flowchart LR
    S["ckeri wallet send --bundle"] --> B[(preprod.bundle)]
    B --> G["ckeri wallet sign"]
    G --> W[(witness file)]
    B --> U["ckeri wallet submit"]
    W --> U
    U --> C[Koios: confirmed in a block]
```

## What ran

- Program: `ckeri 0.8.0`, whose `--version` also prints `cardano-wallet-tools 0.2.0-commit-cb9ba31c544b65df35a6ab11031094c67c57c230`. It is the Nix-built `ckeri` of this branch, run with an empty environment.
- Network and provider through the shared wallet settings only: `--network-magic 1`, `--koios-url https://preprod.koios.rest/api/v1` and `--koios-token-file ~/.secrets/koios`.
- The signing key was named by path, `--signing-key ~/.secrets/cardano-keri-preprod/payment.skey`, and the wallet's address is `addr_test1vzdqjmt98smx8my6f5uum0szghuy8ff2hep2e64a9w2pehgnv4mdx`.

The three commands, in this order (the bundle, the witness folder and the receipt are in a scratch folder):

```sh
ckeri wallet send --yes --bundle preprod.bundle --from ADDRESS --to "ADDRESS 2 ada" \
  --network-magic 1 --koios-url https://preprod.koios.rest/api/v1 --koios-token-file ~/.secrets/koios
ckeri wallet sign preprod.bundle --signing-key ~/.secrets/cardano-keri-preprod/payment.skey --out witnesses
ckeri wallet submit preprod.bundle --witnesses witnesses --network-magic 1 \
  --koios-url https://preprod.koios.rest/api/v1 --koios-token-file ~/.secrets/koios --receipt receipt.json
```

`ADDRESS` is the wallet's address above. `sign` takes no provider flags: it works from the bundle alone.

## What it did

| step | result |
|---|---|
| `send --bundle` | one transaction `559f8b4d4778bf6d0ae35da40c1c163ede90dfccefa8a12cddd6c7e8b777d7d1`: 2 ada to the wallet's address, fee 0.165633 ada, 1139.182660 ada of change back to the wallet; the bundle was written and nothing was sent |
| `sign` | printed the transaction's outputs and fee, then wrote one witness file named after the transaction |
| `submit` | outcome `confirmed` by the library, in block `4fe5979749313aa5214e95fd631812119369d2a90fbbc6aea957f6cd4a5e0436`, slot 141759439 |

The transaction can be looked up on any preprod explorer, for example `https://preprod.cardanoscan.io/transaction/559f8b4d4778bf6d0ae35da40c1c163ede90dfccefa8a12cddd6c7e8b777d7d1` (written as code: that explorer answers a link checker with 403).

## What this page establishes

| Statement of this page | The check that establishes it |
|---|---|
| the transaction is in block 4fe59797… at height 5,536,812 in epoch 331 | the provider's transaction record, read back after the run (`tx_info`), and its `tx_status` answer of one confirmation |
| the fee and the outputs are the ones `send` printed | the same record: fee 165,633 lovelace, total output 1,141,182,660 lovelace |
| the three commands ran through the mount of `ckeri` | the program's own output: every line of `send` and `sign` begins `ckeri wallet:` or is the library's inspection, and the program run was `ckeri` alone, with no `singular` or `cwt` program on its PATH |

Not established: the behaviour of the commands on other inputs (the library's own tests), a payment to another address, tokens, or a vault in place of the key file.
