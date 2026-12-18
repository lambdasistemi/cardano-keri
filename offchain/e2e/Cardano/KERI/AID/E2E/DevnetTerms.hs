{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.AID.E2E.DevnetTerms
Description : the terms of the registry the devnet journey creates

One definition of the terms: the devnet journey applies them to the scripts of
its registry, and the identities page derives the scripts' hashes and sizes
from the same value.
-}
module Cardano.KERI.AID.E2E.DevnetTerms (
    devnetTerms,
    checkpointJourneyTerms,
    checkpointValiditySlots,
    checkpointForecastSlots,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.ReleaseTerms (
    releaseCheckpointTerms,
    releaseMinimumAda,
    releaseMinimumTip,
    releaseTerminationCarrier,
 )

{- | The terms of the devnet's registry: the release's amounts and a short processing
window. A termination request holds its carrier and the tip, which together fit in
the minimum ADA of a checkpoint output.
-}
devnetTerms :: RegistryTerms
devnetTerms =
    RegistryTerms
        { registryCheckpointTerms = releaseCheckpointTerms 0
        , registryParameters =
            ApplicationParameters
                { registrationCost = 1_000_000
                , minimumTip = releaseMinimumTip
                , processTime = 90_000
                , bookingWidth = 5_000
                }
        , registryMinimumAda = releaseMinimumAda
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = releaseTerminationCarrier
        }

{- | The terms of the registry the checkpoint journeys create on their own chain: 'devnetTerms' with a booking width that holds their validity window.

The window of a registration booking and of a registration fold is 'checkpointValiditySlots' = 170 slots of the chain's 0.1 s, 17.0 s of wall time, and a booking
interval may be no wider than the booking width (@bookingClock@, lean\/CardanoKeri\/Application.lean), so the width is the window in milliseconds: 17,000. Every other chain
keeps 'devnetTerms' and 25 slots; every other body of the journeys keeps 25 slots.
-}
checkpointJourneyTerms :: RegistryTerms
checkpointJourneyTerms =
    devnetTerms
        { registryParameters =
            (registryParameters devnetTerms){bookingWidth = checkpointValiditySlots * 100}
        }

{- | The validity window of a registration booking and a registration fold on the chain of the checkpoint journeys, in slots, and what it is measured against.

* Chain (offchain\/flake.nix, @checkpointGenesis@): slot length 0.1 s, active-slot coefficient 1, security parameter k = 70, epoch length 280 slots.
* Forecast ceiling: the node converts slots to times only as far as its forecast horizon, and the horizon is never nearer than 3k\/f slots past the tip
  (consensus: the safe zone of the era is the stability window 3k\/f; the horizon is the first slot of the epoch after the one holding the tip plus that
  window, so it only gets farther). 3 * 70 \/ 1 = 210 slots = 21.0 s. The validity upper bound of a body is converted when the body is evaluated, so the window
  must stay below it.
* Window: 170 slots = 17.0 s, 40 slots (4.0 s) under the ceiling.
* Margin over the longest stall of a runner observed in the hosted logs of #639 (5.6 s between planning a window and submitting its body): 17.0 \/ 5.6 = 3.0 times.
* Epoch: the ledger rejects a genesis whose epoch is shorter than ceil (3k\/f) = 210 slots (@validateGenesis@, cardano-ledger
  eras\/shelley\/impl\/src\/Cardano\/Ledger\/Shelley\/Genesis.hs); the node's randomness stabilisation window for Babbage and Conway is the same 3k\/f
  (ouroboros-consensus Cardano\/Node.hs); 280 slots = 4k\/f keeps the specification's larger window inside the epoch as well, and puts the three epochs the
  protocol-11 enactment waits for at about 75 s of wall time rather than the 27 s measured on the stock chain.
-}
checkpointValiditySlots :: Integer
checkpointValiditySlots = 170

-- | The smallest number of slots past its tip that the node of 'checkpointValiditySlots' forecasts: 3k\/f with k = 70 and f = 1.
checkpointForecastSlots :: Integer
checkpointForecastSlots = 210
