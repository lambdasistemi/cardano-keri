{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryGoldenReceiptSpec
Description : the receipt and exit status of each registry command, for a success and for a refusal, from fixed inputs

The six commands of @ckeri registry@ (deploy, register, fold, return, advance, lift), each run whole through its entry point over the in-memory
chain of the command dump, with fixed terms, keys, parameters, tip and clock. For each, the receipt it prints on standard output and its exit
status are compared with a file under @deployment-test/fixtures/golden-receipts@: a changed field, a changed value or a changed exit status
fails the command's example. The success of each is the command's own receipt as the scenario produces it. The refusal of each is one that is made
before anything is built (a name that is not a request reference, a file that is not there): it leaves as Singular's receipt with the status of its class,
whichever step of the command made it.

To write the files again after a change that is meant, run the examples with @KERI_GOLDEN_WRITE@ naming an existing directory: the actual of each is
written there instead of being compared.
-}
module Cardano.KERI.Deployment.RegistryGoldenReceiptSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry.Advance (AdvanceEvent (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), advanceEventFields, runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..), runRegistryClaimAsking)
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..), runRegistryDeployWith)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..), RegistryRegisterSettings (..), registerEventFields, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), returnEventFields, runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Register (RegisterEvent (..))
import Cardano.KERI.Deployment.Registry.Return (ReturnEvent (..))
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..), textFields)
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec qualified as Claim
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), keyAddressText, liveProvider, openerOver, runCaptured, withSetup, writerReading)
import Cardano.KERI.Deployment.RegistryClaimCommandSpec qualified as ClaimCommand
import Cardano.KERI.Deployment.RegistryClaimSpec (claimable, evaluatorTime)
import Cardano.KERI.Deployment.RegistryCommandSpec (settingsFromLine, settingsIn)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, newChain, noFaults, pricedParameters, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistrySettleCommandSpec qualified as SettleCommand
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), noSessionProvider, providerOver, quoted, receiptField, scriptedDeployWriter, scriptedFoldWriter, scriptedWriter, settleByScript, testKeyFile, unreadableProvider, withheldSentence)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..))
import Cardano.Ledger.TxIn (TxId (..))
import Control.Exception (throwIO)
import Control.Monad (forM, forM_, unless, when)
import Data.Aeson (Value (..), eitherDecodeStrict', object, (.=))
import Data.Aeson.Encode.Pretty (encodePretty)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Char (isSpace)
import Data.Either (fromRight)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromJust, fromMaybe)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.LedgerProvider (AcquireFailure (..), HistoryFailure (..), ReadFailure (..), Session (..), WithheldText (..))
import System.Directory (listDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

exitNumber :: ExitCode -> Int
exitNumber = \case
    ExitSuccess -> 0
    ExitFailure n -> n

-- | The comparison form: the exit status and the receipt, with a directory the run made replaced by a name.
actualOf :: [(FilePath, String)] -> (ExitCode, String) -> Value
actualOf renames (code, out) =
    object
        [ "exit" .= exitNumber code
        , "receipt" .= fromRight Null (eitherDecodeStrict' (TE.encodeUtf8 (T.pack (foldr rename out renames))))
        ]
  where
    rename (directory, name) = replaceAll directory name
    replaceAll needle replacement = go
      where
        go [] = []
        go text@(c : rest)
            | needle `isPrefixOf` text = replacement <> go (drop (length needle) text)
            | otherwise = c : go rest

{- | The command's actual against the file of its name, or written to the directory @KERI_GOLDEN_WRITE@ names.
The name of the directory is stripped from nothing else: the files hold only what the command printed.
-}
golden :: String -> Value -> Expectation
golden name actual = do
    target <- lookupEnv "KERI_GOLDEN_WRITE"
    case target of
        Just directory | not (all isSpace directory) -> BL.writeFile (directory </> (name <> ".json")) (encodePretty actual <> "\n")
        _ -> do
            path <- getDataFileName ("deployment-test/fixtures/golden-receipts/" <> name <> ".json")
            expected <- BS.readFile path
            case eitherDecodeStrict' expected of
                Left failure -> expectationFailure (path <> ": " <> failure)
                Right wanted ->
                    unless (wanted == actual) $
                        expectationFailure (name <> ": the command's exit status and receipt are not the golden's\n  expected: " <> show (T.unpack (TE.decodeUtf8 (BL.toStrict (encodePretty (wanted :: Value))))) <> "\n  actual:   " <> show (T.unpack (TE.decodeUtf8 (BL.toStrict (encodePretty actual)))))

-- | The outcome of a command as it ends: its exit status and what it printed on standard output.
ended :: IO () -> IO (ExitCode, String)
ended action = do
    (code, out, _) <- runCaptured action
    pure (code, out)

-- | A success is one that exited 0: otherwise the example fails with what the command said.
mustSucceed :: String -> IO () -> IO String
mustSucceed label action = do
    (code, out, err) <- runCaptured action
    if code == ExitSuccess then pure out else fail (label <> " exited with " <> show code <> ": " <> err <> out)

-- | The fold command, through its entry point over the session the world's chain gives, for the booking named.
foldThrough :: World -> FilePath -> RegistryFoldSettings -> Addr -> String -> IO (ExitCode, String)
foldThrough world directory settings payer requestRef = do
    chain <- readIORef (worldChain world)
    history <- accepted world
    let runtime = runtimeOf noFaults world
    session <- sessionOf runtime chain history
    let provided = Provided runtime (providerOver session)
        script _ use = use provided payer
    withCurrentDirectory directory $
        ended (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) settings{rfPending = [T.pack requestRef]})

printed :: String -> String -> IO String
printed key out = maybe (fail ("the command did not print " <> key)) pure (receiptField key out)

spec :: Spec
spec = describe "the receipt and the exit status of each registry command, success and refusal" $ do
    describe "deploy" $ do
        it "a deployment: Singular's receipt of the ten steps, exit 0" $
            withSystemTempDirectory "golden-deploy" $ \directory -> do
                blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                outcome <- withCurrentDirectory directory (ended (runRegistryDeployWith (scriptedDeployWriter opener) (settingsIn blueprintPath directory)))
                golden "deploy-success" (actualOf [(directory, "<directory>")] outcome)
        it "a deployment asked for no file: the content of both in the receipt and only the settings file written, exit 0" $
            withSystemTempDirectory "golden-deploy-no-files" $ \directory -> do
                blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                settings <- settingsFromLine blueprintPath []
                let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                outcome <- withCurrentDirectory directory (ended (runRegistryDeployWith (scriptedDeployWriter opener) settings))
                golden "deploy-success-no-files" (actualOf [(directory, "<directory>")] outcome)
                listDirectory directory `shouldReturn` ["singular.json"]
        it "a blueprint that is not there: the receipt of a client refusal, exit 10" $
            withSystemTempDirectory "golden-deploy-refused" $ \directory -> do
                chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
                outcome <- withCurrentDirectory directory (ended (runRegistryDeployWith (scriptedDeployWriter opener) ((settingsIn "no-such-blueprint.json" directory){rdBlueprint = "no-such-blueprint.json"})))
                golden "deploy-refused" (actualOf [(directory, "<directory>")] outcome)
    describe "register, fold and return, over a registry deployed" $ do
        it "register, fold and return: each its receipt and exit 0" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                single <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
                (registerOpener, _) <- openerOver noFaults world walletAddress
                outcomes <- forM [single, single] $ \export ->
                    withCurrentDirectory (setupDirectory setup) $
                        ended (runRegistryRegisterWith (worldResolver world) (writerReading (liveProvider world) registerOpener) (setupRegister setup){rgKliExport = export})
                (firstCode, firstOut) <- maybe (fail "no booking was made") pure (case outcomes of o : _ -> Just o; [] -> Nothing)
                golden "register-success" (actualOf [] (firstCode, firstOut))
                booking <- printed "booking-output" firstOut
                (secondCode, secondOut) <- maybe (fail "no second booking was made") pure (case drop 1 outcomes of o : _ -> Just o; [] -> Nothing)
                secondBooking <- printed "booking-output" secondOut
                secondDeadline <- printed "deadline-ms" secondOut
                foldOutcome <- foldThrough world (setupDirectory setup) (setupFold setup) folderAddress booking
                golden "fold-success" (actualOf [] foldOutcome)
                -- the second request is returned once its deadline has passed
                let slotMs = worldSlotMs world
                setTip world ((read secondDeadline - originMs + slotMs - 1) `div` slotMs)
                (returnOpener, _) <- openerOver noFaults world folderAddress
                let fold = setupFold setup
                returned <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended $
                            runRegistryReturnWith
                                (worldResolver world)
                                (scriptedWriter returnOpener)
                                RegistryReturnSettings
                                    { rnBlueprint = rfBlueprint fold
                                    , rnProvider = rfProvider fold
                                    , rnSigner = rfSigner fold
                                    , rnConfirmTimeout = rfConfirmTimeout fold
                                    , rnTrace = noTraceRequest
                                    , rnRegistry = rfRegistry fold
                                    , rnRequest = T.pack secondBooking
                                    }
                golden "return-success" (actualOf [] returned)
                exitNumber secondCode `shouldBe` 0
        it "register: an export that is not there is the receipt of a client refusal, exit 10" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                outcome <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup){rgKliExport = "no-such-export.cesr"})
                golden "register-refused" (actualOf [] outcome)
        it "fold: a name that is not a request reference is the receipt of a client refusal, exit 10" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                outcome <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter (\_ use -> use (Provided (runtimeOf noFaults world) noSessionProvider) walletAddress)) (setupFold setup){rfPending = ["not-a-reference"]})
                golden "fold-refused" (actualOf [] outcome)
        it "return: a name that is not a request reference is the receipt of a client refusal, exit 10" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world folderAddress
                let fold = setupFold setup
                outcome <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended $
                            runRegistryReturnWith
                                (worldResolver world)
                                (scriptedWriter opener)
                                RegistryReturnSettings
                                    { rnBlueprint = rfBlueprint fold
                                    , rnProvider = rfProvider fold
                                    , rnSigner = rfSigner fold
                                    , rnConfirmTimeout = rfConfirmTimeout fold
                                    , rnTrace = noTraceRequest
                                    , rnRegistry = rfRegistry fold
                                    , rnRequest = "not-a-reference"
                                    }
                golden "return-refused" (actualOf [] outcome)
    describe "advance, over a registry of the attested generation" $ do
        it "advance: its receipt and exit 0" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
            world <- newAttestedWorld 1_000
            withSetup world $ \setup -> do
                rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
                (registerOpener, _) <- openerOver noFaults world walletAddress
                registered <-
                    withCurrentDirectory (setupDirectory setup) $
                        mustSucceed "register (attested)" (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = attested, rgKliExport = rotation})
                booking <- printed "booking-output" registered
                let fold = (setupFold setup){rfBlueprint = attested}
                (foldCode, _) <- foldThrough world (setupDirectory setup) fold folderAddress booking
                foldCode `shouldBe` ExitSuccess
                chain <- readIORef (worldChain world)
                history <- accepted world
                let runtime = runtimeOf noFaults world
                session <- sessionOf runtime chain history
                let provided = Provided runtime (providerOver session)
                    script _ use = use provided walletAddress
                outcome <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended $
                            runRegistryAdvanceWith
                                (worldResolver world)
                                (scriptedFoldWriter script)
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
                golden "advance-success" (actualOf [] outcome)
        it "advance: a rotation export that is not there is the receipt of a client refusal, exit 10" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
            world <- newAttestedWorld 1_000
            withSetup world $ \setup -> do
                let fold = (setupFold setup){rfBlueprint = attested}
                touched <- newIORef (0 :: Int)
                let script _ use = modifyIORef' touched (+ 1) >> use (Provided (runtimeOf noFaults world) noSessionProvider) walletAddress
                outcome <-
                    withCurrentDirectory (setupDirectory setup) $
                        ended $
                            runRegistryAdvanceWith
                                (worldResolver world)
                                (scriptedFoldWriter script)
                                RegistryAdvanceSettings
                                    { raProvider = rfProvider fold
                                    , raBlueprint = attested
                                    , raSigner = rfSigner fold
                                    , raConfirmTimeout = rfConfirmTimeout fold
                                    , raTrace = noTraceRequest
                                    , raRegistry = rfRegistry fold
                                    , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                                    , raRotationExport = "no-such-rotation.cesr"
                                    }
                golden "advance-refused" (actualOf [] outcome)
                readIORef touched `shouldReturn` 0
    describe "advance over a claim or a suspension, and lift" $ do
        let receipted command state log' name = do
                prepared <- Claim.prepare state Claim.claimedFirst
                ran <- Claim.ranWith command Claim.plainly prepared log'
                golden name (actualOf [] (Claim.ranCode ran, Claim.ranOut ran))
        it "advance over a claim: its receipt and exit 0" $
            receipted Claim.advanceCommand Claim.UnderClaim [Claim.first', Claim.second'] "advance-claim-success"
        it "advance over a suspended checkpoint: the receipt of a client refusal, exit 10" $
            receipted Claim.advanceCommand Claim.Suspended [Claim.first', Claim.second'] "advance-suspended-refused"
        it "lift: its receipt and exit 0" $
            receipted Claim.liftCommand Claim.Suspended [Claim.first', Claim.second'] "lift-success"
        it "lift over a live checkpoint: the receipt of a client refusal, exit 10" $
            receipted Claim.liftCommand Claim.Unclaimed [Claim.first'] "lift-refused"
    describe "claim" $ do
        let claimedReceipt state name = do
                prepared <- Claim.prepare state Claim.claimedFirst
                let command resolver writer settings =
                        runRegistryClaimAsking (Asking (pure False) (const (pure Nothing)) 0) (hPutStrLn stderr) resolver writer (RegistryClaimSettings settings True)
                    timed = Claim.plainly{Claim.runOver = evaluatorTime (Claim.preparedWorld prepared)}
                ran <- Claim.ranWith command timed prepared [claimable []]
                golden name (actualOf [] (Claim.ranCode ran, Claim.ranOut ran))
        it "claim: its receipt and exit 0" $ claimedReceipt Claim.Unclaimed "claim-success"
        it "claim over a claimed checkpoint: the receipt of a client refusal, exit 10" $ claimedReceipt Claim.UnderClaim "claim-refused"
    describe "settle" $ do
        let settledReceipt :: (Claim.Prepared -> IO ()) -> String -> IO ()
            settledReceipt reached name = do
                prepared <- Claim.prepare Claim.UnderClaim Claim.claimedFirst
                reached prepared
                ran <- Claim.ranWith SettleCommand.settleCommand (ClaimCommand.timed prepared) prepared []
                golden name (actualOf [] (Claim.ranCode ran, Claim.ranOut ran))
            early prepared = SettleCommand.settleFromOf prepared >>= \from -> SettleCommand.atTime (from - 90_000) prepared
        it "settle: its receipt and exit 0" $ settledReceipt SettleCommand.due "settle-success"
        it "settle before the time: the receipt of a client refusal, exit 10" $ settledReceipt early "settle-refused"
    describe "a provider that cannot be reached inside the write is node-unavailable, exit 12, with a receipt" $ do
        let down = BackendReadFailure "connection refused"
            unreachable runtime = runtime{rtUtxosAt = \_ -> throwIO down, rtOutputs = \_ -> throwIO down, rtObserve = throwIO down}
            nodeUnavailable (code, out) = do
                code `shouldBe` exitCodeOf NodeUnavailable
                receiptField "outcome" out `shouldBe` Just "node-unavailable"
                receiptField "outcome" out `shouldBe` Just "node-unavailable"
                fmap ("connection refused" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
        it "deploy: the first read of the wallet" $
            withSystemTempDirectory "golden-deploy-down" $ \directory -> do
                blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                let opener _ use = use (unreachable (chainRuntime noFaults chainRef), walletAddress)
                withCurrentDirectory directory (ended (runRegistryDeployWith (scriptedDeployWriter opener) (settingsIn blueprintPath directory))) >>= nodeUnavailable
        it "register: a read of the node while it books" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                let opener _ use = use (unreachable (runtimeOf noFaults world), walletAddress)
                withCurrentDirectory (setupDirectory setup) (ended (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup))) >>= nodeUnavailable
        it "fold: the deployment cannot be loaded" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                let script _ use = use (Provided (unreachable (runtimeOf noFaults world)) noSessionProvider) walletAddress
                withCurrentDirectory (setupDirectory setup) (ended (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) (setupFold setup))) >>= nodeUnavailable
        it "fold: the chain cannot be acquired as one session" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                let script _ use = use (Provided (runtimeOf noFaults world) (unreadableProvider (AcquisitionReadFailure down))) walletAddress
                withCurrentDirectory (setupDirectory setup) (ended (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) (setupFold setup))) >>= nodeUnavailable
        it "return: a read of the node while it returns" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                let opener _ use = use (unreachable (runtimeOf noFaults world), folderAddress)
                    fold = setupFold setup
                withCurrentDirectory (setupDirectory setup) $
                    ended
                        ( runRegistryReturnWith
                            (worldResolver world)
                            (scriptedWriter opener)
                            RegistryReturnSettings
                                { rnBlueprint = rfBlueprint fold
                                , rnProvider = rfProvider fold
                                , rnSigner = rfSigner fold
                                , rnConfirmTimeout = rfConfirmTimeout fold
                                , rnTrace = noTraceRequest
                                , rnRegistry = rfRegistry fold
                                , rnRequest = T.replicate 32 "ab" <> "#0"
                                }
                        )
                        >>= nodeUnavailable
        it "advance: a read of the node while it advances" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
            world <- newAttestedWorld 1_000
            withSetup world $ \setup -> do
                rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
                let fold = (setupFold setup){rfBlueprint = attested}
                    script _ use = use (Provided (unreachable (runtimeOf noFaults world)) noSessionProvider) walletAddress
                withCurrentDirectory (setupDirectory setup) $
                    ended
                        ( runRegistryAdvanceWith
                            (worldResolver world)
                            (scriptedFoldWriter script)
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
                        )
                        >>= nodeUnavailable
    describe "an outage after a step of the deployment settled" $ do
        let down = BackendReadFailure "connection refused"
            -- the wallet is read for each step: once a step has settled, the provider cannot be reached for the next
            deployAfterFirstSettle staged =
                withSystemTempDirectory "golden-deploy-after" $ \directory -> do
                    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                    chainRef <- newIORef ((newChain walletOutputs){chainParameters = pricedParameters})
                    settled <- newIORef False
                    let base = chainRuntime noFaults chainRef
                        runtime =
                            base
                                { rtUtxosAt = \address -> readIORef settled >>= \gone -> if gone then throwIO down else rtUtxosAt base address
                                , rtSettle = \name tx -> settleByScript (rtTransactions base) name tx <* writeIORef settled True
                                }
                        writer _ _ _ _ _ body = body DeployRun{deployReconciled = Null, deployRuntime = runtime{rtStaged = staged}, deployPayer = walletAddress}
                    withCurrentDirectory directory (ended (runRegistryDeployWith writer (settingsIn blueprintPath directory)))
        it "a staged run (external signing: the bodies are staged, none is sent): node-unavailable, exit 12" $ do
            (code, out) <- deployAfterFirstSettle True
            code `shouldBe` exitCodeOf NodeUnavailable
            receiptField "outcome" out `shouldBe` Just "node-unavailable"
        it "a run that sends: the stop stays a client refusal of the command, which Singular's write makes Partial when the journal records a send (control)" $ do
            (code, out) <- deployAfterFirstSettle False
            code `shouldBe` exitCodeOf ClientRefusal
            receiptField "outcome" out `shouldBe` Just "client-refusal"
    describe "a register run that is staged for an external signer, with the provider unreachable after its premint" $ do
        let down = BackendReadFailure "connection refused"
            -- the premint settles (is staged); the wallet cannot be read for the booking that follows
            registerAfterPremint signer = do
                world <- newWorld 1_000
                withSetup world $ \setup -> do
                    countBefore <- length <$> accepted world
                    let base = runtimeOf noFaults world
                        afterPremint = (> countBefore) . length <$> accepted world
                        runtime = base{rtUtxosAt = \address -> afterPremint >>= \gone -> if gone then throwIO down else rtUtxosAt base address}
                        opener _ use = use (runtime, walletAddress)
                        settings = (setupRegister setup){rgSigner = signer (setupDirectory setup)}
                    withCurrentDirectory (setupDirectory setup) (ended (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings))
        it "staged (an external signer: the bodies are staged and none is sent): node-unavailable, exit 12" $ do
            (code, out) <- registerAfterPremint (\directory -> SignerExternal keyAddressText (directory </> "bundle.json"))
            code `shouldBe` exitCodeOf NodeUnavailable
            receiptField "outcome" out `shouldBe` Just "node-unavailable"
        it "signed and sent by the command: the stop stays a client refusal, which Singular's write makes partial when its journal records the premint (control)" $ do
            (code, out) <- registerAfterPremint (const (SignerKeyFile testKeyFile))
            code `shouldBe` exitCodeOf ClientRefusal
            receiptField "outcome" out `shouldBe` Just "client-refusal"
    describe "advance: the history that names the writer of the checkpoint" $ do
        let advanceOver tweak = do
                attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
                world <- newAttestedWorld 1_000
                withSetup world $ \setup -> do
                    rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
                    (registerOpener, _) <- openerOver noFaults world walletAddress
                    registered <-
                        withCurrentDirectory (setupDirectory setup) $
                            mustSucceed "register (attested)" (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = attested, rgKliExport = rotation})
                    booking <- printed "booking-output" registered
                    let fold = (setupFold setup){rfBlueprint = attested}
                    (foldCode, _) <- foldThrough world (setupDirectory setup) fold folderAddress booking
                    foldCode `shouldBe` ExitSuccess
                    chain <- readIORef (worldChain world)
                    settled <- accepted world
                    let runtime = runtimeOf noFaults world
                    session <- sessionOf runtime chain settled
                    let provided = Provided runtime (providerOver (tweak session))
                        script _ use = use provided walletAddress
                    withCurrentDirectory (setupDirectory setup) $
                        ended $
                            runRegistryAdvanceWith
                                (worldResolver world)
                                (scriptedFoldWriter script)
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
        it "a history the provider cannot give (its backend fails): node-unavailable, exit 12, and the outage is not called a missing transaction" $ do
            (code, out) <- advanceOver (\session -> session{tokenPath = \_ _ -> pure (Left (HistoryReadFailure (BackendReadFailure "connection refused")))})
            code `shouldBe` exitCodeOf NodeUnavailable
            receiptField "outcome" out `shouldBe` Just "node-unavailable"
            -- the reason says the provider could not be read, and does not use the words of an absent transaction
            fmap ("connection refused" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
            fmap ("no producing transaction found" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just False
        it "a history the provider gives and that shows no producing transaction: the absence, a client refusal naming it, as before (control)" $ do
            (code, out) <- advanceOver (\session -> session{tokenPath = \(policy, _) checkpoints -> tokenPath session (policy, AssetName (SBS.toShort "no such token")) checkpoints})
            code `shouldBe` exitCodeOf ClientRefusal
            fmap ("no producing transaction found" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
        -- what a person is told: an unread provider and a refusing one, each in words, without the names of the program
        let history failure session = session{tokenPath = \_ _ -> pure (Left failure)}
            archive failure session = session{transactions = \_ -> pure (Left failure)}
            unanswered = HistoryReadFailure (ProviderUnavailable (WithheldText "no route to https://host.invalid?token=ab12cd"))
            internalNames = ["AtFoldTransaction", "AtBookingTransaction", "ProviderRefused", "ProviderUnreachable", "ProviderUnavailable", "HistoryReadFailure", "BackendReadFailure", "HistoryWalkRefused", "NoProducingTransaction", "WithheldText"]
            saidTo tweak exit = do
                (code, out) <- advanceOver tweak
                code `shouldBe` exitCodeOf exit
                let why = fromMaybe "" (receiptField "reason" out)
                filter (`isInfixOf` why) internalNames `shouldBe` []
                why `shouldSatisfy` (\text -> not ("ab12cd" `isInfixOf` text || "host.invalid" `isInfixOf` text))
                -- an outage names no output either: a refusal keeps the header every advance refusal has
                when (exit == NodeUnavailable) (why `shouldSatisfy` (not . ("TxIn" `isInfixOf`)))
                pure why
        forM_ [("of the checkpoint token", history unanswered, "fold-transaction"), ("of the booking", archive unanswered, "booking-transaction")] $ \(name, tweak, link) ->
            it ("a provider that does not answer the history " <> name <> ": it could not be read, and no refusal is stated as a fact") $ do
                why <- saidTo tweak NodeUnavailable
                why
                    `shouldBe` ("ckeri: registry advance stopped, the provider could not be read: the read of the " <> link <> " failed: " <> withheldSentence <> "\nnothing was submitted; nothing was spent\nthe live checkpoint output is where it was\n")
        it "a history the provider's backend fails to give: it could not be read, with the backend's own words" $ do
            why <- saidTo (history (HistoryReadFailure (BackendReadFailure "the provider is down"))) NodeUnavailable
            why `shouldSatisfy` (("the provider could not be read: the read of the fold-transaction failed: the history could not be read; " <> quoted "the provider is down") `isInfixOf`)
            why `shouldSatisfy` (not . ("refused" `isInfixOf`))
        it "a history the provider refuses to walk: it refused the read, a client refusal" $ do
            why <- saidTo (history (HistoryWalkRefused "the walk passed its ceiling")) ClientRefusal
            why `shouldSatisfy` ("the provider refused the read of the fold-transaction: the walk of the token's history was refused; the history reader said: \"the walk passed its ceiling\"" `isInfixOf`)
    describe "the fields of a receipt are the pairs the renderers make" $ do
        let txId = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x2a))))
        it "a value that holds a colon and a space is kept whole under its own label" $
            textFields [("note", "this checks: it cannot see: another"), ("sequence", "0 -> 1")]
                `shouldBe` [("note", String "this checks: it cannot see: another"), ("sequence", String "0 -> 1")]
        it "a label is never taken from the middle of a value" $
            textFields [("reason", "refused: register: the export")] `shouldBe` [("reason", String "refused: register: the export")]
        it "the handoff of the booking to the node, of the return and of the advance is said and makes no field; the time left is a field" $ do
            registerEventFields 5_000 BookingSubmitting{eventTransaction = txId, eventTimeLeftMs = 93_900} `shouldBe` [("time-left-ms", "93900")]
            returnEventFields (ReturnHandingOff txId) `shouldBe` []
            advanceEventFields (AdvanceSubmitting txId) `shouldBe` []
