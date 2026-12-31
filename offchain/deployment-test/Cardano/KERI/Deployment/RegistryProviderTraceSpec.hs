{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderTraceSpec
Description : every operation a command asks of the provider is in the command's trace

A registry command that writes keeps a trace of what it asked of the chain service. The provider
the command reads through is built with that trace: one entry for each operation asked, one opening
and one closing for each session, and nothing for an operation never asked. The count is taken
for none, one and several operations, so a provider that reports nothing, or one operation fewer
than it was asked, does not pass.

The read that finds the registry a command acts on is one of those operations. Each command that
makes it before its write is run to the end of that read over a service that replays the wallet's
outputs, with its trace written to a file, and the file holds the operations of that read.
-}
module Cardano.KERI.Deployment.RegistryProviderTraceSpec (spec) where

import Cardano.KERI.Deployment.KelFixtures (Made (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Attestation
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Overlay (RegistryOverlaySettings (..), runRegistryOverlayWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Files (writeAttestationPolicyRecord)
import Cardano.KERI.Deployment.Registry.Provider (withTracedRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (acquireLatest)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (Registered (..), registered, repliesFrom, tipStartMs)
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec (recordedDirectory, recordedTipStart, replayed, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf, receiptField, scriptedFoldWriter, testKeyFile)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldToken)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)
import Control.Monad (replicateM)
import Control.Tracer (Tracer (..))
import Data.Aeson (Value (..), decodeStrict)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (mapMaybe)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (Event (..), How (..), Trace (..), TraceFormat (..), TraceLevel (..), TraceRequest (..), TraceSink (..))
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (LedgerProvider)
import Singular.Registry.LedgerProvider qualified as Ledger (Network (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.Trace (BackendEvent (..), Query (..), QueryEnd (..))
import Singular.Testing.FakeService (withFakeService)
import Singular.Testing.Recorded (FixtureSet (..), loadFixtureSet)
import System.Directory (createDirectory, doesFileExist, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

spec :: Spec
spec = do
    describe "the operations a command asks of the provider are in its trace" $ mapM_ asked [0, 1, 3]
    describe "the read that finds the registry a command acts on is in the command's trace" $
        beforeAll registered $
            mapM_ resolving commands

-- | The trace of a command that reads the wallet's outputs this many times, each read a session of its own: a session asks the profile and the network time when it opens, and the read asks the outputs.
asked :: Int -> Spec
asked count =
    it ("carries the profile, the network time and the outputs read of each of " <> show count <> " sessions, and an opening and a closing for each") $ do
        fixtures <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
        traced <- newIORef []
        withFakeService (replayed fixtures) $ \base _ -> do
            built <- withTracedRegistryProvider (Tracer (\event -> modifyIORef' traced (<> [event]))) (settingsAt base) $ \ledger ->
                replicateM count (length <$> readWallet ledger)
            built `shouldBe` Right (replicate count 15)
        events <- backendEvents <$> readIORef traced
        let exchanged = [query | Exchanged query <- events]
        map queryName exchanged `shouldBe` concat (replicate count ["profile", "network-time", "outputs"])
        length [() | BackendViewOpened _ <- events] `shouldBe` count
        length [() | BackendViewReleased _ <- events] `shouldBe` count
        all (answered . queryEnd) exchanged `shouldBe` True
  where
    answered = \case
        Answered _ -> True
        _ -> False

-- | The service of the recorded wallet, as the provider settings name it.
settingsAt :: T.Text -> ProviderSettings
settingsAt base =
    ProviderSettings
        { providerUrl = addressOf (T.unpack base)
        , providerMagic = 1
        , providerTokenFile = Nothing
        , providerTimeDirectory = Nothing
        }

-- | One read of the wallet's outputs, a session of its own.
readWallet :: LedgerProvider NoWitness IO -> IO [(TxIn, TxOut ConwayEra)]
readWallet ledger = readUtxosAt (sessionReads (acquireLatest ledger (Ledger.Network 1)) (pure recordedTipStart)) (snd walletAddress)

-- | The read a command's resolver makes: the wallet's outputs, then a stop that names itself.
readingResolver :: RegistryResolver
readingResolver _ ledger _ _ = do
    _ <- readWallet ledger
    pure (Left "the read ends here")

-- | A command run in a directory of its own over the resolver that reads and stops, with the trace of the request.
type Running = Registered -> ProviderSettings -> TraceRequest -> FilePath -> IO (ExitCode, String, String)

-- | The writer of a run that never reaches its write.
neverWrites :: RegistryWriter
neverWrites = scriptedFoldWriter (\_ _ -> fail "the write was reached")

-- | Every command that reads the registry it acts on before its write.
commands :: [(String, Running)]
commands =
    [
        ( "register"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runRegistryRegisterWith
                    readingResolver
                    neverWrites
                    RegistryRegisterSettings
                        { rgProvider = provider
                        , rgBlueprint = blueprint
                        , rgSigner = SignerKeyFile testKeyFile
                        , rgConfirmTimeout = Nothing
                        , rgTrace = trace
                        , rgRegistry = worldToken (rgWorld r)
                        , rgKliExport = work </> "export.cesr"
                        , rgDeposit = Nothing
                        , rgYes = False
                        }
        )
    ,
        ( "fold"
        , \r provider trace _ -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runRegistryFoldWith
                    readingResolver
                    neverWrites
                    RegistryFoldSettings
                        { rfProvider = provider
                        , rfBlueprint = blueprint
                        , rfSigner = SignerKeyFile testKeyFile
                        , rfConfirmTimeout = Nothing
                        , rfTrace = trace
                        , rfRegistry = worldToken (rgWorld r)
                        , rfPending = [T.replicate 32 "ab" <> "#0"]
                        }
        )
    ,
        ( "return"
        , \r provider trace _ -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runRegistryReturnWith
                    readingResolver
                    neverWrites
                    RegistryReturnSettings
                        { rnProvider = provider
                        , rnBlueprint = blueprint
                        , rnSigner = SignerKeyFile testKeyFile
                        , rnConfirmTimeout = Nothing
                        , rnTrace = trace
                        , rnRegistry = worldToken (rgWorld r)
                        , rnRequest = T.replicate 32 "ab" <> "#0"
                        }
        )
    ,
        ( "advance"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runRegistryAdvanceWith
                    readingResolver
                    neverWrites
                    RegistryAdvanceSettings
                        { raProvider = provider
                        , raBlueprint = blueprint
                        , raSigner = SignerKeyFile testKeyFile
                        , raConfirmTimeout = Nothing
                        , raTrace = trace
                        , raRegistry = worldToken (rgWorld r)
                        , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                        , raRotationExport = work </> "rotation.cesr"
                        }
        )
    ,
        ( "overlay"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runRegistryOverlayWith
                    readingResolver
                    RegistryOverlaySettings
                        { roBlueprint = blueprint
                        , roProvider = provider
                        , roTrace = trace
                        , roRegistry = worldToken (rgWorld r)
                        , roBurnAttestation = Nothing
                        , roPayer = Nothing
                        , roOverlayOut = work </> "overlay.json"
                        }
        )
    ,
        ( "attestation publish"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            runCaptured $
                runAttestationPublishWith
                    readingResolver
                    neverWrites
                    AttestationPublishSettings
                        { apBlueprint = blueprint
                        , apProvider = provider
                        , apSigner = SignerKeyFile testKeyFile
                        , apConfirmTimeout = Nothing
                        , apTrace = trace
                        , apRegistry = worldToken (rgWorld r)
                        , apReferenceOut = work </> "attestation-reference.json"
                        }
        )
    ,
        ( "attestation mint"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            (record, replies) <- attestationFiles r work
            runCaptured $
                runAttestationMintWith
                    readingResolver
                    neverWrites
                    AttestationMintSettings
                        { amBlueprint = blueprint
                        , amProvider = provider
                        , amSigner = SignerKeyFile testKeyFile
                        , amConfirmTimeout = Nothing
                        , amTrace = trace
                        , amRegistry = worldToken (rgWorld r)
                        , amAid = T.decodeUtf8 (madeAid (rgMade r))
                        , amReplies = replies
                        , amReference = record
                        }
        )
    ,
        ( "attestation burn"
        , \r provider trace work -> do
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            (record, _) <- attestationFiles r work
            runCaptured $
                runAttestationBurnWith
                    readingResolver
                    neverWrites
                    AttestationBurnSettings
                        { abBlueprint = blueprint
                        , abProvider = provider
                        , abSigner = SignerKeyFile testKeyFile
                        , abConfirmTimeout = Nothing
                        , abTrace = trace
                        , abRegistry = worldToken (rgWorld r)
                        , abTokenName = T.replicate 64 "9"
                        , abReference = record
                        }
        )
    ]

-- | The record of the publication and the replies a mint reads before it resolves the registry, written in the directory.
attestationFiles :: Registered -> FilePath -> IO (FilePath, FilePath)
attestationFiles r work = do
    let record = work </> "attestation-reference.json"
        replies = work </> "replies.cesr"
    written <- writeAttestationPolicyRecord record (rgRecord r)
    either (fail . show) pure written
    BS.writeFile replies (repliesFrom (rgMade r) (tipStartMs (rgWorld r) - 30_000))
    pure (record, replies)

-- | One command run to the end of its read of the registry: it ends in the stop of the resolver, and its trace file holds the operations of one session that read the outputs.
resolving :: (String, Running) -> SpecWith Registered
resolving (name, run) =
    it (name <> " carries the profile, the network time and the outputs read of the registry it resolves") $ \r -> do
        fixtures <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
        withSystemTempDirectory "provider-trace" $ \scratch -> do
            let work = scratch </> "work"
                traceFile = scratch </> "trace.jsonl"
                request = TraceRequest{requestLevel = Just TraceHow, requestSinks = [ToFile traceFile], requestFormat = Just JsonFormat}
            createDirectory work
            (code, out, _) <- withFakeService (replayed fixtures) $ \base _ -> withCurrentDirectory work (run r (settingsAt base) request work)
            (code, fmap (isInfixOf "the read ends here") (receiptField "reason" out)) `shouldBe` (exitCodeOf ClientRefusal, Just True)
            present <- doesFileExist traceFile
            exchanged <- if present then exchangeNames <$> BS.readFile traceFile else pure []
            exchanged `shouldBe` ["profile", "network-time", "outputs"]

-- | The names of the operations a trace file records, in the order they were asked.
exchangeNames :: BS.ByteString -> [T.Text]
exchangeNames file = mapMaybe named (mapMaybe decodeStrict (BC.lines file))
  where
    named = \case
        Object fields | KeyMap.lookup "event" fields == Just (String "exchange"), Just (String queried) <- KeyMap.lookup "name" fields -> Just queried
        _ -> Nothing

-- | The mechanics of the service the trace carries, in the order they were reported.
backendEvents :: [Trace] -> [BackendEvent]
backendEvents traces = [event | Trace _ (How (Backend event)) <- traces]
