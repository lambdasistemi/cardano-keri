# Deploy a registry (once per registry)

Sources: `docs/user/registry-journey.md` "Deploy"; the usage `ckeri registry deploy` prints when it is refused for a missing setting (the registry commands have no help text).

**Signs and spends.** Publishes the registry's scripts and creates the registry: eight transactions signed by the deployer's wallet (`registry-journey.md`: "script publication, the checkpoint deposit, fees and collateral"). Do not run it for a registry that exists already: the demo registry on preprod exists, the deployment owner names its state token.

## Before

- The chain is up; for the local chain it must run with **epochs of 500 slots**, not the default 100: with 100-slot epochs the second deploy body is refused as expired (`registry-journey.md`, the sentence after the `devnet` command).
- the wallet configuration file (the chain: `koios-url`, `network-magic`, and `network-time` on the local chain only) and `singular.json` (the registry: `blueprint` (only when it is not the demo shell's own)). The person's own note, not a file of the skill: the controller's vault file (`--signing-key-vault`).
- The attested blueprint is built from the same revision as `ckeri` (`registry-journey.md`).
- The person chooses the registry's terms once: `--registration-cost`, `--minimum-tip`, `--process-time` (milliseconds), `--booking-width` (milliseconds), `--minimum-ada`, `--max-equivocators` (the nonnegative bound on historical witnesses that may sign conflicting rotations; recorded at genesis). The guide's example values: registration cost 1000000, minimum tip 500000, process time 120000, booking width 90000, minimum ada 5000000, max equivocators 0.
- **Why 0.** With a fault bound F and N witnesses in the outgoing pool, a rotation needs receipts from floor((N + F) / 2) + 1 of them. With F = 0 that is a plain majority of the outgoing pool; two such majorities share a witness, so the guarantee holds as long as no historical witness signs both of two conflicting rotations, and that is all 0 assumes. A larger F never asks for fewer outgoing receipts, asks for more on some roster sizes (the requirement grows by one each time N + F reaches an even number: with five outgoing witnesses F = 0 asks for three receipts and F = 1 asks for four, with six both ask for four), and tolerates up to F such witnesses; use another value only with a reason the person gives, and write the reason beside the command (`docs/design/joint-witness-confirmation.md`).
- **The booking width covers signing outside the run.** `--booking-width` is how long a staged booking's transactions stay valid (its interval starts at the chain tip and is no wider than the width), so it must cover the time to sign outside the run (`journey-external-signing.md`): the example's 90000, with a process time of 120000, at least as long. With 5000 (5 seconds) a bundle expired before it was signed on a local devnet. On a public network it must also hold a block: preprod makes a block about every 20 seconds, so a width of 5000 (5 slots) holds one with probability 1 - 0.95^5, about 23 % (issue 666). The terms are fixed at the deploy. The interval is as many whole slots as fit in the width and in the node's forecast horizon, counted from the tip, so it can be shorter than the width; the booking's receipt prints `intended-width-ms` and `actual-width-ms`.
- **The minimum ADA rule.** The application's minimum ADA must be the checkpoint validator's, 5000000 lovelace; the deploy refuses another value before any transaction with "the application's minimum ADA is not the checkpoint validator's: no pending output could match it". The release's termination carrier (1500000 lovelace) plus `--minimum-tip` must fit within the minimum ADA, so the minimum tip is at most 3500000 lovelace.

## Command

```bash
"$ckeri" registry deploy --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 --blueprint "$BLUEPRINT" \
  --registration-cost 1000000 --minimum-tip 500000 --process-time 120000 --booking-width 90000 \
  --minimum-ada 5000000 --max-equivocators 0 \
  3<"$PASSPHRASE_FILE"
```

Meaning of the pieces: `--signing-key-vault FILE` with `--passphrase-fd N` signs in the run from the person's vault, the passphrase read from descriptor 3 opened from a file the person holds (the skill never opens it). Instead of `--signing-key-vault`: `--wallet-address ADDR --bundle FILE` (stage for external signing, `journey-external-signing.md`) or `--signing-key FILE` (a key file; do not use it for a person's own wallet).

## Prints

A JSON receipt. The field to keep is **`stateToken`** (`POLICY.NAME`, hex): the registry is named by it in every later command and by every other role; no file of the deployment is kept or passed (`registry-journey.md`). The command writes no file unless asked (`--release-identity-out FILE`, `--reference-record-out FILE`); without them the receipt holds the release identity under `releaseIdentity` and the reference record under `referenceOutputs`, and nothing later reads either, so a second deploy in the same folder is not refused. A deploy staged for external signing (`--wallet-address` with `--bundle`) writes no file and its receipt holds neither key: it names the registry under `expected` (`expected.stateToken`, `expected.registry`). Check `stateToken` matches `^[0-9a-f]{56}\.[0-9a-f]{64}$`. Write it into `singular.json` as `state-token`: in the demo, `demo-settings --state-token <STATE_TOKEN> --force` writes the file again with it (`references/demo-452.md`, step 2); elsewhere, add the key by hand.

## Exit codes and refusals

Exit 0 on success; refusals before anything is sent exit 10; see `refusals-and-exit-codes.md`. `ckeri registry deploy` also refuses, before any transaction and by name, a premium that cannot fund the output that pays it (`premium-below-output-minimum`, `docs/user/register-on-a-local-devnet.md`, "Limits"). On a local chain whose epochs are 100 slots the run stops at the second body with a refusal naming the validity interval: restart the chain with 500-slot epochs and deploy a fresh registry.

## After

Next: `journey-register.md`.

## Not documented

A total price for a deployment: the guides give per-step fees of the runs they show and no total for deploying a registry. Quote only the figures a receipt shows and say the total is not documented.
