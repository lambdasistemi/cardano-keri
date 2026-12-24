# Sign outside the run: stage a bundle, then Singular signs and sends it

Sources: the usage a registry command prints when it is refused for a missing setting ("a write needs --koios-url, --network-magic and a signer: --signing-key-vault FILE (recommended), or --wallet-address ADDR with --bundle FILE, or --signing-key FILE"); the demo run (`demo-452.md`). **Signing and sending belong to Singular and are written up in its own skill, `skills/singular` in lambdasistemi/singular (`references/sign-and-submit.md`): load that skill for them; this page does not repeat it.**

Use this route when the person wants to see what is signed before signing, or signs on another machine.

## The ckeri half: stage (writes a bundle, signs nothing, sends nothing)

The same command as the journey, with the signer `--wallet-address ADDR --bundle FILE` in place of `--signing-key-vault`. Example for a registration:

```sh
ckeri registry register --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --wallet-address <CONTROLLER_ADDRESS> --bundle <BUNDLE_FILE> --kli-export <INCEPTION_EXPORT>
```

`BUNDLE_FILE` must not exist yet. It prints a JSON receipt with `outcome` `waiting-for-signatures` and **exits 19**: expected here, not a failure. `bundle.written` names the bundle, `bundle.signers` the address that must sign, and `expected` holds what the transactions will produce once sent (for a booking: `booking-output`, `deadline-ms`).

**What the signer needs.** A bundle that a registry command stages is version 2: it carries the transactions that made what its bodies spend. Signing it takes `ckeri` 0.14.0 or later, or `cwt` 0.3.0 or later. An older one refuses it before anything is signed: `the bundle's version is 2, and this codec reads only version 1`. Say so before the bundle is sent to another machine.

## Read the bundle before it is signed

The bundle is an asset: read it yourself and tell the person, for each body, its step name, its identity, its **deadline** and the signer address; compare the signer with the person's address (`signing-checklist.md`). A body whose deadline has passed is refused later as expired: stage again. How long a booking's bodies stay valid is the registry's booking width (`journey-deploy.md`); the receipt's `actual-width-ms` is the booking's own interval, and each body's deadline in the bundle is what decides whether it is still valid.

## Then

The person checks the bundle, signs it with their own vault, and sends it. The three lines, typed in the folder that holds the bundle; `<SIGNER_VAULT>` is the path of the vault of the address the bundle names. `submit` takes the chain from the wallet configuration file (`config.md`); where that file does not exist, for instance on another machine, add `--koios-url` and `--network-magic` to its line, and `--network-time` on the local chain:

```sh
ckeri wallet bundle check <BUNDLE_FILE>
ckeri wallet sign <BUNDLE_FILE> --signing-key-vault <SIGNER_VAULT>
ckeri wallet submit <BUNDLE_FILE> --witnesses .
```

- `check` opens no key and needs no network. Observed: `ok: transactions=2 signers=1 networkMagic=42`, and `no rules applied` when no rule set package is named (by `--rules`, `CWT_RULES` or `rules` in the wallet configuration file).
- `sign` first names the network and the bundle's signers, then shows each transaction: what each owner pays or receives in total, when it can be included (its deadline), its fee, outputs and inputs, amounts in ada (for a booking more than a screen, so scroll back). The total is what the transaction costs if its scripts succeed: the collateral is not in it and has its own lines, and when a bundle of version 1 shows no total the cost is unknown, not zero. It then asks for the passphrase, and writes one file per transaction, `<TRANSACTION>.witness`, **beside the bundle**.
- `submit` looks for the witness files beside the bundle; **`--witnesses` names another folder**, or one file, and `.` is the folder the command is typed in. When a witness is missing nothing is sent (observed, exit 10): `the transaction 9dd04bc8… needs a witness for the key hash 7ba98987… and none was given; looked in the directory of the bundle, …`. On success, observed at a terminal: `outcome: success`, then one line for each transaction, `transaction c4725a1e…: confirmed (sent) at slot 11735, confirmations 9`. When the output is not a terminal, or with `--json`, it is one line of JSON with `"outcome":"success"` and each transaction as `"how":"sent"`. A transaction the chain already held is `found` in place of `sent`.

Keep each bundle in a folder of its own, so that nobody signs or sends the wrong one. A witness of another bundle in the folder does no harm: `submit` names it (`witness file set aside: … verifies against no transaction of the bundle`) and goes on. After the send, the receipt's `identity` of the booking equals `expected.booking-transaction`. More on both commands: `skills/singular`. A provider failure on the send: `koios-recovery.md`.

## A bundle that waits blocks the next one

While a staged bundle is waiting for signatures, the same wallet stages nothing else for that registry. The command ends as a staging does, `waiting-for-signatures` and exit 19, but with a `reason:` line, and **the file named by `--bundle` is not written** (observed):

```text
registry register waiting-for-signatures (4.7 s)
reason: the journal holds bundle 5f772eaa…, waiting for signatures: sign it and send it with singular wallet submit, or let a member's deadline pass; nothing was built or submitted
```

`singular wallet submit` in that text is `ckeri wallet submit` here. **To see the bundle that waits,** open the file of the `receipt:` line: its `pendingBundle` names the `hash`, the file where a copy of the bundle is kept (`saved`) and, under `awaited`, each transaction with its `step` and its `deadline`. **It expires at the first of those deadlines**, which are slots. On preprod a slot is a second, and the deadline as a clock time is `date -u -d @$((DEADLINE + 1655683200))`, typed outside the demo shell; a booking's transactions live no longer than the registry's booking width, and an advance staged on preprod had an hour. Then either sign and send it (the saved copy is the same bundle) or wait until the deadline has passed and stage again. There is no command that drops it sooner.

