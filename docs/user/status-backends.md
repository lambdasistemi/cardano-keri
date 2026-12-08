# Query identity status through three backends

## Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Omitting all of them selects the older deployment path. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

A complete result names the current output, keys and linked booking. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.


!!! note "What ships, and the accepted design"
    Unless a paragraph below is marked as preprod or `main` today, it
    describes the accepted design (D-036 to D-040). In that design an
    identity is **active** until it is convicted: there is no owner exit, no
    parking and no revival. A duplicity proof enters pending custody; its
    associated Registry fold makes it **convicted** (terminal); there is no
    withdraw; a `deposit` rotation is the
    unfreeze; and the **poison**, the owner's own lock on the checkpoint,
    lasts one epoch and is cleared by rotation. Play the
    [checkpoint simulation](../simulator/index.html).
    What ships today is the V1 checkpoint with role addresses.


The production `ckeri status` command can read one AID from a local follower
store, a `ckeri-query` endpoint, or Koios. Backend selection has shipped since
release 0.3.0; a binary older than that predates this interface.

No hosted service of the earlier design is available. The endpoint backend
reads a `ckeri-query` that the reader runs themselves; see
[Configuration](query-endpoint.md#configuration).

## Retained query commands

Production `ckeri` keeps `status`, `list`, `checkpoint`, and `payer`. The following examples select a backend for a V1 read.

```console
ckeri status --aid E... --backend local --store /path/to/follower-store
ckeri status --aid E... --endpoint http://localhost:8080
ckeri status --aid E... --backend koios
```

- `status --aid AID` combines the checkpoint and witness-watchability view.
- `list` lists every live checkpoint visible to the selected backend; it does
  not take an AID.
- `checkpoint --aid AID` returns the selected AID's checkpoint without the
  watchability view.
- `payer --address ADDRESS` lists current UTxOs for one Bech32 payer address.

For example:

```console
ckeri list --backend local --store /path/to/follower-store \
  --manifest /absolute/path/to/m1-manifest.json \
  --board-manifest /absolute/path/to/board-manifest.json
ckeri checkpoint --aid E... --endpoint http://localhost:8080
ckeri payer --address addr_test1... --backend koios \
  --manifest /absolute/path/to/m1-manifest.json \
  --board-manifest /absolute/path/to/board-manifest.json
```

Local and Koios reads also need the checkpoint and board manifests. An
installed setup can provide them as `CKERI_MANIFEST` and
`CKERI_BOARD_MANIFEST`, in YAML as `manifest` and `board-manifest`, or with
both explicit absolute settings:

```console
--manifest /absolute/path/to/m1-manifest.json \
--board-manifest /absolute/path/to/board-manifest.json
```

The endpoint shorthand needs neither manifest and selects `endpoint` when no
explicit backend is present. Otherwise the default backend is `koios`.
Configuration precedence is command-line flags, then environment variables
(`CKERI_*`; `KOIOS_TOKEN` for the Koios token), then YAML, then defaults. That is the whole order for the settings
of the read commands themselves: `--aid`, `--backend`, `--endpoint`, `--store`,
`--manifest`, `--board-manifest`, `--koios-token`, `--qualified-export` and
`--config-file`. None of them can come from `singular.json` (a key for one is
refused with "cannot come from a file"), and a `SINGULAR_*` variable does not
override the `CKERI_*` variable of the same setting. Only the settings
`status` and `checkpoint` share with the `ckeri registry` commands (the Koios
address `--koios-url`, and the registry settings such as `--state-token` and
`--blueprint`) are read from a
`SINGULAR_*` variable or a key of `singular.json` first, ahead of the `CKERI_*`
variable and the YAML file; see the settings file reference of the ckeri skill.
`list` and `payer` use the order flags, `CKERI_*` variables, YAML, defaults for
every setting. A setting
for another backend is rejected; it is never silently ignored.

Backend availability is explicit:

| Capability | Local store | Endpoint | Koios |
| --- | --- | --- | --- |
| `status` | supported | supported | supported |
| `list` | supported | unsupported: the #176 endpoint has no listing route | supported |
| `checkpoint` | supported | supported through the strict #176 checkpoint route | supported |
| `payer` | supported | unsupported: the #176 endpoint has no payer-UTxO route | supported |

An unsupported endpoint operation exits non-zero with a named `unsupported:`
error. It does not retry through local or Koios. Use `--backend local` with a
store for all four offline queries, or `--backend koios` for all four remote
queries. Use the endpoint shorthand only for `status` and `checkpoint`.

## Source, freshness, and errors

All successful backends render the same one-line result beginning with
`source`, `as_of_slot`, `tip_lag_slots`, and `aid`.

- Local reads obtain the checkpoint and `as_of_slot` store watermark inside
  one RocksDB transaction. If no independently observed tip accompanies the
  store, `tip_lag_slots` is honestly `unknown`; it is not borrowed from a
  network backend. The operator remains responsible for the follower store's
  recency.
- Endpoint reads name the exact endpoint URL. The slot and lag come from the
  validated endpoint response for that AID.
- Koios reads derive `as_of_slot` from the transaction that created the
  supporting live checkpoint output, then compare it with a freshly observed
  Koios tip. Request time and the tip itself are not used as the data slot.

An unavailable source, malformed response, mismatched AID, missing
provenance, incoherent result, or unsupported operation fails closed. The
selected backend never falls back to either of the other two, so an error
cannot be presented as another tier's answer.

## Recorded acceptance journey

The same AID,
`EBLf6spqM8kXCvklb99ObwQUuDzNDOMEne_GFypp52vi`, was queried exactly once
through each backend with the package candidate built from accepted source
commit `0a8ed57`. All three returned success:

| Backend | Source | `as_of_slot` | `tip_lag_slots` |
| --- | --- | ---: | ---: |
| Local | `local` | 129885696 | `unknown` |
| Endpoint | `https://ckeri.dev.plutimus.com` | 130014782 | 0 |
| Koios | `https://preprod.koios.rest/api/v1` | 129619971 | 394811 |

The hosted service that the endpoint run used is no longer available.

The concise, CI-validated provenance record is
`deploy/preprod/m1-backend-status-acceptance.txt`. It records UTC time,
operator, host, `/tmp` working directory, exact
binary and SHA-256, exact commands, source-store/copy hashes, raw filenames,
raw hashes, exit status, and result.

## What fork retirement kept and dropped

The temporary `ckeri-follower` executable is retired, but its useful query
capabilities are not: production `ckeri` keeps `status`, `list`, `checkpoint`,
and `payer`. The migration drops interactive `help` and `quit`, together with
the old prompt, completion/history, progress framing, and ad-hoc shell rendering.

The transactional store and query engine remain behind typed backend adapters.
The retained operations are reachable through the packaged production
executable, with explicit selection, uniform output, and closed errors instead
of an epic-only interactive fork.
