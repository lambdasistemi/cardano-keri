# Tasks: a transaction that fits the chain's limits is not refused for its margin

## Slice: declared units within the limit, final transaction evaluated

- [ ] margin-within-limit: the margin is reduced so the declared total stays within the limits when the measured units fit
- [ ] final-evaluated: the transaction at its declared units is evaluated before submission and refused if any purpose needs more than it declares
- [ ] same-rule-everywhere: deploy and every transactMeasured command follow both rules
- [ ] gleif-root-books: the GLEIF Root's inception books on a local devnet at mainnet's limits (acceptance run, recorded in the PR)
