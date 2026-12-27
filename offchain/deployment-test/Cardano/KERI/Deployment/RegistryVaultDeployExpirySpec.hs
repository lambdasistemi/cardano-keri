{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryVaultDeployExpirySpec
Description : a deploy signed from a vault, run as the packaged command runs it, is refused at a tip too near the end of an epoch

The command is the one the package runs, with its own write: the vault is a real file opened by its passphrase, the provider is
a loopback service at the test's tip, and nothing here says how the run is staged.
-}
module Cardano.KERI.Deployment.RegistryVaultDeployExpirySpec (spec, From (..), deployAnswering, recordedProvider, deployThrough) where

import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..), runRegistryDeploy)
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec (recordedDirectory)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf, testKeyFile)
import Cardano.KERI.Deployment.RegistryValidityEndSpec (devnet500)
import Cardano.KERI.Deployment.RegistryVaultSpec (descriptorHolding, keyA, rightPassphrase, sealed, vaultFileIn, withVariable)
import Cardano.KERI.Deployment.TestNetworkTime (testNetworkTime, writeTimeSource)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Api.Tx (mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Monad (forM_)
import Data.Aeson (Value (..), decodeStrict', encode, object, toJSON, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.Foldable (toList)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((&), (.~))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.NetworkTime (slotStartMs)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Testing.FakeService (Scene, Seen (..), respond, withFakeService)
import Singular.Testing.Recorded (Answer (..), Fixture (..), FixtureRequest (..), FixtureSet (..), loadFixtureSet)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

spec :: Spec
spec = describe "registry deploy signed from a vault, run as the packaged command runs it, near the end of an epoch of 500 slots" $ do
    forM_ [336, 341] $ \phase ->
        it ("is refused at slot " <> show (phase :: Integer) <> " of the epoch, before anything is built, saying what the run of 10 needs") $ do
            (code, out, asked) <- deployAt Vault phase
            out `shouldSatisfy` ("window-too-short" `isInfixOf`)
            code `shouldBe` exitCodeOf ClientRefusal
            out `shouldSatisfy` ("this run of 10 transactions needs 25 s" `isInfixOf`)
            -- nothing was built (a staged build asks for the outputs of the body it holds) and nothing was sent
            asked `shouldSatisfy` notElem "/utxo_info"
            asked `shouldSatisfy` notElem "/submittx"
    it "is not refused for its window at slot 249, where its bodies live the 25 s it needs, the control" $ do
        (_, out, asked) <- deployAt Vault 249
        out `shouldNotSatisfy` ("window-too-short" `isInfixOf`)
        -- the run went on to build, and asked for the outputs of the body it holds: its window was judged and passed
        (out, asked) `shouldSatisfy` (elem "/utxo_info" . snd)
    it "is not refused for its window at slot 341 from a key file, which sends each body as it is built, the control" $ do
        (_, out, asked) <- deployAt KeyFile 341
        out `shouldNotSatisfy` ("window-too-short" `isInfixOf`)
        (out, asked) `shouldSatisfy` (elem "/submittx" . snd)

-- | Where the run signs from.
data From = Vault | KeyFile

-- | The deploy the package runs, at a tip this many slots into an epoch: its exit, what it printed and the paths it asked the provider for.
deployAt :: From -> Integer -> IO (ExitCode, String, [T.Text])
deployAt = deployAnswering Nothing

-- | The same run against a provider that answers a submission with the status and body given.
deployAnswering :: Maybe (Int, ByteString) -> From -> Integer -> IO (ExitCode, String, [T.Text])
deployAnswering submission from phase = do
    made <- newIORef []
    (shape, recorded) <- recordedProvider made phase
    -- a run that is answered at submission is also told which of its wallet's outputs are unspent, which the sender asks first
    let answering seen state = case (submission, seenPath seen) of
            (Just (status, body), "/submittx") -> respond status [("content-type", "application/json")] body
            (Just _, "/utxo_info") -> readIORef made >>= \known -> unspent shape known seen state
            (Just _, "/genesis") -> respond 200 [("content-type", "application/json")] (BL.toStrict (encode [object ["networkmagic" .= (42 :: Int)]]))
            -- none of the transactions asked about is on the chain
            (Just _, "/tx_status") -> respond 200 [("content-type", "application/json"), ("content-range", "0-0/1")] (BL.toStrict (encode (confirmations (seenBody seen))))
            _ -> recorded seen state
    withSystemTempDirectory "vault-deploy" $ \directory ->
        withVariable "XDG_STATE_HOME" (Just (directory </> "state")) $ do
            writeTimeSource directory devnet500
            signerAt <- case from of
                Vault -> do
                    vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
                    pure (\use -> descriptorHolding rightPassphrase >>= \fd -> use (SignerVault vault (Just fd) Nothing Nothing))
                KeyFile -> pure (\use -> use (SignerKeyFile testKeyFile))
            withFakeService answering $ \base seen ->
                signerAt $ \signer -> do
                    (code, out, _) <- deployThrough base directory signer
                    asked <- map seenPath <$> seen
                    pure (code, out, asked)

{- | The reads of a deploy at a tip this many slots into an epoch of 500: the recorded protocol parameters, six outputs of lovelace at whatever address is asked for, and the
transaction made here to pay that address, kept in the reference given. With them, the row an unspent output takes its shape from.
-}
recordedProvider :: IORef [(T.Text, Value)] -> Integer -> IO (Value, Scene)
recordedProvider made phase = do
    time <- testNetworkTime devnet500
    recorded <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
    let answerOf path = case [answer | Fixture{fixtureRequest = request, fixtureAnswer = answer} <- recorded, fixturePath request == path] of
            answer : _ -> pure answer
            [] -> fail ("no recording of " <> show path)
        -- a row of a recorded answer, to take the shape from: for the address page, one with neither script nor asset
        rowOf path wanted = do
            answer <- answerOf path
            case decodeStrict' (answerBody answer) of
                Just (Array rows) | row : _ <- filter wanted (toList rows) -> pure row
                _ -> fail ("no row to take from " <> show path)
        plain = \case
            Object row -> KeyMap.lookup "reference_script" row == Just Null && maybe True (== Array mempty) (KeyMap.lookup "asset_list" row)
            _ -> False
    parameters <- answerOf "/cli_protocol_params"
    pageRow <- rowOf "/address_utxos" plain
    transactionRow <- rowOf "/tx_cbor" (const True)
    start <- either (fail . show) pure (slotStartMs time (SlotNo (fromInteger (100_000 + phase))))
    pure (pageRow, provider made parameters pageRow transactionRow (100_000 + phase) (start `div` 1_000))

-- | The deploy the package runs, against the provider at this address, with the network time kept in the directory.
deployThrough :: T.Text -> FilePath -> Signer -> IO (ExitCode, String, String)
deployThrough base directory signer = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    runCaptured $
        runRegistryDeploy
            RegistryDeploySettings
                { rdProvider = ProviderSettings{providerUrl = addressOf (T.unpack base), providerMagic = 42, providerTokenFile = Nothing, providerTimeDirectory = Just directory}
                , rdBlueprint = blueprint
                , rdSigner = signer
                , rdConfirmTimeout = Nothing
                , rdTrace = noTraceRequest
                , rdReferenceLovelace = Nothing
                , rdReleaseIdentityOut = Nothing
                , rdReferenceRecordOut = Nothing
                , rdRegistrationCost = 1_000_000
                , rdMinimumTip = 500_000
                , rdProcessTime = 90_000
                , rdBookingWidth = 5_000
                , rdMaxEquivocators = 0
                , rdSettingsFile = directory </> "singular.json"
                }

-- | The outputs asked for, as unspent ones of the transaction made to pay the wallet.
unspent :: Value -> [(T.Text, Value)] -> Scene
unspent pageRow known seen _ = respond 200 [("content-type", "application/json"), ("content-range", T.pack ("0-" <> show (length rows - 1) <> "/" <> show (length rows)))] (BL.toStrict (encode rows))
  where
    refs = case decodeStrict' (seenBody seen) of
        Just (Object body) | Just (Array texts) <- KeyMap.lookup "_utxo_refs" body -> [T.breakOn "#" text | String text <- toList texts]
        _ -> []
    rows =
        [ set [("tx_hash", String hash), ("tx_index", toJSON index), ("address", address), ("value", String "1000000000"), ("is_spent", Bool False)] pageRow
        | (hash, position) <- refs
        , let index = read (T.unpack (T.drop 1 position)) :: Int
        , Just (Object transaction) <- [lookup hash known]
        , Just address <- [KeyMap.lookup "address" transaction]
        ]
    set fields = \case
        Object row -> Object (foldr (uncurry KeyMap.insert) row fields)
        other -> other

-- | No confirmation for any transaction asked about.
confirmations :: ByteString -> [Value]
confirmations asked = case decodeStrict' asked of
    Just (Object body) | Just (Array hashes) <- KeyMap.lookup "_tx_hashes" body -> [object ["tx_hash" .= hash, "num_confirmations" .= Null] | hash <- toList hashes]
    _ -> []

{- | A provider at one tip: the recorded protocol parameters, and at whatever address is asked for six outputs of lovelace alone, those of a
transaction made here to pay that address. Each row takes its shape from a row of the recordings, so the wallet read finds both the row and
the bytes of its transaction.
-}
provider :: IORef [(T.Text, Value)] -> Answer -> Value -> Value -> Integer -> Integer -> Scene
provider made parameters pageRow transactionRow slot blockTime seen _ = case seenPath seen of
    "/tip" ->
        json
            [ object
                [ "abs_slot" .= slot
                , "hash" .= T.replicate 32 "ab"
                , "block_height" .= (1 :: Int)
                , "block_no" .= (1 :: Int)
                , "epoch_no" .= (0 :: Int)
                , "epoch_slot" .= (0 :: Int)
                , "era" .= ("Conway" :: T.Text)
                , "block_time" .= blockTime
                ]
            ]
    "/cli_protocol_params" -> respond 200 [("content-type", "application/json")] (answerBody parameters)
    "/address_utxos" -> case listed "_addresses" of
        address : _ -> do
            wallet <- either fail pure (decodePaymentAddress address)
            let paid = mkBasicTxOut wallet (MaryValue (Coin walletLovelace) mempty)
                tx = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList (replicate 6 paid)) :: ConwayTx
                hash = renderTransactionId (transactionId tx)
                bytes = TE.decodeUtf8 (convertToBase Base16 (serialize' (eraProtVerHigh @ConwayEra) tx))
            writeIORef made [(hash, with [("tx_hash", String hash), ("cbor", String bytes), ("address", String address)] transactionRow)]
            json [with [("tx_hash", String hash), ("tx_index", toJSON index), ("address", String address), ("value", String (T.pack (show walletLovelace)))] pageRow | index <- [0 .. 5 :: Int]]
        [] -> respond 500 [] "no address asked"
    "/tx_cbor" -> do
        known <- readIORef made
        json [row | (hash, row) <- known, hash `elem` listed "_tx_hashes"]
    _ -> respond 404 [] ""
  where
    walletLovelace = 1_000_000_000 :: Integer
    json rows = respond 200 [("content-type", "application/json"), ("content-range", T.pack ("0-" <> show (length rows - 1) <> "/" <> show (length rows)))] (BL.toStrict (encode rows))
    listed key = case decodeStrict' (seenBody seen) of
        Just (Object body) | Just (Array texts) <- KeyMap.lookup key body -> [text | String text <- toList texts]
        _ -> []
    with fields = \case
        Object row -> Object (foldr (uncurry KeyMap.insert) row fields)
        other -> other
