{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Lift
Description : @ckeri registry lift@ lifts a suspended checkpoint

The bodies and the rendering of @ckeri registry lift@: the run of an advance, over the lift of a suspension. It reports
what the payer put back into the checkpoint and what was paid, and to whom.
-}
module Cardano.KERI.Deployment.Registry.Command.Lift (
    runRegistryLift,
    runRegistryLiftWith,
    renderLiftFailure,
) where

import Cardano.KERI.Deployment.Registry.Advance (AdvanceRequest (..))
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    productionResolver,
    productionWriter,
    renderAddress,
    sayNotForMainnet,
 )
import Cardano.KERI.Deployment.Registry.Command.Rotation (
    RegistryAdvanceSettings (..),
    refusalStopClass,
    renderRefused,
    renderTransactionStop,
    rotationEventFields,
    runByRotation,
    transactionStopClass,
 )
import Cardano.KERI.Deployment.Registry.Lift (
    LiftFailure (..),
    LiftRefusal (..),
    Lifted (..),
    liftSuspension,
    renderLiftRefusal,
 )
import Cardano.KERI.Deployment.Registry.Write (finishCommand, refusedWithPlanned, textFields)
import Cardano.Ledger.Address (Addr)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.Receipt (OutcomeClass)

-- | Lift a suspension through Singular's write path. The one output is Singular's receipt.
runRegistryLift :: RegistryAdvanceSettings -> IO ()
runRegistryLift = runRegistryLiftWith productionResolver productionWriter

-- | The lift command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryLiftWith :: RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()
runRegistryLiftWith resolver writer settings = finishCommand (raTrace settings) "registry lift" $ \tracer ->
    runByRotation resolver writer "lift" sayNotForMainnet settings tracer $ \runtime request -> do
        reported <- newIORef []
        outcome <- liftSuspension runtime (\event -> modifyIORef' reported (<> rotationEventFields "lift" event)) request
        fields <- textFields <$> readIORef reported
        case outcome of
            Right lifted -> pure (fields <> textFields (liftedFields (advancePayer request) lifted))
            Left failure -> refusedWithPlanned (liftStopClass failure) [] (unlines (renderLiftFailure failure)) fields

-- | The amounts a lift moved, and who was paid the premium when one was paid.
liftedFields :: Addr -> Lifted -> [(Text, Text)]
liftedFields payee Lifted{..} =
    [ ("freeze-bond-restored", T.pack (show liftedFreezeBond))
    , ("premium-paid", T.pack (show liftedPremium))
    ]
        <> [("premium-paid-to", T.pack (renderAddress payee)) | liftedPremium > 0]

liftStopClass :: LiftFailure -> OutcomeClass
liftStopClass = \case
    LiftTransaction failure -> transactionStopClass failure
    LiftNotBuilt refusal -> refusalStopClass (sharedRefusal refusal)
  where
    sharedRefusal = \case
        LiftRefused refusal -> Just refusal
        _ -> Nothing

renderLiftFailure :: LiftFailure -> [String]
renderLiftFailure = \case
    LiftNotBuilt refusal ->
        renderRefused "lift" "" left (renderLiftRefusal refusal) $ case refusal of
            LiftRefused shared -> Just shared
            _ -> Nothing
    LiftTransaction failure -> renderTransactionStop "lift" "" failure
  where
    left = "the checkpoint output is where it was"
