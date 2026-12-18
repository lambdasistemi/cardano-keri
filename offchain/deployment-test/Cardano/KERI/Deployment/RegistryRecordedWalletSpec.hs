{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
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
module Cardano.KERI.Deployment.RegistryRecordedWalletSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (ProviderParts (..), acquireLatest, providerRegistryRuntime)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..))
import Cardano.KERI.Deployment.RegistryTestSupport (testKeyFile, testProvider)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), StrictMaybe (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (try)
import Data.Aeson (Value (..), decodeStrict')
import Data.Bifunctor (second)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Either (fromLeft)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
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
spec = describe "#546 registry deploy over a provider, over the wallet recorded from preprod" $ do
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
                }
    let writer _ _ _ _ _ body =
            body
                DeployRun
                    { deployStaged = False
                    , deployReconciled = Null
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
                                , rdReleaseIdentityOut = directory </> "release-identity.json"
                                , rdReferenceRecordOut = directory </> "reference-outputs.json"
                                , rdRegistrationCost = 1_000_000
                                , rdMinimumTip = 500_000
                                , rdProcessTime = 90_000
                                , rdBookingWidth = 5_000
                                , rdMinimumAda = 2_000_000
                                , rdMaxEquivocators = 1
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
                    { providerUrl = T.unpack base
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
