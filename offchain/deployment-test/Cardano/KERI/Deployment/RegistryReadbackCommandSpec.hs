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
module Cardano.KERI.Deployment.RegistryReadbackCommandSpec (spec) where

import Cardano.Crypto.Hash.Class (hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.CLI (Instructions (..), runInstructionsWith)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), StreamEvent (..), parseInceptionExport, replayJointExport, streamEvents)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRequest (..), Advanced (..), WriterMissing (..), advanceRegistration)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver)
import Cardano.KERI.Deployment.Registry.Command.Read (KoiosReadOpener, RegistryReadMode (..), registryReadMode)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..), releaseIdentityOf)
import Cardano.KERI.Deployment.Registry.Files (
    ReferenceRecord (..),
    ScriptReference (..),
 )
import Cardano.KERI.Deployment.Registry.Readback (Acquirer (..), Link (..), LinkFailure (..), readCheckpoint, verifyInstalledWriter, writerOf)
import Cardano.KERI.Deployment.Registry.Register (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (Scenario (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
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
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (producedBy)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), loadBlueprint)
import Cardano.KERI.Deployment.Script qualified as Script
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (valueTxOutL)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (try)
import Control.Monad (forM_, (>=>))
import Data.Aeson (object, toJSON, (.=))
import Data.ByteString qualified as BS
import Data.ByteString.Builder (byteStringHex, toLazyByteString)
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft, isLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((&), (.~), (^.))
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Run (runParserOn)
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Provider.Koios.Wire qualified as Wire
import Singular.Registry.Address (renderRegistryAddress)
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Asset, ChainPoint (..), HistoricalTransaction (..), HistoryFailure (..), InclusionStatus (..), OutputQuery (..), ReadFailure (..), Session (..))
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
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
                    path = dir </> "offered.cesr"
                    token = either error id (registryToken identity)
                    resolver = resolverOf token identity record
                    beforeEvent event = fst (BS.breakSubstring (streamRaw event) bytes)
                blueprintFile <- getEnv "KERI_ATTESTED_BLUEPRINT"
                booked <- registerRegistration runtime (const (pure ())) (Chain.registerRequestOf world opening) >>= either (fail . show) pure
                _ <- foldedOrFail world (registeredOutput booked)
                delivered <- Chain.checkpointHolding world (Chain.keyOf opening) >>= \case [one] -> pure one; other -> fail ("not one delivered holding: " <> show (length other))
                registry <- either (fail . show) pure (deriveRecordedDeployment blueprint identity record)
                let sessionWith transform ref = do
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
                        held <- map (\(input, out) -> (input, transform input out)) . Map.toList <$> rtOutputs runtime (Set.singleton ref)
                        let base = providerOf held (const (Right history))
                            session =
                                base
                                    { outputs = \query -> case query of
                                        AtTxIn ix -> Right . (`Evidenced` Nothing) . map (\(input, out) -> (input, transform input out)) . Map.toList <$> rtOutputs runtime (Set.singleton ix)
                                        _ -> outputs base query
                                    }
                        pure session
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
                -- the live output without the identifier's registry-bound token, the history genuine: the command does not qualify, whatever the history says
                let stripped input out = let MaryValue coin _ = out ^. valueTxOutL in if input == advancedSuccessor final then out & valueTxOutL .~ MaryValue coin mempty else out
                forM_ ["checkpoint", "status"] $ \command -> do
                    (codeS, outS, errS) <- probeWith stripped command (advancedSuccessor final) bytes
                    -- what the command printed to stdout, and to stderr when it printed nothing
                    (null outS, if null outS then errS else "") `shouldBe` (False, "")
                    codeS `shouldBe` ExitFailure 1
                    outS `shouldSatisfy` (not . ("qualified-prefix: verified" `isInfixOf`))
                    outS `shouldSatisfy` ("failed-link: checkpoint-token" `isInfixOf`)
                    outS `shouldSatisfy` ("qualified-prefix: not verified" `isInfixOf`)
                -- the verifier alone, handed the readback of the genuine output, rereads the live output and checks its value
                genuineSession <- sessionAt (advancedSuccessor final)
                readback <- readCheckpoint registry genuineSession (B8.pack (T.unpack (inceptionAid opening))) >>= either (fail . show) (maybe (fail "no checkpoint") pure)
                (_, claimed, tip) <- either fail pure (replayJointExport 1 bytes)
                let configurationRef = txInOfReference (recordConfiguration record)
                verifyInstalledWriter registry genuineSession configurationRef readback claimed tip >>= (`shouldBe` Right ())
                strippedSession <- sessionWith stripped (advancedSuccessor final)
                verifyInstalledWriter registry strippedSession configurationRef readback claimed tip >>= (`shouldSatisfy` either ("registry-bound token" `isInfixOf`) (const False))
                -- the history of the active token cannot be served: the read says what it said before an outage was told apart from an absence, word for word
                let outage = HistoryReadFailure (BackendReadFailure "the provider is down")
                    downSession = genuineSession{history = \_ _ -> pure (Left outage)}
                verifyInstalledWriter registry downSession configurationRef readback claimed tip
                    >>= (`shouldBe` Left (show (NoProducingTransaction (show AtFoldTransaction <> ": " <> show (ProviderRefused AtFoldTransaction (show outage))))))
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
            (code, out, err) <- runWith (stub (providerOf [] (const (Right [])))) resolver (command : args)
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
            it ("does not link a checkpoint whose output holds " <> what <> " instead of the identifier's registry-bound asset: the mismatch is reported with both names, no token is presented as matching, and the links are never complete") $ do
                w <- worldOf "reference:I01"
                let (holdingRef, holding) = wHolding w
                    MaryValue coin _ = holding ^. valueTxOutL
                    statePolicy = fst (wActive w)
                    heldAssets = maybe Map.empty (\name -> Map.singleton statePolicy (Map.singleton (AssetName (SBS.toShort (B8.pack name))) 1)) other
                    observed = holding & valueTxOutL .~ MaryValue coin (MultiAsset heldAssets)
                    session = providerOf [(holdingRef, observed)] (shownBy w [wFold w] [wBooking w, wFold w])
                    AssetName derivedBytes = snd (wActive w)
                snd (wActive w) `shouldSatisfy` (\name -> Just name `notElem` map (Just . AssetName . SBS.toShort . B8.pack) (maybe [] pure other))
                linesOf <- printedFrom "checkpoint" session w
                linesOf `shouldSatisfy` notElem "links: complete"
                linesOf `shouldSatisfy` ("links: not linked" `elem`)
                linesOf `shouldSatisfy` ("failed-link: checkpoint-token" `elem`)
                linesOf `shouldSatisfy` (not . any (\l -> "checkpoint-token-name: " `isPrefixOf` l || "checkpoint-token-policy: " `isPrefixOf` l))
                linesOf `shouldSatisfy` any (\l -> "reason: " `isPrefixOf` l && hexOf (SBS.fromShort derivedBytes) `isInfixOf` l && maybe True (\name -> hexOf (B8.pack name) `isInfixOf` l) other)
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
            linesOf `shouldSatisfy` any (\l -> "fold-chain-point: not linked" `isPrefixOf` l && "not served by this provider" `isInfixOf` l)
            linesOf `shouldSatisfy` ("links: complete" `elem`)
            linesOf `shouldSatisfy` any ("checkpoint-token-policy: " `isPrefixOf`)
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
                runWith unreached (\_ _ _ -> pure (Left "registry-unresolved: the chain holds no mint record of the state token")) ["checkpoint", "--aid", aid, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--state-token", token, "--blueprint", blueprint]
            unresolvedOutcome `shouldBe` ExitFailure 1
            unresolvedErr `shouldSatisfy` ("registry-unresolved" `isInfixOf`)
        it "refuses an identifier that is not one complete qualified identifier" $ do
            w <- worldOf "reference:I01"
            (outcome, _, err) <- withFiles w $ \(resolver, arguments) -> runWith (stub (honest w)) resolver (["checkpoint", "--aid", "not-an-identifier"] <> arguments)
            outcome `shouldBe` ExitFailure 1
            err `shouldSatisfy` ("aid-invalid" `isInfixOf`)

-- | The opener a command is given: the session of a stub, in place of Koios.
stub :: Session NoWitness IO -> KoiosReadOpener
stub session _ use = use (Acquirer (\act -> Right <$> act session))

-- | An opener that must not be reached.
unreached :: KoiosReadOpener
unreached _ _ = fail "the provider was reached"

{- | Run the production parser and the production dispatcher on arguments, with no
environment and no configuration file, over the resolver given for the registry the arguments name: the exit,
what was printed, and what was printed as an error.
-}
runWith :: KoiosReadOpener -> RegistryResolver -> [String] -> IO (ExitCode, String, String)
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
resolverOf token identity record _access _blueprint asked
    | asked == token = pure (Right (identity, record))
    | otherwise = pure (Left "registry-unresolved: the chain holds no mint record of the state token")

-- | A token no registry has, in the spelling the commands read: a 28-byte policy and a 32-byte name, in hex.
unknownToken :: String
unknownToken = replicate 56 'a' <> "." <> replicate 64 'b'
