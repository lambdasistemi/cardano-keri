# cardano-keri

A KERI controller can register an existing identifier in a registry on Cardano, rotate its keys and let a relying party read the current keys. Someone else can book the identifier on the controller's behalf, from the signed key event log the identifier's witnesses publish, without gaining any control over it. This code is for test networks, not for mainnet.

[What the release does](docs/what-it-does.md) describes the release: its commands, how a registry is created, how an identifier is registered and rotated, the life of a checkpoint and the limits. [Register, read and rotate one identity](docs/user/registry-journey.md) runs the whole journey on a private test chain.

The qualified KERI identifier identifies the controller across rotations. B and D identifiers encode public keys. An E identifier encodes a BLAKE3 digest over the dressed inception event. On Cardano the registry's representative asset locates the checkpoint for that identifier. [How a consumer identifies the checkpoint](docs/design/consumer-identity.md)

## Build from the repository root

```sh
just build-offchain
nix build ./offchain#ckeri
```

`offchain/flake.nix` names no binary cache. To have `nix build` and `nix develop` download haskell.nix's compilers and libraries instead of building them, add `https://cache.iog.io` to `extra-substituters` and its key `cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA=` to `extra-trusted-public-keys` in your own Nix configuration (with a multi-user Nix that is the system's file). Nix then accepts anything signed with that key.

The Haskell command line and builders live in `offchain/`, the Aiken validators in `onchain/` and the executable model in `lean/`. For release packages and how to check them, see [Releases](docs/user/releases.md). The changes of each release are in [CHANGELOG.md](CHANGELOG.md).

## Read further

- [Follow one identity](docs/architecture/follow-one-identity.md) through booking, rotation and conviction in the model.
- [Trust model](docs/design/trust-model.md): what the chain verifies and what a relying party must establish.
- [Roadmap](docs/roadmap.md): planned credential and vLEI verification.
- [The documentation site](https://lambdasistemi.github.io/cardano-keri/), with the simulations and the model reference.
