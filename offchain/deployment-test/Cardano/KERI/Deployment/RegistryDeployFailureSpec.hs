{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDeployFailureSpec
Description : how a deployment that failed ends the command: a provider that refused a read before any step ends it as node-unavailable

A deployment whose first reads (the protocol parameters, the wallet's outputs for the seed) are refused by the provider has attempted nothing: the command ends as
the class node-unavailable, exit 12, in plain words, with the statement that nothing was submitted. A failure that stopped at a step, or whose cause is not a provider's
refusal, keeps the class it has.
-}
module Cardano.KERI.Deployment.RegistryDeployFailureSpec (spec) where

import Cardano.KERI.Deployment.RegistryAdvance (AdvanceFailure (..))
import Cardano.KERI.Deployment.RegistryBookingCommand (advanceRefusal, foldRefusal, registerRefusal, returnRefusal)
import Cardano.KERI.Deployment.RegistryChain qualified as Chain (SubmitError (..))
import Cardano.KERI.Deployment.RegistryCommand (deployRefusal)
import Cardano.KERI.Deployment.RegistryDeploy (DeployError (..), DeployFailure (..), Step (..))
import Cardano.KERI.Deployment.RegistryFoldNamed (NamedFoldStop (..))
import Cardano.KERI.Deployment.RegistryRegister (RegisterFailure (..))
import Cardano.KERI.Deployment.RegistryReturn (ReturnCause (..), ReturnStopped (..))
import Control.Exception (try)
import Control.Monad (forM_)
import Data.List (isInfixOf)
import Singular.CLI.Failure (CommandFailure (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Test.Hspec

-- | The exception a refused Koios read raises, as the deployment records it.
refused :: String
refused = "KoiosCallFailed (ClientFailure {failureCall = CallAddressUtxos, failureAttempts = 5, failureReason = RateLimited Nothing})"

failureOf :: Maybe Step -> DeployError -> DeployFailure
failureOf stoppedAt cause =
    DeployFailure{failureLanded = [], failureStoppedAt = stoppedAt, failureNotLanded = [], failureCause = cause}

endedAs :: Int -> DeployFailure -> IO (OutcomeClass, String)
endedAs submissions failure =
    try @CommandFailure (deployRefusal submissions failure) >>= \case
        Left (CommandFailure outcome why _) -> pure (outcome, why)
        Right () -> fail "the command did not end"

spec :: Spec
spec = describe "#231 a deployment that failed ends the command as the class of its cause" $ do
    forM_ [("before any step", Nothing), ("at the step that reads the funds of the first publication", Just PublishTemplate)] $ \(where', stoppedAt) ->
        it ("a provider that refused a read " <> where' <> ", with no transaction submitted, ends it as node-unavailable, in plain words, with nothing submitted") $ do
            (outcome, why) <- endedAs 0 (failureOf stoppedAt (NodeFailed refused))
            outcome `shouldBe` NodeUnavailable
            why `shouldSatisfy` ("request limit" `isInfixOf`)
            why `shouldSatisfy` ("nothing was submitted" `isInfixOf`)
    it "control: the same refusal once a transaction was submitted keeps the class it has, at a step or not" $ do
        forM_ [Nothing, Just CreateRegistry] $ \stoppedAt -> do
            (outcome, _) <- endedAs 1 (failureOf stoppedAt (NodeFailed refused))
            outcome `shouldBe` ClientRefusal
    it "control: a cause that is not a provider's refusal keeps the class it has, with nothing submitted" $ do
        (outcome, _) <- endedAs 0 (failureOf Nothing NoSeedOutput)
        outcome `shouldBe` ClientRefusal
    describe "a command that stopped on a read the provider refused ends as node-unavailable, before its first submission" $ do
        let ended :: IO () -> IO (OutcomeClass, String)
            ended action =
                try @CommandFailure action >>= \case
                    Left (CommandFailure outcome why _) -> pure (outcome, why)
                    Right () -> fail "the command did not end"
            plain (outcome, why) = do
                outcome `shouldBe` NodeUnavailable
                why `shouldSatisfy` ("request limit" `isInfixOf`)
                why `shouldSatisfy` ("nothing was submitted" `isInfixOf`)
        it "register: a read refused before the premint left, with nothing submitted" $
            ended (registerRefusal 0 (RegisterTransaction (Chain.NodeFailed refused)) []) >>= plain
        it "register: control: the same refusal once a transaction had left keeps the class it has" $
            ended (registerRefusal 1 (RegisterTransaction (Chain.NodeFailed refused)) []) >>= ((`shouldBe` ClientRefusal) . fst)
        it "advance: a read refused before the advance left, with nothing submitted" $
            ended (advanceRefusal 0 (AdvanceTransaction (Chain.NodeFailed refused)) []) >>= plain
        it "advance: control: the same refusal once a transaction had left keeps the class it has" $
            ended (advanceRefusal 1 (AdvanceTransaction (Chain.NodeFailed refused)) []) >>= ((`shouldBe` ClientRefusal) . fst)
        it "return: a read refused before any transaction was held" $
            ended (returnRefusal (ReturnStopped (ReturnNodeFailed refused) Nothing) []) >>= plain
        forM_ [("the node could not be read", NamedReadFailed refused), ("the session could not be acquired", NamedNotAcquired refused)] $ \(what, stop) ->
            it ("fold: " <> what <> " before any transaction was built") $
                ended (foldRefusal stop) >>= plain
        it "fold: control: a refusal of the fold keeps the class it has" $
            ended (foldRefusal (NamedFoldRefused "the request is not booked" Nothing)) >>= ((`shouldBe` ClientRefusal) . fst)
