{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Lift
Description : @ckeri registry lift@ lifts a suspended checkpoint

Not written yet: it refuses.
-}
module Cardano.KERI.Deployment.Registry.Command.Lift (
    runRegistryLift,
    runRegistryLiftWith,
) where

import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    productionResolver,
    productionWriter,
 )
import Cardano.KERI.Deployment.Registry.Write (finishCommand, refuse)

runRegistryLift :: RegistryAdvanceSettings -> IO ()
runRegistryLift = runRegistryLiftWith productionResolver productionWriter

runRegistryLiftWith :: RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()
runRegistryLiftWith _ _ settings = finishCommand (raTrace settings) "registry lift" $ \_ -> refuse "registry lift is not built yet"
