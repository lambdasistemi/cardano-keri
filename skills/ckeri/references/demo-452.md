# The 9 December demo (issue 452), from an empty home, step by step

The journey of someone who starts with nothing: an empty folder, an empty `HOME`, no wallet, no identifier, no registry. They create three wallets, fund them from the faucet, deploy a registry of their own, create a KERI identifier witnessed by the project's three preprod witnesses, book it, fold it, and read its checkpoint back; then they see what happens to a duplicate request and to a booking with too small a deposit, and rotate the identifier's key and advance its checkpoint. Everything is typed in the demo shell, one command at a time, each command short enough to read aloud.

## The day before

Done once, on the computer and with the account that will be used. The demo shell is built for **Linux on x86_64** and for no other system, and is opened by [Nix](https://nixos.org/download/).

**Flakes.** The entry of step 0 needs two features of Nix, `nix-command` and `flakes`. They are off until somebody turns them on (Determinate's Nix has them on). Your own account can turn them on, without an administrator's right, with this line in `~/.config/nix/nix.conf`:

```ini
extra-experimental-features = nix-command flakes
```

**The two caches of built programs (recommended; the computer's administrator adds them).** The demo shell holds programs that take hours to build. Two caches hold them built, so that Nix downloads them: the project's, and Input Output's `cache.iog.io` for a file the project's lacks. **Trusting a cache means that Nix then accepts, on this computer and for every user of it, any program signed with that cache's key, not only this demo's:** the first line's addresses with the second line's keys trust whoever holds the project's key and whoever holds Input Output's. Without an administrator, or without wanting that, leave them out: the first entry then builds from source, which takes hours, so it is not started on the day. Do not make yourself a trusted user of Nix for it.

| Nix on the computer | the file the lines go in | then |
|---|---|---|
| from the installer of nixos.org, for all users | `/etc/nix/nix.conf` | `sudo systemctl restart nix-daemon` |
| from the Determinate installer | `/etc/nix/nix.custom.conf` (Determinate writes `nix.conf` itself and asks that it is not changed) | `sudo systemctl restart nix-daemon` |
| NixOS | the system's configuration, since `nix.conf` is generated | `sudo nixos-rebuild switch` |

```ini
extra-substituters = https://paolino.cachix.org https://cache.iog.io
extra-trusted-public-keys = paolino.cachix.org-1:ecmgO3CXdgSWA2cHlm4srknd/cLFMLmK3i3NrzeDFaE= cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA=
```

On NixOS they are written so:

```nix
nix.settings.extra-substituters = [ "https://paolino.cachix.org" "https://cache.iog.io" ];
nix.settings.extra-trusted-public-keys = [ "paolino.cachix.org-1:ecmgO3CXdgSWA2cHlm4srknd/cLFMLmK3i3NrzeDFaE=" "cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA=" ];
```

`extra-` adds to what the computer already has. To take the caches away again, remove the two lines and restart or rebuild; what was downloaded stays until Nix's own clean-up removes it.

**Check that the service of Nix takes programs from the project's cache**, before the shell has been opened on this computer (skip it if the caches were left out):

```sh outside
nix build --dry-run /nix/store/ix5jbcwkc1im2p85kyv16zp8amnf8ddx-keri-1.3.5
```

The check downloads nothing. What it says of the path decides:

1. **No list and no `error:`, or the path under `will be fetched`:** good, whatever warnings stand beside it. Go on to the next command. (Nothing is printed once the shell has been opened on this computer, by you or by whoever prepared it.)
2. **`don't know how to build these paths`, naming it:** see that this page's two lines are in the file of the table, not only in your account's own settings (a `warning: ignoring untrusted substituter` that names one of these two caches says they are in the wrong one), and that the service was restarted; correct, and type the check once more.
3. **Still not found:** go on to the next command, which decides.

(For whoever keeps this page: the path is the `keri` library that the shell's `kli` runs on. It is not tied to a commit of this project and changes only when that library, or what it is built with, changes. The new one is read on a computer that holds the release's shell: `nix path-info -r "$(nix build --no-link --print-out-paths 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo')" | grep -- '-keri-1\.3\.5$'`, with the address of that release.)

**Then see whether the whole shell is there.** This comes after the check above, not in its place:

```sh outside
nix build --dry-run --no-link 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo'
```

It may first print lines about downloading or unpacking sources; they are not the answer, so wait for the command to end. Then:

| answer | what it means | what to do next |
|---|---|---|
| no list, no `error:`, no `busy` line | the whole shell is on this computer | go on: it opens at once and needs no cache |
| `will be fetched`, and no `will be built` | the caches hold what is missing | open the shell now, the day before: that downloads it |
| any `will be built`, one or a thousand, with or without a `will be fetched` list | the computer is not ready for the day | finish it beforehand. If you use the caches, check their settings with the command above, and after a correction ask again. If the settings are in order, or you do not want the caches, open the shell now and allow the hours a build from source can take |
| `HTTP error 403`, `API rate limit exceeded` | GitHub did not say which commit the release is | stop, wait until GitHub's hour has passed, and ask again. Do not go on to the entry: it asks GitHub the same question |
| `SQLite database ... is busy`, and no list | another Nix is at work on this computer | wait for it to end, and ask again |
| any other `error:` | there is no answer, which is not the same as nothing to do | do not go on to the entry; send the organisers the output as it is |

Without the caches this command does more than ask: before it answers it may download and build things itself (on 24 December, in a copy of `6d287472` without its cache settings and with neither of the two caches, it built more than a hundred things before it answered, and the answer listed 1455 still to build).

Then open the shell once, as step 0 does, unless a row above says to wait or to stop.

**Long values are pasted, never dictated or typed from a spoken line.** The entry line of the shell, every address and URL, every identifier, transaction reference and state token is a long string that cannot be read aloud and typed back without a mistake. As the advisor, send each such value in a code block of its own, one value to a block, and tell the person to paste it; a command that holds one is sent as the one line that holds it.

How to read this page. **The outcome of a command is read from its output, never from the exit status**: every `ckeri registry` command of this page (steps 2, 4 to 10 and 12), a success or a refusal alike, starts its summary with the line `registry <command> <class> (<seconds> s)`, and the class on it (`success`, `client-refusal`, …) is what the "exit N" of this page says in words (`refusals-and-exit-codes.md`); a read (`ckeri checkpoint`) prints its report or a line starting `ckeri:`. The advisor reads that line and never asks the person for `echo $?`. Each step gives: the one command to give (angle-bracket words in capitals are replaced by **literal values** the person produced earlier; never give a command with an angle bracket left in), what it does and **whether it signs or spends**, the **expected output** so you can tell a good paste from a bad one, the **common copy mistakes**, and what to keep. A passphrase or a passcode is never in a command: the tool asks for it at a hidden prompt, in the person's own terminal.

**What was observed, and where.** Runs on the **local test chain** on two occasions, and one on preprod. **The runs of 22 December 2026**, two on that day, gave every amount, time and output that carries that date (what they were is below). **The recorded run** is older, and an output with no date comes from it: one run (network magic 42, epochs of 500 slots, the local chain's `registry deploy` terms, process time 240000 and booking width 5000), with the executables of the demo shell and an empty home, and the bookings made with the demo's `--deposit 77000000` (step 4); their values (addresses, transaction ids, the identifier) differ in every run, their shape does not. The `kli` outputs come from the recorded run of 28 July 2026 on the preprod witnesses (`docs/user/preprod-witness-pool.md`) and from a local run with no witnesses; **anything not observed is marked "not observed"**. That run's booking width of 5000 is not to be typed: step 2 says why. The runs of 22 December were made from an empty home, with the terms this page gives now (booking width 90000, a minimum ada of 5000000; the first began with a width of 5000, and that is the refusal step 2 tells of), the wallets funded when the chain started and the settings written by hand in place of `demo-settings`. **On preprod**, steps 0 to 4, 6 and 11 were followed on 21 December against a registry deployed for that rehearsal, with the wallets funded from another wallet and not from the faucet; the fees that say preprod and 21 December are from there.

**If a command stops on the provider's request limit** (from Singular 3.0.0 the reason no longer names the limit: the summary is `node-unavailable`, exit 12, when nothing had been sent yet, and `partial`, exit 15, listing the transactions sent, when a later read was refused; `status` and `checkpoint` print one line saying the checkpoint could not be read and end with exit 12. Earlier builds printed `BackendReadFailure … RateLimited`, as an `ckeri: Uncaught exception …` or as a `registry <command> client-refusal` summary: `references/refusals-and-exit-codes.md`, the section on the provider's request limit), the chain service refused the reads; it is not the person's mistake and the page has no wait-and-retry for it. **Never run the same command again at once.** First find out whether anything was submitted: a summary that says `nothing was submitted; nothing was spent` says so, and an uncaught exception says nothing, so the answer is read from the chain (the checkpoint read of step 11, the fold's own listing of step 7) and from `koios-recovery.md` for a submission, and those reads need the provider too. Run the command again only when that shows nothing was sent and one read that signs nothing (`ckeri checkpoint --aid <AID>`) answers again; if the provider stays refused, stop, tell the organisers which step stopped with the output pasted as it is, and record the step as not observed.

**Amounts.** Measured on the local chain; the preprod fees of 21 December were 1,186,331 for the premint, 1,294,537 for the booking and 733,925 for the fold, and 449,622 for the return on 5 December (lovelace). Quote them with their bounds; never any other figure.

**Deadlines.** Every wait of this page comes from the registry's own terms, not from one fixed number. The **process time** is read once, here: for a registry deployed in step 2 it is the `--process-time` the person typed (360000 milliseconds, six minutes, with this page's preprod terms; it counts from the end of the booking's validity, so the deadline is at least that long after the booking lands; the local chain, whose blocks come every 0.1 second, takes 240000 and a booking width of 90000, and its deadline was observed about four minutes after a booking landed); for a given registry it is the process time its deployer chose: ask the organisers. `deadline-ms` of a receipt is milliseconds since 1 January 1970 UTC: to read it as a clock time, divide by 1000 and, in the person's own terminal outside the demo shell (the shell holds no `date`), type `date -u -d @<DEADLINE_MS_DIVIDED_BY_1000>`; the demo itself needs no clock time: step 8 prints the time left and step 9 waits it out with `sleep`. Each wait below says "until the deadline printed by" the step that printed it, with the expected size for the demo terms. Say that the clock keeps going while the person reads, and that a deadline passed means the fold or the return of that request is no longer what the step says. **Before each command that books (steps 4 and 5), and before no other (the deploy, a fold, a return and an advance make no deposit), say once in one sentence:** "If your booking is folded, its deposit, 77 test ADA in the demo, goes into the checkpoint. An advance can pay 2 of it to whoever lands it, and the guides describe no way for you to take the rest back."

Roles: **controller** (deploys the registry, books, owns the identifier), **folder** (another party with their own wallet, folds), **returner** (any wallet, returns an expired request). In the demo the person holds all three and signs for each with its own vault.

## What the person types, at a glance

| step | command | signs or spends |
|---|---|---|
| 0 | the entry of the shell, then `kli version` | no |
| 1, preprod | `demo-settings`, `demo-settings --show`, then `ckeri wallet create --out controller.vault --network-magic 1` and the same for `folder.vault` and `returner.vault`; fund each from the faucet | no (the faucet pays) |
| 1, local test chain | `ckeri wallet create --out controller.vault --network-magic 42` and the same for the two others, then `devnet` in a second terminal, which funds them, then `demo-settings` with the chain's three values, `demo-settings --show` | no (the local chain pays) |
| 2 | `ckeri registry deploy --signing-key-vault controller.vault` and five terms (skipped by a person given a registry) | yes, controller |
| 3 | `kli init --name alice`, `kli incept --name alice --alias alice`, `kli status --name alice --alias alice`, `kli export --name alice --alias alice --files` | the identifier's own witnessed inception, no chain cost |
| 4 | `ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit 77000000` | yes, controller |
| 5 | the same command again | yes, controller |
| 6 | `ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_1>` | yes, folder |
| 7 | (1) `ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_2>`. **With a given registry, only (1), then step 8.** Otherwise then (2) `ckeri registry fold --signing-key-vault folder.vault` | no, when request 2 is the only one waiting in the registry (step 7) |
| 8 | `ckeri registry return --signing-key-vault returner.vault --request <REQUEST_2>` before the deadline | no |
| 9 | `sleep <SECONDS>`, then the return command of step 8 again | yes, returner |
| 10 | the step 4 command again, then with a `--deposit` one lovelace under the floor (61999999) | no |
| 11 | `ckeri checkpoint --aid <AID>` | no |
| 12 | `kli rotate --name alice --alias alice`, the status and export commands of step 3 again, `ckeri registry advance --signing-key-vault controller.vault --aid <AID> --rotation-export <EXPORT_FILE>`, then the read of step 11 | yes, controller (the `kli` commands: no chain cost) |

## Choose the chain first

This page runs on **preprod** (the public test network, whose coins come from a faucet) or on a **local test chain** (started on the person's own machine, which makes its coins as it starts). Ask which, once, before anything is typed. Step 0 is the same for both. From the first command that writes, step 1 has one block for each chain, and each block is typed as it stands, from its first line to its last.

## Step 0. The demo shell and the folder (nothing signed)

**Ask first, in one question, before anything else: "Does your shell stay open between the commands I give you, or does each command run on its own?"** Every step below is typed by the person in an open terminal, because the prompts for a passphrase need their keyboard; with a tool that runs one command per call, each command is given in the per-command form: `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo' --command bash -c 'cd ckeri-demo && <COMMAND>'`, and the person runs it in their own terminal. Each call starts in the folder the person runs it from, not in `ckeri-demo`, so the form itself names the folder once, with the `cd` inside the quotes: it belongs to the tool's wrapper and the person does not type it at an open shell. The folder must exist first: the `mkdir ckeri-demo` below is run once, outside the shell, in the folder the person will run the calls from, and the vaults, `singular.json` and the identifier's export are all in `ckeri-demo`.

First an empty folder, **before** entering the demo shell. Which lines apply depends on the way of working the first question found out: **a shell that stays open** runs both blocks below, so the shell is entered from inside `ckeri-demo`; **one command per call** runs the first block only, once, in the folder where every call will run, and never the second: each call's form enters `ckeri-demo` itself, so a second `cd` would look for `ckeri-demo/ckeri-demo`.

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

Entry, by the last release: enter once and type every command inside this shell (pasted as written; it clears the person's environment, keeps `HOME` and `TERM`, does not read the person's `~/.bashrc`, and the shell itself prints nothing. With the caches of [The day before](#the-day-before) set the first time takes a few minutes: 3 minutes and about 2.2 GB of download when measured on 24 December, at commit `6d287472`, with the project's cache, on 8 processors and a fast line. Without them Nix builds from source, the Haskell compiler (GHC) included, which takes hours: do not start that on the day):

```sh outside
nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo' --command bash --noprofile --norc
```

The first time, this line asks GitHub which commit the release is. GitHub answers 60 such questions an hour for one network address without a login, then refuses (`HTTP error 403`, `API rate limit exceeded`). So **open the shell once before the talk**, on the computer and with the account and home folder you will use: after that the shell opens also when GitHub refuses or the network is gone. That is said of the shell alone, not of the demonstration: the later commands of this page talk to the chain and to the witnesses. The account and the home folder matter for a second reason: the sources are downloaded once for each account, by its first command that asks for the shell (the second check of [The day before](#the-day-before), or the entry), also on a computer that already holds the programs. Lines such as `[11.6 MiB DL] copying '«github:NixOS/nixpkgs/…»'` show it; an entry that did this with a new home folder took 85 seconds when measured on 25 December. Those lines are expected then. What must not happen on the day is anything to be built.

A registry created before design E (the 9 December demo's) is read with the tag's own shell, `nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/demo-2026-12-09?dir=offchain#demo'`; the current entry does not read it. That older shell's flake still offers a cache, so Nix may ask about `cache.iog.io` first: Enter at each question.

Then, inside it, the check:

```sh
kli version
command -v ckeri
command -v singular
command -v devnet
```

These are four separate commands: the person types them one per line, each on its own, and they are never joined with `;` or `&&`. Expected: `Library version: 1.3.5` for the first, and a path each for the other three. A `command not found` means the person is not in the demo shell, or the revision of the shell is older than this page. If `ckeri` or `singular` answers `command not found` inside the shell, ask the person to paste the output of `echo $PATH`, to leave the shell and enter it again; do not change anything else.

Say in one plain sentence each, before the first ckeri command: **Koios** is the service the commands read the chain through (a "Koios-compatible provider"; the address below needs no token: a token file is optional and only some hosted services want one, so do not ask for one); and **`ckeri: not for mainnet`** is a line the five commands that act on a registry (`registry deploy`, `register`, `fold`, `return`, `advance`) print on standard error, also when they succeed (`ckeri --version`, `--help` and the reading commands `checkpoint`, `status`, `list`, `payer`, `board`, `manifest` do not print it, so do not look for it there), to say that the software is for test networks only and refuses a real (mainnet) network; it is not a warning about the command, and nothing is wrong.

Nothing is signed or spent in this step. Not observed: the preprod entry from the reference the organisers give (it must point at a revision that holds the package `demo`).

## Step 1. The settings, three wallets and their funds (nothing signed)

The chain is typed once, in the wallet configuration file, and the registry once, in `singular.json` (`references/config.md`). The demo shell's `demo-settings` writes both, the first under `~/.config/cwt/` and the second in the folder the person is in (`ckeri-demo`); it prints what it wrote (the same text as the examples of `references/config.md`, an address without a password it may carry) and leaves an existing file as it is. `demo-settings --show` prints what both files hold and names what is missing, unreadable or unknown; it writes nothing and does not ask the provider. It is typed right after the command that wrote the files, and again whenever a command says a setting is missing. A `singular.json` that holds more than a state token is copied first, since the line empties it. If it names a file that cannot be read, write the two again with the line of the chain in use and `--force` (the two lines are in `references/refusals-and-exit-codes.md`, `Failed to parse yaml file`): the command says first what it does not keep, and a state token it names is put back with `demo-settings --state-token <STATE_TOKEN>`.

A wallet is a vault: a file holding a key, locked by a passphrase the person chooses. There is one for each role (the same passphrase may be used for all three in a demo; it is typed at a hidden prompt, never in a command). Each `ckeri wallet create` asks `New vault passphrase:` and `Confirm vault passphrase:` (the echo is off: nothing appears while typing) and prints one line, the address of the new wallet. Expected shape (observed, local chain; a preprod address also starts `addr_test1`):

```text
New vault passphrase:
Confirm vault passphrase:
addr_test1vqe0wce07yt5q3edyp68vnhlx66wmdn7d76ty65czxgn5uqgp0v7r
```

The address is the one value to keep, per wallet (the vault file's own name says whose it is). A vault file that exists already is refused before the passphrase is asked.

### Step 1 on preprod

The settings first; preprod's Koios address and network magic 1 are built in:

```sh
demo-settings
demo-settings --show
```

A person given a registry types `demo-settings --state-token <STATE_TOKEN>` in place of the first line, the token pasted from what the organisers sent (a long value: pasted, never typed from dictation).

**The organisers' written go.** Signing on preprod needs it: the message in which the organisers say, in writing, that this person may sign and spend on preprod. The person gets it from the organisers **before starting**, and has it to hand (quoted back to you in the conversation) before the first command that signs: step 2, or step 4 for a person given a registry. Without it, stop there; nothing before that step signs or spends.

Then the three wallets:

```sh
ckeri wallet create --out controller.vault --network-magic 1
ckeri wallet create --out folder.vault --network-magic 1
ckeri wallet create --out returner.vault --network-magic 1
```

To see an address again later: `ckeri wallet address --signing-key-vault controller.vault --network-magic 1`. The wallet commands read the network magic from the settings file too (`references/config.md`), so the flag can be left out; without the flag and the file they stop at `Missing option: --network-magic`.

**Fund each address from the faucet, by hand.** Not observed (the rehearsal does it): the Cardano test networks faucet, `https://docs.cardano.org/cardano-testnets/tools/faucet/`, with the network **Preprod** selected and the address pasted; it sends test ADA (tADA) to the address, once per request, and its page states its own limit. **Amounts, measured on the local chain** (22 December): the controller pays for the deploy 7.3 tADA of fees (6.7 on preprod on 21 December) and 9.0 that go into the registry's own three outputs, **and in the deploy builds nine outputs worth 460.8 tADA in all (the published scripts), which stay its own and are tied up, not spent**, so it needs about **478 tADA** at the deploy; then each booking, with the demo's deposit of 77 tADA (step 4), takes 82.1 tADA (the request of 78.5 and fees of 3.6), 164.3 for the two, of which the return of step 9 gives back 78; and the advance of step 12 pays a fee of 2.8; so it needs about **650 tADA** in all: ask the faucet for at least **700 tADA**. The folder loses 0.81 tADA (the fold's fee of 1.31 less the tip of 0.5 it keeps) and the returner 0.30 (the fee of 0.80 less the tip); the deposit does not change either figure: ask for **20 tADA** each. A command that finds no funds refuses before it signs anything; a booking says which single output would be enough and what the wallet holds, or that this could not be read (`refusals-and-exit-codes.md`, `funds-below-requirement`). With the demo's deposit of 77 tADA, a wallet of 20 tADA signing from a vault was told that one output of 88,000,000 lovelace is enough (24 December, local chain). **A person given a registry skips the deploy** (step 2): the controller then needs only the two bookings and the advance, 167.1 tADA, of which the return gives back 78, so ask for **200 tADA** (margin included) when the registry has the terms of step 2; its registration cost and minimum tip are paid with each booking, and are its deployer's to tell; the folder and the returner stay as measured, **20 tADA** each.

**See that the funds arrived, before step 2.** No command of the demo shell shows a wallet's balance or outputs: `singular` has none. So the person opens the address in a browser (not observed): `https://preprod.cardanoscan.io/address/<ADDRESS>` with the wallet's address in place of `<ADDRESS>` (the line step 1 printed for it; `ckeri wallet address --signing-key-vault controller.vault --network-magic 1` prints it again). The balance shows within a minute or two of the faucet's answer. What each wallet must show before the deploy: the **controller** at least **650 tADA** (the faucet request above is at least 700; the deploy ties up 460.8 of it), and the **folder** and the **returner** **20 tADA** each; for a person given a registry with the terms of step 2, the controller **200 tADA**. Less than that: ask the faucet again, to the same address, and look again; do not start step 2 on a short balance. A person who cannot open a browser, or whose wallets someone else funded (the organisers at a demonstration), takes the funder's confirmation of the transaction that paid each address, its transaction reference and the amounts, in place of the explorer check; and for the controller the deploy's own refusal is the backstop: with too little money it stops before anything is submitted or spent (22 December, local chain, with a wallet given 20 tADA, exit 10: `funds-below-requirement: the publications need at least 460756240 lovelace of outputs that carry no script or datum, the wallet holds 10000000`, under the line `refused by the client: nothing was submitted`); it checks what the deploy ties up, not the bookings after it. From 0.14.0 the line reads: `funds-below-requirement: the publications need at least N lovelace in outputs this command may spend (not a published script, nor a datum that is not a repayment of this application), the wallet holds M`.

### Step 1 on a local test chain

A local chain needs no written go: its coins are made by whoever starts it. The three wallets first, with the local chain's number, 42:

```sh
ckeri wallet create --out controller.vault --network-magic 42
ckeri wallet create --out folder.vault --network-magic 42
ckeri wallet create --out returner.vault --network-magic 42
```

To see an address again later: `ckeri wallet address --signing-key-vault controller.vault --network-magic 42`.

Then start the chain, which pays the three addresses as it starts. Open a second terminal in the same `ckeri-demo` folder, enter the demo shell there with the same line, and type, with the three addresses pasted:

```sh
devnet --protocol-version 11 --evidence-dir evidence --fund-address <CONTROLLER_ADDRESS>:6:5000000000 --fund-address <FOLDER_ADDRESS>:4:500000000 --fund-address <RETURNER_ADDRESS>:4:500000000
```

The start takes about five minutes (4 min 37 s on a second start of a warm machine, 23 December), nearly all of it the chain raising its protocol version, which waits for three of its own 90-second epochs; nothing on the machine shortens it. Start it before the people watching arrive. It prints many lines of its own: say so before the person types it, and have them wait. **The sign that a wallet is paid** is a line in this terminal, one for each address, printed once the payment is confirmed: `devnet: funded <ADDRESS> with 6 outputs of 5000000000 lovelace` for the controller, and the same with `4 outputs of 500000000 lovelace` for the folder and for the returner. No command of the demo shell shows a balance: these three lines are how the person sees the money before the deploy. When the chain is up and the wallets are paid it prints one line of JSON, the one that begins `{"independentSourceDirectory"`, and it keeps running: leave that terminal alone until the demo ends (Ctrl-C there stops the chain, and everything on it is gone). From that line take `providerUrl` and `networkTimeDirectory`, and in the first terminal type:

```sh
demo-settings --koios-url <PROVIDER_URL> --network-magic 42 --network-time <NETWORK_TIME_DIRECTORY>
demo-settings --show
```

The demo shell's `devnet` makes epochs of 90 seconds, long enough for every command of this page.

## Step 2. Deploy a registry of the demo's own (signs and spends, controller)

**If you were given a registry, skip this step; `demo-settings --state-token <STATE_TOKEN>` puts its state token in `singular.json`, if step 1 did not.** It is a registry of this shell's own release: the shell refuses to work with one whose contracts or minimum ada are another release's, the first demo registry among them. The other terms are the ones its deployer chose; the waits below are those of the line of this step, so ask the organisers for the process time if the registry was deployed with another line, and go by the `deadline-ms` each booking prints: request 1 must be folded before its own, and the return of request 2 waits for its own (steps 8 and 9). Not observed on preprod: if a fold is refused because its deadline passed, start again from step 4.

The registry's terms are chosen once, here; they stay on the line because they belong to this one command. Say them in plain words: the registration cost (what a booking pays the registry, in lovelace), the minimum tip (what the folder keeps for folding), the process time (how long, in milliseconds, a booking stays open before it can be returned), the booking width, and the fault bound, the number of historical witnesses that may sign conflicting rotations (here 0). The minimum ADA of a checkpoint output is the release's (5 ADA) and is not chosen at deploy. **Why 0:** with a fault bound F and N witnesses in the outgoing pool, a rotation needs receipts from floor((N + F) / 2) + 1 of them; with F = 0 that is a plain majority of the outgoing pool, and two such majorities share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations, which is all 0 assumes (a larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; use another value only with a reason written beside the command). **The minimum ada is the release's, 5000000:** the line does not carry it, and a line that adds a flag for it is refused as a flag ckeri does not read (exit 2, with the usage and the pointer to its help). The release's termination carrier (1500000 lovelace) plus the minimum tip must fit within the minimum ada, so the minimum tip is at most 3500000. The process time and the booking width are the two terms that depend on how fast the chain makes blocks. On preprod (a block about every 20 seconds) a booking is two transactions that each need a block, and a fold needs one, so the booking width is 210000, time for about ten blocks, and the process time 360000, counted from the end of that width: request 1 can be folded for at least six minutes after its booking lands (seven and a half on 21 December), and the exact end is its `deadline-ms`. **On the local test chain (blocks every 0.1 second) type the second line below, with `--process-time 240000 --booking-width 90000`**; the other terms do not depend on the block time. A booking width of 5000 leaves five seconds to build a booking and send it: on a busy machine it was refused as expired (22 December).

On preprod:

```sh
ckeri registry deploy --signing-key-vault controller.vault --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --max-equivocators 0
```

On a local test chain, whose blocks come every 0.1 second:

```sh
ckeri registry deploy --signing-key-vault controller.vault --registration-cost 1000000 --minimum-tip 500000 --process-time 240000 --booking-width 90000 --max-equivocators 0
```

The command asks `Vault passphrase:` (hidden), says `signing and sending 10 transactions; this can take a minute`, then works: ten transactions, one after the other (22.8 seconds on the local chain on 23 December; on preprod each needs a block, so expect several minutes). Expected at a terminal (23 December, local chain; the values differ in every run):

```text
ckeri: not for mainnet
Vault passphrase:
signing and sending 10 transactions; this can take a minute
registry deploy success (22.8 s)
stateToken: f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a.03e32c91763a305da874745e4a2fa8ca3cf75cf7931814c0f3664f95ac1ecccb
receipt: /home/you/.local/state/singular/receipts/registry-deploy-20261223T064526.83952205Z.json
```

**The value to keep is `stateToken`** (`POLICY.NAME`, two hex words joined by a dot, 56 and 64 characters).

The `receipt:` line names the file that holds the whole receipt (a JSON document of over a thousand lines under the state directory's receipts; it also names `"outcome": "success"` and the ten `steps`). When the output is not a terminal, the whole receipt is printed instead. The deploy writes no file of its own (the receipt holds the release identity and the reference outputs): nothing later needs them.

**Cost** (22 December; the amounts of step 1), in three lines to show the person:

- spent as fees: 7.3 tADA
- held in the registry's own outputs: 9.0 tADA
- still the wallet's own, but tied up: 460.8 tADA (nine outputs created for the controller itself)

Mistakes: `scripts-refused: booking-attestation compiled code not found in production blueprint` means the shell does not hold the blueprint of its own build (a shell older than this page: stop and say so); `partially configured write: missing --koios-url` means no provider was found: the wallet configuration file (`config.yaml` under `cwt` in `$XDG_CONFIG_HOME` or `~/.config`) is absent or has no `koios-url` key, and neither `--koios-url` nor `CWT_KOIOS_URL` was given (`demo-settings` writes that file; `singular.json` holds the registry only and never the provider).

**Put the state token into the file.** The person pastes the `stateToken` value that the summary shows into one command, which writes it into `singular.json` and changes nothing else:

```sh
demo-settings --state-token <STATE_TOKEN>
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

The demo shell's `kli init` already knows the three witnesses of the preprod pool (`deploy/preprod/witnesses.json`) and resolves their introductions while it creates the keystore, so there is no separate resolve step. keripy then prints each one with `succeeded` (observed against the three preprod witnesses, from an empty home): the three lines `https://witness-1.preprod.plutimus.com/oobi/.../controller succeeded`, then `witness-2` and `witness-3`. **If `kli init` printed no `Loading 3 OOBIs...` line, the shell is older than this page: stop and say so (the recovery below resolves them by hand).** **If the witnesses do not answer, `kli init` does not return** (observed against an address nobody listens on: it kept waiting). Normally the three lines come within a second or two. **If they do not come within 20 seconds, press Ctrl-C and type the same command again, with the same passcode, once** (observed 24 December: the same keystore, the three introductions `succeeded`). Still nothing: stop, and say the witnesses do not answer.

```sh
kli incept --name alice --alias alice
```

Asks `Passcode:` once, hidden, then asks the three witnesses for receipts (the pool and its threshold of two out of three are the shell's: the person names no witness). Expected (recorded run, preprod; the local run printed the last two lines):

```text
Waiting for witness receipts...
Prefix  EH_IC5Komc6gaD5okE8e6eCMrqwHZeI0UZHlHX1PbYDn
	Public key 1:  DGv0s5jppNpEVlGQXrXlkplZme6HhoqRtGV8j7Ma80cD
```

**The 20-second rule, for `kli incept` and `kli rotate`.** Normally each takes a few seconds. If it has not ended after 20: Ctrl-C, then `kli witness submit --name alice --alias alice` (`alice-2` when that is the alias in use; it asks `Passcode:` once), which gets 20 seconds too before Ctrl-C, then the status command below. Go by what that shows, never by guessing how many witnesses are silent: `Receipts: 3`, go on; `Receipts: 2`, enough to go on (the threshold is 2; seen on a local chain on 24 December with two of the three receipts: a booking and its fold, and an advance); fewer than 2, stop, say the witnesses do not answer, and type `kli witness submit` again when they do. **Never type `kli incept` a second time** (it is refused, `ERR: AID already exists with that name`).

**The identifier is the `Prefix`**: 44 characters, starting with `E`. It differs on every run; keep it (it is `<AID>` below). After a stopped `kli incept` there is no `Prefix` line: read it as `Identifier:` from the status command. Check:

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

A witness that a rotation adds needs its address resolved the same way before that `kli rotate`: otherwise the rotation is recorded, and neither it nor a later one can be sent until the address is known (read in keripy's source).

## Step 4. Book the identifier (signs and spends, controller)

**Before the first booking, say these four points, in this order, one idea each, before the command:**

1. The whole order, with the two requests named, before the person starts any clock: "book request 1, book request 2, fold request 1, the fold of request 2 is refused, the early return of request 2 is refused, the return of request 2 after its deadline, then two more booking attempts that are refused, a read of the checkpoint, and last a rotation of the key." Say why the identifier is booked twice: the second booking is the one the fold refuses and the one returned after its deadline. (Do not fold after the first booking.)
2. "One booking is two transactions, so the receipt file will show two: first the premint, the proof of your identifier (fees about 1.19 million lovelace), then the booking itself (fees about 2.46 million). The booking locks 78.5 tADA."
3. "A booking can be folded until the deadline its own summary shows (`deadline-ms`): at least the registry's process time after it lands, six minutes with the preprod terms of step 2 (four on the local chain). Request 2 is booked and request 1 folded within that window, so the two commands of steps 5 and 6 are sent together, right after step 4's receipt; the person reads the passphrase prompts as part of the time."
4. The deposit sentence: "If your booking is folded, its deposit, 77 test ADA in the demo, goes into the checkpoint. An advance can pay 2 of it to whoever lands it, and the guides describe no way for you to take the rest back."

Costs, measured (local chain, 22 December, a booking with `--deposit 77000000`): locks one **request of 78,500,000 lovelace** (deposit 77,000,000, registration cost 1,000,000, minimum tip 500,000) and pays fees of about **3.64 million** (premint 1,186,096 plus booking 2,455,287). The wallet must hold at least the request plus the fees, beside what the deploy tied up; the booking puts several outputs together when no single one is large enough (22 December: one of 70 and one of 52.2 tADA).

**Where the money of a booking goes** (the figures of a registry deployed with the line of step 2, in lovelace, from the formulas named in the last column; the floor, the 77,000,000 of the checkpoint and the first premium were seen on 22 December (step 10, and the transactions of steps 6 and 12). The recorded run's registry had a minimum ada of 2,000,000, which no registry of this release has):

| part | amount | where it goes | fixed by |
|---|---|---|---|
| minimum ADA | 5,000,000 | stays in the checkpoint output, which has to hold at least this much to exist | `releaseMinimumAda`, `ReleaseTerms.hs` |
| checkpoint deposit | 50,000,000 | stays in the checkpoint | `releaseDeposit`, `ReleaseTerms.hs` |
| freeze bond | 5,000,000 | stays in the checkpoint; paid to whoever freezes it, if it is ever frozen | `releaseFreezeBond`, `ReleaseTerms.hs` |
| pool | everything of the deposit above those three: 2,000,000 at the floor, **17,000,000** with the demo's deposit | stays in the checkpoint; while it holds a premium, each rotation landed on chain pays one, 2,000,000, to the relayer who landed it | `pool = coinOf spentOut - floorOf frozenBefore` in `checkpointMove`, `RegistryTransactions.hs`; `releasePremium`, `ReleaseTerms.hs` |
| registration cost | 1,000,000 | not in the checkpoint: the fold gives it to the Cardano treasury | `treasuryDonationTxBodyL .~ Coin cost`, `RegistryTransactions.hs`; `registrationCost`, the deploy line |
| tip | 500,000 | to the wallet that folds the request, or to the one that returns it after its deadline | `minimumTip`, the deploy line |

The deposit's own floor is `depositFloorTotal` in `Registry.hs`: minimum ADA 5,000,000 + checkpoint deposit 50,000,000 + freeze bond 5,000,000 + one premium 2,000,000 = **62,000,000** (the recorded run, with a minimum ADA of 2,000,000, had a floor of 59,000,000), which is what a booking commits when `--deposit` is not given, and what a smaller `--deposit` is refused for (step 10). Everything above the floor goes to the pool: the checkpoint output holds the whole deposit, and the pool is what is left of it after the first three rows.

**The demo books with `--deposit 77000000`**, the floor of 62 tADA plus 15 more: a pool of 17 tADA, eight rotations (each pays a premium of 2, so the pool pays eight and keeps 1). Say why, in one sentence: with the floor alone the pool pays one relayer, and after that a newer rotation lets anyone freeze the checkpoint and take the bond (a freeze needs the pool to be under one premium, `Checkpoint.lean`, the freeze move), while a pool of eight premiums leaves the checkpoint rotatable eight times before that can happen. **In the transactions of 22 December, local chain:** the fold of request 1 made a checkpoint output of exactly 77,000,000 lovelace, so its pool was 77,000,000 - (5,000,000 + 50,000,000 + 5,000,000) = 17,000,000; the advance of step 12 made one of 75,000,000, and an output of 2,000,000 to the wallet that sent it. Both bookings of this journey use the demo's deposit, so the return of step 9 refunds 78,000,000 (the request less the tip, measured). The default deposit of `ckeri` is unchanged.

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit 77000000
```

Asks `Vault passphrase:` (hidden). Expected at a terminal (23 December, local chain; the values differ in every run):

```text
ckeri: not for mainnet
Vault passphrase:
signing and sending 2 transactions; this can take a minute
registry register success (15.5 s)
booking-output: 4b9804b73a9c26ff976e50e43168e8e5bba5ef30a0af9711cbfb00c3709c5adc#0
deadline-ms: 1798008683800
receipt: /home/you/.local/state/singular/receipts/registry-register-20261223T064600.803955089Z.json
```

**The two values to keep** are `booking-output` (`TXID#0`, "request 1") and `deadline-ms`.

The `receipt:` line names the file with the whole receipt (over a thousand lines). Also in that file: `booking-transaction`, `booking-fee`, `premint-fee`, and a `note` that this checks the registry's checkpoint address only. Mistakes: `cannot read the vault file PATH: it does not exist` (wrong folder or vault name); `kli-export-invalid` (the export file could not be read, when the reason says `cannot read the export file` and why, or it lacks its witnessed receipts: read the rest of the reason); `ckeri: missing --state-token` (the file lacks the state token: step 2).

**Only a summary that says `success` shows a request.** A booking that ends in any other outcome, or ends with no receipt at all (a raw `Uncaught exception` with a `WaitFailure`, or a wait that gave up), has no `booking-output` to fold: do not use one a refused run prints. **Did the booking land?** No command shows a booking before it is folded: the checkpoint read of step 11 answers `none` until the fold, and no other read of the program shows a request. What exists, and nothing else is invented: the booking command run again first settles what the earlier run left, and says so in the `reconciled` block of its receipt file, which the summary does not show (observed: the second booking's receipt file lists the first as `"state": "landed"`); it then makes a new booking, which is a second request (step 5 makes one on purpose, and it costs the same). What `reconciled` lists for a booking that did not land is not observed here: read it, and say what it says. Do not build, stage or sign anything else by hand, and do not resend a body (`references/koios-recovery.md`).

## Step 5. Book the same identifier a second time, before any fold (signs and spends, controller)

**Give this step and step 6 to the person in one message, as soon as step 4's summary is pasted**, because the fold of request 1 has to land before its deadline, a few minutes away, and a conversation turn between them is part of that time: the second booking, then at once the fold of request 1, whose `<REQUEST_1>` is the `booking-output` line of the summary just pasted. Each asks for its passphrase as usual. The step 4 command again, verbatim. Expected: success again, a **different** `booking-output` ("request 2", `<REQUEST_2>` below) and its own `deadline-ms`. That the second booking is accepted is the point: the command checks the registry's checkpoint address only, the fold is where a duplicate is stopped. Cost: the same as step 4 again; in total the wallet needs about **164.3 million** lovelace before the return of step 9.

## Step 6. Fold request 1 (signs and spends, folder)

This is the second command of the message of step 5. The fold of request 1 must land before the deadline printed by step 4 (`deadline-ms` of request 1): with the preprod terms of step 2, at least six minutes after its booking landed (four on the local chain).

```sh
ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_1>
```

Asks `Vault passphrase:` (hidden). Expected (22 December, 16.3 s): `registry fold success`, a summary with `fold-transaction`, `fold-fee` (1,311,212 lovelace on the local chain on 22 December, 733,925 on preprod on 21 December; the folder keeps the 500,000 tip), `folded`, listing request 1's output, `skipped` `[]` and `left` `0`. Check: `folded[0].output` equals request 1. The `key` of a folded entry is a long hex string: the identifier as bytes (the ASCII of the identifier, in hex), the key under which the registry holds it; the same hex is in the "already registered" refusal of step 10. If the deadline passed: the fold is refused; start again from step 4 with a fresh booking.

## Step 7. Row a: the fold refuses the duplicate (signs nothing when request 2 is the only one waiting)

This step has two commands, given one after the other: do not go on to step 8 after the first. (A registry that was given to the person is the exception, told at the second.)

**Command 1 of 2:**

```sh
ckeri registry fold --signing-key-vault folder.vault --pending <REQUEST_2>
```

Asks for the passphrase, then (observed, exit 10) the receipt's reason: `registry fold refused before anything was submitted: KeyAlreadyRegistered "<AID>"`, `left: 1`, `nothing was submitted; nothing was spent`.

**Command 2 of 2**, the discovered variant, the same without `--pending`. **It folds whatever the registry has to fold:** in the registry of step 2 only request 2 is waiting, and it is refused; in a registry others use too, it may find another person's request, fold it, and spend the folder's fee, so with a given registry leave this command out:

```sh
ckeri registry fold --signing-key-vault folder.vault
```

Observed, exit 10: `no request can be folded: 1 request was found and it is refused for the reason listed below`, `skipped: <REQUEST_2> UnfoldableRequest (KeyAlreadyRegistered "<AID>")`, `left: 0`, `nothing was submitted; nothing was spent`. A retry changes nothing for that request. **On preprod the list can be longer than on the local chain, and that is expected:** other registries' requests sit at the same script address, so the fold without `--pending` also lists them, each as `skipped: <TXID>#<INDEX> NotAcceptedByApplication`, and the first line counts them too (`no request can be folded: 3 requests were found and each is refused for the reason listed below`, observed on preprod with one `UnfoldableRequest (KeyAlreadyRegistered …)` line for request 2 and two `NotAcceptedByApplication` lines for other registries' outputs; the lines come in no order the page relies on). The advisor names them as other people's requests at the same address, not the person's, says the person leaves them alone (they cannot be folded here and nothing was spent), and reads only the line that names `<REQUEST_2>`.

## Step 8. Row d, before the deadline: the return is refused (signs nothing before the deadline)

Send this right after step 7. **If request 2's deadline passes first, this command is the return itself:** it signs, and the returner pays its fee. Say so before giving it.

```sh
ckeri registry return --signing-key-vault returner.vault --request <REQUEST_2>
```

Expected, exit 10, before any transaction (22 December): `deadline-not-reached: 3 min 56 s left until the request's deadline of 2026-12-22T11:17:29.900Z, measured from the start of the chain's tip slot (2026-12-22T11:13:34.600Z); the command can be run again then` and `nothing was submitted; nothing was spent`. **The time left is printed: 3 min 56 s, 236 seconds, rounded up.** It is measured on the chain, from the start of the chain's tip slot, and not on the machine's clock (the receipt keeps the machine's reading as `machine-clock-ms`, with `deadline-ms` and `tip-slot-start-ms`): only the chain can say that the deadline is reached, so the return is accepted once the chain's own time has reached the deadline, even if the machine's clock already reads it as passed (the command then refuses with `time-evidence-conflicts`, and waiting a little more is the answer). Give the person the time the refusal prints, and add 30 seconds. Expect about six minutes less the time already spent with the preprod terms of step 2, and about four minutes less on the local chain. If the command succeeds instead of refusing, the deadline had already passed: the return of step 9 is done, say that the early refusal was not seen, and go to step 10.

## Step 9. Wait for the deadline, then return the expired duplicate (signs and spends, returner)

```sh
sleep <SECONDS>
```

(`<SECONDS>` is the time left from step 8 plus 30, that is, until request 2's deadline printed by step 5; the command signs and spends nothing.) Then the return command of step 8 again, unchanged. Expected (22 December, exit 0, 14.9 s): `registry return success`, and in the summary `return-transaction`, `refund-address` (the controller's), **`refund-lovelace` 78,000,000**, **`tip-lovelace` 500,000**, `return-fee` (800,370 on the local chain on 22 December; 449,622 on preprod on 5 December), `return-request` equal to request 2. Ask for the three values to record: the return transaction, the refund and the tip.

## Step 10. Rows b and c: a further booking is refused, and so is a deposit below the floor (signs nothing)

The step 4 command again, verbatim. Expected (observed, exit 10): `registry register refused by the command, before any transaction: already registered in this registry: the active token of <KEY-HEX> stands at the checkpoint validator's address`, `nothing was submitted; nothing was spent`.

Then the registered identifier itself with a deposit one lovelace under the floor: `registry register` checks the deposit floor before it checks "already registered", so no second identifier is needed. The floor is 62,000,000 lovelace (minimum ada 5,000,000 + checkpoint deposit 50,000,000 + freeze bond 5,000,000 + one premium 2,000,000) in every registry of this release, a given one included, so the deposit to try is 61999999:

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export <EXPORT_FILE> --deposit 61999999
```

Expected, exit 10 (22 December): `deposit-below-floor: the requested deposit of 61999999 lovelace is below the registry's initial floor of 62000000 lovelace (minimum ADA 5000000 + checkpoint deposit 50000000 + freeze bond 5000000 + one premium 2000000); nothing was staged, signed or sent`. Record the amount and the refusal.

## Step 11. Row e: read the checkpoint back (signs nothing)

```sh
ckeri checkpoint --aid <AID>
```

`ckeri checkpoint` and `ckeri status` read the settings as the registry commands do (the provider and the network from the wallet configuration file, the state token from `singular.json` and, from the shell's own variable, the blueprint), so the line above is the whole command (22 December, on the local chain, with the demo shell's own blueprint).

Before the identifier is registered the same read answers `checkpoint: none (no output holds the active token of this identifier)` and exits 0. That answer does not by itself mean that the identifier was never registered: the demo shell's release, 0.15.0, gives this line and exit 0 whenever no output holds the identifier's token, also for a key the registry has closed for good. A later version also prints a `status:` line, which tells the two apart (`never-registered` or `key-terminal`). *(from the next release)* Expected, exit 0 (22 December): `source`, `identifier`, `current-key`, `sequence-number: 0`, three `witness` lines, `witness-threshold: 2`, `fault-bound: 0`, `checkpoint-output` (`TXID#1`), `checkpoint-token-policy` and `checkpoint-token-name` (hex), `fold-transaction`, `fold-chain-point: slot N block HASH`, `pending-output` equal to request 1, `booking-transaction`, `inception-digest` equal to the identifier, `links: complete`. Match: `fold-transaction` equals step 6's; the token is the one the checkpoint output holds. `links: not linked` with `failed-link:` is not a verified read: name the missing link and stop. Mistakes: after a refusal about the network time on the local chain, look first whether `--network-time`, or `network-time` in the wallet configuration file, was given (preprod has the packaged recording); `registry-incomplete: reading the rebuilt registry needs --state-token (or --registry) and --blueprint together` means the state token or the blueprint was left out.

## Step 12. Rotate the key, and advance the checkpoint (the `kli` commands cost nothing on chain; the advance signs and spends, controller)

A rotation replaces the identifier's signing key with the one its inception committed to. It is made with the identifier's own keys, in `kli`, and the witnesses sign for it; the registry learns of it when the checkpoint is **advanced**. Say both sentences first, and that the Cardano wallet only pays for the advance: the signed rotation is what authorises it.

**Before `kli rotate`, run the status command of step 3: `Receipts: 3` is expected, and at least 2 are needed.** With 3, rotate. With 2, type `kli witness submit --name alice --alias alice` first (`alice-2` when that is the alias in use; 20 seconds, then Ctrl-C), look at the status again, and rotate: with 3, or with 2 still, where the shell prints a `WARNING:` line. With fewer than 2, stop, say the witnesses do not answer, and type `kli witness submit` again when they do. The submit comes before the rotation because a later one cannot give a witness an earlier event it missed. One witness that stays away during a demo is not a reason to stop.

```sh
kli rotate --name alice --alias alice
```

Asks `Passcode:` once, then waits until all three witnesses have answered, whatever the threshold (keripy 1.3.5, read in its source: with one down it does not return). Expected (22 December, the three preprod witnesses):

```text
Waiting for witness receipts...
Prefix  EOP1VRoBSqroZKNLEbqzt-Do3l37gU17D1HpFu6h28dv
New Sequence No.  1
	Public key 1:  DBCGudqcIXYS3lMDNyWzlYT5QpqLtnRvm-H3G4JlxDcM
```

**If `kli rotate` has not ended after 20 seconds:** first Ctrl-C. Then these two, one at a time (with `alice-2` when that is the alias in use). The first asks `Passcode:` once and gets 20 seconds too before Ctrl-C:

```sh
kli witness submit --name alice --alias alice
```

```sh
kli status --name alice --alias alice
```

Go on only with `Seq No: 1` and `Receipts: 3` or `Receipts: 2`. With fewer than 2: stop, say the witnesses do not answer, and type `kli witness submit` again when they do. **Never type `kli rotate` a second time after stopping it:** below two receipts this shell refuses it; at two it warns and rotates again. A `kli` from elsewhere does neither, and a second rotation over one with no receipt can leave the identifier stuck (observed 24 December, all three witnesses silent).

The `Prefix` is the identifier and has not changed; the public key is new. Check it with the status command of step 3:

```sh
kli status --name alice --alias alice
```

Expected (22 December): `Seq No: 1`, `Count: 3`, `Receipts: 3` (2 while a witness is away), `Threshold: 2`. **The threshold is still two:** the shell's `kli rotate` keeps the identifier's own threshold when the witnesses stay the same, unless `--toad` or an options file (`--file`) gives another. A `kli` from elsewhere (keripy 1.3.5 as it comes) raises it to three here, and a rotation with a threshold of three needs the receipts of all three witnesses, where two are enough for this one; with such a `kli`, add `--toad 2`.

Export again; the command writes the same file, `<AID>-kel.cesr`, which now holds the inception and the rotation with their receipts:

```sh
kli export --name alice --alias alice --files
```

Then the advance. One transaction, paid by the controller's wallet: a fee of 2,770,204 lovelace on the local chain on 22 December. While its pool holds a premium (step 4), the checkpoint pays 2,000,000 lovelace to the wallet that lands the advance, here the controller's.

```sh
ckeri registry advance --signing-key-vault controller.vault --aid <AID> --rotation-export <EXPORT_FILE>
```

Asks `Vault passphrase:` (hidden). Expected (22 December):

```text
registry advance success (14.2 s)
advance-transaction: 401c3c80d8c43b8da6c30af9192861da6b2b5493c5038fdc526b5a3c688a4956
advance-fee: 2770204
sequence: 0 -> 1
checkpoint-spent: c9dc49bb45aeec50e66456188d7032eb0386cf033f8b00a4204ac7ec38685d0c#1
checkpoint-output: 401c3c80d8c43b8da6c30af9192861da6b2b5493c5038fdc526b5a3c688a4956#0
```

Check: `checkpoint-spent` is the `checkpoint-output` of step 11, and the new `checkpoint-output` differs from it. Then the read of step 11 again:

```sh
ckeri checkpoint --aid <AID>
```

Expected (22 December): the same `identifier`, `sequence-number: 1`, `current-key` equal to the public key `kli rotate` printed, `witness-threshold: 2`, `checkpoint-output` equal to the advance's, one `advance-transaction` line, `links: complete`. Not observed on preprod from this page.

## Every value, where it is made and where it is used

| value | made by | used by |
|---|---|---|
| the three wallet addresses | step 1, `ckeri wallet create` | the faucet, or `devnet` on a local chain |
| `stateToken` | step 2, the deploy summary | `singular.json`, then every registry command and the reads of steps 11 and 12 |
| `<AID>`, the 44-character identifier | step 3, the `Prefix` of `kli incept`, or `Identifier:` of `kli status` | step 7 (the refusal repeats it), steps 11 and 12 (`--aid`) |
| `<EXPORT_FILE>`, `<AID>-kel.cesr` | step 3, `kli export --files`, written again in step 12 | steps 4, 5 and 10 (`--kli-export`), step 12 (`--rotation-export`) |
| `<REQUEST_1>`, `booking-output` of step 4 | step 4 summary | step 6 (`--pending`) |
| `<REQUEST_2>`, `booking-output` of step 5 and its `deadline-ms` | step 5 summary | steps 7, 8 and 9 (`--pending`, `--request`) |
| the time left | step 8, the refusal | step 9, `sleep` |

## What the person records at the end

The identifier; the state token; both booking references; the fold transaction and checkpoint output; the refusal of step 7 with request 2's reference; the return transaction, refund and tip; the refusal of step 10 with the amount; the checkpoint read of step 11 with its chain point; the advance transaction of step 12 and the read after it.
