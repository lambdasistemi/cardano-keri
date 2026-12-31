{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryReadbackCommandSpec
Description : @ckeri checkpoint@ and @ckeri status@ read the rebuilt registry by the identifier as signed

The arguments go through the production parser and the production dispatcher,
with the provider replaced by the transactions the builders wrote. The
registry mode is chosen by the release identity, the reference record and the
blueprint; it prints the stored identifier and ordered keys and the references
that tie them to the booking, or names the link that could not be followed.
-}
module Cardano.KERI.Deployment.RegistryReadbackCommandSpec (spec, resolverOf, runWith, stub, withFiles) where

import Cardano.Crypto.Hash.Class (hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..), RegistrationData (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyMaterial (..), checkpointDatumFromData)
import Cardano.KERI.AID.Checkpoint.Registration (qb64WitnessVerkey)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.CLI (Instructions (..), runInstructionsWith)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), StreamEvent (..), parseInceptionExport, replayJointExport, streamEvents)
import Cardano.KERI.Deployment.RecordedHistory (outputsSession)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRequest (..), Advanced (..), advanceRegistration)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, renderInstantUtc, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener, RegistryReadMode (..), registryReadMode)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..), releaseIdentityOf)
import Cardano.KERI.Deployment.Registry.Files (
    ReferenceRecord (..),
    ScriptReference (..),
 )
import Cardano.KERI.Deployment.Registry.Readback (readCheckpoint, verifyInstalledWriter, writerOf)
import Cardano.KERI.Deployment.Registry.Register (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Request (registrationOfOutput)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (Scenario (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryReadbackSpec (
    Form (..),
    Leaves (..),
    Move (..),
    World (..),
    advanceAction,
    advanceTo,
    freezeAction,
    freezes,
    historical,
    honest,
    movedWorld,
    providerOf,
    rows,
    shownBy,
    topUpAction,
    topsUp,
    worldOf,
 )
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), librarySaid, namesNothingOfTheProgram, providerOver, quoted, receiptField, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (producedBy)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), loadBlueprint)
import Cardano.KERI.Deployment.Script qualified as Script
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.KERI.TestSupport.Capture (capturing, runCaptured)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Binary (decCBOR, decodeFullAnnotator, serialize')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.Data (Data (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (try)
import Control.Monad (forM, forM_, replicateM, (>=>))
import Data.ByteString qualified as BS
import Data.ByteString.Builder (byteStringHex, toLazyByteString)
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft, isLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((%~), (&), (.~), (^.))
import Numeric.Natural (Natural)
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Run (runParserOn)
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Address (renderRegistryAddress)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Asset, ChainPoint (..), HistoricalTransaction (..), HistoryFailure (..), InclusionStatus (..), OutputQuery (..), ReadFailure (..), Session (..))
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import System.Environment (getEnv, withArgs)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldReturn, shouldSatisfy)

spec :: Spec
spec = describe "ckeri checkpoint and ckeri status over the rebuilt registry" $ do
    describe "a move of the checkpoint that the history walk cannot classify is said in words" $
        forM_ unclassifiable $ \(name, redeemer, said) -> do
            it (name <> ": over status with a qualified export, naming the transaction, with no name of the program") $
                stoppedAtAMove redeemer $ \stopped -> do
                    -- status, asked to verify the offered export
                    BS.writeFile (stoppedPath stopped) (stoppedHandedOver stopped)
                    (code, out, err) <- runWith (stub (stoppedSession stopped)) (stoppedResolver stopped) ["status", "--aid", T.unpack (stoppedAid stopped), "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", stoppedBlueprint stopped, "--state-token", T.unpack (renderStateToken (stoppedToken stopped)), "--qualified-export", stoppedPath stopped]
                    (code, out, err) `shouldBe` (ExitFailure 1, "", "ckeri: provider-read-failed: the history from the registration to the live checkpoint cannot be followed: " <> said (stoppedMove stopped) <> "\nnothing was submitted; nothing was spent\n")
            it (name <> ": over advance, naming the transaction, with no name of the program") $
                stoppedAtAMove redeemer $ \stopped -> do
                    BS.writeFile (stoppedPath stopped) (stoppedExport stopped)
                    let settings =
                            RegistryAdvanceSettings
                                { raProvider = testProvider 42
                                , raBlueprint = stoppedBlueprint stopped
                                , raSigner = SignerKeyFile testKeyFile
                                , raConfirmTimeout = Nothing
                                , raTrace = noTraceRequest
                                , raRegistry = stoppedToken stopped
                                , raAid = stoppedAid stopped
                                , raRotationExport = stoppedPath stopped
                                }
                        script _ use = use (Provided (stoppedRuntime stopped) (providerOver (stoppedSession stopped))) walletAddress
                    sent <- Chain.submissionsMade (stoppedWorld stopped)
                    (code, printed, _) <- runCaptured (runRegistryAdvanceWith (stoppedResolver stopped) (scriptedFoldWriter script) settings)
                    code `shouldBe` exitCodeOf ClientRefusal
                    let refusal = fromMaybe "" (receiptField "reason" printed)
                    refusal `shouldSatisfy` (said (stoppedMove stopped) `isInfixOf`)
                    namesNothingOfTheProgram (map ("reason: " <>) (lines refusal))
                    Chain.submissionsMade (stoppedWorld stopped) `shouldReturn` sent
    it "qualifies only the exact protected writer installed by booking, fold and advance" $ do
        world <- Chain.newJointWorld 1 1_000
        bytes <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr" >>= BS.readFile
        opening <- either fail pure (parseInceptionExport bytes)
        events <- either fail pure (streamEvents bytes)
        case events of
            [initial, handover, second] -> withSystemTempDirectory "qualified-writer" $ \dir -> do
                let runtime = Chain.runtimeOf noFaults world
                    deployed = Chain.worldDeployed world
                    identity = deployedIdentity deployed
                    record = deployedRecord deployed
                    blueprint = Chain.worldBlueprint world
                    path = dir </> "offered.cesr"
                    token = either error id (registryToken identity)
                    resolver = resolverOf token identity record
                    beforeEvent event = fst (BS.breakSubstring (streamRaw event) bytes)
                blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
                booked <- registerRegistration runtime (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
                _ <- foldedOrFail world (registeredOutput booked)
                delivered <- Chain.checkpointHolding world (Chain.keyOf opening) >>= \case [one] -> pure one; other -> fail ("not one delivered holding: " <> show (length other))
                registry <- either (fail . show) pure (deriveRecordedDeployment blueprint identity record)
                let sessionWith = jointSession world runtime
                    sessionAt = sessionWith (const id)
                    probeWith transform command ref offered = do
                        BS.writeFile path offered
                        session <- sessionWith transform ref
                        runWith (stub session) resolver [command, "--aid", T.unpack (inceptionAid opening), "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprintFile, "--state-token", T.unpack (renderStateToken token), "--qualified-export", path]
                    probe = probeWith (const id)
                    verifies ref offered = forM_ ["checkpoint", "status"] $ \command -> do
                        (code, out, err) <- probe command ref offered
                        (code, err) `shouldBe` (ExitSuccess, "")
                        out `shouldSatisfy` ("qualified-prefix: verified" `isInfixOf`)
                    refuses ref offered = do
                        (code, out, _) <- probe "checkpoint" ref offered
                        code `shouldBe` ExitFailure 1
                        out `shouldSatisfy` (not . ("qualified-prefix: verified" `isInfixOf`))
                    foldedRef = fst delivered
                verifies foldedRef (beforeEvent handover)
                -- an address given for the export: what stops the read says no user, password, query or fragment of it
                forM_ ["checkpoint", "status"] $ \command -> do
                    session <- sessionAt foldedRef
                    let pasted = "https://user-secret:password-secret@host.invalid/export?key=query-secret#fragment-secret"
                        line = [command, "--aid", T.unpack (inceptionAid opening), "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprintFile, "--state-token", T.unpack (renderStateToken token), "--qualified-export", pasted]
                    (code, out, err) <- withArgs line (runWith (stub session) resolver line)
                    code `shouldBe` ExitFailure 1
                    err `shouldSatisfy` ("does not exist" `isInfixOf`)
                    (out <> err) `shouldSatisfy` (\said -> not (any (`isInfixOf` said) ["user-secret", "password-secret", "query-secret", "fragment-secret"]))
                refuses foldedRef bytes
                advanced <- advanceRegistration runtime (const (pure ())) (AdvanceRequest blueprint identity record (inceptionAid opening) bytes (const (pure (Right [streamRaw initial]))) walletAddress Nothing) >>= either (fail . show) pure
                verifies (advancedSuccessor advanced) (beforeEvent second)
                refuses (advancedSuccessor advanced) (beforeEvent handover)
                refuses (advancedSuccessor advanced) bytes
                let recover ref = do
                        session <- sessionAt ref
                        writerOf registry session (B8.pack (T.unpack (inceptionAid opening))) ref
                final <- advanceRegistration runtime (const (pure ())) (AdvanceRequest blueprint identity record (inceptionAid opening) bytes recover walletAddress Nothing) >>= either (fail . show) pure
                verifies (advancedSuccessor final) bytes
                controls <- either fail pure (Chain.incompleteHandovers bytes)
                forM_ controls (refuses (advancedSuccessor final))
                -- the live output without the identifier's registry-bound token, the history genuine: it is no holder the reader knows, so nothing is
                -- decided and the command does not qualify, whatever the history says
                let stripped input out = let MaryValue coin _ = out ^. valueTxOutL in if input == advancedSuccessor final then out & valueTxOutL .~ MaryValue coin mempty else out
                forM_ ["checkpoint", "status"] $ \command -> do
                    (codeS, outS, _) <- probeWith stripped command (advancedSuccessor final) bytes
                    codeS `shouldBe` ExitFailure 18
                    lines outS `shouldSatisfy` elem "status: read-unavailable"
                    lines outS `shouldSatisfy` elem "qualified-prefix: not verified: the status of this identifier is read-unavailable"
                    outS `shouldSatisfy` (not . ("qualified-prefix: verified" `isInfixOf`))
                -- the verifier alone, handed the readback of the genuine output, rereads the live output and checks its value
                genuineSession <- sessionAt (advancedSuccessor final)
                readback <- readCheckpoint registry genuineSession (B8.pack (T.unpack (inceptionAid opening))) >>= either (fail . show) (maybe (fail "no checkpoint") pure)
                (_, claimed, tip) <- either fail pure (replayJointExport 1 bytes)
                let configurationRef = txInOfReference (recordConfiguration record)
                verifyInstalledWriter registry genuineSession configurationRef readback claimed tip >>= (`shouldBe` Right ())
                strippedSession <- sessionWith stripped (advancedSuccessor final)
                verifyInstalledWriter registry strippedSession configurationRef readback claimed tip >>= (`shouldSatisfy` either ("registry-bound token" `isInfixOf`) (const False))
                -- the history of the active token cannot be served: the read says the provider could not be read, and names nothing of the program
                let outage = HistoryReadFailure (BackendReadFailure "the provider is down")
                    downSession = genuineSession{tokenPath = \_ _ -> pure (Left outage)}
                verifyInstalledWriter registry downSession configurationRef readback claimed tip
                    >>= (`shouldBe` Left ("the provider could not be read: the read of the fold-transaction failed: the history could not be read; " <> quoted "the provider is down"))
            _ -> expectationFailure "expected the controlled inception and two rotations"
    it "reads a registry of the deployed generation and refuses protected qualification of its state" $ do
        artifact <- getEnv "KERI_ATTESTED_BLUEPRINT"
        archived <- loadBlueprint artifact >>= either fail pure
        world <- Chain.newWorldOver archived 1_000
        let deployed = Chain.worldDeployed world
            identity = deployedIdentity deployed
            record = deployedRecord deployed
            token = either error id (registryToken identity)
            resolver = resolverOf token identity record
            aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            args = ["--aid", aid, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", artifact, "--state-token", T.unpack (renderStateToken token)]
        forM_ ["checkpoint", "status"] $ \command -> do
            served <- live world
            (code, out, err) <- runWith (stub served) resolver (command : args)
            (code, err) `shouldBe` (ExitSuccess, "")
            out `shouldSatisfy` ("checkpoint: none" `isInfixOf`)
            (refused, _, why) <- runWith unreached resolver (command : args <> ["--qualified-export", "supplied.cesr"])
            refused `shouldBe` ExitFailure 1
            why `shouldSatisfy` ("historical registry cannot qualify a prefix" `isInfixOf`)
    forM_ ["checkpoint", "status"] $ \command ->
        it (command <> " refuses a historical registry for qualified verification") $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (outcome, _, err) <- withFiles w $ \(resolver, arguments) ->
                runWith unreached resolver ([command, "--aid", aid, "--qualified-export", "supplied.cesr"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("historical registry cannot qualify a prefix" `isInfixOf`)
    describe "the packaged environment does not choose the registry" $
        it "names no registry when only CKERI_BLUEPRINT is set, as the packaged ckeri exports it" $ do
            parsed <-
                runParserOn
                    allCapabilities
                    Nothing
                    (Opt.settingsParser :: Opt.Parser Instructions)
                    (parseArgs ["checkpoint", "--aid", "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw", "--koios-url", "http://provider.invalid"])
                    (EnvMap.parse [("CKERI_BLUEPRINT", "/packaged/plutus.json")])
                    Nothing
            case parsed of
                Right (Checkpoint _ flags) -> registryReadMode flags `shouldSatisfy` either ("registry-not-selected" `isInfixOf`) (const False)
                other -> expectationFailure ("a checkpoint command was expected: " <> either show (const "another command") other)
    describe "the rebuilt registry, chosen by the release identity, the reference record and the blueprint" $
        mapM_
            ( \(name, aid, keys, said) ->
                mapM_
                    ( \command -> it (command <> " " <> show name) $ do
                        w <- worldOf name
                        (outcome, out, _) <-
                            withFiles w $ \(resolver, arguments) ->
                                runWith (stub (honest w)) resolver ([command, "--aid", B8.unpack aid] <> arguments)
                        outcome `shouldBe` ExitSuccess
                        let linesOf = lines out
                        linesOf `shouldSatisfy` (("identifier: " <> B8.unpack aid) `elem`)
                        [l | l <- linesOf, "current-key: " `isPrefixOf` l] `shouldBe` ["current-key: " <> B8.unpack k | k <- keys]
                        linesOf `shouldSatisfy` any ("checkpoint-output: " `isPrefixOf`)
                        linesOf `shouldSatisfy` any ("fold-transaction: " `isPrefixOf`)
                        linesOf `shouldSatisfy` any ("pending-output: " `isPrefixOf`)
                        linesOf `shouldSatisfy` any ("booking-transaction: " `isPrefixOf`)
                        linesOf `shouldSatisfy` ("booking-output-index: 0" `elem`)
                        linesOf `shouldSatisfy` (("inception-digest: " <> B8.unpack said) `elem`)
                        linesOf `shouldSatisfy` ("links: complete" `elem`)
                    )
                    ["checkpoint", "status"]
            )
            rows
    describe "#713 the requests pending for the identifier" $ do
        it "checkpoint and status list a booking that waits, beside there being no checkpoint" $
            withBookings 1 $ \listed world bookings -> do
                served <- live world
                (outcome, printed) <- listed served "kli-export-single.cesr"
                outcome `shouldBe` ExitSuccess
                printed `shouldSatisfy` any ("checkpoint: none" `isPrefixOf`)
                pendingLines printed `shouldBe` map pendingLine bookings
        it "checkpoint and status list the booking that still waits beside the checkpoint the other one made" $
            withBookings 2 $ \listed world bookings -> case bookings of
                [first', second'] -> do
                    _ <- foldedOrFail world (bookedAt first')
                    served <- live world
                    (outcome, printed) <- listed served "kli-export-single.cesr"
                    outcome `shouldBe` ExitSuccess
                    printed `shouldSatisfy` any ("checkpoint-output: " `isPrefixOf`)
                    pendingLines printed `shouldBe` [pendingLine second']
                _ -> expectationFailure "two bookings were expected"
        it "checkpoint and status say that a booking past its deadline can only be returned" $
            withBookings 1 $ \listed world bookings -> do
                Chain.setTip world 10_095
                served <- live world
                (outcome, printed) <- listed served "kli-export-single.cesr"
                outcome `shouldBe` ExitSuccess
                pendingLines printed `shouldBe` map pastLine bookings
        it "checkpoint and status say that an expired booking can only be returned beside the checkpoint the other one made" $
            withBookings 2 $ \listed world bookings -> case bookings of
                [first', second'] -> do
                    _ <- foldedOrFail world (bookedAt first')
                    Chain.setTip world 10_200
                    served <- live world
                    (outcome, printed) <- listed served "kli-export-single.cesr"
                    outcome `shouldBe` ExitSuccess
                    printed `shouldSatisfy` any ("checkpoint-output: " `isPrefixOf`)
                    pendingLines printed `shouldBe` [pastLine second']
                    unlines printed `shouldSatisfy` (not . ("a new booking" `isInfixOf`))
                _ -> expectationFailure "two bookings were expected"
        it "checkpoint and status list what they found, without a word on whether the deadlines passed, when only the tip cannot be read"
            $ forM_
                [ pure (Left (BackendReadFailure "secret-in-the-reason"))
                , fail "secret-in-the-reason"
                ]
            $ \tip -> withBookings 1 $ \listed world bookings -> do
                Chain.setTip world 10_095
                served <- live world
                (outcome, printed) <- listed served{tipObservation = tip} "kli-export-single.cesr"
                outcome `shouldBe` ExitSuccess
                pendingLines printed `shouldBe` map pendingLine bookings
                unlines printed `shouldSatisfy` (not . ("secret-in-the-reason" `isInfixOf`))
        it "checkpoint and status say the provider shows none when only another identifier has a booking" $
            withBookings 1 $ \listed world _ -> do
                served <- live world
                (outcome, printed) <- listed served "kli-export-2-of-5.cesr"
                outcome `shouldBe` ExitSuccess
                pendingLines printed `shouldBe` ["pending-requests: the provider shows none for this identifier"]
        it "checkpoint and status say the pending requests were not read, and still print the checkpoint's state" $
            withBookings 1 $ \listed world _ -> do
                holding <- live world
                let withoutPolicy = holding{outputs = \case HoldingPolicy _ -> pure (Left (BackendReadFailure "secret-in-the-reason")); query -> outputs holding query}
                (outcome, printed) <- listed withoutPolicy "kli-export-single.cesr"
                outcome `shouldBe` ExitSuccess
                printed `shouldSatisfy` any ("checkpoint: none" `isPrefixOf`)
                pendingLines printed `shouldBe` ["pending-requests: not read (the provider did not answer the read of them)"]
                unlines printed `shouldSatisfy` (not . ("secret-in-the-reason" `isInfixOf`))
    describe "both entry points reach the same reader" $
        it "prints the same lines for status and checkpoint" $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (_, viaCheckpoint, _) <- withFiles w $ \(resolver, arguments) -> runWith (stub (honest w)) resolver (["checkpoint", "--aid", aid] <> arguments)
            (_, viaStatus, _) <- withFiles w $ \(resolver, arguments) -> runWith (stub (honest w)) resolver (["status", "--aid", aid] <> arguments)
            viaStatus `shouldBe` viaCheckpoint
    describe "the chain point of the fold and the token of the checkpoint, read from what the provider shows" $ do
        let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            hexOf bytes = B8.unpack (BSL.toStrict (toLazyByteString (byteStringHex bytes)))
            foldHash = BS.replicate 32 0xab
            bookingHash = BS.replicate 32 0xcd
            -- the provider places each transaction where it is: the fold in slot 4242, the booking in slot 77, anything else nowhere; the ids it was asked are kept
            placing w asked ids = do
                modifyIORef' asked (<> ids)
                let placed i
                        | i == historicalId (wFold w) = IncludedAt (At (SlotNo 4242) foldHash) 9
                        | i == historicalId (wBooking w) = IncludedAt (At (SlotNo 77) bookingHash) 9
                        | otherwise = NotOnChain
                pure (Right (Evidenced (map placed ids) Nothing))
            printedFrom command session w = do
                (outcome, out, _) <- withFiles w $ \(resolver, arguments) -> runWith (stub session) resolver ([command, "--aid", aid] <> arguments)
                outcome `shouldBe` ExitSuccess
                pure (lines out)
        forM_ ["checkpoint", "status"] $ \command ->
            it (command <> " prints the slot and block hash of the fold, from the provider's placement of the fold's own transaction and of no other") $ do
                w <- worldOf "reference:I01"
                asked <- newIORef []
                linesOf <- printedFrom command ((honest w){inclusion = placing w asked}) w
                linesOf `shouldSatisfy` (("fold-chain-point: slot 4242 block " <> hexOf foldHash) `elem`)
                -- the booking's own placement is not the fold's
                linesOf `shouldSatisfy` (not . any (\l -> "fold-chain-point" `isPrefixOf` l && (" 77 " `isInfixOf` l || hexOf bookingHash `isInfixOf` l)))
                readIORef asked >>= (`shouldBe` [historicalId (wFold w)])
        it "prints the policy and the name of the token the genuine checkpoint output holds, in hex, read from the output's own value, which is the identifier's registry-bound asset, and links" $ do
            w <- worldOf "reference:I01"
            let MaryValue _ (MultiAsset held) = snd (wHolding w) ^. valueTxOutL
                PolicyID (ScriptHash policyHash) = fst (wActive w)
                AssetName derivedBytes = snd (wActive w)
            -- the output holds exactly the derived asset, once
            Map.toList (Map.map Map.toList held) `shouldBe` [(fst (wActive w), [(snd (wActive w), 1)])]
            linesOf <- printedFrom "checkpoint" (honest w) w
            linesOf `shouldSatisfy` (("checkpoint-token-policy: " <> hexOf (hashToBytes policyHash)) `elem`)
            linesOf `shouldSatisfy` (("checkpoint-token-name: " <> hexOf (SBS.fromShort derivedBytes)) `elem`)
            linesOf `shouldSatisfy` ("links: complete" `elem`)
        forM_ [("another name", Just "a-name-the-key-does-not-give"), ("no token of the state policy", Nothing)] $ \(what, other) ->
            it ("decides nothing of an output that holds " <> what <> " instead of the identifier's registry-bound asset: no token is presented and nothing is linked") $ do
                w <- worldOf "reference:I01"
                let (holdingRef, holding) = wHolding w
                    MaryValue coin _ = holding ^. valueTxOutL
                    statePolicy = fst (wActive w)
                    heldAssets = maybe Map.empty (\name -> Map.singleton statePolicy (Map.singleton (AssetName (SBS.toShort (B8.pack name))) 1)) other
                    observed = holding & valueTxOutL .~ MaryValue coin (MultiAsset heldAssets)
                    session = providerOf [(holdingRef, observed)] (shownBy w [wFold w] [wBooking w, wFold w])
                snd (wActive w) `shouldSatisfy` (\name -> Just name `notElem` map (Just . AssetName . SBS.toShort . B8.pack) (maybe [] pure other))
                (outcome, out, _) <- withFiles w $ \(resolver, arguments) -> runWith (stub session) resolver (["checkpoint", "--aid", aid] <> arguments)
                outcome `shouldBe` ExitFailure 18
                lines out `shouldSatisfy` elem "status: read-unavailable"
                lines out `shouldSatisfy` (not . any (\l -> any (`isPrefixOf` l) ["checkpoint-token", "checkpoint-output: ", "links: "]))
        forM_ [("the booking transaction", \w -> shownBy w [wFold w] [], "booking-transaction"), ("the fold transaction", \w -> shownBy w [] [wBooking w], "fold-transaction")] $ \(what, shown, link) ->
            it ("prints the fold's chain point as not linked, naming the missing link, when the provider does not serve " <> what <> ", beside the failed-link detail, and never omits the field") $ do
                w <- worldOf "reference:I01"
                linesOf <- printedFrom "checkpoint" (providerOf [wHolding w] (shown w)) w
                linesOf `shouldSatisfy` ("links: not linked" `elem`)
                linesOf `shouldSatisfy` (("failed-link: " <> link) `elem`)
                linesOf `shouldSatisfy` any (\l -> "fold-chain-point: not linked" `isPrefixOf` l && link `isInfixOf` l)
        it "prints the fold's chain point as not linked, with the provider's reason, when the provider refuses the read, and the rest of the readback is as before" $ do
            w <- worldOf "reference:I01"
            linesOf <- printedFrom "checkpoint" ((honest w){inclusion = \_ -> pure (Left (BackendReadFailure "not served by this provider"))}) w
            linesOf `shouldSatisfy` (("fold-chain-point: not linked (the read of the fold's place failed; " <> librarySaid "not served by this provider" <> ")") `elem`)
            namesNothingOfTheProgram linesOf
            linesOf `shouldSatisfy` ("links: complete" `elem`)
            linesOf `shouldSatisfy` any ("checkpoint-token-policy: " `isPrefixOf`)
        it "keeps a backend's text inside its line when it holds a line break and a terminal control character" $ do
            w <- worldOf "reference:I01"
            linesOf <- printedFrom "checkpoint" ((honest w){inclusion = \_ -> pure (Left (BackendReadFailure "down\nstatus: ok\ESC[2J"))}) w
            linesOf `shouldSatisfy` (("fold-chain-point: not linked (the read of the fold's place failed; " <> librarySaid "down\\nstatus: ok\\ESC[2J" <> ")") `elem`)
            linesOf `shouldSatisfy` (not . any (\l -> '\ESC' `elem` l || "status: ok" `isPrefixOf` l))
        it "prints the fold's chain point as not linked when the provider does not know the transaction" $ do
            w <- worldOf "reference:I01"
            linesOf <- printedFrom "checkpoint" ((honest w){inclusion = \ids -> pure (Right (Evidenced (NotOnChain <$ ids) Nothing))}) w
            linesOf `shouldSatisfy` any (\l -> "fold-chain-point: not linked" `isPrefixOf` l && "does not know" `isInfixOf` l)
    describe "a checkpoint moved after its fold, by the actions the validator's wire carries" $
        mapM_
            ( \command -> do
                let aid = "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
                    printed moves = do
                        (w, shown, latest) <- movedWorld moves
                        (outcome, out, _) <-
                            withFiles w $ \(resolver, arguments) ->
                                runWith (stub (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w]))) resolver ([command, "--aid", aid] <> arguments)
                        outcome `shouldBe` ExitSuccess
                        pure (lines out, map (T.unpack . renderTransactionId . historicalId) shown)
                    labelled prefix linesOf = [drop (length prefix) l | l <- linesOf, prefix `isPrefixOf` l]
                it (command <> " prints an Advance as advance-transaction and a Freeze of the same sequence and active asset as freeze-transaction") $ do
                    (linesOf, ids) <- printed [advanceTo Attested 1, freezes Attested]
                    labelled "advance-transaction: " linesOf `shouldBe` take 1 ids
                    labelled "freeze-transaction: " linesOf `shouldBe` drop 1 ids
                    linesOf `shouldSatisfy` ("links: complete" `elem`)
                it (command <> " prints a valid TopUp as top-up-transaction, beside the Advance") $ do
                    (linesOf, ids) <- printed [advanceTo Attested 1, topsUp]
                    labelled "advance-transaction: " linesOf `shouldBe` take 1 ids
                    labelled "top-up-transaction: " linesOf `shouldBe` drop 1 ids
                it (command <> " prints a TopUp whose datum changed the sequence as unclassified, with the reason, and no TopUp label") $ do
                    (linesOf, _) <- printed [Move (Just (topUpAction 5)) (Edit (\l -> l{lvSn = lvSn l + 1, lvToppedUp = True}))]
                    labelled "top-up-transaction: " linesOf `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) linesOf `shouldSatisfy` any ("changes more than the top-up mark" `isInfixOf`)
                it (command <> " prints a malformed action and a datum that is no checkpoint datum as unclassified, not as the action") $ do
                    (malformed, _) <- printed [Move (Just (PLC.Constr 3 [PLC.B "x", PLC.I 0])) (Edit id)]
                    labelled "freeze-transaction: " malformed `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) malformed `shouldSatisfy` any ("does not have the fields" `isInfixOf`)
                    (garbled, _) <- printed [Move (Just (advanceAction Attested 0)) Garbage, advanceTo Attested 2]
                    labelled "advance-transaction: " garbled `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) garbled `shouldSatisfy` any ("not a checkpoint datum" `isInfixOf`)
                it (command <> " reports evidence that was supplied and is invalid as invalid, with the reason, and never as not shown") $ do
                    let notAbsent linesOf = filter (\l -> "not shown" `isInfixOf` l || "redeemer alone" `isInfixOf` l) (filter ("unclassified-transaction (" `isPrefixOf`) linesOf)
                    (malformed, _) <- printed [Move (Just (PLC.Constr 3 [PLC.B "x", PLC.I 0])) (Edit id)]
                    notAbsent malformed `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) malformed `shouldSatisfy` (not . null)
                    (mismatched, _) <- printed [Move (Just (PLC.Constr 0 [PLC.I 1, PLC.Constr 0 [], PLC.I 1])) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1}))]
                    labelled "advance-transaction: " mismatched `shouldBe` []
                    notAbsent mismatched `shouldBe` []
                    (garbled, _) <- printed [Move (Just (advanceAction Attested 0)) Garbage, advanceTo Attested 2]
                    notAbsent garbled `shouldBe` []
                it (command <> " never prints a Freeze of a poisoned checkpoint as frozen") $ do
                    (linesOf, _) <- printed [Move (Just (topUpAction 5)) (Edit (\l -> l{lvPoisoned = True, lvToppedUp = True})), freezes Attested]
                    labelled "freeze-transaction: " linesOf `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) linesOf `shouldSatisfy` any ("poisoned" `isInfixOf`)
                it (command <> " never prints a Freeze of a poisoned predecessor as frozen when its successor datum is not shown, and gives the reason") $ do
                    (linesOf, ids) <- printed [Move (Just (topUpAction 5)) (Edit (\l -> l{lvPoisoned = True, lvToppedUp = True})), Move (Just (freezeAction Attested 0)) Absent, advanceTo Attested 9]
                    labelled "freeze-transaction: " linesOf `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) linesOf `shouldSatisfy` any ("poisoned" `isInfixOf`)
                    filter (\l -> "not shown" `isInfixOf` l || "redeemer alone" `isInfixOf` l) (filter ("unclassified-transaction (" `isPrefixOf`) linesOf) `shouldBe` []
                    length ids `shouldBe` 3
                it (command <> " does not corroborate a Deposit whose payload does not decode") $ do
                    (linesOf, _) <- printed [Move (Just (PLC.Constr 0 [PLC.I 1, PLC.Constr 1 [PLC.List [PLC.I 7]], PLC.I 0])) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1, lvFrozen = False}))]
                    labelled "advance-transaction: " linesOf `shouldBe` []
                    filter ("unclassified-transaction (" `isPrefixOf`) linesOf `shouldSatisfy` any ("Deposit" `isInfixOf`)
                it (command <> " prints the action alone, and says so, only when the datum is not shown at all") $ do
                    (linesOf, ids) <- printed [Move (Just (advanceAction Attested 0)) Absent, advanceTo Attested 2]
                    labelled "advance-transaction: " linesOf `shouldBe` [i <> " (the spend redeemer alone: a datum of the move is not shown)" | i <- ids]
            )
            ["checkpoint", "status"]
    describe "the state of the identifier as the registry holds it: its sequence number, its witnesses and the registry's fault bound" $
        forM_ [(command, bound) | command <- ["checkpoint", "status"], bound <- [0, 1]] $ \(command, bound) ->
            it (command <> " prints them from the checkpoint the fold made and again from the checkpoint an advance made of it, on a registry whose fault bound is " <> show bound) $ do
                world <- Chain.newJointWorld bound 1_000
                bytes <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr" >>= BS.readFile
                opening <- either fail pure (parseInceptionExport bytes)
                events <- either fail pure (streamEvents bytes)
                case events of
                    initial : _ -> do
                        let runtime = Chain.runtimeOf noFaults world
                            deployed = Chain.worldDeployed world
                            identity = deployedIdentity deployed
                            record = deployedRecord deployed
                            token = either error id (registryToken identity)
                            printedNow = do
                                holding <- Chain.checkpointHolding world (Chain.keyOf opening) >>= \case [one] -> pure one; other -> fail ("not one holding: " <> show (length other))
                                session <- jointSession world runtime (const id) (fst holding)
                                blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
                                (code, out, err) <- runWith (stub session) (resolverOf token identity record) [command, "--aid", T.unpack (inceptionAid opening), "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprintFile, "--state-token", T.unpack (renderStateToken token)]
                                (code, err) `shouldBe` (ExitSuccess, "")
                                -- every line of the state is in the block after the keys: none is printed anywhere else
                                stateLinesAnywhere (lines out) `shouldBe` stateBlock (lines out)
                                pure (stateBlock (lines out), stateLinesOf (riMaxEquivocators identity) (snd holding))
                            -- the five witnesses of the inception the fixture signs, as the event spells them
                            inceptionWitnesses =
                                [ "BELkJVENFcDUYQf7zc7cQ2qm6yoft0kdhHX3CI8uWwMh"
                                , "BJBzc-p2LzI22MZiT8D11u8BaPm1aa80oRY2L2yKItcl"
                                , "BK8JFNRoGuvg-xC9ive3P5O7SWpnRxk-iLkmpoKWfoo4"
                                , "BLVVP8SoMur4yPrY8a5H2lnppiNRJxRQyLcsPBeOhcSs"
                                , "BNHoEPYdl41-7GxB-ra8e6iftDBNc_RNdrUj45GSAyZJ"
                                ]
                            -- the three witnesses the first rotation of the fixture adds, in the order the event lists them
                            handoverWitnesses =
                                [ "BPD1iZaZEmM3pAMJW4JE9bdkNv5_17J_Zhqh9L8i_nmD"
                                , "BL28w4ufezQ_noeSLR4l1X2xaYSWWh448WlP2Ga3JJCF"
                                , "BNBVr-Vgjit4SYclUnpiv0wjOL6m5PFJobTkuAMq7F4J"
                                ]
                        riMaxEquivocators identity `shouldBe` Just bound
                        booked <- registerRegistration runtime (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
                        _ <- foldedOrFail world (registeredOutput booked)
                        (folded, foldedState) <- printedNow
                        folded `shouldBe` foldedState
                        folded `shouldBe` ["sequence-number: 0"] <> ["witness: " <> w | w <- inceptionWitnesses] <> ["witness-threshold: 5", "fault-bound: " <> show bound]
                        _ <- advanceRegistration runtime (const (pure ())) (AdvanceRequest (Chain.worldBlueprint world) identity record (inceptionAid opening) bytes (const (pure (Right [streamRaw initial]))) walletAddress Nothing) >>= either (fail . show) pure
                        (advanced, advancedState) <- printedNow
                        advanced `shouldBe` advancedState
                        -- the advance is visible: the sequence number moved, and the fault bound is still the registry's
                        advanced `shouldSatisfy` (/= folded)
                        advanced `shouldSatisfy` ("sequence-number: 1" `elem`)
                        -- the handover of the fixture: the five witnesses of the inception are cut and three are added, the key is kept
                        advanced `shouldBe` ["sequence-number: 1"] <> ["witness: " <> w | w <- handoverWitnesses] <> ["witness-threshold: 1", "fault-bound: " <> show bound]
                        advanced `shouldSatisfy` (("fault-bound: " <> show bound) `elem`)
                    [] -> expectationFailure "expected the controlled inception"
    describe "the state of an identifier whose witnesses were handed over, the key kept" $ do
        let aid = "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
            -- three witnesses, in a stored order that is not the order of their spellings
            witnessKeys = [BS.replicate 32 0xff, BS.replicate 32 0, BS.replicate 32 1]
            witnessSpellings = ["BP" <> replicate 42 '_', "B" <> replicate 43 'A', "BAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"]
            handover = Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvSn = 3, lvEpoch = lvEpoch l + 1, lvKeys = (lvKeys l){kmWitnesses = witnessKeys, kmToad = 2}}))
            printedMoved command moves = do
                (w, shown, latest) <- movedWorld moves
                (outcome, out, err) <-
                    withFiles w $ \(resolver, arguments) ->
                        runWith (stub (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w]))) resolver ([command, "--aid", aid] <> arguments)
                (outcome, err) `shouldBe` (ExitSuccess, "")
                pure (lines out)
        forM_ ["checkpoint", "status"] $ \command -> do
            it (command <> " prints the sequence number, no witness and a zero threshold of an identifier with no witnesses") $ do
                linesOf <- printedMoved command []
                stateBlock linesOf `shouldBe` ["sequence-number: 0", "witness-threshold: 0", "fault-bound: none (the registry is not protected)"]
                -- an empty roster has no witness line anywhere in the output
                [l | l <- linesOf, "witness: " `isPrefixOf` l] `shouldBe` []
                stateLinesAnywhere linesOf `shouldBe` stateBlock linesOf
            it (command <> " prints the moved sequence number, one line for each witness in stored order, and their threshold, after the current keys and before the checkpoint output") $ do
                before <- printedMoved command []
                linesOf <- printedMoved command [handover]
                stateBlock linesOf
                    `shouldBe` ["sequence-number: 3"] <> ["witness: " <> w | w <- witnessSpellings] <> ["witness-threshold: 2", "fault-bound: none (the registry is not protected)"]
                stateLinesAnywhere linesOf `shouldBe` stateBlock linesOf
                -- the handover is visible: the sequence number moved and the witness lines changed, the key did not
                [l | l <- linesOf, "current-key: " `isPrefixOf` l] `shouldBe` [l | l <- before, "current-key: " `isPrefixOf` l]
                stateBlock linesOf `shouldSatisfy` (/= stateBlock before)
                linesOf `shouldSatisfy` any ("checkpoint-output: " `isPrefixOf`)
            it (command <> " does not print the checkpoint counter") $ do
                linesOf <- printedMoved command [handover]
                -- the handover moves the counter to 1 and the sequence number to 3
                linesOf `shouldSatisfy` ("sequence-number: 3" `elem`)
                filter (\l -> any (`isPrefixOf` l) ["epoch", "counter", "checkpoint-counter", "checkpoint-seq"]) linesOf `shouldBe` []
                linesOf `shouldSatisfy` (not . ("sequence-number: 1" `elem`))
            it (command <> " prints nothing of the state when no output holds the checkpoint") $ do
                w <- worldOf "case:B empty"
                let holdingNone = providerOf [] (const (Right []))
                    noneBooked = holdingNone{outputs = \case HoldingPolicy _ -> pure (Right (Evidenced [] Nothing)); query -> outputs holdingNone query}
                (outcome, out, _) <- withFiles w $ \(resolver, arguments) -> runWith (stub noneBooked) resolver ([command, "--aid", aid] <> arguments)
                outcome `shouldBe` ExitFailure 17
                lines out
                    `shouldBe` [ "source: http://provider.invalid/api/v1"
                               , "identifier: " <> aid
                               , "checkpoint: none (no output holds the active token of this identifier)"
                               , "status: read-unavailable"
                               , "reason: the provider shows no output with the registry's state token"
                               , "pending-requests: the provider shows none for this identifier"
                               ]
    describe "a link the provider cannot show" $
        it "returns the stored state marked not linked, names the link, and prints no digest" $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (outcome, out, _) <-
                withFiles w $ \(resolver, arguments) ->
                    runWith
                        (stub (providerOf [wHolding w] (shownBy w [wFold w] [wFold w])))
                        resolver
                        (["checkpoint", "--aid", aid] <> arguments)
            outcome `shouldBe` ExitSuccess
            let linesOf = lines out
            linesOf `shouldSatisfy` (("identifier: " <> aid) `elem`)
            linesOf `shouldSatisfy` (("current-key: " <> aid) `elem`)
            linesOf `shouldSatisfy` ("links: not linked" `elem`)
            linesOf `shouldSatisfy` ("failed-link: booking-transaction" `elem`)
            linesOf `shouldSatisfy` ("inception-digest: not established" `elem`)
            out `shouldSatisfy` (not . ("EFdfRKDdnvl3KoYGilKKR8p_ukC4sKLuf8YMJDPT9_8c" `isInfixOf`))
    describe "the registry of status and checkpoint is named as the four commands name it" $ do
        let tokenText = replicate 56 'a' <> "." <> replicate 64 'b'
            otherText = replicate 56 'a' <> "." <> replicate 64 'c'
            token = either (error . T.unpack) id (parseStateToken (T.pack tokenText))
            addressOf magic spelling = case parseStateToken (T.pack spelling) of
                Right asset | Just address <- renderRegistryAddress magic asset -> T.unpack address
                _ -> error "the token does not render as an address"
            readModeOf extra = do
                parsed <-
                    runParserOn
                        allCapabilities
                        Nothing
                        (Opt.settingsParser :: Opt.Parser Instructions)
                        (parseArgs (["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid", "--blueprint", "plutus.json"] <> extra))
                        EnvMap.empty
                        Nothing
                case parsed of
                    Right (Checkpoint _ flags) -> pure (registryReadMode flags)
                    other -> expectationFailure ("a checkpoint command was expected: " <> either show (const "another command") other) >> fail "no parse"
        it "reads the token with the network given" $
            readModeOf ["--state-token", tokenText, "--network-magic", "42"] >>= (`shouldBe` Right (ReadRegistry token "plutus.json" 42))
        it "reads the address as the token, and the network from the shared setting given beside it" $
            readModeOf ["--registry", addressOf 42 tokenText, "--network-magic", "42"] >>= (`shouldBe` Right (ReadRegistry token "plutus.json" 42))
        it "refuses an address beside a token that is not its own" $
            readModeOf ["--registry", addressOf 42 tokenText, "--state-token", otherText, "--network-magic", "42"] >>= (`shouldSatisfy` isLeft)
        describe "the network magic: supplied is told from inferred, as the write commands tell it (NOTE-219)" $
            forM_ ["checkpoint", "status"] $ \command -> do
                let modeOf extra = do
                        parsed <-
                            runParserOn
                                allCapabilities
                                Nothing
                                (Opt.settingsParser :: Opt.Parser Instructions)
                                (parseArgs ([command, "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid", "--blueprint", "plutus.json"] <> extra))
                                EnvMap.empty
                                Nothing
                        case parsed of
                            Right (Checkpoint _ flags) -> pure (registryReadMode flags)
                            Right (Status _ flags) -> pure (registryReadMode flags)
                            other -> expectationFailure ("a " <> command <> " command was expected: " <> either show (const "another command") other) >> fail "no parse"
                it (command <> ": an address of magic 42 beside an explicit --network-magic 1 is refused, before any provider is reached") $ do
                    modeOf ["--registry", addressOf 42 tokenText, "--network-magic", "1"] >>= (`shouldSatisfy` isLeft)
                    (outcome, _, err) <- runWith unreached (trapResolver "the registry was resolved") [command, "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid/api/v1", "--blueprint", "plutus.json", "--registry", addressOf 42 tokenText, "--network-magic", "1"]
                    outcome `shouldBe` ExitFailure 1
                    err `shouldSatisfy` ("registry-incomplete" `isInfixOf`)
                it (command <> ": the same address beside its own token and the shared network setting reads that network") $
                    modeOf ["--registry", addressOf 42 tokenText, "--state-token", tokenText, "--network-magic", "42"] >>= (`shouldBe` Right (ReadRegistry token "plutus.json" 42))
                it (command <> ": an address or a token with no network setting is refused naming it, and a supplied magic is kept") $ do
                    forM_ [["--registry", addressOf 42 tokenText], ["--state-token", tokenText]] (modeOf >=> (`shouldSatisfy` either ("--network-magic" `isInfixOf`) (const False)))
                    modeOf ["--registry", addressOf 42 tokenText, "--network-magic", "42"] >>= (`shouldBe` Right (ReadRegistry token "plutus.json" 42))
                    modeOf ["--state-token", tokenText, "--network-magic", "42"] >>= (`shouldBe` Right (ReadRegistry token "plutus.json" 42))
        it "refuses an empty --network-time by name, as the registry commands refuse it, and accepts a named directory" $
            forM_ ["checkpoint", "status"] $ \command -> do
                let parse extra =
                        runParserOn
                            allCapabilities
                            Nothing
                            (Opt.settingsParser :: Opt.Parser Instructions)
                            (parseArgs ([command, "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid", "--blueprint", "plutus.json", "--state-token", unknownToken] <> extra))
                            EnvMap.empty
                            Nothing
                parse ["--network-time", ""] >>= \case
                    Left failure -> show failure `shouldSatisfy` ("--network-time needs a nonempty value" `isInfixOf`)
                    Right _ -> expectationFailure (command <> ": an empty --network-time was accepted")
                accepted <- either (const False) (const True) <$> parse ["--network-time", "network-time-directory"]
                accepted `shouldBe` True
        it "refuses the retired record files, by name, as flags no longer read" $
            forM_ ["--release-identity", "--reference-record"] $ \flag -> do
                parsed <-
                    runParserOn
                        allCapabilities
                        Nothing
                        (Opt.settingsParser :: Opt.Parser Instructions)
                        (parseArgs ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid", flag, "x.json"])
                        EnvMap.empty
                        Nothing
                case parsed of
                    Left failure -> (flag, flag `isInfixOf` show failure) `shouldBe` (flag, True)
                    Right _ -> expectationFailure (flag <> ": a retired flag was accepted")
    describe "refusals" $ do
        it "refuses a registry without the blueprint, and a blueprint without the registry" $ do
            forM_ [["--state-token", unknownToken], ["--blueprint", "plutus.json"]] $ \partial -> do
                (outcome, _, err) <- runWith unreached (trapResolver "the registry was resolved") (["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid/api/v1"] <> partial)
                (partial, outcome) `shouldBe` (partial, ExitFailure 1)
                (partial, "registry-incomplete" `isInfixOf` err) `shouldBe` (partial, True)
        it "refuses the first deployment's backend flags, which no command reads any more" $
            forM_ ["--endpoint", "--backend", "--store", "--manifest", "--board-manifest", "--koios-token"] $ \flag -> do
                parsed <-
                    runParserOn
                        allCapabilities
                        Nothing
                        (Opt.settingsParser :: Opt.Parser Instructions)
                        (parseArgs ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid", "--state-token", unknownToken, "--blueprint", "plutus.json", flag, "x"])
                        EnvMap.empty
                        Nothing
                (flag, either (const True) (const False) parsed) `shouldBe` (flag, True)
        it "refuses a line that names no registry, before the chain is asked" $ do
            (outcome, _, err) <- runWith unreached (trapResolver "the registry was resolved") ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--koios-url", "http://provider.invalid"]
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("registry-not-selected" `isInfixOf`)
        it "names a blueprint that cannot be read before the chain is asked, and a registry the chain does not resolve" $ do
            let token = unknownToken
                aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (blueprintOutcome, _, blueprintErr) <-
                runWith unreached (trapResolver "the registry was resolved before the blueprint was read") ["checkpoint", "--aid", aid, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--state-token", token, "--blueprint", "absent-blueprint.json"]
            blueprintOutcome `shouldBe` ExitFailure 1
            blueprintErr `shouldSatisfy` ("blueprint-unreadable: absent-blueprint.json" `isInfixOf`)
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            (unresolvedOutcome, _, unresolvedErr) <-
                runWith unreached (\_ _ _ _ -> pure (Left "registry-unresolved: the chain holds no mint record of the state token")) ["checkpoint", "--aid", aid, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--state-token", token, "--blueprint", blueprint]
            unresolvedOutcome `shouldBe` ExitFailure 1
            unresolvedErr `shouldSatisfy` ("registry-unresolved" `isInfixOf`)
        it "refuses an identifier that is not one complete qualified identifier" $ do
            w <- worldOf "reference:I01"
            (outcome, _, err) <- withFiles w $ \(resolver, arguments) -> runWith (stub (honest w)) resolver (["checkpoint", "--aid", "not-an-identifier"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("aid-invalid" `isInfixOf`)

{- | The provider session over the chain of a joint world: the transactions it accepted, read by id, and the outputs
holding the reference, each passed through a transformation.
-}
jointSession :: Chain.World -> RegistryRuntime -> (TxIn -> TxOut ConwayEra -> TxOut ConwayEra) -> TxIn -> IO (Session NoWitness IO)
jointSession = jointSessionAltering id

jointSessionAltering :: (ConwayTx -> ConwayTx) -> Chain.World -> RegistryRuntime -> (TxIn -> TxOut ConwayEra -> TxOut ConwayEra) -> TxIn -> IO (Session NoWitness IO)
jointSessionAltering alter world runtime transform ref = do
    txs <- map alter <$> Chain.accepted world
    let made = Map.fromList (concatMap producedBy txs)
        decode tx = do
            let original = historical tx (Map.toList (Map.restrictKeys made (tx ^. bodyTxL . inputsTxBodyL)))
                wire = serialize' (eraProtVerHigh @ConwayEra) tx
            case decodeFullAnnotator (eraProtVerHigh @ConwayEra) "transaction" decCBOR (BSL.fromStrict wire) of
                Right decoded -> pure original{historicalCbor = wire, historicalTx = decoded}
                Left failure -> fail ("the transaction bytes do not decode: " <> show failure)
    history <- traverse decode txs
    held <- map (\(input, out) -> (input, transform input out)) . Map.toList <$> rtOutputs runtime (Set.singleton ref)
    let base = providerOf held (const (Right history))
    pure
        base
            { outputs = \query -> case query of
                AtTxIn ix -> Right . (`Evidenced` Nothing) . map (\(input, out) -> (input, transform input out)) . Map.toList <$> rtOutputs runtime (Set.singleton ix)
                _ -> outputs base query
            }

{- | A registry whose checkpoint was moved after the offered export was made, by a transaction the history walk cannot classify: what a
command needs to be asked about it.
-}
data Stopped = Stopped
    { stoppedWorld :: Chain.World
    , stoppedRuntime :: RegistryRuntime
    , stoppedSession :: Session NoWitness IO
    , stoppedResolver :: RegistryResolver
    , stoppedToken :: Asset
    , stoppedAid :: T.Text
    , stoppedBlueprint :: FilePath
    , stoppedPath :: FilePath
    -- ^ where the export a command is offered is written
    , stoppedHandedOver :: BS.ByteString
    -- ^ the export up to the event that made the move
    , stoppedExport :: BS.ByteString
    -- ^ the export with the event after it
    , stoppedMove :: String
    -- ^ the id of the transaction that made the move
    }

-- | The registry booked, folded and advanced once, its advance showing the redeemer given in place of the one it spent the checkpoint with.
stoppedAtAMove :: PLC.Data -> (Stopped -> IO ()) -> IO ()
stoppedAtAMove redeemer asking = do
    world <- Chain.newJointWorld 1 1_000
    bytes <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr" >>= BS.readFile
    opening <- either fail pure (parseInceptionExport bytes)
    events <- either fail pure (streamEvents bytes)
    second <- case events of
        [_, _, later] -> pure later
        _ -> fail "the fixture has three events"
    withSystemTempDirectory "unclassified-move" $ \dir -> do
        let runtime = Chain.runtimeOf noFaults world
            deployed = Chain.worldDeployed world
            identity = deployedIdentity deployed
            record = deployedRecord deployed
            blueprint = Chain.worldBlueprint world
            token = either error id (registryToken identity)
            aid = inceptionAid opening
        blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
        booked <- registerRegistration runtime (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
        _ <- foldedOrFail world (registeredOutput booked)
        let handedOver = fst (BS.breakSubstring (streamRaw second) bytes)
        advanced <- advanceRegistration runtime (const (pure ())) (AdvanceRequest blueprint identity record aid handedOver (const (pure (Right (take 1 (map streamRaw events))))) walletAddress Nothing) >>= either (fail . show) pure
        let TxIn producing _ = advancedSuccessor advanced
        session <- jointSessionAltering (carrying redeemer producing) world runtime (const id) (advancedSuccessor advanced)
        asking
            Stopped
                { stoppedWorld = world
                , stoppedRuntime = runtime
                , stoppedSession = session
                , stoppedResolver = resolverOf token identity record
                , stoppedToken = token
                , stoppedAid = aid
                , stoppedBlueprint = blueprintFile
                , stoppedPath = dir </> "offered.cesr"
                , stoppedHandedOver = handedOver
                , stoppedExport = bytes
                , stoppedMove = T.unpack (renderTransactionId producing)
                }

{- | The redeemers a move can carry that the walk does not classify, and what is then said of the transaction: one this version does not know, and one whose
fields are not those of its action.
-}
unclassifiable :: [(String, PLC.Data, String -> String)]
unclassifiable =
    [
        ( "a redeemer this version does not know"
        , PLC.Constr 99 []
        , \move -> "transaction " <> move <> " spends the checkpoint with a redeemer this version does not know (number 99), so the move is not classified"
        )
    ,
        ( "a redeemer whose fields are not those of its action"
        , PLC.Constr 4 [PLC.B "x"]
        , \move -> "the move of the checkpoint by transaction " <> move <> " is not classified: the spend action of constructor 4 does not have the fields of that action"
        )
    ]

-- | The transaction of that identifier with its spend redeemer replaced: a redeemer is a witness, so the identifier stays.
carrying :: PLC.Data -> TxId -> ConwayTx -> ConwayTx
carrying redeemer named tx
    | txIdTx tx /= named = tx
    | otherwise = tx & witsTxL . rdmrsTxWitsL %~ \(Redeemers made) -> Redeemers (Map.mapWithKey replaced made)
  where
    replaced purpose kept@(_, units) = case purpose of
        ConwaySpending _ -> (Data redeemer, units)
        _ -> kept

{- | The lines the commands print for the state a checkpoint output holds, read from the datum on the chain: the
sequence number of the event, a line for each witness in stored order, their threshold and the registry's fault bound.
-}
stateLinesOf :: Maybe Natural -> TxOut ConwayEra -> [String]
stateLinesOf bound out = case inlineDatumOf out >>= checkpointDatumFromData of
    Just (V2 CheckpointLive{lvSn, lvKeys = KeyMaterial{kmWitnesses, kmToad}}) ->
        ["sequence-number: " <> show lvSn]
            <> ["witness: " <> B8.unpack (qb64WitnessVerkey key) | key <- kmWitnesses]
            <> ["witness-threshold: " <> show kmToad, faultBoundLine bound]
    _ -> error "the checkpoint output holds a live datum"

-- | The line that tells the registry's fault bound: the number, or that the registry has none.
faultBoundLine :: Maybe Natural -> String
faultBoundLine = maybe "fault-bound: none (the registry is not protected)" (\n -> "fault-bound: " <> show n)

-- | Every line of the state a command prints, wherever it stands in the output.
stateLinesAnywhere :: [String] -> [String]
stateLinesAnywhere = filter (\l -> any (`isPrefixOf` l) ["sequence-number: ", "witness: ", "witness-threshold: ", "fault-bound: "])

-- | What a command prints between its last @current-key:@ line and its @checkpoint-output:@ line.
stateBlock :: [String] -> [String]
stateBlock linesOf =
    takeWhile (not . ("checkpoint-output: " `isPrefixOf`)) $
        dropWhile ("current-key: " `isPrefixOf`) (dropWhile (not . ("current-key: " `isPrefixOf`)) linesOf)

-- | The opener a command is given: the session of a stub, in place of a provider.
stub :: Session NoWitness IO -> ProviderReadOpener
stub session _ use = use (providerOver session)

-- | An opener that must not be reached.
unreached :: ProviderReadOpener
unreached _ _ = fail "the provider was reached"

{- | Run the production parser and the production dispatcher on arguments, with no
environment and no configuration file, over the resolver given for the registry the arguments name: the exit,
what was printed, and what was printed as an error.
-}
runWith :: ProviderReadOpener -> RegistryResolver -> [String] -> IO (ExitCode, String, String)
runWith opener resolver args = do
    parsed <-
        runParserOn
            allCapabilities
            Nothing
            (Opt.settingsParser :: Opt.Parser Instructions)
            (parseArgs args)
            EnvMap.empty
            Nothing
    instructions <- case parsed of
        Right instructions -> pure instructions
        Left failure -> expectationFailure ("the arguments did not parse: " <> show failure) >> fail "no parse"
    ((outcome, out), err) <-
        capturing stderr . capturing stdout $
            fromLeft ExitSuccess <$> (try (runInstructionsWith opener resolver instructions) :: IO (Either ExitCode ()))
    pure (outcome, out, err)

{- | The release identity, the reference record and the blueprint the command is given for the
registry of a world, written to a directory that is removed after.
-}
withFiles :: World -> ((RegistryResolver, [String]) -> IO a) -> IO a
withFiles w use = do
    -- the world is a registry of the attested generation (the shared booking helpers retargeted it), so its blueprint and its
    -- record are the attested generation's: the two attestation policies of the record are those the registry derives
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let registry = scRegistry (wScenario w)
        identity = releaseIdentityOf (deploymentTerms registry) (deploymentScripts registry)
        hashOf = BS.replicate 28
        reference n = ScriptReference (OutputReference (BS.replicate 32 n) 0) (hashOf n)
        applicationPolicy = rlApplicationPolicy (riRelease identity)
        record =
            ReferenceRecord
                { recordNetwork = riNetwork identity
                , recordApplication = ScriptReference (OutputReference (BS.replicate 32 0x62) 0) applicationPolicy
                , recordState = ScriptReference (OutputReference (BS.replicate 32 0x63) 0) (rlStatePolicy (riRelease identity))
                , recordAttestation = reference 0x64
                , recordHashProof = reference 0x65
                , recordChunkCertificate = ScriptReference (OutputReference (BS.replicate 32 0x6c) 0) . Script.scriptHashBytes . artifactScriptHash <$> observerChunkCertificate (scriptsObservers (deploymentScripts registry))
                , recordCheckpoint = ScriptReference (OutputReference (BS.replicate 32 0x66) 0) (riCheckpointValidator identity)
                , recordFactPolicy = ScriptReference (OutputReference (BS.replicate 32 0x6a) 0) . scriptHashBytes . artifactScriptHash . attestationFact <$> deploymentPolicies registry
                , recordChangePolicy = ScriptReference (OutputReference (BS.replicate 32 0x6b) 0) . scriptHashBytes . artifactScriptHash . attestationChange <$> deploymentPolicies registry
                , recordClaimPolicy = Just (ScriptReference (OutputReference (BS.replicate 32 0x6d) 0) (Script.scriptHashBytes (artifactScriptHash (scriptsClaim (deploymentScripts registry)))))
                , recordConfiguration = OutputReference (BS.replicate 32 0x67) 1
                , recordRegistryState = OutputReference (BS.replicate 32 0x68) 0
                , recordGenesis = BS.replicate 32 0x69
                }
    let token = either error id (registryToken identity)
    use
        ( resolverOf token identity record
        ,
            [ "--koios-url"
            , "http://provider.invalid/api/v1"
            , "--network-magic"
            , "1"
            , "--state-token"
            , T.unpack (renderStateToken token)
            , "--blueprint"
            , blueprint
            ]
        )

-- | The deployment of the one registry a spec built, returned for its own token only: a token that names another registry does not resolve.
resolverOf :: Asset -> ReleaseIdentity -> ReferenceRecord -> RegistryResolver
resolverOf token identity record _settings _ledger _blueprint asked
    | asked == token = pure (Right (identity, record))
    | otherwise = pure (Left "registry-unresolved: the chain holds no mint record of the state token")

-- | A token no registry has, in the spelling the commands read: a 28-byte policy and a 32-byte name, in hex.
unknownToken :: String
unknownToken = replicate 56 'a' <> "." <> replicate 64 'b'

-- | A booking that waits, as the run that made it left it on the chain.
data Booking = Booking
    { bookedAt :: TxIn
    , bookedDeposit :: Integer
    , bookedDeadline :: Integer
    }

pendingLines :: [String] -> [String]
pendingLines = filter (\l -> any (`isPrefixOf` l) ["pending-request: ", "pending-requests: "])

-- | The line a booking is listed with, without the instant in words: the output, the deposit and the deadline in milliseconds.
pendingLine :: Booking -> String
pendingLine booking =
    "pending-request: "
        <> renderTxIn (bookedAt booking)
        <> " (booked, not folded yet), deposit "
        <> show (bookedDeposit booking)
        <> " lovelace, deadline "
        <> renderInstantUtc (bookedDeadline booking)
        <> " ("
        <> show (bookedDeadline booking)
        <> " ms)"

-- | The line of a booking past its deadline: what it can no longer do, what is still locked, and the command that returns it.
pastLine :: Booking -> String
pastLine booking =
    "pending-request: "
        <> renderTxIn (bookedAt booking)
        <> " (booked, past its deadline: it can no longer be folded; its deposit is still locked until it is returned: ckeri registry return --request "
        <> renderTxIn (bookedAt booking)
        <> "), deposit "
        <> show (bookedDeposit booking)
        <> " lovelace, deadline "
        <> renderInstantUtc (bookedDeadline booking)
        <> " ("
        <> show (bookedDeadline booking)
        <> " ms)"

-- | A session that answers from what the world's chain holds when it is asked, with its tip and the tip's time.
live :: Chain.World -> IO (Session NoWitness IO)
live world = do
    chain <- readIORef (Chain.worldChain world)
    history <- Chain.accepted world
    served <- sessionOf (Chain.runtimeOf noFaults world) chain history
    pure served{outputs = \query -> readIORef (Chain.worldChain world) >>= \now -> outputs (outputsSession (chainOutputs now)) query}

{- | A world in which the identifier of the single-key export was booked so many times and nothing folded, with a way to run both
read commands, which must print the same, on a session and for the identifier of an export.
-}
withBookings :: Int -> ((Session NoWitness IO -> FilePath -> IO (ExitCode, [String])) -> Chain.World -> [Booking] -> IO a) -> IO a
withBookings times use = do
    world <- Chain.newAttestedWorld 1_000
    opening <- Chain.loadExport "kli-export-single.cesr"
    blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let deployed = Chain.worldDeployed world
        identity = deployedIdentity deployed
        token = either error id (registryToken identity)
        resolver = resolverOf token identity (deployedRecord deployed)
    bookings <- replicateM times $ do
        booked <- registerRegistration (Chain.runtimeOf noFaults world) (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
        chain <- readIORef (Chain.worldChain world)
        datum <- maybe (fail "the booking holds no registration") pure (Map.lookup (registeredOutput booked) (chainOutputs chain) >>= registrationOfOutput)
        pure (Booking (registeredOutput booked) (requestDeposit datum) (requestProcessDeadline datum))
    let listed session export = do
            aid <- inceptionAid <$> Chain.loadExport export
            let args = ["--aid", T.unpack aid, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprintFile, "--state-token", T.unpack (renderStateToken token)]
            [(code, out, _), (codeS, outS, _)] <- forM ["checkpoint", "status"] $ \command -> runWith (stub session) resolver (command : args)
            (codeS, outS) `shouldBe` (code, out)
            pure (code, lines out)
    use listed world bookings
