{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLiftCommandSpec
Description : the registry lift command over a suspended, a claimed and a live checkpoint

The command is run whole through its entry point over the same prepared registry as the advance examples: the
checkpoint is claimed and settled by the builders' own transactions, and what the command submits is evaluated by the
ledger's script evaluation. This shows the command's entry point over a recorded session, not the packaged binary and
not a run on a chain.
-}
module Cardano.KERI.Deployment.RegistryLiftCommandSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..))
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRefusal (..))
import Cardano.KERI.Deployment.Registry.Chain (Refusal (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Lift (renderLiftFailure)
import Cardano.KERI.Deployment.Registry.Lift (LiftFailure (..), LiftRefusal (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), submissionsMade)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (namesNothingOfTheProgram, receiptField)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Api.Tx.Out (coinTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Control.Monad (forM_)
import Data.IORef (modifyIORef')
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (isNothing)
import Data.Text qualified as T
import Lens.Micro ((.~))
import Singular.CLI.FlagGroup (Signer (..))
import System.Exit (ExitCode (..))
import Test.Hspec

-- | What an accepted lift of a suspended checkpoint to the settled rotation moves.
lifted :: Prepared -> Moved
lifted prepared =
    let (terms, _) = termsOf prepared
        premium = termsPremium terms
     in Moved
            { movedPayee = (walletAddress, premium)
            , movedDonation = 0
            , movedByPayer = termsFreezeBond terms
            , movedSuccessor = (Just (NoRecordDatum (preparedNamed prepared)), preparedLiveCoin prepared - premium)
            }

{- | A lift accepted over a suspended checkpoint of a registry of those contracts, with what it moved and what the
receipt says.
-}
liftedBy :: String -> Claimed -> [Made] -> Integer -> IO ()
liftedBy contracts claim log' settled = do
    prepared <- prepareFrom contracts claimant Suspended claim
    let (terms, pool) = termsOf prepared
    pool `shouldSatisfy` (>= termsPremium terms)
    (ran, moved) <- movedBy liftCommand prepared log'
    moved `shouldBe` lifted prepared
    let field name = receiptField name (ranOut ran)
    field "checkpoint-spent" `shouldBe` Just (renderTxIn (fst (preparedSpent prepared)))
    field "sequence" `shouldBe` Just ("0 -> " <> show settled)
    field "freeze-bond-restored" `shouldBe` Just (show (termsFreezeBond terms))
    field "premium-paid" `shouldBe` Just (show (termsPremium terms))
    field "premium-paid-to" `shouldBe` Just (renderAddress walletAddress)
    map (isNothing . field) ["checkpoint-output", "lift-transaction", "lift-fee"] `shouldBe` [False, False, False]
    field "claim-refuted" `shouldBe` Nothing
    ranSaid ran `shouldNotContain` "claim"

-- | The refusal of a lift that does not hold the settled rotation.
anotherRotation :: Integer -> String
anotherRotation settled =
    "rotation-is-another: the export does not hold the settled rotation, to sequence number "
        <> show settled
        <> "; no other rotation lifts the suspension"

-- | A lift refused over a suspended checkpoint of a registry of those contracts, with nothing built, signed or sent.
notLiftedBy :: String -> Claimed -> [Made] -> Integer -> IO ()
notLiftedBy contracts claim log' settled = do
    prepared <- prepareFrom contracts claimant Suspended claim
    refusedUnbuilt liftCommand prepared log' (anotherRotation settled)

spec :: Spec
spec = describe "the registry lift command" $ do
    forM_ [("over the contracts of these sources", currentContracts), ("over the contracts of release 0.15.0", releasedContracts)] $ \(generation, contracts) ->
        describe ("the rotation that lifts a suspended checkpoint, " <> generation) $ do
            it "is lifted by the settled rotation, the next of the export" $
                liftedBy contracts claimedFirst [first', second'] 1
            it "is not lifted by another confirmed rotation at the settled number" $
                notLiftedBy contracts claimedFirst [sibling, afterSibling] 1
            it "is not lifted by a confirmed rotation of a lower number" $
                notLiftedBy contracts claimedSecond [first'] 2
            it "is not lifted by a confirmed rotation of a higher number" $
                notLiftedBy contracts claimedFirst [firstInteraction, pastTheClaim] 1
    describe "a suspended checkpoint" $ do
        it "is lifted by the settled rotation behind another of the export" $
            liftedBy currentContracts claimedSecond [first', second'] 2
        it "is lifted when its pool is below the premium: the receipt says nothing was paid and names nobody" $ do
            prepared <- prepare Suspended claimedFirst
            let world = preparedWorld prepared
                (terms, _) = termsOf prepared
                floorOnly = registryMinimumAda (deploymentTerms (preparedDeployment prepared)) + termsDeposit terms
                (spent, _) = preparedSpent prepared
            modifyIORef' (worldChain world) $ \chain ->
                chain{chainOutputs = Map.adjust (coinTxOutL .~ Coin floorOnly) spent (chainOutputs chain)}
            sent <- submissionsMade world
            ran <- ranWith liftCommand plainly prepared [first']
            ranCode ran `shouldBe` ExitSuccess
            submissionsMade world `shouldReturn` (sent + 1)
            map (\name -> receiptField name (ranOut ran)) ["freeze-bond-restored", "premium-paid", "premium-paid-to"]
                `shouldBe` [Just (show (termsFreezeBond terms)), Just "0", Nothing]
        it "is lifted with a bundle for a signer outside" $ do
            prepared <- prepare Suspended claimedFirst
            ran <- ranWith liftCommand plainly{runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "lift.bundle"} prepared [first']
            ranCode ran `shouldBe` ExitSuccess
            receiptField "premium-paid-to" (ranOut ran) `shouldBe` Just (renderAddress walletAddress)
        it "says an evaluation's refusal in the provider's words, with no mark, and sends nothing" $
            prepare Suspended claimedFirst >>= refusedByTheEvaluation liftCommand "lift"
        it "names no loss and does not say where it is when another lift spends the checkpoint first" $ do
            prepared <- prepare Suspended claimedFirst
            lostTheRace liftCommand (NoRecordDatum (preparedNamed prepared)) prepared
        it "words a deployment's refusal and a stopped transaction as the advance does" $ do
            prepared <- prepare Suspended claimedFirst
            let spent = fst (preparedSpent prepared)
                deployment = renderLiftFailure (LiftNotBuilt (LiftRefused (DeploymentRefused (ReferenceOutputsMissing [spent]))))
                stopped = renderLiftFailure (LiftTransaction (EvaluationFailed "the node refused by the ledger"))
            unlines deployment `shouldSatisfy` isInfixOf ("deployment-refused: reference-outputs-missing: " <> renderTxIn spent)
            unlines stopped `shouldSatisfy` isInfixOf "the local evaluation refused the lift: the node refused by the ledger\n"
            filter (`elem` ("\xE000\xE001" :: String)) (unlines stopped) `shouldBe` ""
            namesNothingOfTheProgram (deployment <> stopped)
    describe "a checkpoint that is not suspended" $ do
        it "claimed: says that advance refutes the claim, and never offers the lift its words" $ do
            prepared <- prepare UnderClaim claimedFirst
            refusedUnbuilt
                liftCommand
                prepared
                [first']
                ( "claim-open: a claim is open on checkpoint "
                    <> renderTxIn (fst (preparedSpent prepared))
                    <> " and has not settled; ckeri registry advance can refute it"
                )
        it "live: says its status in the words of the status command" $ do
            prepared <- prepare Unclaimed claimedFirst
            refusedUnbuilt liftCommand prepared [first'] ("not-suspended: there is nothing to lift: the status of " <> T.unpack aid <> " is checkpoint-live")
