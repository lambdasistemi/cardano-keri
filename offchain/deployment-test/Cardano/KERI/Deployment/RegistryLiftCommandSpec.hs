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
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderTxIn)
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid)
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Data.Maybe (isNothing)
import Data.Text qualified as T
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

-- | A lift accepted over a suspended checkpoint, with what it moved and what the receipt says.
liftedBy :: Claimed -> [Made] -> Integer -> IO ()
liftedBy claim log' settled = do
    prepared <- prepare Suspended claim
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

spec :: Spec
spec = describe "the registry lift command" $ do
    describe "a suspended checkpoint" $ do
        it "is lifted by the settled rotation, the next of the export" $
            liftedBy claimedFirst [first', second'] 1
        it "is lifted by the settled rotation behind another of the export" $
            liftedBy claimedSecond [first', second'] 2
        it "is not lifted by another confirmed rotation at the settled number" $ do
            prepared <- prepare Suspended claimedFirst
            refusedUnbuilt liftCommand prepared [sibling, afterSibling] (anotherRotation 1)
        it "is not lifted by a confirmed rotation of a lower number" $ do
            prepared <- prepare Suspended claimedSecond
            refusedUnbuilt liftCommand prepared [first'] (anotherRotation 2)
        it "is lifted with a bundle for a signer outside" $ do
            prepared <- prepare Suspended claimedFirst
            ran <- ranWith liftCommand plainly{runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "lift.bundle"} prepared [first']
            ranCode ran `shouldBe` ExitSuccess
            receiptField "premium-paid-to" (ranOut ran) `shouldBe` Just (renderAddress walletAddress)
    describe "a checkpoint that is not suspended" $ do
        it "claimed: says that advance refutes the claim, and never offers the lift its words" $ do
            prepared <- prepare UnderClaim claimedFirst
            refusedUnbuilt
                liftCommand
                prepared
                [first']
                ( "claim-open: a claim is open on checkpoint "
                    <> renderTxIn (fst (preparedSpent prepared))
                    <> " and has not settled; ckeri registry advance refutes it"
                )
        it "live: says its status in the words of the status command" $ do
            prepared <- prepare Unclaimed claimedFirst
            refusedUnbuilt liftCommand prepared [first'] ("not-suspended: there is nothing to lift: the status of " <> T.unpack aid <> " is checkpoint-live")
