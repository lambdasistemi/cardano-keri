{- |
Module      : Cardano.KERI.Deployment.KELSpec
Description : Genuine keripy export compatibility for ckeri registration
-}
module Cardano.KERI.Deployment.KELSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEvidence (..),
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    KeyStateView (..),
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.Registration (
    DeploymentContext (..),
    RegistrationEvidence (..),
    registrationPredicate,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..))
import Cardano.KERI.Deployment.CLI (registerPreflight)
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    StreamEvent (..),
    jointRotationOverWriter,
    parseInceptionExport,
    parseIndexedSignatureLines,
    parseRotationExport,
    replayJointWriter,
    streamEvents,
 )
import Data.ByteString qualified as BS
import Data.Either (isLeft)
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )

spec :: Spec
spec =
    describe "kli export inception KEL" $ do
        it "consumes an unwitnessed 1-of-1 keripy 1.3.5 export" $ do
            parsed <- load "kli-export-single.cesr"
            cdCurThreshold (inceptionDatum parsed) `shouldBe` Unweighted 1
            length (cdCurKeys $ inceptionDatum parsed) `shouldBe` 1
            cdToad (inceptionDatum parsed) `shouldBe` 0
            reCtrlSigs (inceptionEvidence parsed)
                `shouldSatisfyLength` 1
            reWitReceipts (inceptionEvidence parsed)
                `shouldSatisfyLength` 0
            predicateAccepts parsed

        it "consumes a witnessed 2-of-5 keripy 1.3.5 export" $ do
            parsed <- load "kli-export-2-of-5.cesr"
            cdCurThreshold (inceptionDatum parsed) `shouldBe` Unweighted 2
            length (cdCurKeys $ inceptionDatum parsed) `shouldBe` 5
            length (cdWitnesses $ inceptionDatum parsed) `shouldBe` 3
            cdToad (inceptionDatum parsed) `shouldBe` 2
            reCtrlSigs (inceptionEvidence parsed)
                `shouldSatisfyLength` 5
            reWitReceipts (inceptionEvidence parsed)
                `shouldSatisfyLength` 3
            predicateAccepts parsed

        it "refuses witnessed registration until explicitly acknowledged" $ do
            parsed <- load "kli-export-2-of-5.cesr"
            registerPreflight "preprod" 1 False False 0 [] parsed
                `shouldSatisfy` isLeft
            registerPreflight "preprod" 1 True False 0 [] parsed
                `shouldBe` Right ()

        it "refuses duplicate, ambiguous, and non-preprod registration" $ do
            parsed <- load "kli-export-single.cesr"
            registerPreflight "preprod" 1 False False 1 [] parsed
                `shouldSatisfy` isLeft
            registerPreflight "preprod" 1 False False 2 [] parsed
                `shouldSatisfy` isLeft
            registerPreflight "preprod" 1 False True 1 [] parsed
                `shouldBe` Right ()
            registerPreflight "preprod" 1 False True 2 [] parsed
                `shouldBe` Right ()
            registerPreflight "preview" 2 False False 0 [] parsed
                `shouldSatisfy` isLeft

        it "reads the controlled handover exported with removed-witness receipt couples" $ do
            path <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
            stream <- BS.readFile path
            fmap (map (length . streamReceipts)) (streamEvents stream) `shouldBe` Right [5, 1, 3]
            fmap (map (length . streamReceiptCouples)) (streamEvents stream) `shouldBe` Right [0, 4, 0]

        it "qualifies a full keripy handover and advances using the replacement roster" $ do
            path <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
            bytes <- BS.readFile path
            events <- either fail pure (streamEvents bytes)
            case events of
                [opening, handover, second] -> do
                    let writer = [streamRaw opening, streamRaw handover]
                    start <- either (fail . show) pure (replayJointWriter 1 [streamRaw opening] events)
                    first <- either (fail . show) pure (jointRotationOverWriter 1 start [streamRaw opening] bytes)
                    map fst (rotationOutgoingReceipts first) `shouldBe` [0, 1, 2, 3]
                    next <- either (fail . show) pure (jointRotationOverWriter 1 (rotationDatum first) writer bytes)
                    map fst (rotationOutgoingReceipts next) `shouldBe` [0, 1, 2]
                    fmap cdNativeSn (replayJointWriter 1 (writer <> [streamRaw second]) events) `shouldBe` Right 2
                    let missing = handover{streamReceiptCouples = []}
                    replayJointWriter 1 writer [opening, missing, second] `shouldSatisfy` isLeft
                    replayJointWriter 1 writer [opening, second] `shouldSatisfy` isLeft
                _ -> expectationFailure "expected the inception and two rotations"

        describe "witnessed rotation" $ do
            it "consumes the second message from a genuine keripy 1.3.5 export" $ do
                parsed <- loadRotation "kli-export-2-of-5-rotation.cesr"
                rotationAid parsed
                    `shouldBe` "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                cdSeq (rotationDatum parsed) `shouldBe` 1
                cdNativeSn (rotationDatum parsed) `shouldBe` 1
                cdCurThreshold (rotationDatum parsed) `shouldBe` Unweighted 2
                length (cdCurKeys $ rotationDatum parsed) `shouldBe` 5
                length (cdNextKeys $ rotationDatum parsed) `shouldBe` 5
                length (cdWitnesses $ rotationDatum parsed) `shouldBe` 3
                cdToad (rotationDatum parsed) `shouldBe` 2
                rotationEventSignatures parsed `shouldSatisfyLength` 5
                aeCtrlSigs (rotationEvidence parsed) `shouldSatisfyLength` 0
                aeWitReceipts (rotationEvidence parsed) `shouldSatisfyLength` 3
                aeWitCut (rotationEvidence parsed) `shouldSatisfyLength` 0
                aeWitAdd (rotationEvidence parsed) `shouldSatisfyLength` 0
                BS.take 44 (BS.drop 91 (aeEventBytes $ rotationEvidence parsed))
                    `shouldBe` "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"

            it "decodes bare indexed CESR controller-signature lines" $ do
                path <-
                    getDataFileName
                        "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
                bytes <- BS.readFile path
                let afterCounter =
                        BS.drop 4 $
                            snd $
                                BS.breakSubstring "-AAFA" bytes
                    token = BS.take 88 afterCounter
                signatures <-
                    either
                        fail
                        pure
                        (parseIndexedSignatureLines $ token <> "\n")
                map fst signatures `shouldBe` [0]
                map (BS.length . snd) signatures `shouldBe` [64]
                parseIndexedSignatureLines ("1. " <> token)
                    `shouldSatisfy` isLeft

load :: FilePath -> IO InceptionExport
load name = do
    path <- getDataFileName ("deployment-test/fixtures/" <> name)
    bytes <- BS.readFile path
    either
        (\err -> expectationFailure err >> fail err)
        pure
        (parseInceptionExport bytes)

loadRotation :: FilePath -> IO RotationExport
loadRotation name = do
    path <- getDataFileName ("deployment-test/fixtures/" <> name)
    bytes <- BS.readFile path
    either
        (\err -> expectationFailure err >> fail err)
        pure
        (parseRotationExport bytes)

predicateAccepts :: InceptionExport -> IO ()
predicateAccepts parsed =
    registrationPredicate
        DeploymentContext
            { dcMinAda = 2_000_000
            , dcDReg = 1_000_000_000
            }
        (inceptionDatum parsed)
        (spellingOfView (inceptionDatum parsed))
        1_007_000_000
        (inceptionEvidence parsed)
        `shouldBe` Right ()

shouldSatisfyLength :: [a] -> Int -> IO ()
shouldSatisfyLength values expected =
    length values `shouldBe` expected
