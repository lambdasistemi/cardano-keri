{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySettleCommandSpec
Description : the registry settle command: its receipt, its refusals and what stops it

The command is run whole through its entry point over the prepared registry of the advance examples, whose checkpoint
is under a claim of another than the wallet that sends the settlement. What the command submits is evaluated by the
ledger's script evaluation. This shows the command's entry point over a recorded session, not the packaged binary and
not a run on a chain.
-}
module Cardano.KERI.Deployment.RegistrySettleCommandSpec (spec, settleCommand, due, atTime, settleFromOf) where

import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumFromData)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderInstantUtc, renderTxIn, renderWait)
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..), runRegistrySettleWith)
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryClaimCommandSpec (beforeSending, claimTermsOf, claimsHeld, heldClaim, movedTo, prepareOtherTerms, replaced, timed, unreachable, walletHolding)
import Cardano.KERI.Deployment.RegistryClaimSpec (evaluatorTime)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, coinTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Cardano.Ledger.Coin (Coin (..))
import Control.Monad (forM_)
import Data.IORef (readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.State.Assemble (inlineDatumOf)
import System.Exit (ExitCode (..))
import Test.Hspec

-- | The command given what the run of an advance gives, less the export, which it does not read.
settleCommand :: Command
settleCommand resolver writer given =
    runRegistrySettleWith
        resolver
        writer
        RegistrySettleSettings
            { rsBlueprint = raBlueprint given
            , rsProvider = raProvider given
            , rsSigner = raSigner given
            , rsConfirmTimeout = raConfirmTimeout given
            , rsTrace = raTrace given
            , rsRegistry = raRegistry given
            , rsAid = raAid given
            }

-- | The tip of the chain at this time, POSIX milliseconds, of slots of one second.
atTime :: Integer -> Prepared -> IO ()
atTime millis prepared = writeIORef (worldTip (preparedWorld prepared)) (millis `div` 1_000 - 1_700_000_000 + 1_000)

-- | The time the claim the chain holds can be settled from.
settleFromOf :: Prepared -> IO Integer
settleFromOf prepared = do
    claim <- heldClaim prepared
    pure (scOpenedAt claim + claimWindowMilliseconds (claimTermsOf prepared))

-- | The chain at the first time its claim can be settled.
due :: Prepared -> IO ()
due prepared = settleFromOf prepared >>= (`atTime` prepared)

-- | A checkpoint under a claim that can be settled now.
unrefuted :: IO Prepared
unrefuted = do
    prepared <- prepare UnderClaim claimedFirst
    due prepared
    pure prepared

settled :: Prepared -> IO Ran
settled prepared = ranWith settleCommand (timed prepared) prepared []

-- | The lovelace of each output the chain holds at this address that carries no script.
heldBy :: Addr -> Prepared -> IO [Integer]
heldBy address prepared = do
    chain <- readIORef (worldChain (preparedWorld prepared))
    pure
        [ coin
        | out <- Map.elems (chainOutputs chain)
        , out ^. addrTxOutL == address
        , out ^. referenceScriptTxOutL == SNothing
        , let Coin coin = out ^. coinTxOutL
        ]

-- | The suspensions the chain holds, each by the rotation it records.
suspensionsHeld :: Prepared -> IO [RecordedRotation]
suspensionsHeld prepared = do
    chain <- readIORef (worldChain (preparedWorld prepared))
    pure [rotation | out <- Map.elems (chainOutputs chain), Just (CheckpointSuspendedDatum _ rotation) <- [inlineDatumOf out >>= recordedDatumFromData]]

-- | The text of a claim that has nothing to settle, by the status of its checkpoint.
nothingToSettle :: String -> String
nothingToSettle status = "no-open-claim: there is nothing to settle: the status of " <> T.unpack aid <> " is " <> status

spec :: Spec
spec = describe "the registry settle command" $ do
    describe "a claim nobody refuted" $ do
        it "suspends the checkpoint on the claimed rotation and pays the claimant the stake and the bond" $ do
            prepared <- unrefuted
            claim <- heldClaim prepared
            sent <- submissionsMade (preparedWorld prepared)
            ran <- settled prepared
            ranCode ran `shouldBe` ExitSuccess
            submissionsMade (preparedWorld prepared) `shouldReturn` (sent + 1)
            claimsHeld prepared `shouldReturn` []
            suspensionsHeld prepared `shouldReturn` [RecordedRotation (scSn claim) (scDigest claim)]
            heldBy claimant prepared `shouldReturn` [27_000_000]
        it "reports what it spent and made, the number settled, the claimant and what the claimant was paid" $ do
            prepared <- unrefuted
            ran <- settled prepared
            ranCode ran `shouldBe` ExitSuccess
            let field name = receiptField name (ranOut ran)
            field "checkpoint-spent" `shouldBe` Just (renderTxIn (fst (preparedSpent prepared)))
            map field ["settled-sequence-number", "claimant", "claimant-paid"]
                `shouldBe` map Just ["1", renderAddress claimant, "27000000"]
            map (isJust . field) ["settle-transaction", "settle-fee", "checkpoint-output"] `shouldBe` [True, True, True]
            map field ["sequence", "claim-stake", "settle-from"] `shouldBe` [Nothing, Nothing, Nothing]
            renderAddress claimant `shouldNotBe` renderAddress walletAddress
        it "takes from the wallet that sends it only the fee" $ do
            prepared <- unrefuted
            heldBefore <- sum <$> heldBy walletAddress prepared
            ran <- settled prepared
            heldAfter <- sum <$> heldBy walletAddress prepared
            receiptField "settle-fee" (ranOut ran) `shouldBe` Just (show (heldBefore - heldAfter))
        it "writes a bundle as advance does, which names the claimant" $ do
            prepared <- unrefuted
            let outside = (timed prepared){runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "settle.bundle"}
            ran <- ranWith settleCommand outside prepared []
            ranCode ran `shouldBe` ExitSuccess
            receiptField "claimant" (ranOut ran) `shouldBe` Just (renderAddress claimant)
        it "reads the window and the amounts from the registry's terms, not from the release's" $ do
            -- longer than the range the prepared claim is sent with
            prepared <- prepareOtherTerms 400_000 UnderClaim
            from <- settleFromOf prepared
            atTime (from - 1_000) prepared
            refusedUnbuiltBy (ranWith settleCommand (timed prepared)) prepared [] "window-open: the claim cannot be settled before "
            atTime from prepared
            ran <- settled prepared
            ranCode ran `shouldBe` ExitSuccess
            receiptField "claimant-paid" (ranOut ran) `shouldBe` Just "35000000"
    describe "a claim that cannot be settled" $ do
        it "says before the time how long is left and until when it can be refuted, and sends nothing" $ do
            prepared <- prepare UnderClaim claimedFirst
            from <- settleFromOf prepared
            atTime (from - 90_000) prepared
            let said =
                    "window-open: the claim cannot be settled before "
                        <> renderInstantUtc from
                        <> ", in "
                        <> renderWait 90_000
                        <> "; until a settlement is on the chain it can be refuted; run this again then"
            refusedUnbuiltBy (ranWith settleCommand (timed prepared)) prepared [] said
            ran <- settled prepared
            ranSaid ran `shouldContain` "the checkpoint output is where it was"
            ranSaid ran `shouldNotContain` "the live checkpoint"
        forM_ [("with no claim", Unclaimed, "checkpoint-live"), ("already suspended", Suspended, "checkpoint-suspended")] $ \(what, state, status) ->
            it ("says that a checkpoint " <> what <> " has nothing to settle") $ do
                prepared <- prepare state claimedFirst
                refusedUnbuiltBy (ranWith settleCommand (timed prepared)) prepared [] (nothingToSettle status)
    describe "a wallet, a provider or a chain that stops the settlement" $ do
        it "says of a wallet that cannot pay the fee that nothing was spent, and signs and sends nothing" $ do
            prepared <- unrefuted
            walletHolding 100_000 prepared
            sent <- submissionsMade (preparedWorld prepared)
            ran <- settled prepared
            ranCode ran `shouldBe` exitCodeOf ClientRefusal
            ranSaid ran `shouldContain` "NotEnoughFunds"
            ranSaid ran `shouldContain` "nothing was submitted; nothing was spent"
            signerAsked `isInfixOf` ranSaid ran `shouldBe` False
            submissionsMade (preparedWorld prepared) `shouldReturn` sent
        it "ends as advance does when the provider cannot be read: exit 12, in the same words" $ do
            prepared <- unrefuted
            ran <- ranWith settleCommand (unreachable prepared) prepared []
            advanced <- ranWith advanceCommand (unreachable prepared) prepared [first']
            ranCode ran `shouldBe` exitCodeOf NodeUnavailable
            let reason = receiptField "reason" . ranOut
            reason ran `shouldSatisfy` maybe False ("connection refused" `isInfixOf`)
            reason ran `shouldBe` fmap (replaced "advance" "settle") (reason advanced)
        it "names no loss when a refutation spends the checkpoint first" $ do
            prepared <- unrefuted
            lostTo (NoRecordDatum (preparedNamed prepared)) prepared
        it "names no loss when another settlement spends the checkpoint first" $ do
            prepared <- unrefuted
            claim <- heldClaim prepared
            lostTo (CheckpointSuspendedDatum (preparedLive prepared) (RecordedRotation (scSn claim) (scDigest claim))) prepared
        it "says an evaluation's refusal in the provider's words, and sends nothing" $ do
            prepared <- unrefuted
            sent <- submissionsMade (preparedWorld prepared)
            let refusing = (timed prepared){runOver = evaluationRefusing prepared . evaluatorTime (preparedWorld prepared)}
            ran <- ranWith settleCommand refusing prepared []
            (ranCode ran, "the local evaluation refused the settle" `isInfixOf` ranSaid ran) `shouldBe` (exitCodeOf ClientRefusal, True)
            filter (`elem` ("\xE000\xE001" :: String)) (ranSaid ran) `shouldBe` ""
            submissionsMade (preparedWorld prepared) `shouldReturn` sent

-- | The settlement, its checkpoint spent by somebody else between the read and the send, which leaves this datum.
lostTo :: RecordedDatum -> Prepared -> Expectation
lostTo datum prepared = do
    sent <- submissionsMade (preparedWorld prepared)
    ran <- ranWith settleCommand (beforeSending (movedTo datum prepared) prepared) prepared []
    ranCode ran `shouldNotBe` ExitSuccess
    ranSaid ran `shouldNotContain` "is spent"
    ranSaid ran `shouldNotContain` "were spent"
    ranSaid ran `shouldContain` "nothing was submitted; nothing was spent"
    submissionsMade (preparedWorld prepared) `shouldReturn` sent
