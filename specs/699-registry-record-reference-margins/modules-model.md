# Modules model (#699)

- **reference-input measurement (new, end-to-end suite)**: builds and
  evaluates today's rotation and freeze with and without the registry record
  as a reference input on a devnet. Depends on the existing end-to-end
  transaction builders; nothing depends on it. Excluded from the hosted
  shards; run by its own app.
- **registry-record lookup spike (new, `spikes/`)**: a standalone Aiken project
  holding the minimal lookup script. Depends on nothing in `onchain/`; nothing
  shipped depends on it.

No shipped module changes. Data: see `data-model.md`. Functions: see
`functions-model.md`.
