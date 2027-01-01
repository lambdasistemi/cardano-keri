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
    blake2b_256,
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.Registration (
    DeploymentContext (..),
    RegistrationEvidence (..),
    registrationPredicate,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..))
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    RotationRefusal (..),
    RotationSought (..),
    StreamEvent (..),
    jointRotationOverWriter,
    parseInceptionExport,
    parseRotationExport,
    replayJointWriter,
    rotationOverWriter,
    soughtRotationOverWriter,
    streamEvents,
    streamReceipts,
 )
import Cardano.KERI.Deployment.KelFixtures qualified as Kel
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.Either (isLeft)
import Data.Word (Word8)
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

        describe "the rotation an export holds by number and digest, wherever it stands behind the checkpoint" $ do
            -- the checkpoint sits at the inception; every rotation here reveals the two keys it committed to
            let born = identifier 0x10
                first' = later born 1 [0x30, 0x31] [0x20, 0x21] 3
                second = later born 2 [0x32, 0x33] [0x20, 0x21] 3
                rival = later born 2 [0x34, 0x35] [0x20, 0x21] 3
                third = later born 3 [0x36, 0x37] [0x20, 0x21] 3
                export = Kel.stream [born, first', second, rival, third]
                sought bound what bytes = do
                    live <- viewOf born
                    pure (soughtRotationOverWriter bound what live [Kel.madeEvent born] bytes)
                theEvent sn made = TheEvent sn (blake2b_256 (Kel.madeEvent made))
            it "finds each later rotation by its own number and digest, behind the others and beside a rival of its number" $
                forM_ [(1, first'), (2, second), (2, rival), (3, third)] $ \(sn, made) ->
                    sought Nothing (theEvent sn made) export >>= \case
                        Right found -> do
                            aeEventBytes (rotationEvidence found) `shouldBe` Kel.madeEvent made
                            cdNativeSn (rotationDatum found) `shouldBe` sn
                        Left refusal -> expectationFailure (show refusal)
            it "reads the first later rotation as an advance reads it, sought or not" $ do
                live <- viewOf born
                let advanced = rotationOverWriter live [Kel.madeEvent born] export
                sought Nothing FirstLater export >>= (`shouldBe` advanced)
                sought Nothing (theEvent 1 first') export >>= (`shouldBe` advanced)
            it "finds none under another number or another digest, and none at or before the checkpoint" $
                forM_ [(2, first'), (4, third), (1, second), (0, born)] $ \(sn, made) ->
                    sought Nothing (theEvent sn made) export >>= (`shouldBe` Left (SoughtRotationAbsent sn))
            it "asks of the rotation it finds what an advance asks of its own" $ do
                let refusedAs made refusal = sought Nothing (theEvent 2 made) (Kel.stream [born, first', made]) >>= (`shouldBe` Left refusal)
                refusedAs (later born 2 [0x32, 0x33] [0x20, 0x21] 1) ReceiptQuorumUnsatisfied
                refusedAs (later born 2 [0x32, 0x33] [0x20] 3) PriorQuorumUnsatisfied
                -- a fault bound of 1 over three witnesses asks three of the outgoing ones
                let twoOf = later born 2 [0x32, 0x33] [0x20, 0x21] 2
                sought (Just 1) (theEvent 2 twoOf) (Kel.stream [born, first', twoOf])
                    >>= (`shouldBe` Left (JointWitnessRefused "rotation 2 requires 3 distinct predecessor receipts; verified 2"))
                sought (Just 1) (theEvent 2 second) export >>= \case
                    Right found -> map fst (rotationOutgoingReceipts found) `shouldBe` [0, 1, 2]
                    Left refusal -> expectationFailure (show refusal)
                sought Nothing (theEvent 2 second) (export <> Kel.madeMessage (identifier 0x11))
                    >>= (`shouldBe` Left RotationOfAnotherIdentifier)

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

-- | An identifier with one key, two next-key commitments that both sign, and three witnesses of which two receipt.
identifier :: Word8 -> Kel.Made
identifier key =
    Kel.inception
        Kel.Inception
            { Kel.icpKeys = [key]
            , Kel.icpThreshold = Kel.Count 1
            , Kel.icpNext = [0x20, 0x21]
            , Kel.icpNextThreshold = Kel.Count 2
            , Kel.icpWitnesses = [0x70, 0x71, 0x72]
            , Kel.icpToad = 2
            , Kel.icpTraits = []
            }

-- | A rotation of a number that reveals the inception's commitments: the next keys, the signers and the receipts given.
later :: Kel.Made -> Int -> [Word8] -> [Word8] -> Int -> Kel.Made
later born sn next signers receipts =
    Kel.rotation
        Kel.Rotation
            { Kel.rotAid = Kel.madeAid born
            , Kel.rotSn = sn
            , Kel.rotPrior = Kel.madeDigest born
            , Kel.rotPriorNext = Kel.madeNext born
            , Kel.rotKeys = [0x20, 0x21]
            , Kel.rotThreshold = Kel.Count 1
            , Kel.rotNext = next
            , Kel.rotNextThreshold = Kel.Count 2
            , Kel.rotCuts = []
            , Kel.rotAdds = []
            , Kel.rotToad = 2
            , Kel.rotSigners = signers
            , Kel.rotWitnesses = take receipts [0x70, 0x71, 0x72]
            }

viewOf :: Kel.Made -> IO KeyStateView
viewOf born = either fail (pure . inceptionDatum) (parseInceptionExport (Kel.stream [born]))
