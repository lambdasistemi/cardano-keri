# What `singular.json` holds

The values that stay the same from one command to the next (which chain, which provider, which registry) are typed **once**, in one file called `singular.json` in the folder the person runs the commands from. The demo shell keeps the folder it was entered from, so the file sits beside the vaults and the identifier's export. It is Singular's settings file: `ckeri registry deploy`, `register`, `advance`, `fold`, `return`, `ckeri checkpoint`, `ckeri status`, `singular registry create`, `singular registry inspect` and `singular submit` read it themselves (source: Singular's `docs/singular-node.md`, "Giving the chain, the contracts and the registry once"; probed on the built `ckeri`: `registry deploy`, `register`, `fold` and `return` got past their settings with only this file and the vault on the line). It is the one settings file of the demo and the only one the runbook uses; no other file of the skill holds a setting.

**Who writes it.** The person, once, before the first command, with the demo shell's own command `demo-settings` (preprod's Koios address and network magic 1 are built in; `--state-token` adds the registry's token; `--force` replaces a file that exists), which prints what it wrote. For a chain that is not preprod (the local test chain) there is no such command: the person saves the example below with their own editor. In advisor mode you give them the command; the file holds no secret, so you may read it afterwards, and you never write it yourself. It is the person's own file in their own folder: it never goes into the repository.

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

The order, first wins: the flag on the line, then the variable `SINGULAR_` plus the flag's name in capitals with underscores (`SINGULAR_KOIOS_URL`), then the file, then the default the command's `--help` names. The demo shell clears the environment, so in the demo there are two: the flag and the file; a flag typed on a line always wins over the file. `ckeri checkpoint` and `ckeri status` also still work with their old settings, as they always did: the YAML file (`--config-file` or `CKERI_CONFIG_FILE`, with nested `checkpoint.*` keys) and the `CKERI_` variables; a value they give is used only when the line, a `SINGULAR_` variable and `singular.json` leave that setting out.

A file that is not JSON, not one object, or holds a key the program does not read is refused in one sentence that names the file; a key that is nearly a setting's name says which one. A value is text or a number; an empty text or `null` is no setting.

One limit found on the built programs, until it is lifted:

- `singular wallet create` and `singular wallet address` ignore the file and the variable (`singular: missing --network-magic`); they take `--network-magic` on the line.

## Asking for the values

If `singular.json` does not exist, ask, one at a time: "Is this the local test chain (network magic 42) or preprod (network magic 1)?"; "What is the Koios address?" (**say first what Koios is: the service the commands read the chain through; the local chain needs no token; only some hosted services want one, so do not ask for a token file unless the person names one**); for the local chain, "Which directory is the chain's network time?". Then give them the text to save, as in the example. Mainnet: refuse. **Paths and addresses only: never a passphrase, key, seed or vault content.** The written go for preprod is not a setting: it is a message in the conversation, quoted back, each time.

## What is not a setting: the person's own notes

Two kinds of path are not in the file, and the skill has no file of its own for them: they are what the person notes down as the demo goes, and the advisor writes them into the command it gives.

- The vault file of each role (`controller.vault`, `folder.vault`, `returner.vault`): it differs from role to role, so it is `--vault` on the line, and a passphrase is never kept anywhere.
- The identifier and the signed export of its inception (`<AID>-kel.cesr`, from `kli export --files`): `--aid` and `--kli-export` on the line.

A value that is a program setting (`koios-url`, `network-magic`, `network-time`, `state-token`, `blueprint`) lives in `singular.json` under that key, and nowhere else.
