# Lock a checkpoint in the model

!!! info "Plan"
    This page describes work that cardano-keri 0.7.0 does not do. It is a plan,
    not a description of the released system: see [What 0.7.0 does](../what-it-does.md).

Alice's current keys are stolen. The poison is her own lock on her checkpoint:
before she can assemble a rotation, her key holders sign a short declaration — over a preimage bound to the
policy, her AID and her current sequence — and anyone lands it.

The checkpoint is immediately unconsumable. The thief can do nothing
with it: no close, no second poison, no consumer authorization. The
only way out is a witnessed rotation, which clears the poison because
the poison belonged to the keys the rotation retires.

The poison is **epoch-local**. It is never witnessed. Anyone may relay
it. A second poison in the same epoch is refused. Freeze is refused
while poisoned. Top-up still lands: money does not need the quorum.

The one case this does not cover: if the thief also holds the **next**
keys, her rotation *is* control by KERI's own rule
([security properties of pre-rotation](https://trustoverip.github.io/kswg-keri-specification/#security-properties-of-pre-rotation)).
The poison lasts until that rotation and no longer. The stolen-current-keys
case it does cover is KERI's [establishment live attack](https://trustoverip.github.io/kswg-keri-specification/#establishment-live-attack). There is
no close for that thief to take: a checkpoint is alive until it is convicted.

Play the forks: Mallory and Hal try everything on the poisoned
checkpoint; Mallory tries the reap with the retired keys and is
refused.

See also [Hunters](hunters.md) and [No owner exit](reopen-revival.md).
