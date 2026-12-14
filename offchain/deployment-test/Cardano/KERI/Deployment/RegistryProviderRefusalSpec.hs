{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderRefusalSpec
Description : a provider that refuses a read before anything is submitted ends every registry command as node-unavailable (#717)

The five commands of @ckeri registry@ end as node-unavailable (exit 12), with the statement that nothing was submitted and nothing was spent, when the provider
cannot be read or refuses a read before the command's first submission. This module holds that for the causes the commands met:

* a read the provider refused because of its request limit, in plain words;
* the acquisition of a session that fails because the network differs or the point is not supported;
* the reference-output reads that remain after the mint record, the acquisition of the session for the writer history of an advance and the read of the
  wallet and of the checkpoint address of a booking.

An answer of the chain (an output that is not there, a conflicting output) keeps its class and never speaks of a request limit, and a stop after a transaction
of the run was sent is never node-unavailable.
-}
module Cardano.KERI.Deployment.RegistryProviderRefusalSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Koios.Runtime (SessionFailure (..))
import Cardano.KERI.Deployment.RecordedHistory (recordedSession)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Command.Deploy (runRegistryDeployWith)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..), koiosDerivationAccess)
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..))
import Cardano.KERI.Deployment.RegistryBookingChain hiding (Call)
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, runCaptured, withSetup)
import Cardano.KERI.Deployment.RegistryCommandSpec (settingsIn)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, newChain, noFaults, pricedParameters, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryDerivationSpec (Ran (..), commands, commandsRunning, ranSaid)
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedDeployWriter, scriptedFoldWriter, scriptedWriter, settleByScript, testKeyFile)
import Cardano.KERI.Deployment.RegistryTokenFixture (releaseWorld, worldDerivationAccess, worldResolver)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Exception (IOException, SomeException, finally, fromException, throwIO, toException, try)
import Control.Monad (forM_)
import Data.Aeson (Value (..))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromJust, fromMaybe)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Provider.Koios.Client (ClientFailure (..), FailureReason (..), publicFailure)
import Singular.Provider.Koios.Wire (Call (..))
import Singular.Registry.LedgerProvider (AcquireFailure (..), ChainPoint (..), Network (..), ReadFailure (..), Session (..))
import System.Directory (withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.IO (hFlush, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.IO (closeFd, dup, dupTo, fdToHandle, stdOutput)
import System.Posix.Terminal (openPseudoTerminal)
import Test.Hspec

-- | The words a person reads for a read the provider refused because of its request limit.
limitWords :: String
limitWords = "the provider refused the read because of its request limit"

-- | The statement that a command that stopped before its first submission made.
zeroSpendWords :: String
zeroSpendWords = "nothing was submitted; nothing was spent"

{- | The read failure Singular's provider makes of the 429 its Koios client reports after five attempts: the text is Singular's own rendering of the failure ('publicFailure', the one the provider
uses), not a text of this suite's.
-}
rateLimited :: Call -> ReadFailure
rateLimited = rateLimitedFor Nothing

-- | The same, when the service said how many seconds to wait.
rateLimitedFor :: Maybe Int -> Call -> ReadFailure
rateLimitedFor wait call = BackendReadFailure (publicFailure ClientFailure{failureCall = call, failureAttempts = 5, failureReason = RateLimited wait})

-- | What Singular's provider makes of a 503 from the service: the client failure, whatever the body says, shown as the text of the read failure.
serverFailingWith :: String -> ReadFailure
serverFailingWith body = BackendReadFailure (publicFailure ClientFailure{failureCall = CallAssetInfo, failureAttempts = 5, failureReason = ServerFailing 503 (T.pack body)})

-- | A provider that is not reachable, as Singular words it.
unreachable :: ReadFailure
unreachable = BackendReadFailure "connection refused"

-- | The failures an acquisition can end in other than the provider's backend.
wrongNetwork, unsupportedPoint :: AcquireFailure
wrongNetwork = WrongNetwork (Network 764_824_073) (Network 1)
unsupportedPoint = PointNotSupported Genesis

anOutput :: TxIn
anOutput = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x2a))))) (TxIx 0)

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

saysLimit :: Ran -> Expectation
saysLimit ran = ranSaid ran `shouldSatisfy` (limitWords `isInfixOf`)

doesNotSayLimit :: Ran -> Expectation
doesNotSayLimit ran = ranSaid ran `shouldSatisfy` (not . ("request limit" `isInfixOf`))

-- | The provider of the derivation of a registry, as an instance whose acquisition and session read as told.
data Refusing
    = AcquiringFails AcquireFailure
    | SessionRefuses ReadFailure

refusingProvider :: Refusing -> World -> KoiosOpened
refusingProvider refusing world =
    KoiosOpened
        { openedRuntime = runtimeOf noFaults world
        , openedAcquire = case refusing of
            AcquiringFails failure -> \_ -> pure (Left failure)
            SessionRefuses failure ->
                \act -> Right <$> act ((recordedSession []){mintRecord = \_ -> pure (Left failure), outputs = \_ -> pure (Left failure)})
        }

-- | The derivation of the registry over a provider that refuses, at the entry point of one command.
overProvider :: Refusing -> String -> IO Ran
overProvider refusing operation = do
    world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    run <- maybe (fail ("no such command: " <> operation)) pure (lookup operation commands)
    run (resolverOverAccess (koiosDerivationAccess (refusingProvider refusing world))) world path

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
        withStateIn state (run (resolverOverAccess (koiosDerivationAccess (refusingProvider refusing world))) world path)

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
                script _ use = use (KoiosOpened (tweak (runtimeOf noFaults world)) (\_ -> fail "no session")) walletAddress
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
            let script _ use = use (KoiosOpened (tweak (runtimeOf noFaults world)) (\_ -> fail "no session")) walletAddress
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

-- | An advance whose writer history is asked for over an acquisition that fails: the registry is registered and folded first, so that the advance reaches the writer.
advanceAcquiring :: AcquireFailure -> IO Ran
advanceAcquiring failure = do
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
                    runRegistryFoldWith (worldResolver world) (scriptedFoldWriter (\_ use -> use (KoiosOpened foldRuntime (\act -> Right <$> act foldSession)) folderAddress)) fold{rfPending = [T.pack booking]}
        folded `shouldBe` ExitSuccess
        let runtime = runtimeOf noFaults world
            script _ use = use (KoiosOpened runtime (\_ -> pure (Left failure))) walletAddress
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
limited = toException (ProviderReadFailed (rateLimited CallAddressUtxos))

spec :: Spec
spec = describe "#717 a provider that refuses a read before anything is submitted ends the command as node-unavailable" $ do
    describe "M1: a read refused because of the request limit is said in plain words" $ do
        forM_ operations $ \operation -> do
            it (operation <> ": the acquisition of the session") $
                overProvider (AcquiringFails (AcquisitionReadFailure (rateLimited CallAssetInfo))) operation >>= \ran -> endsNodeUnavailable ran >> saysLimit ran
            it (operation <> ": a read inside the session") $
                overProvider (SessionRefuses (rateLimited CallAssetInfo)) operation >>= \ran -> endsNodeUnavailable ran >> saysLimit ran
            it (operation <> ": a read refused with the wait the service asked for") $
                overProvider (SessionRefuses (rateLimitedFor (Just 30) CallAssetInfo)) operation >>= \ran -> endsNodeUnavailable ran >> saysLimit ran
            it (operation <> ": the outputs that hold the registry's assets") $
                overOutputs (toException (ProviderReadFailed (rateLimited CallUtxoInfo))) operation >>= \ran -> endsNodeUnavailable ran >> saysLimit ran
            it (operation <> ": at a terminal the person sees the summary line of the class and the reason") $ do
                ran <- atTerminal (SessionRefuses (rateLimited CallAssetInfo)) operation
                let screen = lines (filter (/= '\r') (ranOut ran))
                ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                screen `shouldSatisfy` any (("registry " <> operation <> " node-unavailable (") `isPrefixOf`)
                screen `shouldSatisfy` any (\l -> "reason: " `isPrefixOf` l && limitWords `isInfixOf` l)
        forM_ writeOperations $ \operation ->
            it (operation <> " at the write: the first read") $ do
                fired <- newIORef False
                ran <- atWrite operation (refusingAny fired limited)
                readIORef fired `shouldReturn` True
                endsNodeUnavailable ran >> saysLimit ran
    describe "M2: an acquisition that fails because the network differs or the point is not supported" $
        forM_ [("the network differs", wrongNetwork), ("the point is not supported", unsupportedPoint)] $ \(label, failure) -> do
            forM_ operations $ \operation ->
                it (operation <> ": " <> label) $
                    overProvider (AcquiringFails failure) operation >>= \ran -> endsNodeUnavailable ran >> doesNotSayLimit ran
            forM_ writeOperations $ \operation ->
                it (operation <> " at the write: the session of the first read cannot be acquired, " <> label) $ do
                    fired <- newIORef False
                    ran <- atWrite operation (refusingAny fired (toException (ProviderNotAcquired failure)))
                    readIORef fired `shouldReturn` True
                    endsNodeUnavailable ran >> doesNotSayLimit ran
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
        it "the request limit is said in plain words" $
            advanceAcquiring (AcquisitionReadFailure (rateLimited CallAssetInfo)) >>= \ran -> endsNodeUnavailable ran >> saysLimit ran
        it "the network differs" $
            advanceAcquiring wrongNetwork >>= endsNodeUnavailable
        it "the point is not supported" $
            advanceAcquiring unsupportedPoint >>= endsNodeUnavailable
    describe "M3c: register, the read of the wallet and of the checkpoint address" $ do
        it "the wallet read is refused by the provider's request limit, the checkpoint address being readable" $ do
            fired <- newIORef False
            ran <- atWrite "register" (refusingWallet fired limited)
            readIORef fired `shouldReturn` True
            endsNodeUnavailable ran >> saysLimit ran
        it "the checkpoint address read is refused, the wallet being readable" $ do
            fired <- newIORef False
            ran <- atWrite "register" (\runtime -> runtime{rtUtxosAt = \address -> if address == walletAddress then rtUtxosAt runtime address else writeIORef fired True >> throwIO (ProviderReadFailed unreachable)})
            readIORef fired `shouldReturn` True
            endsNodeUnavailable ran
    describe "other failures keep their class" $ do
        forM_ operations $ \operation -> do
            it (operation <> ": an output the chain does not hold is a client refusal that never speaks of a request limit") $ do
                ran <- overOutputs (toException (ProviderReadFailed (MissingOutput anOutput))) operation
                endsClientRefusal ran
                doesNotSayLimit ran
            it (operation <> ": a conflicting output is a client refusal that never speaks of a request limit") $ do
                ran <- overOutputs (toException (ProviderReadFailed (ConflictingOutput anOutput))) operation
                endsClientRefusal ran
                doesNotSayLimit ran
            it (operation <> ": a provider that is not reachable is node-unavailable and does not speak of a request limit") $ do
                ran <- overProvider (AcquiringFails (AcquisitionReadFailure unreachable)) operation
                endsNodeUnavailable ran
                doesNotSayLimit ran
                ranSaid ran `shouldSatisfy` ("connection refused" `isInfixOf`)
            it (operation <> ": a backend failure whose text only mentions the limit is said as it is") $ do
                ran <- overProvider (SessionRefuses (BackendReadFailure "the asset RateLimited is not served")) operation
                endsNodeUnavailable ran
                doesNotSayLimit ran
            forM_ ["the service said: ClientFailure call=CallAssetInfo attempts=5 reason=RateLimited", "ClientFailure call=CallAssetInfo attempts=5 reason=RateLimited and more", "ClientFailure call=CallAssetInfo attempts=five reason=RateLimited"] $ \quoted ->
                it (operation <> ": a text that only carries the client's words (" <> quoted <> ") is said as it is") $ do
                    ran <- overProvider (SessionRefuses (BackendReadFailure (T.pack quoted))) operation
                    endsNodeUnavailable ran
                    doesNotSayLimit ran
            it (operation <> ": a server failure whose body quotes the limit is said as it is") $ do
                ran <- overProvider (SessionRefuses (serverFailingWith "{\"detail\":\"ClientFailure {failureReason = RateLimited Nothing}\"}")) operation
                endsNodeUnavailable ran
                doesNotSayLimit ran
                ranSaid ran `shouldSatisfy` ("ServerFailing 503" `isInfixOf`)
    describe "a stop after a transaction of the run was sent is never node-unavailable" $
        forM_ [("the network differs", toException (ProviderNotAcquired wrongNetwork)), ("the request limit", limited), ("the provider fails at its backend", toException (ProviderReadFailed unreachable))] $ \(label, failure) -> do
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
                        writer _ _ _ _ _ body = body DeployRun{deployStaged = False, deployReconciled = Null, deployRuntime = runtime, deployPayer = walletAddress}
                    (code, out, _) <- withCurrentDirectory directory (runCaptured (runRegistryDeployWith writer (settingsIn blueprintPath directory)))
                    -- the send happened and the refusal fired after it
                    readIORef settled `shouldReturn` True
                    readIORef fired `shouldReturn` True
                    code `shouldBe` exitCodeOf ClientRefusal
                    receiptField "outcome" out `shouldBe` Just "client-refusal"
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
                    (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings))
                    -- the premint was sent and the refusal fired after it
                    (> countBefore) . length <$> accepted world `shouldReturn` True
                    readIORef fired `shouldReturn` True
                    code `shouldBe` exitCodeOf ClientRefusal
                    receiptField "outcome" out `shouldBe` Just "client-refusal"
