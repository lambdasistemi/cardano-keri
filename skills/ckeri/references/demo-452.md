# The 9 December demo (issue 452), from an empty home, step by step

The journey of someone who starts with nothing: an empty folder, an empty `HOME`, no wallet, no identifier, no registry. They create three wallets, fund them from the faucet, deploy a registry of their own, create a KERI identifier witnessed by the project's three preprod witnesses, book it, fold it, and read its checkpoint back; then they see what happens to a duplicate request and to a booking with too small a deposit. Everything is typed in the demo shell, one command per step, each command short enough to read aloud.

**Long values are pasted, never dictated or typed from a spoken line.** The entry line of the shell, every address and URL, every identifier, transaction reference and state token is a long string that cannot be read aloud and typed back without a mistake. As the advisor, send each such value in a code block of its own, one value to a block, and tell the person to paste it; a command that holds one is sent as the one line that holds it.

How to read this page. **The outcome of a command is read from its output, never from the exit status**: every `ckeri registry` command of this page (steps 2 and 4 to 10), a success or a refusal alike, ends its summary with the line `registry <command> <class> (<seconds> s)`, and the class on it (`success`, `client-refusal`, …) is what the "exit N" of this page says in words (`refusals-and-exit-codes.md`); a read (`ckeri checkpoint`) prints its report or a line starting `ckeri:`. The advisor reads that line and never asks the person for `echo $?`. Each step gives: the one command to give (angle-bracket words in capitals are replaced by **literal values** the person produced earlier; never give a command with an angle bracket left in), what it does and **whether it signs or spends**, the **expected output** so you can tell a good paste from a bad one, the **common copy mistakes**, and what to keep. A passphrase or a passcode is never in a command: the tool asks for it at a hidden prompt, in the person's own terminal.

**What was observed, and where.** The `ckeri` and `singular` outputs below come from one run on the **local test chain** (network magic 42, epochs of 500 slots, the local chain's `registry deploy` terms, process time 240000 and booking width 5000), with the executables of the demo shell and an empty home, and the bookings made with the demo's `--deposit 77000000` (step 4); their values (addresses, transaction ids, the identifier) differ in every run, their shape does not. The `kli` outputs come from the recorded run of 28 July 2026 on the preprod witnesses (`docs/user/preprod-witness-pool.md`) and from a local run with no witnesses; **anything not observed is marked "not observed"**. Nothing on preprod has been run from this page: the rehearsal does that.

**If a command stops on the provider's request limit** (from Singular 3.0.0 the reason no longer names the limit: the summary is `node-unavailable`, exit 12, when nothing had been sent yet, and `partial`, exit 15, listing the transactions sent, when a later read was refused; `status` and `checkpoint` end with exit 1. Earlier builds printed `BackendReadFailure … RateLimited`, as an `ckeri: Uncaught exception …` or as a `registry <command> client-refusal` summary: `references/refusals-and-exit-codes.md`, the section on the provider's request limit), the chain service refused the reads; it is not the person's mistake and the page has no wait-and-retry for it. **Never run the same command again at once.** First find out whether anything was submitted: a summary that says `nothing was submitted; nothing was spent` says so, and an uncaught exception says nothing, so the answer is read from the chain (the checkpoint read of step 11, the fold's own listing of step 7) and from `koios-recovery.md` for a submission, and those reads need the provider too. Run the command again only when that shows nothing was sent and one read that signs nothing (`ckeri checkpoint --aid <AID>`) answers again; if the provider stays refused, stop, tell the organisers which step stopped with the output pasted as it is, and record the step as not observed.

**Amounts.** Measured on the local chain; the preprod fees of 5 December were lower (premint 2,128,669, booking 1,281,970, fold 709,543, return 449,622 lovelace). Quote them with their bounds; never any other figure.

**Deadlines.** Every wait of this page comes from the registry's own terms, not from one fixed number. The **process time** is read once, here: for a registry deployed in step 2 it is the `--process-time` the person typed (360000 milliseconds, six minutes, with this page's preprod terms, which allow about three minutes to type the fold after the booking; the local chain, whose blocks come every 0.1 second, takes 240000 and a booking width of 5000, and its deadline was observed about four minutes after a booking landed); for a given registry it is the process time of its terms (the same preprod terms: six minutes). `deadline-ms` of a receipt is milliseconds since 1 January 1970 UTC: to read it as a clock time, divide by 1000 and, in the person's own terminal outside the demo shell (the shell holds no `date`), type `date -u -d @<DEADLINE_MS_DIVIDED_BY_1000>`; the demo itself needs no clock time: step 8 prints the time left and step 9 waits it out with `sleep`. Each wait below says "until the deadline printed by" the step that printed it, with the expected size for the demo terms. Say that the clock keeps going while the person reads, and that a deadline passed means the fold or the return of that request is no longer what the step says. **Before each command that spends (steps 2, 5, 6, 7 and 9), say once in one sentence:** "If your booking is folded, your 77 test ADA stays in the checkpoint, and the guides describe no way for you to take it back."

Roles: **controller** (deploys the registry, books, owns the identifier), **folder** (another party with their own wallet, folds), **returner** (any wallet, returns an expired request). In the demo the person holds all three and signs for each with its own vault.

## What the person types, at a glance

| step | command | signs or spends |
|---|---|---|
| 0 | the entry of the shell, then `kli version` and `demo-settings` (it writes the wallet configuration file and `singular.json`) | no |
| 1 | `ckeri wallet create --out controller.vault --network-magic 1`, then the same for `folder.vault` and `returner.vault`; fund each from the faucet | no (the faucet pays) |
| 2 | `ckeri registry deploy --signing-key-vault controller.vault` and six terms (skipped by a person given a registry) | yes, controller |
| 3 | `kli init --name alice`, `kli incept --name alice --alias alice`, `kli status --name alice --alias alice`, `kli export --name alice --alias alice --files` | the identifier's own witnessed inception, no chain cost |
| 4 | `ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit 77000000` | yes, controller |
| 5 | the same command again | yes, controller |
| 6 | `ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_1>` | yes, folder |
| 7 | `ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_2>`, then `ckeri registry fold --signing-key-vault folder.vault` | no |
| 8 | `ckeri registry return --signing-key-vault returner.vault --request <REQUEST_2>` before the deadline | no |
| 9 | `sleep <SECONDS>`, then the return command of step 8 again | yes, returner |
| 10 | the step 4 command again, then with a `--deposit` one lovelace under the floor (61999999 for the registry of step 2, 58999999 for a given one) | no |
| 11 | `ckeri checkpoint --aid <AID>` | no |

## Step 0. The demo shell, the folder and the settings file (nothing signed)

**Ask first, in one question, before anything else: "Does your shell stay open between the commands I give you, or does each command run on its own?"** Every step below is typed by the person in an open terminal, because the prompts for a passphrase need their keyboard; with a tool that runs one command per call, each command is given in the per-command form: `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri?dir=offchain#demo' --command bash -c 'cd ckeri-demo && <COMMAND>'`, and the person runs it in their own terminal. Each call starts in the folder the person runs it from, not in `ckeri-demo`, so the form itself names the folder once, with the `cd` inside the quotes: it belongs to the tool's wrapper and the person does not type it at an open shell. The folder must exist first: the `mkdir ckeri-demo` below is run once, outside the shell, in the folder the person will run the calls from, and the vaults, `singular.json` and the identifier's export are all in `ckeri-demo`.

First an empty folder, **outside** the demo shell (the shell holds no `mkdir`). Which lines apply depends on the way of working the first question found out: **a shell that stays open** runs both blocks below, so the shell is entered from inside `ckeri-demo`; **one command per call** runs the first block only, once, in the folder where every call will run, and never the second: each call's form enters `ckeri-demo` itself, so a second `cd` would look for `ckeri-demo/ckeri-demo`.

```sh outside
mkdir ckeri-demo
```

and, for a shell that stays open only:

```sh outside
cd ckeri-demo
pwd
```

Expected: one path, and it ends in `ckeri-demo`. If it does not, the `cd` did not happen where it was meant to: go back to the folder where `mkdir ckeri-demo` was typed and type `cd ckeri-demo` there (if `cd` answers that there is no such folder, the `mkdir` was typed somewhere else: type it here first), then `pwd` again. Do not go on to the entry until the path ends in `ckeri-demo`.

Every command of this page is typed at a terminal, with its input as it comes from the keyboard: not redirected from a file, not piped, not run by a script (kli and ckeri ask for a passphrase or passcode at the terminal, and `kli` itself would read an ordinary input line where there is no terminal).

Entry (pasted as written; it clears the person's environment, keeps `HOME` and `TERM`, does not read the person's `~/.bashrc`, and prints nothing; the first time it unpacks and builds for several minutes):

```sh outside
nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri?dir=offchain#demo' --command bash --noprofile --norc
```

A registry created before design E (the 9 December demo's) is read with the tag's own shell, `nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/demo-2026-12-09?dir=offchain#demo'`; the current entry does not read it.

Then, inside it, the check:

```sh
kli version
command -v ckeri
command -v singular
command -v devnet
```

These are four separate commands: the person types them one per line, each on its own, and they are never joined with `;` or `&&`. Expected: `Library version: 1.3.5` for the first, and a path each for the other three. A `command not found` means the person is not in the demo shell, or the revision of the shell is older than this page. If `ckeri` or `singular` answers `command not found` inside the shell, ask the person to paste the output of `echo $PATH`, to leave the shell and enter it again; do not change anything else.

Say in one plain sentence each, before the first ckeri command: **Koios** is the service the commands read the chain through (a "Koios-compatible provider"; the address below needs no token: a token file is optional and only some hosted services want one, so do not ask for one); and **`ckeri: not for mainnet`** is a line the five commands that act on a registry (`registry deploy`, `register`, `fold`, `return`, `advance`) print on standard error, also when they succeed (`ckeri --version`, `--help` and the reading commands `checkpoint`, `status`, `list`, `payer`, `board`, `manifest` do not print it, so do not look for it there), to say that the software is for test networks only and refuses a real (mainnet) network; it is not a warning about the command, and nothing is wrong.

The chain is typed once, in the wallet configuration file, and the registry once, in `singular.json` (`references/config.md`); one command of the demo shell writes both, the first under `~/.config/cwt/` and the second in the folder the person is in (`ckeri-demo`), with preprod's Koios address and network magic 1 built in:

```sh
demo-settings
```

It prints what it wrote (the same text as the examples of `references/config.md`) and leaves an existing file as it is unless it is told with `--force`. A person given a registry writes the file with its state token at once, the token pasted from what the organisers sent (a long value: pasted, never typed from dictation):

```sh
demo-settings --state-token <STATE_TOKEN>
```

**The organisers' written go.** Signing on preprod needs it: the message in which the organisers say, in writing, that this person may sign and spend on preprod. The person gets it from the organisers **before starting**, and has it to hand (quoted back to you in the conversation) before the first command that signs: step 2, or step 4 for a person given a registry. Without it, stop there; nothing before that step signs or spends.

Nothing is signed or spent in this step. Not observed: the preprod entry from the reference the organisers give (it must point at a revision that holds the package `demo`).

## Step 1. Three wallets, and the faucet (nothing signed)

A wallet is a vault: a file holding a key, locked by a passphrase the person chooses. For each role (the same passphrase may be used for all three in a demo; it is typed at a hidden prompt, never in a command):

```sh
ckeri wallet create --out controller.vault --network-magic 1
ckeri wallet create --out folder.vault --network-magic 1
ckeri wallet create --out returner.vault --network-magic 1
```

Each asks `New vault passphrase:` and `Confirm vault passphrase:` (the echo is off: nothing appears while typing) and prints one line, the address of the new wallet. Expected shape (observed, local chain; a preprod address also starts `addr_test1`):

```text
New vault passphrase:
Confirm vault passphrase:
addr_test1vqe0wce07yt5q3edyp68vnhlx66wmdn7d76ty65czxgn5uqgp0v7r
```

The address is the one value of this step to keep, per wallet (the vault file's own name says whose it is). To see an address again later: `ckeri wallet address --signing-key-vault controller.vault --network-magic 1`. The flag is on the line because the wallet commands do not read the network magic from the settings file yet: without it they refuse `singular: missing --network-magic` (`references/config.md`). A vault file that exists already is refused before the passphrase is asked.

**Fund each address from the faucet, by hand.** Not observed (the rehearsal does it): the Cardano test networks faucet, `https://docs.cardano.org/cardano-testnets/tools/faucet/`, with the network **Preprod** selected and the address pasted; it sends test ADA (tADA) to the address, once per request, and its page states its own limit. **Amounts, measured on the local chain** (what each wallet lost over the whole journey; the table is the run's own): the controller pays the deploy, 12.4 tADA net, **and in the deploy builds eight outputs worth 395.5 tADA in all (published scripts and the registry's template), which stay its own and are tied up, not spent**, so it needs about **408 tADA** at the deploy; then each booking, with the demo's deposit of 77 tADA (step 4), takes 83.1 tADA (the request of 78.5 and fees of 4.6), 166.2 for the two, of which the return of step 9 gives back 78; so it needs about **574 tADA** in all: ask the faucet for at least **600 tADA**. The folder loses 0.78 tADA (the fold's fee of 1.28 less the tip of 0.5 it keeps) and the returner 0.29 (the fee of 0.79 less the tip); the deposit does not change either figure: ask for **20 tADA** each. A command that finds no funds refuses before it signs anything. **A person given a registry skips the deploy** (step 2): the controller then needs only the two bookings and the return, 166.2 tADA less the 78 the return gives back, so ask for **200 tADA** (margin included); the folder and the returner stay as measured, **20 tADA** each.

**See that the funds arrived, before step 2.** No command of the demo shell shows a wallet's balance or outputs: `singular` has none. So the person opens the address in a browser (not observed): `https://preprod.cardanoscan.io/address/<ADDRESS>` with the wallet's address in place of `<ADDRESS>` (the line step 1 printed for it; `ckeri wallet address --signing-key-vault controller.vault --network-magic 1` prints it again). The balance shows within a minute or two of the faucet's answer. What each wallet must show before the deploy: the **controller** at least **408 tADA** (the faucet request above is at least 600; the deploy ties up 395.5 of it), and the **folder** and the **returner** **20 tADA** each; for a person given a registry, the controller **200 tADA**. Less than that: ask the faucet again, to the same address, and look again; do not start step 2 on a short balance. A person who cannot open a browser, or whose wallets someone else funded (the organisers at a demonstration), takes the funder's confirmation of the transaction that paid each address, its transaction reference and the amounts, in place of the explorer check; and for the controller the deploy's own refusal is the backstop: with too little money it stops before anything is submitted or spent (observed on the local chain with a wallet short of the requirement, exit 10: `funds-below-requirement: the publications need at least 395528700 lovelace of outputs that carry no script or datum, the wallet holds 200000000`, then `nothing was submitted`).

## Step 2. Deploy a registry of the demo's own (signs and spends, controller)

**If you were given a registry, skip this step; its state token is already in `singular.json` if step 0 was run with `demo-settings --state-token <STATE_TOKEN>`, and otherwise `demo-settings --state-token <STATE_TOKEN> --force` puts it there.** Its terms are the demo's preprod terms (registration cost 1000000, minimum tip 500000, process time 360000, booking width 210000, minimum ada 2000000, max equivocators 1) as they were recorded when it was deployed; that registry's minimum ada was 2000000, and `ckeri registry deploy` now takes the release's 5000000 with no flag to choose it, so a registry deployed from step 2 has a minimum ada of 5000000 and the other terms of the line below; no command of the steps after this one needs them, so do not name them. A given registry's process time is 360000 milliseconds, six minutes, so every wait below is about that long: request 1 must be folded within about six minutes of its booking, and the return of request 2 still waits for its own deadline (steps 8 and 9, the refusal before it and the success after it, as on the other route). Not observed on preprod: if a fold is refused because its deadline passed, start again from step 4.

The registry's terms are chosen once, here; they stay on the line because they belong to this one command. Say them in plain words: the registration cost (what a booking pays the registry, in lovelace), the minimum tip (what the folder keeps for folding), the process time (how long, in milliseconds, a booking stays open before it can be returned), the booking width, and the fault bound, the number of historical witnesses that may sign conflicting rotations (here 0). The minimum ADA of a checkpoint output is the release's (5 ADA) and is not chosen at deploy. **Why 0:** with a fault bound F and N witnesses in the outgoing pool, a rotation needs receipts from floor((N + F) / 2) + 1 of them; with F = 0 that is a plain majority of the outgoing pool, and two such majorities share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations, which is all 0 assumes (a larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; use another value only with a reason written beside the command). **The minimum ada is the release's, 5000000:** the line does not carry it, and a line that adds a flag for it is refused as a flag ckeri does not read (exit 2, with the usage and the pointer to its help). The release's termination carrier (1500000 lovelace) plus the minimum tip must fit within the minimum ada, so the minimum tip is at most 3500000. The process time and the booking width are the two terms that depend on how fast the chain makes blocks. On preprod (a block about every 20 seconds) a booking is two transactions that each need a block, and a fold needs one, so the booking width is 210000 and the process time 360000: a booking and a fold each land with at least 99.9 % probability, and the person has about three minutes to type the fold. **On the local test chain (blocks every 0.1 second) the same line takes `--process-time 240000 --booking-width 5000`**; the other terms do not depend on the block time.

```sh
ckeri registry deploy --signing-key-vault controller.vault --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --max-equivocators 0
```

The command asks `Vault passphrase:` (hidden), then works: nine transactions, one after the other (the local chain took 17 seconds; preprod takes a confirmation time per transaction: not observed). Expected (observed): `ckeri: not for mainnet`, the prompt, then

```text
registry deploy success ................................................ 16.9s
```

and then a short summary: the command, `success` and the time it took, then **the value to keep, `stateToken`** (`POLICY.NAME`, two hex words joined by a dot, 56 and 64 characters), and one line `receipt:` naming the file that holds the whole receipt (a JSON document of about **386 lines** under the state directory's receipts; it also names `"outcome": "success"` and the nine `steps`). When the output is not a terminal, the whole receipt is printed instead. The deploy writes no file of its own (the receipt holds the release identity and the reference outputs): nothing later needs them. Observed cost: 12.4 tADA net, and eight outputs worth 395.5 tADA created for the controller itself (the funding table, step 1). Mistakes: `scripts-refused: booking-attestation compiled code not found in production blueprint` means the shell does not hold the blueprint of its own build (a shell older than this page: stop and say so); `partially configured write: missing --koios-url` means no provider was found: the wallet configuration file (`config.yaml` under `cwt` in `$XDG_CONFIG_HOME` or `~/.config`) is absent or has no `koios-url` key, and neither `--koios-url` nor `CWT_KOIOS_URL` was given (`demo-settings` writes that file; `singular.json` holds the registry only and never the provider).

**Put the state token into the file.** The person pastes the `stateToken` value that the summary shows into one command, which writes the file again with the token in it (`--force` says that the file may be replaced):

```sh
demo-settings --state-token <STATE_TOKEN> --force
```

Every registry command after this one reads it from the file.

## Step 3. A KERI identifier, witnessed (the identifier's own keys; no chain cost)

`kli` is the KERI tool (keripy 1.3.5). The identifier is created in a **keystore** on the person's machine, locked by a **passcode**: 21 letters and digits, chosen by the person (do not use hyphens: keripy 1.3.5 strips them at one step and not at another, and the keystore cannot be opened again), typed at a hidden prompt and never in a command. The shell's `kli` asks for it once per command.

```sh
kli init --name alice
```

Asks `Passcode:` and `Re-enter passcode:` (hidden), then (observed, local):

```text
Creating encrypted keystore, please enter your 21 character passcode:
Passcode:
Re-enter passcode:
KERI Keystore created at: /home/you/.keri/ks/alice
KERI Database created at: /home/you/.keri/db/alice
KERI Credential Store created at: /home/you/.keri/reg/alice
	aeid: BOCogRKghPdcd68ymPl2srlQFyy6Rl6fMzSwMwliKARC

Loading 3 OOBIs...
```

The demo shell's `kli init` already knows the three witnesses of the preprod pool (`deploy/preprod/witnesses.json`) and resolves their introductions while it creates the keystore, so there is no separate resolve step. keripy then prints each one with `succeeded` (observed against the three preprod witnesses, from an empty home): the three lines `https://witness-1.preprod.plutimus.com/oobi/.../controller succeeded`, then `witness-2` and `witness-3`. **If `kli init` printed no `Loading 3 OOBIs...` line, the shell is older than this page: stop and say so (the recovery below resolves them by hand).** **If the witnesses do not answer, `kli init` does not return** (observed against an address nobody listens on: it kept waiting); stop it with Ctrl-C and say the pool did not answer.

```sh
kli incept --name alice --alias alice
```

Asks `Passcode:` once, hidden, then asks the three witnesses for receipts (the pool and its threshold of two out of three are the shell's: the person names no witness). Expected (recorded run, preprod; the local run printed the last two lines):

```text
Waiting for witness receipts...
Prefix  EH_IC5Komc6gaD5okE8e6eCMrqwHZeI0UZHlHX1PbYDn
	Public key 1:  DGv0s5jppNpEVlGQXrXlkplZme6HhoqRtGV8j7Ma80cD
```

**The identifier is the `Prefix`**: 44 characters, starting with `E`. It differs on every run; keep it (it is `<AID>` below). Check:

```sh
kli status --name alice --alias alice
```

Asks `Passcode:` once. Expected (recorded run): `Identifier:` the same 44 characters, `Seq No: 0`, and under `Witnesses:` the lines `Count: 3`, `Receipts: 3`, `Threshold: 2`. `kli incept` waits for the replies of all three witnesses before it prints the identifier, so three is what a good run shows. The registry's own rule is the threshold, not the count of three: a booking needs at least `Threshold` (two) distinct valid witness receipts (source: `witnessedInception` in `offchain/deployment/Cardano/KERI/Deployment/KEL.hs` and the receipt check of `onchain/lib/cardano_keri/checkpoint/registration.ak`), so `Receipts: 2` still meets it. Fewer than two means ckeri refuses the identifier later (`kli-export-invalid`: the export lacks the witnessed receipts): say so and stop. A booking can also be refused for another reason; the count alone does not predict it.

```sh
kli export --name alice --alias alice --files
```

Asks `Passcode:` once and prints nothing else. It writes **one file in the folder, named after the identifier**: `<AID>-kel.cesr` (observed: the file holds the signed inception, the same bytes as the tool's standard output). That file name is `<EXPORT_FILE>` in the next steps. The folder holds it; the shell has `ls`, so the person can see it there (its name is the identifier you just read):

```sh
ls
```

Mistakes: `ERR: 'NoneType' object has no attribute 'pre'` means the alias is not the one of `kli incept`; a passcode asked again after a typo is asked at most three times.

**If `kli incept` fails with `ERR: unable to find a valid endpoint for witness ...`** (seen when `kli init` did not load the introductions), the identifier already exists at sequence 0 with no receipt: `kli status --name alice --alias alice` shows `Seq No: 0`, `Receipts: 0`. It cannot be used. Resolve the three witnesses by hand, one command each (each asks `Passcode:` once and answers `... resolved`):

```sh
kli oobi resolve --name alice --oobi https://witness-1.preprod.plutimus.com/oobi/BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLI/controller --oobi-alias witness-1
kli oobi resolve --name alice --oobi https://witness-2.preprod.plutimus.com/oobi/BBkK9o9mMm_nIu5yl3x3L7ti8cYoKg-AoxpqQapMcE5B/controller --oobi-alias witness-2
kli oobi resolve --name alice --oobi https://witness-3.preprod.plutimus.com/oobi/BNP31dFWbqS_oUe2CUu24Ct7cQjpk3DscLzbpGT5OEz4/controller --oobi-alias witness-3
```

then make a new identifier under a new alias, and use that alias, and the identifier it prints, from here on (the first one is left where it is):

```sh
kli incept --name alice --alias alice-2
kli status --name alice --alias alice-2
```

The export of the first identifier was never made, so the booking needs this one's: the file of the new identifier, in the same keystore (`alice`), under the new alias, then the folder shows it:

```sh
kli export --name alice --alias alice-2 --files
ls
```

The booking of step 4 then uses that file, `<AID>-kel.cesr` with the identifier of `alice-2`, as its `<EXPORT_FILE>`.

Observed against the three preprod witnesses (an identifier made for the test; `Receipts: 3`, `Threshold: 2` after the new inception). The commands of the steps below then name `alice-2` where they say `alice`, and the identifier is the one this `kli status` printed.

## Step 4. Book the identifier (signs and spends, controller)

**Before the first booking, send four short messages of their own, one idea each, before the command:**

1. The whole order, with the two requests named, before the person starts any clock: "book request 1, book request 2, fold request 1, the fold of request 2 is refused, the early return of request 2 is refused, the return of request 2 after its deadline, then two more booking attempts that are refused, and a final read of the checkpoint." Say why the identifier is booked twice: the second booking is the one the fold refuses and the one returned after its deadline. (Do not fold after the first booking.)
2. "One booking is two transactions, so the receipt file will show two: first the premint, the proof of your identifier (fees about 2.13 million lovelace), then the booking itself (fees about 2.49 million). The booking locks 78.5 tADA."
3. "A booking can be folded until the deadline its own summary shows (`deadline-ms`): about the registry's process time after it lands, six minutes with the preprod terms of step 2 and of a given registry (four on the local chain). Request 2 is booked and request 1 folded within that window, so the two commands of steps 5 and 6 are sent together, right after step 4's receipt; the person reads the passphrase prompts as part of the time."
4. The deposit sentence: "If your booking is folded, your 77 test ADA stays in the checkpoint, and the guides describe no way for you to take it back."

Costs, measured (local chain, a booking with `--deposit 77000000`): locks one **request of 78,500,000 lovelace** (deposit 77,000,000, registration cost 1,000,000, minimum tip 500,000) and pays fees of about **4.62 million** (premint 2,132,761 plus booking 2,486,650). The wallet must hold at least the request plus fees in **one** output.

**Where the money of a booking goes** (the figures of a registry deployed with the line of step 2, in lovelace, computed from the formulas named in the last column. The recorded run's registry had a minimum ada of 2,000,000, which `ckeri registry deploy` no longer deploys (it takes the release's 5,000,000); what that run observed is marked as recorded, and the figures here, derived from the release's 5,000,000, have not been observed on a run. A given registry has the recorded minimum ada: its floor is 59,000,000, and the demo's deposit leaves it a pool of 20,000,000, ten rotations):

| part | amount | where it goes | fixed by |
|---|---|---|---|
| minimum ADA | 5,000,000 | stays in the checkpoint output, which has to hold at least this much to exist | `releaseMinimumAda`, `ReleaseTerms.hs` |
| checkpoint deposit | 50,000,000 | stays in the checkpoint | `releaseDeposit`, `ReleaseTerms.hs` |
| freeze bond | 5,000,000 | stays in the checkpoint; paid to whoever freezes it, if it is ever frozen | `releaseFreezeBond`, `ReleaseTerms.hs` |
| pool | everything of the deposit above those three: 2,000,000 at the floor, **17,000,000** with the demo's deposit | stays in the checkpoint; each rotation landed on chain pays one premium of 2,000,000 out of it to the relayer who landed it | `pool = coinOf spentOut - floorOf frozenBefore` in `checkpointMove`, `RegistryTransactions.hs`; `releasePremium`, `ReleaseTerms.hs` |
| registration cost | 1,000,000 | not in the checkpoint: the fold gives it to the Cardano treasury | `treasuryDonationTxBodyL .~ Coin cost`, `RegistryTransactions.hs`; `registrationCost`, the deploy line |
| tip | 500,000 | to the wallet that folds the request, or to the one that returns it after its deadline | `minimumTip`, the deploy line |

The deposit's own floor is `depositFloorTotal` in `Registry.hs`: minimum ADA 5,000,000 + checkpoint deposit 50,000,000 + freeze bond 5,000,000 + one premium 2,000,000 = **62,000,000** (the recorded run, with a minimum ADA of 2,000,000, had a floor of 59,000,000), which is what a booking commits when `--deposit` is not given, and what a smaller `--deposit` is refused for (step 10). Everything above the floor goes to the pool: the checkpoint output holds the whole deposit, and the pool is what is left of it after the first three rows.

**The demo books with `--deposit 77000000`**, the floor of 62 tADA plus 15 more: a pool of 17 tADA, eight rotations (each pays a premium of 2, so the pool pays eight and keeps 1; ten rotations for a given registry, whose floor is 59 tADA). Say why, in one sentence: with the floor alone the pool pays one relayer, and after that a newer rotation lets anyone freeze the checkpoint and take the bond (a freeze needs the pool to be under one premium, `Checkpoint.lean`, the freeze move), while a pool of eight premiums leaves the checkpoint rotatable eight times before that can happen. **Observed, local chain (the recorded run, minimum ada 2,000,000):** after the fold of request 1 the checkpoint output held exactly 77,000,000 lovelace (`utxo_info` of the `checkpoint-output` the checkpoint read prints), so its pool was 77,000,000 - (2,000,000 + 50,000,000 + 5,000,000) = 20,000,000; with the minimum ada of step 2 the same deposit leaves 77,000,000 - (5,000,000 + 50,000,000 + 5,000,000) = 17,000,000 (not observed). Both bookings of this journey use the demo's deposit, so the return of step 9 refunds 78,000,000 (the request less the tip, measured). The default deposit of `ckeri` is unchanged.

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit 77000000
```

Asks `Vault passphrase:` (hidden). Expected (observed): the prompt, then `registry register success ........ 5.2s` and a summary that shows **the two values to keep**: `booking-output` (`TXID#0`, "request 1") and `deadline-ms`, and the line `receipt:` naming the file with the whole receipt (about 127 lines). Also in that file: `booking-transaction`, `booking-fee`, `premint-fee`, and a `note` that this checks the registry's checkpoint address only. Mistakes: `cannot read the vault file PATH: it does not exist` (wrong folder or vault name); `kli-export-invalid` (the export lacks the witnessed receipts); `ckeri: missing --state-token` (the file lacks the state token: step 2).

**Only a summary that says `success` shows a request.** A booking that ends in any other outcome, or ends with no receipt at all (a raw `Uncaught exception` with a `WaitFailure`, or a wait that gave up), has no `booking-output` to fold: do not use one a refused run prints. **Did the booking land?** No command shows a booking before it is folded: the checkpoint read of step 11 answers `none` until the fold, and no other read of the program shows a request. What exists, and nothing else is invented: the booking command run again first settles what the earlier run left, and says so in the `reconciled` block of its receipt file, which the summary does not show (observed: the second booking's receipt file lists the first as `"state": "landed"`); it then makes a new booking, which is a second request (step 5 makes one on purpose, and it costs the same). What `reconciled` lists for a booking that did not land is not observed here: read it, and say what it says. Do not build, stage or sign anything else by hand, and do not resend a body (`references/koios-recovery.md`).

## Step 5. Book the same identifier a second time, before any fold (signs and spends, controller)

**Give this step and step 6 to the person in one message, as soon as step 4's summary is pasted**, because the fold of request 1 has to land inside its six-minute window and a conversation turn between them is time of that window: the second booking, then at once the fold of request 1, whose `<REQUEST_1>` is the `booking-output` line of the summary just pasted. Each asks for its passphrase as usual. The step 4 command again, verbatim. Expected: success again, a **different** `booking-output` ("request 2", `<REQUEST_2>` below) and its own `deadline-ms`. That the second booking is accepted is the point: the command checks the registry's checkpoint address only, the fold is where a duplicate is stopped. Cost: the same as step 4 again; in total the wallet needs about **130.3 million** lovelace before the return of step 9, in outputs that each fit a request.

## Step 6. Fold request 1 (signs and spends, folder)

This is the second command of the message of step 5. The fold of request 1 must land before the deadline printed by step 4 (`deadline-ms` of request 1): about six minutes after it was booked with the preprod terms (four on the local chain), whether the registry was deployed in step 2 or given.

```sh
ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_1>
```

Asks `Vault passphrase:` (hidden). Expected (observed, 9.6 s): `registry fold success`, a summary with `fold-transaction`, `fold-fee` (1,275,716 lovelace measured locally; the preprod fee of 5 December was 709,543; the folder keeps the 500,000 tip), `folded`, listing request 1's output, `skipped` `[]` and `left` `0`. Check: `folded[0].output` equals request 1. The `key` of a folded entry is a long hex string: the identifier as bytes (the ASCII of the identifier, in hex), the key under which the registry holds it; the same hex is in the "already registered" refusal of step 10. If the deadline passed: the fold is refused; start again from step 4 with a fresh booking.

## Step 7. Row a: the fold refuses the duplicate (signs nothing)

```sh
ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_2>
```

Asks for the passphrase, then (observed, exit 10) the receipt's reason: `registry fold refused before anything was submitted: KeyAlreadyRegistered "<AID>"`, `left: 1`, `nothing was submitted; nothing was spent`. Then the discovered variant, the same without `--pending`:

```sh
ckeri registry fold --signing-key-vault folder.vault
```

Observed, exit 10: `no request can be folded: 1 request was found and it is refused for the reason listed below`, `skipped: <REQUEST_2> UnfoldableRequest (KeyAlreadyRegistered "<AID>")`, `left: 0`, `nothing was submitted; nothing was spent`. A retry changes nothing for that request. **On preprod the list can be longer than on the local chain, and that is expected:** other registries' requests sit at the same script address, so the fold without `--pending` also lists them, each as `skipped: <TXID>#<INDEX> NotAcceptedByApplication`, and the first line counts them too (`no request can be folded: 3 requests were found and each is refused for the reason listed below`, observed on preprod with one `UnfoldableRequest (KeyAlreadyRegistered …)` line for request 2 and two `NotAcceptedByApplication` lines for other registries' outputs; the lines come in no order the page relies on). The advisor names them as other people's requests at the same address, not the person's, says the person leaves them alone (they cannot be folded here and nothing was spent), and reads only the line that names `<REQUEST_2>`.

## Step 8. Row d, before the deadline: the return is refused (signs nothing)

```sh
ckeri registry return --signing-key-vault returner.vault --request <REQUEST_2>
```

Observed, exit 10, before any transaction (the readings of the run, in the wording of this release): `deadline-not-reached: 3 min 44 s left until the request's deadline of 2026-12-07T19:45:30.300Z, measured from the start of the chain's tip slot (2026-12-07T19:41:46.700Z); the command can be run again then` and `nothing was submitted; nothing was spent`. **The time left is printed: 3 min 44 s, 224 seconds, rounded up.** It is measured on the chain, from the start of the chain's tip slot, and not on the machine's clock (the receipt keeps the machine's reading as `machine-clock-ms`, with `deadline-ms` and `tip-slot-start-ms`): only the chain can say that the deadline is reached, so the return is accepted once the chain's own time has reached the deadline, even if the machine's clock already reads it as passed (the command then refuses with `time-evidence-conflicts`, and waiting a little more is the answer). Give the person the time the refusal prints, and add 30 seconds. Expect about six minutes less the time already spent with the preprod terms (a registry of step 2 and a given one alike), and about four minutes less on the local chain. If the command succeeds instead of refusing, the deadline had already passed: the return of step 9 is done, say that the early refusal was not seen, and go to step 10.

## Step 9. Wait for the deadline, then return the expired duplicate (signs and spends, returner)

```sh
sleep <SECONDS>
```

(`<SECONDS>` is the time left from step 8 plus 30, that is, until request 2's deadline printed by step 5; the command signs and spends nothing.) Then the return command of step 8 again, unchanged. Expected (observed, exit 0, 3.5 s): `registry return success`, and in the summary `return-transaction`, `refund-address` (the controller's), **`refund-lovelace` 78,000,000**, **`tip-lovelace` 500,000**, `return-fee` (787,127 measured; 449,622 on preprod on 5 December), `return-request` equal to request 2. Ask for the three values to record: the return transaction, the refund and the tip.

## Step 10. Rows b and c: a further booking is refused, and so is a deposit below the floor (signs nothing)

The step 4 command again, verbatim. Expected (observed, exit 10): `registry register refused by the command, before any transaction: already registered in this registry: the active token of <KEY-HEX> stands at the checkpoint validator's address`, `nothing was submitted; nothing was spent`.

Then the registered identifier itself with a deposit one lovelace under the floor: `registry register` checks the deposit floor before it checks "already registered", so no second identifier is needed. The floor is the registry's own. A registry deployed in step 2 has a floor of 62,000,000 lovelace (minimum ada 5,000,000 + checkpoint deposit 50,000,000 + freeze bond 5,000,000 + one premium 2,000,000), so the deposit to try is 61999999. A given registry has the recorded terms (minimum ada 2,000,000), a floor of 59,000,000 and a deposit to try of 58999999; 61999999 is above its floor and is not refused. Put in the command the amount of the person's own registry:

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit <ONE_UNDER_THE_FLOOR>
```

Expected, exit 10. Observed on the recorded run (a given registry, minimum ada 2000000): `deposit-below-floor: the requested deposit of 58999999 lovelace is below the registry's initial floor of 59000000 lovelace (minimum ADA 2000000 + checkpoint deposit 50000000 + freeze bond 5000000 + one premium 2000000); nothing was staged, signed or sent`. For a registry of step 2 (not observed): the same refusal with 61999999, 62000000 and a minimum ADA of 5000000. Record the amount and the refusal.

## Step 11. Row e: read the checkpoint back (signs nothing)

```sh
ckeri checkpoint --aid <AID>
```

`ckeri checkpoint` and `ckeri status` read the settings as the registry commands do (the provider and the network from the wallet configuration file, the state token from `singular.json` and, from the shell's own variable, the blueprint), so the line above is the whole command. **Observed here, and only this**: the built command, with only `--aid` on the line and a `singular.json` that names a registry and a blueprint, takes those settings from the file; it was stopped at a blueprint that was not a file, before any provider was opened (the examples chose that path to see which setting was read), and a legacy source alone was seen to give the provider's URL. **Not observed here**: a run of the short line against a chain with the demo shell's own blueprint. Expected there, by the output below: the `source` line and the lines that follow it, marked not observed. The output below was observed on the local chain with the same settings given as flags: the read prints the same whatever carries the settings.

Before the identifier is registered the same read answers `checkpoint: none (no output holds the active token of this identifier)` and exits 0. Expected, exit 0 (observed): `source`, `identifier`, `current-key`, `checkpoint-output` (`TXID#1`), `checkpoint-token-policy` and `checkpoint-token-name` (hex), `fold-transaction`, `fold-chain-point: slot N block HASH`, `pending-output` equal to request 1, `booking-transaction`, `inception-digest` equal to the identifier, `links: complete`. The run above predates the state lines: the current `ckeri` also prints, after the `current-key` lines, `sequence-number`, one `witness` per witness, `witness-threshold` and `fault-bound`. Match: `fold-transaction` equals step 6's; the token is the one the checkpoint output holds. `links: not linked` with `failed-link:` is not a verified read: name the missing link and stop. Mistakes: `koios-network-not-pinned: network magic 42 has no pinned network time` means the network time was left out on the local chain (preprod has the packaged recording); `registry-incomplete: reading the rebuilt registry needs --state-token (or --registry) and --blueprint together` means the state token or the blueprint was left out.

## Every value, where it is made and where it is used

| value | made by | used by |
|---|---|---|
| the three wallet addresses | step 1, `ckeri wallet create` | the faucet |
| `stateToken` | step 2, the deploy summary | `singular.json`, then every registry command and the read of step 11 |
| `<AID>`, the 44-character identifier | step 3, the `Prefix` of `kli incept` | step 7 (the refusal repeats it), step 11 |
| `<EXPORT_FILE>`, `<AID>-kel.cesr` | step 3, `kli export --files` | steps 4, 5 and 10 (`--kli-export`) |
| `<REQUEST_1>`, `booking-output` of step 4 | step 4 summary | step 6 (`--pending`) |
| `<REQUEST_2>`, `booking-output` of step 5 and its `deadline-ms` | step 5 summary | steps 7, 8 and 9 (`--pending`, `--request`) |
| the time left | step 8, the refusal | step 9, `sleep` |

## What the person records at the end

The identifier; the state token; both booking references; the fold transaction and checkpoint output; the refusal of step 7 with request 2's reference; the return transaction, refund and tip; the refusal of step 10 with the amount; the checkpoint read of step 11 with its chain point.
