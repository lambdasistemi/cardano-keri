# Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Without a registry selected, by flags or in `singular.json`, `ckeri status` and `ckeri checkpoint` refuse with `registry-not-selected` (exit 1), which names `--state-token` (or `--registry`) and `--blueprint` as the way to select one. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

Both commands read the chain through the ledger provider that Singular builds from `--koios-url`, `--network-magic`, `--koios-token-file` and `--network-time`. A provider that cannot be built is refused as `provider-not-built: …`, and the path of the token file is never shown. A service that answers a read with an error is reported as unavailable, without the service's own text.

A complete result names the current output, the keys, the sequence number of the identifier's latest event, its witnesses with their threshold, the registry's fault bound and the linked booking. `status` reports an identifier as the registry holds it; `checkpoint` reports the checkpoint output to spend. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
