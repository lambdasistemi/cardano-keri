{- |
Module      : Cardano.KERI.Deployment.Registry.Window
Description : The validity end of a deployment's transactions, from public Singular's window

Every transaction of @ckeri registry deploy@ carries a finite, exclusive upper slot, and it is
public Singular's: its window from
the tip over its usual span, with its pinned network time converting the instant an
hour after the tip's slot start to a slot and its horizon cutting it short. A claim and a
settlement read two times more: the time a window of theirs ends, and whether the tip has
reached a time. Nothing here is a window rule of its own.
-}
module Cardano.KERI.Deployment.Registry.Window (
    resolveTimeSource,
    bodyLifeIn,
    validityEndIn,
    windowWithinIn,
    reachedIn,
) where

import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), TimeReached (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.SessionReads (served)
import Data.Traversable (forM)
import Data.Word (Word32)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (ReadFailure, Session)
import Singular.Registry.SessionServices (ceilingSlot, slotStart)
import Singular.Registry.TimeSource (TimeSource, loadPinnedSource)
import Singular.State.Assemble (tipSlot, usualSpan, windowFromTip)

{- | The network time of a network: the directory given, as public Singular reads it, and without one the pinned
package of preprod. The command line gives the directory (its option, else the variable), and nothing here reads the
environment.
-}
resolveTimeSource :: Word32 -> Maybe FilePath -> IO (Either ReadFailure TimeSource)
resolveTimeSource = loadPinnedSource

{- | The end of a transaction built now: Singular's @windowFromTip session usualSpan@ over a session of the latest chain state, its tip and its network time. No usable
window is the answer of the window, not a failure; what cannot be read (the time source, the tip) is a failure, before anything is built.
-}
validityEndIn :: Session NoWitness IO -> IO ValidityEnd
validityEndIn acquired = do
    window <- windowFromTip acquired usualSpan
    pure $ case window of
        Just (_, upper) -> EndAt upper
        Nothing -> NoUsableWindow

{- | How long, in milliseconds of the network's time, a body built now can still be put on the chain: the window 'validityEndIn' reads, from the tip's slot to its exclusive upper slot.
Absent when no window is usable, which the build of the body says itself.
-}
bodyLifeIn :: Session NoWitness IO -> IO (Maybe Integer)
bodyLifeIn acquired = do
    window <- windowFromTip acquired usualSpan
    forM window $ \(tip, upper) ->
        (-) <$> served (slotStart acquired upper) <*> served (slotStart acquired tip)

{- | The window of a transaction built now that is at most this many milliseconds wide: Singular's @windowFromTip@,
with the time of its exclusive upper slot.
-}
windowWithinIn :: Integer -> Session NoWitness IO -> IO (Maybe BodyWindow)
windowWithinIn width acquired = do
    window <- windowFromTip acquired width
    forM window $ \(from, upper) -> BodyWindow from upper <$> served (slotStart acquired upper)

{- | Whether the tip has reached a POSIX time in milliseconds, and then the first slot at or after it. The times are
compared before a slot is asked for, so a time beyond the ledger's horizon is only said not to be reached.
-}
reachedIn :: Integer -> Session NoWitness IO -> IO TimeReached
reachedIn time acquired = do
    tip <- tipSlot acquired
    tipTime <- served (slotStart acquired tip)
    if time > tipTime
        then pure (NotReached tipTime)
        else ReachedFrom <$> served (ceilingSlot acquired time)
