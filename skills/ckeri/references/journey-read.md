# Read a checkpoint (and verify an old export)

Sources: `docs/user/registry-journey.md` "Read the checkpoint", "Verify the installed historical prefix"; `docs/user/status-backends.md`; `ckeri checkpoint --help`, `ckeri status --help`.

**Signs and spends nothing.** A read needs the provider, the identifier, the blueprint and the registry's state token, and no signing credential. `ckeri checkpoint` and `ckeri status` print the same lines for a registry read this way; in advisor mode the person runs them and pastes the output (`read-only-and-secrets.md`).

## Command

```bash
"$ckeri" checkpoint --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" --aid "$AID"
```

## Prints (a complete read)

The `status:` line, and what this page says about it, belong to the code after release 0.15.0. The demo shell's release, 0.15.0, prints no `status:` line: with it, `checkpoint: none` does not tell a never registered identifier from a closed key, and a claimed or suspended checkpoint prints its keys with no warning.

`source`, `identifier`, **`status: checkpoint-live`**, one `current-key` line per key, **`sequence-number`** (the identifier's latest event), one **`witness`** line per witness in stored order, **`witness-threshold`**, **`fault-bound`** (a number, or `none (the registry is not protected)`), `checkpoint-output` (`TXID#INDEX`), **`checkpoint-token-policy` and `checkpoint-token-name`** (hex: the registry-bound token the output holds), `fold-transaction`, **`fold-chain-point`** (`slot N block HASH`: where the provider places the fold), `pending-output` and `booking-transaction` (the request that was folded), `booking-output-index`, `inception-digest`, `links: complete`.

Compare with the earlier steps: `fold-transaction` and `pending-output` equal the fold's and the booking's receipts (`registry-journey.md`).

After the state, both commands list the bookings of this identifier that nobody has folded yet: one `pending-request: TXID#INDEX (booked, not folded yet), deposit N lovelace, deadline …` line for each (when the chain's time was read and the deadline is past, the line says that it can no longer be folded, that its deposit is still locked until it is returned with `ckeri registry return --request TXID#INDEX`), or `pending-requests: the provider shows none for this identifier`, or `pending-requests: not read (…)` when the provider did not answer that read. A provider may leave a booking out, so never report "none pending" as a fact: say that the provider shows none.

## When it is not complete

The status is on the line that begins `status:`; find it by that, not by its place, and do not take exit 0 for it. `status: checkpoint-live` says that the identifier's token is held by its live checkpoint: no claim on it and not convicted. It says nothing more. It does not say the keys may be relied on: a frozen checkpoint is still `checkpoint-live`, `ckeri` does not print that, and the relying party checks it separately.

- `status: never-registered`, with `checkpoint: none (…)` and a `proof:` line: the history names no fold of it. An identifier that has never been folded stays this way while its booking waits, listed as `pending-request`; a waiting booking can also stand beside a checkpoint, and when the waiting requests could not be read the command says `pending-requests: not read (…)`. The proof takes on trust that the provider lists every output holding the token and shows the present state. Before the person pays to register because of this answer, have them read it from a second provider too and compare the state output the two `proof:` lines name.
- `status: checkpoint-convicted`, with a `holder:` line: the checkpoint is convicted and the registry has not closed the key yet. The `holder:` line names what holds its token, its convicted checkpoint or the request that books its termination. Do not rely on it.
- `status: key-terminal`, with `checkpoint: none (…)` and a `proof:` line: the key is terminal, closed for good in this registry.
- `status: read-unavailable`, with a `reason:` line: nothing is decided, so say nothing about the identifier. Exit 17: the provider did not give all that is needed, most often the whole history; run the command again, and if it stays, tell the organisers. Exit 18: what was read contradicts itself; where the reason says a fold may have landed between two reads, ask again, and tell the organisers if the answer stays; for any other reason tell the organisers.
- `status: checkpoint-claimed`, with a `keys:` line: a rotation is claimed and the claim is open. A person who relies on the identifier: do not rely on the keys printed, and read it again later; the claim ends in a refutation or in a suspension (a conviction ends it too). The person who controls the identifier, or holds the receipts of the claimed rotation: waiting loses, so refute at once (`docs/user/status-backends.md`, "A checkpoint with a claim"). `ckeri registry advance` refutes only when the claimed rotation is the first one after the checkpoint in the export; `ckeri` has no command for a refutation by an earlier rotation. This is shown by tests of the command over recorded data, not by a run on a chain. The answer also gives `claimant:` (the address the claim records, which a settlement pays the freeze bond and the stake; anyone can name somebody else's address there, so never tell the person it shows who made the claim or who paid for it), `claim-stake:` (the stake the claim holds, in lovelace) and `settle-from:` (the first moment a settlement is accepted): tell the person that time, and that a refutation is accepted until a settlement lands. Where the release record gives no claim window it prints `claim-opened-at:` and the reason instead. Content the checkpoint anchors is judged as for the ordinary checkpoint with the same live record, so refused when that record is poisoned, frozen or young; `ckeri` does not print that.
- `status: checkpoint-suspended`, with a `keys:` line: the claim has settled. Tell the person to rely on neither the keys nor content the checkpoint anchors. Waiting does not lift it: only the settled rotation does, jointly confirmed (the outgoing witnesses' receipts alone do not), with the freeze bond posted again. `ckeri registry advance` does that when the settled rotation is the first one after the checkpoint in the export; otherwise `ckeri` has no command for it.
- `ckeri: the checkpoint could not be read from the provider at HOST; …` and nothing else (exit 12): the provider did not answer. It says nothing about the identifier; run the command again.
- `links: not linked`, with `failed-link: NAME` and `reason: …`: the provider does not show a transaction of the chain of evidence (`fold-transaction`, `pending-output`, `booking-transaction`, `booking-evidence`, `signed-identifier`), or the output holds another token of the registry beside the identifier's (`checkpoint-token`, naming what it holds and what it should). The inception digest is then not established. `fold-chain-point: not linked (…)` names the missing link. Do not tell the person the identifier is verified.
- `checkpoint-token: not linked (…)` replaces the two token lines when the token does not match.

## Qualified read of a signed export

`--qualified-export FILE` with the complete signed export through the checkpoint to verify. A successful read prints `qualified-prefix: verified through the installed checkpoint` and then `off-chain freshness: unresolved` and `credential spending: separate authorization required` (`registry-journey.md`). When any link failed, or the status is not `checkpoint-live`, it prints `qualified-prefix: not verified: …` and exits non-zero. An export that includes a later, uninstalled rotation cannot establish the tip the export states. A relying party still needs current credential status and a separate authorization to spend.
