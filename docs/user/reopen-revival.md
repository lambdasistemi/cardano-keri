# No owner exit

!!! note "In the release"
    There is no owner exit: no close, no parking and no revival, and no
    withdraw. Conviction is the only way a checkpoint ends. `ckeri` has
    no `close`; the close of the version 1 release, made by the **current**
    keys, is recorded on [Version 1 close on preprod](close.md). Play
    [the checkpoint simulator](../simulator/index.html) and
    [the registry simulation](../simulator/registry/index.html) for the model.

As an identity owner, Alice keeps her checkpoint — bonds, rotations,
unfreezing, top-ups — until it is convicted. There is no step that takes her
checkpoint off chain, parks it or brings it back.

As a relying party, the treasury sees a checkpoint that is live, claimed,
suspended or convicted. It consumes only a live one, and only when bonded, not poisoned in
the model, and past the juvenility window `W`. A conviction needs a
[duplicity](https://trustoverip.github.io/kswg-keri-specification/#duplicity)
proof against the checkpoint's key state. It moves the conviction bond to the
convictor and the freeze bond and pool to the refund address, and leaves the
convicted checkpoint's output. A booking of its termination moves the token to the
request. Only the associated Registry fold consumes
that request, burns the token and makes the registry key terminal for good.
Registering the same AID again is refused forever: the token is minted once.

What happens to the bonds and pool of an owner who simply stops maintaining a
checkpoint is an open economic question. Today they leave a live checkpoint
only through rotation premiums, a freeze (the freeze bond, to a hunter), a
[settled claim](../what-it-does.md#suspend-a-checkpoint) (the freeze bond, to
the claimant) and conviction. Parking was removed because it left unsettled who holds the
deposit while parked and how a sponsor is tracked; it may return only with an
economic model that settles both.

The [close page](close.md) records the version 1 command on preprod. It is
history, not what the release does.
