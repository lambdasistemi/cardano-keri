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
    ReceiptsFound (..),
    RotationExport (..),
    RotationRefusal (..),
    RotationSought (..),
    StreamEvent (..),
    claimedRotationOverWriter,
    jointRotationOverWriter,
    parseInceptionExport,
    parseRotationExport,
    renderRotationRefusal,
    replayJointWriter,
    rotationOverWriter,
    soughtRotationOverWriter,
    streamEvents,
    streamReceipts,
 )
import Cardano.KERI.Deployment.KelFixtures qualified as Kel
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (isLeft)
import Data.Text qualified as T
import Data.Word (Word8)
import Numeric.Natural (Natural)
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
spec = do
    claimedReaderSpec
    exportSpec

exportSpec :: Spec
exportSpec =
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

-- ---------------------------------------------------------------------------
-- The reader of a claim: a rotation without its receipts
-- ---------------------------------------------------------------------------

-- | What an advance would say of a rotation's receipts.
unreceived :: RotationRefusal -> ReceiptsFound
unreceived = ReceiptsMissing . T.pack . renderRotationRefusal

-- | What an advance says of too few receipts of the rotation's predecessor.
outgoingShort :: Int -> Int -> RotationRefusal
outgoingShort asked verified =
    JointWitnessRefused ("rotation 1 requires " <> show asked <> " distinct predecessor receipts; verified " <> show verified)

-- | The reading of a claim and the reading of an advance, of one export over the checkpoint of an inception.
readBoth ::
    Maybe Natural ->
    KeyStateView ->
    [BS.ByteString] ->
    BS.ByteString ->
    (Either RotationRefusal (RotationExport, ReceiptsFound), Either RotationRefusal RotationExport)
readBoth bound live writer bytes =
    ( claimedRotationOverWriter bound live writer bytes
    , soughtRotationOverWriter bound FirstLater live writer bytes
    )

-- | The first index of the text of a signature replaced by another: the signature then names a key the event has not.
signatureAt :: Char -> Kel.Made -> BS.ByteString
signatureAt index made = before <> "-AACA" <> B8.singleton index <> BS.drop 6 after
  where
    (before, after) = BS.breakSubstring "-AACAA" (Kel.madeMessage made)

claimedReaderSpec :: Spec
claimedReaderSpec = describe "#734 the rotation a claim reads: every check of an advance but the receipts" $ do
    let born = identifier 0x10
        rotated = later born 1 [0x30, 0x31] [0x20, 0x21]
        opening = [Kel.madeEvent born]
        export receipts = Kel.stream [born, rotated receipts]
    describe "a rotation short of receipts is read, and says what an advance would say of them" $ do
        forM_ [0, 1] $ \receipts ->
            it ("with " <> show receipts <> " receipts of the two its own witness threshold asks for") $ do
                live <- viewOf born
                let (claimed, advanced) = readBoth Nothing live opening (export receipts)
                advanced `shouldBe` Left ReceiptQuorumUnsatisfied
                case claimed of
                    Right (found, short) -> do
                        short `shouldBe` unreceived ReceiptQuorumUnsatisfied
                        cdNativeSn (rotationDatum found) `shouldBe` 1
                        aeEventBytes (rotationEvidence found) `shouldBe` Kel.madeEvent (rotated receipts)
                    Left refusal -> expectationFailure (show refusal)
        forM_ [2, 3] $ \receipts ->
            it ("with " <> show receipts <> " receipts, enough for its own threshold: the rotation an advance reads") $ do
                live <- viewOf born
                let (claimed, advanced) = readBoth Nothing live opening (export receipts)
                claimed `shouldBe` fmap (,ReceiptsSuffice) advanced
                fmap (cdNativeSn . rotationDatum) advanced `shouldBe` Right 1
        it "with its own threshold met and too few of the predecessor's receipts for a registry with a fault bound" $ do
            live <- viewOf born
            -- three witnesses under a bound of one ask three of the predecessor's
            let (claimed, advanced) = readBoth (Just 1) live opening (export 2)
            advanced `shouldBe` Left (outgoingShort 3 2)
            fmap snd claimed `shouldBe` Right (unreceived (outgoingShort 3 2))
        it "with neither threshold met: the rotation's own witnesses are named, as an advance names them first" $ do
            live <- viewOf born
            let (claimed, advanced) = readBoth (Just 1) live opening (export 1)
            advanced `shouldBe` Left ReceiptQuorumUnsatisfied
            fmap snd claimed `shouldBe` Right (unreceived ReceiptQuorumUnsatisfied)
        it "with every receipt a registry with a fault bound asks for: the rotation an advance reads" $ do
            live <- viewOf born
            let (claimed, advanced) = readBoth (Just 1) live opening (export 3)
            claimed `shouldBe` fmap (,ReceiptsSuffice) advanced
            fmap (map fst . rotationOutgoingReceipts) advanced `shouldBe` Right [0, 1, 2]
    -- RotationNotLater and SoughtRotationAbsent have no case: the first later rotation is chosen by the sequence number
    -- the other checks read, and only a rotation asked for by number and digest can be absent
    describe "every other defect is refused as an advance refuses it, the receipts being short too" $ do
        let stranger = identifier 0x11
            turned = later born 1 [0x30, 0x31] [0x20, 0x21] 3
            other rotation' =
                Kel.rotation
                    Kel.Rotation
                        { Kel.rotAid = Kel.madeAid born
                        , Kel.rotSn = 1
                        , Kel.rotPrior = Kel.madeDigest born
                        , Kel.rotPriorNext = Kel.madeNext born
                        , Kel.rotKeys = fst rotation'
                        , Kel.rotThreshold = snd rotation'
                        , Kel.rotNext = [0x30, 0x31]
                        , Kel.rotNextThreshold = Kel.Count 2
                        , Kel.rotCuts = []
                        , Kel.rotAdds = []
                        , Kel.rotToad = 2
                        , Kel.rotSigners = [0x20, 0x21]
                        , Kel.rotWitnesses = []
                        }
            reordered =
                Kel.rotation
                    Kel.Rotation
                        { Kel.rotAid = Kel.madeAid born
                        , Kel.rotSn = 1
                        , Kel.rotPrior = Kel.madeDigest born
                        , Kel.rotPriorNext = reverse (Kel.madeNext born)
                        , Kel.rotKeys = [0x20, 0x21]
                        , Kel.rotThreshold = Kel.Count 1
                        , Kel.rotNext = [0x30, 0x31]
                        , Kel.rotNextThreshold = Kel.Count 2
                        , Kel.rotCuts = []
                        , Kel.rotAdds = []
                        , Kel.rotToad = 2
                        , Kel.rotSigners = [0x20, 0x21]
                        , Kel.rotWitnesses = []
                        }
            overInception made = (,opening,Kel.stream [born, made]) <$> viewOf born
            cases =
                [ ("ExportUnreadable", (,opening,"-") <$> viewOf born)
                , ("RotationOfAnotherIdentifier", (,opening,Kel.stream [stranger, later stranger 1 [0x30, 0x31] [0x20, 0x21] 0]) <$> viewOf born)
                , ("WriterUnreadable", (,[],export 0) <$> viewOf born)
                , ("WriterOfAnotherIdentifier", (,opening <> [Kel.madeEvent (later stranger 1 [0x30, 0x31] [0x20, 0x21] 3)],export 0) <$> viewOf born)
                , ("WriterDoesNotProject", (,opening <> [Kel.madeEvent turned],export 0) <$> viewOf born)
                ,
                    ( "AlreadyInstalled"
                    , do
                        live <- viewOf born
                        settled <- either (fail . show) (pure . rotationDatum) (rotationOverWriter live opening (Kel.stream [born, turned]))
                        pure (settled, opening <> [Kel.madeEvent turned], Kel.stream [born, turned])
                    )
                , ("NoLaterRotation", (,opening,Kel.stream [born]) <$> viewOf born)
                , ("PriorQuorumUnsatisfied", overInception (later born 1 [0x30, 0x31] [0x20] 0))
                , ("SignatureIndexOutsideKeys", (,opening,Kel.stream [born] <> signatureAt 'F' (rotated 0)) <$> viewOf born)
                , ("PriorNextIndexRefused", overInception reordered)
                , ("CurrentQuorumUnsatisfied", overInception (other ([0x20, 0x21, 0x22], Kel.Count 3)))
                , ("RotationMalformed", overInception (other ([0x20, 0x20], Kel.Count 1)))
                ]
        forM_ cases $ \(constructor, scene) ->
            forM_ [Nothing, Just 1] $ \bound ->
                it (constructor <> maybe "" (const ", on a registry with a fault bound") bound) $ do
                    (live, writer, bytes) <- scene
                    case readBoth bound live writer bytes of
                        (claimed, Left refusal) -> do
                            takeWhile (/= ' ') (show refusal) `shouldBe` constructor
                            claimed `shouldBe` Left refusal
                        (_, Right _) -> expectationFailure "an advance reads this export"
    describe "kli exports of a rotation made while witnesses did not answer (KERIpy 1.3.5)" $ do
        forM_
            [ ("no witness answering", "kli-export-rotation-no-receipts.cesr")
            , ("one witness of three answering", "kli-export-rotation-one-receipt.cesr")
            ]
            $ \(name, file) ->
                forM_ [Nothing, Just 0, Just 1] $ \bound ->
                    it (name <> ", fault bound " <> show bound <> ": short of the rotation's own witnesses") $ do
                        (live, writer, bytes) <- kliScene file
                        let (claimed, advanced) = readBoth bound live writer bytes
                        advanced `shouldBe` Left ReceiptQuorumUnsatisfied
                        fmap (\(found, short) -> (cdNativeSn (rotationDatum found), short)) claimed
                            `shouldBe` Right (1, unreceived ReceiptQuorumUnsatisfied)
        it "the witnesses replaced: the new ones receipted, so a registry without a fault bound has all it asks" $ do
            (live, writer, bytes) <- kliScene "kli-export-rotation-witnesses-replaced.cesr"
            let (claimed, advanced) = readBoth Nothing live writer bytes
            claimed `shouldBe` fmap (,ReceiptsSuffice) advanced
            fmap (cdNativeSn . rotationDatum) advanced `shouldBe` Right 1
        forM_ [(0, 2), (1, 3)] $ \(faultBound, asked) ->
            it ("the witnesses replaced, fault bound " <> show faultBound <> ": none of the witnesses before receipted") $ do
                (live, writer, bytes) <- kliScene "kli-export-rotation-witnesses-replaced.cesr"
                let (claimed, advanced) = readBoth (Just faultBound) live writer bytes
                advanced `shouldBe` Left (outgoingShort asked 0)
                fmap snd claimed `shouldBe` Right (unreceived (outgoingShort asked 0))

-- | The checkpoint an export's inception makes, the event that wrote it, and the export.
kliScene :: FilePath -> IO (KeyStateView, [BS.ByteString], BS.ByteString)
kliScene file = do
    bytes <- getDataFileName ("deployment-test/fixtures/" <> file) >>= BS.readFile
    opening <- either fail pure (parseInceptionExport bytes)
    events <- either fail pure (streamEvents bytes)
    case events of
        first : _ -> pure (inceptionDatum opening, [streamRaw first], bytes)
        [] -> fail "the export holds no event"
