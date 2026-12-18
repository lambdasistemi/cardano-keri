# Plan

## Stage 1: state and refute (done)

`lean/CardanoKeri/RefundComposition.lean` (what one transaction owes and pays an
address), `RefundCompositionGoals.lean` (`RefundsComposedInEveryTransaction`,
`refunds_composed_refuted`) and `RefundCompositionExample.lean` (the reproduced
transaction, reached through the model's steps).

## Stage 2: repair the model and prove

1. **refund-tag-model**: the observed output datum gains the repayment form
   naming an output reference; the application's money routing counts, for
   each return, only outputs naming its request; a checkpoint spend's flow
   payments are tied to the transaction's outputs, its refund counted only from
   outputs naming the spent checkpoint. Statements re-reviewed for completeness
   before any proof. The refutation is retired with the witness kept as a
   refusal: the reproduced transaction is not accepted.
2. **composed-refunds-proof**: `RefundsComposedInEveryTransaction` proved.

## Stage 3: validators

A new script generation of the checkpoint and application validators enforcing
refund-names-its-input; budgets before and after on the conviction and the
return. The census sweep, census inventories and registry deployment checks move
with it.

## Stage 4: builders, command line, devnet

The return and conviction builders and `ckeri` return and convict produce tagged
refunds. Devnet: the reproduced transaction refused, the full sum accepted, the
existing controls, two convictions across two deployments.

## Stage 5: documents

How a refund arrives; the Lean correspondence register row.

## Gates

Each stage adds the hosted commands it can break: the Lean job and identities
check (stages 1-2); the on-chain build, census and deployment checks (3); the
offchain build and the end-to-end shards it touches (4); the docs build (5).
