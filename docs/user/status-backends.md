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

An answer is something else: it is printed, and it says the status of the identifier.

## The status of an identifier

`status` and `checkpoint` print the same lines. The status is on the line that begins `status:`; find it by that, not by its place. Which output holds the identifier's token decides it; when no output holds it, the history of the registry's state does.

```mermaid
flowchart TD
    read["read the outputs that hold the identifier's token"]
    read -->|"its checkpoint"| active["checkpoint-live"]
    read -->|"its convicted checkpoint, or the request that books its termination"| pending["checkpoint-convicted"]
    read -->|"no output"| history["replay the registry's history"]
    read -->|"refused, two outputs, or an output that is none of these"| unavailable["read-unavailable"]
    history -->|"the identifier was terminated"| terminal["key-terminal"]
    history -->|"the identifier was never registered"| never["never registered"]
    history -->|"not had whole, or it contradicts what was read"| unavailable
```

| status line | what was found | what else is printed |
|---|---|---|
| `status: checkpoint-live` | the identifier's checkpoint holds its token | the keys, sequence number, witnesses, fault bound, output and links |
| `status: checkpoint-convicted` | its convicted checkpoint, or the request that books its termination, holds its token | `holder:`, naming that output; for the convicted checkpoint also `sequence-number` |
| `status: key-terminal` | no output holds the token, and the history records the identifier as terminated | `checkpoint: none (…)` and `proof:` |
| `status: never-registered` | no output holds the token, and the history does not record the identifier | `checkpoint: none (…)` and `proof:` |
| `status: read-unavailable` | nothing is decided | `reason:` |

`checkpoint-live` says that the live checkpoint holds the identifier's token, and nothing more. It does not say the keys may be relied on: a frozen checkpoint is still `checkpoint-live`. A relying party checks that separately; `ckeri` does not print it.

The `proof:` line is `proof: N folds from TXID to TXID#INDEX, root HEX` (`1 fold` when there is one): the history that was replayed, from the transaction that created the registry to the output that holds its state now, and the root both give.

The proof takes two things from the provider on trust: that it lists every output holding the identifier's token, and that the state it shows is the present one. A provider that is behind can show an earlier state with a complete history, and answer `never-registered` for an identifier already registered. Before paying to register because of a `never-registered`, read it from a second provider too and compare the state output the two proofs name.

An identifier that has never been folded stays `never-registered` while its booking waits, and the booking is listed after the answer. A waiting booking can also stand beside a checkpoint. When the list of waiting requests could not be read, the command says so, with `pending-requests: not read (…)`.

A proof is as of the state output it names, not of the moment the answer is printed. The holders of the token and the state are read one after the other, and a public provider may serve the two reads at different tips. A fold that lands between them can show an identifier the history records as active with no output holding its token: that is `read-unavailable`. Asking again can clear a difference between two reads; a disagreement that stays is for the reader to take to another provider.

A checkpoint under a claim, or suspended, prints its lines with no `status:` line: which status such a checkpoint has is not decided yet. `--qualified-export` refuses it, with `qualified-prefix: not verified: the checkpoint is under a claim or suspended`.

## Exit statuses of a read

| exit | when |
|---|---|
| 0 | the status is `checkpoint-live`, `checkpoint-convicted`, `key-terminal` or `never-registered`, or the checkpoint is under a claim or suspended and no export is given |
| 12 | the provider did not answer, as above |
| 17 | `read-unavailable` because the provider did not give all that is needed: the history of the registry is not whole, or an output is not given, or its read is refused |
| 18 | `read-unavailable` because what was read contradicts itself: two outputs hold the token, the provider gives two different outputs at one reference, the output that holds the token is neither the checkpoint nor the termination request, a transaction of the history disagrees with its own bytes, or the history and the outputs disagree |

Exit 0 does not mean `checkpoint-live`: read the line that begins `status:`. A checkpoint under a claim, or suspended, has none.

A link that does not verify is printed with `links: not linked`; the status is not changed by it. So a checkpoint that holds another token of the registry beside the identifier's is still `checkpoint-live`, with `checkpoint-token: not linked (…)` in place of the two token lines. With `--qualified-export` only an `checkpoint-live` identifier is verified: any other status, a checkpoint under a claim or suspended, and a link that fails, is refused with `qualified-prefix: not verified: …` and a non-zero status.

## A complete result

A complete result names the current output, the keys, the sequence number of the identifier's latest event, its witnesses with their threshold, the registry's fault bound and the linked booking. `status` reports an identifier as the registry holds it; `checkpoint` reports the checkpoint output to spend. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
