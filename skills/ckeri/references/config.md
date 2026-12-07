# The settings file: `singular.json`

The values that stay the same from one command to the next (which chain, which provider, which registry) are typed **once**, in one file called `singular.json` in the folder the person runs the commands from. The demo shell keeps the folder it was entered from, so the file sits beside the vaults and the identifier's export. It is Singular's settings file: `ckeri registry deploy`, `register`, `advance`, `fold`, `return`, `singular registry create`, `singular registry inspect` and `singular submit` read it themselves (source: Singular's `docs/singular-node.md`, "Giving the chain, the contracts and the registry once"; probed on the built `ckeri`: `registry deploy`, `register`, `fold` and `return` got past their settings with only this file and the vault on the line). No other configuration file exists: not `CKERI_CONFIG_FILE`, not a YAML file, not a file of the skill.

**Who writes it.** The person, once, with their own editor, before the first command (the demo shell holds no editor). In advisor mode you give them the path and the exact text; the file holds no secret, so you may read it afterwards, and you never write it yourself. It is the person's own file in their own folder: it never goes into the repository.

## The keys

One flat JSON object. A key is the flag's name without its dashes.

| key | flag | for | notes |
|---|---|---|---|
| `koios-url` | `--koios-url` | every chain command | the Koios-compatible address the commands read the chain through; preprod: `https://preprod.koios.rest/api/v1`; the local chain prints its own as `providerUrl` when it starts |
| `network-magic` | `--network-magic` | every chain command | `1` preprod, `42` the local chain; mainnet is refused |
| `network-time` | `--network-time` | the local chain only | the directory the local chain prints as `networkTimeDirectory`; on preprod leave it out (the recording packaged with the program is the default) |
| `state-token` | `--state-token` | every registry command after the deploy | `POLICY.NAME`, hex, printed as `stateToken` by `registry deploy`; the file does not have it until the deploy has run, so it is **added** then (the deploy step says so) |
| `blueprint` | `--blueprint` | only when it is not the shell's default | the demo shell gives every `ckeri` the blueprint of its own build (the variable `CKERI_BLUEPRINT`), so the key stays out of the file |
| `koios-token-file` | `--koios-token-file` | a hosted provider that wants a token | optional; the file is never opened by the skill; not needed on the local chain or with the preprod address above |

Example, preprod (the whole file of the demo until the deploy):

```json
{
  "koios-url": "https://preprod.koios.rest/api/v1",
  "network-magic": 1
}
```

After the deploy, the same file with the registry added:

```json
{
  "koios-url": "https://preprod.koios.rest/api/v1",
  "network-magic": 1,
  "state-token": "POLICY.NAME"
}
```

(On the local chain the file has `network-time` as well, and `network-magic` is 42.)

## What stays on the command line

What differs from one command to the next, or from one role to the next, is not a setting:

- `--vault` is on every line that signs: the controller, the folder and the returner each have their own vault.
- The passphrase is never in the file (a file that names one is refused): it is typed at the terminal's hidden prompt.
- What a command works on: `--kli-export` (a booking), `--pending` and `--request` (a request), `--aid` (a read), `--deposit`.
- The registry terms of a deploy (`--registration-cost`, `--minimum-tip`, `--process-time`, `--booking-width`, `--minimum-ada`, `--max-equivocators`): they belong to that one command.

## Precedence, and what the file does not cover

The order, first wins: the flag on the line, then the variable `SINGULAR_` plus the flag's name in capitals with underscores (`SINGULAR_KOIOS_URL`), then the file, then the default the command's `--help` names. The demo shell clears the environment, so in the demo there are two: the flag and the file; a flag typed on a line always wins over the file.

A file that is not JSON, not one object, or holds a key the program does not read is refused in one sentence that names the file; a key that is nearly a setting's name says which one. A value is text or a number; an empty text or `null` is no setting.

Two limits found on the built programs, until they are lifted:

- `ckeri checkpoint` and `ckeri status` do not read the file yet (they answer `cannot open --manifest path deploy/preprod/m1-manifest.json`): they read it after the separate settings change for those two commands. Until it lands they take the settings as flags, `--koios-url`, `--network-magic`, `--blueprint`, `--state-token` and, on the local chain, `--network-time`. The runbook gives the short line and, beside it, the long one that works today.
- `singular wallet create` and `singular wallet address` ignore the file and the variable (`singular: missing --network-magic`); they take `--network-magic` on the line.

## Asking for the values

If `singular.json` does not exist, ask, one at a time: "Is this the local test chain (network magic 42) or preprod (network magic 1)?"; "What is the Koios address?" (**say first what Koios is: the service the commands read the chain through; the local chain needs no token; only some hosted services want one, so do not ask for a token file unless the person names one**); for the local chain, "Which directory is the chain's network time?". Then give them the text to save, as in the example. Mainnet: refuse. **Paths and addresses only: never a passphrase, key, seed or vault content.** The written go for preprod is not a setting: it is a message in the conversation, quoted back, each time.
