{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Advance
Description : @ckeri registry advance@ advances a checkpoint

The bodies and the rendering of @ckeri registry advance@. Over a checkpoint with an open claim the advance refutes the
claim: before anything is signed the command says so, and what a controller has to do if a key of theirs signed it.
-}
module Cardano.KERI.Deployment.Registry.Command.Advance (
    RegistryAdvanceSettings (..),
    runRegistryAdvance,
    runRegistryAdvanceWith,
    renderAdvanceFailure,
    advanceEventFields,
) where

import Cardano.KERI.Deployment.Registry.Advance (
    AdvanceEvent (..),
    AdvanceFailure (..),
    AdvanceRefusal (..),
    Advanced (..),
    Refuted (..),
    WriterMissing (..),
    advanceRegistration,
    renderAdvanceRefusal,
    renderMoveRefusal,
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    productionResolver,
    productionWriter,
    renderAddress,
 )
import Cardano.KERI.Deployment.Registry.Command.Rotation (
    RegistryAdvanceSettings (..),
    knownNothingSpent,
    refusalStopClass,
    renderRefused,
    renderTransactionStop,
    rotationEventFields,
    runByRotation,
    transactionStopClass,
 )
import Cardano.KERI.Deployment.Registry.Write (finishCommand, refusedWithPlanned, say, textFields)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (dropWhileEnd)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.Receipt (OutcomeClass)
import System.IO (stderr)

{- | Advance a registered key through Singular's write path; the writer of the producing transaction is read from the provider's public history
through the session of the same instance. The one output is Singular's receipt.
-}
runRegistryAdvance :: RegistryAdvanceSettings -> IO ()
runRegistryAdvance = runRegistryAdvanceWith productionResolver productionWriter

-- | The advance command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryAdvanceWith :: RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()
runRegistryAdvanceWith resolver writer settings = finishCommand (raTrace settings) "registry advance" $ \tracer -> do
    reported <- newIORef []
    refutes <- newIORef Nothing
    let report event = do
            modifyIORef' reported (<> advanceEventFields event)
            case event of
                AdvanceSpending{eventRefutes = Just claim} -> do
                    writeIORef refutes (Just claim)
                    mapM_ (say stderr) (claimNotices claim)
                _ -> pure ()
        move runtime request = do
            outcome <- advanceRegistration runtime report request
            fields <- textFields <$> readIORef reported
            claimed <- readIORef refutes
            case outcome of
                Right advanced -> pure (fields <> textFields (foldMap (refutedFields (advancedReleased advanced)) claimed))
                Left failure -> refusedWithPlanned (advanceStopClass failure) [] (unlines (renderAdvanceFailure failure)) fields
    runByRotation resolver writer "advance" settings tracer move

{- | The claim an advance is about to refute, said before anything is signed. Anyone may claim the owner's own rotation
before it is advanced, so a claim alone says nothing of a key; a claim of a rotation that is not the owner's does.
Anybody may relay a public export, so the wallet that pays need not control the identifier.
-}
claimNotices :: Refuted -> [String]
claimNotices Refuted{..} =
    [ "ckeri: a claim is open on this checkpoint, for a rotation to sequence number " <> show refutedSequence
    , "ckeri: settled, it would pay " <> renderAddress refutedPayee <> ", the address written in the claim; that does not show who made it"
    , "ckeri: this advance refutes it: " <> ada refutedShare <> " of its stake are paid to you, " <> ada refutedDonation <> " go to the treasury"
    , "ckeri: if you control this identifier and the rotation that claim names is not one of yours, somebody else signed it with a key of yours: after this advance, rotate again in KERI soon, and advance again"
    ]

-- | An amount of lovelace in ADA, with as many decimals as it has.
ada :: Integer -> String
ada lovelace = show whole <> (if part == 0 then "" else '.' : decimals) <> " ADA"
  where
    (whole, part) = lovelace `divMod` 1_000_000
    decimals = dropWhileEnd (== '0') (drop 1 (show (1_000_000 + part)))

{- | What the receipt of an advance over a claim adds, given what the checkpoint released: everything paid. The part of
the stake and the premium go to the wallet that sends, and the premium is 0 when the pool cannot pay it.
-}
refutedFields :: Integer -> Refuted -> [(Text, Text)]
refutedFields released Refuted{..} =
    [ ("claim-refuted", "true")
    , ("claim-stake-paid", T.pack (show refutedShare))
    , ("premium-paid", T.pack (show (released - refutedStake)))
    , ("treasury-donation", T.pack (show refutedDonation))
    ]

-- | What an advance reports as it happens, as the fields of its receipt.
advanceEventFields :: AdvanceEvent -> [(Text, Text)]
advanceEventFields = rotationEventFields "advance"

-- | The class a stopped advance ends in.
advanceStopClass :: AdvanceFailure -> OutcomeClass
advanceStopClass = \case
    AdvanceTransaction failure -> transactionStopClass failure
    AdvanceRefused refusal -> refusalStopClass (Just refusal)
    AdvanceOverClaim stopped -> either (refusalStopClass . Just) transactionStopClass stopped

renderAdvanceFailure :: AdvanceFailure -> [String]
renderAdvanceFailure = \case
    AdvanceRefused refusal -> renderRefused "advance" "" (leftAfter refusal) (renderAdvanceRefusal refusal) (Just refusal)
    AdvanceTransaction failure -> renderTransactionStop "advance" "" live failure
    AdvanceOverClaim (Left refusal) ->
        renderRefused "advance" (unnamed refusal) left (renderMoveRefusal claimedCheckpoint "an advance" refusal) (Just refusal)
    AdvanceOverClaim (Right failure) ->
        let said = renderTransactionStop "advance" overClaim left failure
         in -- where nothing reached the node the output is where it was, whatever stopped the transaction
            said <> [left | knownNothingSpent failure, left `notElem` said]
  where
    -- a suspended or a claimed checkpoint is not a live one
    leftAfter = \case
        CheckpointSuspended{} -> left
        _ -> live
    live = "the live checkpoint output is where it was"
    left = "the checkpoint output is where it was"
    claimedCheckpoint = "claimed checkpoint"
    overClaim = " of the " <> claimedCheckpoint
    -- the reasons that name no checkpoint: the line says it after the verb
    unnamed = \case
        RefutationRefused{} -> overClaim
        WriterEvidenceMissing _ WriterProviderDown{} -> overClaim
        _ -> ""
