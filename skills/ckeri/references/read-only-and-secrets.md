# What you may read and run yourself, and what you never touch

Applies to **advisor mode** (the person runs everything that changes something). In **run mode** you run the commands of the journey pages yourself, but the never-read list below and the preprod stop hold in the same way.

## You may read

- The repository docs and this skill.
- Files and directories the person points to, or this skill names, as **assets**: the staged **bundle** a command wrote, the **witness files** `singular wallet sign` wrote, a **receipt file** a command was told to write (`singular submit --receipt FILE`), the **public** files of the KERI identity (the signed **inception export**, the event log, the public parts of its keystore), the wallet's public side (its addresses; its holdings through the read-only queries below), the registry identity, and the **settings file** `singular.json` (see `config.md`). The person never pastes the content of an asset.
- The output of the version and usage commands below.

## What is pasted

The output of a command the person ran is **pasted by the person**, never read from a file: do not ask them to redirect it, to `tee` it, or to save it so that you can read it, and do not read "the output" of a command they ran. When you need an output, say "run this and paste me the output". The read-only commands below you may run yourself and read directly.

## Commands you may run yourself in advisor mode

Only the ones that print usage or a version and nothing else (`kli version` is one). A read of the chain is **not** on the list: `ckeri checkpoint` and `ckeri status` take their Koios token file (`--koios-token-file`) and their settings from the person's flags, environment variables and settings file `singular.json`, and the narration of Singular's reader can append to a trace or log file, whatever the pasted command says. You cannot see those settings and have no flag that switches both off, so the person runs the read and pastes the output.

| command | why | source |
|---|---|---|
| `ckeri --help`, `ckeri <command> --help`, `singular --help`, `singular <command> --help`, `ckeri --version`, `singular --version` | prints usage or the version; checked: with a log file, a trace file sink and an unreadable token file all set in the environment, none is created or opened | the help text itself |

In run mode the person has asked you to run their journey, so you run the commands of the journey, reads included, with their settings; the never list holds the same.

Nothing else is on the list. In particular these are **not** on it; give them to the person to run, saying what they do:
- `ckeri checkpoint` and `ckeri status` (they read the token file and use the person's trace settings; they send nothing and sign nothing);

| command | why not |
|---|---|
| `ckeri registry deploy`, `register`, `fold`, `advance`, `return` | each builds and stages or sends transactions; with `--bundle FILE` it writes the bundle, and with a signer it spends. They are read as writes by Singular (`ckeri registry` writes need a signer; the registry commands have no help text, and a `--help` on a registry line is read as a line of that command, refused for what it lacks, exit 2, and a complete line with it is a write). |
| `singular wallet create` | writes a new vault file and asks for a passphrase |
| `singular wallet address`, `singular wallet sign` | open the vault, so they need its passphrase: secret material is in play (the help of `singular wallet address`, the help of `singular wallet sign`) |
| `singular submit` | sends the signed bundle (the help of `singular submit`) |
| anything that creates, moves, edits or deletes a file or directory, or changes a configuration file or a variable | writes |

## Never read, write, print, copy or ask for (and refuse even when asked)

- A vault **passphrase**: what the person types, a file holding it, a descriptor they pass with `--passphrase-fd`, the variable `SINGULAR_PASSPHRASE` (the help of `singular wallet sign` names it), a passcode file.
- The **content of a vault**: a vault file is named by path, never opened. A decrypted key, a payment signing key file (`--wallet-skey` takes one: you never open it), the output of any command that prints key material.
- The **keystore of the KERI tool** that made the identifier: its directory, its private keys, its **seed** or salt, its **passcode** file. The public export of the inception is a different file and may be read.
- **Environment variables or files holding tokens**, such as a Koios bearer token (`--koios-token-file` names a file: you pass the path, never open it) or `CKERI_*` / `SINGULAR_*` variables that carry one.
- Anything under the person's home that is a secret store (a password manager, `~/.secrets`, ssh or gpg keys).

If a diagnosis seems to need one of these, say what you need to know instead ("is the passphrase file readable by you? yes/no") and let the person look.

## Writes you hand over

Saving the settings file `singular.json`, a directory for witness files, saving an output: give the person the exact command (for example `mkdir -p DIR`) and say it writes. You do not run it in advisor mode.
