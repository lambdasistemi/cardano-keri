{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDerivationSpec
Description : The deployment a state token names, derived from what the chain answers, for each generation and through the four commands (#621, A-131)

The commands read no file of a deployment: the release identity and the references of the registry a token names are derived from the blueprint and
from the chain (the mint record of the token, the transaction that created the registry and its configuration record, the published scripts). The world
of an example is a registry really deployed on its mock chain, and what the derivation is asked is what that chain would answer (a recorded answer of
the whole deployment), for the deployed generation, the attested generation and the protected generation of joint witnesses alike.

What the retired record-file examples protected is held here, for each command's own entry point:

* a token the chain does not resolve is refused by name, @registry-unresolved@, before anything is built or spent;
* a registry whose state policy the blueprint does not derive is refused by name, @registry-predates-attestation@, saying what the chain shows (the blueprint file,
  the policy it derives and the token's) and the two possibilities, without telling the operator to redeploy as the only remedy;
* a published script that is missing is refused by name, @reference-missing@.
-}
module Cardano.KERI.Deployment.RegistryDerivationSpec (spec, commands, commandsRunning, Ran (..), ranSaid) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Koios.Runtime (SessionFailure (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..), DerivationRefusal (..), deriveDeployment, koiosDerivationAccess)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (historicalIn, recordedAnswers, releaseWorld, trapResolver, trapToken, worldDerivationAccess, worldToken)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Plutus.Data (Datum (NoDatum))
import Control.Exception (IOException, SomeException, fromException, throwIO, try)
import Control.Monad (forM_)
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((&), (.~))
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Provider.Koios.Wire (AssetInfo (..), TxCbor (..), TxInfo (..), decodeAssetInfos, decodeTxCbors, decodeTxInfos)
import Singular.Registry.LedgerProvider (AcquireFailure (..), MintRecord (..), ReadFailure (..))
import Singular.Registry.StateToken (renderStateToken)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The three generations a registry is deployed in, each as a world of the mock chain.
generations :: [(String, IO World)]
generations =
    [ ("the deployed generation", releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT")
    , ("the attested generation", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT")
    , ("the protected generation (joint witnesses, F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT")
    ]

-- | What a command did over some chain answers: its exit, its two outputs, how many times it opened a provider.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranOpened :: Int
    }

-- | What the command said of a refusal in its receipt: the reason, and the field that says that nothing was spent.
ranSaid :: Ran -> String
ranSaid ran = fromMaybe "" (receiptField "reason" (ranOut ran)) <> "\n" <> fromMaybe "" (receiptField "spend" (ranOut ran))

counting :: (RegistryWriter -> IO ()) -> FilePath -> IO Ran
counting command work = do
    opened <- newIORef (0 :: Int)
    let writer = scriptedFoldWriter (\_ _ -> modifyIORef' opened (+ 1) >> fail "the provider was opened")
    ((outcome, out), err) <-
        capturing stderr (capturing stdout (withCurrentDirectory work (try @SomeException (command writer))))
    count <- readIORef opened
    pure Ran{ranCode = either (fromMaybe (ExitFailure 1) . fromException) (const ExitSuccess) outcome, ranOut = out, ranErr = err, ranOpened = count}

requestOf :: Text
requestOf = T.replicate 32 "ab" <> "#0"

-- | The four commands, each at its own entry point, over a resolver and a registry token, with the blueprint the world was deployed with.
commands :: [(String, RegistryResolver -> World -> Blueprint' -> IO Ran)]
commands = commandsRunning counting

-- | The same four commands, each run by the given runner of a command over a working directory.
commandsRunning :: ((RegistryWriter -> IO ()) -> FilePath -> IO Ran) -> [(String, RegistryResolver -> World -> Blueprint' -> IO Ran)]
commandsRunning running =
    [
        ( "register"
        , \resolver world blueprint -> inDirectory $ \work -> do
            export <- getDataFileName (if isJust (riMaxEquivocators (deployedIdentity (worldDeployed world))) then "deployment-test/fixtures/keripy-joint-handover.cesr" else "deployment-test/fixtures/kli-export-single.cesr")
            running
                ( \writer ->
                    runRegistryRegisterWith resolver writer $
                        RegistryRegisterSettings
                            { rgProvider = testProvider 42
                            , rgBlueprint = blueprint
                            , rgSigner = SignerKeyFile testKeyFile
                            , rgConfirmTimeout = Nothing
                            , rgTrace = noTraceRequest
                            , rgRegistry = worldToken world
                            , rgKliExport = export
                            , rgDeposit = Nothing
                            }
                )
                work
        )
    ,
        ( "fold"
        , \resolver world blueprint ->
            inDirectory $
                running
                    ( \writer ->
                        runRegistryFoldWith resolver writer $
                            RegistryFoldSettings
                                { rfProvider = testProvider 42
                                , rfBlueprint = blueprint
                                , rfSigner = SignerKeyFile testKeyFile
                                , rfConfirmTimeout = Nothing
                                , rfTrace = noTraceRequest
                                , rfRegistry = worldToken world
                                , rfPending = [requestOf]
                                }
                    )
        )
    ,
        ( "return"
        , \resolver world blueprint ->
            inDirectory $
                running
                    ( \writer ->
                        runRegistryReturnWith resolver writer $
                            RegistryReturnSettings
                                { rnProvider = testProvider 42
                                , rnBlueprint = blueprint
                                , rnSigner = SignerKeyFile testKeyFile
                                , rnConfirmTimeout = Nothing
                                , rnTrace = noTraceRequest
                                , rnRegistry = worldToken world
                                , rnRequest = requestOf
                                }
                    )
        )
    ,
        ( "advance"
        , \resolver world blueprint -> inDirectory $ \work -> do
            let export = work </> "rotation.cesr"
            writeFile export "the export is read only after the deployment is resolved"
            running
                ( \writer ->
                    runRegistryAdvanceWith resolver writer $
                        RegistryAdvanceSettings
                            { raProvider = testProvider 42
                            , raBlueprint = blueprint
                            , raSigner = SignerKeyFile testKeyFile
                            , raConfirmTimeout = Nothing
                            , raTrace = noTraceRequest
                            , raRegistry = worldToken world
                            , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                            , raRotationExport = export
                            }
                )
                work
        )
    ]

type Blueprint' = FilePath

-- | A working directory for a command, removed after it.
inDirectory :: (FilePath -> IO a) -> IO a
inDirectory use = withSystemTempDirectory "registry-derivation" $ \scratch -> do
    let work = scratch </> "work"
    createDirectory work
    use work

loadBlueprintAt :: FilePath -> IO Blueprint
loadBlueprintAt path = loadBlueprint path >>= either fail pure

spec :: Spec
spec = describe "#621 the deployment a registry's state token names is derived from what the chain answers" $ do
    forM_ generations $ \(generation, newWorld') ->
        describe generation $ do
            it "derives the release identity and the references the deployment made, from the token alone (the positive)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access (worldBlueprint world) (worldToken world)
                derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
            it "derives the same registry from the recorded Koios answers the packaged gate replays, read by Koios's own wire decoders" $ do
                world <- newWorld'
                chain <- worldDerivationAccess world
                transactions' <- accepted world
                answers <- recordedAnswers world "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
                let rows key decode = case answers of
                        Object o | Just value <- KeyMap.lookup key o -> either (fail . show) pure (decode value)
                        _ -> fail ("no recorded answer: " <> show key)
                infos <- rows "asset_info" decodeAssetInfos
                transactions <- rows "tx_info" decodeTxInfos
                cbors <- rows "tx_cbor" decodeTxCbors
                let replayed =
                        chain
                            { daMintRecord = \_ -> pure (listToMaybe [MintRecord (assetInfoMintingTx info) (map fst (txInfoInputs tx)) (assetInfoSupply info) | info <- infos, tx <- transactions, txInfoId tx == assetInfoMintingTx info])
                            , daCreation = \_ txId -> pure (historicalIn transactions' <$> listToMaybe [txCborTx cbor | cbor <- cbors, txCborId cbor == txId])
                            }
                derived <- deriveDeployment replayed (worldBlueprint world) (worldToken world)
                derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
            it "refuses a token the chain does not resolve, by name (R1: registry-unresolved)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access (worldBlueprint world) trapToken
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "refuses a registry whose creating transaction the chain cannot give, by name (R1)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daCreation = \_ _ -> pure Nothing} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "stops the run, naming the read, when the history of the token cannot be read: the wrong-blueprint refusal does not mask it, nor does it become an answer of the chain" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                deriveDeployment access{daCreation = \_ _ -> ioError (userError "the provider could not be read: the history stopped")} (worldBlueprint world) (worldToken world)
                    `shouldThrow` (\failure -> "the history stopped" `isInfixOf` show (failure :: IOException))
            it "refuses a template whose live output carries another datum than the template, by name (reference-missing)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daOutputs = fmap (fmap (\out -> out & datumTxOutL .~ NoDatum)) . daOutputs access} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (ReferenceMissing why) -> "template" `isInfixOf` why
                    _ -> False
            it "refuses a template output the chain no longer holds live, by name (reference-missing)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daOutputs = \_ -> pure Map.empty} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (ReferenceMissing why) -> "template" `isInfixOf` why
                    _ -> False
            it "refuses a published script the chain does not carry, by name (reference-missing)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daCarrying = \_ -> pure []} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (ReferenceMissing _) -> True
                    _ -> False
    describe "a registry of another generation than the blueprint's" $ do
        it "the attested registry over the deployed generation's blueprint is refused by name, in the words of the retired examples (R2: registry-predates-attestation)" $ do
            world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
            deployed <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            blueprint <- loadBlueprintAt deployed
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "the deployed registry over the attested blueprint is refused by name (R2)" $ do
            world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt attested
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "a protected registry (F = 1) over the deployed generation's blueprint is refused by name as another generation, not as unresolved (R2)" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            blueprint <- loadBlueprintAt deployedPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "a protected registry (F = 1) over the pinned historical attested blueprint, which lacks the joint-witness validators, is refused by name as another generation, with the reason the blueprint gives" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt historicalPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "the control: a registry deployed with the historical attested blueprint derives over that blueprint" $ do
            world <- releaseWorld Nothing "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt historicalPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
        it "the matching companion: the protected registry over the attested blueprint derives its deployment" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt attestedPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
    describe "each published script is checked on its own: reference-missing, per role, every other answer valid" $
        forM_ roleWorlds $ \(generation, newWorld', roles) ->
            forM_ roles $ \(role, pick) -> do
                it (generation <> ": the " <> role <> " is absent from the chain's answers, every other published script answered as it is") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    let target = scriptHashOf (pick (deployedRecord (worldDeployed world)))
                    derived <- deriveDeployment access{daCarrying = \hash -> if hash == target then pure [] else daCarrying access hash} (worldBlueprint world) (worldToken world)
                    derived `shouldSatisfy` namesRole role
                it (generation <> ": the " <> role <> " is answered by an output that carries another script, every other published script answered as it is") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    let record = deployedRecord (worldDeployed world)
                        target = scriptHashOf (pick record)
                        another = scriptHashOf (recordApplication record)
                        other = if target == another then scriptHashOf (recordAttestation record) else another
                    derived <- deriveDeployment access{daCarrying = \hash -> if hash == target then daCarrying access other else daCarrying access hash} (worldBlueprint world) (worldToken world)
                    derived `shouldSatisfy` namesRole role
                it (generation <> ": with the " <> role <> " answered as it is, the deployment derives (the control)") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    derived <- deriveDeployment access (worldBlueprint world) (worldToken world)
                    derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
    describe "each command's own entry point, over what the chain answers" $
        forM_ commands $ \(operation, run) -> do
            it (operation <> ": a token the chain does not resolve is refused, by name, before the provider is opened and with nothing spent (R1)") $ do
                world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access{daMintRecord = \_ -> pure Nothing}) world path
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                ranSaid ran `shouldSatisfy` ("registry-unresolved" `isInfixOf`)
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a provider that cannot be read while the registry is resolved is node-unavailable: a receipt and exit 12, with the provider never opened for the write") $ do
                world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                let unreachable = KoiosOpened{openedRuntime = runtimeOf noFaults world, openedAcquire = \_ -> pure (Left (AcquisitionReadFailure (BackendReadFailure "connection refused")))}
                ran <- run (resolverOverAccess (koiosDerivationAccess unreachable)) world path
                ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                receiptField "outcome" (ranOut ran) `shouldBe` Just "node-unavailable"
                ranSaid ran `shouldSatisfy` ("connection refused" `isInfixOf`)
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a published output that the provider cannot read at the template fetch is node-unavailable: a receipt and exit 12") $ do
                world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access{daOutputs = \_ -> throwIO (ProviderReadFailed (BackendReadFailure "connection refused"))}) world path
                ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                receiptField "outcome" (ranOut ran) `shouldBe` Just "node-unavailable"
                ranOpened ran `shouldBe` 0
            it (operation <> ": the same fetch answering that the output is not there is the chain.s answer, a client refusal by name") $ do
                world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access{daOutputs = \_ -> pure Map.empty}) world path
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                ranSaid ran `shouldSatisfy` ("reference-missing" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the deployed generation's blueprint is refused as another generation, by name, with the blueprint and what the chain shows, before the provider is opened and with nothing spent") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                forM_ ["registry-predates-attestation", "--blueprint", deployedPath, "derives no state policy for a registry whose witness fault bound is F = 1", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on"] $ \said ->
                    (said, said `isInfixOf` ranSaid ran) `shouldBe` (said, True)
                -- what the blueprint cannot derive is not printed as if it were a policy: the ordinary shape's words are absent
                ranSaid ran `shouldSatisfy` (not . ("derives state policy" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the pinned historical attested blueprint is refused as another generation, by name, with the reason the blueprint gives, the token's policy, and that nothing was built or sent, before the provider is opened") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world historicalPath
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                forM_ ["registry-predates-attestation", "--blueprint", historicalPath, "derives no state policy for a registry whose witness fault bound is F = 1", "compiled code not found", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on", "Nothing was built or sent."] $ \said ->
                    (said, said `isInfixOf` ranSaid ran) `shouldBe` (said, True)
                forM_ ["registry-unresolved", "deployed again", "<blueprint-file>", "derives state policy"] $ \absent ->
                    (absent, absent `isInfixOf` ranSaid ran) `shouldBe` (absent, False)
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the attested blueprint passes the selection and asks for the provider (the companion)") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world attestedPath
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranSaid ran)
                ranSaid ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
            it (operation <> ": a registry of the other generation is refused, by name and in plain words, before the provider is opened and with nothing spent (R2)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                ranSaid ran `shouldSatisfy` ("registry-predates-attestation" `isInfixOf`)
                forM_ ["--blueprint", deployedPath, "derives state policy", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on", "Nothing was built or sent."] $ \said ->
                    (said, said `isInfixOf` ranSaid ran) `shouldBe` (said, True)
                ranSaid ran `shouldSatisfy` (not . ("derives no state policy" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a blueprint that cannot be read is refused by name before the chain is asked and with nothing spent") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                ran <- run (trapResolver "the resolver was asked although the blueprint cannot be read") world "/nonexistent/plutus.json"
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                ranSaid ran `shouldSatisfy` ("blueprint-unreadable" `isInfixOf`)
                ranSaid ran `shouldSatisfy` ("/nonexistent/plutus.json" `isInfixOf`)
                ranSaid ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a registry the chain resolves goes on and asks for the provider (the companion)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world path
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranSaid ran)
                ranSaid ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranSaid ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))

-- | The script hash a published reference names.
scriptHashOf :: ScriptReference -> ScriptHash
scriptHashOf reference = ScriptHash (fromMaybe (error "a script hash is 28 bytes") (hashFromBytes (scriptHash reference)))

-- | A refusal that is @reference-missing@ and names the role.
namesRole :: String -> Either DerivationRefusal a -> Bool
namesRole role = \case
    Left (ReferenceMissing why) -> role `isInfixOf` why
    _ -> False

{- | The worlds of each generation, with the published scripts each has: the five of the deployed generation, and the fact and change policies of the
attested and the protected generations; the names are those the derivation gives them.
-}
roleWorlds :: [(String, IO World, [(String, ReferenceRecord -> ScriptReference)])]
roleWorlds =
    [ ("the deployed generation", releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT", common)
    , ("the attested generation", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT", common <> policies)
    , ("the protected generation (F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT", common <> policies)
    ]
  where
    common =
        [ ("application", recordApplication)
        , ("booking attestation", recordAttestation)
        , ("hash proof", recordHashProof)
        , ("checkpoint validator", recordCheckpoint)
        , ("state", recordState)
        ]
    policies =
        [ ("fact policy", fromMaybe (error "the attested record names a fact policy") . recordFactPolicy)
        , ("change policy", fromMaybe (error "the attested record names a change policy") . recordChangePolicy)
        ]

-- | The state policy of the token a world's registry is named by, in hex, as the refusals print it.
policyOf :: World -> String
policyOf = takeWhile (/= '.') . T.unpack . renderStateToken . worldToken
