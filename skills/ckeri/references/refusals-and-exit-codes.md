# Refusals and exit codes

Sources: the help of `singular submit` ("Output and exit status"), the help of `singular wallet sign`, `docs/user/register-on-a-local-devnet.md`, `docs/user/registry-journey.md`, and the texts the built `ckeri` printed in the demo run (`demo-452.md`). A text in `code` is printed verbatim; say what it means, never more.

## Exit codes of a write

`ckeri registry` writes run through Singular's write path and end with the exit status of the outcome class their receipt names (the help of `singular submit`).

**The class is on the screen, so the exit status is never asked for.** At a terminal every write prints, as the first line of its summary (under the progress lines, before `reason:` and `receipt:`), `registry <command> <class> (<seconds> s)`, for instance `registry deploy success (20.7 s)` or `registry fold client-refusal (5.8 s)`; the class on that line is the exit status in words, as the table gives it (read from the source of Singular's receipt, where the class names and their statuses are one table, and observed on successes and on refusals). The advisor reads that line from the pasted output and never asks the person for `echo $?`. When the output is not a terminal (piped or redirected) the whole receipt is printed as JSON instead, and its `outcome` field names the same class. Other outcomes are text too: a command line the parser refused (status 2) prints the usage and a line starting `ckeri:`, and `ckeri checkpoint`, `ckeri status` and the `singular wallet` commands print their refusal as a line starting `ckeri:` or `singular:` (status 1). The one outcome that prints nothing is the success of `singular wallet sign`: it writes one `.witness` file per transaction and says nothing, so the check is `ls` of the directory named by `--out` (the help of `singular wallet sign`; the signing step itself is in `journey-external-signing.md`).

| status | class on the summary line | meaning |
|---|---|---|
| 0 | `success` | done |
| 2 | (no summary line: the usage is printed) | a flag or a value was refused by the parser: read the usage it printed |
| 10 | `client-refusal` | the command refused by name; nothing was staged, signed or sent (the usual refusal) |
| 11 | `ledger-refusal` | the chain's ledger refused a transaction |
| 12 | `node-unavailable` | the provider could not be reached or answered with an error |
| 13 | `timeout` | |
| 14 | `stale-state` | |
| 15 | `partial` | something was sent and the run stopped: nothing is sent again by the command; follow `koios-recovery.md` |
| 16 | `concurrent-writer` | another writer |
| 17 | `proof-missing` | |
| 18 | `proof-inconsistent` | |
| 19 | `waiting-for-signatures` | the bundle was staged for an outside signer (`journey-external-signing.md`): expected, not an error |

`singular wallet sign`: 0 success, 1 bundle refused, 2 command line refused. `ckeri checkpoint` and `status` print a refusal and exit 1 when they cannot read.

## Refusals you will meet

| text (verbatim part) | command | meaning and what to do | observed |
|---|---|---|---|
| `ckeri: missing --state-token` + usage | any registry command | the flag was left out and `singular.json` has no `state-token` key; give the flag, or add the key | exit 2 |
| `cannot read the vault file PATH: it does not exist` | any write with `--vault` | wrong path; check the vault file the person noted for that role (it is on the command line) | before any transaction, exit 10 |
| `koios-network-not-pinned: network magic 42 has no pinned network time; Koios is used on preprod, network magic 1` | `ckeri checkpoint` / `status` | `--network-time DIR` was left out on the local chain | exit 1 |
| `kli-export-invalid: PATH: joint-witness: inception requires a witnessed tally and enough verified receipts` | register | the inception export has no witnessed tally or too few verified receipts: use the export with its receipts | before any transaction |
| `already registered in this registry: the active token of KEY stands at the checkpoint validator's address` | register | the identifier is registered; nothing to book | before any transaction, exit 10 |
| `deposit-below-floor: the requested deposit of N lovelace is below the registry's initial floor of M lovelace (minimum ADA … + checkpoint deposit … + freeze bond … + one premium …); nothing was staged, signed or sent` | register | `--deposit` is under the floor: omit it (the default is the floor) or give at least M | before any transaction, exit 10 |
| `KeyAlreadyRegistered "KEY"` after `registry fold refused before anything was submitted:` | fold | the identifier is registered: this request can never be folded | before submission, exit 10 |
| `no request can be folded: N request(s) …` + `skipped: TXID#INDEX UnfoldableRequest (KeyAlreadyRegistered "KEY")` | fold | requests exist and none can be folded; do not retry; a line `skipped: TXID#INDEX NotAcceptedByApplication` is another registry's request at the same script address, not the person's: leave it alone | before submission, exit 10 |
| `there is nothing to fold yet: Koios lists a new request up to about two minutes after it is booked, so retry then or name the request with --pending` | fold | the discovery found no request: retry after a short wait, or name it | before submission, exit 10 |
| a fold after the deadline | fold | refused by the application, even when everything else is as it was (`register-on-a-local-devnet.md`, "A late fold is refused") | on evaluation or ledger |
| `deadline-not-reached: the request's deadline is N ms … the request can be returned from N ms` | return | too early: wait for the instant named | before any transaction, exit 10 |
| `premium-below-output-minimum` | deploy | the premium cannot fund the output that pays it (`register-on-a-local-devnet.md`, "Limits") | before any transaction |
| `OutsideValidityIntervalUTxO … invalidHereafter … (SlotNo N)` | deploy on a chain with 100-slot epochs | the second deploy body expired before it was sent: restart the chain with 500-slot epochs and deploy a fresh registry (`registry-journey.md`) | exit 11, one body landed |
| `links: not linked` + `failed-link: NAME` | checkpoint / status | the chain of evidence stops at that link; the identifier is not verified | exit 0, but never say verified |
| `qualified-prefix: not verified: …` | checkpoint with `--qualified-export` | a link failed or the live output lacks the identifier's token | exit 1 |
| `a bundle … refused by name` (`singular wallet sign`) | wallet sign | the bundle's identities, deadlines or signers disagree with its transactions, or the vault's address is not among the signers: nothing was written | exit 1 |
| a body "the tip has expired" (`singular submit`) | submit | the bundle's window ended: rebuild (stage again) | before the first send |

## Where a refusal is observed

Say it to the person in these words: **in the command, before any transaction** (nothing was staged, signed or sent); **during the node's evaluation** (the transaction was built and the evaluation refused it, nothing was sent); **on the chain** (the ledger refused it, or it landed). The refusals in the table marked "before any transaction" are the first kind.
