{- |
Module      : Cardano.KERI.AID.Checkpoint.ThresholdSpellingSpec
Description : the Haskell mirrors read the same spellings the Aiken binders read

The rows of @threshold_spelling_rows.json@ (registration and rotation) and @rival_binder_rows.json@ (rival rotations),
written by @scripts/threshold-spelling-rows.mjs@ and @scripts/rival-binder-rows.mjs@ and run by the Aiken tests, observed
against 'Registration.eventBinding', 'Advance.eventBinding' and 'bindEnforcementEvidence': an accepted row binds, a refused
row is refused with the verdict the Aiken binder gives. Groups are not in the Haskell threshold type; those rows are the Aiken tests' own.
-}
module Cardano.KERI.AID.Checkpoint.ThresholdSpellingSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEventError (..),
    AdvanceEvidence (..),
 )
import Cardano.KERI.AID.Checkpoint.Advance qualified as Advance
import Cardano.KERI.AID.Checkpoint.Datum (
    KeyStateView (..),
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.Enforcement (
    EnforcementBindingError (..),
    EnforcementEvidence (..),
    bindEnforcementEvidence,
 )
import Cardano.KERI.AID.Checkpoint.FixtureLoader (
    arrayField,
    decodeHex,
    digestRaw,
    loadFixture,
    textArrayField,
    textField,
    verkeyRaw,
 )
import Cardano.KERI.AID.Checkpoint.Registration (
    RegistrationError (..),
    RegistrationEvidence (..),
 )
import Cardano.KERI.AID.Checkpoint.Registration qualified as Registration
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..))
import Control.Monad (forM_, void)
import Data.Aeson (FromJSON (..), Value, decodeStrict, withObject, (.:))
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import Data.Text (Text)
import Data.Text qualified as T
import Test.Hspec (Spec, describe, it, runIO, shouldBe)

-- | The datum of the base inception (the frozen three-key event) under the thresholds of a named datum.
datumOf :: Value -> Threshold -> Either String KeyStateView
datumOf ked th = do
    aid <- digestRaw =<< textField ked "i"
    keys <- traverse verkeyRaw =<< textArrayField ked "k"
    next <- traverse digestRaw =<< textArrayField ked "n"
    pure
        KeyStateView
            { cdCesrAid = aid
            , cdCurKeys = keys
            , cdCurThreshold = th
            , cdNextKeys = next
            , cdNextThreshold = th
            , cdWitnesses = []
            , cdToad = 0
            , cdSeq = 0
            , cdNativeSn = 0
            }

datumThreshold :: Text -> Maybe Threshold
datumThreshold = \case
    "count" -> Just (Unweighted 2)
    "flat" -> Just (Weighted [[Weight 1 2, Weight 1 2, Weight 1 2]])
    _ -> Nothing

spec :: Spec
spec = describe "threshold spellings, the Haskell mirrors" $ do
    grammar <- runIO (loadFixture "inv_bind_grammar_frozen.json")
    spellings <- runIO (loadFixture "threshold_spelling_rows.json")
    rivals <- runIO (loadFixture "rival_binder_rows.json")
    base <- runIO (either fail pure (baseOf grammar))
    spellingRows <- runIO (either fail pure (arrayField spellings "rows"))
    rivalRows <- runIO (either fail pure (arrayField rivals "rows" >>= traverse (parseEither parseJSON)))
    describe "registration and rotation" $
        forM_ spellingRows $ \row -> case (textField row "datum", textField row "path", textField row "expected", textField row "id") of
            (Right datumName, Right path, Right expected, Right rowId)
                | Just th <- datumThreshold datumName -> do
                    raw <- runIO (either fail pure (decodeHex =<< textField row "raw_hex"))
                    d <- runIO (either fail pure (datumOf base th))
                    it (T.unpack rowId <> " is " <> T.unpack expected) $
                        if path == "registration"
                            then
                                Registration.eventBinding d (spellingOfView d) (RegistrationEvidence raw [] [])
                                    `shouldBe` (if expected == "accept" then Right () else Left R6EventNotCanonical)
                            else
                                Advance.eventBinding d{cdSeq = 1, cdNativeSn = 1} (spellingOfView d) (AdvanceEvidence raw [] [] [] [])
                                    `shouldBe` (if expected == "accept" then Right () else Left AEEventNotCanonical)
            _ -> pure ()
    describe "rival rotations" $
        forM_ rivalRows $ \rival ->
            it (T.unpack (rvId rival) <> " is " <> T.unpack (rvExpected rival)) $
                void (bindEnforcementEvidence (rvAid rival) (rvEvidence rival)) `shouldBe` verdict (rvExpected rival)
  where
    baseOf grammar = do
        rows <- arrayField grammar "rows"
        row <- maybe (Left "no OBJ-1 row") Right (lookup "OBJ-1" [(i, r) | r <- rows, Right i <- [textField r "id"]])
        raw <- decodeHex =<< textField row "raw_hex"
        maybe (Left "OBJ-1 is not JSON") Right (decodeStrict raw :: Maybe Value)
    verdict :: Text -> Either EnforcementBindingError ()
    verdict = \case
        "valid" -> Right ()
        "EE1" -> Left EE1EventTypeMismatch
        "EE2" -> Left EE2AidMismatch
        "EE3" -> Left EE3SequenceMismatch
        "EE4" -> Left EE4SaidMismatch
        "EE5" -> Left EE5RevealedKeysMismatch
        "EE6" -> Left EE6CurThresholdMismatch
        "EE7" -> Left EE7NextKeysMismatch
        "EE8" -> Left EE8NextThresholdMismatch
        "EE9" -> Left EE9ToadMismatch
        _ -> Left EE10EventNotComplete

-- | One rival row: the rotation, the evidence about it, the aid it is bound to, and the verdict the Aiken binder gives.
data Rival = Rival
    { rvId :: Text
    , rvExpected :: Text
    , rvAid :: ByteString
    , rvEvidence :: EnforcementEvidence
    }

instance FromJSON Rival where
    parseJSON = withObject "rival row" $ \o -> do
        rvId <- o .: "id"
        rvExpected <- o .: "expected"
        raw <- hex =<< o .: "raw_hex"
        offsets <- o .: "offsets"
        values <- o .: "values"
        rvAid <- hex =<< values .: "aid"
        evidence <-
            EnforcementEvidence raw
                <$> (offsets .: "off_t")
                <*> (offsets .: "off_i")
                <*> (offsets .: "off_s")
                <*> (offsets .: "off_d")
                <*> (offsets .: "off_k")
                <*> (offsets .: "off_kt")
                <*> (offsets .: "off_n")
                <*> (offsets .: "off_nt")
                <*> (offsets .: "off_bt")
                <*> (values .: "native_sn")
                <*> (hex =<< values .: "said")
                <*> (traverse hex =<< values .: "keys")
                <*> (traverse hex =<< values .: "next")
                <*> (Unweighted <$> values .: "cur")
                <*> (Unweighted <$> values .: "next_t")
                <*> (values .: "toad")
                <*> pure []
                <*> pure []
        pure Rival{rvEvidence = evidence, ..}
      where
        hex :: Text -> Parser ByteString
        hex = either fail pure . decodeHex
