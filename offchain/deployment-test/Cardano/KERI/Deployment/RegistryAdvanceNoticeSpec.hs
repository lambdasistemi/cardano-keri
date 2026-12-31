{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceNoticeSpec
Description : what @ckeri registry advance@ says over an open claim

The notices are read off the error output of the command run whole, in the order they are printed: a line the signer's
hook prints shows that the three lines come before anything is signed, and the advice after.
-}
module Cardano.KERI.Deployment.RegistryAdvanceNoticeSpec (spec) where

import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (base, interacts, rotates)
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Address (Addr)
import Data.List (isPrefixOf)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import System.Exit (ExitCode (..))
import Test.Hspec

-- | The three lines said before the signer is asked, of the release's claim stake and treasury amount.
notices :: Addr -> [String]
notices named =
    [ "ckeri: a claim is open on this checkpoint, for a rotation to sequence number 1"
    , "ckeri: settled, it would pay " <> renderAddress named <> ", the address written in the claim; that does not show who made it"
    , "ckeri: this advance refutes it: 8.8 ADA of its stake are paid to you, 13.2 ADA go to the treasury"
    ]

advice :: String
advice = "ckeri: if the rotation that claim names is not one of yours, somebody holds a key of yours: rotate again in KERI soon, and advance again"

{- | The lines the command and the signer's hook printed, without the receipt and the other lines around them. A
transaction is handed to the signer more than once while it is balanced; a run of those is one line.
-}
saidOf :: Ran -> [String]
saidOf ran = map NonEmpty.head (NonEmpty.group [line | line <- lines (ranSaid ran), any (`isPrefixOf` line) ["ckeri: a claim", "ckeri: settled", "ckeri: this advance", "ckeri: if ", signerAsked]])

-- | An advance over a claim of the address given, signed as given: what it says, and its receipt.
refutes :: Addr -> Claimed -> Run -> [String] -> IO ()
refutes named claim run order = do
    prepared <- prepareFor named UnderClaim claim
    let terms = termsClaim (registryCheckpointTerms (deploymentTerms (preparedDeployment prepared)))
    (claimStake terms, claimRefutedTreasuryAmount terms) `shouldBe` (22_000_000, 13_200_000)
    ran <- ranWith advanceCommand run prepared [first', second']
    ranCode ran `shouldBe` ExitSuccess
    saidOf ran `shouldBe` order
    map (\name -> receiptField name (ranOut ran)) ["claim-refuted", "treasury-donation", "refuter-paid"]
        `shouldBe` map Just ["true", "13200000", "8800000"]

spec :: Spec
spec = describe "what the registry advance command says over an open claim" $ do
    it "names the claim, the address written in it and the amounts before the signer is asked, and advises after" $
        refutes claimant claimedFirst plainly (notices claimant <> [signerAsked, advice])
    it "says the same, and advises, when the claim names the wallet that pays" $
        refutes walletAddress claimedFirst plainly (notices walletAddress <> [signerAsked, advice])
    it "says both for a bundle, which nothing has sent yet" $ do
        let outside = plainly{runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "advance.bundle"}
        refutes claimant claimedFirst outside (notices claimant <> [signerAsked, advice])
    it "refuses by name a rotation past the one claimed, after an interaction, and builds nothing" $ do
        prepared <- prepare UnderClaim claimedFirst
        -- the log holds an interaction at the number the claim names, and the rotation after it
        let between = interacts base 1 [0x10 .. 0x14]
            past = rotates between 2 [0x20, 0x21] [0x20, 0x21] [0x20 .. 0x24]
        refusedUnbuilt
            advanceCommand
            prepared
            [between, past]
            "rotation-past-the-claim: a claim is open for the rotation to sequence number 1, and this registry accepts no rotation past it; yours is to 2"
    it "says nothing of a claim over a live checkpoint, and its receipt holds nothing of one" $ do
        prepared <- prepare Unclaimed claimedFirst
        ran <- ranWith advanceCommand plainly prepared [first', second']
        ranCode ran `shouldBe` ExitSuccess
        saidOf ran `shouldBe` [signerAsked]
        map (\name -> receiptField name (ranOut ran)) ["claim-refuted", "treasury-donation", "refuter-paid"]
            `shouldBe` [Nothing, Nothing, Nothing]
