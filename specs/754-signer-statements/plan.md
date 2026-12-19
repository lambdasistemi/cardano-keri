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

Decisions for the rules slice (slices 3 to 5, a second pull request after the statements and proofs merged):

- **The overlay carries the network.** `ckeri registry overlay` writes the network of the payer's address into the overlay, and the payment rule compares each output's network with it. A check on the address text is not a substitute: it tests an encoding, not the network. The checks include a control: an output at the payer's own key on the other network is refused.
- **The payment rule's header states only what the graph represents.** It names the fields the rule reads. Where the transaction graph cannot tell two cases apart, the header lists the gap as waiting on the graph rather than claiming the whole address. The known gap: a pointer stake reference and no stake reference project to the same graph.
- **Refunds carry a datum.** Every refund output carries an inline datum naming the input it repays (issue 757). The rules accept that shape. A rule that depends on the exact encoding waits for the change that fixes it to merge.
- **The `--payer` option refuses a main-network address** with a message that names it.
