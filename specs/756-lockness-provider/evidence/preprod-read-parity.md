# Preprod read parity: `ckeri status` and `ckeri checkpoint`, before and after the switch to Singular's ledger provider

Reads only, against the public preprod Koios (`https://preprod.koios.rest/api/v1`, network magic 1), with no token file, no key and no
write. The registry and the identifier are the ones of the preprod attestation record
(`docs/architecture/attestation-preprod-record.md`, run of 14 December 2026).

| | |
|---|---|
| state token | `f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a.ebec1270f96a9fc7295c6c57f6f44456c7db1427f0f677b7fb84ac4b0a201a53` |
| identifier | `EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ` |
| blueprint | built from this repository's sources (`.#plutus-blueprint`) |
| base program | `ckeri 0.9.0` built from `52dbd45f` |
| candidate program | `ckeri 0.9.0` built from `d1dcc12e` |

Command, run once for each program and for each of `status` and `checkpoint`:

```
ckeri <status|checkpoint> --aid EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ --koios-url https://preprod.koios.rest/api/v1 \
  --network-magic 1 --blueprint plutus.json --state-token <state token>
```

All four runs exit 0. `status` and `checkpoint` print the same text for the same program.

| line | base | candidate |
|---|---|---|
| identifier, current key, checkpoint output, checkpoint token policy and name | the same | the same, byte for byte |
| fold transaction, chain point, advance transaction | `e5e998fc…`, slot 141563226, `7798182a…` | not printed: the chain of links is not established |
| pending output, booking transaction | `8ac52b0c…#0`, `8ac52b0c…` | not established |
| links | `complete` | `not linked`, failed link `booking-transaction`, reason `the provider refused the read of the booking-transaction: HistoryWalkRefused "no live output holds the token"` |
| inception digest | `EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ` | `not established` |

## What this shows

- The registry, the checkpoint output and its token, and the current key are read through the provider exactly as before.
- The link back to the booking transaction is not read. The booking transaction is found through the approval token that its fold burned,
  and Singular's provider (v3.0.0) walks the history of a token only from the one output that still holds it; a burned token has no such
  output. This is the gap that Singular's read of a transaction by its id closes (planned for Singular 3.1.0). The candidate refuses and says
  which link and why; it does not fall back to another source.
- This difference is therefore a consequence of a missing read in the provider, not of a change in what ckeri asks. When Singular 3.1.0
  is pinned, this record is run again.

Raw outputs: `parity-base-checkpoint.txt`, `parity-candidate-checkpoint.txt`, `parity-base-status.txt`, `parity-candidate-status.txt`
(next to this file).
