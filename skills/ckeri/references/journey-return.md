# Return an expired request

Sources: `docs/user/register-on-a-local-devnet.md` ("An unfolded request comes back", the table of the three steps); the usage `ckeri registry return` prints when it is refused for a missing setting (the registry commands have no help text). The demo run supplies the printed fields (`demo-452.md`).

**Signs and spends.** One transaction from the returner's wallet, which may be any wallet. After the request's deadline anyone may return it: the request's refund address is paid everything but the tip, the returner keeps the tip, and a return that pays another address is refused. The refund is one output of its own, with a small inline datum naming the request (the code after issue 757, not release 0.12.0 or earlier); the receipt's `refund-output` is that output.

## Before

- The request reference: the `booking-output` (`TXID#INDEX`) of the booking's receipt.
- The deadline has passed. Before it, the command refuses (below) and spends nothing: that refusal is itself a check.
- the wallet configuration file (the chain: `koios-url`, `network-magic`) and `singular.json` (the registry: `state-token`, and `blueprint` only when it is not the demo shell's own). The person's own note, not a file of the skill: the returner's vault file (`--signing-key-vault`).

## Command

```bash
"$ckeri" registry return --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$RETURNER_VAULT" --passphrase-fd 3 \
  --request "$REQUEST_REFERENCE" 3<"$PASSPHRASE_FILE"
```

## Prints

A JSON receipt: `outcome` `success`, `return-transaction`, **`refund-address`**, **`refund-lovelace`**, `refund-output`, **`tip-lovelace`** (the returner's), `return-fee`, `return-request` (the request returned), `deadline-ms`. Check `return-request` is the reference asked and the refund address is the one the booking named (the controller's).

## Refusals

- Before the deadline: `registry return refused by the command, before any transaction: deadline-not-reached: 3 min 44 s left until the request's deadline of 2026-12-07T19:45:30.300Z, measured from the start of the chain's tip slot (2026-12-07T19:41:46.700Z); the command can be run again then`, then `nothing was submitted; nothing was spent`, exit 10. The time left is the one printed (minutes and seconds, rounded up, measured on the chain): give it to the person and add 30 seconds. The receipt also carries `deadline-ms`, `tip-slot-start-ms` and `machine-clock-ms`.
Other refusals: `refusals-and-exit-codes.md`.

## Provider premise, and what is not documented

A request the provider left out of the folder's discovery stays unspent and can be returned after its deadline; nothing is lost but time (`docs/user/registry-journey.md`, "Book the registration and fold the public request"). Not documented: how to find an expired request other than through the fold's discovery or a known output reference (`booking-output`); no other search is described, so ask for the reference.
