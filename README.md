# cardano-keri

A KERI controller can register an existing identifier on Cardano, rotate its keys and let another party find the resulting checkpoint. [Register, read and rotate one identity](docs/user/registry-journey.md) walks through the current registry on a private test chain.

The qualified KERI identifier identifies the controller across rotations. B and D identifiers encode public keys. An E identifier encodes a BLAKE3 digest over the dressed inception event. On Cardano the registry's representative asset locates the holding for that identifier. [How a consumer identifies the checkpoint](docs/design/consumer-identity.md)

## Build from the repository root

```sh
just build-offchain
nix build ./offchain#ckeri
```

The Haskell CLI and builders live in `offchain/`, the Aiken validators in `onchain/` and the executable model in `lean/`. For release binaries and verification instructions, see [Releases](docs/user/releases.md).

## Explore the evidence

- [Follow one identity](docs/architecture/follow-one-identity.md) through booking, rotation and conviction in the design.
- [Watch the historical V1 preprod recording](docs/demos/preprod-v1-baseline.md) to inspect a settled registration and close against the earlier scripts.
- [Read the roadmap](docs/roadmap.md) for planned credential and vLEI verification.
- [Open the documentation site](https://lambdasistemi.github.io/cardano-keri/) for the simulator and model reference.
