# Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Omitting all of them selects the older deployment path. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

A complete result names the current output, keys and linked booking. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
