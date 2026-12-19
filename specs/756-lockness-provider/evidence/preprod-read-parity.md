# Preprod read parity: `ckeri status` and `ckeri checkpoint`, before and after the switch to Singular's ledger provider

Reads only, against the public preprod Koios (`https://preprod.koios.rest/api/v1`, network magic 1), with no token file, no key and no
write. The registry and the identifier are the ones of the preprod attestation record
(`docs/architecture/attestation-preprod-record.md`, run of 14 December 2026).

| | |
|---|---|
| state token | `f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a.ebec1270f96a9fc7295c6c57f6f44456c7db1427f0f677b7fb84ac4b0a201a53` |
| identifier | `EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ` |
| base program | `ckeri 0.9.0` built from `52dbd45f` |
| candidate program | `ckeri 0.9.0` built from `d9f75b4d` (Singular 3.1.0) |
| blueprint | built from the base revision's sources (`.#plutus-blueprint`, store path `plbcszkx…-keri-plutus-blueprint-silent-merged`) |

Command, run once for each program and for each of `status` and `checkpoint`:

```
ckeri <status|checkpoint> --aid EH-hcFEj5MszDti6VyERbYrgGd5HO4D9c2u2u9yh0wqJ --koios-url https://preprod.koios.rest/api/v1 \
  --network-magic 1 --blueprint <blueprint> --state-token <state token>
```

All four runs exit 0, and base and candidate print identical text: identifier, current key, checkpoint output and token, fold transaction
(`e5e998fc…`, slot 141563226), advance transaction (`7798182a…`), pending output and booking transaction (`8ac52b0c…`), inception digest, and
`links: complete`. Receipt: `parity-3.1.0-d9f75b4d.txt`.

## What this shows

Singular 3.1.0 reads a transaction by its id, so the booking transaction of a checkpoint is read by the id the fold holds. The earlier
difference, a refused link while Singular 3.0.0 could not read a burned token's history, is gone. A booking transaction the provider's
archive does not hold is a refusal that names the transaction; the readback spec covers it.

## After the merge of main (suspension work)

Main's checkpoint-suspension work changed how the application is derived (a claim policy is part of it). Against this registry, deployed
before that change, main's own program (`281160f1`) and the merged candidate both refuse with the same message under the older and the
current blueprint: `registry-refused: the locator records another application than the one the blueprint derives for this registry`. Both
exit 1 with identical output (`parity-merged-708b3fa7.txt`, `parity-merged-oldblueprint-708b3fa7.txt` in the runtime evidence). The merged head cannot read this
registry for the reason main cannot; the provider switch changes nothing about it. A registry deployed under the current application is read
by the end-to-end journeys, not by preprod.
