# Plan (issue 754)

Ordered slices, each bisect-safe:

1. **statements**: the predicates, their Bool mirrors, the signer's acceptance, and the declared transaction shapes for commitment and attestation, with every theorem stated and left `sorry`. The mutant ledger is drafted. Then the statement audit, which must return READY-TO-PROVE.
2. **proofs**: correctness of each Bool mirror, protection, refusal of each witness, and non-vacuity. Zero `sorry` on a clean build, and the mutant campaign recorded.
3. **rules**: the SHACL rule files, the burn rule's new header citations, and the fixtures taken from the necessity devnet receipts (altered and unaltered transactions as graphs, plus the overlay).
4. **rule checks in CI**: a flake app per rule, or one app for all of them, each as a hosted step in the `offchain` job.
5. **identities and docs**: the registry-identities revision, the conformance fingerprint, and the signer-rules page.

Constraints:

- The necessity branch is read-only input. Its witnesses are imported into `main` only as the declarations this slice needs. Its exploratory modules are not merged wholesale.
- Rules use only the wallet's SPARQL subset:
  - basic graph patterns;
  - `FILTER` with comparisons, `&&`, `||` and `!`;
  - `FILTER EXISTS` and `FILTER NOT EXISTS`;
  - no `OPTIONAL`, `UNION`, property paths, aggregates, arithmetic or string functions;
  - targets only `sh:targetClass`, `sh:targetSubjectsOf` or `sh:targetNode`.
- Jena is used only in tests and checks.
