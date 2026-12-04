{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryReadbackCommandSpec
Description : @ckeri checkpoint@ and @ckeri status@ read the rebuilt registry by the identifier as signed

The arguments go through the production parser and the production dispatcher,
with the provider replaced by the transactions the builders wrote. The first
control is the command as it was: a basic-prefix identifier is refused as
malformed on the first deployment's route, which stays on its pinned codecs. The
registry mode is chosen by the release identity, the reference record and the
blueprint; it prints the stored identifier and ordered keys and the references
that tie them to the booking, or names the link that could not be followed.
-}
module Cardano.KERI.Deployment.RegistryReadbackCommandSpec (spec) where

import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.CLI (Instructions (..), runInstructionsWith)
import Cardano.KERI.ChainQuery.ReleaseIdentity (encodeReleaseIdentity)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), StreamEvent (..), parseInceptionExport, streamEvents)
import Cardano.KERI.Deployment.RegistryAdvance (AdvanceRequest (..), Advanced (..), advanceRegistration)
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryBookingCommand (KoiosReadOpener, RegistryReadMode (..), registryReadMode)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (Scenario (..))
import Cardano.KERI.Deployment.RegistryChain (RegistryRuntime (..), deriveRecordedDeployment)
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..), releaseIdentityOf)
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryFiles (
    ReferenceRecord (..),
    ScriptReference (..),
    encodeReferenceRecord,
    writeDeploymentFiles,
 )
import Cardano.KERI.Deployment.RegistryFold (FoldDone (..), FoldInput (..), foldBookedRequest)
import Cardano.KERI.Deployment.RegistryReadback (Acquirer (..), writerOf)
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
import Cardano.KERI.Deployment.RegistryRegister (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.RegistrySnapshot (Snapshot (..))
import Cardano.KERI.Deployment.RegistryTransactions (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryTransactionsSpec (producedBy)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), loadBlueprint, scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Exception (try)
import Control.Monad (forM_)
import Data.Aeson (object, toJSON, (.=))
import Data.ByteString qualified as BS
import Data.ByteString.Builder (byteStringHex, toLazyByteString)
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.Either (fromLeft)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((^.))
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Run (runParserOn)
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Provider.Koios.Wire qualified as Wire
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (HistoricalTransaction (..), OutputQuery (..), Session (..))
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "ckeri checkpoint and ckeri status over the rebuilt registry" $ do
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
                    identityFile = dir </> "identity.json"
                    recordFile = dir </> "record.json"
                    path = dir </> "offered.cesr"
                    beforeEvent event = fst (BS.breakSubstring (streamRaw event) bytes)
                blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
                writeDeploymentFiles identityFile recordFile identity record >>= either (fail . show) pure
                booked <- registerRegistration runtime (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
                folded <- foldBookedRequest runtime (const (pure ())) (FoldInput blueprint identity record (registeredOutput booked) (Snapshot "empty" [] []) Chain.folderAddress) >>= either (fail . show) pure
                registry <- either (fail . show) pure (deriveRecordedDeployment blueprint identity record)
                let sessionAt ref = do
                        txs <- Chain.accepted world
                        let made = Map.fromList (concatMap producedBy txs)
                            decode tx = do
                                let original = historical tx (Map.toList (Map.restrictKeys made (tx ^. bodyTxL . inputsTxBodyL)))
                                    wire = serialize' (eraProtVerHigh @ConwayEra) tx
                                    encoded = TE.decodeUtf8 (BSL.toStrict (toLazyByteString (byteStringHex wire)))
                                    response = toJSON [object ["tx_hash" .= Wire.txIdHex (historicalId original), "cbor" .= encoded]]
                                case Wire.decodeTxCbors response of
                                    Right [row] -> pure original{historicalCbor = Wire.txCborBytes row, historicalTx = Wire.txCborTx row}
                                    other -> fail ("Koios tx_cbor decoding failed: " <> show other)
                        history <- traverse decode txs
                        held <- Map.toList <$> rtOutputs runtime (Set.singleton ref)
                        let base = providerOf held (const (Right history))
                            session =
                                base
                                    { outputs = \query -> case query of
                                        AtTxIn ix -> Right . (`Evidenced` Nothing) . Map.toList <$> rtOutputs runtime (Set.singleton ix)
                                        _ -> outputs base query
                                    }
                        pure session
                    probe command ref offered = do
                        BS.writeFile path offered
                        session <- sessionAt ref
                        runWith (stub session) [command, "--aid", T.unpack (inceptionAid opening), "--koios-url", "http://provider.invalid", "--blueprint", blueprintFile, "--release-identity", identityFile, "--reference-record", recordFile, "--qualified-export", path]
                    verifies ref offered = forM_ ["checkpoint", "status"] $ \command -> do
                        (code, out, err) <- probe command ref offered
                        (code, err) `shouldBe` (ExitSuccess, "")
                        out `shouldSatisfy` ("qualified-prefix: verified" `isInfixOf`)
                    refuses ref offered = do
                        (code, out, _) <- probe "checkpoint" ref offered
                        code `shouldBe` ExitFailure 1
                        out `shouldSatisfy` (not . ("qualified-prefix: verified" `isInfixOf`))
                    foldedRef = TxIn (doneFold folded) (TxIx 0)
                verifies foldedRef (beforeEvent handover)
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
            _ -> expectationFailure "expected the controlled inception and two rotations"
    forM_ ["KERI_CHECKPOINT_BLUEPRINT", "KERI_HISTORICAL_ATTESTED_BLUEPRINT"] $ \generation ->
        it ("reads " <> generation <> " and refuses protected qualification of its state") $ do
            artifact <- getEnv generation
            archived <- loadBlueprint artifact >>= either fail pure
            world <- Chain.newWorldOver archived 1_000
            let deployed = Chain.worldDeployed world
                identity = deployedIdentity deployed
                record = deployedRecord deployed
                aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            -- Give the attested reader the current source build, as a caller
            -- upgrading the package would. The observer retains its own artifact.
            primary <- if generation == "KERI_CHECKPOINT_BLUEPRINT" then pure artifact else getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "historical-reader" $ \dir -> do
                let identityFile = dir </> "identity.json"
                    recordFile = dir </> "record.json"
                    args = ["--aid", aid, "--koios-url", "http://provider.invalid", "--blueprint", primary, "--release-identity", identityFile, "--reference-record", recordFile]
                writeDeploymentFiles identityFile recordFile identity record >>= either (fail . show) pure
                forM_ ["checkpoint", "status"] $ \command -> do
                    (code, out, err) <- runWith (stub (providerOf [] (const (Right [])))) (command : args)
                    (code, err) `shouldBe` (ExitSuccess, "")
                    out `shouldSatisfy` ("checkpoint: none" `isInfixOf`)
                    (refused, _, why) <- runWith unreached (command : args <> ["--qualified-export", "supplied.cesr"])
                    refused `shouldBe` ExitFailure 1
                    why `shouldSatisfy` ("historical registry cannot qualify a prefix" `isInfixOf`)
                let unknown = BS.replicate 28 0xff
                    unknownRecord = record{recordCheckpoint = (recordCheckpoint record){scriptHash = unknown}}
                BS.writeFile identityFile (encodeReleaseIdentity identity{riCheckpointValidator = unknown})
                BS.writeFile recordFile (encodeReferenceRecord unknownRecord)
                (failed, _, reason) <- runWith unreached ("checkpoint" : args)
                failed `shouldBe` ExitFailure 1
                reason `shouldSatisfy` ("checkpoint-validator" `isInfixOf`)
    forM_ ["checkpoint", "status"] $ \command ->
        it (command <> " refuses a historical registry for qualified verification") $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (outcome, _, err) <- withFiles w $ \arguments ->
                runWith unreached ([command, "--aid", aid, "--qualified-export", "supplied.cesr"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("historical registry cannot qualify a prefix" `isInfixOf`)
    describe "the command as it was: the first deployment, on its pinned codecs" $
        mapM_
            ( \aid -> it ("refuses " <> aid <> " as not an E-code identifier") $ do
                (outcome, _, err) <- runWith unreached ["checkpoint", "--aid", aid, "--endpoint", "http://127.0.0.1:9"]
                outcome `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("AID must be one 44-character KERI E-code identifier" `isInfixOf`)
            )
            ["BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"]
    describe "the packaged environment does not choose the registry" $
        it "reads the first deployment when only CKERI_BLUEPRINT is set, as the packaged ckeri exports it" $ do
            parsed <-
                runParserOn
                    allCapabilities
                    Nothing
                    (Opt.settingsParser :: Opt.Parser Instructions)
                    (parseArgs ["checkpoint", "--aid", "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw", "--endpoint", "http://127.0.0.1:9"])
                    (EnvMap.parse [("CKERI_BLUEPRINT", "/packaged/plutus.json")])
                    Nothing
            case parsed of
                Right (Checkpoint _ flags) -> registryReadMode flags `shouldBe` Right ReadFirstDeployment
                other -> expectationFailure ("a checkpoint command was expected: " <> either show (const "another command") other)
    describe "the rebuilt registry, chosen by the release identity, the reference record and the blueprint" $
        mapM_
            ( \(name, aid, keys, said) ->
                mapM_
                    ( \command -> it (command <> " " <> show name) $ do
                        w <- worldOf name
                        (outcome, out, _) <-
                            withFiles w $ \arguments ->
                                runWith (stub (honest w)) ([command, "--aid", B8.unpack aid] <> arguments)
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
    describe "both entry points reach the same reader" $
        it "prints the same lines for status and checkpoint" $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (_, viaCheckpoint, _) <- withFiles w $ \arguments -> runWith (stub (honest w)) (["checkpoint", "--aid", aid] <> arguments)
            (_, viaStatus, _) <- withFiles w $ \arguments -> runWith (stub (honest w)) (["status", "--aid", aid] <> arguments)
            viaStatus `shouldBe` viaCheckpoint
    describe "a checkpoint moved after its fold, by the actions the validator's wire carries" $
        mapM_
            ( \command -> do
                let aid = "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
                    printed moves = do
                        (w, shown, latest) <- movedWorld moves
                        (outcome, out, _) <-
                            withFiles w $ \arguments ->
                                runWith (stub (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w]))) ([command, "--aid", aid] <> arguments)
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
    describe "a link the provider cannot show" $
        it "returns the stored state marked not linked, names the link, and prints no digest" $ do
            w <- worldOf "reference:I01"
            let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            (outcome, out, _) <-
                withFiles w $ \arguments ->
                    runWith
                        (stub (providerOf [wHolding w] (shownBy w [wFold w] [wFold w])))
                        (["checkpoint", "--aid", aid] <> arguments)
            outcome `shouldBe` ExitSuccess
            let linesOf = lines out
            linesOf `shouldSatisfy` (("identifier: " <> aid) `elem`)
            linesOf `shouldSatisfy` (("current-key: " <> aid) `elem`)
            linesOf `shouldSatisfy` ("links: not linked" `elem`)
            linesOf `shouldSatisfy` ("failed-link: booking-transaction" `elem`)
            linesOf `shouldSatisfy` ("inception-digest: not established" `elem`)
            out `shouldSatisfy` (not . ("EFdfRKDdnvl3KoYGilKKR8p_ukC4sKLuf8YMJDPT9_8c" `isInfixOf`))
    describe "the record's attestation policies are those of the selected deployment, bound before any provider is read" $ do
        let aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            refusedAs reason change = do
                w <- worldOf "reference:I01"
                forM_ ["checkpoint", "status"] $ \command -> do
                    (outcome, out, err) <- withRecordAs change w $ \arguments -> runWith unreached ([command, "--aid", aid] <> arguments)
                    (command, outcome, out) `shouldBe` (command, ExitFailure 1, "")
                    (command, "deployment-refused: " `isInfixOf` err || "files" `isInfixOf` err, reason `isInfixOf` err) `shouldBe` (command, True, True)
            flipped (ScriptReference output hash) = ScriptReference output (BS.map (+ 1) hash)
        it "reads over the record whose two policy hashes are the derivation's (the control)" $ do
            w <- worldOf "reference:I01"
            (outcome, out, _) <- withFiles w $ \arguments -> runWith (stub (honest w)) (["checkpoint", "--aid", aid] <> arguments)
            outcome `shouldBe` ExitSuccess
            out `shouldSatisfy` ("links: complete" `isInfixOf`)
        it "refuses a record whose fact policy hash is not the derivation's, naming the other policies" $
            refusedAs "the record names other attestation policies than the blueprint derives" (\r -> r{recordFactPolicy = flipped <$> recordFactPolicy r})
        it "refuses a record whose change policy hash is not the derivation's" $
            refusedAs "the record names other attestation policies than the blueprint derives" (\r -> r{recordChangePolicy = flipped <$> recordChangePolicy r})
        it "refuses a record that names a fact policy and no change policy, and the reverse" $ do
            refusedAs "change_policy" (\r -> r{recordChangePolicy = Nothing})
            refusedAs "fact_policy" (\r -> r{recordFactPolicy = Nothing})
        it "refuses a record of the deployed generation, which names no attestation policy, beside the attested blueprint" $
            refusedAs "the blueprint is of the attested generation, and the record names no attestation policies" (\r -> r{recordFactPolicy = Nothing, recordChangePolicy = Nothing})

    describe "refusals" $ do
        it "refuses a registry file setting without the other two" $ do
            (outcome, _, err) <- runWith unreached ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--release-identity", "identity.json"]
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("registry-files-incomplete" `isInfixOf`)
        it "refuses the first deployment's backends beside the rebuilt registry" $ do
            w <- worldOf "reference:I01"
            (outcome, _, err) <-
                withFiles w $ \arguments ->
                    runWith unreached (["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--endpoint", "http://127.0.0.1:9"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("registry-read-needs-the-provider" `isInfixOf`)
        it "names a blueprint that cannot be read, and a release identity that cannot be read" $ do
            (blueprintOutcome, _, blueprintErr) <-
                runWith unreached ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--release-identity", "absent-identity.json", "--reference-record", "absent-record.json", "--blueprint", "absent-blueprint.json"]
            blueprintOutcome `shouldBe` ExitFailure 1
            blueprintErr `shouldSatisfy` ("blueprint-invalid: absent-blueprint.json" `isInfixOf`)
            blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            (filesOutcome, _, filesErr) <-
                runWith unreached ["checkpoint", "--aid", "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ", "--release-identity", "absent-identity.json", "--reference-record", "absent-record.json", "--blueprint", blueprint]
            filesOutcome `shouldBe` ExitFailure 1
            filesErr `shouldSatisfy` ("deployment-files-invalid" `isInfixOf`)
        it "refuses an identifier that is not one complete qualified identifier" $ do
            w <- worldOf "reference:I01"
            (outcome, _, err) <- withFiles w $ \arguments -> runWith (stub (honest w)) (["checkpoint", "--aid", "not-an-identifier"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("aid-invalid" `isInfixOf`)

-- | The opener a command is given: the session of a stub, in place of Koios.
stub :: Session NoWitness IO -> KoiosReadOpener
stub session _ use = use (Acquirer (\act -> Right <$> act session))

-- | An opener that must not be reached.
unreached :: KoiosReadOpener
unreached _ _ = fail "the provider was reached"

{- | Run the production parser and the production dispatcher on arguments, with no
environment and no configuration file: the exit, what was printed, and what was
printed as an error.
-}
runWith :: KoiosReadOpener -> [String] -> IO (ExitCode, String, String)
runWith opener args = do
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
            fromLeft ExitSuccess <$> (try (runInstructionsWith opener instructions) :: IO (Either ExitCode ()))
    pure (outcome, out, err)

{- | The release identity, the reference record and the blueprint the command is given for the
registry of a world, written to a directory that is removed after.
-}
withFiles :: World -> ([String] -> IO a) -> IO a
withFiles = withRecordAs id

{- | As 'withFiles', over the record the function makes of the one the registry deployed: a record that is not the
registry's own, to see what the command does with it before it reads a provider.
-}
withRecordAs :: (ReferenceRecord -> ReferenceRecord) -> World -> ([String] -> IO a) -> IO a
withRecordAs change w use = do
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
                , recordTemplate = OutputReference (BS.replicate 32 0x61) 0
                , recordApplication = ScriptReference (OutputReference (BS.replicate 32 0x62) 0) applicationPolicy
                , recordState = ScriptReference (OutputReference (BS.replicate 32 0x63) 0) (rlStatePolicy (riRelease identity))
                , recordAttestation = reference 0x64
                , recordHashProof = reference 0x65
                , recordCheckpoint = ScriptReference (OutputReference (BS.replicate 32 0x66) 0) (riCheckpointValidator identity)
                , recordFactPolicy = ScriptReference (OutputReference (BS.replicate 32 0x6a) 0) . scriptHashBytes . artifactScriptHash . attestationFact <$> deploymentPolicies registry
                , recordChangePolicy = ScriptReference (OutputReference (BS.replicate 32 0x6b) 0) . scriptHashBytes . artifactScriptHash . attestationChange <$> deploymentPolicies registry
                , recordConfiguration = OutputReference (BS.replicate 32 0x67) 1
                , recordRegistryState = OutputReference (BS.replicate 32 0x68) 0
                , recordGenesis = BS.replicate 32 0x69
                }
    withSystemTempDirectory "readback-command" $ \directory -> do
        let identityPath = directory </> "release-identity.json"
            recordPath = directory </> "reference-record.json"
        BS.writeFile identityPath (encodeReleaseIdentity identity)
        BS.writeFile recordPath (encodeReferenceRecord (change record))
        use
            [ "--koios-url"
            , "http://provider.invalid/api/v1"
            , "--release-identity"
            , identityPath
            , "--reference-record"
            , recordPath
            , "--blueprint"
            , blueprint
            ]
