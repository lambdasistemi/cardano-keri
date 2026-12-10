# Plan (#699)

Class: measurement. Ships no product behaviour; the shipped scripts, their
identities and the commands stay byte-identical.

## Strategy

1. Reuse the devnet journeys that already build and submit the attested
   generation's rotation and freeze (the end-to-end suite under
   `offchain/e2e`), and the existing measurement precedent there (an example
   excluded from the hosted shards and run by its own app, like the registry
   timing measurement).
2. Add one measurement example that, on one devnet: places a registry-record
   UTxO (marker token + inline datum), builds today's rotation and freeze,
   evaluates them, rebuilds each with the record as one more reference input,
   evaluates again, and submits at least one of each variant so the numbers
   are those of transactions the node accepts.
3. Put the minimal lookup script in its own Aiken project under `spikes/`,
   compiled with the repository's pinned Aiken; run it on the devnet in the
   measured transaction shape (for example as a zero-withdrawal or an extra
   spend of its own) and record its units.
4. Write the report (`REPORT.md` beside the spike or under the spec
   directory) with the table, the conclusion, the command and the raw output.

## Constraints

- Own `TMPDIR` for every devnet run (devnets share fixed `/tmp` paths
  otherwise).
- The new example is excluded from the hosted shards with a reason, so the
  shard-coverage check stays green.
- No edit under `onchain/`, the generation blueprints, `docs/`, `skills/`,
  `offchain/cli`, `offchain/registry-commands`, the demo shell or the runbook.

## Slices

One slice: measurement harness, lookup spike, report.
