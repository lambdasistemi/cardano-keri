# Attest the freshness of a checkpoint: publish, mint, read, burn

Sources: `docs/user/attestation-journey.md`, `docs/user/signer-rules.md` and the usage each `ckeri attestation` command prints when it is refused for a missing setting. The commands are not part of the demo of 9 December; nothing below is a measured cost.

**What it is.** An attestation is a token on the chain that says: the witnesses of one registered identifier, answering at a date, reported exactly the state its checkpoint holds. A consumer that wants a checkpoint no older than a window can look for the token beside the checkpoint; that is the consumer's contract, not part of these commands. Four commands: `publish` puts the policy on the chain once, `mint` makes an attestation from a file of the witnesses' replies, `read` reports the attestations of a checkpoint, `burn` destroys one the wallet holds. They work on registries created by `ckeri` 0.7.0 as they are.

**Signs and spends.** `publish`, `mint` and `burn` each send one transaction from the funded Cardano wallet; `read` spends nothing and takes no signer. Signing is the same as for every other write: in the run (`--signing-key-vault` with the passphrase on a descriptor, or `--signing-key`) or staged (`--wallet-address` and `--bundle`) for an external signer: `references/journey-external-signing.md`.

## Before

- A registry and a registered identifier: `journey-register.md`, `journey-fold.md`. The registry is named by its state token, as for the other commands.
- A file of the replies of the identifier's witnesses, which the person gets from their own KERIA agent with `POST /states/signed` and `GET /states/signed?pre=<identifier>`. That endpoint exists only in the `signed-key-state` branch of `lambdasistemi/keria`, not in upstream KERIA and not in Veridian's agent. `ckeri` fetches nothing; do not offer to fetch the replies, and do not ask for the agent's passcode or a key to do it.
- `singular.json` as in `references/config.md`.

## Commands

Publish the policy once per network. The file the command writes is read by `mint` and `burn`:

```bash
"$ckeri" attestation publish --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --attestation-reference-out attestation-reference.json 3<"$PASSPHRASE_FILE"
```

Mint the attestation of the replies:

```bash
"$ckeri" attestation mint --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --aid "$AID" --replies replies.cesr --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

Read what the chain holds for the identifier, with no signer:

```bash
"$ckeri" attestation read --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" --aid "$AID"
```

Burn an attestation the wallet holds, by the name `read` or the mint receipt printed:

```bash
"$ckeri" attestation burn --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --token-name "$ATTESTATION_NAME" --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

## Check a burn before signing it

The chain accepts any burn of attestations without evidence. A signer handed a burn can refuse one that burns something else than the attestation they chose, with the rule `rules/attestation-burn-only-chosen.shacl.ttl` of the repository, run by `cq-rdf shacl` before signing (`ckeri wallet sign` runs a rule set package named with `--rules`, not a single rule file, and applies no rule without one). `ckeri` writes the file the rule needs, taking no signer and submitting nothing:

```bash
"$ckeri" registry overlay --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --burn-attestation "$ATTESTATION_NAME" --overlay-out signer.overlay.ttl
```

The output file is named `*.ttl` and must not exist yet. A burn is one transaction: refuse a bundle that holds any other number, since the rule judges one transaction at a time. The script that does so, the names the overlay holds and what the rule does not cover are in `docs/user/signer-rules.md`.

The wallet can run the same rules on every bundle it signs. `ckeri` writes the rule set package the wallet reads, with the overlay inside and examples of each rule. The package names no payer; the signer's own overlay, which `cwt local-overlay` writes from the signing key, supplies it when the bundle is signed:

```bash
"$ckeri" registry rules-package --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --burn-attestation "$ATTESTATION_NAME" --package-out burn-package
```

The folder must not exist yet. Name the attestation only for the burn about to be signed; the package then refuses every bundle that burns another, and every bundle of another step (a package per attestation burned). For any other step write a package without `--burn-attestation`: it is the same for every signer of that registry. The wallet tool `cwt` (release 0.8.0 or later) writes the signer's own overlay from the signing key and applies it with the package when it signs; the page `docs/user/signer-rules.md` gives those two commands and says what the package holds.

## Prints and checks

- `publish`: a receipt with `policy-id`, `reference-output`, `reference-script-bytes`. The record file is written once and not replaced; an existing file is refused by name before anything is sent. If the publication never reaches the chain, the record names an output that is not there and `mint` and `burn` say so.
- `mint`: a receipt with `attestation-name`, `attestation-output`, `attestation-replies`. A refusal names the model's clause and nothing is spent: `noReplies`, `duplicateWitness`, `unlistedWitness`, `disagreeingReplies`, `notCheckpointState` (replies of another state than the checkpoint's, the usual one after the checkpoint advanced: ask the agent again), `futureDated`, `replyNotHeld`; a file that is not a stream of replies is `malformed`. Minting has no age limit of its own.
- `read`: lines, not a receipt: `attestations`, then for each one its name, output, facts, `attestation-attested-at`, `attestation-age` (milliseconds) and `attestation-names-current-state` (`yes`, or `no` when the checkpoint has moved on). Read the verdict from that line, never from a guess about dates.
- `burn`: a receipt with `burn-transaction`. One burn removes exactly one unit; to burn two, burn twice. If units of the policy are left in the spent output it is paid back with its datum, so `read` still finds them; if none is left, what else it held (lovelace, an unrelated token) returns in a plain output with no datum. A name the wallet does not hold is refused as `nothing-held`.

Not here: fetching the replies through signify or a mailbox server.
