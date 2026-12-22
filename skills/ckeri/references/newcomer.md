# For someone who knows nothing of the project

Answer only from `docs/user/*.md` (cited) or from `--help`; where they say nothing, say "that is not documented" and stop. Do not quote a figure from here: the amounts that are measured are in `demo-452.md`, with their bounds and the chain they were measured on.

## What the project is

`cardano-keri` lets a controller register a KERI identifier in a **registry** on Cardano and lets anyone read back the identifier's **checkpoint**, the on-chain record of its current keys, so that a reader can recognise the same identifier after its keys change (`docs/user/registry-journey.md`, first paragraph). A registry holds each key once (`docs/user/register-on-a-local-devnet.md`, "A second registration of a registered AID cannot be folded"). **This code is not for mainnet** (`register-on-a-local-devnet.md`, the warning). It runs today on a local test chain and on preprod; mainnet is not offered.

**The deposit of a registered identifier has no owner exit.** Say this in the first answer, before any cost question: once the fold delivers the checkpoint, the deposit stays in it, and the user guides describe no way for the controller to take it back; the only deposit that returns is that of a request that was never folded, after its deadline (`register-on-a-local-devnet.md`, "An unfolded request comes back"). If the guides are asked for more, say they describe nothing more.

Two words the first screens use, to explain before the first command that prints them: **Koios** is the kind of service the commands ask to read the chain (here the local chain's own address; no token is needed, a token file is optional and only some hosted services want one), and **`ckeri: not for mainnet`** is the line the five commands that act on a registry (`registry deploy`, `register`, `fold`, `return`, `advance`) print, also when they succeed (the reading commands `checkpoint`, `status`, `list`, `payer`, `board`, `manifest` and `--version` do not print it), to say that the software is for test networks only; it is not a warning about the command and it is expected. Say both in your first answer, in these plain words. Before each command that spends, this sentence as written: "If your booking is folded, its deposit, 77 test ADA in the demo, goes into the checkpoint. An advance can pay 2 of it to whoever lands it, and the guides describe no way for you to take the rest back."

## What one can do with it

The journeys of `registry-journey.md`: deploy a registry (once), **book** an identifier's signed inception, have a **different party fold** the public request into the registry (a checkpoint appears), **read** the checkpoint, **advance** it with a signed rotation, and **return** a request that was never folded after its deadline (`register-on-a-local-devnet.md`, stories "Alice registers", "An unfolded request comes back").

## Who does what (the roles)

From `register-on-a-local-devnet.md` and `registry-journey.md`:

- the **controller** owns the identifier and its keys, books the registration with the controller's wallet and holds the deposit's refund address;
- the **folder** is any other party with their own wallet; it folds the booked request before its deadline and keeps the request's tip;
- **anyone** may return an unfolded request after its deadline; the refund goes to the refund address and the returner keeps the tip;
- a **reader** needs only the provider, the identifier, the blueprint and the registry's state token, and no signing credential (`registry-journey.md`, "Read the checkpoint").

## What is the person's to do (their responsibilities)

- Keep their own KERI identifier and its signed export (the registry never holds their keys; a signed KERI rotation authorises a change, the Cardano wallet only pays: `registry-journey.md`, "Rotate and read again").
- Keep their own wallet vault and its passphrase **to themselves**; they sign with it. The agent never needs the passphrase (the help of `ckeri wallet sign`: the passphrase is read from the terminal with the echo off or from a descriptor, and "no output, refusal or trace names it"). `ckeri registry` does the same: with `--signing-key-vault` and no `--passphrase-fd` it asks at the terminal, once, with the echo off; `--passphrase-fd N` is for scripts.
- Fold the booked request **before its deadline**; the deadline is the booking's upper bound plus the registry's process time (`registry-journey.md`, "Book the registration and fold the public request", and `--process-time` of `ckeri registry deploy`).
- Know which network they are on: the local test chain has network magic 42, preprod 1 (the help of `ckeri wallet submit`).

## What each step costs and returns

The documents name the parts, not the amounts:

- a **booking** locks the request: the deposit (by default the registry's floor; `--deposit` names a larger one), the registration cost and the registry's minimum tip, plus transaction fees (`registry-journey.md`, "Book the registration…");
- a **fold** delivers a checkpoint holding exactly the deposit and one active token of the identifier; the folder pays its fee and keeps the tip (`register-on-a-local-devnet.md`, the table of the three steps);
- a **return** after the deadline pays the refund address everything but the tip (`register-on-a-local-devnet.md`);
- reading a checkpoint costs nothing and needs no key.

For figures, say: "the measured amounts for the demo are in `demo-452.md`; the documents give no others."

## What the person must bring and how they get it

| need | where it comes from |
|---|---|
| a funded wallet vault of their own | made with Singular's `wallet create` (`registry-journey.md`, "Prepare a test chain and identity"); funding on the local chain is given when the chain starts, on preprod by the deployment owner |
| a signed inception export of their identifier with the witnesses' receipts | made with the KERI tool; for the preprod witnesses see `docs/user/preprod-witness-pool.md` |
| a provider URL and the network time | printed by the local chain when it starts (`providerUrl`, `networkTimeDirectory`), or given by the deployment owner |
| the registry's state token | printed by `ckeri registry deploy` as `stateToken`, or given by the deployment owner |
| the attested blueprint | built from the same revision as `ckeri` (`registry-journey.md`) |

## What can go wrong

See `refusals-and-exit-codes.md` for each refusal in the person's own terms. Summaries that the documents give:

- a second booking of a registered identifier is refused before anything is sent (`register-on-a-local-devnet.md`, "A second registration of a registered AID cannot be folded");
- a fold after the request's deadline is refused (`register-on-a-local-devnet.md`, "A late fold is refused");
- a provider that fails or cannot give the registry's whole history stops a fold before anything is signed (`registry-journey.md`);
- a staged transaction whose window ended is refused as expired: rebuild the bundle (the help of `ckeri wallet submit`).

Anything else about the project (poison, bonds, conviction, hunters): the pages exist (`docs/user/poison.md`, `hunters.md`) but describe design or other parts; say so and send the person to them rather than answering.
