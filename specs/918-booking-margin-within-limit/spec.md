# A transaction that fits the chain's limits is not refused for its margin

Issue: https://github.com/lambdasistemi/cardano-keri/issues/918

## Story

As a benefactor or controller booking an identifier on a chain at mainnet's limits (16,500,000 memory, 10,000,000,000 steps), I want `ckeri registry register` to book the GLEIF Root's inception, whose booking the node measures at about 15.05M memory, instead of refusing it because the declared units, the measured ones plus a tenth, come to 16.55M.

## Facts the slice builds on

- `transactMeasured` (offchain/registry-builders/Cardano/KERI/Deployment/Registry/Chain.hs) builds the transaction with no budgets, has the node evaluate it, declares for each purpose the measured units plus a tenth (`withMargin`), refuses when the total of the declared units is over the chain's limit (`budget-exceeded`), then rebuilds the transaction at the declared units and settles it. The final transaction is never evaluated.
- The margin exists because the declared units change the fee and the change output, which the scripts see: the final transaction can cost a little more than the one measured.
- Every write of a registry transaction goes through it (certificates, premint and booking of `register`, `advance`, the attestation mint and burn, `return`); `deploy` declares its own margin the same way (Deploy.hs).
- Desk ruling on the route (answer A-007): fit now as below; the refusal before anything is spent (an evaluation of the booking over outputs not yet on chain) is its own issue.

## Requirements

- **margin-within-limit**: when the measured units of a transaction fit the chain's limits, the declared units are the measured ones plus the margin, reduced so that their total stays within the limits; a transaction whose measured units fit is never refused for its margin. When the measured units do not fit, the refusal is today's `budget-exceeded`, naming the units and the limits.
- **final-evaluated**: before a transaction is signed for submission, the transaction at its declared units is evaluated; if any purpose needs more than it declares, or the purposes differ, the transaction is refused before submission, naming the purpose, what it needs and what it declares. Nothing is submitted for a refused transaction.
- **same-rule-everywhere**: `deploy` and every command that goes through `transactMeasured` follow the same two rules.
- **gleif-root-books**: on a local devnet at mainnet's limits, `ckeri registry register` books the GLEIF Root's inception (the witness answer committed by issue 917) and the fold settles it. This is the slice's acceptance run, recorded in the PR; it needs issue 917's reader on the branch.

## Model position

Below the model: how many execution units a transaction declares is the technical layer; no transition, guard, value flow or validator changes, and no script hash changes.

## Out of scope

- Refusing before anything is spent when the booking does not fit (evaluation over staged outputs): its own issue.
- A cheaper booking validator.
