{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Claim
Description : @ckeri registry claim@ opens a claim on a checkpoint

The run of an advance up to its write, over the builders' 'openClaim'. Before anything is signed the command says what
the claim locks, when it can be settled and what refutes it, and asks at a terminal.
-}
module Cardano.KERI.Deployment.Registry.Command.Claim (
    RegistryClaimSettings (..),
    runRegistryClaim,
    runRegistryClaimAsking,
    renderClaimFailure,
) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), KeyStateView (..), datumKeyState)
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (ReceiptsFound (..), RotationExport (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRefusal (..), AdvanceRequest (..))
import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Claim (
    ClaimEvent (..),
    ClaimFailure (..),
    ClaimPlan (..),
    ClaimRefusal (..),
    ClaimRequest (..),
    Claimed (..),
    openClaim,
    renderClaimRefusal,
 )
import Cardano.KERI.Deployment.Registry.ClaimRule (refutedByToday)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    productionResolver,
    productionWriter,
    renderAda,
    renderAddress,
    renderInstantUtc,
    renderTxIn,
 )
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..), asker)
import Cardano.KERI.Deployment.Registry.Command.Rotation (
    RegistryAdvanceSettings (..),
    refusalStopClass,
    renderRefused,
    renderTransactionStop,
    runByRotation,
    transactionStopClass,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryTransactionError (..))
import Cardano.KERI.Deployment.Registry.Write (finishCommand, refusedWithPlanned, say, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.State.Assemble (usualSpan)
import System.IO (stderr)

-- | What the command line gives the command.
data RegistryClaimSettings = RegistryClaimSettings
    { rcRotation :: !RegistryAdvanceSettings
    -- ^ the registry, the chain, the signer, the identifier and the export
    , rcYes :: !Bool
    -- ^ open the claim without the question
    }
    deriving stock (Show, Eq)

-- | Open a claim through Singular's write path. The one output is Singular's receipt.
runRegistryClaim :: RegistryClaimSettings -> IO ()
runRegistryClaim = runRegistryClaimAsking asker productionResolver productionWriter

-- | The command with the person it may ask, and the resolver and the write it is given.
runRegistryClaimAsking :: Asking -> RegistryResolver -> RegistryWriter -> RegistryClaimSettings -> IO ()
runRegistryClaimAsking person resolver writer (RegistryClaimSettings settings yes) =
    finishCommand (raTrace settings) "registry claim" $ \tracer ->
        runByRotation resolver writer "claim" settings tracer $ \runtime AdvanceRequest{..} -> do
            reported <- newIORef []
            unwindowed <- newIORef Nothing
            planned <- newIORef Nothing
            let ask plan@ClaimPlan{planTerms = terms} = do
                    writeIORef planned (Just plan)
                    rtWindowWithin runtime (min usualSpan (claimWindowMilliseconds terms)) >>= \case
                        -- no window to tell a time by: nothing is asked and nothing is opened
                        Nothing -> False <$ writeIORef unwindowed (Just (fst (planSpent plan)))
                        Just window -> do
                            let from = windowEndMs window + claimWindowMilliseconds terms
                            mapM_ (say stderr) (questionLines advanceAid (riFreezeBond advanceIdentity) from plan)
                            confirmed person yes
            outcome <-
                openClaim
                    runtime
                    ask
                    (\event -> modifyIORef' reported (<> claimEventFields event))
                    ClaimRequest
                        { claimBlueprint = advanceBlueprint
                        , claimIdentity = advanceIdentity
                        , claimRecord = advanceRecord
                        , claimAid = advanceAid
                        , claimExport = advanceExport
                        , claimWriter = advanceWriter
                        , claimPayer = advancePayer
                        }
            seen <- readIORef planned
            events <- readIORef reported
            let fields = textFields (events <> foldMap (\plan -> [("rotation-receipts", receiptsWord (planReceipts plan))]) seen)
            case outcome of
                Right claimed -> do
                    mapM_ (say stderr) (settleAdvice (raSigner settings) (claimedSettleFromMs claimed))
                    pure fields
                Left failure -> do
                    missing <- readIORef unwindowed
                    let stop = maybe failure (ClaimNotBuilt . ClaimNoWindow) missing
                    refusedWithPlanned (claimStopClass stop) [] (unlines (renderClaimFailure stop <> foldMap (shortOf stop) seen)) fields

{- | What a wallet that cannot fund the claim is told beside the builder's words, which name neither the amount asked
nor the amount held.
-}
shortOf :: ClaimFailure -> ClaimPlan -> [String]
shortOf failure ClaimPlan{planTerms} = case failure of
    ClaimTransaction (BuildRefused (NotEnoughFunds _)) ->
        ["ckeri: the claim locks " <> renderAda (claimStake planTerms) <> " ADA beside the fee"]
    _ -> []

-- | A yes on the line, or nobody at a terminal, goes on; a person is asked once, and anything but yes opens nothing.
confirmed :: Asking -> Bool -> IO Bool
confirmed person yes
    | yes = pure True
    | otherwise = do
        present <- askingAtTerminal person
        if present
            then (`elem` map Just ["y", "Y", "yes"]) <$> askingAnswer person "Open the claim? [y/N]"
            else pure True

{- | What is said before anything is signed, given the identifier, the checkpoint's freeze bond and the time the claim
could be settled from if it were built now.
-}
questionLines :: Text -> Integer -> Integer -> ClaimPlan -> [String]
questionLines aid freezeBond from ClaimPlan{planFacts, planRotation, planReceipts, planTerms = ClaimTerms{..}} =
    map
        ("ckeri: " <>)
        [ "a claim on " <> T.unpack aid <> " at sequence number " <> show live <> ", for the rotation to " <> show (cdNativeSn (rotationDatum planRotation))
        , "it locks " <> stake <> " ADA of your wallet"
        , "if nobody refutes it, it can be settled from about " <> renderInstantUtc from <> ", and you are paid " <> renderAda (claimStake + freezeBond) <> " ADA"
        , refutedByToday <> "; you then lose the " <> stake <> " ADA: " <> renderAda claimRefutedTreasuryAmount <> " to the treasury, " <> renderAda (claimStake - claimRefutedTreasuryAmount) <> " to whoever refutes it"
        , case planReceipts of
            ReceiptsSuffice -> "this rotation has its receipts, so anyone can refute the claim; to move the checkpoint use ckeri registry advance"
            ReceiptsMissing _ -> "the file has too few receipts of the checkpoint's witnesses; if they still run, ask them first: with their receipts the rotation can be advanced, and also refutes this claim"
        ]
  where
    live = maybe 0 cdNativeSn (datumKeyState (V2 planFacts))
    stake = renderAda claimStake

-- | What is said once the claim is made: a bundle's time is that of its own body.
settleAdvice :: Signer -> Integer -> [String]
settleAdvice signer from =
    map ("ckeri: " <>) $
        [ "from " <> renderInstantUtc from <> " this claim can be settled: ckeri registry settle"
        , "until a settlement is on the chain, ckeri registry advance can refute it, and you then lose the stake"
        ]
            <> ["that time belongs to the body of this bundle; a bundle written again has another" | SignerExternal{} <- [signer]]

receiptsWord :: ReceiptsFound -> Text
receiptsWord = \case
    ReceiptsSuffice -> "sufficient"
    ReceiptsMissing _ -> "missing"

-- | What a claim reports as it happens, as the fields of its receipt.
claimEventFields :: ClaimEvent -> [(Text, Text)]
claimEventFields = \case
    ClaimOpening{eventSpent = spent, eventClaimedSequence = next, eventStake = stake} ->
        [ ("checkpoint-spent", T.pack (renderTxIn spent))
        , ("claimed-sequence-number", T.pack (show next))
        , ("claim-stake", T.pack (show stake))
        ]
    ClaimSubmitting{} -> []
    ClaimSettledOnChain{eventTransaction = txId, eventSuccessor = successor, eventFee = fee, eventSettleFromMs = from} ->
        [ ("claim-transaction", renderTransactionId txId)
        , ("checkpoint-output", T.pack (renderTxIn successor))
        , ("claim-fee", T.pack (show fee))
        , ("settle-from", T.pack (renderInstantUtc from))
        , ("settle-from-ms", T.pack (show from))
        ]

claimStopClass :: ClaimFailure -> OutcomeClass
claimStopClass = \case
    ClaimTransaction failure -> transactionStopClass failure
    ClaimNotBuilt refusal -> refusalStopClass (sharedRefusal refusal)
    ClaimDeclined -> ClientRefusal

-- | The refusal of a claim that an advance makes too.
sharedRefusal :: ClaimRefusal -> Maybe AdvanceRefusal
sharedRefusal = \case
    ClaimDeploymentRefused refusal -> Just (DeploymentRefused refusal)
    ClaimWriterMissing ref missing -> Just (WriterEvidenceMissing ref missing)
    _ -> Nothing

-- | The text of a stopped claim.
renderClaimFailure :: ClaimFailure -> [String]
renderClaimFailure = \case
    ClaimDeclined -> renderRefused "claim" "" live "not-claimed: nothing was locked: you did not confirm" Nothing
    ClaimNotBuilt refusal -> renderRefused "claim" "" (leftAfter refusal) (renderClaimRefusal renderInstantUtc renderAddress refusal) (sharedRefusal refusal)
    ClaimTransaction failure -> renderTransactionStop "claim" "" live failure
  where
    -- a claimed or a suspended checkpoint is not a live one
    leftAfter = \case
        AlreadyClaimed{} -> left
        AlreadySuspended{} -> left
        _ -> live
    live = "the live checkpoint output is where it was"
    left = "the checkpoint output is where it was"
