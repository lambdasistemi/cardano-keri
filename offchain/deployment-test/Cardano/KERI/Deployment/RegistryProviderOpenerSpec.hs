{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderOpenerSpec
Description : the registry runtime routes every call to its own part, and the provider the settings name is observed at its own wire

The runtime is assembled from parts: the reads, a signer, a clock and the window. Each
field of the runtime must reach its own part and no other. The provider the settings name
is then built for real, over a loopback service that answers from the preprod recordings
and counts the requests it receives: its token is a file this test writes and is sent with
every request, a provider that cannot be built asks the service nothing, and an answer the
service marks as partial is refused rather than read as whole.
-}
module Cardano.KERI.Deployment.RegistryProviderOpenerSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), Observation (..), RegistryRuntime (..), TimeReached (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (ProviderParts (..), acquireLatest, providerRegistryRuntime)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionFailure (..), SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec (recordedDirectory, recordedTipStart, replayed, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.PParams (ppTxFeeFixedL)
import Cardano.Ledger.Api.Tx (mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, mkBasicTxBody)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams, emptyPParams)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult, SlotNo (..))
import Control.Exception (try)
import Data.Aeson (Value (..), decodeStrict', eitherDecodeStrict', encode)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word32)
import Lens.Micro ((&), (.~))
import Singular.Registry.LedgerProvider (ReadFailure (..))
import Singular.Registry.LedgerProvider qualified as Ledger (Network (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Testing.FakeService (Scene, Seen (..), respond, withFakeService)
import Singular.Testing.Recorded (Answer (..), Fixture (..), FixtureRequest (..), FixtureSet (..), loadFixtureSet)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)
import Test.Hspec

spec :: Spec
spec = describe "the registry runtime and the provider the settings name" $ do
    routingSpec
    openerSpec

-- ---------------------------------------------------------------------
-- A runtime over scripted parts
-- ---------------------------------------------------------------------

-- | What the parts did, in order.
type Log = IORef [String]

noted :: Log -> String -> IO ()
noted ref label = modifyIORef' ref (<> [label])

-- | A transaction that tells itself apart by its fee.
firstTx :: ConwayTx
firstTx = mkBasicTx (mkBasicTxBody & feeTxBodyL .~ Coin 170_000)

reference :: Int -> Integer -> TxIn
reference b ix = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 (fromIntegral b)))))) (TxIx (fromInteger ix))

sentinelParameters :: PParams ConwayEra
sentinelParameters = emptyPParams & ppTxFeeFixedL .~ Coin 123_456

sentinelObservation :: Observation
sentinelObservation =
    Observation
        { obsTipSlot = SlotNo 7_001
        , obsTipStartMs = 1_700_000_007_000
        , obsSlotLengthMs = 1_000
        , obsClockMs = 1_700_000_007_250
        , obsHorizonSlot = SlotNo 9_000
        }

sentinelEvaluation :: EvaluateTxResult ConwayEra
sentinelEvaluation = Map.fromList [(ConwaySpending (AsIx 3), Right (ExUnits 5 6))]

-- | Parts that note which one was called, and answer a sentinel of their own.
scripted :: Log -> ProviderParts
scripted ref =
    ProviderParts
        { partReads =
            SessionReads
                { readUtxosAt = \_ -> do
                    noted ref "reads:utxos-at"
                    pure [(reference 1 0, mkBasicTxOut (snd walletAddress) (MaryValue (Coin 11_000_000) (MultiAsset Map.empty)))]
                , readOutputs = \wanted -> do
                    noted ref ("reads:outputs " <> show (Set.size wanted))
                    pure (Map.fromList [(r, mkBasicTxOut (snd walletAddress) (MaryValue (Coin 3_000_000) (MultiAsset Map.empty))) | r <- Set.toList wanted])
                , readProtocolParameters = noted ref "reads:parameters" >> pure sentinelParameters
                , readObservation = noted ref "reads:observation" >> pure sentinelObservation
                , readEvaluation = \_ -> noted ref "reads:evaluation" >> pure sentinelEvaluation
                , readForeseen = \_ _ -> noted ref "reads:foreseen" >> pure sentinelEvaluation
                }
        , partSign = \tx -> noted ref "sign" >> pure (Right tx)
        , partClock = noted ref "clock" >> pure 1_700_000_009_000
        , partWindow = noted ref "window" >> pure (EndAt (SlotNo 9_999))
        , partBodyLife = noted ref "body-life" >> pure (Just 4_321)
        , partWindowWithin = \width -> noted ref ("window-within " <> show width) >> pure (Just (BodyWindow (SlotNo 1) (SlotNo 2) 3_000))
        , partReached = \time -> noted ref ("reached " <> show time) >> pure (ReachedFrom (SlotNo 7))
        }

routingSpec :: Spec
routingSpec = describe "every field of the runtime" $ do
    it "reaches the part that reads it and no other, and answers what that part answered" $ do
        ref <- newIORef []
        runtime <- providerRegistryRuntime (scripted ref)
        let afterwards expected = readIORef ref >>= (`shouldBe` expected) >> writeIORef ref []
        rtNetwork runtime `shouldBe` Testnet
        found <- rtUtxosAt runtime (snd walletAddress)
        map fst found `shouldBe` [reference 1 0]
        afterwards ["reads:utxos-at"]
        held <- rtOutputs runtime (Set.fromList [reference 2 0, reference 3 1])
        Map.keys held `shouldBe` [reference 2 0, reference 3 1]
        afterwards ["reads:outputs 2"]
        observed <- rtObserve runtime
        observed `shouldBe` sentinelObservation
        afterwards ["reads:observation"]
        now <- rtNowMs runtime
        now `shouldBe` 1_700_000_009_000
        afterwards ["clock"]
        parameters <- trQueryProtocolParams (rtTransactions runtime)
        parameters `shouldBe` sentinelParameters
        afterwards ["reads:parameters"]
        evaluated <- trEvaluate (rtTransactions runtime) firstTx
        Map.keys evaluated `shouldBe` Map.keys sentinelEvaluation
        afterwards ["reads:evaluation"]
        foreseen <- trForesee (rtTransactions runtime) [] firstTx
        Map.keys foreseen `shouldBe` Map.keys sentinelEvaluation
        afterwards ["reads:foreseen"]
        signed <- trSign (rtTransactions runtime) firstTx
        either (const False) (== firstTx) signed `shouldBe` True
        afterwards ["sign"]
        end <- rtValidityEnd runtime
        end `shouldBe` EndAt (SlotNo 9_999)
        afterwards ["window"]
        within <- rtWindowWithin runtime 40_000
        within `shouldBe` Just (BodyWindow (SlotNo 1) (SlotNo 2) 3_000)
        afterwards ["window-within 40000"]
        reached <- rtReached runtime 1_234
        reached `shouldBe` ReachedFrom (SlotNo 7)
        afterwards ["reached 1234"]
        life <- rtBodyLife runtime
        life `shouldBe` Just 4_321
        afterwards ["body-life"]

-- ---------------------------------------------------------------------
-- The provider the settings name, over a loopback service
-- ---------------------------------------------------------------------

-- | The settings of a provider at a service: the preprod network by default.
settingsAt :: Text -> Maybe FilePath -> Word32 -> ProviderSettings
settingsAt base token magic =
    ProviderSettings
        { providerUrl = addressOf (T.unpack base)
        , providerMagic = magic
        , providerTokenFile = token
        , providerTimeDirectory = Nothing
        }

-- | What a read through the provider the settings name came to.
data Outcome a
    = -- | the provider was not built, for this reason
      NotBuilt Text
    | -- | a read stopped with the failure the session names; any other exception, a timeout included, is not an outcome and fails the test
      Raised SessionFailure
    | -- | the read gave this
      Read a
    deriving stock (Eq, Show)

{- | A read through a session of the provider the settings name, its answers to an address query checked against the address, as the
commands read.
-}
readThrough :: ProviderSettings -> (SessionReads -> IO a) -> IO (Outcome a)
readThrough settings act = do
    built <-
        withRegistryProvider settings $ \ledger ->
            try @SessionFailure $
                act (sessionReads (acquireLatest ledger (Ledger.Network (providerMagic settings))) (pure recordedTipStart))
    pure $ case built of
        Left refusal -> NotBuilt refusal
        Right (Left failure) -> Raised failure
        Right (Right found) -> Read found

-- | The number of outputs at the recorded wallet's address.
walletOutputsThrough :: ProviderSettings -> IO (Outcome Int)
walletOutputsThrough settings = readThrough settings (fmap length . (`readUtxosAt` snd walletAddress))

-- | The observation of the tip.
observationThrough :: ProviderSettings -> IO (Outcome Observation)
observationThrough settings = readThrough settings readObservation

openerSpec :: Spec
openerSpec = describe "the provider the settings name, over a loopback service that answers from the preprod recordings" $ do
    it "sends the token the file holds with every request, and the answer it reads is the wallet's fifteen outputs" $
        withSystemTempDirectory "provider-opener" $ \scratch -> do
            fixtures <- recorded
            let tokenFile = scratch </> "token"
                token = "test-token-0123456789abcdef-0123456789abcdef"
            writeFile tokenFile (token <> "\n")
            withFakeService (replayed fixtures) $ \base seen -> do
                outcome <- walletOutputsThrough (settingsAt base (Just tokenFile) 1)
                outcome `shouldBe` Read 15
                requests <- seen
                length requests `shouldSatisfy` (>= 1)
                [lookup "authorization" (seenHeaders request) | request <- requests]
                    `shouldBe` replicate (length requests) (Just (T.pack ("Bearer " <> token)))
                show (settingsAt base (Just tokenFile) 1) `shouldSatisfy` (not . (token `isInfixOf`))
    it "sends no authorization at all when no token file is named" $ do
        fixtures <- recorded
        withFakeService (replayed fixtures) $ \base seen -> do
            outcome <- walletOutputsThrough (settingsAt base Nothing 1)
            outcome `shouldBe` Read 15
            requests <- seen
            [lookup "authorization" (seenHeaders request) | request <- requests] `shouldBe` replicate (length requests) Nothing
    it "is refused before any request when the token file cannot be read, and the refusal does not name the file" $
        withSystemTempDirectory "provider-opener" $ \scratch ->
            withFakeService (\_ _ -> respond 200 [] "[]") $ \base seen -> do
                let missing = scratch </> "no-token-here"
                outcome <- walletOutputsThrough (settingsAt base (Just missing) 1)
                case outcome of
                    NotBuilt said -> T.unpack said `shouldSatisfy` (not . ("no-token-here" `isInfixOf`))
                    other -> expectationFailure ("the provider was built without its token: " <> show other)
                seen >>= (`shouldBe` []) . map seenPath
    describe "a network whose time is not pinned, with no directory of the time given" $ do
        it "reads the tip's observation where the time is pinned, over the same service" $ do
            fixtures <- recorded
            withFakeService (replayed fixtures) $ \base _ -> do
                outcome <- observationThrough (settingsAt base Nothing 1)
                case outcome of
                    Read observed -> obsTipStartMs observed `shouldBe` recordedTipStart
                    other -> expectationFailure ("the pinned network was not read: " <> show other)
        it "is refused by the missing network time, and nothing is asked of the service that is not a read" $ do
            fixtures <- recorded
            withFakeService (replayed fixtures) $ \base seen -> do
                outcome <- observationThrough (settingsAt base Nothing 42)
                case outcome of
                    Raised failure -> failure `shouldSatisfy` namesTheNetworkTime
                    other -> expectationFailure ("the refusal is not the network time's: " <> show other)
                paths <- map seenPath <$> seen
                paths `shouldSatisfy` all (`elem` ["/address_utxos", "/tip", "/cli_protocol_params"])
    describe "an address page the service marks as partial" $ do
        it "is refused by name when the page says two rows exist and carries one: the status 200" $
            incompletePage (200, [("content-range", "0-0/2")])
        it "is refused by name when the page says two rows exist and carries one: the status 206" $
            incompletePage (206, [("content-range", "0-0/2")])
        it "is read when the same row is announced as the only one: the control of the two refusals" $ do
            outcome <- onePageOf (200, [("content-range", "0-0/1")])
            outcome `shouldBe` Just (Read 1)
  where
    recorded = recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
    -- one plain row of the wallet's page, as recorded, sent with the status and headers given
    onePageOf (status, headers) = do
        fixtures <- recorded
        rows <- walletRows fixtures
        let known = recordedTransactions fixtures
            one = take 1 [row | row <- rows, plain row, maybe False (`elem` map fst known) (rowHash row)]
            scene :: Scene
            scene seen count
                | seenPath seen == "/address_utxos" = respond status (("content-type", "application/json") : headers) (BSL.toStrict (encode one))
                | seenPath seen == "/tx_cbor" = respond 200 [("content-type", "application/json")] (BSL.toStrict (encode [row | (hash, row) <- known, hash `elem` requestedHashes seen]))
                | otherwise = replayed fixtures seen count
        length one `shouldBe` 1
        withFakeService scene $ \base _ -> timeout 60_000_000 (walletOutputsThrough (settingsAt base Nothing 1))
    incompletePage shape = do
        outcome <- onePageOf shape
        case outcome of
            Nothing -> expectationFailure "the read did not finish"
            Just (Raised failure) -> failure `shouldSatisfy` namesTheMissingRow
            Just other -> expectationFailure ("a partial page was not refused as such: " <> show other)

{- | The refusal Singular names for a read the provider cannot give: a page that announces two rows and carries one. The provider
withholds the service's own words, so the control is the same row announced as the only one, which is read.
-}
namesTheMissingRow :: SessionFailure -> Bool
namesTheMissingRow = \case
    ProviderReadFailed (ProviderUnavailable _) -> True
    _ -> False

-- | The failure that says the network time is missing, in Singular's terms.
namesTheNetworkTime :: SessionFailure -> Bool
namesTheNetworkTime = \case
    NetworkTimeRefused _ -> True
    ProviderReadFailed (NetworkTimeRefusal _) -> True
    _ -> False

-- | The transactions the recording holds the bytes of, each under its hash.
recordedTransactions :: [Fixture] -> [(Text, Value)]
recordedTransactions fixtures =
    [ (hash, row)
    | f <- fixtures
    , fixturePath (fixtureRequest f) == "/tx_cbor"
    , Right (Array rows) <- [eitherDecodeStrict' (answerBody (fixtureAnswer f))]
    , row <- toList rows
    , Just hash <- [rowHash row]
    ]

-- | The hashes a request for transactions names.
requestedHashes :: Seen -> [Text]
requestedHashes seen = case decodeStrict' (seenBody seen) of
    Just (Object o) | Just (Array hashes) <- KeyMap.lookup "_tx_hashes" o -> [h | String h <- toList hashes]
    _ -> []

-- | The hash of the transaction of a row.
rowHash :: Value -> Maybe Text
rowHash = \case
    Object o | Just (String h) <- KeyMap.lookup "tx_hash" o -> Just h
    _ -> Nothing

-- | A row that carries no reference script, so that a page of it asks the service nothing else.
plain :: Value -> Bool
plain = \case
    Object row -> maybe True (== Null) (KeyMap.lookup "reference_script" row)
    _ -> False

-- | The rows of the recorded wallet page, as the service sent them.
walletRows :: [Fixture] -> IO [Value]
walletRows fixtures =
    case [answerBody (fixtureAnswer f) | f <- fixtures, fixturePath (fixtureRequest f) == "/address_utxos"] of
        body : _ -> case eitherDecodeStrict' body of
            Right (Array rows) -> pure (toList rows)
            Right other -> fail ("the recorded page is not rows: " <> show other)
            Left why -> fail why
        [] -> fail "the recording holds no address page"
