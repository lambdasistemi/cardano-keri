{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceNoticeSpec
Description : what @ckeri registry advance@ says over an open claim

The notices are read off the error output of the command run whole, in the order they are printed: a line the signer's
hook prints shows that the four lines come before anything is signed, and nothing of them is said afterwards.
-}
module Cardano.KERI.Deployment.RegistryAdvanceNoticeSpec (spec) where

import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.RegistryVaultSpec (keyA, rightPassphrase, sealed, vaultFileIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Address (Addr)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Text qualified as T
import Singular.CLI.FlagGroup (DevelopmentPassphrase (..), Signer (..))
import System.Exit (ExitCode (..))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The four lines said before the signer is asked, of the release's claim stake and treasury amount.
notices :: Addr -> [String]
notices named =
    [ "ckeri: a claim is open on this checkpoint, for a rotation to sequence number 1"
    , "ckeri: settled, it would pay " <> renderAddress named <> ", the address written in the claim; that does not show who made it"
    , "ckeri: this advance refutes it: 8.8 ADA of its stake are paid to you, 13.2 ADA go to the treasury"
    , "ckeri: if you control this identifier and the rotation that claim names is not one of yours, somebody else signed it with a key of yours: after this advance, rotate again in KERI soon, and advance again"
    ]

{- | The lines the command and the signer's hook printed, without the receipt and the other lines around them. A
transaction is handed to the signer more than once while it is balanced; a run of those is one line.
-}
saidOf :: Ran -> [String]
saidOf ran = map NonEmpty.head (NonEmpty.group [line | line <- lines (ranSaid ran), any (`isPrefixOf` line) ["ckeri: a claim", "ckeri: settled", "ckeri: this advance", "ckeri: if ", signerAsked]])

-- | The fields a receipt may hold of a claim.
claimFields :: Ran -> [Maybe String]
claimFields ran =
    map (\name -> receiptField name (ranOut ran)) ["claim-refuted", "claim-stake-paid", "premium-paid", "treasury-donation", "refuter-paid"]

-- | An advance over a claim of the address given, signed as given: what it says.
refutes :: Addr -> Claimed -> Run -> IO ()
refutes named claim run = do
    prepared <- prepareFor named UnderClaim claim
    let terms = termsClaim (registryCheckpointTerms (deploymentTerms (preparedDeployment prepared)))
    (claimStake terms, claimRefutedTreasuryAmount terms) `shouldBe` (22_000_000, 13_200_000)
    ran <- ranWith advanceCommand run prepared [first', second']
    ranCode ran `shouldBe` ExitSuccess
    saidOf ran `shouldBe` (notices named <> [signerAsked])

{- | What the receipt of a refutation says is paid, and the coin of the payee's output in the transaction submitted:
the part of the stake and the premium, as the receipt names them.
-}
paysWhatItSays :: Prepared -> Integer -> IO ()
paysWhatItSays prepared premium = do
    (ran, moved) <- movedBy advanceCommand prepared [first', second']
    claimFields ran
        `shouldBe` [Just "true", Just "8800000", Just (show premium), Just "13200000", Nothing]
    movedPayee moved `shouldBe` (walletAddress, 8_800_000 + premium)
    movedDonation moved `shouldBe` 13_200_000

{- | An advance over a claim that did not settle: nothing of the claim is said after it. Given back are the run and the
number of transactions handed to the node, by which each example names the stop it injected.
-}
stopped :: (Prepared -> RegistryRuntime -> RegistryRuntime) -> IO (Ran, Int)
stopped over = do
    prepared <- prepare UnderClaim claimedFirst
    handed <- newIORef 0
    ran <- ranWith advanceCommand plainly{runOver = counting handed . over prepared} prepared [first']
    filter (/= signerAsked) (saidOf ran) `shouldBe` notices claimant
    -- the four lines are the last that speak of the claim or of a key
    filter ("rotate again" `isInfixOf`) (lines (ranSaid ran)) `shouldBe` drop 3 (notices claimant)
    (,) ran <$> readIORef handed

-- | The same runtime, counting the transactions it is handed to submit.
counting :: IORef Int -> RegistryRuntime -> RegistryRuntime
counting handed runtime =
    runtime{rtTransactions = transactions{trSubmit = \tx -> modifyIORef' handed (+ 1) >> trSubmit transactions tx}}
  where
    transactions = rtTransactions runtime

spec :: Spec
spec = describe "what the registry advance command says over an open claim" $ do
    it "names the claim, the address written in it, the amounts and what a controller has to do before the signer is asked, for a key" $
        refutes claimant claimedFirst plainly
    it "says the same when the claim names the wallet that pays" $
        refutes walletAddress claimedFirst plainly
    it "says the same before a vault's key is asked to sign" $
        withSystemTempDirectory "advance-vault" $ \directory -> do
            vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
            refutes claimant claimedFirst plainly{runSigner = SignerVault vault Nothing Nothing (Just (DevelopmentPassphrase rightPassphrase))}
    it "says the same before it writes a bundle for an outside signer" $
        refutes claimant claimedFirst plainly{runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "advance.bundle"}
    it "says nothing more after the evaluation refuses the advance, of which nothing is handed to the node" $ do
        (ran, handed) <- stopped evaluationRefusing
        (ranCode ran, handed) `shouldBe` (ExitFailure 10, 0)
        ranSaid ran `shouldContain` "refused by the local evaluation of the transaction"
    it "says nothing more after the node takes the advance and its confirmation is lost" $ do
        (ran, handed) <- stopped (const confirmationLost)
        (ranCode ran, handed) `shouldBe` (ExitFailure 15, 1)
        ranSaid ran `shouldContain` "waiting for its confirmation failed"
    it "says in its receipt the part of the stake and the premium it is paid, which are the coin of the payee's output" $ do
        prepared <- prepare UnderClaim claimedFirst
        paysWhatItSays prepared 2_000_000
    it "says a premium of 0 when the pool cannot pay it, and the payee gets the part of the stake alone" $ do
        prepared <- prepare UnderClaim claimedFirst >>= drained
        paysWhatItSays prepared 0
    it "says the same of a rotation numbered past the one claimed, which refutes the claim" $ do
        prepared <- prepare UnderClaim claimedFirst
        ran <- ranWith advanceCommand plainly prepared [firstInteraction, pastTheClaim]
        ranCode ran `shouldBe` ExitSuccess
        saidOf ran `shouldBe` (notices claimant <> [signerAsked])
        claimFields ran `shouldBe` [Just "true", Just "8800000", Just "2000000", Just "13200000", Nothing]
    it "refuses by name a rotation past the one claimed over a registry of release 0.15.0, and builds nothing" $ do
        prepared <- prepareFrom releasedContracts claimant UnderClaim claimedFirst
        refusedUnbuilt
            advanceCommand
            prepared
            [firstInteraction, pastTheClaim]
            "rotation-past-the-claim: a claim is open for the rotation to sequence number 1, and this registry accepts no rotation past it; yours is to 2"
    it "says nothing of a claim over a live checkpoint, and its receipt holds nothing of one" $ do
        prepared <- prepare Unclaimed claimedFirst
        ran <- ranWith advanceCommand plainly prepared [first', second']
        ranCode ran `shouldBe` ExitSuccess
        saidOf ran `shouldBe` [signerAsked]
        claimFields ran `shouldBe` [Nothing, Nothing, Nothing, Nothing, Nothing]
