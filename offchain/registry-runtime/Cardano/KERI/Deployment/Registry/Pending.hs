{- |
Module      : Cardano.KERI.Deployment.Registry.Pending
Description : The bookings waiting for one identifier (#713)

The requests booked for an identifier and not folded yet, as the provider shows them, read with the discovery the fold uses. A
provider may leave a request out, so an empty answer says only that it shows none.
-}
module Cardano.KERI.Deployment.Registry.Pending (
    PendingBooking (..),
    pendingBookings,
    foundBookings,
    judgedBookings,
    bookingIsPast,
    pastDeadlineAdvice,
) where

import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Application (keriRequests)
import Cardano.KERI.Deployment.Registry.Chain (tryNode)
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
    , bookingPast :: !(Maybe Bool)
    -- ^ whether that time is reached, so that it can only be returned; nothing when the chain's tip was not read
    }
    deriving stock (Show, Eq)

-- | The bookings the provider shows waiting for this identifier, each judged against its deadline where the tip can be read.
pendingBookings :: Session NoWitness IO -> RegistryDeployment -> ByteString -> IO [PendingBooking]
pendingBookings session deployment aid = foundBookings session deployment aid >>= judgedBookings session

-- | The bookings as the provider shows them, none judged yet. A read it does not answer is raised.
foundBookings :: Session NoWitness IO -> RegistryDeployment -> ByteString -> IO [PendingBooking]
foundBookings session deployment aid = do
    (pending, _) <- discoverPending session (keriRequests deployment) (singularIdentity (scriptsRegistry (deploymentScripts deployment))) []
    pure
        [ PendingBooking (pendingRef held) deposit (regDeadline registration) Nothing
        | held <- pending
        , RegistrationRequest registration <- [pendingRequest held]
        , regKey registration == aid
        , let Coin deposit = regDeposit registration
        ]

-- | Say of each booking whether its deadline is reached. They stay as they are when the tip cannot be read.
judgedBookings :: Session NoWitness IO -> [PendingBooking] -> IO [PendingBooking]
judgedBookings _ [] = pure []
judgedBookings session found =
    tryNode tipStart >>= \case
        Right now -> pure [booking{bookingPast = Just (bookingDeadline booking <= now)} | booking <- found]
        Left _ -> pure found
  where
    -- the start of the chain's tip slot: the time a booking's interval is planned from and a return is judged by
    tipStart = do
        tip <- tipObservation session >>= either (fail . show) (pure . value)
        slotStart session (observedSlot tip) >>= either (fail . show) pure

-- | Whether the booking is known to be past its deadline.
bookingIsPast :: PendingBooking -> Bool
bookingIsPast booking = bookingPast booking == Just True

-- | What can still be done with a booking past its deadline, whose output is given.
pastDeadlineAdvice :: String -> String
pastDeadlineAdvice output =
    "it can no longer be folded; its deposit is still locked until it is returned: ckeri registry return --request " <> output
