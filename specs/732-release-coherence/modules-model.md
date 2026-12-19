# Modules model

- `offchain/cli` (`Cardano.KERI.CLI`): the version rows read the build commit through Singular's `Singular.CLI.Version`
  (dependency direction: cardano-keri → singular-registry at the pinned release). No new module in cardano-keri.
- `offchain/flake.nix`: every shipped `ckeri` passes through Singular's stamp step, imported from the pinned Singular
  flake input; no local copy of the stamp.
- `scripts/`: one release-lookup implementation serves the Singular release check and the release-pin check.
- `scripts/release/` and `.github/workflows/release*.yml`: tag names come from version-shaped names only.
