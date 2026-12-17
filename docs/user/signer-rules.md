# Check a transaction before you sign it

Alice holds several freshness attestations of her identifier and wants to burn one of them. She does not build the transaction herself: someone, or some program, hands her an unsigned [bundle](../wallet.md) and asks for her signature. A burn needs no evidence on chain, so the validators accept a transaction that burns every attestation she holds as readily as one that burns the one she chose. What protects the others is what Alice checks before she signs.

`ckeri` ships a rule for that check, and a command that writes the file the rule needs:

- as a holder of attestations, Alice names the attestation she chose to burn and refuses any transaction that burns another one, or more than that one;
- as a signer, she gets the hashes of a registry's scripts from the registry's state token alone, without working out any hash herself;
- as a reader, you learn below which other checks are not covered yet, and why.

The rule is checked by `cq-rdf` of [cardano-ledger-rdf](https://github.com/lambdasistemi/cardano-ledger-rdf), release 0.4.0.0, which you run yourself before signing (`nix shell github:lambdasistemi/cardano-ledger-rdf/v0.4.0.0#cq-rdf`; the commands below also use `jq`). `ckeri wallet sign` does not run rule files: it signs what it is given. `ckeri registry overlay` is not in the releases up to 0.9.0; this page describes `ckeri` built from the main branch.

## The signing flow

```mermaid
flowchart TB
    bundle["unsigned bundle"] --> body["transaction graph<br/>cq-rdf body"]
    chain["registry on chain"] --> overlay["your overlay<br/>ckeri registry overlay"]
    choice["attestation you chose"] --> overlay
    body --> check["rule check<br/>cq-rdf shacl"]
    overlay --> check
    rules["your rule files"] --> check
    check -->|no violation| sign["ckeri wallet sign"]
    check -->|a violation, or any error| stop["do not sign"]
```

The bundle comes from whoever built it and carries the transactions; its `effects` lines are what the writer claims and are not checked. The graph is built from the transaction bytes. The overlay and the rule files come from you, never from whoever built the bundle.

## Write your overlay

The overlay names a registry's scripts by their hashes and, when you are about to burn, the attestation you chose:

```bash
ckeri registry overlay --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --burn-attestation "$TOKEN_NAME" --overlay-out signer.overlay.ttl
```

The command takes no signer, submits nothing and writes one file. It reads the registry from the chain by its state token (`--registry` with the registry's address also works). `$TOKEN_NAME` is the 64 hexadecimal digits of the attestation's name, as the `attestation` line of [`ckeri attestation read`](attestation-journey.md) prints it. Take it from your own read, not from the message that asks you to sign.

Name the file `*.ttl`: `cq-rdf` chooses how to read it from the extension. The command refuses a state token the chain does not resolve, a registry of an earlier generation and an existing output file, with exit status 10 and nothing written; a line it cannot read ends with status 2.

The file holds these entities. The names are stable: rule files find the hashes by them.

| name | what it is |
|---|---|
| `ckeri.application` | the application script of the registry |
| `ckeri.state-program` | the script that holds the registry's state |
| `ckeri.checkpoint` | the checkpoint validator |
| `ckeri.freshness-attestation-policy` | the policy that mints and burns attestations |
| `signer.burn-attestation` | the attestation you chose: the policy and the token name; present only with `--burn-attestation` |

Write the overlay with `--burn-attestation` only for the burn you are about to sign. While it names an attestation, the rule refuses every transaction that does not burn it.

## The rule

The file `rules/attestation-burn-only-chosen.shacl.ttl` of the repository reports a violation when the overlay names a chosen attestation and the transaction does not burn exactly that one:

- the chosen attestation is not burnt in a quantity of one, or
- any other asset is burnt.

With no chosen attestation in the overlay it reports nothing. It does not judge what a transaction mints. It states the burn step of the model (`CardanoKeri.Freshness.Action.burn`): the holder removes the one token named, and nothing else changes. The whole file:

```turtle
--8<-- "rules/attestation-burn-only-chosen.shacl.ttl"
```

## Run the check

A burn you decided on is one transaction. The rule judges one transaction at a time and does not add two up: if you hold two attestations of the same name, two transactions that each burn one of them both pass. So the check below refuses a bundle that does not hold exactly one transaction, before it looks at it.

Copy the rule file into a folder of your own, here `my-rules`. Save these lines as `check.sh` and run `bash check.sh`:

```bash
count=$(jq '.transactions | length' burn.bundle) || exit 1
if [ "$count" != 1 ]; then
  echo "the bundle holds $count transactions, not one: do not sign" >&2
  exit 1
fi
jq '.transactions[0].envelope' burn.bundle > tx.json || exit 1
cq-rdf body --in tx.json > graph.ttl || exit 1
cq-rdf overlay --in signer.overlay.ttl >> graph.ttl || exit 1
cq-rdf shacl --shapes my-rules < graph.ttl || exit 1
```

Sign only when the script ends with no error, and sign the very `burn.bundle` it read. A violation makes `cq-rdf shacl` exit 1 and print a report with `sh:conforms  false` and the rule's message.

!!! warning "A folder with no rule passes everything"
    `cq-rdf shacl` reads the files named `*.shacl.ttl` of the folder you give it. If the folder is the wrong one, or the file is named otherwise, there is nothing to check and the exit is 0. Before you rely on a pass, see the rule refuse once: write a second overlay with `--burn-attestation` set to a name you do not hold, run the check with it, and expect a violation.

## Checks that wait for the graph

The transaction graph does not yet read the fields inside `ckeri`'s datums and redeemers. These checks compare such a field with what you chose, so no rule for them is shipped:

| transaction | what you cannot yet check with a rule |
|---|---|
| registry deploy | the registration cost, minimum tip, processing time and booking width; the checkpoint credential and fault bound |
| register | the deposit you chose, the refund address, the identifier and the registry |
| fold, return | that the registry named is the one you meant |
| advance | which output gets the premium, and whether the freeze bond is funded |

No rule checks these fields yet; a pass says nothing about them.

## Checks left to whoever assembles the transaction

The model says nothing about the following, so no rule can claim to enforce it. They are choices of the program that builds the transaction, and you trust that program for them:

| what | why it matters to you |
|---|---|
| collateral and its return | it is taken if a script fails |
| where a reference script is published | the output holds lovelace of the signer |
| where the tokens of a preparatory mint go | the output holds lovelace of the signer |
| where the tip of a returned request goes | whoever builds the return may keep it |

## Where each statement is checked

| statement of this page | the check that establishes it |
|---|---|
| the overlay names the scripts of the registry the chain resolves for the state token, and the chosen attestation | `RegistryOverlayCommandSpec`, and on a devnet the shard `e2e-registry-attestation` for a registry `ckeri registry deploy` created |
| the refusals, with nothing written | `RegistryOverlayCommandSpec` and `RegistryOverlayLineSpec` |
| the rule passes a burn of the chosen attestation and refuses a burn of another one | the check `attestation-burn-rule` on example graphs, and `e2e-registry-attestation` on a burn signed and submitted on a devnet |
| the rule refuses a burn of two attestations, a quantity of two and a mint of the chosen one | the check `attestation-burn-rule` |
| the script of this page | no check of this repository runs it |

These checks run the rule on particular transactions. They do not prove that it judges every transaction as the model's burn step does.
