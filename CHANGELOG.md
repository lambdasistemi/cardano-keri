# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## Unreleased

`ckeri status` and `ckeri checkpoint` say the status of an identifier: `checkpoint-live`, `checkpoint-claimed`, `checkpoint-suspended`, `checkpoint-convicted`, `key-terminal`, `never-registered` or `read-unavailable`. For an identifier that no output holds, the answer comes from replaying the registry's history; `key-terminal` and `never-registered` print the proof.

**Before you upgrade, check anything that reads the exit status or the lines of `ckeri status` or `ckeri checkpoint`, and anything that lifts a suspension with `ckeri registry advance`.**

### Changed

- A convicted checkpoint, and a booked termination: exit 1 and no answer before (`the holder of the active token does not carry the live datum of the identifier`), `status: checkpoint-convicted` and exit 0 now. A script that took exit 0 to mean the identifier can be relied on stopped there before and goes on now. It must read the line that begins `status:`, since exit 0 says only that the command answered.
- An answer has a line that begins `status:`.
- A checkpoint under a claim, or suspended: exit 0 and its keys printed before, with no present status and no warning, though the links could name the transactions that opened and settled the claim (`suspend-transaction`, `settle-transaction`). Exit 0 still, and `status: checkpoint-claimed` or `status: checkpoint-suspended` now, followed by a `keys:` line that says what not to rely on.
- An identifier that no output holds: exit 0 before, whatever the registry's history said. Now 17 when the history cannot be had whole, or the provider shows no state output or refuses to read it; 18 when the state or the history contradicts what was read; 12 when the provider does not answer the read of the state or of the history.
- A read of the identifier's token that the provider refuses: exit 1 and no answer before; 17 now, or 18 when the refusal is two different outputs at one reference.
- Two outputs holding the identifier's token: exit 1 and no answer before, `status: read-unavailable` and exit 18 now.
- A holder that is neither the identifier's checkpoint nor the request of its termination, such as an unreadable datum or another identifier's: exit 1 and no answer before, `status: read-unavailable` and exit 18 now.
- A holder with the identifier's datum that is at another address than the checkpoint validator's, or does not hold the identifier's token exactly once: exit 0 before (with `checkpoint-token: not linked` where the token differed), `status: read-unavailable` and exit 18 now.
- `--qualified-export` verifies only an identifier whose checkpoint is live. A checkpoint that answers `checkpoint-claimed` or `checkpoint-suspended` was verified before when the export matched what it records; it is refused now, with exit 1. For a convicted checkpoint, its termination booked or not, or an identifier that no output holds, the command ended with 1 and no answer before; it prints the answer and `qualified-prefix: not verified: …` now, with exit 1, or 17 or 18 where nothing is decided.
- Refusals and failures that printed names from inside the program say what happened in words: a read the provider fails, a checkpoint move that is not classified (naming the transaction), an attestation reference record that cannot be read, a destination `ckeri registry deploy` cannot write to, and the outputs `ckeri registry advance` refuses over, written `TRANSACTION#INDEX`. What a provider says about a read or a history is quoted as it was written and kept on one line. A file name holding a line break stays on the line in the refusals of `ckeri registry deploy` about the files it writes, and in the refusal of an attestation reference record that cannot be read. A checkpoint move the history walk cannot classify now says that the history cannot be followed, not that signed bytes are absent; a stopped `ckeri registry advance` says the provider and the local evaluation where it said the node. The labels that begin these lines and the exit statuses are as before.
- `registry-predates-attestation` names one more possible cause: the registry was deployed with checkpoint terms other than this release's, the claim window among them.
- `ckeri registry advance` on a suspended checkpoint: it lifted the suspension before, without saying so. It is refused now, with exit 10 and nothing sent, and names `ckeri registry lift`. A script that lifted with `advance` must call `lift`.
- `ckeri registry advance` on a claimed checkpoint: it refuted the claim before without saying so, and only with the claimed rotation. It now says before it signs that it refutes the claim, what of the stake is paid to the wallet that sends it and what goes to the treasury, and it refutes with every rotation the registry accepts for it. In a registry of the contracts after release 0.15.0 that is every rotation it would accept without the claim, whatever its number. In a registry of the contracts of releases 0.10.0 to 0.15.0 it is the claimed one or one with a lower sequence number; any other was refused there by the evaluation of the transaction, and is refused before one is built now, with exit 10: `rotation-is-another` for another event at the claimed number, `rotation-past-the-claim` for a later one. The receipt has `claim-refuted`, `claim-stake-paid`, `premium-paid` and `treasury-donation`.
- The signing rules compare the whole address a refund is owed to, its staking part included, for a return and for the refund of a conviction. A package written by 0.15.0 or earlier refuses an honest return to an address with a staking part.
- `ckeri registry advance` puts into the transaction only the signatures and receipts the validators ask for, so some rotations that did not fit in a transaction's limits now do.
- A switch (`--replace`, `--yes`, `--help`, `--version`, `--preview` and the others) given a value, as in `--replace=no`, is refused with status 2 by every command but `ckeri wallet`; `ckeri status` and `ckeri checkpoint` ended most of these lines with status 1 before.
- A settings file name that is an address (from `--config` or `SINGULAR_CONFIG`, or a link that leads to one) is refused with status 2 before anything is read, sent or paid.
- `ckeri status` and `ckeri checkpoint` refuse a word or an option they do not know, or an option given twice, in the same sentences as the registry commands, and every command that refuses an unknown word names `ckeri`, not `singular`.

### Added

- `holder:` lines for a convicted checkpoint and for a booked termination, and `proof:` lines for `key-terminal` and `never-registered`.
- `claimant:`, `claim-stake:` and `settle-from:` lines for a claimed checkpoint: the address the claim records, which a settlement pays; the stake the claim holds, in lovelace; and the first moment a settlement is accepted. Anyone can name somebody else's address there, so it does not show who made the claim or who paid for it.
- `ckeri registry claim`: opens a claim on a checkpoint the registry cannot follow, because the later rotation lacks its receipts. Before it signs it says what it locks, from about when the claim can be settled, what the claimant is then paid and who can refute it, and at a terminal it asks; `--yes` answers beforehand. The receipt has `claim-transaction`, `claim-fee`, `claimed-sequence-number`, `claim-stake`, `settle-from`, `settle-from-ms` and `rotation-receipts`.
- `ckeri registry settle`: settles a claim that nobody refuted in time, and suspends the checkpoint. Anyone can send it and pays the fee; the stake and the freeze bond go to the claimant. Before the time has come it says how long is left and sends nothing. The receipt has `settle-transaction`, `settle-fee`, `settled-sequence-number`, `claimant` and `claimant-paid`.
- `ckeri registry lift`: brings a suspended checkpoint back with the rotation its suspension was settled on. The receipt has `freeze-bond-restored`, `premium-paid` and, when something was paid, `premium-paid-to`.
- `ckeri registry deploy` writes the registry's `state-token` into the settings file (`singular.json`, or the file `--config` or `SINGULAR_CONFIG` names) once the registry is on the chain, also when the run then stops. A file that names another registry, or that is not one JSON object, is left as it is, and the deploy prints the line that records the token, kept in the receipt as `recordCommand`.
- `ckeri registry use --state-token POLICY.NAME [--replace]` writes a registry's state token into the settings file. It reads no chain, signs nothing, and replaces another registry only with `--replace`.
- `ckeri registry deploy` with a key file, run again after a stop or for a second registry, publishes only the scripts the paying wallet does not already carry, names each one it uses before anything is sent, and lists them in the receipt as `alreadyPublished`. Registries of one wallet and terms share these scripts: spending the only output that carries one stops all of them until it is published again.
- A deploy that stops says whether its registry was created, may exist, or was not created (`registryCreation` in the receipt and a sentence at a terminal), and names a registry that exists or may exist by its state token.
- `ckeri registry register` by key file, run again after a stop, uses the hash proof and the chunk certificates the paying wallet already holds and pays only for what is missing; the receipt names them (`held-proof-output`, `certificate-<i>-held-output`).
- Before it signs anything, `ckeri registry register` lists the bookings of the identifier that are not folded yet. At a terminal it asks `Book it a second time? [y/N]` unless every one is past its deadline; `--yes` answers beforehand; without a terminal it says so and books. `ckeri status` and `ckeri checkpoint` list the same bookings.
- At a terminal `ckeri registry fold` says one line for each request it folded and each it skipped.
- The signing rules of a package refuse a transaction that runs or mints under a script that is not one of the registry's, an output at a registry script that holds no token of the registry or a foreign one, a fold that changes the ada of the registry's state, and a booking whose refund address is not the signer's own. The overlay names the commitment script. A package written by 0.15.0 or earlier has none of these rules and has to be written again.
- A release holds `ckeri-kli-<version>.py`, the `kli` of the demo shell as one file for a machine without Nix: `uv run --script` runs it, with libsodium from the distribution. The witness pool of the preprod deployment and the hidden passcode prompt are in it. `kli rotate` keeps the identifier's witness threshold when neither the command line nor its options file gives one and the witnesses stay as they are. It refuses while the last event has fewer witness receipts than the threshold; with the threshold met and a receipt missing, it warns and goes on. `--version` names the release, the commit and keripy. See [Install and verify a released CLI](docs/user/releases.md).

### Fixed

- A write to a checkpoint that the evaluation of the transaction refuses no longer says that the live checkpoint is where it was, which the command had not read: it says that it changed nothing on the chain, that somebody else may have moved the checkpoint first, and to read `ckeri status`.
- A request reference (`--pending`, `--request`) holding a character that is not a hexadecimal digit is refused; some such characters were read as digits before.
- A transaction built again after its validity window closed, whose replacement is not seen on the chain, is reported as possibly landed: the message asks to look for the first transaction before running the command again, and `rebuild-stopped-by` in the receipt says what stopped the second one. A run could report that nothing had been submitted, or that no registry had been created, when the first transaction was on the chain.
- A provider that does not answer is reported as that, not as a refused read or an unpublished reason: the message says that the provider did not answer, failed or refused the request, and what to check.
- A deploy run again after a stop keeps as its seed the output whose scripts the wallet already carries, and a chunk certificate the wallet holds twice is used, not minted a third time.
- `ckeri wallet --help`, and the help of each wallet command, answer whatever `singular.json` holds.

### Security

- A refusal no longer repeats the user, password, query or fragment of an address given on the command line or in a setting, under the command-line library's own switches too.

## 0.15.0

This release makes `ckeri` check a registration before it spends. One it finds cannot be sent is refused with nothing sent, a wallet too small for one is told what to add when that can be worked out, and a write the ledger refuses says why in one line when `ckeri` knows the reason. A signer who checks with the rule set package is now told when a treasury donation is not what the step owes. `ckeri` runs on Singular 4.0.0 and on the wallet of cardano-wallet-tools 0.15.0. The contracts did not change: a registry deployed with 0.14.x is used as it is, with its journals and saved bundles.

**Before you upgrade, check anything that reads the exit status of `ckeri` or the screen of `ckeri wallet sign`, signs with `ckeri wallet sign-tx`, or gives a provider address that is not a plain `http` or `https` one.** Some statuses changed, `sign-tx` now refuses a key that the transaction does not list as a required signer (`--allow-unlisted-key` signs all the same), and such an address is refused. The statuses, old and new, are under "Changed". If you still have the DEB or the RPM of a release before 0.14.1, replace it, as that release says.

**If you sign with a rules package, write it again with this `ckeri`, for every registry you sign for.** The package now makes the wallet refuse a transaction that carries a staking certificate, a governance proposal, a vote or a withdrawal the step does not need. If any collateral comes back, it must go to the full address of whoever paid it, or the wallet refuses. It warns of a fee above 10 ADA, of more than 15 ADA of collateral at risk, and of collateral whose amount the bundle does not tell; you can still sign then. A package you already have keeps the older checks, and one written by an earlier release does not check the donation either: a newer `ckeri` or wallet does not change it, and neither tells you. For an existing registry nothing changes on the chain. Install this version, then write the package into a new folder, with the settings you use for that registry:

```bash
ckeri registry rules-package --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic "$NETWORK_MAGIC" \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" --package-out step-package-new
ls step-package-new/rules
```

The list must hold `nothing-outside-the-outputs.shacl.ttl` and `fee-and-collateral-warnings.shacl.ttl`. Sign with the new folder from then on (`--rules step-package-new`) and delete the old one. For a burn, write the burn package again too, with `--burn-attestation`. If you pin the package's identity (`--rules-identity`), the new package has another one: `cwt bundle check` prints it, and if somebody gave you the old identity, ask them for the new one. If others sign with a package you wrote, give them the new one and its identity. If you keep an overlay of your own from `ckeri registry overlay`, write that again too, or every conviction is refused.

### Security

- the rule set packages for signers refuse a transaction that carries a staking certificate, a governance proposal, a vote or a withdrawal the step does not need, or whose collateral comes back to somebody else than whoever paid it. A builder could take a signer's money through these fields, and the packages of 0.14.1 and earlier pass them. **Packages you already have keep the older checks: write them again with this `ckeri`, for every registry you sign for** (`ckeri registry rules-package`). The guide says [how to see which package you have](https://github.com/lambdasistemi/cardano-keri/blob/v0.15.0/docs/user/signer-rules.md#an-older-package-keeps-the-older-checks)
- on Ubuntu, installing the DEB leaves `/bin.usr-is-merged` writable by root alone, when it is empty and root's. The DEB of 0.14.0 and of the releases before it left that folder writable by every user of the machine
- once it has taken a vault passphrase, `ckeri wallet` or `ckeri registry` asks the system to write no core dump (the file of its memory that a crash can leave); if the system refuses, it says so once and goes on. A plain key file does not switch this on, and with `CWT_PASSPHRASE` it holds only from the moment the vault is opened or made

### Added

- the payment rule of the rule set package reports a treasury donation that is not what the step owes: the registration cost for each registration folded, what the request holds above the minimum tip for each termination folded, and nothing for any other step. The validators accept more than that, and the difference comes out of the signer's money. The donation of a suspension's refutation is not judged
- `ckeri wallet sign-tx --expected-key-hash HASH` refuses to sign with any other key, and `--allow-unlisted-key` signs with a key that the transaction does not list
- the demo page of the `ckeri` skill has a step for the day before: turn on the two features of Nix that the entry needs, have the two caches of built programs added, and check that Nix takes programs from them. Without the caches the first entry builds from source, which takes hours

### Changed

- the packages warn of a fee above 10 ADA and of more than 15 ADA of collateral at risk, or an amount of collateral the bundle does not tell. A warning does not stop the signing
- a package or an overlay written again names the two observers of the registry. The new rule beside an overlay written by an older `ckeri` refuses every conviction until the overlay is written again
- **exit statuses.** A script that reads them has to be checked:

  | what happens | 0.14.1 | 0.15.0 |
  |---|---|---|
  | `registry fold` gives up waiting: for the confirmation after the node accepted its transaction, or for an answer to the sending | 15 after it was accepted, 10 with no answer | 13: look for the transaction on the chain before running the command again |
  | the node refuses the transaction of `registry fold` | 10 | 11 |
  | `registry register` finds before its first step that its booking cannot be sent | 15, after the steps before it were paid | 10, with nothing paid |
  | `wallet sign-tx` with a key that is not a required signer | 0, signed | 21, nothing written |
  | a provider address that is not `http` or `https`, given to `checkpoint`, `status` or `attestation read` | 1 | 2 |
  | the same, given to a `registry` or `attestation` command that writes | 10, and 12 for `registry deploy` | 2 |

  The first three rows are for a key file: from a vault, `fold` already ended with 13 and 11, and `register` had paid nothing.

- `ckeri registry register` checks its whole chain of transactions (chunk certificates, premint, booking) before it sends or stages any. A registration that cannot fit in a transaction is refused with nothing sent, naming what is over and the limit. The node or the ledger can still refuse a later step after an earlier one was paid for
- a wallet too small for a registration is told so before anything is sent: the amount of one output, in whole ada, that is enough for this registration, and what the wallet holds that the command may spend, how much of it sits beside tokens, and what it may not spend. When the wallet cannot be read for this, the refusal says that instead
- a registry or attestation write that the ledger refuses names in one line the ledger's failures that `ckeri` knows, such as `ConwayMempoolFailure`; the whole answer is in the receipt under `ledger-answer`
- the provider's address has to be an `http` or `https` address with no `@` after its host. Anything else is refused before anything is read. 0.14.1 also used an address with a method before it (`GET http://…`) or with an `@` after the host
- when the validity window of a transaction has closed and the chain does not show whether a block took it, the command says so and ends with 13: it may be on the chain, so look for it before running the command again
- `ckeri wallet sign` names each output's address as it names an input's, and refuses a key that is not one of the bundle's signers before it signs, naming the key's address
- `ckeri wallet sign` shows a new screen before the passphrase, so a script that reads it has to be checked. The first line names the network. The signers of the bundle are listed, numbered. Each transaction shows the `net flow by owner`, what each owner pays or receives if its scripts succeed: the collateral is not in it and has its own lines, and a bundle of version 1 that shows no total has an unknown cost, not zero. Dates are `valid from` and `valid until` (UTC on public networks, a slot on a development network, `no deadline` when there is none). Amounts are in ada; the tab-separated rows still give lovelace. An address with no name says `(unnamed)`, one named by your own overlay is marked `[mine]` (the rows still say `[local]`), and the line after the passphrase ends `, bundle signer N`. In the demo shell, `singular wallet sign` keeps the old screen
- `ckeri wallet sign-tx` reads the whole transaction from standard input before it names the signer, so a script must not wait for that line before it sends it. Input that is not a complete transaction is refused with status 21, with `--allow-unlisted-key` too
- the DEB and the RPM put the command at `/usr/bin/ckeri`. Where `/bin` leads to `/usr/bin`, as on current Debian, Ubuntu and Fedora, `/bin/ckeri` still answers; on a system where `/bin` is a folder of its own, `/bin/ckeri` is gone after the upgrade
- the demo's page, the `ckeri` skill and the contributor instructions open the demo shell by the last release instead of the main branch, which could give two commands of one session two builds; the release pull request moves that name with the version
- `offchain/flake.nix` names no binary cache any more. To have `nix build` and `nix develop` download haskell.nix's compilers and libraries instead of building them, add `https://cache.iog.io` to `extra-substituters` and its key `cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA=` to `extra-trusted-public-keys` in your own Nix configuration (with a multi-user Nix that is the system's file). Nix then accepts anything signed with that key

### Fixed

- a registry deploy signed from a vault that stops while it builds no longer says `landed` for transactions it never sent: it says `built, not sent: <step>`, and that none of them is on the chain
- the demo shell's `kli rotate` refuses while the identifier's last event has fewer witness receipts than its threshold, and names `kli witness submit`: a second rotation after one that was stopped could leave the identifier stuck. `kli witness submit` asks the passcode without keripy's two lines of a failed attempt first
- the demo shell's `kli` no longer prints a passcode it cannot read, such as one pasted with spaces between its groups: it ends with one line that shows nothing of it
- removing the DEB takes away only the folder in `/opt` that the removal itself made
- `ckeri registry register` with a `--kli-export` file that is not there or cannot be read names the file and the cause in plain words and says that nothing was submitted. The reason still begins `kli-export-invalid` and the exit status is still 10
- a stopped deploy no longer says that a fee was spent by every transaction on the chain: one whose scripts failed took its collateral instead and published nothing. Where the run did not read a transaction's outputs itself, the line gives both cases
- every help page of `ckeri` opens with the version and the commit it was built from, the line `ckeri --version` prints first. In 0.14.1 the pages of the registry and attestation commands said `commit unknown`, and those of `checkpoint` and `status` had no such line. The pages of `ckeri wallet` belong to the wallet library and have none
- the registry and attestation commands show no user, password, query or fragment of the provider's address, also when they cannot use it. A refused command line, as with `--koios-url` given twice, can still repeat what was typed, and `ckeri wallet submit` and `send` can still repeat an address they cannot read: keep secrets out of the address and give a token with `--koios-token-file`
- a word that no `ckeri registry` or `ckeri attestation` command knows is repeated without an address's user, password and query, so an address typed without its flag does not put them on the screen
- after an interrupted write signed with a key file, later writes of the registry go on also when the first output of its transaction has been spent since, if the chain still shows how that transaction ended
- the recovery page of the `ckeri` skill covers a registry or attestation write signed in the run from a vault whose submission was lost: check the bundle the run saved, sign it again and submit it. It says what each status of `submit` asks for and when to stop
- the signer's guide said that the line `signing with …` means the rules passed. It does not: that line is printed when no rules were applied too. The `rule set:` line at the top of the screen says which rules were read; compare its identity with the one you pinned before you type the passphrase

## 0.14.1

This release makes `ckeri` easier to try and safer to install. The demo runs on any test chain, a local one included. A registry deploy that cannot finish in time refuses before it sends anything, and one that stops part way says what is on the chain. A terminal shows one line for each transaction instead of the trace. The DEB and the RPM install files that root alone can change.

**If you installed the DEB or the RPM of an earlier release, replace it.** The DEB and the RPM of 0.14.0 were withdrawn on 23 December, because every user of the machine could overwrite the files they install; the older ones have the same fault. Download the package of this release and install it over the old one, `sudo dpkg -i ckeri_0.14.1_amd64.deb` or `sudo rpm -U --nosignature ckeri-0.14.1-1.x86_64.rpm`: the old files are removed. No package repository carries `ckeri`, so an upgrade of the whole system does not replace it. On a machine that also has Nix the new package stops first and prints the lines to run; do not remove the old package with the package manager there. The AppImage never had the fault.

### Security

- the DEB and the RPM of every release before 0.14.1 install their files writable by every user of the machine, so another user could replace `ckeri`, which opens vaults and signs. Those of 0.14.0 were withdrawn on 23 December. From 0.14.1 on they install under `/opt/ckeri` and `/bin/ckeri`, writable by root alone. **If you installed one of them, install the DEB or the RPM of 0.14.1 over it** (`docs/user/releases.md`, "Verifying a release"): the old files are removed. On a machine that also has Nix the new package stops first and prints the lines to run: they leave the old files to root alone and to Nix's next garbage collection, and then the new package installs ("On a machine with Nix"). The AppImage and the demo shell never had the problem

### Added

- the demo on any test chain: `demo-settings --koios-url URL --network-magic N --network-time DIR` writes the settings of a local chain, `--state-token` changes the registry alone, and `demo-settings --show` prints what is set and what is missing
- at a terminal with no `--trace`, `ckeri` writes one line for each transaction it sends, and one line before a batch signed from a vault; any `--trace` flag gives the trace as before
- the DEB and the RPM install under /opt/ckeri, root's alone
- show the present settings and start a local chain that lasts
- say on a terminal one line for each transaction sent
- say what is on the chain when a deploy stops part way
- refuse a run whose transactions would expire before they are sent
- write the settings of any test chain, and change the state token alone

### Fixed

- the demo shell's `devnet` starts a local chain with epochs of 900 slots, long enough for a registry deploy
- `ckeri registry deploy` refuses, before it builds anything, a run whose transactions would expire before they are sent (`window-too-short`), and says how long to wait
- a deploy that stops part way says at the terminal how many of its transactions are on the chain, and what running it again costs
- say to look on the chain first when a stopped deploy has an unknown transaction
- read an unquoted null in the settings as a missing value
- read settings without their comments, mask an address when it is written, and say what --force drops
- count what a stopped deploy left on the chain from what the run knows
- refuse a vault deploy whose transactions would expire before they are sent
- say that what singular.json held is replaced
- look at both settings files before writing, and edit no JSON in the shell
- publish the version's changelog section as the release page
- a write that signs in the run rebuilds a body whose window closed

### Changed

- name the trace default the registry help states

### Documentation

- close the specification of the demo on any chain
- copy a fuller singular.json before --force, and say what --show does not check
- name devnet in the step table without an elision
- one block for each chain from the first write, and recovery that keeps the registry
- the packages of earlier releases, and what their owners do
- the demo on a local test chain, and what a refused or stopped deploy says
- specify the Linux packages installing as a system package does
- specify the demo on any chain and a terminal that speaks plainly
- specify the release page being the changelog section
- specify an in-run write rebuilding a body whose window closed

### Testing

- leave the passphrase descriptor to the read that closes it
- a stopped deploy with an unknown transaction says to look on the chain first
- a settings value of null is a missing value
- ask the registry help and the terminal for the plain trace default
- judge demo-settings and devnet by their own help
- settings that are comments, addresses with a password, and what --force drops
- what a stopped deploy says off a terminal, when it cannot write, and when a wait ends it
- a vault deploy run as packaged is refused near the end of an epoch
- show the settings, and a local chain whose epochs suffice
- the help says what a terminal prints, and how writes five lines
- a stopped deploy says at the terminal what is on the chain
- judge the expiry refusal at the tips the measured runs read
- answer the life of a body from the scripted provider parts
- state the refusal of a deploy that would expire, and a terminal that says one line
- state what demo-settings does for another chain and for the token alone
- refuse an empty spelling export hash list

## 0.14.0

### Breaking Changes

- `ckeri wallet` is the wallet of cardano-wallet-tools 0.13.1. A bundle that a registry command stages is written as version 2, carrying the transactions that made what its bodies spend: signing it needs `ckeri` 0.14.0 or later, or `cwt` 0.3.0 or later. An older one refuses it before anything is signed: `the bundle's version is 2, and this codec reads only version 1`. A payment bundle that `ckeri wallet send --bundle` writes is version 2 too, or version 1 when the transactions that produced its inputs cannot be read. A version 1 bundle is still read
- a bundle that holds an address of the other kind of network than its network magic is refused
- `ckeri wallet send` and `submit` look for a transaction the provider accepted until `--confirm-timeout` (600 s) and then end with status 13; status 15 is left for a submission whose own answer was lost
- `ckeri wallet send` never spends an output that carries a reference script or a datum, so the scripts a deploy published stay where they are
- `ckeri registry deploy` takes the minimum ADA from the release (5 ADA) and no longer accepts `--minimum-ada`: a line that carries it is refused with status 2
- `ckeri registry deploy` writes `release-identity.json` and `reference-outputs.json` only when `--release-identity-out` and `--reference-record-out` name them. The receipt carries their content under `releaseIdentity` and `referenceOutputs`, and the key `referenceRecord` is gone
- the signer's payment rule checks the amount of a returned request's refund and the address of a conviction's checkpoint refund. An overlay written by an older `ckeri` lacks the names it needs, and every return that owes a refund to another than the payer is then reported: write the overlay again

### Added

- show the exact refund and the checkpoint refund in the package examples (#935)
- do not judge the payer's own outputs as refunds, and count only an exact repayment as a refund or a stake (#935)
- take the tip from the registry's own record, hold a claimant to the claim's stake and ask for an owed checkpoint refund (#935)
- name the registry's state token and its configuration token (#935)
- a return's refund must be the amount it owes and a conviction's checkpoint refund at the committed address (#935)
- a return is reported unless its refund address is paid an output naming the request (#929)
- the payment to the convictor is the repayment whoever is paid, a return is paid to the refund address of its request, and the packages carry the datums the scripts hold (#762)
- the packages carry a synthetic sweep, a stranger's sweep and the owed payment controls (#762)
- the payment to the convictor is owed to the convictor's key before any exemption, and the conviction's action is typed (#762)
- the action that repays is named by the script of the input it spends (#762)
- the payment rule reads the repayment datum, the repaid input and the convictor's payee (#762)
- rules-package names no payer; the payer comes from the signer's own overlay (#903)
- the signer's statements fix the treasury donation to exactly the dues (#899)
- registry rules-package writes the rule set package the wallet loads (#897)

### Fixed

- `ckeri status`, `ckeri checkpoint` and `ckeri attestation read` end with status 12 and one line when the provider cannot be read, also while the links are followed; before, status 1 with an exception, or status 0 with `links: not linked`
- what the read commands and `ckeri`'s own refusals print of the provider's address holds no user, password, query or fragment. Known limit: a write that cannot open its provider still prints the whole address in its receipt (https://github.com/lambdasistemi/singular/issues/903)
- ada this application paid a wallet (the refund of a returned request, the premium of an advance) pays for its next registry command, and serves as its collateral; before, a wallet that held only a refund could not book again
- the deploy's refusal for funds says which outputs count
- the journeys that sign outside the run fit a loaded runner
- the demo shell's kli rotate keeps the witness threshold
- show this registry's record missing alone, and say when nothing is reported (#935)
- run the Onchain jobs when a pull request moves a file they read (#941)
- a retried step keeps its own output files and fails on a defect before staging again (#927)
- status and checkpoint show the sequence number, the witnesses and the fault bound
- stage an external step again when its validity window runs out (#927)
- a refusal for purposes that differ names what differs
- deploy declares its units and evaluates its final transaction by the same rules as every other write
- a transaction is evaluated at its declared units before it is signed for submission
- a transaction whose measured units fit the chain's limits is not refused for its margin
- read the indexed signature codes of a partial rotation
- the demo shell check bounds kli init, not the shell's realization
- the payer's change may carry the datum of a return and is not counted as its refund (#762)
- time refusals say how long is left and when, in UTC
- the signer journey command check reads every invocation the page source holds (#904)
- the signer journey checks refuse a misspelled command or flag and compare the files the page includes (#904)
- the package check judges every satisfying example of every package; the page says what cwt bundle check reports without a payer (#903)
- every example of a burn package burns the chosen attestation, and a check judges each satisfying example by every rule of its package (#903)
- the payment rule reads the credentials the deployment's scripts guard, not the policies it published (#897)
- the overlay and the rules name every script the deployment published (#897)
- the package examples exercise what their rule judges, and there is one package per kind of step
- the registry help names rules-package among its commands (#897)
- focus every typed subject so a transaction with nothing else said of it is judged (#897)
- the shipped rules load in the wallet's rule library (#897)

### Changed

- eta-reduce the repayment control builders

### Documentation

- specify what is shown of the provider's address
- specify a read that cannot reach the provider saying so in one line
- the guides say what the 0.13.1 wallet prints and does
- keep the observed refusal as it was and give the new line after it
- the demo guide rotates the key, and its figures are the measured ones
- specify the move to the wallet of cardano-wallet-tools 0.13.1
- a report on an unreadable record needs an output that names the input, and an old package carries its old rule (#935)
- which returns the unreadable reports cover, and what can hide a missing refund (#935)
- only a return that owes another than the payer is reported when its amount cannot be checked (#935)
- say whose claim stake is not added up (#935)
- the configuration is found by the registry's token, and what a conviction's payments may be (#935)
- specify that ada this application paid a wallet pays for its next command
- describe the amount and checkpoint refund checks and their limits (#935)
- specify the external journeys fitting a loaded runner
- the identities page names the last commit that changed lean/
- say what the presence of a conviction's refund does not check (#935)
- preprod allows 16,500,000 memory per transaction since epoch 333
- the signer's rules check a return's refund amount and a conviction's checkpoint refund address (#935)
- name where the pending-bundle refusal of a second staging is shown (#927)
- say a preprod run follows the devnet evidence
- state that the guide change builds on pull request 910
- specify status and checkpoint showing the sequence number, the witnesses and the fault bound
- specify declared units within the chain's limits and the final transaction evaluated
- the package notes name the producer of the two returns; the page says what is reported with no input resolved (#929)
- what the payment rule reports with and without the resolved inputs; the package examples of the refund (#929)
- the refund amount waits for reference inputs in the graph (#929)
- the rules require a return's refund at its refund address; its amount waits for the graph (#929)
- the refund a return owes reaches the refund address (#929)
- the signer journey page and its captures move to cwt 0.12.0
- specify the deploy writing its files only when asked
- deploy guides and skill no longer pass --minimum-ada
- the refund a return owes is not yet required at the refund address
- the payee of a return is read from the request, the convictor's output is the repayment whoever is paid, and the checkpoint refund of a conviction is a declared gap (#762)
- specify the KEL reader for the indexed codes of a partial rotation
- two steps are recognised as paying a payee, the owed payment is judged first, and the fixtures say where they come from (#762)
- the declared gap says that its upstream is released and that cwt links the earlier release (#762)
- the declared gap says its upstream release
- the wallet check joins the local overlay from cwt 0.10.0 (#762)
- the signer journey follows cwt 0.10.0, where bundle check reads your overlay (#904)
- the declared gap names its upstream request
- a repayment is owed to one address
- a repayment names the input the step repays
- mark the booking width task done
- say only what the builder shows about the booking's actual width
- specify time refusals that say how long is left, in UTC
- give the deploy guides a booking width that covers signing outside the run
- specify the deploy taking the minimum ADA from the release
- plan a booking width that covers signing outside the run
- mark the deploy guides' tasks done
- make the demo's below-floor step right for both registries
- recompute the demo's amounts for the minimum ADA of its deploy line
- say what a larger fault bound asks for, exactly
- the payment rule reads the repayment datum (#762)
- deploy guides use fault bound 0 and the minimum ADA the deploy accepts
- say why the registry fault bound is 0
- the page says what the exit status and the message of cwt sign mean together (#904)
- plan the deploy guides' fault bound and minimum ADA
- the signer journey says when the key opens, what each example is and which program printed each capture (#904)
- the command check builds cwt 0.9.1
- the captured views live outside the checked docs tree (#904)
- a signer's journey with cwt alone, and two hosted checks of it (#904)
- a signer's journey with cwt alone (#904)
- the payer reaches the rules only when signing
- one rule set package per registry, the payer from the signer's own overlay (#903)
- the cardano-wallet-tools 0.8.0 commit in full
- ckeri's wallet moves to cardano-wallet-tools 0.8.0 (#902)
- the overlay keeps the scripts that may run apart from the credentials that may receive an output
- the signer rules page names cardano-ledger-rdf 0.6.0.0 and cwt 0.6.0
- the overlay names every script the deployment published
- which package to use for which step, the one-transaction check with the wallet, and what the rules are shown
- the identities page names the Lean revision of the donation clause; tasks stamped (#899)
- the signer rules page shows how the wallet runs the package (#897)
- the signer accepts a donation only when it is exactly the dues (#899)
- the rules of issue 897 load in the wallet

### Testing

- the repayment bundle example is a version 1 bundle
- expect the overlay to name the registry's state token and configuration record (#935)
- remove a spec no component compiles
- require every input of a package example to be made by its producers (#935)
- run the journey captures with cwt 0.13.1 (#935)
- the payer's change is not judged, and only the exact repayment counts as a refund or a stake (#935)
- the premint's third signing is on the clock a refusal reads
- the refund is computed from this registry's record, and a claim's stake is not the checkpoint refund (#935)
- the overlay names the registry's state token and its configuration token (#935)
- a return's refund amount and a conviction's checkpoint refund address have their controls (#935)
- the capped booking is the transaction that needs one more than it declares
- a transaction whose margin was brought down to the limit is judged by the units it declares
- a transaction that fits the chain's limits is declared within them, and its final evaluation refuses an under-declared purpose
- the package carries the two returns to one refund address, and the refund with no input resolved is controlled (#929)
- controls for the refund a return owes its refund address (#929)
- a return whose request names a refund address at a script is refused when the refund is paid elsewhere (#762)
- the payment to the convictor is the repayment whoever is paid, a return is paid to the refund address of its request, and the returns carry the datum of the request they spend (#762)
- the owed payment to the convictor is judged before any exemption, the conviction's action is typed, and each result is paired with its output and transaction (#762)
- the declared gap says its upstream release (#762)
- the package check resolves the input an example spends, and a constructor number alone does not name the action (#762)
- the repaid input is resolved at the script its action belongs to, and each result is matched to its message (#762)
- the payment rule reads the repaid input and the convictor's payee (#762)
- judge a deploy with the array definition in effect at the statement
- read every deploy statement of a line and match a fault-bound reason to its value
- check that the guides' registry deploy commands are accepted and use fault bound 0
- a rule set package names no payer; its examples carry a local overlay for theirs (#903)
- the expected scripts of the overlay come from the blueprint and the record, with the attested policies (#897)
- mutant campaign for the donation clause, and a Decidable instance that survives its mutants (#899)

### Maintenance

- open the re-stage on a passed validity window (#927)
- the rule checker comes from cardano-ledger-rdf 0.6.2.0 (#902)

## 0.13.1

### Documentation

- the identities page names the Lean revision of the theorem story census (#765)
- the identities page names the Lean revision of the rotation successor proofs (#765)

## 0.13.0

### Added

- the signer's whole acceptance paying every payee is proved (#757)
- the signer's whole acceptance pays every payee, the payer included (#757)
- the signer's payment reading is proved to be the step's own count (#757)
- the signer reads a payment as an output naming the input it repays (#757)
- the settlement and the claimed conviction's stake return name the checkpoint they repay (#757)
- the composed refund guarantee carries the suspension steps and is proved (#757)
- the suspended machine's payments are paid by outputs naming the checkpoint, and the composed guarantee carries its steps (#757)
- refunds and payouts name the input they repay (partial) (#757)
- a repayment datum is never a request, a configuration record or a checkpoint datum (#757)
- the composed refund guarantee is proved (#757)
- the positive control pays each step exactly what it owes (#757)
- a refund names the input it repays, and each check counts only its own output (#757)
- the model does not give the composed refund guarantee (#757)
- state what one transaction owes an address across all its steps (#757)

### Fixed

- the premium floor is computed for the largest output index of a spent checkpoint (#757)
- every refund, premium, bond and stake payment is paid by an output that names the spent input (#757)
- a repayment datum is no recorded checkpoint, a suspension step reads the datum facts, and the untagged settlement is refused on its own (#757)

### Documentation

- stamp the documents tasks (#757)
- the payer's change and the identifier's registry token in the validators' and the signer's statements (#757)
- what the validators require of a payout, and how the signer's statements read a return and a checkpoint spend (#757)
- a payout is one ada-only output; a refund is the sum of the outputs naming the spent input; the signer's statements sum them (#757)
- the settlement pays the claimant one output; the validators sum the outputs naming the spent input, the builders pay one ada-only output per step and payee (#757)
- the command is ckeri registry return; the signer's two limits are follow-ups of issue 754 (#757)
- a refund and every checkpoint payment arrives as an output of its own naming the input it repays (#757)
- two convictions cannot share a transaction today; the signer's amended payment statements and their limits (#757)
- the Lean model revision after the payer's change control (#757)
- the Lean model revision after the signer's tagged payment (#757)
- the identities page states the script hashes and sizes of the repayment generation with suspension payments (#757)
- the identities page names the Lean revision after the suspension steps (#757)
- regenerate the validator conformance table and the theorem story bindings after the suspension steps (#757)
- regenerate the validator conformance table after the repayment datum (#757)
- the checkpoint and application validators name the repayment datum (#757)
- the model repair and the composed proof are done
- the Lean model revision names the regenerated theorem bindings
- regenerate the theorem story bindings after the repayment datum (#757)
- the Lean model revision names the regenerated conformance table
- regenerate the validator conformance table after the repayment datum (#757)
- the Lean model revision names the restored disjointness law
- the Lean model revision names the proved refund guarantee
- the Lean model revision names the repayment datum
- plan the refund that names the input it repays
- the composed refund guarantee is stated and refuted
- the Lean model revision names the refutation of the composed refund guarantee
- the composed refund statement covers one identifier spent at two registries (#757)
- the Lean model revision names the composed refund statement
- plan the composed refund guarantee for one transaction

### Testing

- each conviction of the pair is checked alone at its own output indexes, and the untagged control removes only the repayment datums (#757)
- two convictions of two deployments are refused by the single marker burn and the shared envelope, not by a payment (#757)
- a conviction, an expired request return and two deployments' convictions are each paid by an output that names the spent input (#757)
- a payment naming the request at the payer's address is not counted toward the refund address (#757)
- the signer mutant campaign is run again on the payment shape; ledger and harness updated (#757)
- a payment naming a request at an address that is no refund address is refused (#757)
- two returns to one address are paid request by request; the signer mutant harness covers the payment shape (#757)
- the hand-built payees of the two-policy advance name the checkpoint they repay (#757)
- the published sizes and the command receipts are those of the generation that tags the suspension payments (#757)
- one output cannot pay the convictor and the refund or the stake (#757)
- the suspension payments must name the checkpoint they repay (#757)
- the published sizes of the application and the checkpoint validator are those of the repayment generation (#757)
- the freeze and deposit mutation controls target the tagged payee, and the deposit token control is tagged (#757)
- the suspension conviction tests keep their helpers; the stake return stays out of the refund by both rules (#757)
- the repayment datum is no checkpoint datum, pending termination or application record (#757)
- payouts of the advance, request and conviction fixtures name the input they repay (#757)
- refunds and payouts must name the input they repay (#757)

## 0.12.0

### Added

- the pins that have no release yet are named, and the docs say what a release is built on
- ckeri --version names the commit it was built from

### Fixed

- the release workflow no longer creates the dev-linux tag

### Documentation

- release coherence tasks done
- the page on releases says which upstream pins are exceptions
- ckeri --version names the commit by how the tree was handed to Nix
- ckeri --version names the commit it was built from
- mandate for release coherence (part of #732)

### Testing

- a release answer without a draft and pre-release flag is no release and no absence
- the pin check reads every tracked lock and cabal file, and a release answer that is no release fails
- the tag check runs the release workflow both when a version tag is pushed and when it is run by hand
- every pinned upstream is a published release or named as having none
- the tag check sees every tag the release machinery can create
- the release machinery creates only version tags
- the release smoke runs the executable the artifact ships
- ckeri --version names the commit it was built from

## 0.11.0

### Added

- the payment rule names the offending output, and a held transaction's altered body must report more
- signer rules for nothing but payments and only the deployment's scripts
- ckeri registry overlay takes the payer's address
- read the booking transaction by the id the request names
- the mutant harness isolates helper failures and tells an evaluation that is false from a proof that breaks
- prove the controls for the datum and the stake credential of a bare payment
- controls for the datum and the stake credential of a bare payment, stated
- prove the controls for the guards the first controls did not reach
- controls for the spent commitment's credential and datum in a reveal and a sweep, stated
- controls for the guards the first controls did not reach, stated
- registry commands read and submit through Singular's ledger provider
- prove the signer's statements, refusals and protection
- state the signer's two statements for every ckeri step

### Fixed

- the signer rules check declares the tools it calls
- the read that finds the registry runs over the provider traced by the command
- the provider a write runs over reports every operation to the command's trace
- the register refusal row reads its start history as frozen
- checkpoint amounts read from the release being checked; the fold counts only its own tokens
- placed outputs hold exactly the step's amounts; checkpoint rows name their witnesses

### Documentation

- the overlay command reaches the provider to find the registry
- the test mapping covers the merge of the signer rules
- mark the provider switch tasks done
- the payment datum rows are tracked in #762
- the held fixtures wait on the amended payment shape
- the payment datum rows wait for the amended payment shape
- stamp the rules, rule-check and docs tasks of the signer statements
- the signer rules page describes the payer's address, the change check and what waits for the graph
- the preprod read parity line covers both sides of the checkpoint generation change
- the behaviour list names Singular 3.1.0 and the passing advance tests
- name the merged-head parity receipts
- the payment rule header lists only the cases the graph cannot judge
- change returns to the payer's full address, as the model defines it
- the decisions for the signer rules of issue 754
- the preprod parity record reads the booking link by id and states the merged head's limit
- registry identities page names the current Lean model revision
- the burn mirror mutant is an equivalent edit
- registry identities page names the current Lean model revision
- the signer's mutant campaigns re-run with each failing declaration isolated, and every kill classified from its evidence
- the behaviour list reads the booking link by the transaction's id
- the mandate pins Singular 3.1.0, which reads a transaction by its id
- the service-text requirement follows Singular's rule for reads and submissions
- the reader rows say which command links and how a refused lookup ends
- the reader row of the exit-code guide gives both outcomes of a provider failure
- the behaviour list's summary lines say what the table shows
- the behaviour list states each command's refusals as the built command gives them
- stamp the statements and proofs tasks of 754
- the behaviour list and the recovery guidance state the exits the built ckeri gives
- registry identities page names the current Lean model revision
- per-guard mutant campaign of the signer's statements, with its harness and results
- list the booking link among the public behaviour changes
- record the preprod read of status and checkpoint before and after the provider switch
- the checkpoint and status pages and the ckeri skill match the provider
- record the signer mutant campaign
- plan ckeri's switch to Singular 3.0.0's ledger provider
- plan the signer statements for every ckeri step

### Testing

- the provider trace of the overlay command names no payer
- the attestation journey writes its overlays with the payer
- the installed readers find the checkpoint of a registry just booked and folded
- a stop after a send keeps the text a service sent out of the output
- incomplete pages, the unpinned network and the booking window are checked against their own cause
- a tip carrying a partial marker is the tip, a tip not given still stops the deployment
- replacement checks keep the partial-answer, observation, wallet and runtime assertions
- registry commands read and submit through Singular's ledger provider

## 0.10.0

### Added

- convict a checkpoint under a claim, returning the stake to the claimant
- build and read the suspension moves of a checkpoint
- suspend a checkpoint on a bonded claim, settle or refute it
- a rule that a transaction burns only the attestation its signer chose
- ckeri registry overlay names a registry's scripts for a rule checker
- read claimed and suspended datums and attest a missing-quorum claim
- prove the statements of the claimed and suspended datums
- state the datums of a claimed and a suspended checkpoint
- prove the guarantees of the suspension with an earlier rotation refuting a claim
- fold the refutation by an earlier confirmed rotation into the suspension machine
- prove the guarantees of a refutation by an earlier confirmed rotation
- state the guarantees of a refutation by an earlier confirmed rotation
- raise the checkpoint minimum to 5 ADA and the minimum tip to 1.5 ADA
- fix the treasury amount of a refuted stake and give the refuter the rest
- prove the refuted stake split guarantees
- split a refuted claim's stake between the refuter and the treasury
- prove the checkpoint suspension guarantees with conviction during a claim
- make the checkpoint suspension part of the checkpoint machine
- convict a claimed checkpoint and return the claim stake

### Fixed

- walk the claim moves in the installed writer and refuse contradictory earlier refutations
- refuse negative numbers in a claimed or suspended datum
- an attestation name with a character outside ASCII is refused
- emit the suspended datum rows as the formatter lays them out
- state what a self-refuting claimant receives against no claim

### Documentation

- the freshness bound is stated in words without theorem names
- the two refutation routes are told apart case by case, the unwilling-controller limit is exact, and the suspension text carries no library, file or theorem names
- state the claim rule as exact statements and remove the published freshness simulator
- the page states the claim rule once, marks the earlier rulings and stories as superseded where they differ, and the simulator says it plays the earlier rule
- a claim names any later signed rotation, an earlier rotation refutes it, the refuted stake is split, with the release values and the limits
- the seven days are the wait before a claim settles, a claim may name any later signed rotation, and the lift posts the freeze bond again
- state the new generation of the checkpoint and that older registries are not served
- state the moved Lean revision identity
- every task of the signer's rule checking is done
- a burn is checked as one transaction, and a bundle with more is refused
- how a signer checks a transaction before signing it
- the order of the overlay's entities is not part of its contract
- a refusal of the overlay command ends with the client refusal's status
- the overlay settings carry the trace request like the other commands
- state the moved change policy, checkpoint validator and Lean revision identities
- say how each refusal of the overlay command is printed
- the overlay is written in the Turtle form
- plan the signer's rule checking for ckeri transactions
- state the Lean model revision of the isolated transition rows
- state the Lean model revision of the datum vectors
- state the Lean model revision of the datum proofs
- state the Lean model revision of the added transition rows
- state the Lean model revision of the claimed and suspended datums
- state the Lean model revision of the ledger correction
- correct the row count and one mutant entry in the suspension ledger
- state the Lean model revision of the earlier-rotation refutation
- state what the release terms fix and when a claim may settle
- state the Lean model revision of the transition rows
- state the Lean model revision of the treasury amount
- state the Lean model revision of the refuted stake split
- state the Lean model revision of the suspension proofs

### Testing

- bind the booking journeys' deposit assertion to the registry's initial floor
- thread each step's successor into the next step of the generated histories of claims
- drop an unused language pragma from the protected refutation spec
- evaluate the refutation of an open claim on the protected scripts
- conserve the lovelace of a checkpoint across generated histories of claims, through the builders
- the lift attempt keeps the ordinary successor, the freeze of a claimed checkpoint runs on an empty pool and names the two scripts that refuse it, and two more consumer reads
- refusals of a lift, a freeze and a settlement on the wrong state, consumer reads at every state, and the conviction under a claim on a protected registry
- rotations of the checkpoint stories on a protected registry carry the configuration input and the receipts they hold
- refuse to plan the earlier refutation of a claim by a rotation at the checkpoint's own sequence number
- attribute each refusal of the suspension journeys to the one script that makes it
- journeys of the suspension of a checkpoint on a bonded claim
- open the claim at the event the checkpoint already sits at
- present the claimed event in the rotation row that reuses keys, and refuse an empty policy coverage
- run each policy-decided suspension row on the policy that decides it
- run the rows the policies decide on the policies, and the signed deposit
- expect the claim policy's size in the signed publication sizes
- assert the reader's own refusal of a pending live record
- a character outside ASCII in an attestation name is refused
- the devnet journey runs the rule over bytes, whatever the locale
- keep the hand-written joint tests above the generated cases
- overlay checks follow each name to its identifier and refuse an unread overlay
- count the claim policy's applied artifact in the script census
- count the claim policy's checkpoint version use in the script census
- ckeri registry overlay and the attestation burn rule, not yet there
- isolate the strict interval, signature and commitment of the earlier refutation in the transition rows
- export vectors of the claimed and suspended datums with their fresh comparison
- export transition rows for the strict interval and the actions after settlement
- export the suspended checkpoint's transition rows

### Maintenance

- regenerate the validator conformance fingerprint and theorem stories


### Breaking Changes

- a registry created before this change is not served: the checkpoint's live datum gains a claimed form and a suspended form, the checkpoint validator and the change policy are new, and a registry deploys one more script, the claim policy; register new registries instead of reusing the old ones (#734)
- a checkpoint can be suspended on a bonded claim that the authentic rotation after its establishment lacks the outgoing quorum: the claim posts a stake of 22 ADA and may name any later signed rotation that opens the checkpoint's commitment (there is no immediate-predecessor check); the seven days are the wait before a claim can settle, during which the claimed rotation or an earlier one refutes it, not a lock on the checkpoint; a refuted claim donates 13.2 ADA of its stake to the treasury and pays the refuter the rest; a settled claim pays the claimant the bond and the stake; every consumer refuses a suspended checkpoint until the quorum receipts lift it, and the lift posts the freeze bond again (#734)
- the checkpoint minimum is 5 ADA and the minimum tip 1.5 ADA

## 0.9.0

### Breaking Changes

- ckeri moves to Singular 2.0.0 and the shared wallet settings. Every command reads the network, the Koios provider, the signing key and the vault only from `--koios-url`, `--koios-token-file`, `--network-magic`, `--network-time`, `--signing-key`, `--signing-key-vault`, the `CWT_*` variables or the wallet configuration file. A removed name that is still present is refused by name, with the setting that replaces it, before any network or signing step
- these environment variables of 0.8.0 are removed: `CKERI_KOIOS_URL`, `CKERI_KOIOS_TOKEN_FILE`, `CKERI_NETWORK_MAGIC` and `CKERI_NETWORK_TIME` (read by `ckeri status` and `ckeri checkpoint`); `SINGULAR_KOIOS_URL`, `SINGULAR_KOIOS_TOKEN_FILE`, `SINGULAR_NETWORK_MAGIC` and `SINGULAR_NETWORK_TIME` (read by every command); `SINGULAR_VAULT` (read by the registry and attestation commands that sign, not by `ckeri status`, `ckeri checkpoint` or `ckeri attestation read`); and `SINGULAR_PASSPHRASE` (read by the same commands, to open a vault on a development network only)
- these settings are removed from the two configuration files: the keys `koios-url`, `koios-token-file`, `network-magic` and `network-time` of the file `--config-file` names (read by `ckeri status` and `ckeri checkpoint`); the same four keys of `singular.json` (read by every command); and the key `vault` of `singular.json` (read by the registry and attestation commands that sign, not by `ckeri status`, `ckeri checkpoint` or `ckeri attestation read`). Their replacements are the keys of the wallet configuration file
- the flags `--wallet-skey` and `--vault` of the registry and attestation commands that sign are removed, in favour of `--signing-key` and `--signing-key-vault`
- `ckeri status` and `ckeri checkpoint` no longer default to the Koios of preprod and the network magic 1: the provider and the network are given, as for every other command
- a bundle that a `ckeri` command staged is signed and submitted with `ckeri wallet sign` and `ckeri wallet submit`, not with `singular submit`

### Added

- `ckeri wallet`: the command tree of cardano-wallet-tools 0.2.0 (`send`, `sign`, `submit` and the rest), mounted unchanged, with the help, the exit statuses and the settings of the library
- `ckeri --version` names the release and the commit of the wallet library beside ckeri's own

### Documentation

- the wallet page of the documentation is the mounted tree's own, generated from the built program; the runbooks and the `ckeri` skill name `ckeri wallet sign` and `ckeri wallet submit`
- the preprod record of a payment made with `ckeri wallet send`, `sign` and `submit`: transaction `559f8b4d4778bf6d0ae35da40c1c163ede90dfccefa8a12cddd6c7e8b777d7d1`

## 0.8.0

### Added

- ckeri attestation mint, read and burn, and a publication that reports only what it saw (#731)
- ckeri attestation publish puts the policy on a chain as a reference script (#731)
- the example consumer of the attestation in the test release (#731)
- the transaction builders of the attestation, from replies, the provider's query and the policy's reference script (#731)
- thresholds as keripy writes them, the last valid instant, a total codec (#731)
- the attestation minting policy, in Haskell (#731)
- the attestation minting policy, in Aiken (#731)
- read keripy key-state replies and assemble a transaction's replies (#731)
- prove checkpoint suspension and value conservation (#734)
- the consumer's freshness check, Haskell and Aiken (#731)
- state checkpoint suspension and its value flows (#734)
- token name of an attestation, Haskell and Aiken (#731)
- the page gate, its self-test and the gate runner (#725)
- the freshness page, its build and the page self-test (#725)
- mutants of the freshness core, selftests and further stories (#725)
- scenario gate, pinned stories and the freshness theorem rows (#725)
- theorem rows for every declaration of the freshness goals (#725)
- transcribe the freshness machine, replay the Lean corpus (#725)
- state the private attestation over the replies the mint receives (#725)
- bind the private attestation to its counted replies; statement-killing mutants (#725)
- order every observation and run the freshness mutants (#725)
- repair the freshness statements after review (#725)
- the suspender's stake is held in the checkpoint (#725)
- the superseded mechanism is a suspension paid with the freeze bond (#725)
- a superseded conviction is revived by the quorum receipts (#725)
- the controller refutes a false claim when the endpoint is down (#725)
- an open superseded claim retires the checkpoint's keys (#725)
- the superseded conviction is a bonded, refutable claim (#725)
- joint confirmation on advance and the superseded conviction (#725)
- witnesses that lag, and a mint that attests only a right checkpoint (#725)
- state checkpoint freshness (#725)

### Fixed

- a Koios request limit is still said in plain words under Singular v1.2.0
- the identities page publishes the freshness policy of the registries ckeri creates, derived by the function the journey checks the published id against (#731)
- every refusal of the four commands carries the model's name, and one burn removes one unit (#731)
- a publication that settled without an output for its script is not reported as one that was refused before any transaction (#731)
- the burn is valid until the node's end, as every body of a bundle for an external signer must be (#731)
- read prints the next-key digests as hexadecimal and anything that is not text as hexadecimal (#731)
- a burn of no name is refused in the builder's error channel, one old attestation is read under two windows on the devnet, the census counts the policy's one application (#731)
- the example consumer hashes the datum as it reads it, and one attestation is judged by two windows (#731)
- repair the three residuals of the fifth audit (#725)
- the control of the first audit supplies what the clause check now reads
- repair the freshness simulator after the fourth independent audit (#725)
- the control of the second audit reads the note beside a clause
- repair the freshness simulator after the third independent audit (#725)
- long numbers stay in their boxes, the page no longer says moves need only public data (#725)
- the whole node and the whole actor of the page are click targets (#725)
- repair the freshness simulator after the second independent audit (#725)
- the words about a move past the exact domain go with the next move; the gate checks them (#725)
- repair the freshness simulator after the independent audit (#725)
- freshness mutant ledger credits only discriminating probes (#725)

### Documentation

- the preprod record states what each transaction spends, mints and creates as the provider reports it (#731)
- the preprod record says which steps the run covers, that the replies' signatures were checked by the command and on chain, and what each statement rests on (#731)
- the preprod record of the freshness attestation, from the witnesses' replies to a burnt token, with every transaction, what it shows and what the run does not show (#731)
- the pages say what becomes of every other asset of a burnt output, that minting has no age limit on the replies, and that the lender's contract is the lender's (#731)
- the pages state the advance, not the rotation, no age limit on mint, the model's refusal names, the single-unit burn, and the check of each claim (#731)
- the user's page, the design page and the ckeri skill learn the four commands (#731)
- the run is named by the commit it executed at, and the oracle rows that reach the builders, stop at the codec or are left to the policy's tests are counted (#731)
- the consumer hashes the datum as read, one attestation under two windows (#731)
- the transaction builders, the example consumer, the facts datum and the measured size of the mint transaction (#731)
- the costs and counts of the minting policy as one run at a named commit produced them (#731)
- the narrower checkpoint premise, the termination interval refused, the measured cost without a transaction-size claim (#731)
- the minting policy, its declared choices, the premise it relies on and its measured cost (#731)
- say which check establishes each claim, and what is left to the minting policy (#731)
- record the Lean source census revision (#734)
- bind registry identities to the suspension proofs (#734)
- technical choices and the consumer check library (#731)
- the Lean model revision after the interact ledger row (#725)
- the interact row credits only the reused-digest edit (#725)
- the Lean model revision after the ledger correction (#725)
- the Lean model revision of the proved freshness model (#725)
- freshness proved; inventory gate, simulator in the docs (#725)
- the clarity record and the readme of the freshness simulator (#725)
- T30's mutant attribution (#725)
- a false claim profits only if unrefuted before settlement, and the Lean revision (#725)
- refutation runs until settlement, and the Lean revision (#725)
- ruling R19, the order of observations, and the Lean revision (#725)
- the freshness design after review, and the Lean revision (#725)
- ruling R18, the suspension's stake, and the Lean revision (#725)
- rulings R15 to R17, the suspension, and the Lean revision (#725)
- ruling R15, rollback of a superseded conviction, and the Lean revision (#725)
- ruling R14 on the cost of a false conviction, and the Lean revision (#725)
- ruling R13 on refusing retired keys at once, and the Lean revision (#725)
- ruling R12 on the superseded conviction, and the Lean revision (#725)
- convict a checkpoint superseded by an authentic rotation (#725)
- ruling R11 on checkpoint freshness, and the Lean revision (#725)
- rulings R9 and R10 on checkpoint freshness, and the Lean revision (#725)
- the checkpoint freshness design and the Lean revision (#725)

### Testing

- the Koios URL checks watch a loopback server for the path they asked for
- the Singular session stubs answer the referenced-outputs read
- the declared version-shaped names include the attestation record's schema version and the codec error the commands name in words (#731)
- the journey judges the published policy against the release and reads every fact the read promises (#731)
- the commands publish, mint, read and burn, behaviour absent (#731)
- the count of oracle rows that reach the transaction layer, stop at the codec or are left to the policy's own row tests is asserted (#731)
- the replies of every witness fail at their position against the successor, the control that the stale case isolates the state clause (#731)
- the stale-state control reads one signed stream against both checkpoints (#731)
- the stale-state mint isolates the state clause, the lookup refusals isolate asset, datum and quantity, the consumer tests run in a hosted job (#731)
- the attestation builders, the example consumer and the devnet journey, behaviour absent (#731)
- the redeemer bytes of the budget rows are asserted (#731)
- classify the freshness attestation policy in the blueprint census (#731)
- every mint row through the handler, real thresholds, the last valid instant (#731)
- format and lint the generated mint vectors and their specs (#731)
- carry every projected oracle cell, burns included, and give the Haskell policy the token quantities (#731)
- the attestation minting policy against the oracle and the real replies (#731)
- a pending checkpoint names no facts, whatever the empty key sets look like (#731)
- a pending checkpoint names no facts (#731)
- the generated Haskell vectors satisfy hlint (#731)
- host the vector check, pin the wallet's token and count (#731)
- every way of not naming the checkpoint or the latest event (#731)
- consumer check and token-name contract, behaviour absent (#731)

### Maintenance

- refresh the Lake file digest for consumer checks (#734)
- bind the checkpoint suspension source in the story census (#734)

## 0.7.0

### Breaking Changes

- a registry created before 0.7.0 is not read: the state script of every registry is now the one parameterless state script of Singular design E, and the observer-era derivations and the two historical blueprints are gone; a registry of an earlier design, including the one of the 9 December 2026 demonstration, is read with the demonstration shell of the `demo-2026-12-09` tag
- remove the first deployment's commands from ckeri: `ckeri list`, `ckeri payer`, `ckeri board` and `ckeri manifest` no longer exist; what remains is `ckeri status`, `ckeri checkpoint` and `ckeri registry deploy | register | fold | return | advance`
- remove the first deployment's write side
- remove the follower, the indexer and the query server
- remove the endpoint board's read side

### Added

- bind an inception's configuration traits as signed (#715)
- register events over 1,024 bytes through chunk certificates in ckeri (#706)
- the genesis mints the locator beside the state token and the registry is read by asset
- the off-chain names the state token from the seed and the application
- certify BLAKE3 chunks and raise the event bound to 2,048 bytes (#706)
- the demonstration shell is entered with nix shell; the nix develop entry of the same package still works
- the application opens its registry from the seed on the single state script
- application vector rows carry the stake credential and the creation count
- compute BLAKE3 chunk values and tree roots in Aiken
- state that no datum is both a request and a record, and bind the reader to the opening
- model registry creation under Singular design E
- the conviction predicate of the model, in the on-chain library (#573). No validator calls it yet: the conviction of 0.7.0 still compares the rival with the spent checkpoint.
  - the rival predicate follows the corrected rotation rule
  - a rival rotation is bound to the canonical fields of its signed event
  - a rival rotation is opened from its exact signed bytes and its own SAID
  - a rival rotation is valid against the previous commitments under its own rules
  - refuse a negative weight in a conviction rule
  - judge nested weight groups in the conviction predicate

### Fixed

- run the mutation controls' pseudo-terminal through a shell the harness resolves (#573)
- the UTF-8 sequence reader of the event decoder derives the continuation ranges from the lead byte, so the booking attestation is 332 bytes smaller and its publication keeps 312 bytes under the transaction size limit
- stage every dependency of onchain/ so the mutation controls compile without a download (#573)
- the demo shell check edits the blueprint with perl, which its hosted step has, instead of jq, which it has not
- the registry genesis of the checkpoint journeys reads the configuration record at output 2, after the state and the locator
- the demo shell check reads the default blueprint of the packaged ckeri by any absolute path, so its control that points the default at another blueprint's file can fail
- the foreign-locator guard derives each application on its own, so a blueprint without the joint-witness validators still refuses a locator of another application before any configuration read
- the request limit is recognised in the reason of the client failure, not in a body it quotes (#717)
- the deployment examples, the census classification and the golden receipts follow the certificate publication; the derived identities page carries the Lean revision of the merge
- a deployment that stopped before it sent anything says that nothing was submitted or spent (#717)
- an acquisition that fails on a different network or at an unsupported point is the provider being down (#717)
- a read the provider refused because of its request limit is said so in plain words (#717)
- the derivation refuses a locator of another application before it reads any configuration
- the derivation reads the state output as Singular's reader does, and refuses a state answer without its inline root; the control of the demo shell check names another blueprint's file
- the control of the demo shell check changes the default blueprint of the packaged ckeri, which is where the package takes it from
- the demo shell check's other blueprint is the current one without the booking attestation validators, which the command refuses by name
- the derivation journey keeps the name of the state reader it calls, and the demo checks name the link of the packaged ckeri they remove
- the derivation reads the state output the state token is in now, by asset, so that it points at the folded state after a fold; the configuration's quantity guard has an example of its own; the booking helpers use the terms of their world
- list the staged write line in the Koios confinement list (#706)
- the standalone census judges the current blueprint: its wrapper takes the blueprint it is given, its projection holds the groups the derivation needs, and the application sites are the eight that remain
- the list of Koios places drops the history read the derivation no longer makes
- the pins check refuses a Haskell commit that does not contain the aiken-lean commit now that both pins are one commit
- format, lints, the step counts of the deploy journeys and the guide
- the controls of the demo entry checks fail for the reason they name
- the demo bash does not read /etc/bashrc when standard input is a socket
- control copies of the demo shell check are verified without cmp
- the help of a registry command names the trace level it applies on a terminal
- the help of a registry command lists the trace flags its reader accepts
- ckeri says what it does, and its blueprint note names no command that does not exist
- ckeri registry answers a request for help or for the version before it reads any source, and declares the version of the package
- ckeri registry gives the trace flags and SINGULAR_LOG to the tracing its commands run with
- the vendored-theorem check names its files
- a history that could hold the opening and cannot be read is an outage, and the read commands keep their words for it
- the writer of a checkpoint is recovered from a proof history that is served although another is not
- the deploy-routes journey requires the bundle check's reads of outputs
- the derivation re-checks the live template's datum, and the missing-index control goes through the provider
- backend-check refuses a command-surface run that ran nothing
- put keri-event-log on the query-algebra check's GHC search path
- drop the removed status backend from the close transcript check

### Changed

- ckeri depends on the design E release of Singular, and builds its registry on Singular's code: the state datum, the state policy and address, the state token, active and configuration token names, the registry identity, the leaves and the empty root, the redeemers of the state spend and of the state policy, the approval names of a registration and of a termination in the end-to-end builders, the inline datum and Data encodings, script hashes and the hexadecimal rendering of bytes; a seed no output can be is refused by name
- one creation per registry follows from the configuration token minted once
- every refusal of a registry command leaves as Singular's receipt, and receipt fields are made from typed pairs
- ckeri holds no fold of its own: delete the fold builder, the fold command flow, the key snapshot and what only they reached
- leave every transaction through Singular's write path; delete ckeri's own sign-submit-observe loop, submission and settlement, and the node socket runtime
- check staged bundles with singular bundle-check, delete the bundle inspector
- run the return, advance and deploy commands over the write they are given
- say the provider's words once, and delete the node's
- derive a registry from the first block of its token's history, not from a transaction body
- read the tip, the parameters, the window, exact references and the outputs at an address through the provider's session, one output query per reference, chained over a staged run
- check the address of every row the provider returns, before the staged view
- break ties of equal amounts in the spending order by output reference
- settle a transaction with no placeable validity end as Singular's confirmation does, and say so in the settlement description
- the session reads are named for what they are, and the Koios list holds only construction, settings and what waits on a node session
- say the remote provider, not Koios, where prose does not concern Koios
- delete the Koios query interpreter, the reward-account read and the line-printing bodies of the registry commands, which nothing used
- move the CESR primitives and the KERI event stream and field parsing into a keri-event-log package, and the threshold readers of KEL into their own module
- reorganise the registry, command, transaction and read modules under Registry.* and Koios.*; the registry's transaction builders leave the deployment library for registry-builders, which the end-to-end terms depend on
- drop the language pragmas, imports and lint findings that the moves left

### Documentation

- describe what 0.7.0 does, and mark every other page as a plan or as history
- specify registering inceptions that declare configuration traits (#715)
- specify multi-chunk premint and the 2,048-byte event bound (#706)
- give the preprod cost of every transaction of registering events over 1,024 bytes (#706)
- record the preprod runs of registering events over 1,024 bytes (#706)
- a registry created before design E is read with the tag's own demo shell; the entry on the default branch does not read it
- record the contracts design E removes and changes
- the identities page carries the hashes the derivation gives under the state script of the release and after each merge, the source fingerprint of the merged tree, and the Lean model revision of each change (#573, #706, #715)
- name the bounds of the fold theorem in its statement story
- record the decoder disjointness of the interpretation
- regenerate the story census, bindings and conformance table
- enter the demo with nix shell, and give the per-command demo entry in full in AGENTS.md
- state what ckeri status refuses without a registry, and keep only the registry read in the status page
- remove the user pages of the removed commands, and drop the removed ckeri payer from step 1's funds check
- say which refusals before the writer give a receipt, and when a registry command prints a receipt
- leave the status-backends and preprod-deployment pages as they were
- restore the local-tier closure comment
- state the precedence of the read commands' settings as it is, and correct the board-write, token and demo wording
- drop internal tracking identifiers and internal wording from the comments of the library, command line, generator, deployment, chain queries and package files; list the demo shell's eleven programs
- module comments of the registry commands, the node runtime, the snapshot and the board commands describe the code as it is
- correct statements the code contradicts in the user pages
- say the registry commands have no help text, and correct the journey page references
- the case of a provider's request limit: never a blind retry
- the method of the reference-input margin measurement (#699): its opening, the protected registry's moves (four references today), and reading the outcome from the summary line, never from the exit status, with the tool checks one per line
- step 1 accepts the funder's confirmation in place of the explorer, and shows how to see that the faucet's funds arrived
- name the commands that print the mainnet line; say which clock the early return uses
- step 0 checks the folder after cd
- the fold without --pending may list other registries' requests as refused
- booking invests in the checkpoint; the demo books with a pool for ten rotations
- AGENTS.md, five design pages and the application prose say the application validates at booking, whether the controller or a benefactor books
- the constitution, version 2.3.0, is consistent on the benefactor, the consumer rule and principle XIV: it gives the reason the benefactor role exists, calls a booking by someone other than the controller a benefactor's payment, names the registries that enforce principle XIV, and states that the deposit deters squatting without an owner close
- the index offers only the commands the built ckeri has, and AGENTS.md names no deleted branch
- the skill pages name the keys of singular.json, and config.md says what it holds

### Testing

- the size gate reads the protected change policy without a partial pattern
- the size gate measures the scripts of a protected registry too, lists each script's signed size and margin, and stops at its change policy once a change brings it within the margin
- a signed publication stays 128 bytes under the transaction size limit, so a small change to a script fails here and not at a deployment
- print the compiler's own words when a mutation copy does not compile (#573)
- the golden receipts of the registry commands follow the merged application
- mutation controls for the group branches and the negative weights of the conviction predicate (#573)
- the deployments that do not begin name the steps of their blueprint
- the two rival label tests assert the opener's declared limit (#573)
- a server failure whose body quotes the request limit is not said to be one (#717)
- refuse every read at the first read of a command in the provider refusal examples (#717)
- deploy, wallet-only reads and the proof of a send in the provider refusal examples (#717)
- provider refusals before any submission end every registry command as node-unavailable (#717)
- pin the conviction rows to main and add group-aware rows from the model (#573)
- the fold that also spends a configuration record is refused at the request's spend, the explicit branch of the application's spend
- the edited blueprint of the derivation examples is written as bytes, so that a locale without UTF-8 can write it
- the Koios reads spec no longer imports the history types
- read the oversized event's refusal from the receipt it prints (#706)
- the full-handover journey names what it reads of the registry by asset
- write the golden receipts again for the certificate policy and the measured units (#706)
- the census, the arity and the boundary specs run over the current blueprint; the fold that also spends the locator and the devnet read through Singular's reader
- the genesis, the configuration record and the registry derivation under the state script of the release
- the consumer identity rows of the application-aware registry names
- no document gives the new demo entry without --command
- the help of a registry command states the level it traces at on a terminal, and the trace settings of the variables and the file are pinned
- the compatibility interface reads the registry the seed and the application open
- the help of a registry command lists every flag its reader accepts
- a help request is shown to open no configuration file, and a trace file is shown to hold the command's events
- ckeri registry honours its help, version, trace flags and SINGULAR_LOG, and ckeri --help says what the program does
- a full valid fold beside the locator, and two records minting two tokens
- the application's creation, spend and consumer naming under design E
- measure BLAKE3 chunk and tree costs against reference values
- evaluate each rejected input as an Aiken assertion
- cover BLAKE3 chunk trees and the GLEIF Root inception
- execute the design E creation rows on concrete fixtures
- regenerate the consumer corpus and Lean vectors for design E
- state the design E registry creation rows in the Lean model
- a proof history that cannot be read is an outage whatever another history shows, and the read commands say a history outage as they did
- a history of a hash proof the booking spends that the provider cannot serve does not refuse the advance while another proof's history opens the event
- the registry vault fold journey reads the sentence about what was spent from its field of the receipt
- what a command printed is read as UTF-8 whatever the locale of the reading process
- a staged register run and an advance whose history cannot be read are asserted as node-unavailable
- every refusal of a registry command leaves as Singular's receipt, with golden receipts for the five commands
- a transaction id of 33 bytes is refused as a seed, one of 32 bytes accepted
- remove an eta expansion the linter reports in the seed examples
- record the bytes of the hexadecimal rendering in a refusal, and of several state policies
- record the bytes of the registry's encoders, and hold Singular's encoders to them
- name the command that made each transaction in the command dump
- write the installed commands' transactions in full, and run the fold and advance commands through their entry points
- restore the three fold examples the move to Singular's fold dropped
- build the fold group, the shape of the fold and the readback on Singular's fold transaction
- fold through Singular's fold in the specs that fold, with one helper over an in-memory session
- pin the stale-fold refusal to the registry state input, with the same fold over the current state as its control
- keep the deployment stops and the stale-fold refusal asserted on the shipped write path
- measure the margins of a rotation and a freeze with one more reference input (#699): submit the heaviest variant that fits, take the largest rotation whose final body fits, state the generic shape's added units and cutoff, fix the order of the transaction ids the scripts read so a rerun measures the same transactions, and name each example of the measurement in the exclusion list
- give the historical deploy of the spelling journey a settle of its own
- assert a deployment that completes, and the ledger refusal of a write
- drive the provider, validity end, vault signing, deploy, signer, advance, derivation, legacy record, register, return, fold and command dump specs through the shipped body
- the non-empty genesis neighbour is a well-formed state datum
- evaluate the genesis of a registry and the endpoint-board transactions by the ledger
- the early return differs from the accepted one in the interval start only
- the register recipe pins the deployed blueprint for the identity
- evaluate the return of a booked request by the ledger
- split the end-to-end checkpoint builder module and LocalWritePathSpec by concern
- move the source census and the identity emission out of deployment-tests
- share the fixtures that several specs wrote out in full, and drop the NumericUnderscores pragma they left unused
- refusals are asserted by their reason
- delete the check of comment wording in LocalWritePathSpec
- the interface example of the signed-event binding asserts the four variants the decoder returns from signed bytes alone
- remove transaction-build-sign-tests, which only repeats other suites
- the 22 signing masks of the model's thresholds export run through the signing rule
- a negative receipt threshold over the empty witness set, and the harness list under the corrected rule
- the conviction tests follow the corrected rotation rule of the model
- the rival refuses the keripy threshold [3/2, 1/2] wherever it reads a threshold, with [1/2, 1/2] as the control, and the rival label tests regenerate from retained rows
- two rivals that keripy persisted on their own are opened as rivals
- every value a rival consumes is bound to its canonical field of the signed event
- a rival rotation is opened from its exact signed bytes
- the previous quorum follows the signer, and the mutation claims name what they exercise
- a conviction rival is judged against the previous commitments under its own rules

### Maintenance

- pin Singular to the design E release, 9607477bd9f70a24d04d847bb428f80e3c19f13b, in the Haskell, Aiken and Lean builds; it carries singular bundle-check
- CI, build and style changes are not listed

## 0.6.0

### Added

- the advance summary shows the output it spent, the fold summary the requests it folded and skipped
- demo-settings writes singular.json from typed flags, ls and cat are in the shell, and every command the runbook types inside it must be one the shell holds
- the writes end through the summary with the keys a person keeps
- the skill check reads the kli commands and flags the runbook names, from the demo shell's own kli
- kli of keripy 1.3.5 in the demo shell, with the preprod witness pool named once and the passcode asked at a hidden prompt

### Fixed

- a refused booking keeps what its premint settled at the top of the receipt
- a booking refused after its window keeps the fields it planned under expected
- demo-settings creates singular.json exclusively, so nothing that exists is overwritten at the moment of writing
- kli init of the shell loads the three witness introductions, from an empty home
- the Singular sources are read only for checkpoint and status
- the shell's blueprint is the last resort only for a line that names a registry
- checkpoint and status read the settings the registry commands read, from one singular.json
- the passcode of kli is handed to keripy in the process after the command line is parsed, never through the argument list
- on a terminal the commands show each transaction as it is built, signed, submitted and confirmed
- the demo shell names the current build's blueprint
- the registry commands ask for the vault passphrase at the terminal, show their progress there, and take the blueprint from the environment

### Documentation

- step 4 says the deadline is shown by the booking's summary, as the other steps now say
- the recovery of a failed inception ends with the export of the new alias, and steps 5 and 6 are sent together
- long values are pasted, each in a code block of its own, the entry line included
- only a success receipt names a request, and what step 4 can say of a booking that may not have landed
- step 3 shows the export file with ls, which the shell now holds
- the settings file is written by demo-settings, with no editor and no heredoc
- step 0 says where the organisers' written go comes from and when it is needed
- the deploy line is the preprod one, and every wait of a booking or a fold follows its terms
- step 3 shows kli init resolving the three witnesses, and the recovery when kli incept finds no endpoint for a witness
- the demo runbook reads the summary the writes end with
- the legacy settings of checkpoint and status are said once, as kept, and step 11 states only what was observed
- checkpoint and status read singular.json, so the settings page loses its limit and step 11 of the runbook is the short line
- the setup says which lines each way of working runs, and every wait comes from the registry's own terms
- the per-command form names the project folder, the witness count is tied to the threshold, and a person given a registry skips the deploy
- the funding step gives the amounts each wallet lost over a measured local journey
- the settings page names the Singular commands it means, and the runbook says its commands are typed at a terminal
- the checkpoint read in the runbook waits for the settings change of ckeri checkpoint, and no typed command holds a store path
- the demo from an empty home on preprod, one command per step, with one settings file
- a recorded rehearsal of the registration demonstration
- the lessons of the third registration rehearsal

### Testing

- the refused booking's result keys are under expected, what the premint settled stays at the top
- a booking refused after its window was formed carries none of a booking's result keys at the top of its receipt
- the commands the runbook types inside the shell are read from its sentences as well as its blocks, and a lookup that could not run fails
- the keys each write names for its summary are the runbook's and the receipt's own
- with standard output a terminal the receipt is a summary and a file
- a command outside checkpoint, status and the registry commands answers as it does with no file, whatever singular.json or SINGULAR_CONFIG holds
- CKERI_BLUEPRINT, which the packaged command always sets, does not turn a read of the first deployment into a registry read
- a legacy YAML file or CKERI_KOIOS_URL alone still gives checkpoint and status their koios URL (S3 kept working)
- the examples of #661 run the built ckeri checkpoint and status, and every failure says what the command printed
- checkpoint and status read the settings the registry commands read, and one singular.json serves every command
- the terminal examples run a program through runUnderTerminal, a name the version-remnant census does not read as an applier
- no screen reaches the framework, and each run captures its own streams
- the built command at a terminal, and the blueprint from the environment

### Maintenance

- pin Singular to 7d2baa05 (a wait that gave up ends as a timeout receipt, a receipt at a terminal is a summary)
- pin Singular to 507f23dc (each transaction of a vault run is shown)

## 0.5.0

### Added

- a qualified read is verified only when every link holds and the live output holds the token
- link a checkpoint only when its output holds the identifier's registry-bound token
- print the fold's chain point and the checkpoint's token
- say that no request can be folded when every request found is refused
- refuse a deposit under the registry's floor before anything is staged
- remove the historical V1 commands deploy, register, advance, freeze and top-up
- registry fold finds the booked request on the chain when none is named
- play protected handovers with the creator’s exact bound
- replay protected exports and bind verification to the installed writer
- enforce the deployment witness bound on connected histories
- bind new registry deployments to the creator’s witness fault bound
- read the witness policy from the authenticated registry record (#629)
- record the witness fault bound at registry creation (#629)
- require the spent witness quorum for protected advances (#629)
- enforce witnessed inception at protected booking (#629)
- qualify registry histories under a fixed witness fault bound
- require joint witness confirmation for registry rotations
- registry commands parse --bundle FILE (GREEN)
- each generation has its own identities, the generation is the record's, a rotation declares its next rule as an inception does
- a weight may be a group of keys, with vectors and nested threshold rows
- the reader of a rotation body takes text that is well-formed UTF-8
- the datum of a booking keeps the signed numerator and denominator of the future weights, and the codec reads them back
- the future declaration of an inception follows the model's fitsNextKeys, by rational value
- ckeri status and ckeri checkpoint read the rebuilt registry by the identifier as signed
- the checkpoint of a booked identifier read back through a ledger provider, with its evidence chain
- the booked identifier and current keys keep their signed qualified spelling; model-admitted empty and zero futures; one construction path for fixtures
- offset-free registration evidence, one decoder-based construction path
- one string syntax at the top level and in the anchors
- the decoder reads a complete event object and its anchor array
- the prefix binding of an inception, and the anchors of a decoded event
- the bytes-only decoder of KERI establishment events, with the own SAID by prefix kind
- the consumer vectors project the model's schema version 2, and the conformance table is regenerated
- the batch donates the registration costs to the treasury
- the fold, return, booking and genesis return the excess collateral at the final fee
- fund and collateralise from one ada-only output, as Singular does
- fold named requests from public history, with no state file
- the KERI application for Singular's fold
- replay the registry's state from public history
- book, fold, return and burn against the attested booking
- a registration is validated when it is booked, and the fold reads nothing of KERI's
- read evidence tokens from observed mint fields
- ckeri registry deploy, register and return run through Koios
- require evidence attestations in the checkpoint transaction mint
- compare signed rivals against their carried predecessor
- the reader answers a status from established evidence
- the observation agrees exactly with the bookings, and the datum is read as the codec reads it
- the reader recognises a booked termination request
- replay the committed rival through checkpoint retirement
- trace a terminal fold to its checkpoint conviction
- replay the economic conviction and its pending output
- trace the booked observation to its producing conviction
- derive pending economic custody from the observed conviction
- bind the conviction comparison to the authenticated writer
- judge checkpoint conviction by the committed rival and spent tip
- replay the native termination booking receipt
- retain the pending input in economic bookings
- prove the live writer matches the consumed checkpoint position
- read the native checkpoint position from the termination mint
- the booking envelope encoder and the identities of the booking model
- trace a pending checkpoint to its conviction in the same history
- a registration is validated when it is booked
- compare a decoded rival with the spent checkpoint keys
- a signed transaction is handed to Koios, resent only as the same bytes when no answer came
- the registry commands sign with a Singular wallet vault
- a conviction's commitment names the identifier, the deployment and the key state
- the registry simulator asks for the inception evidence at the booking
- the application vectors encode the booking's checks
- a registration is validated when it is booked; a fold delivers what was approved
- the Koios instance decides settlement by the transaction's first output
- the associated system shows what a reader answers
- vectors of the reader's status, with their check
- state what a reader answers about an identifier
- ckeri registry return pays a request back after its deadline, and a short deposit is refused at the node
- Singular's provider libraries are dependencies, and the Koios instance reads the chain
- the identity read answers a live holding or unavailable
- ckeri registry register books and ckeri registry fold folds
- ckeri registry deploy creates a fresh registry
- the follower and the indexer read the registry's holdings
- the registration builders live in the library
- one release identity, shared by deployment and readers
- a commitment follows the key state and names its deployment
- a commitment names the key state and the deployment
- a conviction reveals its commitment
- a conviction pays only the payee of a commitment opened beforehand
- the consumer predicate in the library, checked against the Lean vectors
- controls are submitted as well as evaluated; docs for the termination journey and the identities of this generation
- codecs, registry derivation and builders for a convicted identity's termination
- book a convicted identity's termination, release its pending output into it, fold it
- the application books a convicted identity's termination
- a second registration of a registered AID cannot be folded
- the devnet registers by genesis, booking, fold and return
- a registry's scripts and wire records derive from one set of terms
- the deployment derivation applies the checkpoint validator to a registry
- the checkpoint validator recognises registry-delivered checkpoints
- KERI application books, folds and returns registrations
- the consumer predicate checks the checkpoint validator's address
- a fold delivers exactly the initial checkpoint state
- the delivered checkpoint lives at its own validator
- configuration parameters must be naturals
- KERI application validator creates the registry configuration record
- state KERI's application on Singular's application-held model
- request lifecycle vectors at each time boundary
- play the registration request lifecycle
- spend a registration request only by its fold until the deadline, then return it
- top up a live checkpoint once per key state, by at least one premium
- play the bounded top-up
- allow one top-up per key state, of at least one premium
- restore the freeze bond with a deposit rotation the new keys authorize
- freeze a live checkpoint on its controller's later witnessed rotation
- the deposit intent and its signed bytes
- remove the version 1 checkpoint datum wire and the tombstone layer
- remove the older checkpoint validator from the blueprint readers and the entitlement evidence
- delete the older combined checkpoint validator and the version 1 datum
- the pending termination datum carries no key material
- the pending termination datum carries no key material
- the advance pays the premium and the e2e runs the version 2 lifecycle
- the version 2 checkpoint datum wire, its readers and the premium parameter
- MigrateOut reads the version 2 checkpoint
- Convict writes the pending termination and pays out
- Advance rotates the version 2 checkpoint and pays the premium
- Register writes the version 2 live checkpoint
- carry no key material in the pending-termination datum
- delete the freeze action of the bounty commitment
- remove the two-step freeze and the migration entry
- fix the refund address at registration
- the version 2 checkpoint datum and the output's value in Aiken
- the checkpoint output holds the amounts its state says
- run the example consumer on the Lean datum decoder
- decode the version 2 checkpoint datum as the Lean decoder
- checkpoint datum vectors with a drift check
- the version 2 checkpoint datum and the consumer's decoder
- the consumer compares a datum's facts, not its pool
- no owner exit in the stories, pages and gates
- no owner exit — a checkpoint is alive until convicted
- example contract on the concrete identity bytes
- concrete identity bytes in Aiken
- example consumer validator backed by the predicate
- the consumer predicate in Aiken
- concrete consumer identity bytes
- bind holdings to the intended registry identity
- validate concrete rotation duplicity
- pin the repaired Singular public library (#478)
- add headless backends
- issue 365 semantic-atom campaign GREEN 79/79 atoms 20/20 theorems
- add scenario DSL
- expose Registry transition inversions
- add checkpoint step inversions
- the checkpoint simulator follows the third slice — active, parked with the hash, convicted; the reap and the revival; stories that end where their meaning lands
- the third slice's mutation campaign (40/40) and the trace driver for the new machine
- the third slice proved — 74 theorems, no sorry
- third slice statements re-cut after the statement audit — the close names its payee (D-039), keep-shaped stated from the deposit and the close alone
- third slice statements — active, parked with the hash, convicted; the reap and the revival; deposit as the unfreeze (D-039, D-040)
- the shipped-slice audit's six findings — four theorems (the empty message is free, the reopen actor, the SysStep partition, a withdrawal is observable), one checker row per Lean declaration read off the goals file, atom identities per story, the campaign at 31/31
- the template's game hooks — the punchline and its toast, the coda control, the HUD, the leaf's rooms, the story spotlight, refusals grouped by reason, collectible lamps, a challenge
- the page plays like a game — autoplay stops on the punchline with a recap, a fixed HUD, the states as a hub, the story's next move glows, refusals grouped by reason, player copy, theorem collectibles, the steal-the-1000 challenge, phone layout
- the second slice proved — 58 theorems, no sorry, standard axioms; the mutation campaign re-run on the new model with 26 mutants, 24 red for the right reason and two named survivors; the page lists the kills per lamp
- the registry page on the checkpoint page's template — the tree of the play, where we are, the glossary, what can happen next by stakeholder, the scene with its fx, the lamps, the drawers
- the casual reviewer's findings — story 1 lands first, the three pots and the state ladder next to the lamp, refusal reasons written out, one notation for the sequence number, no internal cell ids in prose, the missing theorem numbers named, an unknown redeemer no longer throws in the scene, toad glossed
- T7 in free play, lamps that name their theorem, strict entry validation, a three-slot boundary grid
- the play as a tree — trunk, forks, continuations; the smoke takes a branch and comes back
- stories as trees, exact Nat on results, properties over the batch accumulator, R14 at any position
- R14 as an executable property; story 9 exhibits it
- status leaves, checkpoints that come and go, reap and revive; R1-R14, generic cage divergence, samaritan link; simulator, stories, gates and docs rebuilt on the new machine
- no close (ruling 2026-09-03); plugin-parametric cage with the permissioning divergence; samaritan value theorems
- the registry simulator, core embedded byte-for-byte, scenario and trace gates
- the second slice's statements re-cut after the audit — reopen is proof-bearing, the consumer has a decidable mirror, T5 over the whole intent message, T6d tied to the action, T8b as the partition; the simulator follows with a story and two controls
- every tree node names the action beside the actor
- the simulator follows the second Lean slice — signed intents, close by the next keys, the closed tombstone and reopen, the registry leaf
- second slice statements — close by the next keys, the closed tombstone and reopen, the registry leaf, signed intents (D-036, D-037, D-038)
- stakeholders by what they hold, and the two branches the Lean allows today (Q-001)
- permissionless moves under every actor, each move tagged with the Lean actor it needs
- where we are and what can happen next lead the page; the tree is drawn; the scene folds
- the page is one scene — every entity drawn, every flow animated, plays as trees walked like an editor
- scenarios are trees — a trunk and its forks, folded by the driver and replayed by the core
- the page parses Nats exactly, passes the corpus to its checkers and names the Lean cell behind T7
- T7 as Lean-cell parity, the multi-AID system level with T8 on every transition, structural T9, and the gates that prove each can fail
- the trace driver folds the fifteen scenario files and emits Lean's verdict on every story step
- trace gate, shared suite slice, gate self-tests and README
- the checkpoint page, its build and the docs copy
- checkpoint trace driver and its corpus
- core transcription of stepFn with T1-T16 as executable properties
- determine S2 witness mode with a measured inline control
- split S0 staging into premint plus burn
- repair S0 skeletons for reachable measurement
- add S0 family size skeletons
- prove board migration continuity field by field
- enforce atomic migration continuity
- split the entitlement observer and bind both observers in the register
- enforce lean checkpoint migration family
- bind migration value continuity and replay to the real input
- enforce checkpoint migration family
- add migration parity types
- enforce one-use OOBI authorization
- add canonical OOBI authorization codec
- add standalone bounty commitment component
- route every write build read through the local ChainQuery interpreter
- add atomic chain-query algebra
- compose the live in-process transaction path, retire cardano-cli
- migrate advance, close, and board transactions off cardano-cli
- migrate Registration off cardano-cli
- migrate Publisher off cardano-cli
- add shared build and signing kernel
- add coherent in-process runtime seam
- Stage D dual-head bump with identity consistency check

### Fixed

- serialize the planner runs
- classify the whole history and replace a leftover release branch
- do not submit a conviction whose interval the tip has reached the end of
- settle a conviction inside the span of its reservation
- keep the registry deploy example's deadline at 300 seconds
- every protocol-11 group runs on a chain whose forecast admits the wide validity window
- the handover journey runs on a chain whose forecast admits the wide validity window
- plan the commitment opening with the wide window and wait for its eligibility slot
- plan every body on the checkpoint genesis with the wide window unless a named domain term caps it
- plan the attestation story's honest booking and its mutation from one wide attempt-local plan
- plan every positive registration booking and fold through the attempt-local planner
- give the wide validity window only to registration bookings and folds, and bind phase timing to the attempt
- run the validity-window examples on a genesis whose forecast admits a window wider than runner stalls
- classify the hosted, coloured hspec summary in local-write-path-check
- register the bundle-inspection library in the public-surface compiler environment
- keep the manifest verify help assertions; state what the historical pages keep
- keep the names of named-mode refusals; check the booked output spent; lint
- construct a connected funded installation from replay
- enforce witness eligibility in checkpoint installation
- read the registry tip from its configuration
- the devnet journeys run on the attested registry; the earlier generation's journeys are removed
- the live keripy admission corpus is generated for the December wire: qualified spellings, five-field and reconstructed evidence, nested weights; the exceptions of the basic prefix and the abandonment are retired, the canonical spelling of a number threshold is named
- the booking examples run over the registry of the attested generation, whose scripts hold the reader the builders write for
- the deposit mutation of the signing keys names the keys the checkpoint now derives
- the publication ceiling cannot be raised by configuration; the four entry points are told apart by the generation they load
- the blueprint of the record's generation is read first and the other only when the record needs it; the publication gate names the script it stops at
- the conformance table binds the evaluator's zero refusal and the nested next clauses
- the standalone census judges groups against two inventories fixed in its specification, and a control runs it over the projection, the full blueprint and three altered ones
- the census classifies the groups the projected blueprint holds, and the projection's header and readme state what it keeps
- the blueprint of the deployed generation is the projection of its sources, and a check rebuilds the sources and compares
- a threshold authorizes as the model's satisfied rule says: a numeric zero never does and a weighted rule spans exactly the keys
- the grammar regeneration check reports every preparation and comparison failure itself and keeps its generators in the scratch copy
- the checks of the grammar corpora and of the ckeri closure report their own failures
- the command-line check fails closed when a tool it needs is missing, and its tools are declared
- the grammar generators write separate corpora, and a check regenerates both orders byte for byte
- drop imports the repair no longer uses (#382)
- the delayed trial runs one fixed schedule, and a control retries only for the failures it expects (#382)
- only the sole expiry of a validity interval is retried; an expiry beside other failures is not (#382)
- tell an expired validity interval from a domain rejection and retry only that, over a fresh interval (#382)
- verify the published prefix sources independently of report metadata
- the deposit mutation check edits the observer and the signer extraction where they are now
- the advance and freeze observer is published only when it fits the budget; operations that need it report why they wait
- check each weighted next clause at inception booking
- the freeze corpus generator emits the spend and both attestation policies it is checked against
- the registry read flags are command-line flags only
- the freeze mutation check edits the rotation evidence test where the observer now has it
- the checkpoint move takes the funding rules of main
- use the transaction mint for registration bookings, folds and returns
- E7 compares the signed and datum future weights pair for pair
- a blueprint that cannot be read is named, not an uncaught exception, in the readback of the rebuilt registry
- prove commitment timing for the supplied closing event
- apply the zero signing rule at the shared rotation admission boundary
- validate declared next thresholds and witness changes on rotations
- the tokens a builder's body leaves go to an output of their own and the change holds lovelace alone
- read a request by the application's payment credential
- enforce the keripy signing weight ceiling on checkpoint events
- preserve authenticated checkpoint conflicts by event digest
- restore the public weight well-formedness equations
- constrain inception fields and declared threshold denominators
- replay recorded checkpoint mints for the selected identifier
- bind both checkpoint spends to their input data and value
- distinguish evidence burns from checkpoint cleanup
- describe the two accepted checkpoint spends
- retain complete let expressions and attributed theorem stories
- align commitment vectors with the spent-tip comparison
- load the checkpoint writer in the model mutation campaign
- replay booked facts and identifier-specific evidence
- select local authorization by checkpoint identifier
- bind registered checkpoint facts to their booking
- the bounty vector drift steps carry the tools their scripts call
- story 8 no longer says a fold is refused for missing inception evidence
- the pending-termination controls target the convicted checkpoint's frame
- the request's initial datum is the datum itself; the application accepts the fold the Singular client builds
- the story of an honest history says what its theorem states
- the consumer journey shows the booked termination request
- a history that refutes itself contradicts, complete or not
- a broken history contradicts, and each answer rests on one source
- count a commitment's wait from the opening transaction's validity bound
- list a system state's open commitments by marker
- a datum that is not a constructor is no pending termination
- the registry's scripts refuse a negative premium and a network no address header names
- the registry's scripts take their minimum ADA from the library and refuse terms no transaction could satisfy
- preprod transcript checks read the recorded checkpoint outputs without decoding
- the premium is optional in a manifest and an advance needs it
- a convicted checkpoint is no active checkpoint to any reader
- the split checkpoint declares six parameters
- the theorem-story census reads mutual blocks
- remove ckeri close — a checkpoint is alive until convicted
- remove the owner exit — a checkpoint is alive until convicted
- compare the vector table without diff
- declare Node runtime for Lean traceability
- retain parked outputs and bind retirement to registry folds
- preserve qualified Lean theorem coverage
- normalize the pinned Singular Git checkout
- use the guarded auxiliary Lean working directory (#478)
- fetch the frozen Lean base commit when the checkout is shallow
- commit the deployed m8 blueprint instead of recompiling it to a pinned hash
- repair registry custody stories and corpus generation
- keep the lock assertion on the full CI recipe
- bind portable mutation evidence
- audit-1 cold-acceptance repair + terminal merged-base campaign GREEN
- a fabricated violation per checker row, the vacuity pass, and the template check as gate steps (audit F-002, F-003)
- the mutation campaign's runner emits its own control and discounts, and writes the receipt from its run (audit F-001)
- a trunk's end is an ending — › and ⇥ stop there; a fork off the end is entered through its chip
- the dead-control mutant's needle follows the › listener; the self-test runs to 23/23 again
- bounded play loops so a dead › control reds instead of hanging the self-test; the other-world node and the region label
- every reconciliation row is one atomic claim whose text sits in the part of the constructor its kind names
- a state is exactly one Lean constructor, and the corpus verifier validates its results too
- the trace gate builds the driver's Lean imports before running it, and proves it cold
- the reconciliation table anchors every clause inside a Lean declaration with a semantic tie
- every entry point validates the complete state and evidence table before evaluating anything
- exact Nat at every boundary, refused by name and never rounded
- page self-test reads the last accepted step; gate runs the page in self-test mode
- repair changelog generation and the silent planner skip
- bump MPF proof verification to v2.1.0 (#307)
- adopt S0-only deployment classification
- bind TxB evidence files in Nix tests
- emit exact measured-source and trace-level lines
- accept measured source commit distinct from HEAD
- apply predecessor policy in derivation
- compare independently sourced continuity fields
- make witness anchor cwd-independent
- derive the register version-remnant census from syntax trees
- align register deployment arity
- parameterize commitment lifetime
- bound phase-2 collateral loss
- recover deployed board validator artifact
- make the public-surface enumeration fail closed instead of silently skipping
- close the public surface over formatting and nesting, and guard the callback slot
- derive the eager-rejection property over the whole public export surface
- retire the unsafe public snapshot runners instead of avoiding them
- preserve the inline datum, and state the deferred disposition honestly
- fail closed on an undecodable checkpoint output, in one shared decode
- layout-independent Cabal-parser boundary check (A-011)
- repair vacuous no-cli guard's stale CLI path (#240)
- retire stale write-verb Koios assertions in check-ckeri-cli.sh (#240)
- stop rewriting acceptance evidence
- restore acceptance checker coverage
- remove cardano-cli from packaged closure
- strengthen Registration migration proofs
- rename the multi-address payer scan away from the merged API
- list the shared transaction fixtures in deployment-tests
- keep transaction checks lockfile-clean
- scope the S2 advance-family record out of this run
- re-measure the observer-advance size pin after rebasing onto main
- name missing query manifest inputs

### Changed

- the register and fold commands take their resolver and their write
- the builders take Singular's funding rules from the callers that depend on Singular
- the balanced body takes the public builder's final-fee collateral
- classify the replayed keys with Singular's own capability
- an observed output carries its datum form
- the registry commands of the new design have their own component, and the write tier cannot import a provider
- the registry commands reach the chain through one runtime
- the blaster follows the spend-only checkpoint validator
- remove what the registration and migration retirement left unused
- delete the declared test decoder and what only it used
- remove the owner exit from the checkpoint core and offers
- read hexadecimal digits with the character helpers
- apply 4 behavior-preserving hlint hints (A-009)
- authenticate advance events from the KEL

### Documentation

- the findings of the recorded rehearsal
- the demo shell names a missing executable; the probe gives script a shell; the rehearsal-2 wording
- the demo shell probe says why it fails and no longer relies on typed-ahead input
- repairs from the first rehearsal
- the demo shell job provides the tools of its probe script
- the demo shell probes are a script the hosted job calls
- the hosted probe controls follow the shell's two hooks
- the demo shell sets its PATH last, after the person's own startup file
- the demo shell holds seven executables and prints nothing on entering
- leave another program's command line out of the flag rule
- publish the demo shell entry with the environment cleared; probe it against a caller executable
- publish the demo shell through its subdirectory reference, put only the runbook's executables on its PATH, order the return steps
- an agent skill for the ckeri command line, its demo shell and a check that it names only what the built programs have
- link directly to preprod transaction records
- record the witnessed preprod rotation and refund
- declare the discovery of booked requests as a technical premise
- explain protected prefix verification and removed-witness exports
- identify the connected installation model
- bind registry identities to the witness policy model
- bind registry identities to the configured-tip model
- state the Lean model revision of main on the identities page
- the identities page lists each generation in rows of its own, generated
- the identities page states the latest model revision
- the rendered conformance row states the numeric-zero booking coverage gap
- the identities page names the new Lean revision
- record the carried prefix model revision
- bind the prefix conformance report to the carried source
- the identities page names the new Lean revision
- the conformance table of this checkout names its advance successor check
- the identities page states the hashes and sizes of the reader's validators
- the conformance mapping names the same-transaction booking claim of main's application model
- refresh the registry model revision
- refresh validator references after carrying main
- record the rival rotation model inventory revision
- regenerate validator conformance for rival rotation admission
- the Lean model revision of this generation
- update the conformance inventory revision
- count enforcement gaps and require their disposition
- record the model-folder revision for the conformance table
- generate the December and January validator conformance table
- pin shared signing and witness admission
- pin the zero signing threshold proof and controls
- pin the verified rotation controls
- record the rotation admission model revision
- narration clip for the changed paragraph
- restate the trust-model residual paragraph without the stale-key scenario
- state the deposit authorization row by the successor keys and the submitter's selection
- correct the two trust-model rows on the deposit authorization and the refund address
- narration clips for the changed paragraphs
- align the design and architecture pages with the accepted model
- clarify checkpoint payees, retirement and consumer guarantees
- align checkpoint consumption, signing and timing with Lean
- align the freeze table, diagram and guides with the checkpoint datum
- describe and narrate the frozen checkpoint datum
- bind booking and conviction stories to their observed outputs
- describe the booking and checkpoint attestation reads
- state the inception refusal in the player and trust model
- bind conviction guidance to the verified rival comparison
- record the decision to check rival validity in #573
- qualify the checkpoint conviction in both overviews
- trace the economic receipt to the spent checkpoint
- bind the complete theorem story inventory
- cite the corrected commitment vector revision
- record the verified theorem story revision
- refresh the model revision after the mutation campaign repair
- replay the duplicate registration with the native carrier state
- bind registry identities to the scoped authorization fixture
- distinguish the checkpoint comparison from KERI duplicity
- distinguish spent-tip acceptance from KERI duplicity
- cite the pending position controls
- update the verified registry model revision
- record the application guard verification revision
- bind registry identities to the booking receipt model
- trace the booking receipt back to the checkpoint writer
- record the revision checked by the registration controls
- name the parties supplying seal-walk and credential evidence
- refresh the model reference after comparison checks
- identify the revision of the checkpoint model
- explain who supplies the booking and checkpoint evidence
- identify the roles supplying checkpoint and registry inputs
- the identities page names the model revision of the dispositions record
- the registry design page states the checks of a registration where the model makes them
- the dispositions record says what a KERI fold keeps beside the client's fold
- the identities page names the model revision of the added controls
- the registration pages say the model's rule, as a rule the code does not have yet
- the identities page names the corrected model revision
- the reader's page states each theorem with its premises
- the constitution states that roles meet only on the chain
- the identities page names the model revision that validates at the booking
- the booking shows the inception; the fold shows nothing
- the library's correspondence covers datums the ledger admits
- a history that refutes itself contradicts, complete or not
- one observation suffices, and a broken history contradicts
- the query endpoint pages point at a locally run service
- what a reader answers about an identifier
- the query endpoint and follower pages describe the registry reader
- the follower declares what it observes and when a read is unavailable
- the identities page lists the model revision after the rebase
- the identities page lists the model revision and the validators' gap
- a withheld conviction can be included by another producer, with no guarantee
- keep the commitment lifecycle diagram inside the page
- state when a conviction's commitment becomes usable
- a conviction's commitment names the key state and the deployment
- who a conviction pays
- the node's part in a consumer reading is to settle or refuse
- the narration of the consumer identity page follows the page
- the consumer example is read against the checkpoints a registration, a freeze and a conviction leave
- retiring a convicted identity on the registry design page
- the identities page says what the observed runs showed, and that nothing checks it
- the identities page claims only what the runs show
- the identities page checks its whole table and states the journey's terms
- the identities of this generation, checked against their derivation
- the booking interval is no wider than the booking width, and the devnet step says what it runs
- the checkpoint validator recognises registry-delivered checkpoints and registration is book, fold, return
- the freeze spend index follows the retired migration index
- the delivered checkpoint lives at the checkpoint validator
- describe KERI's application on the public registry
- describe the registration request lifecycle
- the deposit intent
- the refund address stays with whoever paid the registration
- the checkpoint output's value
- name what CI runs and how the big-number row is bound
- narration clips of the consumer identity page
- name the real datum decoder and the raw-bytes boundary
- the checkpoint datum on the consumer identity page
- ckeri no longer offers close or reopen
- there is no owner exit
- record the dispositions of removed and changed statements
- pin the vector table link to its model commit
- describe the concrete identity bytes
- describe the Singular package boundary of the KERI libraries
- pin historical preprod demo script link
- refresh rotation evidence narration
- bind registration approval to the full holding address
- map KERI integration to the Singular redesign
- top-bar controls are borderless icons; narration speed moves to the top bar
- keep the page index for the player small
- restamp companions after the diagram edits
- narration audio from the speech companions of every published page
- an inline site icon instead of the theme's missing image files
- do not track Python bytecode
- fit diagrams to the reading column (wrapped labels, top-to-bottom fallback, wider column) and fix label collisions
- redraw the two lifecycle diagrams as flowcharts that fit the page at natural size
- narration control is a speaker icon; clips are fetched by digest-versioned URL from the page index
- keep the theme templates outside the checked docs tree
- pin the diagram renderer to the version the old theme bundled and rename a reserved participant name
- version theme assets by content and render each diagram independently
- move the site to the Terminal theme with palette toggle, client-side diagrams and per-section narration playback
- keep the hunter reference link intact in the conformance review
- define the remaining first mentions in tables and notes
- define the project words at first mention and retire "the M1 return" as a name
- align the simulator glossary and speech companions with the words record
- add the decision record for the project's words
- open the planning record for the project words ticket
- plan major demo releases and indexer readbacks
- disclose compact cast command labels
- give every later card a preprod recording path
- record keripy and ckeri preprod V1 baseline
- rehearse checkpoint close and story fixtures
- bind identity rehearsals to Lean sources
- add dated Cardano KERI demo plays
- the mutation campaign, executed — five mutants, all red at target
- the obligation record — proved, stated, and owed with owners
- plan the registry lifecycle repair for #408
- first-seen is every observer's order, terminal conviction is our policy, six programs on preprod
- link the KERI specification from every story page
- point the registry's upstream at singular, not cardano-mpfs-onchain
- make the review's evidence links pass the fragment check
- record the operator's view on retained targets
- watcher conformance review and the Lean invariants plan
- prove the delegation statements D1–D18; all 71 statements proved
- prove the credential statements C1–C20 and H11, H12
- prove the mirror statements M1–M13
- invariant-review repair: edge links, registry anchors, certificate re-validation, B3, renewal
- repair statements after audit: actor binding, approval order, premises, dependencies
- unproven statements for ACDC admission, the revocation mirror and delegation
- refine statement models and generate the HTML reference
- derive checkpoint contract from Lean
- historical rotations are replayed at registration
- delegation and the TEL are independent
- credential verification against the checkpoint
- teach identity architecture with playable scenarios (#389)
- extend issue 383 to portable receipts
- record executable gate v6 supersession
- freeze issue 383 gate-executability mandate
- finish frozen-tree audit findings report
- update audit planning boundary
- record audit planning handoff
- plan hash-bound audit report
- the user guide rewritten from the stories, with the simulation on every page
- mandate alignment to A-001 additive freeze
- freeze semantic atom mutation mandate
- freeze user-guide mandate and slice plan
- drop a fragment lychee cannot resolve
- partial rewrite before the third design slice
- delete the enforcement-economy pages
- identity operations, overview and system rewritten
- the hunter, the trust model and the user journey rewritten
- the entry pages rewritten to the M1 return
- freeze lifecycle deletion mandate
- define scenario DSL mandate
- freeze checkpoint inversion mandate
- define Registry inversion mandate
- the lifecycle pages say what ships and what the accepted design (D-036 to D-040) changes
- ruling 11 — who is paid under the slot leader; the copied early reap as a branch of story 11 (Q-R6); starving the queue and the phase-1 budget
- the axiom receipt names the axiom-free theorem and totals 62, taken on a clean build
- the two simulations at the top of the home page and a Simulations section in the nav
- the rulings verbatim in the design note; the open questions carry the constraint and the attack
- publish the registry page with R14 (missed in 581fd93)
- design note naming every Lean predicate, nav entries, simulator README
- the two Q-001 branches say the ruling — D-038, every non-keep bond option signed by the keys the rotation reveals; the Lean follows
- record the delegated-AID feasibility evaluation
- specify MPF v2.1 proof bump (#307)
- report duplicity as a fact, not a recovered verdict
- state current-key compromise and correct conviction terminality
- bind the mandate to gate v1.2
- land the projection-fidelity design record (#300) (#301)
- freeze the S2-without-B witness-mode mandate
- mark S0 size gate complete
- correct S0 provenance and arithmetic
- name S2 co-residency witness handoff
- record Tx-B co-residency as unresolved
- record S0 two-transaction family sizes
- record S0 family size measurements
- record S0 family size measurements
- record S0 family size measurements
- freeze S0 size-failfast mandate
- define live entitlement E2E wiring
- stamp the delivered S254-2 board tasks
- distinguish target script identity
- stamp T254-004 and record the three-counter budget
- insert register arity repair slice
- pin revised entitlement component
- defer sibling authentication schemas
- cut speculative migration metadata
- record entitlement slice ruling
- align the #271 dependency with the entitlement ruling
- define validator migration mandate
- amend component contract after YAGNI audit
- separate target board planners
- slim board authorization lifecycle contract
- split standalone commitment delivery
- instantiate campaign ledger, record the unconfirmed-reveal residual
- define bounty entitlement mandate
- instantiate board campaign ledger
- define board OOBI binding contract
- state KERI projection constitution
- seed lane for #272 projection constitution
- define bounded collateral mandate
- define GHC-derived public surface guard
- correct board proof path fence
- plan reproducible board validator
- define ChainQuery-only write routing
- define local-only write tier
- specify chain query algebra
- state cardano-cli-free transaction path
- recut deploy and register migration
- record PR #243's merge and open Slice A6 (rebase onto main)
- record the E2E blueprint FOD staleness finding and Slice A4
- record the pre-commit vector-drift gate substitution
- record the emergent CLI-permissionlessness finding
- record the cross-fence AdvanceMessage leftover ruling
- spec, plan, and tasks for the permissionless advance path
- add the Why Cardano page
- correct how cardano-backer anchors
- record deploy checkout input
- plan installed status manifest diagnostics

### Testing

- fixtures for a large history and a leftover release branch
- a qualified read is not verified when the checkpoint output lacks the identifier's token
- a checkpoint whose output holds another token is not linked, and the fold's point is never omitted
- the readback prints the fold's chain point and the checkpoint's token
- a fold with only unfoldable requests says that no request can be folded
- a deposit under the registry's floor is refused by the command before the premint
- the five historical V1 commands are refused as unrecognised (RED)
- positive spent evidence for the booked output; guide wording
- the folder's own vault, numeric provider counts and typed read failure in the RED
- the folder finds the booked request on the chain (RED)
- resolve protected writers from the producing transactions
- refuse witnessless enrollment in a protected session
- check the entire supplied protected export before booking
- refuse historical registries for qualified prefix verification
- settle a protected registry handover on a local node
- require the creator’s witness fault bound on deployment
- bind signed inception tallies and receipt bytes to Lean (#629)
- exercise signed witness histories and require the registry configuration (#629)
- require registry genesis to record a natural fault bound (#629)
- bind rotation and freeze to predecessor receipts (#629)
- require witnessed inception at protected booking (#629)
- the return that ends the booking journey is held to the reconciliation check, and the check is shown to fail without it
- the next command reconciles exactly the earlier bundle, and the validity controls reach their own failures
- the registry journeys read the receipts of the commands and the chain they run on
- the next deploy command reconciles a deployment that Singular's submit sent
- the deployment journeys check the nine validity ends from the receipt and the saved bodies
- deploy's valid-line control checks the client-refusal receipt at standard output
- the timing measurement waits on protocol 11 and on a launcher that forges at its timing
- a wallet answer is exactly one JSON array of exact rows
- the registry journeys run on Singular's chain with Koios flags and the public-history fold
- wallet reads are validated row by row before any reference is formed
- the external deployment check reads native envelopes, one receipt, two lookups and unsigned bodies
- the deployment journey's checks cannot be satisfied by a wrong command or a wrong answer
- the external signer's deployment must write its bundle and submit nothing
- the packaged signer gate (v6) follows the shared reader: deploy terms, ckeri wording, confirm-timeout and retired variables by name, registry in help
- ten assertions of the signer spec follow the reader's refusal of a main-network address
- the typed signer is read from the five settings records, by name
- the deploy entry of the signer spec no longer names the release's terms
- the frozen signer spec reads command lines through the production entry
- the shared release verdict is applied on every evaluation (RED)
- the indexer takes the release's waiting time, refuses a shorter window and keeps a longer one (RED)
- the consumer's release-facing read of the shipped waiting time (RED)
- a test release of the example consumer, outside the shipped blueprint (RED)
- the release's waiting time is 300 seconds (RED)
- the example consumer refuses a waiting time that is not the release's (RED)
- the release's waiting time W is 100 slots (RED)
- the terms the release fixes (RED)
- the reader binds the tracing request it validates (RED)
- the release fixes the deposit, the freeze bond, the premium and the termination carrier (RED)
- the packaged gate covers the address-network refusal at exit 2 in the reader's words
- the packaged CLI gate fails wrong outputs and has its own admission control
- the packaged CLI gate checks complete public output for all five commands (RED)
- typed Signer at the production boundaries; retired fold options by diagnostic (RED)
- the supplied-state fold is retired; the fold replays public history only (RED)
- the five commands take Singular's flags and hand its Signer to the Koios opener (RED)
- the entries take Singular's shared signer selection (RED)
- the five entries choose a bundle signer and keep one network rule (RED)
- one test-network rule for every key source (RED)
- the registry commands choose a signer with a bundle, at the command entry (RED)
- the registry commands take --bundle FILE (RED)
- the rotation journeys move key states through the attested fact and change policies
- bind each named exception to its engine and verdict
- run the admission corpus in the flake checks
- the recorded identifiers and sizes of the attested generation are those of the merged tree
- the signed sizes recorded for the attested generation include nested weights
- a registration is booked and folded into the attested registry on a node, and its checkpoint is advanced with the published fact and change references
- the registry of the attested generation is deployed on a node, and its fact policy, change policy and checkpoint validator are read back from the outputs the node settled
- the version-remnant census declares the attested derivation of the policies and the checkpoint
- the version-remnant census declares the attested derivation of the policies and the checkpoint
- the checkpoint hash of the attested registry follows its change policy
- delay only every K-th submission, so that a transient stall can be injected (#382)
- inject a pre-submit delay to reproduce the expired validity interval (#382)
- the version-remnant census counts the registry derivation spec and the declarations that main has moved
- the packaged environment does not choose the registry a read command reads
- the signed sizes of the genesis follow the genesis of main
- strict receipt checks for the ordinary corpus
- ordinary admission corpus against keripy 1.3.5
- the attestation boundary commits the production qualified datum
- E7 compares the signed and datum future pairs as pairs, red on 1caa217a
- the builder datum of a weighted future declaration carries the signed numerator and denominator and the codec reads it back, red on d28302df
- the builder-created datum of the weighted future rows, against the signed weights and the datum a fixture would hold
- the local link attempts the same signed registration again after the checkpoint settled, and keeps what the chain and the wallet held
- the local link keeps what the facade serves of each fold, the delivered datum included
- the local link no longer states a validator branch it does not trace
- the local link records the parameters in effect of its fixture
- the anchor-size sweep adds the sizes between eight seals and the length bound of the decoder
- a matched empty and sealed pair of inceptions and an anchor-size sweep, whose future declaration books
- the provisional local link continues past a refused identity and takes its identities from the caller
- the weighted future declarations of draft #600 on keripy's signed inceptions, red on the builder at 78ac1b53
- a provisional local link of the December builder with a validator candidate
- the reference inceptions through the offset-free builder, the datum and sequence controls, and the legacy predicate kept for the vector generator
- the string validity of the top-level members of an event
- the event object and anchor grammar rows on shared bytes
- the prefix binding of an inception over keripy's fifteen cases
- the establishment event decoder, and the own SAID by prefix kind
- the hand-written consumer tests follow the model's schema version 2 clock
- replay distinct closing slots from the open commitment
- bind zero signing threshold refusal to rotations and every signer subset
- give the two-weight denominator controls two next keys
- a booking leaves its payer an output of lovelace alone
- the collateral of a balanced body at the boundaries of the rule
- the installed commands' transactions are dumped with the reference scripts free and charged
- the four omitted collateral returns, at the final fee
- the installed registry commands' transactions, written down for comparison between builds
- every registry command from a wallet of one output
- write down the transactions the registry builders make
- a request with a stake reference at the application's credential
- the treasury donation is its own example
- bind the application's references and payment credential
- the KERI application read by Singular's fold
- repair the replay checks against the recorded booking and foreign history
- replay the registry's state from public history
- build the booking without its attestation and bind the node's refusal
- a booking without its attestation, refused by the local node
- regenerate the connected booking birth slot
- check browser queries against the complete consumer corpus
- replay registry and application controls against the attestation reads
- bind booking vector cases to their transaction mints
- distinguish conviction refusal at a funded inception
- bind the story inventory to the signed rival fixture
- sign the distinct rival used by the booking comparison control
- exercise reachable rival conflicts and measure inline writer data
- the client fold's registry successor is output 0, as the Lean row orders it
- bind theorem stories to the corrected system fixture
- exercise refusal controls with their theorem sources
- rebuild mutation subjects from their import closures
- isolate authorization and booking observation controls
- name the datum with key material no codec reads
- regenerate the application rows
- the client fold carries the registry's state pair and the evidence of a row is the Lean's flag
- a booking's observation names exactly the requests it books
- check all pending receipt fields through the datum codec
- exercise the application pending-input read at each guard
- witness a termination mint from public registry genesis
- reword the booking test comments
- require matching checkpoint and registry bond totals at registration
- the application row vectors follow the booking model
- bind the connected value vector to the booking time
- exercise the spent-tip comparison on a witnessed rotation
- distinguish booking and authorization mutations
- bind consumer observations to the scoped system model
- a registration is validated when it is booked
- the Koios reads are checked against answers recorded from preprod
- mutants that put a guard back at the fold and attack the pending-request invariant; a balanced witness of the client's fold
- the mutant ledgers follow the booking, and a row isolates the registry's deposit floor
- mutant campaign for the reader's status
- trace and system fixtures for the key state and the deployment
- commitment vectors for the key state and the deployment
- commitment vectors for the conviction and the system steps
- the consumer spec's module doc names the predicate it checks against
- a journey that never hands the consumer a stage fails, and the journeys keep their titles
- the consumer's context is read from the devnet's registry
- the consumer example reads the checkpoints a registration, a freeze and a conviction leave
- the checkpoint program's applied length and the identities page follow the release arm
- a fourth party folds the termination
- the termination journey prints the transactions it submits
- the carrier refusal is tested at its boundary
- execution units of the termination booking, the release and the terminating fold
- termination booking, release and terminating fold rows
- the second fold's rejection is exactly the failures of a consumed input
- the journey reads the second fold's rejection as a whole set, and the pages tell the second-registration story
- a second registration of a registered AID cannot be folded, and the identities page matches its derivation
- the story bindings record the edited application source
- the deploy entry examples wait for registry-aware deployment
- the checkpoint's minimum ADA is one number for the validator, the observer and the application floors
- the follower live leg waits for the follower to read the registry's active token
- the bytes the deployed builders emit are pinned
- checkpoints are recognised by the registry's active asset
- mutation campaign for the initial state and the closed mint
- mutation campaign for the checkpoint validator holding
- classify the KERI application in the blueprint group census
- the configuration parameters are naturals
- isolate one guard per refusal in the application tests
- specify creation of the registry configuration record
- mutation campaign for KERI's application
- checked vectors of the deposit intent
- the holding carries the version 2 checkpoint datum
- a checkpoint datum under outer constructor 0 is refused
- a manifest of a generation without a premium parses as written
- the advance observer's applied program pin follows the version 2 datum
- a convicted checkpoint is no active checkpoint to any reader
- a mint under the policy and a refund met by the convictor's own output are refused
- the register evidence applies the premium
- an observation of another input is refused for rotation, conviction and exit
- registration evidence without signatures and keys the event lacks are refused
- version 1 and pending refusals differ from the accepted transaction only in the input
- the register-only checkpoint program writes and reads the version 2 datum
- pin the second armed datum version to its previous encoding
- feed each refused freeze shape as the previous validator accepted it
- re-derive the compiled advance observer length
- refuse the two-step freeze and the migration entry
- re-derive the compiled observer sizes after the version 2 datum work
- a version 2 checkpoint datum is not read as version 1
- checked vectors of the checkpoint output's value
- name the right theorem on the refused rows verdict tests
- name the Lean theorem each datum decoder test exhibits
- check that the built datum serialises to the row's bytes
- vectors and properties for the version 2 checkpoint datum decoder
- ckeri refuses close and reopen
- connected run on the concrete identity bytes
- vectors and checks for the concrete identity bytes
- exclude the consumer spec from the version-remnant horizon
- classify the consumer example and seeding policy
- connected spec for the example consumer on a local chain
- corpus replay and clause properties for the consumer predicate
- RED semantic runner inventory without atom coverage
- the stories' clauses reconciled with the Lean's decision sites, both ways
- overflow at the bound, a fabricated violation per lamp, fork cells, replay-only and cold controls
- distinctive story steps, the clause reconciliation table and the stories
- fifteen story scenarios, the scenario gate and a minimal DOM
- isolate S0 Blake3 reachability
- wire live entitlement commitments
- pend live freeze/convict stories on #271 entitlement wiring (#280)
- cover both inventory uniqueness call sites
- expose migration continuity gaps
- close migration proof gaps
- prove migration safety properties
- prove bounty payees are unauthenticated at base
- prove register deployment arity mismatch
- reproduce the audit findings at the transaction boundary
- freeze the checkpoint migration RED bundle
- derive public guard from GHC export data
- freeze the S262-1 RED proof bundle
- observe the inline datum and the deferred-invariant disposition
- complete non-degenerate entrypoint proof for the local write path
- RED proof bundle for local write-path S240-1
- prove CLI composition is absent
- freeze advance close board migration proofs
- give testPParams a real key deposit

### Maintenance

- open joint witness conformance work for #629
- refresh consumer bindings for the reviewed Lean sources
- pin cardano-tx-tools at the revision with signing and the donation
- each rehearsal records the helpers and the environment it resolved
- the one-output rehearsal lists settled transactions by identifier first
- the rehearsal reads each settled transaction's funding and collateral from its bytes
- the one-output rehearsal records the payer's outputs before each command and each transaction as the chain holds it
- the rehearsal also shows the refused transaction, the closed window and the return
- keep the protocol parameters of the epoch the rehearsal ended in
- the rehearsal of the fold and its helpers live under scripts/local-chain
- keep the protocol parameters of the rehearsal's chain
- keep the chain's account of every transaction of the rehearsal
- bind guard coverage to the regenerated corpus
- the consumer bindings follow the restated registration theorems
- the reviewed contracts, the story bindings and the registry checks follow the booking
- remove the close capture script
- repin Singular to merged public main
- pin public Singular dependency to a84b2537
- retire superseded lifecycle machine
- open the validator-migration lane
- add a PR description template (#275)
- stamp the accepted local write tier tasks
- correct the flake invocation census
- define flake-lock enforcement contract
- lock declared deployPreprod input (pre-existing main defect)
- stamp Slice 4 tasks complete
- stamp Slice 3 tasks complete
- stamp Slice 2C and deposit-oracle tasks complete

## 0.4.0

### Added

- blaster): record the S2 terminal builtin-support FAIL
- blaster): pin exact UPLC extraction path

### Documentation

- 192): plan exact-UPLC tractability experiment

## 0.3.0

### Added

- cli): preserve follower capabilities
- cli): add production query backends

### Fixed

- ci): follow named status interface

### Documentation

- spec): stamp PR finalization
- spec): stamp orchestrator verification
- spec): stamp backend evidence slice
- cli): record backend status evidence
- spec): stamp capability retirement slice
- spec): recut retirement around capabilities
- spec): stamp backend implementation slice
- spec): define production query backends

## 0.2.0

### Added

- indexer): add transactional query endpoint

### Fixed

- release): use the App token for gh so release PRs get real CI

### Documentation

- publish hosted query journey
- spec): align query JSON with acceptance contract
- spec): freeze hosted query endpoint contract

### Maintenance

- 196): record the real RPM install evidence, close out the ticket
- 196): record the real v0.1.1 acceptance and the full defect trail
- retire legacy tracked gate script
- ignore ticket gate runtime

## 0.1.1

### Fixed

- release): fix changelog insertion silently no-op'ing on unexpanded $$
- release): reach the next-version check when the current tag already exists
- release): give DEB/RPM the real Cabal version, not fpm's 1.0 default

### Maintenance

- 196): stamp post-merge tasks A-3 and A-4, correct A-2


## 0.1.0

Initial release of the `ckeri` KERI witness node runner with Linux
binary distribution (AppImage, DEB, RPM).
