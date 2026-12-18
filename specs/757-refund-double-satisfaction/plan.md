# Plan

## Stage 1: state and refute (this stage)

1. **composed-refund-statement**: a new Lean module beside the custody
   history that defines what a transaction owes each address across all its
   steps, what its outputs pay that address, and the composed guarantee as a
   proposition over every reachable transaction the model accepts. The
   positive theorem and its refutation are first written with `sorry` and the
   statements reviewed for completeness before any proof.
2. **composed-refund-refutation**: the refutation proved by a concrete
   reachable witness, built from the model's registration, booking, fold,
   commitment and conviction steps and the application's acceptance of the
   request return, with the shared refund address paid only the larger
   amount. The positive theorem stays a stated proposition (it is false in
   this model); only its refutation is a theorem.

Each Lean commit updates the Lean revision on
`docs/architecture/registry-identities.md`. A change to `lean/lakefile.lean`
may move the consumer model bindings; both have hosted checks.

## Stage 2 and later: after the repair mechanism is decided

Candidates under consideration, with their costs, are recorded on the issue's
decision; none is chosen here. After the decision: repair the model and prove
the composed guarantee; then the validators as a new script generation (the
census sweep, census inventories and registry deployment checks move with
it); then the builders; then the devnet regression (the reproduced
transaction refused, the full sum accepted, the existing controls); then the
documents and the Lean correspondence register row.

## Gate for stage 1

The hosted Lean job (`lake build` with no `sorry`, the vendored theorems, the
retirement ledger, the consumer model) and the identities check.
