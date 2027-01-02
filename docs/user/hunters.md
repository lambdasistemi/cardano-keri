# Hunters

!!! info "Partly a plan"
    The checkpoint validator of the release accepts a hunter's freeze, the
    controller's deposit rotation that unfreezes and a top-up of the pool, each as
    one transaction, and they run on a local test chain. It also accepts a claim
    that a later rotation lacks its receipts, which it does not check; if nobody
    refutes it, it can be settled, and the settlement pays the claimant the
    freeze bond ([suspend a
    checkpoint](../what-it-does.md#suspend-a-checkpoint)). Release 0.15.0 of `ckeri`
    has no command that builds any of these, and a later one has commands only for
    [the claim and its settlement](suspend.md) *(from the next release)*. No hunter
    service exists, and none of these steps has a record on preprod. The rest of this page is the plan for that role: see
    [What the release does](../what-it-does.md) for the released system.

For the ordinary funded rotation, see [Rotate and read again](registry-journey.md#rotate-and-read-again).

Hal is a hunter: anyone paid to land an owner's rotation on chain, or to
freeze a checkpoint whose pool cannot pay for one. He watches Alice's witnesses. When they [receipt](https://trustoverip.github.io/kswg-keri-specification/#receipt-messages) a
rotation, he lands it and the chain pays him the premium `P` (the fee for
landing a rotation) from her pool of advance funds.
The premium, and the freeze bond below, each arrive as one output at the address the hunter names, holding only ada and a small inline datum that names the spent checkpoint. A hunter paid for two steps by one transaction receives two outputs. This is the code after issue 757, not release 0.12.0 or an earlier one ([how a payment arrives](../what-it-does.md#how-a-payment-arrives)).
That is story 2 on the [checkpoint simulation](../simulator/index.html). In
KERI's vocabulary Hal is a
[watcher](https://trustoverip.github.io/kswg-keri-specification/#indirect-exchange-via-witnesses-and-watchers) with a wage; the
receipts he waits for are the ones KERI's
[witnessing policy](https://trustoverip.github.io/kswg-keri-specification/#witnessing-policy) requires.

When the pool cannot cover `P`, and no claim is open or settled on her
checkpoint, he freezes her instead. He presents the
later rotation as evidence, exactly as the log exports it, and takes the freeze
bond `B` (what a hunter takes when the pool cannot pay). The datum keeps its old
keys and sequence number; only the frozen flag is set, and the checkpoint then
holds the minimum ADA, the deposit and the pool. The freeze
lands it and pays the bond to the funding address. The checkpoint is inert to everyone but the next keys:
consumers reject it; a second freeze is refused; the poison (the owner's own
lock on the checkpoint) still belongs to the current quorum.

Alice unfreezes with her next witnessed rotation, landed with the deposit
option: the rotation writes the exact bytes her new keys sign,
an intent that names the network, the checkpoint policy, the spent output, her
identifier, the new sequence number, the new epoch and the amount, and lands the
rotation with those signatures. The successor is unfrozen and holds `B` again, so
the checkpoint is consumable again; the premium is paid exactly when the pool
covers it, as for any rotation. Nobody else can choose the deposit option for
her rotation, and a signature for one output is worthless for another. On a
checkpoint that is not frozen the intent names an amount of zero and the deposit
brings nothing. See
[The deposit intent](../design/aid-model.md#the-deposit-intent)
for what is signed.

Anyone may top up the pool by at least one premium, once between two
rotations; nobody signs anything. The top-up sets a mark in the datum and
changes nothing else. Every rotation clears the mark and a freeze keeps it. A
freeze is refused while the pool covers the premium. The top-up
refuses an amount below the premium and a checkpoint already topped up
since its last rotation before it builds anything.

Two hunters can race the same rotation. One winner, one refusal. The
closer chooses *when* the reap (the owner's close, a rotation by the next
keys) happens, never *who* is paid: a copied reap with the payee rewritten
is refused.

The earlier freeze-for-lag, ACTIVE to ARMED with a deadline, after which the
hunter claimed the bond, is gone: a freeze arms nothing and waits for nothing.
The freeze that remains is what a hunter takes when the owner's pool has run
dry, in a single transaction. The claim that suspends a checkpoint is another
step.

See [Rotate and read again](registry-journey.md#rotate-and-read-again), [Poison](poison.md), and the
[consumer checklist](consumer-checklist.md).
