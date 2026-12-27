{- |
Module      : Cardano.KERI.Deployment.Registry.Pending
Description : The bookings waiting for one identifier (#713)

The requests booked for an identifier and not folded yet, as the provider shows them, read with the discovery the fold uses. A
provider may leave a request out, so an empty answer says only that it shows none.
-}
module Cardano.KERI.Deployment.Registry.Pending (
    PendingBooking (..),
    pendingBookings,
    pastDeadlineAdvice,
) where

import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Application (keriRequests)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), singularIdentity)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.TxIn (TxIn)
import Data.ByteString (ByteString)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Session (..), TipObservation (..))
import Singular.Registry.SessionServices (slotStart)
import Singular.State.Fold (PendingRequest (..), Registration (..), Request (..), discoverPending)

-- | One booking waiting to be folded.
data PendingBooking = PendingBooking
    { bookingRef :: !TxIn
    -- ^ the output that holds it
    , bookingDeposit :: !Integer
    -- ^ the deposit it locks, in lovelace
    , bookingDeadline :: !Integer
    -- ^ until when it can be folded, in POSIX milliseconds
    , bookingPast :: !Bool
    -- ^ whether that time is reached: it can only be returned then
    }
    deriving stock (Show, Eq)

-- | The bookings the provider shows waiting for this identifier. A read it does not answer is raised.
pendingBookings :: Session NoWitness IO -> RegistryDeployment -> ByteString -> IO [PendingBooking]
pendingBookings session deployment aid = do
    (pending, _) <- discoverPending session (keriRequests deployment) (singularIdentity (scriptsRegistry (deploymentScripts deployment))) []
    let found =
            [ (pendingRef held, deposit, regDeadline registration)
            | held <- pending
            , RegistrationRequest registration <- [pendingRequest held]
            , regKey registration == aid
            , let Coin deposit = regDeposit registration
            ]
    if null found
        then pure []
        else do
            now <- tipStart
            pure [PendingBooking ref deposit deadline (deadline <= now) | (ref, deposit, deadline) <- found]
  where
    -- the start of the chain's tip slot: the time a booking's interval is planned from and a return is judged by
    tipStart = do
        tip <- tipObservation session >>= either (fail . show) (pure . value)
        slotStart session (observedSlot tip) >>= either (fail . show) pure

-- | What can still be done with a booking past its deadline, whose output is given.
pastDeadlineAdvice :: String -> String
pastDeadlineAdvice output =
    "it can no longer be folded; its deposit is still locked until it is returned: ckeri registry return --request " <> output <> "; a new booking is needed"
