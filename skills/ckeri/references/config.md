# Where the settings are: the wallet configuration file and `singular.json`

The values that stay the same from one command to the next are typed **once**, in two files, because they belong to two owners.

- **The chain and the signer** (which network, which provider, which key or vault) are the shared settings of the wallet library. Every `ckeri` command reads them the same way: the `ckeri wallet` commands, the `ckeri registry` and `ckeri attestation` commands, `ckeri checkpoint` and `ckeri status`. They live in the **wallet configuration file**, `$XDG_CONFIG_HOME/cwt/config.yaml` (under `~/.config/cwt/` when the variable is not set), or in the variables `CWT_KOIOS_URL`, `CWT_KOIOS_TOKEN_FILE`, `CWT_NETWORK_MAGIC`, `CWT_NETWORK_TIME`, `CWT_SIGNING_KEY`, `CWT_SIGNING_KEY_VAULT`, `CWT_VAULT_IDENTITY`, or on the line as the flags of the same names. `ckeri wallet --help` lists them.
- **The registry** (which registry, which contracts) is `singular.json` in the folder the person runs the commands from: the `ckeri registry` and `ckeri attestation` commands, `ckeri checkpoint`, `ckeri status` and the `singular registry create` and `singular registry inspect` commands read it themselves (source: Singular's `docs/singular-node.md`, "Giving the chain, the contracts and the registry once"). It holds nothing of the chain and nothing of the signer: a key for one is refused by name.

The demo shell keeps the folder it was entered from, so `singular.json` sits beside the vaults and the identifier's export. No other file of the skill holds a setting.

**Who writes them, and when.** The person, once for each chain, with the demo shell's own command `demo-settings`, which prints what it wrote: on preprod before the wallets; on a local test chain after the chain is up, since the provider's address and the network-time folder are what the chain prints when it starts. With no chain flag it is preprod (its Koios address and network magic 1 are built in); for any other test chain it takes `--koios-url`, `--network-magic` and `--network-time` together. `--state-token` alone writes the registry's token and changes nothing else. It writes `singular.json` only when the file is absent or holds nothing but `{}` or one state token: a file with anything else (a `blueprint`, say) is left as it is. A later build adds the key there with `ckeri registry use`. *(from the next release)* `--force` replaces files that exist and says first what it does not keep. `demo-settings --show` prints what both files hold and names what is missing, unreadable or unknown, a mainnet magic and a network-time folder that lacks one of its three files; it writes nothing and exits 0 only when the files are complete. It does not ask the provider, so it does not check that the address answers, that the magic is the chain's, or that the state token names a registry. In advisor mode you give them the command; the files hold no secret, so you may read them afterwards, and you never write them yourself. They are the person's own files: they never go into the repository.

## The wallet configuration file

A YAML file; a key is the flag's name without its dashes.

| key | flag | notes |
|---|---|---|
| `koios-url` | `--koios-url` | the Koios-compatible address the commands read the chain through; preprod: `https://preprod.koios.rest/api/v1`; the local chain prints its own as `providerUrl` when it starts |
| `network-magic` | `--network-magic` | `1` preprod, `42` the local chain; the registry commands refuse mainnet |
| `network-time` | `--network-time` | the local chain only: the directory it prints as `networkTimeDirectory`; on preprod leave it out (the recording packaged with the program is the default) |
| `koios-token-file` | `--koios-token-file` | a hosted provider that wants a token; optional; the file is never opened by the skill |

Example, preprod:

```yaml
koios-url: https://preprod.koios.rest/api/v1
network-magic: 1
```

(On the local chain the file has `network-time` as well, and `network-magic` is 42: `demo-settings --koios-url <PROVIDER_URL> --network-magic 42 --network-time <NETWORK_TIME_DIRECTORY>`.)

## `singular.json`

One flat JSON object. A key is the flag's name without its dashes.

| key | flag | for | notes |
|---|---|---|---|
| `state-token` | `--state-token` | every registry command after the deploy | `POLICY.NAME`, hex, printed as `stateToken` by `registry deploy`. A later build writes it here once the registry is on the chain, and has `ckeri registry use` to record one you have from elsewhere. *(from the next release)* |
| `blueprint` | `--blueprint` | only when it is not the shell's default | the demo shell gives every `ckeri` the blueprint of its own build (the variable `CKERI_BLUEPRINT`), so the key stays out of the file |

Before the deploy the file is empty: `{}`, or not there. After it:

```json
{
  "state-token": "POLICY.NAME"
}
```

*(from the next release)* **Who writes it.** `ckeri registry deploy`, once it sees the registry on the chain, also when the run then stops. For a registry deployed elsewhere, or one the deploy did not write, on any chain:

```sh
ckeri registry use --state-token POLICY.NAME
```

*(from the next release)* It reads no chain, signs nothing and needs no network. The file it writes is the one `--config` names, else `SINGULAR_CONFIG`, else `singular.json` in the folder it is run from; it is created when there is none, its other keys stay, and it is written whole or not at all. A file that already names this registry is not touched. A file that names another registry (`state-token` or `registry`) is left as it is and the command exits 10 naming both; `--replace` puts the new one in its place. A file that does not hold one JSON object is never touched. One `ckeri` at a time writes it, through a new file beside it (`singular.json.ckeri-writing`): another one waits two seconds, then exits 10 with `another ckeri is writing FILE; if none runs, remove FILE.ckeri-writing` (a run that was killed can leave that file). A link is followed, so the file it names is written and the link stays. A name that is an address (one with `://` in it or beginning `http:/` or `https:/`; or, where no file has the name, one with a user and a password before an `@`), given by `--config` or `SINGULAR_CONFIG`, or a link that leads to one, is no settings file's: every command that reads a settings file, `wallet` commands among them, exits 2 before anything is read, sent or paid, and repeats nothing of it. `--help` and `--version` still answer.

## What stays on the command line

What differs from one command to the next, or from one role to the next, is not a setting:

- `--signing-key-vault` is on every line that signs: the controller, the folder and the returner each have their own vault.
- The passphrase is never in a file (a file that names one is refused): it is typed at the terminal's hidden prompt.
- What a command works on: `--kli-export` (a booking), `--pending` and `--request` (a request), `--aid` (a read), `--deposit`.
- The registry terms of a deploy (`--registration-cost`, `--minimum-tip`, `--process-time`, `--booking-width`, `--max-equivocators`): they belong to that one command.

## Precedence, and the names that were removed

The order, first wins: the flag on the line, then the `CWT_` variable, then the wallet configuration file for the chain and the signer; the flag on the line, then the variable `SINGULAR_` plus the flag's name in capitals with underscores (`SINGULAR_STATE_TOKEN`), then `singular.json` for the registry. The demo shell clears the environment, so in the demo there are two: the flag and the file; a flag typed on a line always wins over a file.

These names are removed, with no transition, and a command that finds one refuses by name and says what replaces it: the variables `CKERI_KOIOS_URL`, `CKERI_KOIOS_TOKEN_FILE`, `CKERI_NETWORK_MAGIC`, `CKERI_NETWORK_TIME`, `CKERI_VAULT`, `CKERI_SIGNING_KEY_FILE`, and the `SINGULAR_` variables of the network, the provider, the vault and the passphrase; the flags `--wallet-skey` (now `--signing-key`) and `--vault` (now `--signing-key-vault`); the keys `koios-url`, `koios-token-file`, `network-magic`, `network-time`, `vault` and `wallet-skey` of `singular.json` and of the YAML file of `ckeri checkpoint` and `ckeri status` (the YAML file is read as YAML, so a quoted key or a key inside a `{...}` mapping is refused the same way). If the person's old scripts or files still carry one, the refusal is the answer: move the value to the wallet configuration file.

A file that is not JSON (or not YAML), not one object, or holds a key the program does not read is refused in one sentence that names the file; a key that is nearly a setting's name says which one. A value is text or a number; an empty text or `null` is no setting.

## Asking for the values

If the wallet configuration file does not exist, ask, one at a time: "Is this the local test chain (network magic 42) or preprod (network magic 1)?"; "What is the Koios address?" (**say first what Koios is: the service the commands read the chain through; the local chain needs no token; only some hosted services want one, so do not ask for a token file unless the person names one**); for the local chain, "Which directory is the chain's network time?". Then give them the `demo-settings` command with those values. Mainnet: refuse. **Paths and addresses only: never a passphrase, key, seed or vault content.** The written go for preprod is not a setting: it is a message in the conversation, quoted back, each time.

## What is not a setting: the person's own notes

Two kinds of path are not in a file, and the skill has no file of its own for them: they are what the person notes down as the demo goes, and the advisor writes them into the command it gives.

- The vault file of each role (`controller.vault`, `folder.vault`, `returner.vault`): it differs from role to role, so it is `--signing-key-vault` on the line, and a passphrase is never kept anywhere.
- The identifier and the signed export of its inception (`<AID>-kel.cesr`, from `kli export --files`): `--aid` and `--kli-export` on the line.

A value that is a registry setting (`state-token`, `blueprint`) lives in `singular.json` under that key, and a value that is a chain or signer setting (`koios-url`, `network-magic`, `network-time`) lives in the wallet configuration file, and nowhere else.
