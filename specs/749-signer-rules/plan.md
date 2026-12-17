# Plan (issue 749)

## Pins

- cardano-ledger-rdf at its release tag `v0.4.0.0` (`cq-rdf`), a new input of
  the offchain flake, used only by checks and tests.
- The wallet rule checker's supported subset, as cardano-wallet-tools names
  it for its rule-checked signing; ckeri's rule files stay inside it.

## Slices, in order, each a bisect-safe commit

1. registry-overlay-command: the command, its settings, its refusals, the
   help golden, command-line tests with a resolver the test hands in.
2. overlay-on-devnet: the devnet attestation journey writes the overlay for
   its registry and checks its hashes against the deployed ones.
3. attestation-burn-rule: the rule file, the fixture graphs and the hosted
   check: the devnet journey's burn passes; a burn of another attestation
   and a burn of two attestations fire.
4. signer-rules-page: the documentation page, linked from the site's
   navigation, and the ckeri skill's command list if it names commands.

## Checks

The commands hosted CI already runs for the paths this ticket touches, and
one new hosted check for the rule (a CI change in this ticket):

- offchain job: `nix run --quiet --no-write-lock-file .#backend-check`,
  `.#format-check`, `.#hlint`, from `offchain/`;
- e2e shard `e2e-registry-attestation` and `e2e-shard-coverage`;
- devshell job: the dev-shell cabal build;
- flake-lock guard: `bash scripts/check-flake-lock-guard.sh`;
- docs: the presentation check and the docs build;
- ckeri skill check, if the skill changes.

## Live boundaries

The overlay is read from the chain through the registry resolver every other
registry command uses; the rule is run by `cq-rdf shacl` on a graph `cq-rdf`
built from the real transaction bytes. No network in hosted checks beyond the
devnet.
