# Status and checkpoint show the sequence number, the witnesses and the fault bound

Issue: https://github.com/lambdasistemi/cardano-keri/issues/915

## Story

As a person who has just advanced an identifier (a witness handover: same signing key, witnesses changed), I want `ckeri status` and `ckeri checkpoint` to show the event's sequence number, the witnesses that now serve the identifier with their threshold, and the registry's fault bound, so that I can see the identifier moved from sequence 0 to 1 and who witnesses it, not only that the checkpoint output changed.

## Facts the slice builds on

- Both commands print one `name: value` line each through one renderer (`renderReadback`, offchain/registry-commands/Cardano/KERI/Deployment/Registry/Command/Read.hs): source, identifier, `current-key:` once per key, `checkpoint-output:`, the token and link lines. The stored state comes from `Readback` (offchain/registry-runtime/Cardano/KERI/Deployment/Registry/Readback.hs), which today carries the identifier and current keys only.
- The checkpoint datum (`CheckpointDatum`, offchain/lib/Cardano/KERI/AID/Checkpoint/Datum.hs) holds the KEL event's own sequence number (`cdNativeSn`, the number `kli` shows), the witnesses as verification keys (`cdWitnesses`), their threshold (`cdToad`), and a checkpoint counter (`cdSeq`).
- The registry's fault bound (its maximum number of equivocators, the deploy's `--max-equivocators`) is in its release identity (`riMaxEquivocators`, offchain/lib/Cardano/KERI/AID/Release.hs), which both commands already resolve; it is absent for a registry deployed without one.
- The two commands' help lines are "Report an AID's checkpoint from the registry" and "Report one checkpoint from the registry" (offchain/cli/Cardano/KERI/CLI.hs); a preprod reader mistook one for the other.

## Requirements

- **sequence-and-witnesses**: when a checkpoint is found, both commands print, after the `current-key:` lines and in this order: `sequence-number: <n>` (the KEL event's sequence number), one `witness: <key>` line per witness in stored order (the key written as `current-key:` writes a key), and `witness-threshold: <n>`. An identifier with no witnesses prints no `witness:` line and `witness-threshold: 0`. The checkpoint counter is not printed.
- **fault-bound**: both commands print `fault-bound: <n>` (the registry's maximum number of equivocators) after `witness-threshold:`; for a registry deployed without one, `fault-bound: none (the registry is not protected)`. When no checkpoint is found, the output is unchanged.
- **help-says-which**: the help of each command says what it is for, so the two are not mistaken: `status` reports an identifier as the registry holds it; `checkpoint` reports the checkpoint output to spend. The overview line of each, and its `--help`.
- **docs-follow**: the user guide pages and the `skills/ckeri` references that quote the output of either command show the new lines; checks that read that output (guide fixtures, journey scripts, readback tests) follow. Dated records (docs/architecture/*-preprod-record.md, docs/demos/registration-rehearsal.md) stay as recorded.

## Model position

Below the model: what two read commands print. No state, transition, value flow, validator or script hash changes.

## Out of scope

- A JSON form of these commands' output.
- Printing the checkpoint counter (`cdSeq`).
