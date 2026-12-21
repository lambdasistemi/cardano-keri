# Examples

Every transaction here is unsigned and spends the one output of `examples/producer.hex`, a transaction that pays the payer and spends a made-up input.
`ckeri registry rules-package` builds them from the overlay of this package: the deployment's scripts and the chosen attestation, and a payer of their own: the test key of the end-to-end journeys,
which `payer.local-overlay.ttl` names in the layout `cwt local-overlay` writes. The overlay of the package names no payer. A check joins `payer.local-overlay.ttl`
to the overlay of the package, as `cwt sign --local-overlay` joins a signer's own, before it judges an example.
A satisfying example holds the shape its rule accepts; a violating example is that transaction with the one alteration named below. To check an example
with the wallet, put it in a bundle of version 2 with `examples/producer.hex` as its producer and sign it with `cwt sign --local-overlay`, which joins the local overlay; `cwt bundle check` reads none.

The burn rule judges every transaction of this package, so every example burns the chosen attestation once, except `examples/attestation-burn-only-chosen/burn-of-another-asset.hex`, which burns another one.

| file | rule | verdict | alteration | what it shows |
|---|---|---|---|---|
| `examples/nothing-but-payments/honest.hex` | `nothing-but-payments.shacl.ttl` | satisfying | none | the change returns to the payer's own address and the other output is at the application script of the deployment |
| `examples/nothing-but-payments/stranger-output.hex` | `nothing-but-payments.shacl.ttl` | violating | an output at a payment key that is not the payer's | reported: an output is placed at a credential that is neither the payer nor a script of the deployment |
| `examples/nothing-but-payments/foreign-script-output.hex` | `nothing-but-payments.shacl.ttl` | violating | an output at a script that is not one of the deployment | reported: an output is placed at a credential that is neither the payer nor a script of the deployment |
| `examples/nothing-but-payments/output-at-a-published-policy.hex` | `nothing-but-payments.shacl.ttl` | violating | an output at the script address of a policy the deployment published | reported: an output is placed at a credential that is neither the payer nor a script of the deployment |
| `examples/nothing-but-payments/burn-with-change-at-a-published-policy.hex` | `nothing-but-payments.shacl.ttl` | violating | a correct burn with an output at the script address of a policy the deployment published | reported: an output is placed at a credential that is neither the payer nor a script of the deployment |
| `examples/no-foreign-script-carried/honest.hex` | `no-foreign-script-carried.shacl.ttl` | satisfying | none | the only scripts carried are the scripts of the deployment (the attestation policy and the others it published), in the witness set and as reference scripts |
| `examples/no-foreign-script-carried/foreign-script-in-the-witness-set.hex` | `no-foreign-script-carried.shacl.ttl` | violating | a script that is not one of the deployment, in the witness set | reported: a script in the witness set is not one of the deployment |
| `examples/no-foreign-script-carried/foreign-reference-script.hex` | `no-foreign-script-carried.shacl.ttl` | violating | a script that is not one of the deployment, attached to an output as a reference script | reported: a reference script on an output is not one of the deployment |
| `examples/attestation-burn-only-chosen/honest.hex` | `attestation-burn-only-chosen.shacl.ttl` | satisfying | none | the chosen attestation is burnt with quantity -1 and no other asset is burnt |
| `examples/attestation-burn-only-chosen/burn-of-another-asset.hex` | `attestation-burn-only-chosen.shacl.ttl` | violating | an attestation other than the chosen one is burnt | reported: the chosen attestation is not burnt with quantity -1, and an asset other than the chosen attestation is burnt |
