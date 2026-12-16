# Plan (issue 740)

Reference shape: lambdasistemi/singular PR 882 (merge 9fba9bc) and its
`Singular.CLI.WalletMount`, `wallet-help-equality` and `wallet-docs-check`.
Reuse that shape; where Singular 2.0.0 exports what ckeri needs
(`runWalletTree`, `walletIdentityLine`, shared-settings helpers), call it
instead of copying it.

## Pins

- Singular "haskell" group: v2.0.0 tag commit, on every Singular
  `source-repository-package` of `offchain/cabal.project` and
  `cabal.project.devshell`, the `singularDevnet` / `singularBlueprint` inputs
  and `scripts/singular-pins.txt`. The "aiken" and "lean" groups stay at
  their commits (Singular's on-chain tree did not change between v1.2.0 and
  v2.0.0, so the relation aiken-is-an-ancestor-of-haskell still holds).
- cardano-wallet-tools v0.2.0 (cb9ba31c544b65df35a6ab11031094c67c57c230),
  haskell-lockness e53b1be890f8d980b26065ea82b6a697a9ee9dc5, both nix32
  sha256-pinned.
- Library migration follows Singular's
  `specs/691-mount-wallet/removed-exports.md` at v2.0.0, which lists every
  cardano-keri importer with its replacement.

## Slices, in order, each a bisect-safe commit

1. migrate-to-singular-2: pins, library repairs, shared settings, retired
   names refused by name, journeys moved to the 2.0.0 commands of the
   `singular` program. Every existing CI job stays green.
2. mount-ckeri-wallet: `ckeri wallet`, the version row, the help equality
   check, devnet send/sign/submit through ckeri, registry journeys through
   `ckeri wallet`.
3. docs-and-skill: the generated wallet page, runbooks and `skills/ckeri`,
   the command-name check extended to `ckeri wallet`.
4. preprod-payment-record: the one preprod payment, recorded in the wallet
   page (after the devnet rows are green on the pull request).

## Live boundaries

Devnet (e2e shards) for send/sign/submit and the registry journeys; preprod
for the one payment. Each claim names its transaction id.
