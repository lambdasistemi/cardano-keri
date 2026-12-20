# Recorded preprod answers

Each `*.json` file is one answer of the public Koios preprod service
(`https://preprod.koios.rest/api/v1`), kept as Singular's recorded
exchanges keep them: the request, the status, headers and body of the
answer, the time it was recorded and the SHA-256 of the body.

Provenance: ported unchanged from the recordings of lambdasistemi/singular
at `7d2baa053` (`offchain/test/fixtures/koios/preprod/`), licence
Apache-2.0 on both sides, recorded on 2026-10-04 and 2026-10-29 (the
`recorded_at` field of each file). Nothing was submitted and no key was
used.

| file | what it is for |
|---|---|
| `address_utxos-94058923a1afca04.json` | the outputs of the wallet address the deploy specs use: fifteen outputs, six carrying a reference script |
| `tip-052ca95a1ac23fa7.json` | the chain tip the wallet outputs were read at |
| `cli_protocol_params-b777448425778d13.json` | the protocol parameters of the same moment |
| `tx_cbor-wallet-outputs.json` | the transactions that created those outputs |

`../preprod-protocol-parameters.cbor` is the same parameter set as ledger
bytes, for the evaluation specs.

`tx_cbor-wallet-outputs.json` was recorded for this repository on
2026-12-18 from the same public Koios preprod service (one read, no key,
nothing submitted): the transactions that created the fifteen outputs
above, which the provider reads to give each output its full form. It is
named by its content because its request body lists twelve transaction
hashes.
