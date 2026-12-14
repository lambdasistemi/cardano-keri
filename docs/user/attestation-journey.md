# Attest the freshness of a checkpoint

Alice's identifier is registered, and a lender wants to know that the checkpoint it reads still shows Alice's current keys. Alice asks the witnesses of her identifier for their signed answer, gives the answers to `ckeri attestation mint`, and the chain holds a token that says: these witnesses, at this date, reported exactly the state of this checkpoint. The lender's contract looks for the token beside the checkpoint and accepts only a token that is recent enough. When Alice rotates, the token names the state before the rotation and stops matching; `ckeri attestation read` says so.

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

The attestation is about one registered identifier of one registry, and it works on registries created by `ckeri` 0.7.0 as they are: nothing is registered again and no registry script changes. The commands do not fetch anything; they take the witnesses' replies as a file. This software is for test networks only, not for mainnet.

## What an attestation says

An attestation is one token of the freshness policy. Its name is the hash of the facts it attests: the registry, the identifier, the latest event and the establishment event of the identifier's key state, the current keys and the next-key commitments with their thresholds, the date of the oldest reply and the number of replies. The output that holds the token carries those facts as its inline datum. The datum has no authority: whoever reads the token hashes the datum and finds the token of that name, so a datum that is not the facts only fails to match. A token that is moved without its datum can be read again from the mint transaction's redeemer, which is on the chain.

The date is the oldest reply's own date, cut to the millisecond and never later than the true date, so a consumer who asks for a maximum age is never given a looser answer than the model's. Who holds the token does not matter and reading it consumes nothing: any number of transactions can read the same token as a reference input.

## Obtain the replies

The replies are the witnesses' signed answers to a key-state query. A KERIA agent of the identifier's controller can ask for them and keep them: the request `POST /states/signed` with the body `{"pre": "<identifier>"}` makes the agent query each of the identifier's witnesses and store their signed replies, and `GET /states/signed?pre=<identifier>` returns them as one CESR stream (`application/cesr`), each reply followed by its witness's signature. Both calls go through KERIA's ordinary signed-request authentication, so only the controller can make them. Save the answer of the second call as a file; that file is what `mint` takes.

!!! warning "Where the endpoint is"
    `/states/signed` exists only in the `signed-key-state` branch of `lambdasistemi/keria`, a fork with one added commit. It is not in upstream KERIA and it is not in the agent Veridian ships. Without it no agent returns replies a witness signed, because KERIA's own key-state query answers from the agent itself.

The replies must be fresh when they are minted: the policy refuses replies dated after the last instant the transaction is valid, and a consumer's maximum age counts from the oldest reply.

## Publish the policy once

The policy is one script. It is applied to two constants of the registry's release, the state script and the application, so its id is the same for every registry of the release. Publish it as a reference script once per network, and every attestation transaction reads it from there instead of carrying it:

```bash
ckeri attestation publish --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --vault "$VAULT" --passphrase-fd 3 \
  --attestation-reference-out attestation-reference.json 3<"$PASSPHRASE_FILE"
```

The receipt names the policy id (`policy-id`), the output that carries the script (`reference-output`) and its size (`reference-script-bytes`). The file `attestation-reference.json` is the record the other commands read: the network, the policy hash, the output and the size. It is written once and never replaced. It is written when the transaction is built; the transaction's identity is the same whether it is signed in the run or by someone else, so a signer that only stages the bundle gets the record too. If the publication never reaches the chain the record names an output that is not there, and `mint` and `burn` refuse it by name before they build anything.

The identities page states the policy id and its size for the reference registry, derived by a command the page names: [the identities of this generation](../architecture/registry-identities.md).

## Mint

```bash
ckeri attestation mint --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --vault "$VAULT" --passphrase-fd 3 \
  --aid "$AID" --replies replies.cesr --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

Before it builds, the command reads the stream, finds each witness's place in the checkpoint's list and judges the replies with the policy's own rules at the last valid instant of the transaction. A refusal names the model's clause and nothing is sent or spent: `notCheckpointState` for replies of another state than the checkpoint's (the usual one after a rotation), `futureDated` for a reply dated after the transaction's last instant, `replyNotHeld` for a signature that does not verify, `duplicateWitness`, `unlistedWitness`, `noReplies`. The receipt names the transaction, the token (`attestation-name`), the output that holds it (`attestation-output`) and the number of replies.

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
  --vault "$VAULT" --passphrase-fd 3 \
  --token-name "$ATTESTATION_NAME" --attestation-reference attestation-reference.json 3<"$PASSPHRASE_FILE"
```

The holder of the token burns it: the output that holds it is spent and the unit is burnt. A unit the wallet does not hold is refused by name (`nothing-held`) before anything is built. The policy checks nothing of a burn; the ledger's balance is what forbids burning a unit that the transaction's inputs do not hold.

## Signing

`publish`, `mint` and `burn` leave through the same route as every command that spends: signed in the run with `--vault` or `--wallet-skey`, or staged with `--wallet-address` and `--bundle` for a signer elsewhere, who inspects it, signs it with `singular wallet sign` and sends it with `singular submit`. No secret is ever the value of a flag. See [signing outside the run](registry-journey.md) in the registry journey.

## Not in this issue

Fetching the replies is not done by `ckeri`. Two other ways to get them are not built here: asking the witnesses through the signify client library, and asking through a mailbox server. Each would give the same file to `mint`.
