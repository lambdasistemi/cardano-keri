# Attest the freshness of a checkpoint

Alice's identifier is registered, and a lender wants to know that the checkpoint it reads still shows Alice's current keys. Alice asks the witnesses of her identifier for their signed answer, gives the answers to `ckeri attestation mint`, and the chain holds a token that says: these witnesses, at this date, reported exactly the state of this checkpoint. A lender's contract can look for the token beside the checkpoint and accept only a token that is recent enough; that contract is the lender's, not part of these commands. When Alice's checkpoint advances to her rotation, the token names the state before the advance and no longer names the checkpoint; `ckeri attestation read` says so. A rotation the checkpoint has not followed changes nothing: the token still names the checkpoint, and read still answers yes. Minting has no age limit of its own: only a reply dated after the last instant the transaction is valid is refused; how old an attestation may be is each consumer's choice.

```mermaid
sequenceDiagram
    participant A as Alice
    participant K as Her KERIA agent
    participant W as Her witnesses
    participant C as The chain
    participant L as The lender's contract
    A->>K: POST /states/signed
    K->>W: signed key-state queries
    W-->>K: signed replies
    A->>K: GET /states/signed
    K-->>A: the replies, one file
    A->>C: ckeri attestation mint --replies
    C-->>A: a token named by the facts
    L->>C: reads the token beside the checkpoint
    A->>C: ckeri registry advance
    A->>C: ckeri attestation read
    C-->>A: names-current-state: no
```

The attestation is about one registered identifier of one registry, and it works on a registry of the release as it is: nothing is registered again and no registry script changes. The commands do not fetch anything; they take the witnesses' replies as a file. This software is for test networks only, not for mainnet. A run on the preprod test network is recorded in [the preprod record of the freshness attestation](../architecture/attestation-preprod-record.md): the registry, the publication of the policy, one mint, one read that names the current state and one burn. That run did not run a lender's contract and did not advance the checkpoint after the mint, so it does not show the lender or the `no` of the diagram above; the devnet journey of the table at the end of this page shows the advance and its `no`.

## What an attestation says

An attestation is one token of the freshness policy. Its name is the hash of the facts it attests: the registry, the identifier, the latest event and the establishment event of the identifier's key state, the current keys and the next-key commitments with their thresholds, the date of the oldest reply and the number of replies. The output that holds the token carries those facts as its inline datum. The datum has no authority: whoever reads the token hashes the datum and finds the token of that name, so a datum that is not the facts only fails to match. A token that is moved without its datum is not listed by `read`; the facts it names are still on the chain in the mint transaction's redeemer, which these commands do not read.

The date is the oldest reply's own date, cut to the millisecond and never later than the true date, so a consumer who asks for a maximum age is never given a looser answer than the model's (the freshness library's reply and mint vector suites check the cut). Who holds the token does not matter and reading it consumes nothing: any number of transactions can read the same token as a reference input.

## Obtain the replies

The replies are the witnesses' signed answers to a key-state query. A KERIA agent of the identifier's controller can ask for them and keep them: the request `POST /states/signed` with the body `{"pre": "<identifier>"}` makes the agent query each of the identifier's witnesses and store their signed replies, and `GET /states/signed?pre=<identifier>` returns them as one CESR stream (`application/cesr`), each reply followed by its witness's signature. Both calls go through KERIA's ordinary signed-request authentication, so only the controller can make them. Save the answer of the second call as a file; that file is what `mint` takes.

!!! warning "Where the endpoint is"
    `/states/signed` exists only in the `signed-key-state` branch of `lambdasistemi/keria`, a fork with one added commit. It is not in upstream KERIA and it is not in the agent Veridian ships. Without it no agent returns replies a witness signed, because KERIA's own key-state query answers from the agent itself.

Minting puts no age limit on the replies: the policy refuses only replies dated after the last instant the transaction is valid. How old an attestation may be is the consumer's choice, and a consumer's maximum age counts from the oldest reply.

## Publish the policy once

The policy is one script. It is applied to two constants of the registry's release, the state script and the application, so its id is the same for every registry that `ckeri registry deploy` creates in the release, and is the id a consumer hard-codes. The id depends on the registry's application, which is on whether the registry is protected and on the release's booking terms, and on nothing else: not on the registry's seed and not on its number of equivocators. A registry of another configuration or of an earlier release has another id; `publish` and `read` print the id (`policy-id`) of the registry at hand. Publish it as a reference script once per network, and every attestation transaction reads it from there instead of carrying it:

```bash
ckeri attestation publish --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --attestation-reference-out attestation-reference.json 3<"$PASSPHRASE_FILE"
```

The receipt names the policy id (`policy-id`), the output that carries the script (`reference-output`) and its size (`reference-script-bytes`). The file `attestation-reference.json` is the record the other commands read: the network, the policy hash, the output and the size. It is written once and never replaced. It is written when the transaction is built; the transaction's identity is the same whether it is signed in the run or by someone else, so a signer that only stages the bundle gets the record too. If the publication never reaches the chain the record names an output that is not there, and `mint` and `burn` refuse it by name before they build anything.

The identities page states the policy id and its size for the reference registry, derived by a command the page names: [the identities of this generation](../architecture/registry-identities.md).

## Mint

```bash
ckeri attestation mint --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --aid "$AID" --replies replies.cesr --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

Before it builds, the command reads the stream, finds each witness's place in the checkpoint's list and judges the replies with the policy's own rules at the last valid instant of the transaction. A refusal names the model's clause and nothing is sent or spent. The names the command prints are the model's: `noReplies` (the file holds no reply), `duplicateWitness` (a witness answered twice), `unlistedWitness` (a reply is signed by a witness the checkpoint does not list), `disagreeingReplies` (the replies do not state the same key state), `notCheckpointState` (the replies state a key state other than the checkpoint's, which is what the replies of before an advance are, or the identifier has no live checkpoint in this registry), `futureDated` (a reply is dated after the last instant the transaction is valid), `replyNotHeld` (a signature does not verify under its witness's key). A file that is not keripy's stream of key-state replies is refused as `malformed`, which the model does not name. The receipt names the transaction, the token (`attestation-name`), the output that holds it (`attestation-output`) and the number of replies.

## Read

```bash
ckeri attestation read --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" --aid "$AID"
```

`read` spends nothing and takes no signer. It reads the registry's checkpoint of the identifier and every token of the policy whose datum is the facts that hash to the token's name, for this registry and this identifier, and prints a line to each fact:

| Line | Meaning |
|---|---|
| `attestations` | how many attestations were found |
| `attestation`, `attestation-output` | the token's name and the output that holds it |
| `attestation-sequence`, `attestation-digest` | the identifier's latest event the replies state |
| `attestation-establishment` | the sequence of the establishment event |
| `attestation-keys`, `attestation-next-keys` | the current keys and the next-key commitments, with `attestation-keys-threshold` and `attestation-next-keys-threshold` as the hexadecimal of the datum's own encoding |
| `attestation-attested-at` | the oldest reply's date, in POSIX milliseconds |
| `attestation-age` | the milliseconds from that date to the latest block the provider shows |
| `attestation-replies` | the number of replies |
| `attestation-names-current-state` | `yes` when the facts are the checkpoint's key state now, `no` when the checkpoint has moved on |

`attestation-names-current-state` is the consumer library's own check, asked with no minimum count and no maximum age, so an attestation is refused for naming another state and for nothing else. A token under the policy whose datum is not the facts that hash to its name is not listed.

## Burn

```bash
ckeri attestation burn --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$VAULT" --passphrase-fd 3 \
  --token-name "$ATTESTATION_NAME" --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

The holder of the token burns it. One burn removes exactly one unit, as the model's burn removes one token: one output of the wallet that holds the unit is spent, one unit is burnt, and what becomes of everything else in that output depends on whether any unit of the policy is left in it. If one is (an output that held two units of the name, or units of two names), the output is paid back to the same address with the same datum and its other assets, so an attestation that is still held is still found by `read`. If none is left (the last attestation, burnt from an output that also holds an unrelated token), the output is not paid back: the lovelace and the unrelated token return to the wallet in a plain output with no datum. To burn two units, burn twice. A unit the wallet does not hold is refused by name (`nothing-held`) before anything is built. The policy checks nothing of a burn; the ledger's balance is what forbids burning a unit that the transaction's inputs do not hold. Before signing a burn that someone else built, [check the transaction](signer-rules.md).

## Signing

`publish`, `mint` and `burn` leave through the same route as every command that spends: signed in the run with `--signing-key-vault` or `--signing-key`, or staged with `--wallet-address` and `--bundle` for a signer elsewhere, who inspects it, signs it with `ckeri wallet sign` and sends it with `ckeri wallet submit`. No secret is ever the value of a flag. See [signing outside the run](registry-journey.md) in the registry journey.

## Not in this issue

Fetching the replies is not done by `ckeri`. Two other ways to get them are not built here: asking the witnesses through the signify client library, and asking through a mailbox server. Each would give the same file to `mint`.

## Where each statement is checked

| Statement of this page | The check that establishes it |
|---|---|
| the commands work in this order on a devnet, every spend of the attestation commands signed offline and sent by Singular | the shard `e2e-registry-attestation`, the installed-command journey |
| the replies, once read, are judged before anything is built, and the refusals carry the model's names | `RegistryAttestationCommandSpec` (the empty file, a witness twice, an unlisted witness, disagreeing replies, a file that is not replies, a state other than the checkpoint's) and `RegistryAttestationCommandsSpec` (mint refusals over the chain that keeps its outputs) |
| minting has no age limit, only the last valid instant | `RegistryAttestationCommandsSpec`, the mint with replies dated before and after the transaction's last instant |
| `read` says no after the checkpoint advances, and yes before | the journey (an advance by the registry's own command) and `RegistryAttestationCommandsSpec` (the sequence moved) |
| `read` lists only tokens whose datum hashes to their name, for this registry and identifier, and prints nothing a terminal would take for itself | `RegistryAttestationCommandsSpec` (the planted tokens, the odd key) |
| the age is measured against the provider's latest block | the journey, against the chain's tip read before and after |
| one burn removes one unit, and a held attestation stays readable | `RegistryAttestationCommandsSpec` (two units in two outputs, two units in one output) |
| the last attestation burnt from an output that also holds an unrelated token returns the token in an output with no datum | `RegistryAttestationCommandsSpec` (the planted output with the unrelated token) |
| it works on a registry as `ckeri registry deploy` creates it, no registry script changes | the journey (the registry is deployed by `ckeri registry deploy` and never altered) and the diff that added these commands, which touches no script |
| the date of a reply is cut to the millisecond and never later than the true date | the freshness library's `ReplySpec` and `MintVectorsSpec` |
| a unit the wallet does not hold is refused by name and nothing is staged | `RegistryAttestationCommandsSpec`, `RegistryAttestationCommandSpec` and the journey (no bundle after the refusal) |
| the policy id on the identities page is the id of the registries `ckeri registry deploy` creates, whatever the seed and the number of equivocators, and not the unprotected configuration's | `RegistryCommandSpec` (the policy derived from the terms the command builds for several settings is the page's, the unprotected one is not), the journey (the id it publishes is the one the page's derivation gives), `scripts/check-identities.sh` (the page is that derivation) |
| the policy is the release's and published once; the record is written once and never replaced | the journey (policy derived from the blueprint and the registry's constants), `RegistryAttestationPublishSpec` |
| no secret is the value of a flag, one signer, refusals come before any file is read | `scripts/check-ckeri-cli.sh` and `scripts/check-ckeri-signer-flags.sh` over the packaged `ckeri` |
| the endpoint `/states/signed` exists only in the `signed-key-state` branch of `lambdasistemi/keria` | no check of this repository: it is the report of the run that found it, and the page says where it is |
