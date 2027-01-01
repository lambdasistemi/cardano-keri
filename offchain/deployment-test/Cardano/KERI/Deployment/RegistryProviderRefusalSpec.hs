{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderRefusalSpec
Description : a provider that refuses a read before anything is submitted ends every registry command as node-unavailable

The five commands of @ckeri registry@ end as node-unavailable (exit 12), with the statement that nothing was submitted and nothing was spent, when the provider
cannot be read or refuses a read before the command's first submission. This module holds that for the causes the commands met:

* a read the provider refused as unavailable, said without the service's own words;
* the acquisition of a session that fails because the network differs or the point is not supported;
* the reference-output reads that remain after the mint record, the acquisition of the session for the writer history of an advance and the read of the
  wallet and of the checkpoint address of a booking.

An answer of the chain (an output that is not there, a conflicting output) keeps its class and never speaks of the provider being unavailable, and a stop after a transaction
of the run was sent is never node-unavailable.
-}
module Cardano.KERI.Deployment.RegistryProviderRefusalSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.KelFixtures (Made (..))
import Cardano.KERI.Deployment.RecordedHistory (recordedSession)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationReadSettings (..), runAttestationReadWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Command.Deploy (runRegistryDeployWith)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), renderNamedStop, runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), renderRegisterFailure, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..), providerDerivationAccess)
import Cardano.KERI.Deployment.Registry.FoldNamed (NamedFoldStop (..))
import Cardano.KERI.Deployment.Registry.Register (RegisterFailure (..))
import Cardano.KERI.Deployment.Registry.SessionReads (SessionFailure (..), failureWords, providerOutage)
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..))
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (Registered (..), readerOver)
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec qualified as Attested
import Cardano.KERI.Deployment.RegistryBookingChain hiding (Call)
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, runCaptured, withSetup)
import Cardano.KERI.Deployment.RegistryCommandSpec (settingsIn)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, newChain, noFaults, pricedParameters, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryDerivationSpec (Ran (..), commands, commandsRunning, ranSaid)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (stub)
import Cardano.KERI.Deployment.RegistryReadbackSpec (providerOf)
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), librarySaid, namesNothingOfTheProgram, noSessionProvider, providerOver, quoted, receiptField, saysOnce, scriptedDeployWriter, scriptedFoldWriter, scriptedWriter, settleByScript, testKeyFile, testProvider, unreadableProvider, withheldSentence)
import Cardano.KERI.Deployment.RegistryTokenFixture (releaseWorld, worldDerivationAccess, worldResolver, worldToken)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Exception (IOException, SomeException, finally, fromException, throwIO, toException, try)
import Control.Monad (forM_, when)
import Data.Aeson (Value (..))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromJust, fromMaybe)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), ChainPoint (..), HistoryFailure (..), LedgerProvider, Network (..), ReadFailure (..), Session (..), WithheldText (..))
import Singular.Registry.NetworkTime (NetworkTimeFailure (..))
import System.Directory (withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.IO (hFlush, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.IO (closeFd, dup, dupTo, fdToHandle, stdOutput)
import System.Posix.Terminal (openPseudoTerminal)
import Test.Hspec

-- | What the service said when it refused: it must never reach the person.
serviceWords :: String
serviceWords = "too many requests, wait 30 seconds, token ab12cd"

-- | The statement that a command that stopped before its first submission made.
zeroSpendWords :: String
zeroSpendWords = "nothing was submitted; nothing was spent"

-- | The read failure of a provider that refuses a read as unavailable: the service's words are carried and withheld.
unavailable :: ReadFailure
unavailable = ProviderUnavailable (WithheldText (T.pack serviceWords))

-- | A provider that is not reachable, as Singular words it.
unreachable :: ReadFailure
unreachable = BackendReadFailure "connection refused"

-- | The failures an acquisition can end in other than the provider's backend.
wrongNetwork, unsupportedPoint :: AcquireFailure
wrongNetwork = WrongNetwork (Network 764_824_073) (Network 1)
unsupportedPoint = PointNotSupported Genesis

anOutput :: TxIn
anOutput = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x2a))))) (TxIx 0)

-- | An output whose identifier is all the digit 2, which the words of its refusal spell.
secondOutput :: TxIn
secondOutput = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x22))))) (TxIx 0)

-- | The names of this program that a failure of a read is made of.
programNames :: [String]
programNames = ["ProviderReadFailed", "ProviderNotAcquired", "AcquisitionReadFailure", "BackendReadFailure", "ProviderUnavailable", "MissingOutput", "NetworkTimeRefusal", "NetworkTimeRefused", "UnknownTimeNetwork", "TipTimeDisagrees"]

-- | What a command that ends as node-unavailable shows, at its receipt.
endsNodeUnavailable :: Ran -> Expectation
endsNodeUnavailable ran = do
    (ranCode ran, if ranCode ran == exitCodeOf NodeUnavailable then "" else take 700 (ranOut ran <> ranErr ran)) `shouldBe` (exitCodeOf NodeUnavailable, "")
    receiptField "outcome" (ranOut ran) `shouldBe` Just "node-unavailable"
    ranSaid ran `shouldSatisfy` (zeroSpendWords `isInfixOf`)

-- | What a command that ends as a client refusal shows, at its receipt.
endsClientRefusal :: Ran -> Expectation
endsClientRefusal ran = do
    (ranCode ran, if ranCode ran == exitCodeOf ClientRefusal then "" else take 700 (ranOut ran <> ranErr ran)) `shouldBe` (exitCodeOf ClientRefusal, "")
    receiptField "outcome" (ranOut ran) `shouldBe` Just "client-refusal"

withholdsService :: Ran -> Expectation
withholdsService ran = do
    saysOnce (ranSaid ran) (ranOut ran <> ranErr ran)
    (ranSaid ran <> ranOut ran <> ranErr ran) `shouldSatisfy` (not . (serviceWords `isInfixOf`))

{- | What a command that stopped after one of its transactions was sent says of a service's text: none of it reaches the receipt or either output, and, when the failure carried some,
the receipt says that it was withheld, as the commands that stop before a send do.
-}
keepsServiceTextOut :: Bool -> Ran -> Expectation
keepsServiceTextOut carriesServiceText ran = do
    (ranSaid ran <> ranOut ran <> ranErr ran) `shouldSatisfy` (not . (serviceWords `isInfixOf`))
    when carriesServiceText (saysOnce (ranSaid ran) (ranOut ran <> ranErr ran))
    -- something was sent: no word of the stop may deny it
    (ranSaid ran <> ranOut ran <> ranErr ran) `shouldSatisfy` (not . (zeroSpendWords `isInfixOf`))

doesNotSayUnavailable :: Ran -> Expectation
doesNotSayUnavailable ran = ranSaid ran `shouldSatisfy` (not . ("ProviderUnavailable" `isInfixOf`))

-- | The provider of the derivation of a registry, as an instance whose acquisition and session read as told.
data Refusing
    = AcquiringFails AcquireFailure
    | SessionRefuses ReadFailure

refusingProvider :: Refusing -> LedgerProvider NoWitness IO
refusingProvider = \case
    AcquiringFails failure -> unreadableProvider failure
    SessionRefuses failure -> providerOver ((recordedSession []){mintRecord = \_ -> pure (Left failure), outputs = \_ -> pure (Left failure)})

-- | The derivation of the registry over a provider that refuses, at the entry point of one command.
overProvider :: Refusing -> String -> IO Ran
overProvider refusing operation = do
    world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    run <- maybe (fail ("no such command: " <> operation)) pure (lookup operation commands)
    run (resolverOverAccess (providerDerivationAccess 42 (refusingProvider refusing))) world path

-- | The outputs that hold the registry's assets read over a provider that refuses the read, at the entry point of one command.
overOutputs :: SomeException -> String -> IO Ran
overOutputs failure operation = do
    world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
    access <- worldDerivationAccess world
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    run <- maybe (fail ("no such command: " <> operation)) pure (lookup operation commands)
    run (resolverOverAccess access{daHolding = \_ -> throwIO failure}) world path

-- | The same over a pseudo terminal for the length of the command: what the person sees is in 'ranOut'.
atTerminal :: Refusing -> String -> IO Ran
atTerminal refusing operation = do
    world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    run <- maybe (fail ("no such command: " <> operation)) pure (lookup operation (commandsRunning onTerminal))
    withSystemTempDirectory "state" $ \state ->
        withStateIn state (run (resolverOverAccess (providerDerivationAccess 42 (refusingProvider refusing))) world path)

-- | A command run with standard output a terminal for its length, the provider never opened for its write.
onTerminal :: (RegistryWriter -> IO ()) -> FilePath -> IO Ran
onTerminal command work = do
    (master, slave) <- openPseudoTerminal
    masterHandle <- fdToHandle master
    hFlush stdout
    saved <- dup stdOutput
    (outcome, err) <-
        capturing stderr (dupTo slave stdOutput >> withCurrentDirectory work (try @SomeException (command (scriptedFoldWriter (\_ _ -> fail "the provider was opened")))))
            `finally` (hFlush stdout >> dupTo saved stdOutput >> closeFd saved >> closeFd slave)
    shown <- drain masterHandle []
    pure Ran{ranCode = either (fromMaybe (ExitFailure 1) . fromException) (const ExitSuccess) outcome, ranOut = BC.unpack shown, ranErr = err, ranOpened = 0}
  where
    drain handle acc =
        try @IOException (BS.hGetSome handle 4096) >>= \case
            Right bytes | not (BS.null bytes) -> drain handle (bytes : acc)
            _ -> pure (BS.concat (reverse acc))

-- | The default state root of the run, in a directory of the test's own: the summary at a terminal writes its receipt there.
withStateIn :: FilePath -> IO a -> IO a
withStateIn dir action = do
    previous <- lookupEnv "XDG_STATE_HOME"
    setEnv "XDG_STATE_HOME" dir
    action `finally` maybe (unsetEnv "XDG_STATE_HOME") (setEnv "XDG_STATE_HOME") previous

operations :: [String]
operations = ["register", "fold", "return", "advance"]

-- | A command run to its end inside the write, over a runtime and a session acquirer the test gives.
ranWith :: (Setup -> IO (ExitCode, String, String)) -> World -> IO Ran
ranWith command world = withSetup world $ \setup -> do
    (code, out, err) <- command setup
    pure Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 1}

-- | One command at its write, over a runtime that is told how to fail, for the four commands that read a deployment.
atWrite :: String -> (RegistryRuntime -> RegistryRuntime) -> IO Ran
atWrite operation tweak = case operation of
    "deploy" -> withSystemTempDirectory "refusal-deploy" $ \directory -> do
        blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
        chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
        let opener _ use = use (tweak (chainRuntime noFaults chainRef), walletAddress)
        (code, out, err) <- withCurrentDirectory directory (runCaptured (runRegistryDeployWith (scriptedDeployWriter opener) (settingsIn blueprintPath directory)))
        pure Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 1}
    "advance" -> do
        attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
        world <- newAttestedWorld 1_000
        rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        flip ranWith world $ \setup -> do
            let fold = (setupFold setup){rfBlueprint = attested}
                script _ use = use (Provided (tweak (runtimeOf noFaults world)) noSessionProvider) walletAddress
            withCurrentDirectory (setupDirectory setup) $
                runCaptured $
                    runRegistryAdvanceWith (worldResolver world) (scriptedFoldWriter script) $
                        RegistryAdvanceSettings
                            { raProvider = rfProvider fold
                            , raBlueprint = attested
                            , raSigner = rfSigner fold
                            , raConfirmTimeout = rfConfirmTimeout fold
                            , raTrace = noTraceRequest
                            , raRegistry = rfRegistry fold
                            , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                            , raRotationExport = rotation
                            }
    _ -> do
        world <- newWorld 1_000
        flip ranWith world $ \setup -> do
            let script _ use = use (Provided (tweak (runtimeOf noFaults world)) noSessionProvider) walletAddress
                fold = setupFold setup
            withCurrentDirectory (setupDirectory setup) $
                runCaptured $ case operation of
                    "register" -> runRegistryRegisterWith (worldResolver world) (scriptedFoldWriter script) (setupRegister setup)
                    "fold" -> runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) fold
                    _ ->
                        runRegistryReturnWith (worldResolver world) (scriptedFoldWriter script) $
                            RegistryReturnSettings
                                { rnBlueprint = rfBlueprint fold
                                , rnProvider = rfProvider fold
                                , rnSigner = rfSigner fold
                                , rnConfirmTimeout = rfConfirmTimeout fold
                                , rnTrace = noTraceRequest
                                , rnRegistry = rfRegistry fold
                                , rnRequest = T.replicate 32 "ab" <> "#0"
                                }

-- | A backend's text that would write a line of its own and clear a terminal.
breaking :: ReadFailure
breaking = BackendReadFailure "down\nstatus: ok\ESC[2J"

-- | No line shown holds a terminal control character, and no line starts with words that came after the text's line break.
staysOnItsLine :: Ran -> Expectation
staysOnItsLine ran = lines (ranSaid ran <> "\n" <> ranErr ran) `shouldSatisfy` (not . any (\l -> '\ESC' `elem` l || "status: ok" `isPrefixOf` l))

-- | An advance whose writer history is asked for over an acquisition that fails.
advanceAcquiring :: AcquireFailure -> IO Ran
advanceAcquiring failure = advanceOver (const (unreadableProvider failure))

{- | An advance that reads the history of its writer from the provider given, which is told the session an honest one would give: the registry is
registered and folded first, so that the advance reaches the writer.
-}
advanceOver :: (Session NoWitness IO -> LedgerProvider NoWitness IO) -> IO Ran
advanceOver writerProvider = do
    attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newAttestedWorld 1_000
    withSetup world $ \setup -> do
        rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        (registerOpener, _) <- openerOver noFaults world walletAddress
        (registered, registeredOut, _) <-
            withCurrentDirectory (setupDirectory setup) $
                runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = attested, rgKliExport = rotation})
        registered `shouldBe` ExitSuccess
        booking <- maybe (fail "the booking printed no output") pure (receiptField "booking-output" registeredOut)
        let fold = (setupFold setup){rfBlueprint = attested}
        chain <- readIORef (worldChain world)
        history <- accepted world
        let foldRuntime = runtimeOf noFaults world
        foldSession <- sessionOf foldRuntime chain history
        (folded, _, _) <-
            withCurrentDirectory (setupDirectory setup) $
                runCaptured $
                    runRegistryFoldWith (worldResolver world) (scriptedFoldWriter (\_ use -> use (Provided foldRuntime (providerOver foldSession)) folderAddress)) fold{rfPending = [T.pack booking]}
        folded `shouldBe` ExitSuccess
        let runtime = runtimeOf noFaults world
            script _ use = use (Provided runtime (writerProvider foldSession)) walletAddress
        (code, out, err) <-
            withCurrentDirectory (setupDirectory setup) $
                runCaptured $
                    runRegistryAdvanceWith (worldResolver world) (scriptedFoldWriter script) $
                        RegistryAdvanceSettings
                            { raProvider = rfProvider fold
                            , raBlueprint = attested
                            , raSigner = rfSigner fold
                            , raConfirmTimeout = rfConfirmTimeout fold
                            , raTrace = noTraceRequest
                            , raRegistry = rfRegistry fold
                            , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                            , raRotationExport = rotation
                            }
        pure Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 1}

-- | Every read of the runtime is refused: the refusal is noted when the first of them fires.
refusingAny :: IORef Bool -> SomeException -> RegistryRuntime -> RegistryRuntime
refusingAny fired failure runtime =
    runtime
        { rtUtxosAt = const refuse
        , rtOutputs = const refuse
        , rtObserve = refuse
        }
  where
    refuse :: IO a
    refuse = writeIORef fired True >> throwIO failure

-- | The read of the funds of the paying wallet is refused, the other reads are the chain's: the refusal is noted when it fires.
refusingWallet :: IORef Bool -> SomeException -> RegistryRuntime -> RegistryRuntime
refusingWallet fired failure runtime =
    runtime{rtUtxosAt = \address -> if address == walletAddress then writeIORef fired True >> throwIO failure else rtUtxosAt runtime address}

-- | The commands that read the wallet at their write, deploy included.
writeOperations :: [String]
writeOperations = "deploy" : operations

limited :: SomeException
limited = toException (ProviderReadFailed unavailable)

spec :: Spec
spec = describe "a provider that refuses a read before anything is submitted ends the command as node-unavailable" $ do
    describe "M1: a read the provider refuses as unavailable is said without the service's words" $ do
        forM_ operations $ \operation -> do
            it (operation <> ": the acquisition of the session") $
                overProvider (AcquiringFails (AcquisitionReadFailure unavailable)) operation >>= \ran -> endsNodeUnavailable ran >> withholdsService ran
            it (operation <> ": a read inside the session") $
                overProvider (SessionRefuses unavailable) operation >>= \ran -> endsNodeUnavailable ran >> withholdsService ran
            it (operation <> ": a read refused with the wait the service asked for") $
                overProvider (SessionRefuses unavailable) operation >>= \ran -> endsNodeUnavailable ran >> withholdsService ran
            it (operation <> ": the outputs that hold the registry's assets") $
                overOutputs (toException (ProviderReadFailed unavailable)) operation >>= \ran -> endsNodeUnavailable ran >> withholdsService ran
            it (operation <> ": at a terminal the person sees the summary line of the class and the reason") $ do
                ran <- atTerminal (SessionRefuses unavailable) operation
                let screen = lines (filter (/= '\r') (ranOut ran))
                ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                screen `shouldSatisfy` any (("registry " <> operation <> " node-unavailable (") `isPrefixOf`)
                screen `shouldSatisfy` any (\l -> "reason: " `isPrefixOf` l && withheldSentence `isInfixOf` l)
        forM_ writeOperations $ \operation ->
            it (operation <> " at the write: the first read") $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired limited)
                readIORef fired `shouldReturn` True
                endsNodeUnavailable ran >> withholdsService ran
    describe "M1b: a provider that does not answer while the registry is derived is said in words" $
        forM_ operations $ \operation ->
            forM_ [("at the acquisition", AcquiringFails (AcquisitionReadFailure unavailable)), ("at a read", SessionRefuses unavailable)] $ \(name, refusing) ->
                it (operation <> ", " <> name) $ do
                    ran <- overProvider refusing operation
                    endsNodeUnavailable ran
                    ranSaid ran `shouldSatisfy` (("the provider could not be read: " <> withheldSentence) `isInfixOf`)
                    (ranSaid ran <> ranOut ran <> ranErr ran) `shouldSatisfy` (not . ("ProviderUnavailable" `isInfixOf`))
    describe "M1c: a read given as unavailable is said in the same words however it is wrapped" $ do
        forM_
            [ ("a read of a session", toException (ProviderReadFailed unavailable))
            , ("a session that is not given", toException (ProviderNotAcquired (AcquisitionReadFailure unavailable)))
            , ("the failure of a read", toException unavailable)
            , ("the failure of an acquisition", toException (AcquisitionReadFailure unavailable))
            , ("the failure of a history", toException (HistoryReadFailure unavailable))
            ]
            $ \(name, failure) ->
                it name $ providerOutage failure `shouldBe` Just withheldSentence
        it "a backend failure keeps what it said, and an output the chain does not hold is still no outage" $ do
            providerOutage (toException (ProviderReadFailed unreachable)) `shouldBe` Just (librarySaid "connection refused")
            providerOutage (toException (ProviderReadFailed (MissingOutput anOutput))) `shouldBe` Nothing
    describe "M2: an acquisition that fails because the network differs or the point is not supported" $
        forM_ [("the network differs", wrongNetwork), ("the point is not supported", unsupportedPoint)] $ \(label, failure) -> do
            forM_ operations $ \operation ->
                it (operation <> ": " <> label) $
                    overProvider (AcquiringFails failure) operation >>= \ran -> endsNodeUnavailable ran >> doesNotSayUnavailable ran
            forM_ writeOperations $ \operation ->
                it (operation <> " at the write: the session of the first read cannot be acquired, " <> label) $ do
                    fired <- newIORef False
                    ran <- atWrite operation (refusingAny fired (toException (ProviderNotAcquired failure)))
                    readIORef fired `shouldReturn` True
                    endsNodeUnavailable ran >> doesNotSayUnavailable ran
    describe "M3a: the outputs that hold the registry's assets, the first read of the derivation" $
        forM_ operations $ \operation -> do
            it (operation <> ": the provider fails at its backend") $
                overOutputs (toException (ProviderReadFailed unreachable)) operation >>= endsNodeUnavailable
            it (operation <> " at the write: the reference outputs of the deployment") $
                atWrite operation (\runtime -> runtime{rtOutputs = \_ -> throwIO (ProviderReadFailed unreachable)}) >>= endsNodeUnavailable
    describe "the first read at the write, the provider failing at its backend" $
        forM_ writeOperations $ \operation ->
            it operation $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired (toException (ProviderReadFailed unreachable)))
                readIORef fired `shouldReturn` True
                endsNodeUnavailable ran
    describe "M3b: advance, the acquisition of the session for the history of the writer" $ do
        it "the provider fails at its backend" $
            advanceAcquiring (AcquisitionReadFailure unreachable) >>= endsNodeUnavailable
        it "the provider refuses the read as unavailable" $
            advanceAcquiring (AcquisitionReadFailure unavailable) >>= \ran -> endsNodeUnavailable ran >> withholdsService ran
        it "the network differs" $
            advanceAcquiring wrongNetwork >>= endsNodeUnavailable
        it "the point is not supported" $
            advanceAcquiring unsupportedPoint >>= endsNodeUnavailable
    describe "M3b: advance, what is said of a session for the writer's history that was not given" $ do
        let names = ["AcquisitionReadFailure", "ProviderNotAcquired", "BackendReadFailure", "ProviderUnavailable", "MissingOutput"]
        it "a provider whose backend fails could not be read, said once and in words" $ do
            ran <- advanceAcquiring (AcquisitionReadFailure unreachable)
            endsNodeUnavailable ran
            let said = ranSaid ran <> ranOut ran <> ranErr ran
            said `shouldSatisfy` (("the provider could not be read: " <> librarySaid "connection refused") `isInfixOf`)
            said `shouldSatisfy` (not . ("could not be read: the provider could not be read" `isInfixOf`))
            filter (`isInfixOf` said) names `shouldBe` []
        it "a provider that refuses the session refused it" $ do
            ran <- advanceAcquiring (AcquisitionReadFailure (MissingOutput anOutput))
            endsClientRefusal ran
            let said = ranSaid ran <> ranOut ran <> ranErr ran
            said `shouldSatisfy` ("the provider refused a session for the history" `isInfixOf`)
            said `shouldSatisfy` (not . ("could not be read" `isInfixOf`))
            filter (`isInfixOf` said) names `shouldBe` []
    describe "M3c: register, the read of the wallet and of the checkpoint address" $ do
        it "the wallet read is refused as unavailable, the checkpoint address being readable" $ do
            fired <- newIORef False
            ran <- atWrite "register" (refusingWallet fired limited)
            readIORef fired `shouldReturn` True
            endsNodeUnavailable ran >> withholdsService ran
        it "the checkpoint address read is refused, the wallet being readable" $ do
            fired <- newIORef False
            ran <- atWrite "register" (\runtime -> runtime{rtUtxosAt = \address -> if address == walletAddress then rtUtxosAt runtime address else writeIORef fired True >> throwIO (ProviderReadFailed unreachable)})
            readIORef fired `shouldReturn` True
            endsNodeUnavailable ran
    describe "a failure that keeps its own class is said in words, with no name of the program" $ do
        let outputSaid = "the provider shows no output " <> replicate 64 '2' <> "#0"
            timeRefused = AcquisitionReadFailure (NetworkTimeRefusal (UnknownTimeNetwork 42))
            saidIn words' ran = do
                let printed = ranSaid ran <> "\n" <> ranOut ran <> ranErr ran
                printed `shouldSatisfy` (words' `isInfixOf`)
                filter (`isInfixOf` printed) programNames `shouldBe` []
                -- the lines that give the cause: the receipt, which is JSON, only through what it says under its reason
                let causes = map ("reason: " <>) (lines (ranSaid ran)) <> lines (ranErr ran)
                causes `shouldSatisfy` any (words' `isInfixOf`)
                namesNothingOfTheProgram causes
        it "fold: a session the chain does not give for a reason of its own" $ do
            world <- newWorld 1_000
            ran <- flip ranWith world $ \setup -> do
                let script _ use = use (Provided (runtimeOf noFaults world) (unreadableProvider timeRefused)) walletAddress
                withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) (setupFold setup)))
            endsClientRefusal ran
            saidIn "the chain could not be read as one session: the network time was refused: no time data is held for network magic 42" ran
        forM_ writeOperations $ \operation -> do
            it (operation <> " at the write: an output the chain does not hold") $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired (toException (ProviderReadFailed (MissingOutput secondOutput))))
                readIORef fired `shouldReturn` True
                endsClientRefusal ran
                saidIn outputSaid ran
            it (operation <> " at the write: the backend fails, and what it said is kept") $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired (toException (ProviderReadFailed unreachable)))
                readIORef fired `shouldReturn` True
                endsNodeUnavailable ran
                saidIn (librarySaid "connection refused") ran
        it "a service's withheld text stays out of the words of a failed read and of a failed acquisition" $
            forM_ [toException (ProviderReadFailed unavailable), toException (ProviderNotAcquired (AcquisitionReadFailure unavailable))] $ \failure -> do
                failureWords failure `shouldSatisfy` (withheldSentence `isInfixOf`)
                failureWords failure `shouldSatisfy` (not . (serviceWords `isInfixOf`))
        it "register at the write: a backend's text with a line break and a terminal control character stays inside its line" $ do
            fired <- newIORef False
            ran <- atWrite "register" (refusingAny fired (toException (ProviderReadFailed (BackendReadFailure "down\nstatus: ok\ESC[2J"))))
            readIORef fired `shouldReturn` True
            endsNodeUnavailable ran
            saidIn (librarySaid "down\\nstatus: ok\\ESC[2J") ran
            staysOnItsLine ran
        it "advance, the writer's session: a backend's text with a line break and a terminal control character stays inside its line" $ do
            ran <- advanceAcquiring (AcquisitionReadFailure breaking)
            endsNodeUnavailable ran
            saidIn (librarySaid "down\\nstatus: ok\\ESC[2J") ran
            staysOnItsLine ran
        it "advance, the writer's history: a backend's text with a line break and a terminal control character stays inside its line" $ do
            ran <- advanceOver (\session -> providerOver session{tokenPath = \_ _ -> pure (Left (HistoryReadFailure breaking))})
            endsNodeUnavailable ran
            saidIn ("the history could not be read; " <> quoted "down\\nstatus: ok\\ESC[2J") ran
            staysOnItsLine ran
        it "a session not given, a read that failed and time data refused each quote the provider's library as such" $ do
            failureWords (toException (ProviderNotAcquired (AcquisitionReadFailure unreachable)))
                `shouldBe` ("no session of the chain was given: " <> librarySaid "connection refused")
            failureWords (toException (ProviderReadFailed unreachable)) `shouldBe` librarySaid "connection refused"
            failureWords (toException (ProviderReadFailed (NetworkTimeRefusal (TimeSourceMismatch "down\nstatus: ok"))))
                `shouldBe` ("the network time was refused: the time data cannot be used: " <> librarySaid "down\\nstatus: ok")
        -- the words of another party that say what a report of ours would reword
        let sentinel = "the node refused the request, refused by the ledger"
            backend = BackendReadFailure (T.pack sentinel)
            unusable = NetworkTimeRefusal (InvalidEraHistory (T.pack sentinel))
            asWritten ran = do
                saidIn (librarySaid sentinel) ran
                filter (`elem` ("\xE000\xE001" :: String)) (ranSaid ran <> ranOut ran <> ranErr ran) `shouldBe` ""
            foldOver failure = do
                world <- newWorld 1_000
                flip ranWith world $ \setup -> do
                    let script _ use = use (Provided (runtimeOf noFaults world) (unreadableProvider failure)) walletAddress
                    withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) (setupFold setup)))
        forM_ writeOperations $ \operation ->
            it (operation <> " at the write: a backend's text naming a node and a ledger comes out as it was written") $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired (toException (ProviderReadFailed backend)))
                readIORef fired `shouldReturn` True
                asWritten ran
        it "fold, a session not given by the backend: its text comes out as it was written" $
            foldOver (AcquisitionReadFailure backend) >>= asWritten
        it "fold, a session not given for time data: the library's text comes out as it was written" $
            foldOver (AcquisitionReadFailure unusable) >>= asWritten
        it "fold at the write, a read refused for time data: the library's text comes out as it was written" $ do
            fired <- newIORef False
            ran <- atWrite "fold" (refusingAny fired (toException (ProviderReadFailed unusable)))
            readIORef fired `shouldReturn` True
            asWritten ran
        it "fold, a line of ours around a quotation: our words are reworded and the quoted ones are not" $ do
            let line words' = renderNamedStop (NamedReadFailed words')
            line ("the node's evaluation, the node: " <> librarySaid sentinel)
                `shouldBe` ["ckeri: registry fold stopped, the provider could not be read: the local evaluation, the provider: " <> librarySaid sentinel, "nothing was submitted; nothing was spent"]
            line ("the history could not be read at the node; " <> quoted sentinel)
                `shouldBe` ["ckeri: registry fold stopped, the provider could not be read: the history could not be read at the provider; " <> quoted sentinel, "nothing was submitted; nothing was spent"]
        it "register, the advice about the wallet does not reword what the refusal before it quotes" $ do
            let said = renderRegisterFailure (RegisterWalletAdvice (RegisterTransaction (EvaluationFailed sentinel)) (Left (NodeFailed sentinel)))
            said `shouldSatisfy` any (("the local evaluation refused the booking: " <> sentinel) `isInfixOf`)
            said `shouldSatisfy` any (("what would be enough could not be read: " <> sentinel) `isInfixOf`)
            concatMap (filter (`elem` ("\xE000\xE001" :: String))) said `shouldBe` ""
        it "fold at the write: a tip time that disagrees with the network time held" $ do
            fired <- newIORef False
            ran <- atWrite "fold" (refusingAny fired (toException (TipTimeDisagrees 5_000 7_000)))
            readIORef fired `shouldReturn` True
            endsClientRefusal ran
            saidIn "the tip's block time (5000) and the start of its slot in the network time held (7000) disagree, in milliseconds" ran
        it "attestation read: the tip is not read for a reason of its own" $ do
            r <- Attested.registered
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            let settings =
                    AttestationReadSettings
                        { arBlueprint = blueprint
                        , arProvider = testProvider 42
                        , arTrace = noTraceRequest
                        , arRegistry = worldToken (rgWorld r)
                        , arAid = TE.decodeUtf8 (madeAid (rgMade r))
                        }
                chain =
                    (providerOf [] (const (Right [])))
                        { outputs = fmap (fmap (`Evidenced` Nothing)) . readerOver (rgWorld r)
                        , tipObservation = pure (Left (NetworkTimeRefusal (UnknownTimeNetwork 42)))
                        }
            (code, out, err) <- runCaptured (runAttestationReadWith (worldResolver (rgWorld r)) (stub chain :: ProviderReadOpener) settings)
            let ran = Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 0}
            (code, out) `shouldBe` (ExitFailure 1, "")
            saidIn "tip-not-read: the network time was refused: no time data is held for network magic 42" ran
    describe "other failures keep their class" $ do
        forM_ operations $ \operation -> do
            it (operation <> ": an output the chain does not hold is a client refusal that never speaks of the provider being unavailable") $ do
                ran <- overOutputs (toException (ProviderReadFailed (MissingOutput anOutput))) operation
                endsClientRefusal ran
                doesNotSayUnavailable ran
            it (operation <> ": a conflicting output is a client refusal that never speaks of the provider being unavailable") $ do
                ran <- overOutputs (toException (ProviderReadFailed (ConflictingOutput anOutput))) operation
                endsClientRefusal ran
                doesNotSayUnavailable ran
            it (operation <> ": a provider that is not reachable is node-unavailable and does not speak of the provider being unavailable") $ do
                ran <- overProvider (AcquiringFails (AcquisitionReadFailure unreachable)) operation
                endsNodeUnavailable ran
                doesNotSayUnavailable ran
                ranSaid ran `shouldSatisfy` ("connection refused" `isInfixOf`)
            it (operation <> ": a backend failure is said as it is, the text of a service that only mentions the limit among them") $ do
                ran <- overProvider (SessionRefuses (BackendReadFailure "the asset RateLimited is not served")) operation
                endsNodeUnavailable ran
                doesNotSayUnavailable ran
                ranSaid ran `shouldSatisfy` ("RateLimited is not served" `isInfixOf`)
    describe "a stop after a transaction of the run was sent is never node-unavailable" $
        forM_ [("the network differs", toException (ProviderNotAcquired wrongNetwork), False), ("the provider is unavailable", limited, True), ("the provider fails at its backend", toException (ProviderReadFailed unreachable), False)] $ \(label, failure, carriesServiceText) -> do
            it ("deploy, " <> label <> " after a step settled: a client refusal") $
                withSystemTempDirectory "refusal-deploy-after" $ \directory -> do
                    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                    chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                    settled <- newIORef False
                    fired <- newIORef False
                    let base = chainRuntime noFaults chainRef
                        runtime =
                            base
                                { rtUtxosAt = \address -> readIORef settled >>= \gone -> if gone then writeIORef fired True >> throwIO failure else rtUtxosAt base address
                                , rtSettle = \name tx -> settleByScript (rtTransactions base) name tx <* writeIORef settled True
                                }
                        writer _ _ _ _ _ body = body DeployRun{deployReconciled = Null, deployRuntime = runtime, deployPayer = walletAddress}
                    (code, out, err) <- withCurrentDirectory directory (runCaptured (runRegistryDeployWith writer (settingsIn blueprintPath directory)))
                    -- the send happened and the refusal fired after it
                    readIORef settled `shouldReturn` True
                    readIORef fired `shouldReturn` True
                    code `shouldBe` exitCodeOf ClientRefusal
                    receiptField "outcome" out `shouldBe` Just "client-refusal"
                    keepsServiceTextOut carriesServiceText Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 1}
            it ("register, " <> label <> " after the premint was signed and sent: a client refusal") $ do
                world <- newWorld 1_000
                withSetup world $ \setup -> do
                    countBefore <- length <$> accepted world
                    fired <- newIORef False
                    let base = runtimeOf noFaults world
                        afterPremint = (> countBefore) . length <$> accepted world
                        runtime = base{rtUtxosAt = \address -> afterPremint >>= \gone -> if gone then writeIORef fired True >> throwIO failure else rtUtxosAt base address}
                        opener _ use = use (runtime, walletAddress)
                        settings = (setupRegister setup){rgSigner = SignerKeyFile testKeyFile}
                    (code, out, err) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings))
                    -- the premint was sent and the refusal fired after it
                    (> countBefore) . length <$> accepted world `shouldReturn` True
                    readIORef fired `shouldReturn` True
                    code `shouldBe` exitCodeOf ClientRefusal
                    receiptField "outcome" out `shouldBe` Just "client-refusal"
                    keepsServiceTextOut carriesServiceText Ran{ranCode = code, ranOut = out, ranErr = err, ranOpened = 1}
