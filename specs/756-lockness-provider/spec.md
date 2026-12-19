# ckeri reads and submits through Singular 3.0.0's ledger provider

Issue: https://github.com/lambdasistemi/cardano-keri/issues/756. Model position: Below (transport, chain
observation, submission). No Lean declaration is touched.

## User story

As anyone who runs `ckeri` (controller, benefactor, folder, relying party), I want every command to read the chain and
submit transactions through the ledger provider Singular uses, so that `ckeri` holds no chain-access code of its own
and behaves like the Singular command line it builds on (constitution, principle XIII).

## Requirements

- **provider-only-chain-access**: every `ckeri` command that reads the chain or submits a transaction does it through
  Singular's `LedgerProvider`, constructed by Singular 3.0.0's construction (`Singular.Registry.LocknessKoios`). No
  `ckeri` component holds a Koios client, transport, paging rule or answer decoder of its own.
- **koios-only-at-construction**: after the change `scripts/koios-confinement.list` names only provider construction
  sites and the settings that fill them (`--koios-url`, `--koios-token-file`, their wallet-library variables, the
  refused older names). No entry of kind `waiting`, `pending-removal` or `pending-line` remains. The development-network
  facade, if a journey still needs it, is named with its reason.
- **deployment-koios-deleted**: the `deployment-koios` library is gone. Its modules that hold no Koios move to a
  provider-neutral component without Koios names; its Koios modules are deleted, not moved.
- **no-lost-assertion**: every deleted Koios-only test is replaced by a test through the provider (Singular's
  `lockness-ledger-provider:test-support` recorded exchanges, or the development network) that fails whenever the old
  one would have failed. A mapping deleted-test → replacement is recorded in `evidence/test-mapping.md`.
- **singular-release-pin**: the Haskell Singular pin is v3.1.0 (`668b7ac3cbee5afc4bc845b486d0529efaad0d1f`, which adds the read of a transaction by its id that the booking link needs) in every
  place `scripts/singular-pins.txt` lists; the Lean and Aiken pins do not move. haskell-lockness stays at
  `e53b1be890f8d980b26065ea82b6a697a9ee9dc5`, the revision Singular 3.0.0 pins; every other shared dependency pin
  follows Singular 3.0.0 where the build needs one build plan.
- **no-service-text-in-public-output**: Singular's rule as Singular 3.x applies it. A refused read publishes its kind
  only, never the text the service sent, before and after a send (asserted on both sides). A submission rejection's
  reason is published as Singular publishes it (haskell-lockness `Rejected` body, Singular `SubmitRefused`, the
  receipt), listed as a behaviour change (ruling of 2026-12-18). A token file is never named by its path.
- **journeys-through-the-provider**: the development-network journeys pass, including a write submitted through the
  provider: registry deploy, register, fold, return, advance, checkpoint, status, the attestation journey, the wallet
  mount, the end-to-end registry deploy census.
- **preprod-read-parity**: the switch to the provider does not change what `ckeri status` and `ckeri checkpoint` print
  on preprod, shown on both sides of the checkpoint generation change merged from main. Before that merge, the base
  (`52dbd45f`) and the candidate give the same complete answer on the preprod registry of the 14 December record
  (`evidence/parity-3.1.0-d9f75b4d.txt`); after it, main's own `ckeri` and the candidate refuse that older registry
  identically (`evidence/parity-merged-708b3fa7.txt`). No current-generation registry exists on preprod, so the
  complete-link read of the current generation is shown on the development network (journeys-through-the-provider).
  Reads only: no preprod write, no key (revised 2026-12-19).
- **behaviour-changes-listed**: every public behaviour change (refusal text, exit code, receipt field, flag) is listed
  in the pull request body; a removed flag is a breaking change.
- **docs-and-skill-match**: user docs and `skills/ckeri` describe what ships.
- **lean-untouched**: no path under `lean/` changes.

## Rejection behaviour

A read the provider cannot answer is refused by the provider's failure kind, never by a `ckeri` re-read through Koios.
A read or submission the provider interface lacks is not built here: it stops the slice and goes to the desk as a
question naming the missing operation.

## Observable success

`./scripts/check-koios-confined.sh` passes with a list of construction sites only; every hosted CI job the diff reaches
is green on the pushed head; the preprod comparison shows identical answers.
