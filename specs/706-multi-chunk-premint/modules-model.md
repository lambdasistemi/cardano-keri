# Modules model

| id | module | responsibility | depends on |
|---|---|---|---|
| M-certificate-policy | new Aiken validator for chunk certificates (`onchain/validators/`) | computes one chunk value and mints its certificate; permits burns | `blake3_stream` |
| M-premint | `onchain/validators/hash_proof.ak` and `checkpoint/own_digest.ak` | single-chunk proof unchanged; multi-chunk final check: cut, bind each claimed value to a certificate, combine, compare | `blake3_stream`, `own_digest`, M-certificate-policy's policy id |
| M-size-bound | one Aiken constant used by `event_decoder`, `own_digest`, `registration`, `advance`, `enforcement` | the 2,048-byte bound | none |
| M-haskell-decoder | `offchain/lib/Cardano/KERI/AID/Checkpoint/EventDecoder.hs` | same bound and verdicts as the Aiken decoder | none |
| M-chunk-values | off-chain BLAKE3 chunk value and certificate name computation (placement in `offchain/lib`) | what the builders put in redeemers and token names | existing Haskell BLAKE3 use |
| M-deployment | `offchain/deployment` script loading and registry deploy | builds and publishes the certificate policy; applies the premint's parameter | M-certificate-policy, M-premint |
| M-builders | `offchain/deployment/.../Registry/Transaction/Register.hs` and a certificate transaction builder | certificate transactions, extended premint, declared units from evaluation or a pinned measured table | M-chunk-values, M-deployment |
| M-ckeri | `ckeri registry register` and `advance` | drive M-builders; refuse above the bound before spending | M-builders |
| M-vectors | off-chain `gen-vectors` and the Aiken tests consuming its output | the single source of cross-layer vectors | M-haskell-decoder, M-chunk-values |
| M-docs | `lean/EXTERNAL-PREMISES.md`, `docs/architecture/observer-architecture.md`, `docs/architecture/registry-identities.md`, a measurements page | the declared gap, the bound, the costs | none |

Dependency direction: the premint depends on the certificate policy (by policy
id), never the reverse. Booking and the registration observer do not change:
they keep reading the premint's token.
