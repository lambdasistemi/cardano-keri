{- |
Module      : Cardano.KERI.Deployment.Registry.Pending
Description : The bookings waiting for one identifier (#713)

The requests booked for an identifier and not folded yet, as the provider shows them, read with the discovery the fold uses. A
provider may leave a request out, so an empty answer says only that it shows none.
-}
module Cardano.KERI.Deployment.Registry.Pending (
    PendingBooking (..),
    pendingBookings,
) where

import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Application (keriRequests)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), singularIdentity)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.TxIn (TxIn)
import Data.ByteString (ByteString)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (Session)
import Singular.State.Fold (PendingRequest (..), Registration (..), Request (..), discoverPending)

-- | One booking waiting to be folded.
data PendingBooking = PendingBooking
    { bookingRef :: !TxIn
    -- ^ the output that holds it
    , bookingDeposit :: !Integer
    -- ^ the deposit it locks, in lovelace
    , bookingDeadline :: !Integer
    -- ^ until when it can be folded, in POSIX milliseconds
    }
    deriving stock (Show, Eq)

-- | The bookings the provider shows waiting for this identifier. A read it does not answer is raised.
pendingBookings :: Session NoWitness IO -> RegistryDeployment -> ByteString -> IO [PendingBooking]
pendingBookings session deployment aid = do
    (pending, _) <- discoverPending session (keriRequests deployment) (singularIdentity (scriptsRegistry (deploymentScripts deployment))) []
    pure
        [ PendingBooking (pendingRef held) deposit (regDeadline registration)
        | held <- pending
        , RegistrationRequest registration <- [pendingRequest held]
        , regKey registration == aid
        , let Coin deposit = regDeposit registration
        ]
