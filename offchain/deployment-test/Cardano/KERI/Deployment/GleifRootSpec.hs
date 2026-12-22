{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.GleifRootSpec
Description : The GLEIF Root, replayed through its four partial rotations and advanced by each (#917)

The committed witness answer of the GLEIF Root ('KERI.EventLog.GleifRootAnswer') is read by the joint replay, as
@ckeri registry register --kli-export@ reads it with a fault bound, and given to the advance planner rotation by
rotation, as @ckeri registry advance --rotation-export@ gives it. Each advance the planner builds is handed to the
ledger's script evaluator against the registry's checkpoint scripts, without a devnet.

The mutated copies change one code or one index of an event the answer holds: a rotation whose signature names a
prior-next index its key does not open is refused, naming the event and the index, and a rotation whose signature is
current-only does not count toward the prior next threshold.
-}
module Cardano.KERI.Deployment.GleifRootSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..))
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    StreamEvent (..),
    parseInceptionExport,
    replayJointExport,
    streamEvents,
 )
import Cardano.KERI.Deployment.LedgerEvaluation (accepts)
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Command.Common (readExport)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (judgedMove, liveOfStream, outputWith, spentRef, successorOf)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newJointWorld)
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Control.Monad (foldM_, void)
import Data.List (isInfixOf)
import Data.Text qualified as T
import KERI.EventLog.GleifRootAnswer (answer, answerPath, replaceFirst)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

refusalOf :: Either String a -> Maybe String
refusalOf = either Just (const Nothing)

spec :: Spec
spec = describe "#917 the GLEIF Root's witness answer" $ do
    describe "the joint replay, with fault bound 0" $ do
        it "replays through s 4: five establishment events and the key state of the last" $ do
            bytes <- answer
            (opening, writer, tip) <- either fail pure (replayJointExport 0 bytes)
            T.unpack (inceptionAid opening) `shouldBe` "EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2"
            length writer `shouldBe` 5
            cdNativeSn tip `shouldBe` 4
        it "reads the inception register books: the first event, as the inception reader reads it" $ do
            bytes <- answer
            (opening, _, _) <- either fail pure (replayJointExport 0 bytes)
            parsed <- either fail pure (parseInceptionExport bytes)
            opening `shouldBe` parsed
            length (cdCurKeys (inceptionDatum opening)) `shouldBe` 7
        it "is what the register command reads from the file under a fault bound" $ do
            world <- newJointWorld 0 1_000
            bytes <- answer
            (opening, _, _) <- either fail pure (replayJointExport 0 bytes)
            path <- answerPath
            read' <- readExport (deployedIdentity (worldDeployed world)) path
            read' `shouldBe` opening
        it "refuses a copy whose 2A prior-next index names a digest its key does not open, naming the event and the index" $ do
            bytes <- answer
            mutated <- replaceFirst "-AAD2AABAF" "-AAD2AABAE" bytes
            let refused = refusalOf (void (replayJointExport 0 mutated))
            refused `shouldSatisfy` maybe False ("rot s 1" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("prior-next index 4" `isInfixOf`)
        it "refuses a signature whose current index is outside the keys of its event, naming the event, the code and the index" $ do
            bytes <- answer
            mutated <- replaceFirst "-AAD2AABAF" "-AAD2AADAF" bytes
            let refused = refusalOf (void (replayJointExport 0 mutated))
            refused `shouldSatisfy` maybe False ("rot s 1" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("2A" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("index 3" `isInfixOf`)
        it "does not count a current-only signature toward the prior next threshold: the same rotation with one 2A as 2B is below it" $ do
            bytes <- answer
            mutated <- replaceFirst "-AAD2AABAF" "-AAD2BABAA" bytes
            let refused = refusalOf (void (replayJointExport 0 mutated))
            refused `shouldSatisfy` maybe False ("next-key-commitment" `isInfixOf`)
    describe "each rotation, given to the advance in turn, over a registry deployed with fault bound 0" $
        it "builds an advance of s 1, s 2, s 3 and s 4 whose signer evidence the checkpoint validator accepts, and refuses it without the outgoing receipts" $ do
            world <- newJointWorld 0 1_000
            bytes <- answer
            events <- either fail pure (streamEvents bytes)
            live0 <- liveOfStream bytes
            let writerTo k = map streamRaw (take (k + 1) events)
                advance live k = do
                    (move, rotation) <-
                        either (fail . show) pure $
                            planAdvanceFor (Just 0) bytes (writerTo (k - 1)) walletAddress (spentRef, outputWith world live)
                    cdNativeSn (rotationDatum rotation) `shouldBe` fromIntegral k
                    (_, answers, _, _) <- judgedMove world move
                    accepts answers `shouldBe` True
                    -- the fault bound is in force on this registry: the same advance without the predecessor's receipts is not accepted
                    moveOutgoingReceipts move `shouldSatisfy` (not . null)
                    (_, unreceipted, _, _) <- judgedMove world move{moveOutgoingReceipts = []}
                    accepts unreceipted `shouldBe` False
                    successorOf move
            foldM_ advance live0 [1 .. 4 :: Int]
