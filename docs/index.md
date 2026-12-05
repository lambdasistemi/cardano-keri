# Keep a KERI identity on Cardano

[Register, read and rotate one identity](user/registry-journey.md). Deploy a registry on a private test chain, book a signed KERI inception, fold it with a second wallet and read the checkpoint. Then rotate the keys and check the successor output under the same identifier.

## What you can do

```mermaid
flowchart LR
    A[Controller books inception] --> B[Folder delivers checkpoint]
    B --> C[Reader checks current keys]
    C --> D[Controller rotates]
    D --> E[Reader verifies successor]
```

## The accepted design

The controller supplies the signed event. An independent folder can deliver the checkpoint. A relying party checks its registry, representative asset and current key state. [Follow one identity](architecture/follow-one-identity.md) traces those roles through the model, including the conditions that refuse an operation. Play the [checkpoint](simulator/index.html) and [registry](simulator/registry/index.html) simulations to inspect those transitions.

<a id="shipped-on-main-today"></a>

## What you can run or inspect

| Evidence | What it shows |
| --- | --- |
| [Current registry on a private test chain](user/registry-journey.md) | Build the attested blueprint and CLI together. The `registry` commands deploy, register, fold, return and advance. The CLI also exposes `freeze` and `top-up` through separate commands. Check each command's inputs with `--help`. |
| [Registry identity and script hashes](architecture/registry-identities.md) | Compare the source revision, upstream package, terms and derived script identities for the local generation. |
| [Witnessed rotation on preprod](preprod-rotation-demo.md) | Verify the fresh registry, both bookings, the independent fold, the sequence-1 checkpoint and the expired-booking refund. |
| [Historical V1 preprod recording](demos/preprod-v1-baseline.md) | Inspect registration and signed close with `ckeri` 0.4.0 at `7984b62` on 23 September 2026. That deployment used the V1 checkpoint datum and manifest. |
| [Offered API](https://lambdasistemi.github.io/cardano-keri/offered-api/) | Explore executable model operations, examples and schemas. For the implementation, see the [Haskell component manifest](https://github.com/lambdasistemi/cardano-keri/blob/main/offchain/cardano-keri.cabal) and [Aiken modules](https://github.com/lambdasistemi/cardano-keri/tree/main/onchain/lib). |

## How to read these pages

Start with the [KERI primer](keri-primer.md) for pre-rotation and the [consumer checklist](user/consumer-checklist.md) for accepting a checkpoint. For planned credential verification, see the [roadmap](roadmap.md) and [planned preprod demos](demos/index.md). Each planned demo names the receipt needed to establish its outcome.
