# Contributor instructions

Read [.specify/memory/constitution.md](.specify/memory/constitution.md) before
planning, implementing, reviewing or accepting work in this repository.

The accepted Lean model under `lean/` is the behavioral authority for every
layer that carries behavior: simulators, Aiken validators, Haskell builders
and the `ckeri` command line, generated vectors, the offered-API reference and
the docs. Repair code that contradicts clear Lean. If the Lean is wrong,
ambiguous, underspecified for a claimed behavior, or conflicts with a bound
upstream or consumer model, hold the affected acceptance and escalate to the
operator as a concrete user story with evidence; the Lean is rewritten first
and code is touched last. Do not invent a ruling, weaken an expectation or
count an unmet requirement as a pass. A gap the model deliberately leaves to
the technical layer is declared in writing before anything relies on it. All
of this applies to previously merged and released work.

Roles meet only on the chain (principle XII): no step performed by one role
may depend on anything another role hands over off chain, and there are no
layer-two mechanics. Everything the application validates about a request is
validated at booking, whether the controller or a benefactor books, by the
application mint. The folder is a
role of the Singular registry and is completely ignorant of this application;
`ckeri` wraps Singular's fold with an application adapter and holds no fold
logic of its own. A premise the model leaves opaque names the transaction and
the role that discharge it.

Stay consistent with the Singular command line and build on its code
(principle XIII): the same wallet, ledger-provider interface, fold, and rules
for time and settlement. What Singular lacks is built in Singular.

Registry rotations require joint witness confirmation under principle XIV. Apply
the creation-time fault bound on every rotation from a witnessed inception.
Only new registries provide this protection. Old registries are abandoned.
A bonded claim that a rotation above a checkpoint's number, signed by its
committed next keys, lacks the outgoing quorum suspends the checkpoint unless
refuted before it settles; its keys are refused from the moment the claim is
open. Any rotation the registry would accept without the claim refutes it,
whatever its number, and takes the bond less the treasury's part. A settled
claim pays the freeze bond to the claimant; every consumer refuses a suspended
checkpoint until the joint confirmation of the settled rotation lifts it and the
freeze bond is posted again. A suspension is not a conviction (principle XIV,
amended 2026-12-30). Registries created before issue 997 is delivered keep the
earlier rule of refutation.

Open escalations are kept in the
[Lean correspondence register](https://github.com/lambdasistemi/cardano-keri/issues/435).

Every implementation, reuse, repair or acceptance governed by the Lean loads
the shared `code-the-design` skill: the Lean owns semantics and vocabulary,
every theorem has a bound Given/When/Then story, and every invariant has at
least two executable implementation test layers.

Use [.github/pull_request_template.md](.github/pull_request_template.md) to
record the story, the exact model revision, the implementation mapping and the
verification limits. The constitution defines the full rules and the amendment
process.

## Skills

Activatable procedures live under `skills/`. Load the one whose description matches your task:

- [`skills/ckeri/`](skills/ckeri/SKILL.md): run or coach the `ckeri` command line (registry deploy, register, fold, advance, return, checkpoint and status, the 9 December demo), for someone who knows nothing of the project or for an expert. It has two modes (run, advisor), refuses secret material by name and stops before any preprod signing without a written go. It names `ckeri wallet` for the vault, signing and submitting bundles, and points to the `skills/singular` skill of lambdasistemi/singular for recovery. A CI check fails when it names a command or flag the built `ckeri` (the `ckeri wallet` tree included) or `singular` does not have.

Enter the demo shell once for the demo, by the last release, and type the commands inside it: `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo' --command bash --noprofile --norc`; for a single command only: `nix shell --ignore-env --keep-env-var HOME --keep-env-var TERM 'github:lambdasistemi/cardano-keri/v0.15.0?dir=offchain#demo' --command bash -c '<COMMAND>'`. The older `nix develop` shell of the same package stays.
