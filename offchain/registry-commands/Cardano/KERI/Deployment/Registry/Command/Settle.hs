{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Settle
Description : @ckeri registry settle@ settles a claim nobody refuted

The command reads the signer, the blueprint and the registry, and runs the builders' 'settleClaim' over Singular's
write. It reads no export and asks no question: the stake and the freeze bond go to the claimant the checkpoint records,
whoever sends the settlement.
-}
module Cardano.KERI.Deployment.Registry.Command.Settle (
    RegistrySettleSettings (..),
    runRegistrySettle,
    runRegistrySettleWith,
    renderSettleFailure,
) where

import Cardano.KERI.Deployment.Registry.Advance (AdvanceRefusal (..))
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    openedRegistry,
    productionResolver,
    productionWriter,
    renderAddress,
    renderInstantUtc,
    renderTxIn,
    renderWait,
    reportingRebuilds,
    sayNotForMainnet,
 )
import Cardano.KERI.Deployment.Registry.Command.Rotation (
    refusalStopClass,
    renderRefused,
    renderTransactionStop,
    transactionStopClass,
 )
import Cardano.KERI.Deployment.Registry.Settle (
    SettleEvent (..),
    SettleFailure (..),
    SettlePlan (..),
    SettleRefusal (..),
    SettleRequest (..),
    renderSettleRefusal,
    settleClaim,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refusedWithPlanned, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings)

-- | What the command line gives the command.
data RegistrySettleSettings = RegistrySettleSettings
    { rsBlueprint :: !FilePath
    , rsProvider :: !ProviderSettings
    , rsSigner :: !Signer
    , rsConfirmTimeout :: !(Maybe Int)
    , rsTrace :: !TraceRequest
    , rsRegistry :: !Asset
    , rsAid :: !Text
    -- ^ the identifier whose claim is settled
    }
    deriving stock (Show, Eq)

-- | Settle a claim through Singular's write path. The one output is Singular's receipt.
runRegistrySettle :: RegistrySettleSettings -> IO ()
runRegistrySettle = runRegistrySettleWith productionResolver productionWriter

-- | The command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistrySettleWith :: RegistryResolver -> RegistryWriter -> RegistrySettleSettings -> IO ()
runRegistrySettleWith resolver writer RegistrySettleSettings{..} =
    finishCommand rsTrace "registry settle" $ \tracer -> do
        (opened, blueprint, identity, record) <- preflight $ openedRegistry sayNotForMainnet tracer resolver "settle" rsBlueprint rsProvider rsSigner rsRegistry
        reportingRebuilds writer tracer "registry settle" opened rsProvider rsConfirmTimeout rsRegistry $ \_ _ runtime payer -> do
            reported <- newIORef []
            claimant <- newIORef []
            -- nothing is asked: the fee is all the sender pays
            let ask SettlePlan{settleMove} = True <$ writeIORef claimant [("claimant", T.pack (renderAddress (movePayee settleMove)))]
            outcome <-
                settleClaim
                    runtime
                    ask
                    (\event -> modifyIORef' reported (<> settleEventFields event))
                    SettleRequest
                        { settleBlueprint = blueprint
                        , settleIdentity = identity
                        , settleRecord = record
                        , settleAid = rsAid
                        , settlePayer = payer
                        }
            fields <- textFields <$> ((<>) <$> readIORef claimant <*> readIORef reported)
            case outcome of
                Right _ -> pure fields
                Left failure -> refusedWithPlanned (settleStopClass failure) [] (unlines (renderSettleFailure failure)) fields

-- | What a settlement reports as it happens, as the fields of its receipt.
settleEventFields :: SettleEvent -> [(Text, Text)]
settleEventFields = \case
    SettleSpending{eventSpent = spent, eventClaimedSequence = settled, eventPaid = paid} ->
        [ ("checkpoint-spent", T.pack (renderTxIn spent))
        , ("settled-sequence-number", T.pack (show settled))
        , ("claimant-paid", T.pack (show paid))
        ]
    SettleSubmitting{} -> []
    SettleSettledOnChain{eventTransaction = txId, eventSuccessor = successor, eventFee = fee} ->
        [ ("settle-transaction", renderTransactionId txId)
        , ("checkpoint-output", T.pack (renderTxIn successor))
        , ("settle-fee", T.pack (show fee))
        ]

settleStopClass :: SettleFailure -> OutcomeClass
settleStopClass = \case
    SettleTransaction failure -> transactionStopClass failure
    SettleNotBuilt refusal -> refusalStopClass (sharedRefusal refusal)
    SettleDeclined -> ClientRefusal

-- | The refusal of a settlement that an advance makes too.
sharedRefusal :: SettleRefusal -> Maybe AdvanceRefusal
sharedRefusal = \case
    SettleDeploymentRefused refusal -> Just (DeploymentRefused refusal)
    _ -> Nothing

-- | The text of a stopped settlement.
renderSettleFailure :: SettleFailure -> [String]
renderSettleFailure = \case
    SettleNotBuilt refusal -> renderRefused "settle" "" left (renderSettleRefusal renderWait renderInstantUtc refusal) (sharedRefusal refusal)
    SettleDeclined -> renderRefused "settle" "" left "not-settled: nothing was sent" Nothing
    SettleTransaction failure -> renderTransactionStop "settle" "" failure
  where
    -- the checkpoint a settlement spends is a claimed one, not a live one
    left = "the checkpoint output is where it was"
