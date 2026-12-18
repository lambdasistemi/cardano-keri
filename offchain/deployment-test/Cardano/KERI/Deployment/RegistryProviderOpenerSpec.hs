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
import Cardano.KERI.Deployment.Registry.Chain (Observation (..), RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (ProviderParts (..), acquireLatest, providerRegistryRuntime)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec (recordedDirectory, replayed, walletAddress)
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
import Control.Exception (SomeException, try)
import Data.Aeson (Value (..), eitherDecodeStrict', encode)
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
                }
        , partSign = \tx -> noted ref "sign" >> pure (Right tx)
        , partClock = noted ref "clock" >> pure 1_700_000_009_000
        , partWindow = noted ref "window" >> pure (EndAt (SlotNo 9_999))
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
        signed <- trSign (rtTransactions runtime) firstTx
        either (const False) (== firstTx) signed `shouldBe` True
        afterwards ["sign"]
        end <- rtValidityEnd runtime
        end `shouldBe` EndAt (SlotNo 9_999)
        afterwards ["window"]

-- ---------------------------------------------------------------------
-- The provider the settings name, over a loopback service
-- ---------------------------------------------------------------------

-- | The settings of a provider at a service: the preprod network by default.
settingsAt :: Text -> Maybe FilePath -> Word32 -> ProviderSettings
settingsAt base token magic =
    ProviderSettings
        { providerUrl = T.unpack base
        , providerMagic = magic
        , providerTokenFile = token
        , providerTimeDirectory = Nothing
        }

{- | The outputs at the recorded wallet's address, read through a session of the provider the settings name: the provider
that could not be built is its reason in words, and a read that failed is the failure shown.
-}
readWalletThrough :: ProviderSettings -> IO (Either String Int)
readWalletThrough settings = do
    built <-
        try @SomeException $
            withRegistryProvider settings $ \ledger ->
                readUtxosAt (sessionReads (acquireLatest ledger (Ledger.Network (providerMagic settings))) (pure 0)) (snd walletAddress)
    pure $ case built of
        Left failure -> Left ("raised: " <> show failure)
        Right (Left refusal) -> Left ("provider-not-built: " <> T.unpack refusal)
        Right (Right found) -> Right (length found)

openerSpec :: Spec
openerSpec = describe "the provider the settings name, over a loopback service that answers from the preprod recordings" $ do
    it "sends the token the file holds with every request, and the answer it reads is the wallet's fifteen outputs" $
        withSystemTempDirectory "provider-opener" $ \scratch -> do
            fixtures <- recorded
            let tokenFile = scratch </> "token"
                token = "test-token-0123456789abcdef-0123456789abcdef"
            writeFile tokenFile (token <> "\n")
            withFakeService (replayed fixtures) $ \base seen -> do
                outcome <- readWalletThrough (settingsAt base (Just tokenFile) 1)
                outcome `shouldBe` Right 15
                requests <- seen
                length requests `shouldSatisfy` (>= 1)
                [lookup "authorization" (seenHeaders request) | request <- requests]
                    `shouldBe` replicate (length requests) (Just (T.pack ("Bearer " <> token)))
                show (settingsAt base (Just tokenFile) 1) `shouldSatisfy` (not . (token `isInfixOf`))
    it "sends no authorization at all when no token file is named" $ do
        fixtures <- recorded
        withFakeService (replayed fixtures) $ \base seen -> do
            outcome <- readWalletThrough (settingsAt base Nothing 1)
            outcome `shouldBe` Right 15
            requests <- seen
            [lookup "authorization" (seenHeaders request) | request <- requests] `shouldBe` replicate (length requests) Nothing
    it "is refused before any request when the token file cannot be read, and the refusal does not name the file" $
        withSystemTempDirectory "provider-opener" $ \scratch ->
            withFakeService (\_ _ -> respond 200 [] "[]") $ \base seen -> do
                let missing = scratch </> "no-token-here"
                outcome <- readWalletThrough (settingsAt base (Just missing) 1)
                case outcome of
                    Left said -> said `shouldSatisfy` (not . ("no-token-here" `isInfixOf`))
                    Right _ -> expectationFailure "the provider was built without its token"
                seen >>= (`shouldBe` []) . map seenPath
    it "is refused for a network whose time is not pinned and for which no directory of the time is given, and nothing is submitted" $
        withFakeService (\_ _ -> respond 200 [] "[]") $ \base seen -> do
            outcome <- readWalletThrough (settingsAt base Nothing 42)
            outcome `shouldSatisfy` either (const True) (const False)
            paths <- map seenPath <$> seen
            paths `shouldSatisfy` all (`elem` ["/address_utxos", "/tip", "/cli_protocol_params"])
    describe "an address page the service marks as partial" $ do
        it "is not read as the whole of the wallet when it answers with the status 206" $ do
            fixtures <- recorded
            partialAddressPage fixtures (\rows -> (206, [], encode rows))
        it "is not read as the whole of the wallet when its range says more rows exist than arrived" $ do
            fixtures <- recorded
            partialAddressPage fixtures (\rows -> (200, [("content-range", "0-0/" <> T.pack (show (length rows + 1)))], encode rows))
  where
    recorded = recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
    -- the wallet's page, as recorded, but sent as the shape says
    partialAddressPage fixtures shape = do
        rows <- walletRows fixtures
        let scene :: Scene
            scene seen count
                | seenPath seen == "/address_utxos" =
                    let (status, headers, body) = shape rows
                     in respond status headers (BSL.toStrict body)
                | otherwise = replayed fixtures seen count
        withFakeService scene $ \base _ -> do
            outcome <- timeout 60_000_000 (readWalletThrough (settingsAt base Nothing 1))
            case outcome of
                Nothing -> expectationFailure "the read did not finish"
                Just (Left _) -> pure ()
                Just (Right found) -> expectationFailure ("a partial page was read as whole: " <> show found <> " outputs")

-- | The rows of the recorded wallet page, as the service sent them.
walletRows :: [Fixture] -> IO [Value]
walletRows fixtures =
    case [answerBody (fixtureAnswer f) | f <- fixtures, fixturePath (fixtureRequest f) == "/address_utxos"] of
        body : _ -> case eitherDecodeStrict' body of
            Right (Array rows) -> pure (toList rows)
            Right other -> fail ("the recorded page is not rows: " <> show other)
            Left why -> fail why
        [] -> fail "the recording holds no address page"
