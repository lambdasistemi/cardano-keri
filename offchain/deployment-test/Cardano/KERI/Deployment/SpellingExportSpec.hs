{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.SpellingExportSpec
Description : the production importers read the spellings keripy admits, on exports that were not changed for them

The exports are the events of the live keripy admission corpus with their own controller signatures, in the form @kli export@
writes (@gen_spelling_exports.py@; the file hashes are recorded in @spelling-exports.sha256@). Each is read by the importer
the booking command and the advance preparation call, the datum it gives holds the value the event signs, the registration or
advance mirror binds the signed bytes, and the advance package of a rotation is made from it.
-}
module Cardano.KERI.Deployment.SpellingExportSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Advance qualified as Advance
import Cardano.KERI.AID.Checkpoint.Datum (
    KeyStateView (..),
    identitySpelling,
    liveOfKeyState,
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.Message (deriveAidAssetName)
import Cardano.KERI.AID.Checkpoint.Registration qualified as Registration
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..), largestDenominatorDigits)
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (longestThresholdText)
import Cardano.KERI.ChainQuery (ActiveCheckpoint (..))
import Cardano.KERI.Deployment.Advance (mkAdvancePackage, sha256Text)
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    RotationRefusal (..),
    StreamEvent (..),
    inceptionFromEvent,
    parseInceptionExport,
    parseRotationExport,
    rotationOverWriter,
    streamEvents,
 )
import Cardano.KERI.Deployment.Manifest (CheckpointInfo (..), DeploymentParameters (..), Manifest (..), readManifest)
import Control.Monad (forM_, void)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (digitToInt)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text.Encoding qualified as TE
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (Spec, describe, it, shouldBe, shouldContain)

load :: FilePath -> IO ByteString
load name = getDataFileName ("deployment-test/fixtures/" <> name) >>= BS.readFile

hex :: ByteString -> Text
hex = TE.decodeUtf8 . convertToBase Base16

count :: Integer -> Threshold
count = Unweighted

halves, unreducedHalves, grouped :: Threshold
grouped = Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]]
halves = Weighted [[Weight 1 2, Weight 1 2]]
unreducedHalves = Weighted [[Weight 2 4, Weight 2 4]]

-- | The inceptions: the case, the current threshold, the next threshold, the witness threshold.
inceptions :: [(String, Threshold, Threshold, Integer)]
inceptions =
    [ ("i20", count 2, count 2, 0) -- kt as a JSON number
    , ("i21", count 2, count 2, 0) -- nt as a JSON number
    , ("i22", count 2, count 2, 0) -- leading zeros
    , ("i23", count 2, count 2, 0) -- 0x and a plus sign and a space
    , ("i25", unreducedHalves, halves, 0) -- current weights unreduced
    , ("i26", Weighted [[Weight 4_294_967_297 4_294_967_297, Weight 1 2]], Weighted [[Weight 8_589_934_591 8_589_934_592, Weight 1 8_589_934_592]], 0)
    , ("i27", count 2, count 2, 0) -- bt with a plus sign and a prefix
    , ("i28", count 2, count 2, 0) -- s with a minus sign
    , ("i29", count 2, count 2, 0) -- an underscore after the prefix
    , ("i30", count 2, count 2, 0) -- a tab as a JSON escape
    , ("i33", count 2, count 2, 0) -- s as a JSON number
    , ("i34", count 2, count 2, 0) -- a space before the digit: the ASCII twin of i31
    , ("i35", count 2, count 2, 0) -- the ASCII digit: the twin of i32
    , ("i44", count 2, count 2, 0) -- a space before the zero of s: the ASCII twin of i36
    , ("i45", count 2, count 2, 0) -- a space before the zero of bt: the ASCII twin of i37
    , ("i38", grouped, grouped, 0) -- a group beside a key weight
    , ("i39", Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2], [Weight 1 1]], Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2], [Weight 1 1]], 0) -- a group in a clause and a clause of its own
    ]

-- | The rotations: the case, the current threshold, the next threshold, the witness threshold.
rotations :: [(String, Threshold, Threshold, Integer)]
rotations =
    [ ("r19", count 2, count 2, 0)
    , ("r20", count 2, count 2, 0)
    , ("r21", unreducedHalves, count 2, 0)
    , ("r22", count 2, count 2, 0)
    , ("r23", count 2, count 2, 0)
    , ("r26", count 2, count 2, 0) -- a space before the digit: the ASCII twin of r24
    , ("r27", count 2, count 2, 0) -- the ASCII digit: the twin of r25
    , ("r31", count 2, count 2, 0) -- a space before the digit of s: the ASCII twin of r28
    , ("r32", count 2, count 2, 0) -- a space before the zero of bt: the ASCII twin of r29
    , ("r30", Weighted [[GroupWeight (1, 1) [(1, 2), (1, 2)]]], count 2, 0) -- a group of both revealed keys
    , ("r33", count 2, count 2, 0) -- a numeric opening sequence, a string rotation sequence
    , ("r34", count 2, count 2, 0) -- a numeric opening sequence and a numeric rotation sequence
    ]

spec :: Spec
spec = describe "signed exports of the spellings keripy admits" $ do
    describe "the exports are the ones the generator wrote" $
        it "every file has the recorded hash" $ do
            recorded <- B8.lines <$> load "spelling-exports.sha256"
            forM_ recorded $ \line -> do
                let (digest, rest) = B8.break (== ' ') line
                    name = B8.unpack (B8.dropWhile (== ' ') rest)
                bytes <- load name
                sha256Text bytes `shouldBe` TE.decodeUtf8 digest
    describe "the fourth named refusal: non-ASCII text in a numeric field (s, bt, kt, nt, a weight) is refused at import, with its own code" $
        forM_ [("i31", False), ("i32", False), ("r24", True), ("r25", True), ("i36", False), ("i37", False), ("r28", True), ("r29", True)] $ \(name, rotation) ->
            it (name <> " is refused as numeric-text-not-ascii, and its ASCII twin is imported") $ do
                bytes <- load ("spelling-export-" <> name <> ".cesr")
                let refused = if rotation then void (parseRotationExport bytes) else void (parseInceptionExport bytes)
                case refused of
                    Left message -> message `shouldContain` "numeric-text-not-ascii"
                    Right () -> fail (name <> " was imported")
    describe "the booking path: the inception importer and the registration binder" $
        forM_ inceptions $ \(name, kt, nt, toad) ->
            it (name <> " is imported with the thresholds it signs and its bytes bind") $ do
                bytes <- load ("spelling-export-" <> name <> ".cesr")
                export <- either fail pure (parseInceptionExport bytes)
                let datum = inceptionDatum export
                cdCurThreshold datum `shouldBe` kt
                cdNextThreshold datum `shouldBe` nt
                cdToad datum `shouldBe` toad
                cdNativeSn datum `shouldBe` 0
                Registration.eventBinding datum (spellingOfView datum) (inceptionEvidence export) `shouldBe` Right ()
    describe "the basic prefix path: the signing threshold is the number one as the event signs it, not one spelling of it" $ do
        forM_ ["bp01", "bpnum", "bphex", "bpsp"] $ \name ->
            it (name <> " (a signed alternate spelling of one) is imported with the unweighted threshold one and its bytes bind") $ do
                bytes <- load ("spelling-export-" <> name <> ".cesr")
                export <- either fail pure (parseInceptionExport bytes)
                let datum = inceptionDatum export
                cdCurThreshold datum `shouldBe` Unweighted 1
                Registration.eventBinding datum (identitySpelling (inceptionQualified export)) (inceptionEvidence export) `shouldBe` Right ()
        -- keripy refuses other values for a basic prefix on its own, so the event is the signed one with another spelling of kt
        let withKt replacement = do
                bytes <- load "spelling-export-bp01.cesr"
                let sizeAt = BS.take 6 (BS.drop 16 bytes)
                    size = foldl (\acc c -> acc * 16 + digitToInt c) 0 (B8.unpack sizeAt)
                    event = BS.take size bytes
                    (before, after) = BS.breakSubstring "\"kt\":\"01\"" event
                    changed = before <> "\"kt\":" <> replacement <> BS.drop 9 after
                    resized = BS.take 16 changed <> Registration.hex6 (BS.length changed) <> BS.drop 22 changed
                pure resized
        forM_ [("\"2\"", "the number two"), ("\"0\"", "zero"), ("[\"1\"]", "a weighted array"), ("\"\\u00a01\"", "a no-break space before the one (the fourth named refusal)"), ("\"x\"", "no number")] $ \(replacement, what) ->
            it ("a signing threshold of " <> what <> " is refused by the real import, not as the number one") $ do
                raw <- withKt replacement
                case inceptionFromEvent raw [(0, BS.replicate 64 0)] [] of
                    Left message -> message `shouldContain` "SigningThresholdIsNotOne"
                    Right _ -> fail ("a basic prefix whose signing threshold is " <> what <> " was imported")
    describe "the writer history of the installed advance path reads a numeric sequence number: the opening and a later rotation" $
        forM_ ["r33", "r34"] $ \name ->
            it (name <> ": the rotation is selected over the opening, then recognised as installed over the history that holds it") $ do
                bytes <- load ("spelling-export-" <> name <> ".cesr")
                events <- either fail pure (streamEvents bytes)
                (opening, rotationRaw) <- case events of
                    first : second : _ -> pure (streamRaw first, streamRaw second)
                    _ -> fail "the export holds fewer than two events"
                inception <- either fail pure (parseInceptionExport bytes)
                case rotationOverWriter (inceptionDatum inception) [opening] bytes of
                    Left refusal -> fail ("the rotation over its opening was refused: " <> show refusal)
                    Right planned -> do
                        cdNativeSn (rotationDatum planned) `shouldBe` 1
                        -- the history now holds both events: the same export offers nothing later and the rotation is installed
                        case rotationOverWriter (rotationDatum planned) [opening, rotationRaw] bytes of
                            Left (AlreadyInstalled _ sn) -> sn `shouldBe` 1
                            other -> fail ("the installed rotation was not recognised: " <> either show (const "accepted") other)
    describe "the long denominator export: the input of the booking refused for the length of its denominator" $
        it "is imported, its bytes bind, and its threshold spells 700 digits in 702 bytes of text" $ do
            bytes <- load "long-denominator-inception.cesr"
            export <- either fail pure (parseInceptionExport bytes)
            let datum = inceptionDatum export
            largestDenominatorDigits (cdCurThreshold datum) `shouldBe` 700
            longestThresholdText (Registration.reEventBytes (inceptionEvidence export)) `shouldBe` 702
            Registration.eventBinding datum (spellingOfView datum) (inceptionEvidence export) `shouldBe` Right ()
    describe "the advance path: the rotation importer, the advance binder and the advance package" $
        forM_ rotations $ \(name, kt, nt, toad) ->
            it (name <> " is imported with the thresholds it signs, its bytes bind and its package is made") $ do
                bytes <- load ("spelling-export-" <> name <> ".cesr")
                manifest <- getDataFileName "deployment-test/fixtures/register-preflight-m1-manifest.json" >>= readManifest >>= either fail pure
                inception <- either fail pure (parseInceptionExport bytes)
                rotation <- either fail pure (parseRotationExport bytes)
                let datum = rotationDatum rotation
                cdCurThreshold datum `shouldBe` kt
                cdNextThreshold datum `shouldBe` nt
                cdToad datum `shouldBe` toad
                cdNativeSn datum `shouldBe` 1
                Advance.eventBinding datum (spellingOfView datum) (rotationEvidence rotation) `shouldBe` Right ()
                let before = inceptionDatum inception
                    parameters = manifestParameters manifest
                    -- the floor of a live checkpoint (minimum ada, deposit and bond) and a premium above it
                    held = 2_000_000 + parameterRegistrationBond parameters + parameterFreezeBond parameters + fromMaybe 0 (parameterPremium parameters) + 7
                    facts = liveOfKeyState (BS.cons 0x00 (BS.replicate 56 0x42)) 1_700_000_000_000 before
                    active =
                        ActiveCheckpoint
                            { activeCheckpointAid = rotationAid rotation
                            , activeCheckpointAssetName = hex (deriveAidAssetName (cdCesrAid before))
                            , activeCheckpointTxId = hex (BS.replicate 32 0x10)
                            , activeCheckpointIndex = 0
                            , activeCheckpointAddress = checkpointAddressBech32 (manifestCheckpoint manifest)
                            , activeCheckpointLovelace = held
                            , activeCheckpointAssets = []
                            , activeCheckpointDatum = before
                            , activeCheckpointFacts = facts
                            }
                either (fail . ("the advance package is refused: " <>)) (const (pure ())) (mkAdvancePackage manifest active rotation)
