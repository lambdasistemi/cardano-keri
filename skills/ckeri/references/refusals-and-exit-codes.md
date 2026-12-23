# Refusals and exit codes

Sources: the wallet page (`docs/wallet.md`, "Exit statuses"), the help of `ckeri wallet sign`, `docs/user/register-on-a-local-devnet.md`, `docs/user/registry-journey.md`, and the texts the built `ckeri` printed in the demo run (`demo-452.md`). A text in `code` is printed verbatim; say what it means, never more.

## Exit codes of a write

`ckeri registry` writes run through Singular's write path and end with the exit status of the outcome class their receipt names.

**The class is on the screen, so the exit status is never asked for.** At a terminal every write prints, as the first line of its summary (under the progress lines, before `reason:` and `receipt:`), `registry <command> <class> (<seconds> s)`, for instance `registry deploy success (20.7 s)` or `registry fold client-refusal (5.8 s)`; the class on that line is the exit status in words, as the table gives it (read from the source of Singular's receipt, where the class names and their statuses are one table, and observed on successes and on refusals). The advisor reads that line from the pasted output and never asks the person for `echo $?`. When the output is not a terminal (piped or redirected) the whole receipt is printed as JSON instead, and its `outcome` field names the same class. Other outcomes are text too: a command line the parser refused (status 2) prints the usage and a line starting `ckeri:`, and `ckeri checkpoint`, `ckeri status` and the `singular` commands print their refusal as a line starting `ckeri:` or `singular:` (status 1; the commands of `ckeri wallet` use the statuses of the wallet page). The success of `ckeri wallet sign` writes one `.witness` file per transaction, prints the path of each on standard output and its inspection of the transactions on standard error, so the check is those paths or `ls` of the directory named by `--out` (the help of `ckeri wallet sign`; the signing step itself is in `journey-external-signing.md`).

| status | class on the summary line | meaning |
|---|---|---|
| 0 | `success` | done |
| 2 | (no summary line: the usage is printed) | a flag or a value was refused by the parser: read the usage it printed |
| 10 | `client-refusal` | the command refused by name, and nothing was sent (the usual refusal); what it had built or signed by then was not sent either |
| 11 | `ledger-refusal` | the chain's ledger refused a transaction; some of the run's transactions may be on the chain already |
| 12 | `node-unavailable` | the provider could not be reached or answered with an error |
| 13 | `timeout` | a transaction was accepted and not seen on the chain in time; the command does not send it again: follow `koios-recovery.md`. With `--signing-key FILE`, also a body whose validity window closed and was not built again (see "A closed validity window" below) |
| 14 | `stale-state` | |
| 15 | `partial` | something was sent and the run stopped: nothing is sent again by the command; follow `koios-recovery.md` |
| 16 | `concurrent-writer` | another writer |
| 17 | `proof-missing` | |
| 18 | `proof-inconsistent` | |
| 19 | `waiting-for-signatures` | the bundle was staged for an outside signer (`journey-external-signing.md`): expected, not an error. With a `reason:` line that says `the journal holds bundle`, nothing new was staged: an earlier bundle still waits |

The commands of `ckeri wallet` end with the library's own statuses (the table "Exit statuses" of the wallet page): `sign` 0 on success and 25 when it is refused (no witness file written, or the witness files that standard error names written and not removed); `submit` 0 success, 10 refused before anything was sent, 11 the ledger refused, 12 the provider could not be read, 13 a transaction was accepted and not seen on the chain within `--confirm-timeout` (600 s; a failed read is tried again until it runs out), 15 the answer to the submission itself was lost, so run it again on the same bundle, 26 the receipt file was not completed; `send` 27 refused, and 13 and 15 as `submit` (on 15 check the transaction the receipt names on the chain before paying again); `bundle check` 22 refused, the rule package included; `local-overlay` 28 refused; 1 a command line that could not be read. A removed setting named by `ckeri` itself (`ckeri: NAME was removed: …`) is a refusal of ckeri before the library runs: status 2, nothing on standard output. `ckeri checkpoint` and `status` print one line and exit 12 when the provider cannot be read, and print a refusal and exit 1 when they refuse for another reason.

## Refusals you will meet

| text (verbatim part) | command | meaning and what to do | observed |
|---|---|---|---|
| `ckeri: missing --state-token` + usage | any registry command | the flag was left out and `singular.json` has no `state-token` key; give the flag, or add the key | exit 2 |
| `cannot read the vault file PATH: it does not exist` | any write with `--signing-key-vault` | wrong path; check the vault file the person noted for that role (it is on the command line) | before any transaction, exit 10 |
| `provider-not-built: …`, or a refusal naming the network time | `ckeri checkpoint` / `status` | the provider could not be built (a token file that cannot be read, a URL that is none), or the network (magic 42 on the local chain) has no pinned network time: give `--network-time DIR`; the path of the token file is never shown | exit 1 |
| `kli-export-invalid: PATH: joint-witness: inception requires a witnessed tally and enough verified receipts` | register | the inception export has no witnessed tally or too few verified receipts: use the export with its receipts | before any transaction |
| `already registered in this registry: the active token of KEY stands at the checkpoint validator's address` | register | the identifier is registered; nothing to book | before any transaction, exit 10 |
| `deposit-below-floor: the requested deposit of N lovelace is below the registry's initial floor of M lovelace (minimum ADA … + checkpoint deposit … + freeze bond … + one premium …); nothing was staged, signed or sent` | register | `--deposit` is under the floor: omit it (the default is the floor) or give at least M | before any transaction, exit 10 |
| `registry register stopped after staging N unsigned transaction(s), before its bundle was written: none was signed, sent or confirmed, and no bundle file was written` | register | whatever stopped the command after its first transaction was built is replaced by this text (https://github.com/lambdasistemi/singular/issues/894). **The cause met so far on a booking is money:** the wallet has too little ada it can spend. The outputs in which a deploy published the registry's scripts are not spent, although an explorer adds them to the balance (460.8 tADA after the demo's deploy). The booking needs the request (78,500,000 with the demo's deposit) and the fees: add funds to that address and type the command again. If the funds are there, the cause is another one: say so and stop | nothing was sent, exit 10 |
| `funds-below-requirement: the publications need at least N lovelace in outputs this command may spend (not a published script, nor a datum that is not a repayment of this application), the wallet holds M` | deploy | too little ada for the scripts the deploy publishes: fund the address (`demo-452.md`, step 1) | nothing was sent, exit 10 |
| `the transaction TXID is not on the chain and its validity upper bound N is at or before the tip slot M: rebuild the bundle` | any write | the transaction expired before it was sent. Signed in the run: type the same command again. From a bundle signed outside: stage, sign and send again | nothing was sent, exit 10 |
| `the journal holds bundle HASH, waiting for signatures: …; nothing was built or submitted` | any write | an earlier staged bundle still waits: `journey-external-signing.md`, "A bundle that waits blocks the next one" | exit 19, and no new bundle file |
| `the transaction TXID needs a witness for the key hash KEYHASH and none was given`, and without `--witnesses` also `looked in the directory of the bundle, …` | `ckeri wallet submit` | the bundle is not signed yet, or its witness files are in another folder: sign it, or name their folder with `--witnesses` (`journey-external-signing.md`) | nothing was sent, exit 10 |
| `KeyAlreadyRegistered "KEY"` after `registry fold refused before anything was submitted:` | fold | the identifier is registered: this request can never be folded | before submission, exit 10 |
| `no request can be folded: N request(s) …` + `skipped: TXID#INDEX UnfoldableRequest (KeyAlreadyRegistered "KEY")` | fold | requests exist and none can be folded; do not retry; a line `skipped: TXID#INDEX NotAcceptedByApplication` is another registry's request at the same script address, not the person's: leave it alone | before submission, exit 10 |
| `there is nothing to fold yet: Koios lists a new request up to about two minutes after it is booked, so retry then or name the request with --pending` | fold | the discovery found no request: retry after a short wait, or name it | before submission, exit 10 |
| a fold after the deadline | fold | refused by the application, even when everything else is as it was (`register-on-a-local-devnet.md`, "A late fold is refused") | on evaluation or ledger |
| `deadline-not-reached: 3 min 44 s left until the request's deadline of <UTC time>, measured from the start of the chain's tip slot (<UTC time>); the command can be run again then` | return | too early: wait the time it says (plus 30 seconds), then run the command again | before any transaction, exit 10 |
| `time-evidence-conflicts [W2]: the chain's tip slot starts at <UTC time>, the machine reads <UTC time> (<seconds> later) and the request's deadline is <UTC time>; these readings leave current return eligibility undetermined` | return | the machine's clock reads the deadline as reached and the chain's tip slot has not: only the chain decides, so wait for the next block (the line says by how much the clock is ahead) and run the command again | before any transaction, exit 10 |
| `no-return-slot-yet: the chain's tip slot starts at <UTC time>, at or after the deadline, and the provider's forecast shows no slot after it to return in` | return | the deadline is reached but the provider can name no slot to return in yet: run the command again after the next block (it says so) | before any transaction, exit 10 |
| `no-interval-yet: the provider's forecast shows no slot to book in at the machine's clock (<UTC time>)` | register | the provider can name no slot after the chain's tip to book in yet; wait for the next block. The command asks for a slot before each of its transactions (a chunk certificate for each chunk of an event over 1,024 bytes, then the premint, then the booking), so what the person sees tells the stage, and every run mints its own certificates and premint and takes up none from an earlier run: (a) `registry register refused by the command, before any transaction: no-interval-yet: …` with `nothing was submitted; nothing was spent`: nothing was sent, run again freely; (b) the same refusal line after `the chunk certificates settled: chunk N in TXID (output TXID#N); their fees are spent and the certificates stay with the registering wallet`: certificates were sent, and a second run mints them again and pays their fees again; (c) `registry register stopped, refused by the command before building the booking: no-interval-yet: …` with `the premint of the hash proof settled: TXID (its fee is spent, …); the proof output TXID#N stays with the controller` and `the booking was not built` (after the certificate line when the event was chunked): the premint was sent, and a second run pays its fee again. In (b) and (c) no registration exists (the booking was not built): there is no rerun that spends nothing, so say what was spent, and let the person decide to run again once the provider can name a slot | (a) before any transaction, exit 10; (b) and (c) after a send: the class on the summary line gives the exit, never assume 10 |
| `booking-width-below-slot-length: the registry's booking width 5 s is shorter than a slot of 6 s` | register, return | the registry's own terms (its booking width, fixed at deploy) are shorter than a slot of the chain: running again changes nothing and the registry cannot book or return on this chain | before any transaction, exit 10 |
| `premium-below-output-minimum` | deploy | the premium cannot fund the output that pays it (`register-on-a-local-devnet.md`, "Limits") | before any transaction |
| `window-too-short: a transaction built now can still reach the chain for …` | deploy | the chain's epoch ends too soon for the run: wait the time it names and run the command again; if it refuses again, restart the local chain with longer epochs (the demo shell's `devnet` has them) | nothing built or sent, exit 10 |
| `this deploy stopped: …` and `N of its 10 transactions are on the chain: …`, before the summary (exit 11, `ledger-refusal`; with another cause the status of that cause) | deploy | some of the transactions landed and the run ended. Their fees are spent and the ada in the scripts they published stays tied up (measured with 0.14.0: after 2 of 10, 1.54 ada of fees and 120 ada tied up; after 1 of 10, 0.86 and 69.1). The same command can be typed again and publishes everything anew, so the wallet needs the whole amount again; the 700 ada of the page no longer covers the second booking after it. These lines are written to a terminal only. A run from a vault whose batch ends without saying how each transaction went says `how many of its 10 transactions are on the chain is not known`: read the chain before it is run again |
| `Failed to parse yaml file` … | any command | the wallet configuration file is not YAML; write it again with `demo-settings`, adding `--force` | nothing sent |
| `ckeri: the checkpoint could not be read from the provider at HOST; this command sent nothing and can be run again` (`the attestations` for `attestation read`) | checkpoint / status / attestation read | the provider refused the connection, did not answer in time, answered something that could not be read, or no longer held the point asked. Nothing is known about the identifier: run the command again; if the line stays, stop and tell the organisers | nothing on standard output, exit 12 |
| `links: not linked` + `failed-link: NAME` | checkpoint / status | the chain of evidence stops at that link; the identifier is not verified. A provider that stops answering does not give this: it gives the line above | exit 0, but never say verified |
| `qualified-prefix: not verified: …` | checkpoint with `--qualified-export` | a link failed or the live output lacks the identifier's token | exit 1 |
| `a bundle … refused by name` (`ckeri wallet sign`) | wallet sign | the bundle's identities, deadlines or signers disagree with its transactions, or the vault's address is not among the signers: nothing was written | exit 25 |
| `the bundle's version is 2, and this codec reads only version 1` | `ckeri wallet sign`, `bundle check` or `submit` of an older release | a bundle that a registry command of `ckeri` 0.14.0 stages is version 2 (`wallet send --bundle` writes version 2 too, or version 1 when it cannot read the transactions that produced its inputs): for version 2 the signer needs `ckeri` 0.14.0 or `cwt` 0.3.0 or later; nothing was signed or sent | exit 25 from `sign`, 22 from `bundle check`, 10 from `submit` |
| `…, and the bundle declares network magic N, …; an address tells mainnet from a test network only, not one test network from another` | wallet sign, bundle check, submit | the bundle holds an address of the other kind of network than its network magic: do not sign it; ask whoever made it to stage it again on the right network | nothing was signed or sent |
| a body "the tip has expired" (`ckeri wallet submit`) | submit | the bundle's window ended: rebuild (stage again) | before the first send |

## A closed validity window (`--signing-key FILE` only)

Source: `docs/user/registry-journey.md`, "When a body's validity window closes".

With a key file, `ckeri registry deploy`, `register`, `return` and `advance`, and `ckeri attestation publish`, `mint` and `burn`, build an expired body again from the tip and send it, at most twice for one body, and only when the chain shows it is not there and all its inputs are unspent. The person sees one line on standard error per rebuild (`ckeri: <step>: the validity window of <id> closed …; rebuilt from the tip (1 of 2) as <id>, valid before slot N`) and a `rebuilds` list in the receipt. A rebuild is not an error and needs no action.

The run ends with exit 13 after the second rebuild (the third closed window), or without one when the chain does not show the body off it. A receipt of a run that rebuilt a body keeps its `rebuilds`, however the run ends. Read `shown-off-chain` in the receipt:

- `true`: that body is not on the chain: `… no block took it before its validity window closed; … run the command again`. The steps before it stay on the chain and paid for: a new `register` run mints the chunk certificates and the premint again and pays their fees again (`journey-register.md`), so tell the person what was spent before they run it.
- `false`: `the wait for transaction <id> ended without seeing it and its validity window has closed; it may be on the chain …`. Read the chain for the `transaction` of the receipt before anything is run again (`koios-recovery.md`).

With `--signing-key-vault` nothing is rebuilt. The run signs the whole set from the vault and sends it, and ends as that sending ends:

- `the transaction <id> is not on the chain and its validity upper bound <slot> is at or before the tip slot <slot>: rebuild the bundle` (exit 10): its window had passed before anything was sent, nothing was sent: run the command again.
- `<id> was accepted and not seen on the chain within 600 seconds; it is not sent again in this run; to check it, run submit on the bundle again: …` (exit 13). A failed read is tried again until the 600 s run out; when one failed, `, the last failed read of the chain: …` follows `600 seconds`.
- `the outcome of <id> is not known; it may or may not have been accepted, and nothing is sent again: …` (exit 15): the submission itself got no answer that could be understood.

The receipt of each of these names `bundle.saved`: the unsigned bundle, saved beside the journal as a record. It holds no signatures, so `ckeri wallet submit` cannot send it: do not run `submit` on it, whatever the message says. After exit 13 or 15 it may be on the chain: read the chain for that transaction before anything is run again; never say it is not there.

A staged bundle is unchanged: an expired body is staged again.

## The provider's request limit (`RateLimited`)

From Singular 3.0.0 the provider withholds the text of a service answer (it reads `<not published>`), so the request limit is no longer named in the reason, and the class of the stop depends on where the command was when the limit came:

| where the command was | what the person sees | exit |
|---|---|---|
| before it sent any transaction | `node-unavailable`, then `nothing was submitted; nothing was spent` | 12 |
| after a transaction of the run was sent (a later read is refused) | `partial`, the reason says `this command sent <transaction ids> before it stopped, and nothing is resubmitted`, and the receipt lists them under `submitted` | 15 |
| `ckeri status`, `ckeri checkpoint` and `ckeri attestation read`, the provider not answering at any of their reads | nothing on standard output and one line: `ckeri: the checkpoint could not be read from the provider at HOST; this command sent nothing and can be run again` (`the attestations` for `attestation read`) | 12 |

For `status`, `checkpoint` and `attestation read` the line says nothing about the identifier: no state is printed, not even the part read before the provider stopped answering. They sign and send nothing, so running one again once the provider answers costs nothing; a used-up daily request limit gives the same line every time, and then step 3 below applies. A token file that cannot be read or an address that is none is still `provider-not-built: …` (exit 1).

The advice is the same in every row, and an exit 15 is the row where it matters most: something was sent, so the recovery is the one for a partial run (read the chain for the listed transactions), never the same command again. The three forms below were observed before that change.

Source: a preprod run of 8 December, where from the evening on the reads of the public Koios stopped this way (its answers were HTTP 429 with the text `Exceeded Tier Limit`, a used-up daily allowance), and the code of `deployment-koios` that raises it.

**What the person sees.** The chain service refused the command's reads because of its request limit (the command asked five times before it gave up: `failureAttempts = 5`). Three forms of the same stop:

1. **On the tag, today, for the reads a command makes through the checkpoint derivation** (observed on `registry fold` without `--pending` and on `registry return`): no summary line, no class, no receipt and no sentence about what was submitted, only

   ```
   ckeri: Uncaught exception ghc-internal:GHC.Internal.IO.Exception.IOException:
   user error (the provider could not be read: BackendReadFailure "ClientFailure {failureCall = CallAssetInfo, failureAttempts = 5, failureReason = RateLimited Nothing}")
   HasCallStack backtrace:
     ioError, called at deployment-koios/Cardano/KERI/Deployment/RegistryDerivation.hs:221:37 in …
   ```

   This output does **not** say whether anything was submitted, and prints no `receipt:` line: read it as "unknown", never as "nothing was sent".
2. **On the tag, for a read that comes earlier** (observed on `registry fold` without `--pending`, once): the summary exists, with the class `client-refusal` (exit 10), `reason: ckeri: registry fold stopped, the provider could not be read: BackendReadFailure "ClientFailure {failureCall = CallCliProtocolParams, failureAttempts = 5, failureReason = RateLimited Nothing}"`, then `nothing was submitted; nothing was spent` and a `receipt:` line. This one states that nothing was sent, and the receipt is the proof.
3. **If a later build ends this failure as an outcome of its own** it reads `registry <command> node-unavailable (… s)`, exit 12, with the same `BackendReadFailure` reason. When that line appears, name it first: it is the form the program is meant to print, and its class (`node-unavailable`: the provider could not be reached or answered with an error) is the meaning. What is described in 1 is what the tag prints today.

**What it is not.** Not a refusal of the person's command, not a wrong flag, not a lack of funds, and nothing in the person's files is wrong. The provider is the one that stopped.

**The rule: never a blind retry.** Do not give the same command again, and do not give a wait-and-retry of your own (a wait-and-retry is nobody's documented fix: a daily allowance does not come back in minutes, and every retry spends more of it).

1. **Find out whether anything was submitted before anything is run again.**
   - A **write that prints a summary** (form 2 and 3): its `receipt:` file says what it did; read the outcome line and the `reason:` and trust the sentence `nothing was submitted; nothing was spent` where it is there.
   - A **command with no summary** (form 1, observed on `registry fold` and `registry return`): there is no receipt of this run. For a failure of a submission the rule of `koios-recovery.md` applies and nothing is built, staged or signed anew. For the booking, fold and return steps of the demo the answer is on the chain: the **checkpoint read** (`ckeri checkpoint --aid <AID>`, step 11) for a booking or a fold, and the **fold's own listing** (`ckeri registry fold --signing-key-vault folder.vault`, step 7) for a request still waiting; for a return, the refund appears in the returner's and the refund address's balances (the explorer page of step 1). Each of these reads needs the provider too: while it answers `RateLimited` the question is not answered.
2. **Run the same command again only when the check shows that nothing was sent, and only once the provider answers again.** The test that the provider answers is one read that signs nothing (`ckeri checkpoint --aid <AID>`): it prints its report, or the provider's refusal again.
3. **If the provider stays refused, stop** and tell the organisers: say which step stopped, paste the output as it is, and say that nothing further was run. The record of that step is "not observed". Do not try another provider or another address, and do not change anything else.

## Where a refusal is observed

Say it to the person in these words: **in the command, before any transaction** (nothing was staged, signed or sent); **during the node's evaluation** (the transaction was built and the evaluation refused it, nothing was sent); **on the chain** (the ledger refused it, or it landed). The refusals in the table marked "before any transaction" are the first kind.
