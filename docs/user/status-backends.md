# Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Without a registry selected, by flags or in `singular.json`, `ckeri status` and `ckeri checkpoint` refuse with `registry-not-selected` (exit 1), which names `--state-token` (or `--registry`) and `--blueprint` as the way to select one. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

Both commands read the chain through the ledger provider that Singular builds from `--koios-url`, `--network-magic`, `--koios-token-file` and `--network-time`. The address is an `http` or `https` one with no `@` after its host: anything else is refused as `--koios-url is not an http or https address`, with status 2, before anything is read, and is not repeated. A refusal of the command line itself, as when `--koios-url` is given twice, can repeat what was typed. A provider that cannot be built is refused as `provider-not-built: …`, and the path of the token file is never shown. The `source:` line of an answer shows the address's scheme, host, port and path, never a user, a password, a query or a fragment, and the messages of the registry commands about their provider show no more. `ckeri wallet submit` and `ckeri wallet send` can still repeat an address they cannot read, so keep secrets out of the address and give a token with `--koios-token-file`.

## When the provider cannot be read

A refused or dropped connection, no answer in time, an answer that cannot be read, an exhausted request limit or a point the provider no longer holds ends `status`, `checkpoint` and `attestation read` with status 12. Nothing is printed on standard output, also when some reads had already been answered, and standard error holds one line:

```
ckeri: the checkpoint could not be read from the provider at HOST; this command sent nothing and can be run again
```

`attestation read` says `the attestations` instead of `the checkpoint`. Of the provider's address the line shows the host only. It says nothing about the identifier: run the command again.

An answer is something else. Without `--qualified-export`, an identifier with no checkpoint is printed as `checkpoint: none (…)` with status 0, and a link that does not verify is printed with `links: not linked`. With `--qualified-export` both are refused with a non-zero status.

A complete result names the current output, the keys, the sequence number of the identifier's latest event, its witnesses with their threshold, the registry's fault bound and the linked booking. `status` reports an identifier as the registry holds it; `checkpoint` reports the checkpoint output to spend. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
