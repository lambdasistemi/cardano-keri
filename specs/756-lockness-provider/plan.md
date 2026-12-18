# Plan

## Strategy

Follow Singular pull request 885: `ckeri` stops opening Koios itself and takes the `LedgerProvider` that Singular's
`withLocknessKoios` / `withLocknessKoiosObserved` construct from `ProviderSettings`. The registry runtime, the
resolver, the readback and the writers take that provider. Singular's session environment `koiosEnv` is `serviceEnv`.

## Constraints

- One backend interface; missing reads go upstream, never a Koios workaround here (operator, 2026-12-08).
- Delete in the same diff: `deployment-koios`, every Koios read path, their Koios-only tests (replaced, no lost assertion).
- Below the model: `lean/` untouched. The Lean pin and the Aiken pin stay; only the Haskell pin moves.
- One build plan: haskell-lockness at Singular 3.0.0's revision; other shared pins (cardano-node-clients,
  cardano-tx-tools) follow Singular 3.0.0 where the solver needs it.
- Coordinate with pull request 747 (checkpoint suspension): if it lands first, its builders go through the provider.
- Merge `origin/main` by a signed merge when it moves; never rebase a pushed branch.

## Live boundaries

- Development network: Singular's `devnet` package (the Koios-shaped facade over a node). It stays until
  haskell-lockness's development-network provider replaces it; the journeys reach it through the same construction.
- Preprod: read-only comparison of `ckeri status` and `ckeri checkpoint`, base versus candidate.

## Slices

One slice, `switch-to-lockness-provider`, OWNER topology: the pin move, the construction switch, the deletion and the
replaced tests must land together to keep the tree building and the confinement list true (bisect-safe as one commit).
