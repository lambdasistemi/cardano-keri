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

import Cardano.KERI.Deployment.KoiosRuntime (KoiosFailure (..))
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
import Data.Text qualified as T
import Singular.CLI.Failure (CommandFailure (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.Provider.Koios.Client (ClientFailure (..), FailureReason (..))
import Singular.Provider.Koios.Wire (Call (..))
import Singular.Registry.LedgerProvider (AcquireFailure (..), ReadFailure (..))
import Test.Hspec

-- | The refusal of the provider as the client reports it: the 429 after five attempts.
limited :: Call -> ClientFailure
limited call = ClientFailure{failureCall = call, failureAttempts = 5, failureReason = RateLimited Nothing}

{- | What a refused read of the outputs at an address raises, as a step records it: KoiosCallFailed, raised by 'answered' (KoiosRuntime.hs:153) and shown by the step's catch
(RegistryDeploy.hs:475, RegistryRegister.hs:263, RegistryReturn.hs:145).
-}
refused :: String
refused = show (KoiosCallFailed (limited CallAddressUtxos))

{- | What the advance records when the acquisition for the writer-history query is refused: the CommandFailure that acquireUnavailable raises at the writer site
(RegistryBookingCommand.hs, advanceWriter), shown by the catch of 'reading' (RegistryAdvance.hs:276).
-}
advanceAcquisitionRefused :: String
advanceAcquisitionRefused = show (CommandFailure NodeUnavailable "the provider refused the read because of its request limit; nothing was submitted" [])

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
        -- register: the checkpoint address read before the premint: KoiosCallFailed of CallAddressUtxos (KoiosRuntime.hs:153 'answered' under outputsAt), caught by the read of
        -- the registration (RegistryRegister.hs:263) as a failure of its transaction
        it "register: a read refused before the premint left, with nothing submitted" $
            ended (registerRefusal 0 (RegisterTransaction (Chain.NodeFailed refused)) []) >>= plain
        it "register: control: the same refusal once a transaction had left keeps the class it has" $
            ended (registerRefusal 1 (RegisterTransaction (Chain.NodeFailed refused)) []) >>= ((`shouldBe` ClientRefusal) . fst)
        -- advance: the writer-history acquisition: the CommandFailure the writer site raises (acquireUnavailable, RegistryBookingCommand.hs), shown by the catch of
        -- the read of the advance (RegistryAdvance.hs:276)
        it "advance: the acquisition for the writer history refused before the advance left, with nothing submitted" $
            ended (advanceRefusal 0 (AdvanceTransaction (Chain.NodeFailed advanceAcquisitionRefused)) []) >>= plain
        -- advance: the wallet's outputs: KoiosCallFailed of CallAddressUtxos as above, caught by the same read (RegistryAdvance.hs:276)
        it "advance: a read of the wallet refused before the advance left, with nothing submitted" $
            ended (advanceRefusal 0 (AdvanceTransaction (Chain.NodeFailed refused)) []) >>= plain
        it "advance: control: the same refusal once a transaction had left keeps the class it has" $
            ended (advanceRefusal 1 (AdvanceTransaction (Chain.NodeFailed refused)) []) >>= ((`shouldBe` ClientRefusal) . fst)
        -- return: the read of the request's output: KoiosCallFailed of CallUtxoInfo (KoiosRuntime.hs:153 under outputsUnder), escaping the return's own steps and caught by its
        -- outer catch as ReturnNodeFailed (RegistryReturn.hs:145)
        it "return: the read of the request's output refused before any transaction was held" $
            ended (returnRefusal (ReturnStopped (ReturnNodeFailed (show (KoiosCallFailed (limited CallUtxoInfo)))) Nothing) []) >>= plain
        -- return: the wallet's outputs: KoiosCallFailed of CallAddressUtxos, caught by the read of the return as a failure of its transaction
        it "return: a read of the wallet refused before any transaction was held" $
            ended (returnRefusal (ReturnStopped (ReturnTransaction (Chain.NodeFailed refused)) Nothing) []) >>= plain
        -- fold: the deployment's reference outputs, the fold's own first read: KoiosCallFailed of CallUtxoInfo (KoiosRuntime.hs:153 under outputsUnder), caught by foldNamed
        -- (RegistryFoldNamed.hs:112) as NamedReadFailed
        it "fold: the read of the deployment's reference outputs refused before any transaction was built" $
            ended (foldRefusal (NamedReadFailed (show (KoiosCallFailed (limited CallUtxoInfo))))) >>= plain
        -- fold: defensive: the acquisition of the session for the fold cannot be refused by the provider at the pinned Singular (its acquire answers without a read of the chain's
        -- provider that a limit can refuse); the stop is kept for a provider that can, and is no evidence of the failure the rehearsal met
        it "fold: defensive: the session could not be acquired before any transaction was built" $
            ended (foldRefusal (NamedNotAcquired (show (AcquisitionReadFailure (BackendReadFailure (T.pack (show (limited CallAssetInfo)))))))) >>= plain
        it "fold: control: a refusal of the fold keeps the class it has" $
            ended (foldRefusal (NamedFoldRefused "the request is not booked" Nothing)) >>= ((`shouldBe` ClientRefusal) . fst)
