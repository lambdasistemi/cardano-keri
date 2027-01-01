# Book an identifier (register)

Sources: `docs/user/registry-journey.md` "Book the registration and fold the public request"; `docs/user/register-on-a-local-devnet.md`; `ckeri registry register --help`.

**Signs and spends.** Two transactions from the registering wallet (the controller's, or a benefactor's) for an event of at most 1,024 bytes, a premint of the hash proof then the booking, and for a larger event (up to 2,048 bytes) one more before them for each 1,024-byte chunk, a chunk certificate (a group inception of 1,050 bytes is four transactions; each certificate output, about 1.5 ada, stays with the wallet; what a second run does with them after a stop is in "Running it again after a stop", below). The booking locks the request (deposit, registration cost, minimum tip) at the application's address. The deposit is released to the checkpoint when someone folds, or back to the refund address when the request is returned after its deadline. Say how many transactions a booking is (two, or two plus one per chunk of an event over 1,024 bytes), with each one's fee, before the person runs the command, so that the lines of the receipt are not a surprise (a large event adds the lines `certificate-N-transaction`, `certificate-N-output`, `certificate-N-fee` and `certificate-N-evaluated-units` before the premint's); and say the spend sentence of `SKILL.md` ("If your booking is folded, its deposit, 77 test ADA in the demo, goes into the checkpoint. An advance can pay 2 of it to whoever lands it, and the guides describe no way for you to take the rest back.") first.

## Before

- the wallet configuration file (the chain: `koios-url`, `network-magic`) and `singular.json` (the registry: `state-token`, and `blueprint` only when it is not the demo shell's own). The person's own notes, not a file of the skill: the controller's vault file (`--signing-key-vault`) and the signed export of the identifier (`--kli-export`, the file `kli export --files` wrote).
- The export holds the identifier's signed inception **with a witnessed tally and enough verified receipts**: an export without them is refused (`kli-export-invalid`, `refusals-and-exit-codes.md`).
- The **deadline**: the folder must fold before booking upper bound plus the registry's process time. Tell the person when the clock starts: when the booking lands.

## Command

```bash
"$ckeri" registry register --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$CONTROLLER_VAULT" --passphrase-fd 3 \
  --kli-export "$INCEPTION_EXPORT" \
  3<"$PASSPHRASE_FILE"
```

Optional: `--deposit LOVELACE` names a larger deposit than the default, which is the registry's floor (`registry-journey.md`). **A deposit under the floor is refused by the command, before anything is staged, naming the amount asked and the floor** (`demo-452.md`, row c). **Where the money of a booking goes:** of the request (deposit + registration cost + minimum tip), the minimum ADA, the checkpoint deposit and the freeze bond stay in the checkpoint; everything of the deposit above those three is the pool, which pays one premium to the relayer of each rotation landed while it holds one; the registration cost goes to the treasury at the fold; the tip goes to the wallet that folds (or returns) the request. The floor is minimum ADA 5,000,000 + deposit 50,000,000 + freeze bond 5,000,000 + one premium 2,000,000 = 62,000,000 (`depositFloorTotal`, `Registry.hs`), so at the floor the pool pays one relayer, and after that a newer rotation lets anyone freeze the checkpoint and take the bond. **The demo books with `--deposit 77000000`** (a pool of 17,000,000, eight premiums): the table, with the code that fixes each figure, is in `demo-452.md`, step 4.

## A booking already pending

Release 0.15.0 does not look for a booking that nobody has folded yet: `register` typed again books again and locks a second deposit, while at most one of the two can be folded. Before a second `register`, look at the paying wallet's address in the explorer for the first booking.

### In a later build

*(from the next release)*

Before anything is signed or spent, `register` asks the provider for the bookings of this identifier that nobody has folded yet. For each it prints on standard error its output, its deposit and its deadline. Unless every one of them is known to be past its deadline, it says that a second booking locks another deposit until its deadline while at most one of them can be folded, and at a terminal it then asks once, `Book it a second time? [y/N]`: only `y`, `Y` or `yes` books, anything else ends with `not booked: …` (exit 10), nothing signed or spent. Not at a terminal it goes on and books. `--yes` answers the question beforehand. The command never answers it for the person: show them what is pending and ask them before you run it with `--yes` or without a terminal. A booking past its deadline (judged, as `registry return` judges it, from the start of the chain's tip slot) can no longer be folded and its deposit is still locked until it is returned: the command says so and names `ckeri registry return --request TXID#INDEX` (`journey-return.md`); no question is asked when every pending booking is known to be past its deadline. The receipt then carries `pending-requests` (`output`, `deposit-lovelace`, `deadline-ms` of each, and `past-deadline: true` on one that is past it), on a stop as on a success. When only the tip cannot be read, the bookings are listed with their deadlines and nothing is said of whether they passed. When the provider does not answer the read of the bookings, or not within 60 seconds, the command says so, books, and the receipt carries `pending-requests-read: failed`. A provider may leave a booking out: none shown is not none pending.

## Running it again after a stop

In release 0.15.0 a second run sends the same transactions as a first one and pays for them again, however it signs: tell the person what was spent before they run it again, and look at the chain for a booking first.

### In a later build

*(from the next release)*

What a second run sends depends on how that second run signs, not on how the first one did: given a key file it looks for what the paying wallet holds, whichever run made it.

**With a key file** (`--signing-key FILE`), the same command with the same export looks at the outputs of the paying wallet and sends only what is missing:

| the paying wallet holds | the second run sends |
|---|---|
| the hash proof of this event | the booking |
| a certificate for every chunk | the premint and the booking |
| a certificate for some chunks | the missing certificates, the premint and the booking |
| none of these | the same transactions as a first run |

Before anything is sent, the screen (standard error) names each output it uses:

```
ckeri: already on the chain, used: the certificate of chunk N, output TXID#N; it is not minted or paid again
ckeri: already on the chain, used: the hash proof of this event, output TXID#N; nothing is preminted or paid for it
```

The receipt names the same outputs as `certificate-N-held-output` and `held-proof-output`, with no fee for them. With a used hash proof it has no `premint-transaction`, `premint-fee`, `premint-evaluated-units` or `proof-output`. When the wallet is short of money, the amount asked for covers only what is still to be sent.

Sometimes the registration cannot be built on what was found, for example when a certificate sits in the only output with money in it. The screen then says `ckeri: found on the chain and not used: output TXID#N; the registration cannot be built with what was found, so it is paid again`, the receipt keeps `held-outputs-not-used`, and the whole registration is paid for.

**With a vault** (`--signing-key-vault`) **or an external signer** (`--wallet-address` with `--bundle`), nothing is looked for: a second run mints the chunk certificates and the premint again and pays their fees again. Tell the person what was spent before they run it again.

**Outputs to leave unspent.** Until the booking is on the chain, leave unspent the certificate outputs and the proof output that the stopped run named; they are in the paying wallet. Spending one takes its ada back into the wallet, and the next run then pays for that certificate or that premint again. Once the booking is on the chain, the certificate outputs can be spent to take their ada back.

## Prints

A JSON receipt (`registry-journey.md`): `outcome` `success`, **`booking-output`** (`TXID#INDEX`, the request reference: keep it), `booking-transaction`, `booking-fee`, `premint-transaction`, `premint-fee`, `premint-evaluated-units`, `booking-evaluated-units`, `deadline-ms` (the instant the request's deadline is), `validity-interval-ms`, and a `note` of what the command checked: the registry's checkpoint address. A later build has none of the three `premint` fields when a hash proof from an earlier run was used ("Running it again after a stop" names the fields it has instead), and its note also names the requests the provider shows pending for this identifier. *(from the next release)* The command cannot see a terminal key, and the provider may omit a request; the fold is where a duplicate is stopped. A second booking of an identifier that is not yet registered is therefore possible (that is how the demo's duplicate is made). A later build asks first, as "A booking already pending" says. *(from the next release)*

## Exit codes and refusals

- Registered already: `already registered in this registry: the active token of KEY stands at the checkpoint validator's address`, before any transaction, exit 10.
- Deposit under the floor: `deposit-below-floor: the requested deposit of N lovelace is below the registry's initial floor of M lovelace (minimum ADA … + checkpoint deposit … + freeze bond … + one premium …); nothing was staged, signed or sent`, exit 10.
- An export that cannot be read or lacks its receipts: `kli-export-invalid`.
- No slot to book in yet: `no-interval-yet: the provider's forecast shows no slot to book in at the machine's clock (<UTC time>)`. It can come before the first transaction (`nothing was submitted; nothing was spent`: run again freely), after the chunk certificates of a long event settled (`the chunk certificates settled: …`), or after the premint settled (`the premint of the hash proof settled: …` and `the booking was not built`). In the last two, tell the person what was spent before they run it again: release 0.15.0 pays for the certificates and the premint again. A later build run with a key file pays only for what is missing ("Running it again after a stop"). *(from the next release)* The table in `refusals-and-exit-codes.md` lists the stages.
- A registry whose booking width is shorter than a slot: `booking-width-below-slot-length: the registry's booking width 5 s is shorter than a slot of 6 s` (seconds or minutes), before any transaction, exit 10; running again changes nothing.
- *(from the next release)* A booking already pending and the question not answered yes: `not booked: a booking is already pending for this identifier; nothing was signed or spent`, exit 10.
Full list: `refusals-and-exit-codes.md`.

## Check after

The receipt's `booking-output` matches `^[0-9a-f]{64}#[0-9]+$`. Record it and the `deadline-ms`. Next: `journey-fold.md` before the deadline.
