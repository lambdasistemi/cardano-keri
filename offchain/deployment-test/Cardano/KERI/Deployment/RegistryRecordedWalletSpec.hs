{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRecordedWalletSpec
Description : @ckeri registry deploy@ over a provider leaves the wallet's reference-script outputs unspent

The wallet is the one recorded from preprod: fifteen outputs, six of which carry
a reference script. The command runs whole over the provider the settings name, which answers
recorded reads, and the first transaction it hands over is read: it spends
outputs of the wallet, and none of the six. The control is a wallet of those six
with their scripts taken off, from which the command does spend.
-}
module Cardano.KERI.Deployment.RegistryRecordedWalletSpec (spec, replayed, recordedDirectory, recordedTipStart, recordedWalletRows, walletAddress) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), TimeReached (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (ProviderParts (..), acquireLatest, providerRegistryRuntime)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (publishReferenceScript)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..))
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..))
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf, testKeyFile, testProvider)
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (pattern RequireTimeStart)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script, fromNativeScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (try)
import Control.Monad (forM_)
import Data.Aeson (Value (..), decodeStrict', eitherDecodeStrict')
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor (second)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Either (fromLeft, isLeft)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.Failure (failWith)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.LedgerProvider qualified as Ledger (Network (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Testing.FakeService (Scene, Seen (..), respond, withFakeService)
import Singular.Testing.Recorded (Answer (..), Body (..), Fixture (..), FixtureRequest (..), FixtureSet (..), loadFixtureSet)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

type Funds = [(TxIn, TxOut ConwayEra)]

spec :: Spec
spec = do
    deploySpec
    referenceScriptSpec

deploySpec :: Spec
deploySpec = describe "#546 registry deploy over a provider, over the wallet recorded from preprod" $ do
    it "spends outputs of the wallet for its first publication, and none of the six that carry a reference script" $ do
        funds <- walletFunds
        first' <- firstPublication enlarged
        let scripted = scriptedOf funds
            spent = spentBy first'
        length funds `shouldBe` 15
        Set.size scripted `shouldBe` 6
        spent `shouldSatisfy` (not . Set.null)
        spent `shouldSatisfy` (`Set.isSubsetOf` Set.fromList (map fst funds))
        Set.intersection spent scripted `shouldBe` Set.empty
    it "does spend them when their scripts are taken off and they are the largest: the check can fail" $ do
        funds <- walletFunds
        first' <- firstPublication (map (second (referenceScriptTxOutL .~ SNothing)) . enlarged)
        Set.intersection (spentBy first') (scriptedOf funds) `shouldSatisfy` (not . Set.null)
    it "makes its first publication from the original wallet's outputs" $ do
        first' <- firstPublication id
        spentBy first' `shouldSatisfy` (not . Set.null)
  where
    -- the six hold more than any other output, so that the spending order prefers them: only their script keeps them unspent
    enlarged = map (\(ref, out) -> (ref, if isScripted out then out & coinTxOutL .~ Coin 400_000_000 else out))
    scriptedOf funds = Set.fromList [ref | (ref, out) <- funds, isScripted out]
    spentBy tx = Set.fromList (toList (tx ^. bodyTxL . inputsTxBodyL))

-- | The wallet as the recorded reads give it.
walletFunds :: IO Funds
walletFunds = withRecordedReads $ \reads' -> readUtxosAt reads' (snd walletAddress)

isScripted :: TxOut ConwayEra -> Bool
isScripted out = case out ^. referenceScriptTxOutL of
    SJust _ -> True
    SNothing -> False

-- | The first transaction the command hands over to the provider, over the wallet as the function gives it.
firstPublication :: (Funds -> Funds) -> IO ConwayTx
firstPublication transform = do
    ran <- withRecordedReads $ \reads' -> do
        funds <- transform <$> readUtxosAt reads' (snd walletAddress)
        deployOver reads'{readUtxosAt = \_ -> pure funds}
    case ranHanded ran of
        first' : _ -> pure first'
        [] -> fail "the command handed nothing over"

-- | What a run of the command left: its exit, what it printed and what it handed to the provider.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranHanded :: [ConwayTx]
    }

-- | The command run whole over these reads, every transaction it sends refused at the write.
deployOver :: SessionReads -> IO Ran
deployOver reads' = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let payer = snd walletAddress
    handed <- newIORef []
    runtime <-
        providerRegistryRuntime
            ProviderParts
                { partReads = reads'
                , partSign = pure . Right
                , partClock = pure recordedTipStart
                , partWindow = pure EndNotSet
                , partBodyLife = pure Nothing
                , partWindowWithin = \_ -> pure Nothing
                , partReached = \_ -> pure (NotReached 0)
                }
    let writer _ _ _ _ _ body =
            body
                DeployRun
                    { deployReconciled = Null
                    , deployRuntime = runtime{rtSettle = \_ tx -> modifyIORef' handed (<> [tx]) >> failWith ClientRefusal "stop here"}
                    , deployPayer = payer
                    }
    withSystemTempDirectory "registry-recorded-wallet" $ \directory -> do
        ((outcome, out), err) <-
            capturing stderr $
                capturing stdout $
                    try @ExitCode $
                        runRegistryDeployWith
                            writer
                            RegistryDeploySettings
                                { rdProvider = testProvider 1
                                , rdBlueprint = blueprint
                                , rdSigner = SignerKeyFile testKeyFile
                                , rdConfirmTimeout = Nothing
                                , rdTrace = noTraceRequest
                                , rdReferenceLovelace = Nothing
                                , rdReleaseIdentityOut = Just (directory </> "release-identity.json")
                                , rdReferenceRecordOut = Just (directory </> "reference-outputs.json")
                                , rdRegistrationCost = 1_000_000
                                , rdMinimumTip = 500_000
                                , rdProcessTime = 90_000
                                , rdBookingWidth = 5_000
                                , rdMaxEquivocators = 1
                                , rdSettingsFile = directory </> "singular.json"
                                }
        txs <- readIORef handed
        pure Ran{ranCode = fromLeft ExitSuccess outcome, ranOut = out, ranErr = err, ranHanded = txs}

-- | The wallet address the recording holds, as bech32 and as a ledger address.
walletAddress :: (Text, Addr)
walletAddress =
    ( "addr_test1vzdqjmt98smx8my6f5uum0szghuy8ff2hep2e64a9w2pehgnv4mdx"
    , Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (hexBytes "9a096d653c3663ec9a4d39cdbe0245f843a52abe42aceabd2b941cdd"))))) StakeRefNull
    )

hexBytes :: Text -> ByteString
hexBytes = either error id . convertFromBase Base16 . TE.encodeUtf8

-- | The tip the recording holds, in POSIX milliseconds: the start of its slot.
recordedTipStart :: Integer
recordedTipStart = 1_795_490_558_000

-- | Where the recordings are, as the package installs them.
recordedDirectory :: IO FilePath
recordedDirectory = getDataFileName "deployment-test/fixtures/preprod-recordings"

{- | The reads over a provider that answers from the recordings: a loopback service replays the recorded
answer of the endpoint asked, matched by path and request body, and the provider the settings name is built over it.
-}
withRecordedReads :: (SessionReads -> IO a) -> IO a
withRecordedReads act = do
    set <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) pure
    withFakeService (replayed (setFixtures set)) $ \base _ -> do
        built <-
            withRegistryProvider
                ProviderSettings
                    { providerUrl = addressOf (T.unpack base)
                    , providerMagic = 1
                    , providerTokenFile = Nothing
                    , providerTimeDirectory = Nothing
                    }
                $ \ledger -> act (sessionReads (acquireLatest ledger (Ledger.Network 1)) (pure recordedTipStart))
        either (fail . T.unpack) pure built

{- | The answer of the recording of the call asked: same path, and for a request with a body the same body. The
query is not part of the match: how a provider pages its requests is its own.
-}
replayed :: [Fixture] -> Scene
replayed fixtures seen _ = case [answer | Fixture{fixtureRequest = request, fixtureAnswer = answer} <- fixtures, fixturePath request == seenPath seen, bodyMatches (fixtureBody request)] of
    Answer{answerStatus = status, answerHeaders = headers, answerBody = body} : _ -> respond status (filter ((`notElem` ["content-length", "transfer-encoding", "connection", "content-encoding"]) . fst) headers) body
    [] -> respond 404 [] ""
  where
    bodyMatches = \case
        NoBody -> BS.null (seenBody seen)
        JsonBody wanted -> decodeStrict' (seenBody seen) == Just wanted
        CborBody wanted -> seenBody seen == wanted

-- ---------------------------------------------------------------------
-- The old deployment's reference scripts
-- ---------------------------------------------------------------------

{- | The fifteen outputs of the wallet hold six that carry a reference script: the old deployment's. A transaction that
spends one destroys it. The payer selection of the registry commands leaves them out, whether the outputs are the ones
the provider's read converted or ledger outputs built here from the rows of the recording, and takes them when they carry
no script. The six references are written down here, as the recording states them; they are not derived from the read
under test.
-}
referenceScriptSpec :: Spec
referenceScriptSpec = describe "the wallet outputs that carry a reference script" $ do
    let scriptedReferences =
            Set.fromList
                [ txInOf "1ae4fdd31978f024632bb0b5d786161b471c98ba606c8e0487bb8a68f142a064" 0
                , txInOf "1c04c6ffb445644dedaf3178a70b6e45511043949035e786962118c6750be99c" 0
                , txInOf "346ad9590e0889017d900c34de992693334c04bffc7431ab383568425f0938a7" 0
                , txInOf "6a2368686087b42273ffe63d8474594b84b7a194796ef1dcdf12123ea3b08616" 0
                , txInOf "ccae188d11e5ae617f2ad7e022afb91d0e9b03e7d8c8553d0c917e123e6aaf0c" 0
                , txInOf "f5ae7e437f4f42a40380f76e73f39acc72911bdc04756b903ffefef5b8706662" 0
                ]
        providerFunds = withRecordedReads $ \reads' -> readUtxosAt reads' (snd walletAddress)
        -- ledger outputs built here from the rows of the recording, not read through the provider, with a
        -- stand-in script where the recording shows one
        builtFunds = do
            rows <- recordedWalletRows
            either fail pure (traverse (builtOutput (snd walletAddress)) rows)
        parametersOf = withRecordedReads readProtocolParameters
        publication parameters funds lovelace =
            either (Left . show) Right $
                publishReferenceScript Nothing parameters (Payer (snd walletAddress) funds singularFundingRules) (Coin lovelace) standIn
        stripped = map (second (referenceScriptTxOutL .~ SNothing))
        spentBy tx = Set.fromList (toList (tx ^. bodyTxL . inputsTxBodyL))
    it "keep their reference scripts through the provider's read: six of fifteen, at the references the recording states" $ do
        funds <- providerFunds
        Set.fromList [reference' | (reference', out) <- funds, isScripted out] `shouldBe` scriptedReferences
        length funds `shouldBe` 15
    it "are the six references the rows of the recording state, as the test reads them without the provider" $ do
        rows <- recordedWalletRows
        Set.fromList [reference' | row <- rows, let { (reference', scripted) = (rowReference row, rowScripted row) }, scripted] `shouldBe` scriptedReferences
        length rows `shouldBe` 15
    forM_ [("converted by the provider's read", providerFunds), ("built here from the recorded rows", builtFunds)] $ \(backend, fundsOf) -> do
        it ("are not spent by a publication the other outputs cover, outputs " <> backend) $ do
            funds <- fundsOf
            parameters <- parametersOf
            tx <- either fail pure (publication parameters funds 915_000_000)
            Set.intersection (spentBy tx) scriptedReferences `shouldBe` Set.empty
        it ("are not spent when the other outputs do not cover the payment, which is then refused, outputs " <> backend) $ do
            funds <- fundsOf
            parameters <- parametersOf
            publication parameters funds 980_000_000 `shouldSatisfy` isLeft
        it ("are the only difference: the same outputs without the scripts cover that payment, and the publication spends some of the six, outputs " <> backend) $ do
            funds <- stripped <$> fundsOf
            parameters <- parametersOf
            tx <- either fail pure (publication parameters funds 980_000_000)
            Set.intersection (spentBy tx) scriptedReferences `shouldSatisfy` (not . Set.null)

-- | A script of no consequence, standing for the one a recording shows.
standIn :: Script ConwayEra
standIn = fromNativeScript (RequireTimeStart (SlotNo 0))

-- | An output reference, from the transaction's hash in hexadecimal and the output's index.
txInOf :: Text -> Integer -> TxIn
txInOf transaction index = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (hexBytes transaction))))) (TxIx (fromInteger index))

-- | A row of the recorded address page: the reference of the output, its lovelace, and whether it carries a reference script.
data Row = Row
    { rowReference :: TxIn
    , rowLovelace :: Integer
    , rowScripted :: Bool
    }

-- | The rows of the recorded address page, decoded here, as the service sent them.
recordedWalletRows :: IO [Row]
recordedWalletRows = do
    set <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) pure
    case [answerBody (fixtureAnswer f) | f <- setFixtures set, fixturePath (fixtureRequest f) == "/address_utxos"] of
        body : _ -> either fail pure (eitherDecodeStrict' body >>= asRows >>= traverse row)
        [] -> fail "the recording holds no address page"
  where
    asRows = \case
        Array rows -> Right (toList rows)
        other -> Left ("the recorded page is not rows: " <> show other)
    row = \case
        Object o -> do
            transaction <- field o "tx_hash" >>= text
            index <- field o "tx_index" >>= whole
            lovelace <- field o "value" >>= text >>= digits
            pure Row{rowReference = txInOf transaction index, rowLovelace = lovelace, rowScripted = maybe False (/= Null) (KeyMap.lookup "reference_script" o)}
        other -> Left ("a row is not an object: " <> show other)
    field o key = maybe (Left ("a row has no " <> show key)) Right (KeyMap.lookup key o)
    text = \case
        String t -> Right t
        other -> Left ("not text: " <> show other)
    whole = \case
        Number n -> Right (floor n)
        other -> Left ("not a number: " <> show other)
    digits t = case reads (T.unpack t) of
        [(n, "")] -> Right (n :: Integer)
        _ -> Left ("not digits: " <> T.unpack t)

builtOutput :: Addr -> Row -> Either String (TxIn, TxOut ConwayEra)
builtOutput address Row{..} =
    Right
        ( rowReference
        , mkBasicTxOut address (MaryValue (Coin rowLovelace) (MultiAsset Map.empty))
            & referenceScriptTxOutL .~ (if rowScripted then SJust standIn else SNothing)
        )
