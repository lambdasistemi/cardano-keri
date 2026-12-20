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
- **Package examples are generated from the overlay.** `ckeri` builds each package's example transactions from its overlay's values (deployment scripts, payer, chosen attestation): one satisfying transaction per rule holding the shape the rule judges, and one violating transaction per alteration the Turtle fixtures use. The repository's package is that output for the fixture deployment. Real-step evidence stays in the Turtle fixtures from devnet transactions and in a devnet run that signs every kind's honest bundle with `cwt` against a package written for that run's deployment.
- **What is reported does not change.** If a rule cannot be expressed in the subset with the same reports, the writer files a question naming the rule and the transactions whose verdict would change.
