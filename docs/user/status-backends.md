# Read a registry checkpoint

Use `status` or `checkpoint` with the blueprint and the registry, named by its state token (`--state-token POLICY.NAME`) or its address (`--registry ADDRESS`). The deployment of the registry is derived from the chain; no file of the deployer is read. Without a registry selected, by flags or in `singular.json`, `ckeri status` and `ckeri checkpoint` refuse with `registry-not-selected` (exit 1), which names `--state-token` (or `--registry`) and `--blueprint` as the way to select one. A partial set is refused.

```bash
ckeri checkpoint --aid "$AID" --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN"
```

Both commands read the chain through the ledger provider that Singular builds from `--koios-url`, `--network-magic`, `--koios-token-file` and `--network-time`. The address is an `http` or `https` one with no `@` after its host: anything else is refused as `--koios-url is not an http or https address`, with status 2, before anything is read, and is not repeated. A refusal of the command line itself, as when `--koios-url` is given twice, can repeat what was typed. A provider that cannot be built is refused as `provider-not-built: …`, and the path of the token file is never shown. The `source:` line of an answer shows the address's scheme, host, port and path, never a user, a password, a query or a fragment, and the messages of the registry commands about their provider show no more. `ckeri wallet submit` and `ckeri wallet send` can still repeat an address they cannot read, so keep secrets out of the address and give a token with `--koios-token-file`.

## When the provider cannot be read

A refused or dropped connection, no answer in time, an answer that cannot be read, an exhausted request limit or a point the provider no longer holds ends `status`, `checkpoint` and `attestation read` with status 12. Nothing is printed on standard output, also when some reads had already been answered, and standard error holds one line:

```
ckeri: the checkpoint could not be read from the provider at HOST; this command sent nothing and can be run again
```

`attestation read` says `the attestations` instead of `the checkpoint`. Of the provider's address the line shows the host only. It says nothing about the identifier: run the command again.

An answer is something else: it is printed. A later build also says in it the status of the identifier. *(from the next release)*

## The status of an identifier

*(from the next release)*

`status` and `checkpoint` print the same lines. The status is on the line that begins `status:`; find it by that, not by its place. Which output holds the identifier's token decides it; when no output holds it, the history of the registry's state does, by the registry's key for the identifier, not a signing key.

```mermaid
flowchart LR
    read["read the outputs that hold the identifier's token"]
    read -->|"its live checkpoint: no claim on it and not convicted"| active["checkpoint-live"]
    read -->|"its checkpoint, a claim open"| claimed["checkpoint-claimed"]
    read -->|"its checkpoint, the claim settled"| suspended["checkpoint-suspended"]
    read -->|"its convicted checkpoint, or the request that books its termination"| convicted["checkpoint-convicted"]
    read -->|"no output"| history["replay the registry's history"]
    read -->|"refused, two outputs, or an output that is none of these"| unavailable["read-unavailable"]
```

When no output holds the token, the replayed history decides:

```mermaid
flowchart LR
    history["replay the registry's history"]
    history -->|"the key is terminal"| terminal["key-terminal"]
    history -->|"the identifier was never registered"| never["never-registered"]
    history -->|"not had whole, or it contradicts what was read"| unavailable["read-unavailable"]
```

| status line | what was found | what else is printed |
|---|---|---|
| `status: checkpoint-live` | its live checkpoint, with no claim on it and not convicted, holds its token | the keys, sequence number, witnesses, fault bound, output and links |
| `status: checkpoint-claimed` | the identifier's checkpoint holds its token, with a claim open | `keys:`, `claimant:`, `claim-stake:` and `settle-from:`, then what `checkpoint-live` prints |
| `status: checkpoint-suspended` | the identifier's checkpoint holds its token, with its claim settled | `keys:`, then what `checkpoint-live` prints |
| `status: checkpoint-convicted` | its convicted checkpoint, or the request that books its termination, holds its token | `holder:`, naming that output; for the convicted checkpoint also `sequence-number` |
| `status: key-terminal` | no output holds the token, and the history records the key as terminal | `checkpoint: none (…)` and `proof:` |
| `status: never-registered` | no output holds the token, and the history does not record the identifier | `checkpoint: none (…)` and `proof:` |
| `status: read-unavailable` | nothing is decided | `reason:` |

`checkpoint-live` says that the identifier's token is held by its live checkpoint: no claim on it and not convicted. It says nothing more. It does not say the keys may be relied on: a frozen checkpoint is still `checkpoint-live`. A relying party checks that separately; `ckeri` does not print it.

The `proof:` line is `proof: N folds from TXID to TXID#INDEX, root HEX` (`1 fold` when there is one): the history that was replayed, from the transaction that created the registry to the output that holds its state now, and the root both give.

The proof takes two things from the provider on trust: that it lists every output holding the identifier's token, and that the state it shows is the present one. A provider that is behind can show an earlier state with a complete history, and answer `never-registered` for an identifier already registered. Before paying to register because of a `never-registered`, read it from a second provider too and compare the state output the two proofs name.

An identifier that has never been folded stays `never-registered` while its booking waits, and the booking is listed after the answer. A waiting booking can also stand beside a checkpoint. When the list of waiting requests could not be read, the command says so, with `pending-requests: not read (…)`.

A proof is as of the state output it names, not of the moment the answer is printed. The holders of the token and the state are read one after the other, and a public provider may serve the two reads at different tips. A fold that lands between them can show a key the history records as active with no output holding its token: that is `read-unavailable`. Asking again can clear a difference between two reads; a disagreement that stays is for the reader to take to another provider.

### A checkpoint with a claim

A [claim](../design/checkpoint-freshness.md#the-claim-as-the-checkpoint-enforces-it) presents a rotation later than the checkpoint, signed by the keys the checkpoint commits as next, and funds a stake. The status is `checkpoint-claimed` while the claim is open and `checkpoint-suspended` once it has settled. The line after the status is one of these two, where `N` is the sequence number of the claimed rotation:

```
keys: do not rely on them; a rotation to sequence number N is claimed and the claim is open
keys: do not rely on them, nor on content this checkpoint anchors; the claimed rotation to sequence number N has settled
```

A claimed answer has three more lines after it:

```
claimant: ADDRESS
claim-stake: LOVELACE
settle-from: TIME
```

`claimant` is the address the claim records, and a settlement pays the freeze bond and the stake to it. Anyone can name somebody else's address there: it does not show who made the claim or who paid for it. `claim-stake` is the stake the claim holds, in lovelace. `settle-from` is the first moment a settlement is accepted: the opening time the claim records plus the claim window of the registry. It does not end the time to refute: a refutation is accepted until a settlement lands. Where the release record that the read uses gives no claim window, the line is `claim-opened-at:` instead, with that opening time and the reason no settlement time is shown.

The `current-key` lines that follow are what the checkpoint stores, not keys to rely on. What you do next depends on who you are.

To open a claim yourself, because your witnesses are gone, read [Suspend a checkpoint whose witnesses are gone](suspend.md). *(from the next release)*

#### You rely on the identifier

| status line | what you do | how it ends |
|---|---|---|
| `status: checkpoint-claimed` | do not rely on the keys, and read it again later | the claim is refuted, or it settles and the checkpoint is suspended; a conviction ends it too |
| `status: checkpoint-suspended` | rely on neither the keys nor content the checkpoint anchors | waiting does not lift it: someone has to bring the settled rotation, jointly confirmed, and post the freeze bond again |

While a claim is open, content the checkpoint anchors is judged as for the ordinary checkpoint with the same live record, so it is refused when that record is poisoned, frozen or young. `ckeri` does not print that judgement.

#### You control the identifier, or hold the receipts of the claimed rotation

*(from the next release)*

When somebody else opened the claim, waiting loses. The [claim rules](../design/checkpoint-freshness.md#the-claim-as-the-checkpoint-enforces-it) say how a claim ends and what each ending pays; a registry sets its own window and amounts, and [these are the release's](../design/checkpoint-freshness.md#the-suspension-claim-at-release-values). A claim can also be opened on a rotation that has all its receipts, because the contract does not check that they are missing; it still has to be answered.

!!! warning "Use a `ckeri` that has `registry lift`"
    The steps below are for a `ckeri` later than release 0.15.0. Release 0.15.0 has no `registry lift`. Its `ckeri registry advance` takes the first rotation after the checkpoint in your export. With the required receipts, it refutes a claim only if that rotation is the claimed one, and lifts a suspension only if it is the settled one. It reports either as an ordinary advance, and a lift puts the freeze bond back from your wallet. A claim can settle between your read and your advance. So before you send anything run `"$ckeri" registry lift --help`, with the same `$ckeri` as in the commands below, and go on only when it prints the help of `registry lift` itself. Read the status with that program too, and keep the same provider, blueprint and registry. The variables in the commands are the ones [the journey page](registry-journey.md#prepare-a-test-chain-and-identity) sets.

**While the status is `checkpoint-claimed`, answer before the time on the `settle-from:` line.** From then on anyone can send a settlement (`ckeri registry settle`), which suspends the checkpoint. Until one is on the chain you may still be in time.

**First look at whose rotation is claimed.** The status shows its sequence number only. If your own log has no rotation at that number, it is not yours. If it has one, the claim can still be on another event with the same number. A success of `ckeri registry advance` does not say whose the claimed rotation was. The one exception is a registry of the earlier rule (below) when the rotation you send has the claimed number: there it refutes if the two are the same event, and refuses with `rotation-is-another` if not. If you cannot tell, act as if it is not yours.

**You opened the claim yourself,** and now have the receipts: do not advance before you have read [what it costs you](suspend.md#3-while-the-claim-is-open). The advance refutes your own claim, and the treasury's part of your stake is gone. You can also settle when the time has come, and then lift. The `claimant:` line does not tell who opened a claim, because anyone can name another's address there; go by the receipt of your own `ckeri registry claim`.

**Somebody else opened it and the claimed rotation is yours,** or you only relay the controller's export: one advance answers the claim, when the first rotation after the checkpoint is confirmed and is one the registry accepts (the table below). Send it now.

**You control the identifier and the claimed rotation is not yours:** somebody signed it with the keys your checkpoint commits as next. Treat those keys as compromised. With one signing key, the advance that refutes the claim makes that key your current one, so you need a second rotation and a second advance. The first advance must be one the registry accepts (the table below): if it is refused, the second cannot be sent either. Each rotation must commit a new key that was never used or committed before. Collect the confirmations of the first rotation before anything else; the time left decides only whether you wait for those of the second:

- **There is time before `settle-from:`.** Have both rotations confirmed, then send the first advance and after it the second.
- **A settlement is close, or already possible.** Send the first advance at once, and the second as soon as it is confirmed.

[The key for your next rotation is stolen](../design/key-compromise.md#the-key-for-your-next-rotation-is-stolen) has all the steps. They are written for one key; with several, what a thief can do depends on how many of the committed keys they hold and which keys your rotation installs.

**Then advance with your own confirmed rotation,** the one that has the receipts of the outgoing witnesses and of the incoming ones:

```
"$ckeri" registry advance "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --aid "$AID" --rotation-export rotation.cesr 3<"$ALICE_PASSPHRASE_FILE"
```

It takes the first rotation after the checkpoint in the export. Before it signs, it says that it refutes the claim, how much of the stake is paid to the wallet that sends it and how much goes to the treasury. Which rotations refute depends on the contracts the registry was deployed from, which the command reads in the blueprint you give it.

| the first rotation after the checkpoint | registry of contracts that carry [#997](https://github.com/lambdasistemi/cardano-keri/issues/997) | registry of the contracts of releases 0.10.0 to 0.15.0 (the earlier rule) |
|---|---|---|
| is the claimed one | refutes the claim | refutes the claim |
| has a lower sequence number | refutes the claim | refutes the claim |
| has the claimed sequence number and is another event | refutes the claim | refuses, `rotation-is-another` |
| has a higher sequence number | refutes the claim | refuses, `rotation-past-the-claim` |

In a registry of the earlier rule, with a rotation of the last two rows you cannot end that claim. It stays open until somebody settles it, refutes it with a rotation of the first two rows, or convicts the checkpoint. Under either rule, once a claim is settled only the rotation it names can lift the suspension.

**What this does not protect.** If enough of your former witnesses never saw your rotation, for example because you replaced them, somebody who holds enough of the keys your checkpoint commits as next can have them confirm another one. That moves the checkpoint to their rotation, as it can without a claim, and ends an honest claim when the registry accepts that rotation by the table above. Advance soon after every rotation.

**When the status is `checkpoint-suspended`,** `ckeri registry advance` refuses and names the other command. Only the settled rotation lifts the suspension, once it has its receipts; no other one can. There is no time limit, and anyone can do it. The wallet that sends it puts the freeze bond back into the checkpoint, and is paid the premium when the checkpoint's pool covers it.

If you control the identifier, lift with an export of your own log: the command compares the settled rotation with it, number and event, and refuses when your log does not hold it. Do not go looking for a settled rotation you do not recognise: a lift makes its keys the keys of your checkpoint.

```
"$ckeri" registry lift "${chain[@]}" "${release[@]}" --state-token "$STATE_TOKEN" "${alice[@]}" \
  --aid "$AID" --rotation-export rotation.cesr 3<"$ALICE_PASSPHRASE_FILE"
```

What a settled claim means for you depends on the rotation it names:

- **Your own rotation.** Once you have its receipts, you can lift at once, also when the claim was false because the receipts were there all along.
- **A rotation that is not yours.** No different rotation lifts the suspension. The checkpoint stays suspended for good, unless the rotation the claim names is confirmed one day or the checkpoint is convicted.

The repository's end-to-end tests run the two commands on a local test chain, with a local Koios-compatible provider: `advance` over a claim, with a key file and with a vault, and `lift` over a suspension, staged and signed outside the run. Neither command has been run against a claim or a suspension on a public test network.

If you check a transaction before you sign it, read [what the signer's checks do not cover](signer-rules.md#checks-that-wait-for-the-graph) for one that spends a claimed or suspended checkpoint.

## Exit statuses of a read

Release 0.15.0 ends a read with 0 when it prints its answer, with 12 when the provider did not answer, and with 1 or 2 when it refuses the line, a setting or a signed export. A link that does not verify is printed as `links: not linked` and does not change the exit, except under `--qualified-export`: there the answer is followed by `qualified-prefix: not verified: …` and the read ends with 1.

### In a later build

*(from the next release)*

| exit | when |
|---|---|
| 0 | the status is `checkpoint-live`, `checkpoint-claimed`, `checkpoint-suspended`, `checkpoint-convicted`, `key-terminal` or `never-registered` |
| 12 | the provider did not answer, as above |
| 17 | `read-unavailable` because the provider did not give all that is needed: the history of the registry is not whole, or an output is not given, or its read is refused |
| 18 | `read-unavailable` because what was read contradicts itself: two outputs hold the token, the provider gives two different outputs at one reference, the output that holds the token is neither the checkpoint nor the termination request, a transaction of the history disagrees with its own bytes, or the history and the outputs disagree |

Exit 0 does not mean `checkpoint-live`: read the line that begins `status:`.

A link that does not verify is printed with `links: not linked`; the status is not changed by it. A checkpoint that holds another token of the registry beside the identifier's keeps the status it has without that token. A `checkpoint-live`, `checkpoint-claimed` or `checkpoint-suspended` answer carries links, and says `checkpoint-token: not linked (…)` in place of the two token lines. A `checkpoint-convicted` answer prints no token or link line: it does not check what other tokens of the registry the output holds, so another one does not show there. With `--qualified-export` only an identifier whose checkpoint is live is verified: any other status, `checkpoint-claimed` and `checkpoint-suspended` among them, and a link that fails, is refused with `qualified-prefix: not verified: …` and a non-zero status.

## A complete result

A complete result names the current output, the keys, the sequence number of the identifier's latest event, its witnesses with their threshold, the registry's fault bound and the linked booking. `status` reports an identifier as the registry holds it; `checkpoint` reports the checkpoint output to spend. An unlinked result identifies the missing link. Follow [the registry journey](registry-journey.md#read-the-checkpoint) for a before-and-after read on the same deployment.
