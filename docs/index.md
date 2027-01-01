# Keep a KERI identity on Cardano

A KERI controller wants a Cardano application to recognise the same identifier after the keys rotate. cardano-keri puts the identifier into a registry on Cardano, where a checkpoint holds its current keys, moves to each rotation that somebody submits and enough of the former witnesses confirmed, and lets a relying party read the keys of the registry it trusts. [Register an identifier on preprod](user/preprod-journey.md) takes you from the released files, without Nix, to an identifier of your own on the preprod test network. [Register, read and rotate one identity](user/registry-journey.md) runs the whole journey on a private test chain.

## What you can do

```mermaid
flowchart LR
    A[Controller or benefactor books the inception] --> B[A folder delivers the checkpoint]
    B --> C[A reader checks the current keys]
    C --> D[The controller rotates]
    D --> E[The reader sees the new keys under the same identifier]
```

[What the release does](what-it-does.md) describes the release: the commands, how a registry is created, how an identifier is registered and rotated, the life of a checkpoint and the limits. This code is not for mainnet.

## How these pages are organised

| Section | What it holds |
| --- | --- |
| Use it | Guides for the commands of the release: deploy a registry, register, fold, return, advance and read. |
| How it works | The registry, the checkpoint, the trust model and the scripts of this release. Where a page also records version 1 or describes the model beyond the release, the section says so. |
| Model reference | The Lean model's offered operations and the two simulations, which play the model's transitions, including some that the release does not implement. |
| Background | Primers on KERI, ACDC and the financial vocabulary, and why Cardano. |
| Plans | Work that the release does not do: credentials, hunters, poison, the planned preprod demonstrations. Every page carries a **Plan** note. |
| History | Records of earlier designs and deployments, kept as written. Every page carries a **History** note. |

Start with the [KERI primer](keri-primer.md) for pre-rotation and the [consumer checklist](user/consumer-checklist.md) for accepting a checkpoint.
