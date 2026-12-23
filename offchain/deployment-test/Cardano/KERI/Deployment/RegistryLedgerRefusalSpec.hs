{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLedgerRefusalSpec
Description : a write the ledger refuses names the ledger's failures in one line, and its receipt holds the ledger's whole answer

The command is the one the package runs, against a loopback provider that answers the submission as the submission service answers a
validation failure of the node. The failures are the ledger's own words, as a devnet node gave them.
-}
module Cardano.KERI.Deployment.RegistryLedgerRefusalSpec (spec) where

import Cardano.KERI.Deployment.Registry.LedgerRefusal (ledgerFailureNames, namingRefusal)
import Cardano.KERI.Deployment.RegistryVaultDeployExpirySpec (From (..), deployAnswering)
import Control.Monad (forM_, unless)
import Data.Aeson (Value (..), decodeStrict', encode, object, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.Failure (CommandFailure (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "#923 a write the ledger refuses says the ledger's reason" $ do
    it "names the failures in the words of the submission service, a failure that has no rule below it, and one wrapped three deep" $ do
        let serviceWords =
                "{\"tag\":\"TxSubmitFail\",\"contents\":{\"contents\":{\"error\":[\"ConwayUtxowFailure (UtxoFailure (UtxosFailure (ValidationTagMismatch (IsValid True) (FailedUnexpectedly (PlutusFailure \\\"x\\\" \\\"\\\" :| [])))))\",\"ConwayTreasuryValueMismatch (Mismatch {})\",\"ConwayMempoolFailure \\\"All inputs are spent\\\"\",\"ConwayUtxowFailure (UtxoFailure (UtxosFailure (ValidationTagMismatch (IsValid True) PassedUnexpectedly)))\"],\"kind\":\"ShelleyTxValidationError\"}}}"
        ledgerFailureNames serviceWords `shouldBe` ["ValidationTagMismatch", "ConwayTreasuryValueMismatch", "ConwayMempoolFailure"]

    it "keeps what follows the answer in a reason, such as a journal that could not be written" $ do
        let why = "publish-application refused by the node: " <> show ("ConwayApplyTxError (ConwayMempoolFailure \"spent\" :| [])" :: Text) <> "; and the journal could not be written"
            CommandFailure _ said _ = namingRefusal (CommandFailure LedgerRefusal why [])
        said `shouldBe` "publish-application refused by the provider for the ledger's failures ConwayMempoolFailure; the whole answer is under ledger-answer in this receipt; and the journal could not be written"

    it "names no failure in an answer that holds none, and none in a purpose or an error that only shares the ledger's prefix" $
        ledgerFailureNames "ConwayApplyTxError (ConwaySpending (AsIx 0)) and a transport that failed" `shouldBe` []

    it "names both failures of a refused deploy in one line, and keeps the whole answer in its receipt" $ do
        let answer = submissionService (String twoFailures)
        (code, out, asked) <- deployAnswering (Just (400, answer)) KeyFile 341
        unless ("/submittx" `elem` asked) $ expectationFailure ("nothing was sent: " <> out)
        code `shouldBe` exitCodeOf LedgerRefusal
        case decodeStrict' (TE.encodeUtf8 (T.pack out)) of
            Just (Object receipt) -> do
                reason <- textOf "reason" receipt
                reason `shouldSatisfy` ("refused by the provider for the ledger's failures BadInputsUTxO, ValueNotConservedUTxO; " `T.isInfixOf`)
                reason `shouldSatisfy` (not . ("Coin" `T.isInfixOf`))
                length (T.lines reason) `shouldBe` 1
                textOf "ledger-answer" receipt >>= (`shouldBe` TE.decodeUtf8 answer)
            _ -> expectationFailure ("no receipt: " <> out)

    it "says the same of a deploy signed from a vault, whose transactions leave together after they are all built" $ do
        let answer = submissionService (String twoFailures)
        (code, out, asked) <- deployAnswering (Just (400, answer)) Vault 249
        unless ("/submittx" `elem` asked) $ expectationFailure ("nothing was sent: " <> out)
        code `shouldBe` exitCodeOf LedgerRefusal
        case decodeStrict' (TE.encodeUtf8 (T.pack out)) of
            Just (Object receipt) -> do
                reason <- textOf "reason" receipt
                reason `shouldSatisfy` ("refused by the provider for the ledger's failures BadInputsUTxO, ValueNotConservedUTxO; " `T.isInfixOf`)
                reason `shouldSatisfy` (not . ("Coin" `T.isInfixOf`))
                textOf "ledger-answer" receipt >>= (`shouldBe` TE.decodeUtf8 answer)
            _ -> expectationFailure ("no receipt: " <> out)

    it "leaves a stop of another class as it is, though its reason holds the same words" $ do
        let why = "blueprint: /copy refused by the node: \"ConwayMempoolFailure\" does not exist"
        forM_ [ClientRefusal, Partial, NodeUnavailable] $ \outcome -> do
            let CommandFailure _ said fields = namingRefusal (CommandFailure outcome why [])
            (said, fields) `shouldBe` (why, [])

    it "takes no name from text quoted in the answer, or from another field of the service's answer" $ do
        ledgerFailureNames "ConwayApplyTxError (ConwayMempoolFailure \"no \\\"ConwayTreasuryValueMismatch here\" :| [])"
            `shouldBe` ["ConwayMempoolFailure"]
        let answer = object ["contents" .= object ["error" .= ["ConwayMempoolFailure \"spent\"" :: Text]], "hint" .= ("ConwayTreasuryValueMismatch" :: Text)]
        ledgerFailureNames (TE.decodeUtf8 (BL.toStrict (encode answer))) `shouldBe` ["ConwayMempoolFailure"]

    it "names a wrapped failure that has no arguments, and keeps the wrapper's name before a word that is no failure" $ do
        ledgerFailureNames "ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure NoCollateralInputs) :| [ConwayUtxowFailure (UtxoFailure InputSetEmptyUTxO),ConwayUtxowFailure InvalidMetadata])"
            `shouldBe` ["NoCollateralInputs", "InputSetEmptyUTxO", "InvalidMetadata"]
        ledgerFailureNames "ConwayApplyTxError (ConwayUtxowFailure (Something went wrong) :| [])" `shouldBe` ["ConwayUtxowFailure"]

    it "says that an answer names no failure it knows, on a deploy by key file and one signed from a vault" $ do
        let answer = submissionService (String "validation failed")
        forM_ [(KeyFile, 341), (Vault, 249)] $ \(from, seconds) -> do
            (code, out, _) <- deployAnswering (Just (400, answer)) from seconds
            code `shouldBe` exitCodeOf LedgerRefusal
            case decodeStrict' (TE.encodeUtf8 (T.pack out)) of
                Just (Object receipt) -> do
                    reason <- textOf "reason" receipt
                    reason `shouldSatisfy` ("refused by the provider for the ledger, whose answer names no failure known to ckeri; " `T.isInfixOf`)
                    reason `shouldSatisfy` (not . ("validation failed" `T.isInfixOf`))
                    textOf "ledger-answer" receipt >>= (`shouldBe` TE.decodeUtf8 answer)
                _ -> expectationFailure ("no receipt: " <> out)
  where
    textOf key receipt = case KeyMap.lookup key receipt of
        Just (String said) -> pure said
        other -> fail (show key <> " in the receipt: " <> show other <> "\n" <> show receipt)

-- | The body a submission service answers a validation failure with, around the node's words.
submissionService :: Value -> ByteString
submissionService said =
    BL.toStrict . encode $
        object
            [ "tag" .= ("TxSubmitFail" :: Text)
            , "contents" .= object ["tag" .= ("TxCmdTxSubmitValidationError" :: Text), "contents" .= said]
            ]

-- | A node's refusal of a transaction for two reasons, as a devnet node worded it.
twoFailures :: Text
twoFailures =
    "HardForkApplyTxErrFromEra S (S (S (S (S (S (Z (WrapApplyTxErr {unwrapApplyTxErr = ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure (BadInputsUTxO (NonEmptySet (fromList [TxIn (TxId {unTxId = SafeHash \"07df81b5caf0a568e55d96f481cb59a162e9b73654ce3811f2e2236398bc2742\"}) (TxIx {unTxIx = 2})])))) :| [ConwayUtxowFailure (UtxoFailure (ValueNotConservedUTxO Mismatch (RelEQ) {supplied: MaryValue (Coin 100000000) (MultiAsset (fromList [])), expected: MaryValue (Coin 103500000) (MultiAsset (fromList []))}))])}))))))"
