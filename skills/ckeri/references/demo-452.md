# The 9 December demo (issue 452), step by step, in advisor mode

Register a new identifier in a registry, read its checkpoint back, and see what happens to a duplicate request and to a booking with too small a deposit. The rehearsal path is the **local development network with epochs of 500 slots and a fresh registry**; the same steps run on preprod only after the deployment owner's written go (`SKILL.md`, hard rules) and with the preprod registry the deployment owner names (it exists; do not deploy another).

How to read this page. Each step gives: the command to give (angle-bracket fields are replaced by **literal values** from the config file or from what the person pasted before; never give a command with an angle bracket left in), what it does and **whether it signs or spends**, the **expected output** so you can tell a good paste from a bad one, the **common copy mistakes**, and **where a refusal is observed**. Amounts are measured on the local chain at the revision of this skill; the demo registry's fees were lower on preprod (bounds below). Quote them with their bounds; never any other figure.

**Deadlines.** Every deadline you give (`deadline-ms` of a receipt is milliseconds since 1 January 1970 UTC) is given also as a clock time in UTC, which you compute from the receipt's value (divide by 1000 for seconds) and show how the person can read it themselves: `date -u -d @<DEADLINE_MS_DIVIDED_BY_1000> +%H:%M:%S` prints the deadline as a clock time, and `date -u +%H:%M:%S` prints now (`date +%s%3N` prints now in the receipt's own unit, milliseconds). Both run in the person's own terminal, outside the demo shell (the shell holds no `date`); with a tool that runs one command per call, put them in the same call, before the `nix develop` part. Say also that the clock keeps going while they read: the `time-left-ms` of a receipt is the time left when the command finished, and about 90 seconds is tight for someone copying commands by hand. **Before each command that spends (steps 1, 2, 3 and 6), say once in one sentence:** "If your booking is folded, your 59 test ADA stays in the checkpoint, and the guides describe no way for you to take it back."

Roles: **controller** (books, owns the identifier), **folder** (another party with their own wallet), **returner** (any wallet; may be the folder's). Three vaults, paths only, in the config. **In the demo the person holds all three roles** and signs for each with its own vault; in real use another party folds, as the documents describe (`docs/user/register-on-a-local-devnet.md`).

## Step 0. The demo shell and the usage checks (nothing signed)

**Ask first, in one question, before anything else: "Does your shell stay open between the commands I give you, or does each command run on its own?"** If it stays open (a terminal the person types into), give the interactive entry below; if each command runs on its own (a tool that runs one command at a time), give every command in the per-command form below. In the per-command form the version check goes inside the same call that opens the demo shell, because the shell closes when that call ends: entered alone it prints a line about unpacking into the Git cache and returns to the prompt, and the person will think it failed. The first call is therefore the entry with the check: `nix develop --ignore-environment --keep HOME --keep TERM '<REFERENCE>' --command bash -c 'command -v ckeri && command -v singular && ckeri --version && singular --version'`.

Say: "Enter the demo shell first, with the reference the organisers give you. Until the pull request that adds the shell is merged the reference that resolves is the branch form: `nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo'`. After the merge it is: `nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri?dir=offchain#demo'`. Everything below is run inside it."

If the person's tool has no persistent shell (each command is a separate call), give every command in the per-command form, with `bash -c` and the command in single quotes when several go together: `nix develop --ignore-environment --keep HOME --keep TERM '<REFERENCE>' --command bash -c '<COMMAND>'`. That is the documented way to use the shell from such a tool; the commands below are the text of `<COMMAND>`. The check is `command -v ckeri`, `command -v singular`, `ckeri --version`, `singular --version` (in an interactive shell the person runs them there; in the per-command form they are the first call above). A `command not found` means the person is not in the demo shell. If `ckeri` or `singular` answers `command not found` inside the shell, the shell did not give its own PATH: the shell then prints a line that starts with `demo shell:` and names the PATH it found and where ckeri should be. Ask the person to paste that line and the output of `echo $PATH`, to leave the shell and enter it again, and say that this has been seen rarely and has not been explained; do not change anything else.

Before the first ckeri command, and before you ask for any provider value, say in one plain sentence each: **Koios** is the service the commands read the chain through (a "Koios-compatible provider"; here it is the local chain's own address, and no token is needed: a token file is optional and only some hosted services want one, so do not ask for one); and **`ckeri: not for mainnet`** is a line every ckeri command prints, also on commands that succeed, to say that the software is for test networks only and refuses a real (mainnet) network; it is not a warning about the command, and nothing is wrong.

Read the config file and tell the person what you found. Then the first command, **which signs and spends nothing**; you give it and the person runs it and pastes the output (it uses their provider settings and token file, so you do not run it):

```sh
ckeri checkpoint --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --aid <AID>
```

Expected: `checkpoint: none (no output holds the active token of this identifier)` and exit 0: the provider and the registry answer and the identifier is not yet registered. Copy mistakes: `koios-network-not-pinned: network magic 42 has no pinned network time …` means `--network-time` was left out; `ckeri: missing --state-token` means that flag was left out; a refusal naming a blueprint or the registry means the wrong path or token.

## Step 1. Book the identifier (signs and spends, controller)

**Before the first booking, send four short messages of their own, one idea each, before the command:**

1. The whole order, with the two requests named, before the person starts any clock: "book request 1, book request 2, fold request 1 (I will name it), the fold of request 2 is refused, the early return of request 2 is refused, the return of request 2 after its deadline, then two more booking attempts that are refused, and a final read of the checkpoint." Say which request is folded and which one returns ("do not fold after the first booking" alone leaves that open). Say why the identifier is booked twice: the second booking is the one the fold refuses and the one returned after its deadline. (Do not fold after the first booking.)
2. "One booking is two transactions, so the receipt will show two: first the premint, the proof of your identifier (fees about 2.13 million lovelace), then the booking itself (fees about 2.49 million). The booking locks 60.5 tADA." Say it before the person opens the first receipt, not after.
3. "A booking has a deadline of about 90 seconds on this registry's terms. The fold of request 1 must land before it, so I give you the second booking and the fold of request 1 together, in one call." Give the deadline also as a clock time (see the rule on deadlines above).
4. The deposit sentence: "If your booking is folded, your 59 test ADA stays in the checkpoint, and the guides describe no way for you to take it back."

Costs, measured (local chain): locks one **request of 60,500,000 lovelace** (deposit 59,000,000, registration cost 1,000,000, minimum tip 500,000) and pays fees of about **4.62 million** (premint 2.13 million plus booking 2.49 million). On preprod the fees of 5 December were lower: premint 2,128,669, booking 1,281,970 lovelace. The wallet must hold at least the request plus fees in **one** output.

```sh
ckeri registry register --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --vault <CONTROLLER_VAULT> --passphrase-fd 3 --kli-export <INCEPTION_EXPORT> 3<"<PASSPHRASE_FILE>"
```

(`<PASSPHRASE_FILE>` is a file the person holds; you never read it.) The descriptor form is for scripts: without `--passphrase-fd` the command asks the person for the passphrase at the terminal they run it in, once, with the echo off, and that is the default; show the command without it when the person is typing it themselves. Whenever you give a command with a passphrase path, say where you took the path from ("from the config you gave me" or "from what you told me earlier"), so the person can check it against their own; a path with no source is a path to ask for. Expected: JSON, `"outcome": "success"`, `booking-output` (`TXID#0`), `booking-transaction`, `booking-fee`, `premint-fee`, `deadline-ms`, `note: this checks the registry's checkpoint address only …`; exit 0. Ask the person to keep the first `booking-output` ("request 1"). Observed: success. Mistakes: `cannot read the vault file PATH: it does not exist` (wrong vault path); `kli-export-invalid` (the export lacks the witnessed receipts).

## Step 2. Book the same identifier a second time, before any fold (signs and spends, controller)

**Give this step and step 3 together, in one call** (the second booking, then the fold of request 1 named from step 1's receipt), as the rehearsal did: the fold has to land inside request 1's window, and a round of pasting between them uses it up. In the per-command form the one call holds both commands in a single `bash -c`.

The same command again, verbatim. Expected: success again, a **different** `booking-output` ("request 2"). That the second booking is accepted is the point: the command checks the registry's checkpoint address only, the fold is where a duplicate is stopped. Cost: the same as step 1 again (another 60,500,000 lock and about 4.62 million fees); in total the wallet needs about **130.3 million** lovelace before the return of step 6, in outputs that each fit a request. Record request 2's `deadline-ms`: the deadline for step 6.

## Step 3. Fold request 1 (signs and spends, folder)

Before the command, say how much of request 1's window is left: its `deadline-ms` (from step 1's receipt, a POSIX time in milliseconds) minus the current time (the person reads their own clock outside the demo shell, which has no `date`; or take the time of the step 2 paste, which follows step 1 by seconds). On the guide's terms the window is about 90 seconds after the booking, so the fold goes in the same call as step 2, and the person reads request 1's deadline as a clock time before that call.

```sh
ckeri registry fold --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --vault <FOLDER_VAULT> --passphrase-fd 3 --pending <REQUEST_1> 3<"<PASSPHRASE_FILE>"
```

Before the request's deadline (about 90 seconds after the booking in the guide's terms). Cost measured: fee about **1.28 million**; the folder keeps the 500,000 tip, so the folder's wallet falls by about 0.78 million (the preprod fee of 5 December was 709,543). Expected: `"outcome": "success"`, `fold-transaction`, `folded` listing request 1's output, `left` 0, exit 0. Check: `folded[0].output` equals request 1. The `key` of a folded entry is a long hex string: say what it is when it first appears: the identifier as bytes (the ASCII of the identifier, in hex), the key under which the registry holds it; the same hex is in the "already registered" refusal of step 7 ("the active token of …"). If the deadline passed: the fold is refused; start again from step 1 with a fresh booking.

## Step 4. Row a: the fold refuses the duplicate (signs nothing)

```sh
ckeri registry fold --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --vault <FOLDER_VAULT> --passphrase-fd 3 --pending <REQUEST_2> 3<"<PASSPHRASE_FILE>"
```

Expected, exit 10: `registry fold refused before anything was submitted: KeyAlreadyRegistered "<AID>"`, `left: 1`, `nothing was submitted; nothing was spent`. **Observed in the command, before submission.** Record request 2's reference (the one named). Then the discovered variant, without `--pending`: the same command with that flag removed. Expected, exit 10: `no request can be folded: 1 request was found and it is refused for the reason listed below`, `skipped: <REQUEST_2> UnfoldableRequest (KeyAlreadyRegistered "<AID>")`, `left: 0`, `nothing was submitted; nothing was spent`. A retry changes nothing for that request.

## Step 5. Row d, before the deadline: the return is refused (signs nothing)

```sh
ckeri registry return --koios-url <KOIOS_URL> --network-time <NETWORK_TIME_DIR> --network-magic <MAGIC> --blueprint <BLUEPRINT> --state-token <STATE_TOKEN> --vault <RETURNER_VAULT> --passphrase-fd 3 --request <REQUEST_2> 3<"<PASSPHRASE_FILE>"
```

Expected before the deadline, exit 10: `registry return refused by the command, before any transaction: deadline-not-reached: the request's deadline is N ms, the chain's tip slot starts at … ms and the machine reads … ms; the request can be returned from N ms`, `nothing was submitted; nothing was spent`. **Observed in the command, before any transaction.**

## Step 6. Wait for request 2's deadline, then return the expired duplicate

Tell the person the instant (`deadline-ms` of step 2, a POSIX time in milliseconds). On the guide's terms this is about 95 seconds after step 2's booking; on the demo registry its process time is longer: say so from the registry's terms the deployment owner gave. To wait, give the wait as a command (it signs and spends nothing):

```sh
sleep <SECONDS_UNTIL_THE_DEADLINE>
```

Then, after the deadline (signs and spends, returner): the return command of step 5 again, unchanged. Expected, exit 0: `"outcome": "success"`, `return-transaction`, `refund-address` (the controller's), **`refund-lovelace` 60,000,000**, **`tip-lovelace` 500,000**, `return-fee` (about **0.79 million** measured; 449,622 on preprod), `return-request` equal to request 2. **Observed on the chain.** Ask for the three values to record: the return transaction, the refund and the tip.

## Step 7. Row b: a further booking of the registered identifier is refused (signs nothing)

The step 1 command again, verbatim. Expected, exit 10: `registry register refused by the command, before any transaction: already registered in this registry: the active token of <KEY-HEX> stands at the checkpoint validator's address`, `nothing was submitted; nothing was spent`. **Observed in the command, before any transaction.**

## Step 8. Row c: a deposit below the minimum is refused (signs nothing)

Use the **registered identifier itself**: `registry register` checks the deposit floor before it checks "already registered" (`offchain/deployment/Cardano/KERI/Deployment/RegistryRegister.hs`, lines 208-214), so no second identifier is needed. The step 1 command with `--deposit <FLOOR_MINUS_ONE>`, where the floor is the registry's initial floor (59,000,000 lovelace on the local chain, so 58,999,999; on another registry the floor is the number the first refusal prints: ask for the refusal first and read it). Expected, exit 10: `deposit-below-floor: the requested deposit of 58999999 lovelace is below the registry's initial floor of 59000000 lovelace (minimum ADA … + checkpoint deposit … + freeze bond … + one premium …); nothing was staged, signed or sent`, `nothing was submitted; nothing was spent`. **Observed in the command, before anything is staged.** Record the amount and the refusal. Control (signs and spends): the same command with `--deposit <FLOOR>` books, as in step 1.

## Step 9. Row e: read the checkpoint back (signs nothing)

The step 0 command again, now registered. Expected, exit 0: `identifier`, `current-key`, `checkpoint-output` (`TXID#1`), `checkpoint-token-policy` and `checkpoint-token-name` (hex), `fold-transaction`, `fold-chain-point: slot N block HASH`, `pending-output` equal to request 1, `booking-transaction`, `inception-digest` equal to the identifier, `links: complete`. Match: `fold-transaction` equals step 3's; `fold-chain-point` is where the provider places that fold; the token is the one the checkpoint output holds. **Observed on the chain, read through the provider.** `links: not linked` with `failed-link:` is not a verified read: name the missing link and stop. Record the chain point and the read path (this command, the provider URL).

## What the person records at the end

The identifier; both booking references; the fold transaction and checkpoint output; the refusal of step 4 with request 2's reference; the return transaction, refund and tip; the refusal of step 8 with the amount; the checkpoint read of step 9 with its chain point.
