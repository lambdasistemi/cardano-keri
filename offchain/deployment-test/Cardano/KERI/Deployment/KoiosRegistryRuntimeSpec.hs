{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.KoiosRegistryRuntimeSpec
Description : the Koios instance of the registry runtime routes every call to its own part and says what the handoff and the settlement came to

The instance is assembled from parts: the reads, a signer, a handoff, a
settlement and a report. Each field of the runtime must reach its own part and
no other, a handoff that may have reached the provider must reach the command
as an exception whose text is the handoff's own report, and a transaction is
observed under the signed bytes that were handed over. The instance built from
an access is run over a loopback stand-in for the service: its token is a file
this test writes and is sent by the transport, never shown. Expected bytes and
ids are obtained from the ledger at run time; nothing here reads a real token.
-}
module Cardano.KERI.Deployment.KoiosRegistryRuntimeSpec (spec) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN, genKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (
    KoiosAccess (..),
    KoiosOpened (..),
    KoiosParts (..),
    KoiosStartFailure (..),
    koiosRegistryRuntime,
    openKoios,
 )
import Cardano.KERI.Deployment.Koios.Runtime (KoiosFailure (..), KoiosReads (..))
import Cardano.KERI.Deployment.KoiosStandIn (Reply (..), Seen (..), answering, withStandIn)
import Cardano.KERI.Deployment.Registry.Chain (Observation (..), RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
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
import Data.ByteString qualified as BS
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((&), (.~))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (ReadFailure (..))
import Singular.Registry.Signing (SignedTx, signTx, signedTx)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

spec :: Spec
spec = describe "the Koios instance of the registry runtime" $ do
    routingSpec
    openedSpec

-- ---------------------------------------------------------------------
-- Material, obtained from the ledger
-- ---------------------------------------------------------------------

testKey :: SignKeyDSIGN Ed25519DSIGN
testKey = genKeyDSIGN (mkSeedFromBytes (BS.replicate 32 9))

-- | A transaction signed once; the fee tells two of them apart.
signedWithFee :: Integer -> SignedTx
signedWithFee fee =
    signTx testKey (mkBasicTx (mkBasicTxBody & feeTxBodyL .~ Coin fee) :: ConwayTx)

firstTx :: ConwayTx
firstTx = signedTx (signedWithFee 170_000)

txIdOfByte :: Int -> TxId
txIdOfByte b = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 (fromIntegral b)))))

-- | What the parts did, in order.
type Log = IORef [String]

noted :: Log -> String -> IO ()
noted ref label = modifyIORef' ref (<> [label])

-- ---------------------------------------------------------------------
-- A runtime over scripted parts
-- ---------------------------------------------------------------------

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

reference :: Int -> Integer -> TxIn
reference b ix = TxIn (txIdOfByte b) (TxIx (fromInteger ix))

sentinelEvaluation :: EvaluateTxResult ConwayEra
sentinelEvaluation = Map.fromList [(ConwaySpending (AsIx 3), Right (ExUnits 5 6))]

-- | Parts that note which one was called, and answer a sentinel of their own.
scripted :: Log -> KoiosParts
scripted ref =
    KoiosParts
        { partReads =
            KoiosReads
                { readUtxosAt = \address -> do
                    noted ref "reads:utxos-at"
                    pure [(reference 1 0, mkBasicTxOut address (MaryValue (Coin 11_000_000) (MultiAsset Map.empty)))]
                , readOutputs = \wanted -> do
                    noted ref ("reads:outputs " <> show (Set.size wanted))
                    pure (Map.fromList [(r, mkBasicTxOut walletAddress (MaryValue (Coin 3_000_000) (MultiAsset Map.empty))) | r <- Set.toList wanted])
                , readProtocolParameters = noted ref "reads:parameters" >> pure sentinelParameters
                , readObservation = noted ref "reads:observation" >> pure sentinelObservation
                , readEvaluation = \_ -> noted ref "reads:evaluation" >> pure sentinelEvaluation
                }
        , partSign = \tx -> noted ref "sign" >> pure (Right tx)
        , partClock = noted ref "clock" >> pure 1_700_000_009_000
        , partWindow = pure EndNotSet
        }

routingSpec :: Spec
routingSpec = describe "every field of the runtime" $ do
    it "reaches the part that reads it and no other, and answers what that part answered" $ do
        ref <- newIORef []
        runtime <- koiosRegistryRuntime (scripted ref)
        rtNetwork runtime `shouldBe` Testnet
        found <- rtUtxosAt runtime walletAddress
        map fst found `shouldBe` [reference 1 0]
        readIORef ref >>= (`shouldBe` ["reads:utxos-at"])
        writeIORef ref []
        held <- rtOutputs runtime (Set.fromList [reference 2 0, reference 3 1])
        Map.keys held `shouldBe` [reference 2 0, reference 3 1]
        readIORef ref >>= (`shouldBe` ["reads:outputs 2"])
        writeIORef ref []
        observed <- rtObserve runtime
        observed `shouldBe` sentinelObservation
        readIORef ref >>= (`shouldBe` ["reads:observation"])
        writeIORef ref []
        now <- rtNowMs runtime
        now `shouldBe` 1_700_000_009_000
        readIORef ref >>= (`shouldBe` ["clock"])
        writeIORef ref []
        parameters <- trQueryProtocolParams (rtTransactions runtime)
        parameters `shouldBe` sentinelParameters
        readIORef ref >>= (`shouldBe` ["reads:parameters"])
        writeIORef ref []
        evaluated <- trEvaluate (rtTransactions runtime) firstTx
        Map.keys evaluated `shouldBe` Map.keys sentinelEvaluation
        readIORef ref >>= (`shouldBe` ["reads:evaluation"])
        writeIORef ref []
        signed <- trSign (rtTransactions runtime) firstTx
        signed `shouldBe` Right firstTx
        readIORef ref >>= (`shouldBe` ["sign"])

-- ---------------------------------------------------------------------
-- The instance built from an access, over a loopback stand-in
-- ---------------------------------------------------------------------

-- | An answer of no rows that states its total, as the service does.
emptyPage :: Reply
emptyPage = Reply 0 200 [("Content-Range", "*/0")] "[]" False

-- | The runtime of an access, as the commands open it.
openKoiosRuntime :: KoiosAccess -> IO (Either KoiosStartFailure RegistryRuntime)
openKoiosRuntime access = fmap openedRuntime <$> openKoios (pure []) access

accessAt :: Text -> Maybe FilePath -> KoiosAccess
accessAt url token =
    KoiosAccess
        { koiosUrl = url
        , koiosTokenFile = token
        , koiosNetworkMagic = 1
        , koiosFundingAddress = "addr_test1unused"
        , koiosSigningKey = SignerKeyFile "no-key.skey"
        , koiosNetworkTime = Nothing
        }

openedSpec :: Spec
openedSpec = describe "the instance built from an access" $ do
    it "reads over the transport with the token the transport reads from its file, and shows it nowhere" $
        withSystemTempDirectory "koios-registry-runtime" $ \scratch ->
            withStandIn (\_ _ -> emptyPage) $ \url seen -> do
                let tokenFile = scratch <> "/token"
                    token = "test-token-0123456789abcdef-0123456789abcdef"
                    access = accessAt url (Just tokenFile)
                writeFile tokenFile (token <> "\n")
                opened <- openKoiosRuntime access
                runtime <- either (fail . show) pure opened
                found <- rtUtxosAt runtime walletAddress
                found `shouldBe` []
                requests <- seen
                length requests `shouldSatisfy` (>= 1)
                [lookup "authorization" (seenHeaders request) | request <- requests]
                    `shouldBe` replicate (length requests) (Just (T.pack ("Bearer " <> token)))
                show access `shouldSatisfy` (not . (token `isInfixOf`))

    it "is refused by name, before any request, for a network whose time is not pinned" $
        withStandIn (\_ _ -> answering 200 "[]") $ \url seen -> do
            opened <- openKoiosRuntime ((accessAt url Nothing){koiosNetworkMagic = 42})
            case opened of
                Left (NetworkNotPinned 42) -> pure ()
                Left other -> expectationFailure ("another refusal: " <> show other)
                Right _ -> expectationFailure "the instance was built for a network whose time is not pinned"
            requests <- seen
            length requests `shouldBe` 0

    it "is refused by name, before any request, when the token file cannot be read" $
        withSystemTempDirectory "koios-registry-runtime" $ \scratch ->
            withStandIn (\_ _ -> answering 200 "[]") $ \url seen -> do
                opened <- openKoiosRuntime (accessAt url (Just (scratch <> "/no-token-here")))
                case opened of
                    Left (TokenUnreadable message) -> T.unpack message `shouldSatisfy` ("no-token-here" `isInfixOf`)
                    Left other -> expectationFailure ("another refusal: " <> show other)
                    Right _ -> expectationFailure "the instance was built without its token"
                requests <- seen
                length requests `shouldBe` 0

    it "reads an answer the service marks as partial as a named failure, not as a whole one" $
        withStandIn (\_ _ -> answering 206 "[]") $ \url _ -> do
            runtime <- openKoiosRuntime (accessAt url Nothing) >>= either (fail . show) pure
            outcome <- try @KoiosFailure (rtUtxosAt runtime walletAddress)
            case outcome of
                Left (ProviderReadFailed (BackendReadFailure said)) | "CallAddressUtxos" `isInfixOf` T.unpack said && "IncompletePage" `isInfixOf` T.unpack said -> pure ()
                Left other -> expectationFailure ("another failure: " <> show other)
                Right found -> expectationFailure ("a partial answer was read as whole: " <> show (length found))
