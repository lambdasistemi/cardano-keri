# First-run interview and configuration file

The skill keeps the person's values in one file outside the repository, so that no worktree reset or `git clean` loses it and nothing of the person is committed:

`${XDG_CONFIG_HOME:-$HOME/.config}/ckeri/skill.json`

If it does not exist, ask the questions below one at a time, write the file, read it back to the person, and tell them where it is. **Name the HOME before you write it**: the file goes under the HOME the person's shell has when it runs the commands, which in the demo shell is the HOME of the terminal that entered it (the entry command keeps `HOME`); say "I will write it at <that HOME>/.config/ckeri/skill.json" and let the person correct the directory first. **Before the questions about the provider, say in plain words what Koios is: the service the commands read the chain through. The local chain answers at its own address and needs no token; only some hosted services want one. Do not ask for a token file until you have said this, and then only for a hosted service; a person who has none is not blocked, and you never ask them to look for one.** **Paths only: never a passphrase, key, seed or vault content.** Do not ask for a value the person can only give by opening a secret.

| field | question | notes |
|---|---|---|
| `network` | "Is this the local test chain (magic 42) or preprod (magic 1)?" | `devnet` or `preprod`. `registry-journey.md` runs the local chain at magic 42; the preprod magic is 1 (the help of `singular submit`). Mainnet: refuse. |
| `network_magic` | derived from `network` | 42 or 1 |
| `koios_url` | "What is the Koios-compatible provider URL?" | the local chain prints it as `providerUrl` when it starts (`docs/user/registry-journey.md`); preprod: the URL the deployment owner gives |
| `koios_token_file` | "Is there a file holding a Koios bearer token? Give its path." | optional, and not needed on the local chain: skip the question there; the file is never opened by the skill |
| `network_time_dir` | "Which directory holds the network time of this chain?" | the local chain prints it as `networkTimeDirectory`; preprod: the preprod recording packaged with the program is the default (the help of `singular submit`), leave empty |
| `blueprint` | "Where is the attested blueprint file?" | built from the same revision as `ckeri`, `nix build ./offchain#plutus-blueprint` (`registry-journey.md`) |
| `vaults.controller`, `vaults.folder`, `vaults.returner` | "Which vault file does each role use? Give the paths." | roles of the demo; one person may hold all three; paths only |
| `state_token` | "What is the registry's state token (POLICY.NAME, hex)?" | printed as `stateToken` by `registry deploy`; for a registry that exists already, the deployment owner gives it |
| `aid` | "What is the identifier (AID) to register?" | the 44-character qualified identifier printed by the KERI tool when the identifier was created |
| `inception_export` | "Where is the signed inception export of that identifier?" | a file the KERI tool wrote; path only |

Example (illustrative values only, never committed):

```json
{
  "network": "devnet",
  "network_magic": 42,
  "koios_url": "http://127.0.0.1:PORT/api/v1",
  "network_time_dir": "/path/to/facade-time/current",
  "blueprint": "/path/to/plutus-blueprint",
  "vaults": {"controller": "/path/to/controller.vault", "folder": "/path/to/folder.vault", "returner": "/path/to/returner.vault"},
  "state_token": "POLICY.NAME",
  "aid": "E...",
  "inception_export": "/path/to/inception.cesr"
}
```

Rules:

- A field the person does not have yet stays absent; say what produces it (the journey page that prints it) and add it later.
- The written go for preprod is **not** a config field: it is a message in the conversation, quoted back, each time.
- Passphrases are given by the person at their own terminal or on a descriptor they hold (`--passphrase-fd N`, see the journey pages); the skill never sees them.
