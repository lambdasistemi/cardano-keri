# Plan (issue 897)

## Slices

1. **Rules on the wallet's checker.**
   - Move the offchain input `cardanoLedgerRdf` to cardano-ledger-rdf 0.5.2.0 (commit 10a5fd7).
   - Rewrite the three rules within the subset:
     - focus outputs, mints and script runs through `sh:targetSubjectsOf` on a predicate of the focus, anchored to the signing transaction (`?tx a cardano:Transaction`), as cardano-wallet-tools docs/bundle.md asks;
     - turn each disjunction over labels into a conjunction of FILTER NOT EXISTS clauses, one per label.
   - Keep the signer-rules and attestation-burn-rule checks and their controls green on the new `cq-rdf`.
2. **The package.**
   - A package directory in the repository for the devnet fixture deployment, holding the manifest, rules, overlay, blueprints and examples.
   - The examples are transactions: honest and altered Conway transactions, with producers where needed.
   - A hosted step runs `cq-rdf rules check` on it.
   - `ckeri` writes the same package for a given deployment and payer.
3. **Docs.** The signer-rules page says how to make the package and use it with `cwt`.

## Decisions

- **The pin is the 0.5.2.0 release (commit 10a5fd7).** The release names no entry in scripts/unreleased-pins.txt.
- **Transaction examples are built, not hand-edited.** An honest transaction comes from a devnet run of the step. Its altered form is the same body with the stranger output, foreign output or foreign script added, by a program in the repository, not by hand. Every example's origin is recorded beside it.
- **Examples in a package made for another payer.** If a package written for another deployment or payer cannot keep the repository's examples passing, the writer files a question; nothing is dropped silently.
- **What is reported does not change.** If a rule cannot be expressed in the subset with the same reports, the writer files a question naming the rule and the transactions whose verdict would change.
