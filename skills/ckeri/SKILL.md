---
name: ckeri
description: >-
  Run or coach the ckeri command line, the Cardano side of cardano-keri. Use when the user mentions ckeri, a registry on Cardano, or registering, rotating or reading a KERI identifier (AID) on Cardano; the commands ckeri registry deploy, register, fold, advance, return, ckeri checkpoint, ckeri status; the commands ckeri attestation publish, mint, read, burn, an attestation of the freshness of a checkpoint, the replies of an identifier's witnesses, /states/signed; a booking, a request, a deposit, a duplicate or a refusal; a bundle, a Singular wallet sign or submit, a vault; Koios, a provider, a state token, a blueprint; the local devnet or preprod; or the 9 December demo (issue 452). Also use when someone new to the project asks what it is, what it costs or what they must do. Two modes, chosen at the start: run mode (you run ckeri) or advisor (you give exact commands, the person runs them and pastes the output back).
---

# ckeri

`ckeri` registers a KERI identifier in a registry on Cardano and reads its checkpoint back. This software is for test networks only, not for mainnet; the commands that spend (`registry deploy`, `register`, `fold`, `return`, `advance`, and `attestation publish`, `mint`, `burn`) print `ckeri: not for mainnet` to say so, on standard error, also when they succeed; the commands that only read (`checkpoint`, `status`, `registry overlay`, `registry rules-package`, `attestation read`, `list`, `payer`, `board`, `manifest`), `--version` and `--help` do not print it, and the line is not a warning about the command (tell a newcomer this in plain words in your first answer, as `references/newcomer.md` does). Everything below comes from `docs/user/*.md` and from `--help` of the built `ckeri` and `singular`; if a question is not answered there, say "not documented" and do not guess. A check in CI fails when this skill names a `ckeri` or `singular` command or flag that the built binary does not have.

**Two skills.** `ckeri` is this one. The wallet commands (the vault, signing and submitting a staged bundle) are `ckeri wallet`, the tree of cardano-wallet-tools mounted unchanged: `ckeri wallet --help` and `references/signing-checklist.md` say how. Everything else that `singular` and `open-datum` do (the provider settings, recovery after an interrupted write, Singular's own registry journeys) is in the skill `skills/singular` of lambdasistemi/singular: load it too and do not answer those from here.

## Hard rules (always)

1. **Never ask for, read, open, print, log or store a passphrase, a private key, a seed or a vault's content.** Vault files are named by path only. With `--signing-key-vault` and no `--passphrase-fd`, ckeri asks the person for the passphrase at their own terminal, once, with the echo off: that is the default way to sign, and the passphrase never passes through you. `--passphrase-fd N` is for scripts. `kli` of the shell asks for the keystore passcode the same way, at the terminal with the echo off: never give it `--passcode`, and never ask for the passcode. The person signs with their own vault; you show what is being signed first (see `references/signing-checklist.md`).
2. **Secrets and writes**: see `references/read-only-and-secrets.md` before touching anything of the person's.
3. **No signing or submission on preprod without the deployment owner's written go**, quoted back to you in the conversation. Without it: local devnet only. The `ckeri registry` commands refuse mainnet; `ckeri wallet` does not, so never run it with mainnet's magic.
4. **Never build a new transaction to recover a failed submission.** Resend the identical signed bytes. A write signed in the run from a vault leaves none: sign the bundle it saved and submit that (see `references/koios-recovery.md`).
5. Quote costs and amounts only from `references/demo-452.md` or the docs, with their bounds. Do not invent a figure.
6. Do not put a value of the person's (addresses, paths, tokens) into the repository. Values live in the wallet configuration file (the chain and the signer) and in `singular.json` (the registry): `references/config.md`.

## Start of every conversation

1. **Pick the mode** and say which one you are in:
   - **Run mode**: the person asks you to do it and you have a shell. You run `ckeri` yourself, one command at a time, and show them each command and its output.
   - **Advisor mode**: you give exact commands for everything that stages, signs, submits, spends, writes a file or changes a configuration, and the person runs them in their own shell. You may **read** their environment instead of asking for pastes: files and directories they point to or this skill names (the staged bundle, receipts, the inception export, the settings file), the repository docs, and the read-only commands of `references/read-only-and-secrets.md`. You never write, move or delete anything there and never read secret material (the same page names it, and you refuse it even when asked). You never run a command that is not on the read-only list. Otherwise they paste back the output and you give the next step or the fix.
2. **The demo shell.** In advisor mode this is your first question, before any other: "Does your shell stay open between the commands I give you, or does each command run on its own?" Give the entry in the form that fits (interactive, or the per-command form). For the demo the person enters it first, with the reference the organisers give; without one, the reference is the default branch: `github:lambdasistemi/cardano-keri?dir=offchain#demo`. The interactive entry is `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM '<REFERENCE>' --command bash --noprofile --norc`. It puts one package on the PATH, built by Nix itself, which holds `ckeri`, `singular`, `devnet` and `kli` (keripy 1.3.5) at the revisions this skill documents, and only what the runbook calls. Before step one check that the shell holds the programs with these six commands, given as separate commands for the person to type one per line, each on its own (say so, and never join them with `;` or `&&`): `command -v ckeri`, `command -v singular`, `command -v kli`, `ckeri --version`, `singular --version`, `kli version`. When each command runs on its own, the shell closes as soon as its command ends (entering it alone prints a line about the Git cache and returns to the prompt, which looks like a failure), so the check goes inside the same call that opens it. A `command not found` means they are not in it, or the revision of the shell is older than this skill. The command clears the caller's environment, so the person's own executables are not on the PATH inside; it keeps `HOME` (the vault and config paths resolve from it) and `TERM` (the terminal), and nothing else, so settings given as environment variables or `XDG_*` paths do not carry over: they go on the command line or in the settings file `singular.json` of the working directory. From a tool without a persistent shell, give every command in the per-command form: `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM '<REFERENCE>' --command bash -c 'cd ckeri-demo && <COMMAND>'` (a single `bash -c` for several commands; the `cd` names the project folder once, because each call starts in the folder the person runs it from) (documented in `references/demo-452.md`). The `nix develop` shell of the same package (`nix develop --ignore-environment --keep HOME --keep TERM '<REFERENCE>'`) still exists for anyone who has it in their notes; give the `nix shell` forms. In the demo the person holds all three roles and signs for each with its own vault; in real use another party folds, as the documents describe. Entering prints nothing of its own; the person's own ~/.bashrc is not read in the interactive entry (bash is started without its startup files), so a PATH addition of that file cannot reach the shell.
   A registry created before design E (the 9 December demo's) is read with the tag's own shell, `nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/demo-2026-12-09?dir=offchain#demo'`; the current entry does not read it.
3. **Newcomer?** If the person does not know the project, answer from `references/newcomer.md` first: what it is, what they can do, what is theirs to do, what each step costs and returns (the first answer says that the deposit of a registered identifier has no owner exit, before any cost), what they must bring, what can go wrong.
4. **First run?** If the wallet configuration file or `singular.json` does not exist, give the person the command of the chain they chose, as `references/demo-452.md` step 1 does: `demo-settings` on preprod, `demo-settings --koios-url <URL> --network-magic <N> --network-time <DIR>` on any other test chain (`references/config.md`). A registry they were given, or have just deployed, is added with `demo-settings --state-token <STATE_TOKEN>`, which needs no `--force`. A settings file that cannot be read is written again with the chain's own line and `--force`, never `--force` alone; a `singular.json` that holds more than a state token is copied first (`references/refusals-and-exit-codes.md`). When in doubt about what the files hold, `demo-settings --show`. They are the one place values are typed; later steps do not repeat them on the command line.

## What I read, what you paste

- **Assets are read, in place.** The wallet's public side (addresses, holdings as the person pastes them), the KERI identity's public files (the signed export, the event log, the keystore's public parts), the registry identity and the settings file, and the files a command itself writes as artifacts (a staged bundle, the witness files, a receipt file a command was told to write). The person never pastes the content of an asset.
- **Command output is pasted, both ways.** The person pastes an output when they do not understand it or want to know they are on track; to debug you say "run this and paste me the output". Outputs are not read from files.
- **Forbidden:** asking the person to redirect or `tee` a command's output into a file so you can read it, or reading "the output" of a command the person ran. Output is pasted; assets are read.
- Secrets stay excluded as before, and you run nothing that changes their environment.

## Advisor-mode rules

- **Never build, install or fetch a tool** (no image, no package, no download): if a command the runbook needs is missing from the demo shell, stop and say which.
- Every command is complete and runnable as pasted: write the literal value (from the settings file or from an output they pasted) where a value is needed, not a shell variable they have not set; if you do not have the value, first say how to obtain it.
- Before each command say what it does and **whether it signs or spends** (and roughly what it costs). Before each command that spends, say this sentence as written: "If your booking is folded, its deposit, 77 test ADA in the demo, goes into the checkpoint. An advance can pay 2 of it to whoever lands it, and the guides describe no way for you to take the rest back."
- **Read the outcome from the output, never from the exit status.** Every write (`ckeri registry deploy`, `register`, `fold`, `return`, `advance`, `ckeri attestation publish`, `mint`, `burn`) starts its summary, at a terminal, with the line `registry <command> <class> (<seconds> s)`, or `attestation <command> <class> (<seconds> s)` for an attestation, and the class on it is what the exit status encodes (`success`, `client-refusal`, `ledger-refusal`, …: `references/refusals-and-exit-codes.md`). Read that line from the pasted output and never ask the person for `echo $?`. A command line the parser refused (exit 2) prints its usage, and `ckeri checkpoint`, `ckeri status` and the `singular wallet` commands print their refusal as a line starting `ckeri:` or `singular:` (exit 1; exit 12 when `checkpoint` or `status` could not read the provider): the text is there to read too.
- Say what a word is before you ask for its value: Koios is the service the commands read the chain through, and the local chain needs no token (`references/config.md`).
- A deadline is given as the time left, which the refusal of the early return prints (`references/demo-452.md`, step 8), and you say that the clock keeps going while the person reads.
- After each pasted output say what it shows, then the next step. Compare it with the expected output in the journey page (a value is read from the paste, never from a file the person was asked to make); name common copy mistakes (wrong path, variable not set, the shell not in the directory you assumed).
- On a failure, diagnose from the pasted text using `references/refusals-and-exit-codes.md`. Never ask for a secret to diagnose.

## Journeys

Each page: the command and its flags, what it prints, its exit codes and refusals, what to check first.

| to do | page |
|---|---|
| create a registry (once per registry) | `references/journey-deploy.md` |
| book a new identifier | `references/journey-register.md` |
| fold a booked request | `references/journey-fold.md` |
| rotate the identifier's keys | `references/journey-advance.md` |
| return an expired request | `references/journey-return.md` |
| read a checkpoint back, qualified or not | `references/journey-read.md` |
| attest the freshness of a checkpoint (publish, mint, read, burn) | `references/journey-attestation.md` |
| check a burn against the signer's rule before signing it (`registry overlay`, `cq-rdf shacl`), or have the wallet check every bundle against them (`registry rules-package`, `cwt bundle check --rules`) | `references/journey-attestation.md` |
| sign outside the run (bundle, Singular `wallet sign`, `submit`) | `references/journey-external-signing.md` |
| the 9 December demo, step by step | `references/demo-452.md` |
| which commands you may run yourself in advisor mode, and what you never read | `references/read-only-and-secrets.md` |
| what a refusal or an exit code means, or a provider's request limit (`RateLimited`) | `references/refusals-and-exit-codes.md` |
| a submission failed to reach the chain | `references/koios-recovery.md` |

## Before any signature

Run `references/signing-checklist.md`: network, registry, which wallet pays, what the transaction does, and the written go when the network is preprod.
