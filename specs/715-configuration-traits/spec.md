# Register inceptions that declare configuration traits

Issue: https://github.com/lambdasistemi/cardano-keri/issues/715.

## Model position

Below the model, as a declared technical gap (constitution VII). The model's event content (`lean/CardanoKeri/Duplicity.lean`, `Content`) has no configuration traits, and the registry does not interpret them. Before any code relies on that, the gap is declared in `lean/EXTERNAL-PREMISES.md` (section "Ordinary inception prefix at booking"). The Lean definitions do not change, and the new Lean history hash goes on `docs/architecture/registry-identities.md`.

## Story

As a benefactor, I register the GLEIF Root identifier `EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2` (1,181-byte inception, `"c":["EO"]`) from its public log, so that its checkpoint is on chain. Today the booking refuses it with `R6EventNotCanonical`, before any transaction, because the event binding rebuilds the inception with an empty configuration list.

## Requirements

- **traits-bound-as-signed**: the booking's event binding takes the `c` list from the event bytes instead of fixing it at empty. The binding moves in both layers together: `onchain/lib/cardano_keri/checkpoint/registration.ak` and `offchain/lib/Cardano/KERI/AID/Checkpoint/Registration.hs`. The registry carries no trait in the datum and interprets none.
- **malformed-traits-refused-alike**: a `c` value that is not a JSON list of strings the event reader admits is refused with the same verdict in both layers (neither binding reports where it stops reading; the two layers are compared on their verdicts).
- **vectors-generated**: generated cross-layer vectors (constitution II) cover:
  - `"c":["EO"]` accepted;
  - `"c":["EO","DND"]` accepted;
  - a malformed `c` refused;
  - the GLEIF Root inception through the registration binding in both layers.
- **empty-traits-unchanged**: an inception with `"c":[]` binds exactly as before.
- **gap-declared**: the paragraph in `lean/EXTERNAL-PREMISES.md`, and a line in `docs/architecture/identity-ops.md` saying the registry binds configuration traits as signed and does not interpret them.
- **preprod**: a fresh registry deployed on preprod with the new validator. The GLEIF Root registered (certificates, premint, booking) and folded, and every transaction's cost written down.

## Refusals

- A malformed configuration list is refused before any transaction, and the reason is named.
- Every other refusal is unchanged.
