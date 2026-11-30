{- |
Module      : Cardano.KERI.Indexer.Query.SwaggerDriftSpec
Description : #176 T176-S1-8/PROVE-LIST 8 — OpenAPI field-set drift check

Per the navigator's PLAN-APPROVED condition: the "expected" field set for
each response schema is derived by encoding a real, representative
production value with the real 'Data.Aeson.ToJSON' instances from
"Cardano.KERI.Indexer.Query.Types" and reading the resulting object's key
set — never a second hand-maintained string list living next to the
committed @docs\/assets\/swagger\/query-api.json@. A rename in either the
encoder or the committed schema (and nowhere else) must fail exactly one of
these comparisons; this is the executable half of T176-S1-10's field-drift
proof (see @evidence\/s1-contract-field-drift-red.txt@ for the captured red
run against the encoder side).
-}
module Cardano.KERI.Indexer.Query.SwaggerDriftSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyMaterial (..))
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..))
import Cardano.KERI.Indexer.Query.Types (
    BoardData (..),
    BoardListEntry (..),
    BoardListResponse (..),
    BoardResponse (..),
    CheckpointData (..),
    CheckpointResponse (..),
    Freshness (..),
    IdentityConsumer (..),
    IdentityHolding (..),
    IdentityLiveResponse (..),
    IdentityNotReady (..),
    IdentityRegistry (..),
    IdentityRelease (..),
    IdentityUnavailableResponse (..),
    ReadyResponse (..),
    UnavailableResponse (..),
    WatchabilityData (..),
    WatchabilityResponse (..),
 )
import Control.Monad ((>=>))
import Data.Aeson (ToJSON, Value (..), decodeFileStrict', object, toJSON, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.Foldable (toList)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
 )

spec :: Spec
spec = do
    groupedSpec
    driftSpec

driftSpec :: Spec
driftSpec = describe "docs/assets/swagger/query-api.json field-set drift (#176 PROVE-LIST 8)" $ do
    it "ReadyResponse of the registry mode matches components.schemas.ReadyResponse" $
        checkTopLevel "ReadyResponse" sampleReadyResponse{readyMaxTipLagSlots = Just 17}

    it "ReadyResponse of the manifest mode is that without its optional ceiling" $ do
        swagger <- loadSwagger
        declared <- schemaPropertyKeys swagger "ReadyResponse"
        actual <- encodedKeys sampleReadyResponse
        actual `shouldBe` Set.delete "max_tip_lag_slots" declared

    it "UnavailableResponse matches components.schemas.UnavailableResponse" $
        checkTopLevel "UnavailableResponse" sampleUnavailableResponse

    it "CheckpointResponse (top level) matches components.schemas.CheckpointResponse" $
        checkTopLevel "CheckpointResponse" sampleCheckpointResponse

    it "CheckpointData (nested) matches components.schemas.CheckpointData" $
        checkTopLevel "CheckpointData" sampleCheckpointData

    it "BoardResponse (top level) matches components.schemas.BoardResponse" $
        checkTopLevel "BoardResponse" sampleBoardResponse

    it "BoardData (nested) matches components.schemas.BoardData" $
        checkTopLevel "BoardData" sampleBoardData

    it "BoardListResponse (top level) matches components.schemas.BoardListResponse" $
        checkTopLevel "BoardListResponse" sampleBoardListResponse

    it "BoardListEntry (nested) matches components.schemas.BoardListEntry" $
        checkTopLevel "BoardListEntry" sampleBoardListEntry

    it "WatchabilityResponse (top level) matches components.schemas.WatchabilityResponse" $
        checkTopLevel "WatchabilityResponse" sampleWatchabilityResponse

    it "WatchabilityData (nested) matches components.schemas.WatchabilityData" $
        checkTopLevel "WatchabilityData" sampleWatchabilityData

    it "IdentityLiveResponse (top level) matches components.schemas.IdentityLiveResponse" $
        checkTopLevel "IdentityLiveResponse" sampleIdentityLiveResponse

    it "IdentityUnavailableResponse matches components.schemas.IdentityUnavailableResponse" $
        checkTopLevel "IdentityUnavailableResponse" sampleIdentityUnavailableResponse

    it "IdentityNotReady matches components.schemas.IdentityNotReadyResponse" $
        checkTopLevel "IdentityNotReadyResponse" (IdentityNotReady sampleUnavailableResponse 17 sampleIdentityRegistry sampleIdentityRelease)

    it "IdentityRegistry (nested) matches components.schemas.IdentityRegistry" $
        checkTopLevel "IdentityRegistry" sampleIdentityRegistry

    it "IdentityRelease (nested) matches components.schemas.IdentityRelease" $
        checkTopLevel "IdentityRelease" sampleIdentityRelease

    it "IdentityHolding (nested) matches components.schemas.IdentityHolding" $
        checkTopLevel "IdentityHolding" sampleIdentityHolding

    it "the key state of an IdentityHolding matches components.schemas.IdentityKeyState" $
        case toJSON sampleIdentityHolding of
            Object holding | Just keyState <- KeyMap.lookup "key_state" holding -> checkTopLevel "IdentityKeyState" keyState
            other -> expectationFailure ("no key_state in " <> show other)

    it "IdentityConsumer, evaluated, matches components.schemas.IdentityConsumerEvaluated" $
        checkTopLevel "IdentityConsumerEvaluated" (ConsumerEvaluated True [])

    it "IdentityConsumer, not evaluated, matches components.schemas.IdentityConsumerNotEvaluated" $
        checkTopLevel "IdentityConsumerNotEvaluated" (ConsumerNotEvaluated "why")

-- ---------------------------------------------------------------------------
-- The check

checkTopLevel :: (ToJSON a) => Text -> a -> IO ()
checkTopLevel schemaName sample = do
    swagger <- loadSwagger
    declared <- schemaPropertyKeys swagger schemaName
    actual <- encodedKeys sample
    actual `shouldBe` declared

encodedKeys :: (ToJSON a) => a -> IO (Set Text)
encodedKeys value = case toJSON value of
    Object obj -> pure (keySet obj)
    other -> expectationFailure ("not a JSON object: " <> show other) >> fail "not an object"

schemaPropertyKeys :: Value -> Text -> IO (Set Text)
schemaPropertyKeys swagger schemaName =
    case swagger of
        Object top -> case KeyMap.lookup "components" top of
            Just (Object components) -> case KeyMap.lookup "schemas" components of
                Just (Object schemas) -> case KeyMap.lookup (Key.fromText schemaName) schemas of
                    Just (Object schema) -> case KeyMap.lookup "properties" schema of
                        Just (Object props) -> pure (keySet props)
                        _ -> failMissing "properties"
                    _ -> failMissing ("components.schemas." <> schemaName)
                _ -> failMissing "components.schemas"
            _ -> failMissing "components"
        _ -> failMissing "top-level object"
  where
    failMissing :: Text -> IO a
    failMissing what = expectationFailure ("swagger missing " <> T.unpack what) >> fail "missing"

keySet :: KeyMap.KeyMap v -> Set Text
keySet = Set.fromList . map Key.toText . KeyMap.keys

loadSwagger :: IO Value
loadSwagger = do
    path <- getDataFileName "docs/assets/swagger/query-api.json"
    result <- decodeFileStrict' path
    case result of
        Just value -> pure value
        Nothing -> expectationFailure "swagger.json failed to parse" >> fail "parse"

-- ---------------------------------------------------------------------------
-- Representative production values

sampleFreshness :: Freshness
sampleFreshness = Freshness (Just 1) (Just 0)

sampleReadyResponse :: ReadyResponse
sampleReadyResponse =
    ReadyResponse
        { readyReady = True
        , readyFreshness = sampleFreshness
        , readyUpstream = "connected"
        , readyReason = Nothing
        , readyMaxTipLagSlots = Nothing
        }

sampleUnavailableResponse :: UnavailableResponse
sampleUnavailableResponse =
    UnavailableResponse
        { unavailableFreshness = sampleFreshness
        , unavailableUpstream = "disconnected"
        , unavailableReason = "upstream disconnected"
        }

sampleCheckpointData :: CheckpointData
sampleCheckpointData =
    CheckpointData
        { chkTxId = sampleBytes
        , chkOutputIndex = 0
        , chkSequence = 0
        , chkNativeSequence = 0
        , chkCurrentKeys = [sampleBytes]
        , chkCurrentThreshold = Unweighted 1
        , chkNextKeyDigests = [sampleBytes]
        , chkNextThreshold = Unweighted 1
        , chkWitnesses = [sampleBytes]
        , chkWitnessThreshold = 0
        }

sampleCheckpointResponse :: CheckpointResponse
sampleCheckpointResponse =
    CheckpointResponse
        { crAid = sampleBytes
        , crFreshness = sampleFreshness
        , crCheckpoint = Just sampleCheckpointData
        }

sampleBoardData :: BoardData
sampleBoardData =
    BoardData
        { bdAid = "sample"
        , bdScheme = "https"
        , bdUrl = "https://example.test/"
        , bdTxId = "00"
        , bdOutputIndex = 0
        , bdLovelace = 0
        , bdOwnerKeyHash = sampleBytes
        }

sampleBoardResponse :: BoardResponse
sampleBoardResponse =
    BoardResponse
        { brWitnessKey = sampleBytes
        , brFreshness = sampleFreshness
        , brBoard = Just sampleBoardData
        }

sampleBoardListEntry :: BoardListEntry
sampleBoardListEntry =
    BoardListEntry
        { bleWitnessKey = sampleBytes
        , bleBoard = sampleBoardData
        }

sampleBoardListResponse :: BoardListResponse
sampleBoardListResponse =
    BoardListResponse
        { blrFreshness = sampleFreshness
        , blrBoard = [sampleBoardListEntry]
        }

sampleWatchabilityData :: WatchabilityData
sampleWatchabilityData =
    WatchabilityData
        { wdCheckpointPresent = True
        , wdWitnessesDeclared = 1
        , wdWitnessesListed = 1
        , wdMissingWitnesses = []
        }

sampleWatchabilityResponse :: WatchabilityResponse
sampleWatchabilityResponse =
    WatchabilityResponse
        { wrAid = sampleBytes
        , wrFreshness = sampleFreshness
        , wrWatchability = sampleWatchabilityData
        }

sampleIdentityRegistry :: IdentityRegistry
sampleIdentityRegistry = IdentityRegistry sampleBytes sampleBytes sampleBytes 0

sampleIdentityRelease :: IdentityRelease
sampleIdentityRelease = IdentityRelease sampleBytes sampleBytes sampleBytes sampleBytes

sampleIdentityHolding :: IdentityHolding
sampleIdentityHolding =
    IdentityHolding
        { ihTxId = sampleBytes
        , ihOutputIndex = 0
        , ihSn = 0
        , ihEpoch = 0
        , ihPoisoned = False
        , ihFrozen = False
        , ihToppedUp = False
        , ihBornAt = 0
        , ihRefundAddress = sampleBytes
        , ihDeposit = 0
        , ihFreezeBond = 0
        , ihPool = 0
        , ihLovelace = 0
        , ihKeys = KeyMaterial [sampleBytes] (Unweighted 1) [sampleBytes] (Unweighted 1) [sampleBytes] 0
        }

sampleIdentityLiveResponse :: IdentityLiveResponse
sampleIdentityLiveResponse =
    IdentityLiveResponse
        { ilrAid = "sample"
        , ilrFreshness = sampleFreshness
        , ilrMaxTipLagSlots = 17
        , ilrBlockHash = sampleBytes
        , ilrRegistry = sampleIdentityRegistry
        , ilrRelease = sampleIdentityRelease
        , ilrHolding = sampleIdentityHolding
        , ilrConsumer = ConsumerEvaluated True []
        }

sampleIdentityUnavailableResponse :: IdentityUnavailableResponse
sampleIdentityUnavailableResponse = IdentityUnavailableResponse "sample" sampleFreshness 17 sampleBytes sampleIdentityRegistry sampleIdentityRelease "why"

sampleBytes :: ByteString
sampleBytes = "\NUL"

-- ---------------------------------------------------------------------------
-- The weight of a group of keys: the offered schema against the production encoder

-- | The part of the offered schema that describes one weight of a weighted threshold, found by name.
weightSchema :: Value -> IO (KeyMap.KeyMap Value)
weightSchema swagger = case descend ["components", "schemas", "Threshold"] swagger of
    Just (Object threshold)
        | Just (Array branches) <- KeyMap.lookup "oneOf" threshold
        , [_, weighted] <- toList branches ->
            case descend ["properties", "clauses", "items", "items"] weighted of
                Just (Object weight) -> pure weight
                other -> expectationFailure ("no weight schema in the weighted branch: " <> show other) >> fail "missing"
    other -> expectationFailure ("no Threshold schema with two branches: " <> show other) >> fail "missing"
  where
    descend path value = foldl (\acc key -> acc >>= field key) (Just value) path
    field key = \case
        Object obj -> KeyMap.lookup (Key.fromText key) obj
        _ -> Nothing

groupedSpec :: Spec
groupedSpec = describe "the weight of a group of keys in the offered schema" $ do
    let grouped = Weighted [[GroupWeight (1, 2) [(1, 3), (2, 3)], Weight 1 2]]
        flat = Weighted [[Weight 1 2, Weight 1 2]]
        -- the production encoding of a checkpoint, whose current threshold is the one given
        weightsOf threshold = case toJSON sampleCheckpointData{chkCurrentThreshold = threshold} of
            Object checkpoint
                | Just (Object encoded) <- KeyMap.lookup "current_threshold" checkpoint
                , Just (Array clauses) <- KeyMap.lookup "clauses" encoded
                , [Array clause] <- toList clauses ->
                    pure (toList clause)
            other -> expectationFailure ("no single clause in " <> show other) >> fail "shape"
        keysOf = \case
            Object obj -> pure (keySet obj)
            other -> expectationFailure ("a weight is not an object: " <> show other) >> fail "shape"
        propertiesOf schema = case KeyMap.lookup "properties" schema of
            Just (Object props) -> pure props
            _ -> expectationFailure "no properties" >> fail "missing"
    it "declares the members field of a group, and its encoded keys are exactly the declared ones" $ do
        swagger <- loadSwagger
        weight <- weightSchema swagger
        declared <- keySet <$> propertiesOf weight
        declared `shouldBe` Set.fromList ["numerator", "denominator", "members"]
        [group, key] <- weightsOf grouped
        keysOf group >>= (`shouldBe` declared)
        keysOf key >>= (`shouldBe` Set.fromList ["numerator", "denominator"])
    it "keeps members optional: only the numerator and the denominator are required" $ do
        weight <- loadSwagger >>= weightSchema
        KeyMap.lookup "required" weight `shouldBe` Just (toJSON ["numerator" :: Text, "denominator"])
    it "describes the members as a list of fractions, in key order, with a description of the group" $ do
        weight <- loadSwagger >>= weightSchema
        props <- propertiesOf weight
        case KeyMap.lookup "members" props of
            Just (Object members) -> do
                KeyMap.lookup "type" members `shouldBe` Just "array"
                [() | Just (String text) <- [KeyMap.lookup "description" members], "key order" `T.isInfixOf` text] `shouldBe` [()]
                case KeyMap.lookup "items" members of
                    Just (Object item) -> do
                        declared <- propertiesOf item
                        keySet declared `shouldBe` Set.fromList ["numerator", "denominator"]
                    other -> expectationFailure ("members have no item schema: " <> show other)
            other -> expectationFailure ("no members property: " <> show other)
    it "encodes the members in the order given, as the fractions of the schema" $ do
        [group, _] <- weightsOf grouped
        case group of
            Object obj -> KeyMap.lookup "members" obj `shouldBe` Just (toJSON [object ["numerator" .= (1 :: Integer), "denominator" .= (3 :: Integer)], object ["numerator" .= (2 :: Integer), "denominator" .= (3 :: Integer)]])
            other -> expectationFailure ("not an object: " <> show other)
    it "encodes a flat weight as before: the numerator and the denominator, and no members" $ do
        weights <- weightsOf flat
        mapM_ (keysOf >=> (`shouldBe` Set.fromList ["numerator", "denominator"])) weights
