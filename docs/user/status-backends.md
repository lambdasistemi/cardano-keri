# Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Without a registry selected, by flags or in `singular.json`, `ckeri status` and `ckeri checkpoint` refuse with `registry-not-selected` (exit 1), which names `--state-token` (or `--registry`) and `--blueprint` as the way to select one. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

A complete result names the current output, keys and linked booking. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
