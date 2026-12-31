# Consumer checklist

[Read a registry checkpoint](registry-journey.md#read-the-checkpoint) to locate the output those checks apply to.

A treasury wants to pay Alice using the key state from its chosen registry.
It must reject a convincing checkpoint from another registry, another AID or
another network, as well as a checkpoint that is claimed, suspended, frozen,
poisoned, too young or awaiting termination.

!!! note "Model rule; production conformance remains open"
    The reviewed consumer model and its executable simulator express this
    rule. They do not establish a deployed consumer, a Cardano datum decoder
    or a current-output observer.
    No transaction of the release sets the poisoned flag: the check stays, so a
    consumer refuses such a datum when one exists.
    This code is not for mainnet.

## Fix the intended identity first

The treasury fixes its network, published KERI release, the credential of the
checkpoint validator where that release keeps its checkpoints, registry
creation seed, the application and the intended AID independently of the output it is checking. A
trusted integration supplies the actual network and resolves the complete
release and the checkpoint credential. An unknown release or checkpoint
credential, or a network mismatch, is an error or refusal, never permission to
adopt the candidate's values.

```mermaid
flowchart TD
  T["Fix trusted context"] -->|then| E["Validate network<br/>and release"]
  E -->|then| O["Check candidate<br/>asset and datum"]
  O -->|then| V["Check credential<br/>and lifecycle"]
  V -->|result| P["All pass: check payment<br/>Any fail: refuse payment"]
```

The candidate supplies evidence to compare with the fixed context. It does
not choose the context. The payment's own authorization remains a separate
check after holding eligibility succeeds.

## Check the complete holding

The model's `consumableHolding` proposition and `consumableHoldingB`
executable predicate require all of the following:

1. The observed network equals the intended network, and the resolved release
   equals the complete intended descriptor: application policy, application
   credential, state program and state policy; and the resolved checkpoint
   credential equals the intended one.
2. The output sits at that checkpoint credential, never at the release's
   application credential, where only configuration records and requests live.
3. The complete expected representative asset has aggregate quantity exactly
   one in that output. Both its policy and name matter; two duplicate entries
   of quantity one count as two and fail.
4. The same output has an application datum that the selected release decoder
   accepts for the intended AID.
5. Its decoded state is live, unfrozen and unpoisoned, and the current slot
   is at least its birth slot plus the juvenility window. A checkpoint under a
   [claim](../what-it-does.md#suspend-a-checkpoint), or suspended, has a datum
   of another form, which that decoder does not accept. Equality at that
   boundary is sufficient. A zero window permits consumption at birth.

The representative name is derived from the complete registry identity and
encoded AID key through the imported Singular `activeAsset`. The registry
identity is derived from the release and creation seed through `stateAsset`.
It is not the raw AID, a human registry label or the allocated registration
serial. See [Exact consumer identity](../design/consumer-identity.md) for the
selected declarations and explicit encoding assumptions.

A live model state holds the conviction bond; an unfrozen one holds the
freeze bond. Establishing that a real output's datum and lovelace represent
those model values is an additional implementation obligation. A Boolean
flag alone is not evidence of physical value.

## Follow the lifecycle story

Registration does not grant immediate consumption: juvenility still applies.
Authorized rotations retain the same representative asset. There is no owner
exit: no parking and no revival. A convicted checkpoint is
not eligible; its token is held until the matching recorded request is consumed
by the actual terminal fold. Only that completion establishes that the key is terminal.

Once the key is terminal, the same key cannot register again in that registry.
Another registry can legitimately register the same AID; its token still
fails this treasury's original context. This is not global AID uniqueness.

[Play the treasury story](../simulator/index.html?story=11): inspect the exact
holding, change an identity field, then follow creation, registration,
rotations, conviction and the matching terminal completion. The
simulator labels its finite naming and datum interpretations.

## Complete the integration before relying on it

The transaction must validate its current reference input, scripts, complete
value and datum, then check the payment's own signatures against the current
threshold. Neither immutable registration metadata nor the model's
`realizesState` premise establishes that an output reference is still unspent.

Reject zero or several eligible candidates. Missing tokens alone do not prove
that an identity was never registered or is terminal. Unknown releases,
network errors and provider failures must not become “key unknown”.
The model has no checkpoint expiry field; booking intervals do not define
consumer expiry or renewal.

Production acceptance remains held until both implementation layers execute:
properties over the real decoder, value map, scripts and trusted context;
and a connected boundary journey through genuine creation, registration,
updates, conviction and terminal burn. Lean proofs and JavaScript replay
are model evidence, not either production layer. See the
[trust boundaries](../design/trust-model.md#the-consumers-predicate).
