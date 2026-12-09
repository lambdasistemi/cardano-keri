{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderSpec
Description : the reports of a registry command name the other end as it is

The reports of a run on Koios are the node's reports with the one noun changed, and the handoff report counts the attempts and says what the count is.
The choice between a node socket and Koios is retired with the node-socket flags (the family that made it is deleted, #621).
-}
module Cardano.KERI.Deployment.RegistryProviderSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Koios.Submission (Handoff (..), HandoffResult (..), renderHandoff)
import Cardano.KERI.Deployment.Registry.Command.Deploy (renderFailure, renderStep)
import Cardano.KERI.Deployment.Registry.Command.Fold (renderNamedStop)
import Cardano.KERI.Deployment.Registry.Deploy (DeployError (..), DeployFailure (..), Step (..))
import Cardano.KERI.Deployment.Registry.FoldNamed (NamedFoldStop (..))
import Cardano.KERI.Deployment.Registry.Provider
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..))
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import System.IO (stdout)
import Test.Hspec

spec :: Spec
spec = describe "#546 what a registry command reports about the provider it runs on" $ do
    wordingSpec
    handoffReportSpec

wordingSpec :: Spec
wordingSpec = describe "the noun for the other end" $ do
    it "names the provider where a report names the node, the local evaluation where it names the node's evaluation, and changes nothing else" $ do
        inProviderWords "booking x was refused by the node: y; it is not on chain"
            `shouldBe` "booking x was refused by the provider: y; it is not on chain"
        inProviderWords "refused by the node's evaluation of the transaction"
            `shouldBe` "refused by the local evaluation of the transaction"
        inProviderWords "ckeri: registry register stopped, refused by the node's evaluation of the transaction: the node's evaluation refused the booking: the application's minting purpose"
            `shouldBe` "ckeri: registry register stopped, refused by the local evaluation of the transaction: the local evaluation refused the booking: the application's minting purpose"
        inProviderWords "ckeri: registry register stopped, the node could not be read: z"
            `shouldBe` "ckeri: registry register stopped, the provider could not be read: z"
        inProviderWords "handing booking x to the node"
            `shouldBe` "handing booking x to the provider"
        inProviderWords "refused by the ledger" `shouldBe` "refused by the provider"
    it "keeps what was marked whatever characters it holds, the marks themselves included" $
        forM_ ["\xE001the node rejected", "a\xE000the node", "\xE000\xE001the node\xE001", "the node\xE001\xE001", "", "\xE001"] $ \said -> do
            let line = "was refused by the node: " <> evidence said <> "; the node"
            inProviderWords line `shouldBe` "was refused by the provider: " <> said <> "; the provider"
    it "reads the bytes of a refusal as UTF-8 text" $
        reasonText (TE.encodeUtf8 "d\233p\244t refus\233") `shouldBe` "d\233p\244t refus\233"
    it "keeps what the provider said word for word, and takes its marks off" $ do
        let said = "the node rejected the spending input, refused by the ledger"
            line = "booking x was refused by the node: " <> evidence said <> "; it is not on chain"
        inProviderWords line `shouldBe` "booking x was refused by the provider: " <> said <> "; it is not on chain"
    describe "the reports of the commands, whose lines hold text built at run time" $ do
        it "rewords the reason a fold was refused with, as the rest of the line, and keeps the lines that follow it" $
            renderNamedStop (NamedFoldRefused "the node held no output of the registry; refused by the ledger" Nothing)
                `shouldBe` [ "ckeri: registry fold refused before anything was submitted: the provider held no output of the registry; refused by the provider"
                           , "nothing was submitted; nothing was spent"
                           ]
        it "rewords the message of a read that failed, in the line that says the read failed" $
            renderNamedStop (NamedReadFailed "the node's evaluation: the node cannot be reached")
                `shouldBe` [ "ckeri: registry fold stopped, the provider could not be read: the local evaluation: the provider cannot be reached"
                           , "nothing was submitted; nothing was spent"
                           ]
        it "keeps the provider's own words, marked, of a failed deployment's refusal, and rewords the line around them" $
            renderFailure
                DeployFailure
                    { failureLanded = []
                    , failureStoppedAt = Just PublishTemplate
                    , failureNotLanded = [PublishTemplate]
                    , failureCause = SubmissionRefused (transactionIdOf 7) "the node refused: refused by the ledger"
                    }
                `shouldSatisfy` elem (renderStep PublishTemplate <> " " <> T.unpack (renderTransactionId (transactionIdOf 7)) <> " was refused by the provider: the node refused: refused by the ledger; it is not on chain")
  where
    transactionIdOf n = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n))))

handoffReportSpec :: Spec
handoffReportSpec = describe "the report of a handoff" $ do
    let txId = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 5))))
    it "counts the attempts and says what the count is, with the issue that reports the limit" $ do
        let handoff = Handoff txId 3 Accepted
        ((), out) <- capturing stdout (printHandoffReport handoff)
        let reported = lines out
        case reported of
            [counted, limits] -> do
                counted `shouldBe` "provider-handoff: " <> T.unpack (renderHandoff handoff)
                limits `shouldSatisfy` ("provider-handoff-limits: " `isPrefixOf`)
                limits `shouldSatisfy` ("the attempt count is the transport's" `isInfixOf`)
                limits `shouldSatisfy` ("a redirect the provider answers is followed inside one attempt and is not detected" `isInfixOf`)
                limits `shouldSatisfy` ("https://github.com/lambdasistemi/singular/issues/819" `isInfixOf`)
            other -> expectationFailure ("two lines were wanted: " <> show other)
    it "says the same of a handoff that got no answer" $ do
        let handoff = Handoff txId 5 NoAnswer
        ((), out) <- capturing stdout (printHandoffReport handoff)
        take 1 (lines out) `shouldBe` ["provider-handoff: " <> T.unpack (renderHandoff handoff)]
