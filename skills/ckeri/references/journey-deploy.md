# Deploy a registry (once per registry)

Sources: `docs/user/registry-journey.md` "Deploy"; `ckeri registry deploy --help`.

**Signs and spends.** Publishes the registry's scripts and creates the registry: ten transactions (nine publications, then the registry) signed by the deployer's wallet (`registry-journey.md`: "script publication, the checkpoint deposit, fees and collateral"). A later build sends fewer when a key file is used and the wallet already published some of the scripts ("Running it again", below). *(from the next release)* Do not run it for a registry that exists already: the demo registry on preprod exists, the deployment owner names its state token.

## Before

- The chain is up. A local chain needs epochs long enough for the run: the demo shell's `devnet` has 900 slots (90 seconds). A chain on which the deploy's transactions would expire before they are sent is refused by name (`window-too-short`) before anything is built.
- the wallet configuration file (the chain: `koios-url`, `network-magic`, and `network-time` on the local chain only) and `singular.json` (the registry: `blueprint` (only when it is not the demo shell's own)). The person's own note, not a file of the skill: the controller's vault file (`--signing-key-vault`).
- The attested blueprint is built from the same revision as `ckeri` (`registry-journey.md`).
- The person chooses the registry's terms once: `--registration-cost`, `--minimum-tip`, `--process-time` (milliseconds), `--booking-width` (milliseconds), `--max-equivocators` (the nonnegative bound on historical witnesses that may sign conflicting rotations; recorded at genesis). The guide's example values: registration cost 1000000, minimum tip 500000, process time 120000, booking width 90000, max equivocators 0.
- **Why 0.** With a fault bound F and N witnesses in the outgoing pool, a rotation needs receipts from floor((N + F) / 2) + 1 of them. With F = 0 that is a plain majority of the outgoing pool; two such majorities share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations, and that is all 0 assumes. A larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; use another value only with a reason the person gives, and write the reason beside the command (`docs/design/joint-witness-confirmation.md`).
- **The booking width covers signing outside the run.** `--booking-width` is how long a staged booking's transactions stay valid (its interval starts at the chain tip and is no wider than the width), so it must cover the time to sign outside the run (`journey-external-signing.md`): the example's 90000, with a process time of 120000, at least as long. With 5000 (5 seconds) a bundle expired before it was signed on a local devnet. On a public network it must also hold a block: preprod makes a block about every 20 seconds, so a width of 5000 (5 slots) holds one with probability 1 - 0.95^5, about 23 % (issue 666). The terms are fixed at the deploy. The interval is as many whole slots as fit in the width and in the node's forecast horizon, counted from the tip, so it can be shorter than the width; the booking's receipt prints `intended-width-ms` and `actual-width-ms`.
- **The minimum ADA is the release's.** The minimum ADA of a checkpoint output is the release's, 5000000 lovelace (5 ADA), and it is not chosen at deploy: the command has no flag for it. The release's termination carrier (1500000 lovelace) plus `--minimum-tip` must fit within the minimum ADA, so the minimum tip is at most 3500000 lovelace.

## Command

```bash
"$ckeri" registry deploy --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 --blueprint "$BLUEPRINT" \
  --registration-cost 1000000 --minimum-tip 500000 --process-time 120000 --booking-width 90000 \
  --max-equivocators 0 \
  3<"$PASSPHRASE_FILE"
```

Meaning of the pieces: `--signing-key-vault FILE` with `--passphrase-fd N` signs in the run from the person's vault, the passphrase read from descriptor 3 opened from a file the person holds (the skill never opens it). Instead of `--signing-key-vault`: `--wallet-address ADDR --bundle FILE` (stage for external signing, `journey-external-signing.md`) or `--signing-key FILE` (a key file; do not use it for a person's own wallet).

## Prints

A JSON receipt. The field to keep is **`stateToken`** (`POLICY.NAME`, hex): the registry is named by it in every later command and by every other role; no file of the deployment is kept or passed (`registry-journey.md`). The command writes no file unless asked (`--release-identity-out FILE`, `--reference-record-out FILE`); without those the receipt holds the release identity under `releaseIdentity` and the reference record under `referenceOutputs`, and nothing later reads either, so a second deploy in the same folder is not refused. A later build also writes the state token into the settings file (below). *(from the next release)* A deploy staged for external signing (`--wallet-address` with `--bundle`) writes no file and its receipt holds neither key: it names the registry under `expected` (`expected.stateToken`, `expected.registry`). Check `stateToken` matches `^[0-9a-f]{56}\.[0-9a-f]{64}$`. The deploy writes it into `singular.json` as `state-token` once the registry is on the chain (into the file `--config` or `SINGULAR_CONFIG` names, when one does), keeps the file's other keys, and says `state token recorded in …`. *(from the next release)* A file that names another registry, or that does not hold one JSON object, is left as it is: the deploy says so, prints the `ckeri registry use` line that records the token, and the receipt carries the line as `recordCommand`; the deploy itself ends as it would have. *(from the next release)* A deploy staged for external signing has put nothing on the chain yet: once `ckeri status` shows the registry, run the line in `recordCommand`. *(from the next release)*

## When the deploy stops

*(from the next release)*

The receipt says in `registryCreation` whether the registry exists. At a terminal the same is said in words before the summary.

| `registryCreation` | what it means | what to do |
|---|---|---|
| `created` | the registry's creation is on the chain: the registry exists and is complete. The receipt carries `stateToken` and `registry`, and the state token is written to `singular.json` as after a success | do not deploy again; use `stateToken` as from a run that succeeded |
| `unknown` | nothing shows whether the creation is on the chain: it was sent and not seen, the run ended without saying whether it was sent, or it was built again after its window closed and the new body is not seen on the chain. The receipt carries `stateToken`, `registry` and `statusCommand` | before anything else run the line in `statusCommand`, with any KERI identifier in place of `AID` (and, when the line has `FILE`, the path of the file that holds your provider token). A `checkpoint` line in the answer: the registry exists, do not deploy again. `registry-unresolved`: the provider shows no usable registry under that token; a new one can take a few minutes to appear, so run the line again, and look on the chain for the transactions the run named, before any new deploy. Nothing was written to `singular.json`: once the line shows the registry, run the one in `recordCommand` |
| `not-created` | this run created no registry. The receipt carries no `stateToken` | the publications that landed stay paid for; a run again with the same key file uses the scripts this wallet already published and publishes only the others (a vault run publishes everything anew) |

A run from a vault that stops after building can carry an `expected` object in its receipt: it is what the run set out to make, not what exists.

A refusal before the run starts (of the line, the blueprint or a file the deploy was asked to write) has no `registryCreation` field: nothing was sent.

## Running it again

In release 0.15.0 a second `deploy` publishes everything again, however it signs, a key file included, so the wallet needs the whole amount again.

### In a later build

*(from the next release)*

With a key file (`--signing-key FILE`), `deploy` run again, after a stop or for a second registry, publishes only the scripts the paying wallet does not already carry. Before the first transaction is sent, the screen names each script it uses, then one sentence:

```
already on the chain, used: publish-application TXID#N
keep these outputs unspent: every registry that uses one shares it, and if no other output on the chain carries that script, spending it to take its ada back stops them all
```

The receipt names the same outputs in `alreadyPublished` (`step`, `output`), with no fee for them. The money asked for covers only what is still to be published.

**Outputs to leave unspent.** Registries of the same wallet and terms share their published scripts. If no other output on the chain carries a script, spending the output that does, to take its ada back, stops all of those registries until the script is published again. After a stopped deploy, leave also unspent the output the screen names in `leave TXID#N unspent: …`: the registry is created from it.

With a vault (`--signing-key-vault`) or an external signer (`--wallet-address` with `--bundle`), nothing is reused: a second run publishes everything again and the wallet needs the whole amount again.

## Exit codes and refusals

Exit 0 on success; a refusal by name before anything is sent exits 10, a line the parser refuses exits 2; see `refusals-and-exit-codes.md`. `ckeri registry deploy` also refuses, before any transaction and by name, a premium that cannot fund the output that pays it (`premium-below-output-minimum`, `docs/user/register-on-a-local-devnet.md`, "Limits"). `window-too-short` says how long a transaction built now can still reach the chain and how long the run needs: wait that long and run it again; if it refuses again, restart the local chain with longer epochs.

## After

Next: `journey-register.md`.

## Not documented

A price fixed in advance for a deployment: fees move with the chain's parameters. What two deployments cost is in `demo-452.md`, step 1; quote it with its date and its chain.
