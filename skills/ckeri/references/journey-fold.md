# Fold a booked request

Sources: `docs/user/registry-journey.md`; `docs/user/register-on-a-local-devnet.md`; `ckeri registry fold --help`.

**Signs and spends.** One transaction from the **folder's own wallet**, which is not the controller's: it spends the request, inserts the identifier into the registry, delivers the checkpoint with its active token and pays the folder's fee, and pays the registration cost; the folder keeps the request's tip (observed in the demo run: `demo-452.md`, step 6).

## Before

- The folder has a vault of its own with funds; the controller's credentials are not used.
- the wallet configuration file (the chain: `koios-url`, `network-magic`) and `singular.json` (the registry: `state-token`, and `blueprint` only when it is not the demo shell's own). The person's own note, not a file of the skill: the folder's vault file (`--signing-key-vault`).
- It is before the request's deadline. A fold after it is refused (`register-on-a-local-devnet.md`, "A late fold is refused").

## Command

```bash
"$ckeri" registry fold --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --signing-key-vault "$FOLDER_VAULT" --passphrase-fd 3 \
  3<"$PASSPHRASE_FILE"
```

With no `--pending` the command finds the booked requests on the chain from the state token and folds the greatest batch that fits. `--pending TXID#INDEX` (repeat for several) names exactly the requests to fold (`registry-journey.md`). The registry's state is rebuilt from its public history; a provider that fails or cannot give the whole history stops the fold before anything is signed.

## Prints

A JSON receipt: `outcome` `success`, `fold-transaction`, `fold-fee`, `fold-outputs` (the checkpoint is among them), `folded` (each request with its `output`, `kind` and key; compare the `output` with the `booking-output` of the controller's receipt), `skipped`, `left`.

*(from the next release)* At a terminal the summary says `folded` and `skipped` one line for each request, after the `receipt:` line: `folded: TXID#INDEX registration IDENTIFIER` (or `termination`) and `skipped: TXID#INDEX REASON`, or `skipped: none`. `IDENTIFIER` is the text of the request's key, which the receipt gives in hexadecimal.

## Refusals (all before anything is submitted, exit 10)

- The key is already registered: `KeyAlreadyRegistered` with the key; with `--pending` naming the second booking of a registered identifier the line reads `registry fold refused before anything was submitted: KeyAlreadyRegistered "KEY"`, then `left: 1`.
- Requests were found and none can be folded: `no request can be folded: N request(s) …` then one `skipped: TXID#INDEX UnfoldableRequest (KeyAlreadyRegistered "KEY")` line per request and `left: 0`. A retry changes nothing for those requests. On preprod the list may also name requests of other registries at the same script address, each as `skipped: TXID#INDEX NotAcceptedByApplication` (the count in the first line includes them): they are not the person's, nothing is done about them, and the advisor says so (`demo-452.md`, step 7).
- Nothing found at all: `there is nothing to fold yet: Koios lists a new request up to about two minutes after it is booked, so retry then or name the request with --pending`.
Each ends with `nothing was submitted; nothing was spent`. Full list: `refusals-and-exit-codes.md`.

## Check after

`folded[].output` equals the booking's `booking-output`. Then read the checkpoint: `journey-read.md`.

## Provider premise

The fold's discovery relies on the provider listing every request: a request the provider leaves out is not folded and stays unspent, so it can be folded later or returned after its deadline, and nothing is lost but time (`docs/user/registry-journey.md`, "Book the registration and fold the public request").
