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
module Cardano.KERI.Deployment.RegistryDerivationSpec (spec, commands, Ran (..)) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..), configurationTokenName, locatorDatumData, locatorTokenName)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceOver)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, resolverOverAccess)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldOver)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterOver)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnOver)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationAccess (..), DerivationRefusal (..), deriveDeployment)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Provider (Openers (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (outputReferenceOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (holdsAsset, recordedAnswers, releaseWorld, trapResolver, trapToken, worldDerivationAccess, worldToken)
import Cardano.KERI.Deployment.Script (Blueprint (..), Validator (..), loadBlueprint)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Lens.Micro ((&), (.~), (^.))
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Text.Encoding qualified as TE
import Control.Exception (SomeException, fromException, try)
import Control.Monad (forM_)
import Data.Aeson qualified as Aeson
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy.Char8 qualified as BLC
import System.IO.Temp (writeSystemTempFile)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Provider.Koios.Wire (decodeUtxos)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The two kinds of registry the deployment creates, each as a world of the mock chain.
generations :: [(String, IO World)]
generations =
    [ ("a registry", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT")
    , ("a protected registry (joint witnesses, F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT")
    ]

-- | What a command did over some chain answers: its exit, its two outputs, how many times it opened a provider.
data Ran = Ran
    { ranCode :: ExitCode
    , ranErr :: String
    , ranOpened :: Int
    }

counting :: (Openers -> IO ()) -> FilePath -> IO Ran
counting command work = do
    opened <- newIORef (0 :: Int)
    let opener :: RegistryOpener
        opener _ _ = modifyIORef' opened (+ 1) >> fail "the provider was opened"
        openers = (koiosStyle opener){openersKoiosFold = \_ _ -> modifyIORef' opened (+ 1) >> fail "the provider was opened"}
    ((outcome, _), err) <-
        capturing stderr (capturing stdout (withCurrentDirectory work (try @SomeException (command openers))))
    count <- readIORef opened
    pure Ran{ranCode = either (fromMaybe (ExitFailure 1) . fromException) (const ExitSuccess) outcome, ranErr = err, ranOpened = count}

requestOf :: Text
requestOf = T.replicate 32 "ab" <> "#0"

-- | The four commands, each at its own entry point, over a resolver and a registry token, with the blueprint the world was deployed with.
commands :: [(String, RegistryResolver -> World -> Blueprint' -> IO Ran)]
commands =
    [
        ( "register"
        , \resolver world blueprint -> inDirectory $ \work -> do
            export <- getDataFileName (if isJust (riMaxEquivocators (deployedIdentity (worldDeployed world))) then "deployment-test/fixtures/keripy-joint-handover.cesr" else "deployment-test/fixtures/kli-export-single.cesr")
            counting
                ( \openers ->
                    runRegistryRegisterOver (hPutStrLn stderr) resolver openers $
                        RegistryRegisterSettings
                            { rgProvider = testProvider 42
                            , rgBlueprint = blueprint
                            , rgSigner = SignerKeyFile testKeyFile
                            , rgConfirmTimeout = Nothing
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
                counting
                    ( \openers ->
                        runRegistryFoldOver (hPutStrLn stderr) resolver openers $
                            RegistryFoldSettings
                                { rfProvider = testProvider 42
                                , rfBlueprint = blueprint
                                , rfSigner = SignerKeyFile testKeyFile
                                , rfConfirmTimeout = Nothing
                                , rfRegistry = worldToken world
                                , rfPending = [requestOf]
                                }
                    )
        )
    ,
        ( "return"
        , \resolver world blueprint ->
            inDirectory $
                counting
                    ( \openers ->
                        runRegistryReturnOver (hPutStrLn stderr) resolver openers $
                            RegistryReturnSettings
                                { rnProvider = testProvider 42
                                , rnBlueprint = blueprint
                                , rnSigner = SignerKeyFile testKeyFile
                                , rnConfirmTimeout = Nothing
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
            counting
                ( \openers ->
                    runRegistryAdvanceOver (hPutStrLn stderr) resolver openers $
                        RegistryAdvanceSettings
                            { raProvider = testProvider 42
                            , raBlueprint = blueprint
                            , raSigner = SignerKeyFile testKeyFile
                            , raConfirmTimeout = Nothing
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
                answers <- recordedAnswers world
                let rows key decode = case answers of
                        Object o | Just value <- KeyMap.lookup key o -> either (fail . show) pure (decode value)
                        _ -> fail ("no recorded answer: " <> show key)
                recorded <- rows "asset_utxos" decodeUtxos
                let replayed = chain{daHolding = \asset -> pure [(reference, out) | (reference, out) <- recorded, holdsAsset asset out]}
                derived <- deriveDeployment replayed (worldBlueprint world) (worldToken world)
                derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
            it "refuses a token the chain does not resolve, by name (R1: registry-unresolved)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access (worldBlueprint world) trapToken
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "refuses a registry whose locator the chain does not hold, by name (R1)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                let withoutLocator = access{daHolding = \asset -> filter (not . holdsAsset asset . snd) <$> daHolding access asset}
                derived <- deriveDeployment withoutLocator (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "refuses a published script the chain does not carry, by name (reference-missing)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daCarrying = \_ -> pure []} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (ReferenceMissing _) -> True
                    _ -> False
    describe "the registry is read by asset: locator, then configuration, then the scripts; what the chain shows must be this application's registry (design E)" $ do
        let world' = releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
            identityOf world = let (PolicyID (ScriptHash policy), AssetName name) = worldToken world in RegistryIdentity (hashToBytes policy) (SBS.fromShort name)
            releaseOf = riRelease . deployedIdentity . worldDeployed
            locatorAsset world = (fst (worldToken world), AssetName (SBS.toShort (locatorTokenName (identityOf world))))
            configurationAsset world = (PolicyID (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes (rlApplicationPolicy (releaseOf world))))), AssetName (SBS.toShort (configurationTokenName (identityOf world))))
            -- the chain's answer with one asset's holders changed
            altering asset alter access = access{daHolding = \asked -> (if asked == asset then map alter else id) <$> daHolding access asked}
            refusedBy word derived = case derived of
                Left (RegistryRefused why) -> (word, word `isInfixOf` why) `shouldBe` (word, True)
                other -> expectationFailure ("expected registry-refused naming " <> word <> ", got " <> show other)
        it "refuses a locator whose seed does not open the token's name" $ do
            world <- world'
            access <- worldDerivationAccess world
            let seed = outputReferenceOf (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes") (hashFromBytes (BS.replicate 32 0x5e))))) (TxIx 0))
                other :: TxOut ConwayEra -> TxOut ConwayEra
                other out = out & datumTxOutL .~ mkInlineDatum (locatorDatumData seed (rlApplicationPolicy (releaseOf world)))
            derived <- deriveDeployment (altering (locatorAsset world) (fmap other) access) (worldBlueprint world) (worldToken world)
            refusedBy "do not open the token's name" derived
        it "refuses a locator that records another application: the name it opens is another" $ do
            world <- world'
            access <- worldDerivationAccess world
            let foreignApp :: TxOut ConwayEra -> TxOut ConwayEra
                foreignApp out = out & datumTxOutL .~ mkInlineDatum (locatorDatumData (riSeed (deployedIdentity (worldDeployed world))) (BS.replicate 28 0x0f))
            derived <- deriveDeployment (altering (locatorAsset world) (fmap foreignApp) access) (worldBlueprint world) (worldToken world)
            refusedBy "do not open the token's name" derived
        it "refuses a registry whose application is not the one the blueprint and the terms give" $ do
            world <- world'
            access <- worldDerivationAccess world
            let blueprint = swappedCode "keri_application.keri_application.mint" hashProofTitle (worldBlueprint world)
            derived <- deriveDeployment access blueprint (worldToken world)
            refusedBy "another application" derived
        it "refuses a configuration record that is not from the locator's transaction" $ do
            world <- world'
            access <- worldDerivationAccess world
            let elsewhere :: (TxIn, TxOut ConwayEra) -> (TxIn, TxOut ConwayEra)
                elsewhere (TxIn _ ix, out) = (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes") (hashFromBytes (BS.replicate 32 0x5f))))) ix, out)
            derived <- deriveDeployment (altering (configurationAsset world) elsewhere access) (worldBlueprint world) (worldToken world)
            refusedBy "not from the transaction that created the locator" derived
        it "refuses a configuration record that sits at another address than the application's" $ do
            world <- world'
            access <- worldDerivationAccess world
            let moved :: (TxIn, TxOut ConwayEra) -> (TxIn, TxOut ConwayEra)
                moved (ref, out) = (ref, out & addrTxOutL .~ Addr Testnet (ScriptHashObj (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes (BS.replicate 28 0x0e))))) StakeRefNull)
            derived <- deriveDeployment (altering (configurationAsset world) moved access) (worldBlueprint world) (worldToken world)
            refusedBy "not at the application's address" derived
        it "refuses a configuration record that carries a stake credential, as the application refuses to create one" $ do
            world <- world'
            access <- worldDerivationAccess world
            let staked :: (TxIn, TxOut ConwayEra) -> (TxIn, TxOut ConwayEra)
                staked (ref, out) = case out ^. addrTxOutL of
                    Addr network payment _ -> (ref, out & addrTxOutL .~ Addr network payment (StakeRefBase (ScriptHashObj (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes (BS.replicate 28 0x0d)))))))
                    other -> (ref, out & addrTxOutL .~ other)
            derived <- deriveDeployment (altering (configurationAsset world) staked access) (worldBlueprint world) (worldToken world)
            refusedBy "not at the application's address" derived
        it "the control: the unaltered answers derive the registry" $ do
            world <- world'
            access <- worldDerivationAccess world
            derived <- deriveDeployment access (worldBlueprint world) (worldToken world)
            derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
    describe "a registry the blueprint does not derive" $ do
        it "a blueprint whose checkpoint validator is another program is refused by name, the checkpoint validator the record names being the registry's (R2: registry-predates-attestation)" $ do
            world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
            access <- worldDerivationAccess world
            derived <- deriveDeployment access (swappedCode checkpointTitle hashProofTitle (worldBlueprint world)) (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "a protected registry (F = 1) over a blueprint without the joint-witness validator is refused by name, not as unresolved, with the reason the blueprint gives (R2)" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            access <- worldDerivationAccess world
            derived <- deriveDeployment access (withoutTitle jointTitle (worldBlueprint world)) (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation (Left why) _ _) -> "compiled code not found" `isInfixOf` why
                _ -> False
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
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access{daHolding = \_ -> pure []}) world path
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("registry-unresolved" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over a blueprint without the joint-witness validator is refused by name, with the blueprint and what the chain shows, before the provider is opened and with nothing spent") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= editedBlueprintFile (droppingTitle jointTitle)
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` ExitFailure 1
                forM_ ["registry-predates-attestation", "--blueprint", deployedPath, "derives no checkpoint validator for a registry whose witness fault bound is F = 1", "while the registry's configuration record names checkpoint validator " <> checkpointOf world, "pass the matching one", "which this version does not act on"] $ \said ->
                    (said, said `isInfixOf` ranErr ran) `shouldBe` (said, True)
                -- what the blueprint cannot derive is not printed as if it were a policy: the ordinary shape's words are absent
                ranErr ran `shouldSatisfy` (not . ("derives checkpoint validator" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the attested blueprint passes the selection and asks for the provider (the companion)") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world attestedPath
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranErr ran)
                ranErr ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
            it (operation <> ": a registry the blueprint does not derive is refused, by name and in plain words, before the provider is opened and with nothing spent (R2)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= editedBlueprintFile (swappingCode checkpointTitle hashProofTitle)
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("registry-predates-attestation" `isInfixOf`)
                forM_ ["--blueprint", deployedPath, "derives checkpoint validator", "while the registry's configuration record names checkpoint validator " <> checkpointOf world, "pass the matching one", "which this version does not act on", "Nothing was built or sent."] $ \said ->
                    (said, said `isInfixOf` ranErr ran) `shouldBe` (said, True)
                ranErr ran `shouldSatisfy` (not . ("derives no checkpoint validator" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a blueprint that cannot be read is refused by name before the chain is asked and with nothing spent") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                ran <- run (trapResolver "the resolver was asked although the blueprint cannot be read") world "/nonexistent/plutus.json"
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("blueprint-unreadable" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("/nonexistent/plutus.json" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a registry the chain resolves goes on and asks for the provider (the companion)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world path
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranErr ran)
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))

-- | The script hash a published reference names.
scriptHashOf :: ScriptReference -> ScriptHash
scriptHashOf reference = ScriptHash (fromMaybe (error "a script hash is 28 bytes") (hashFromBytes (scriptHash reference)))

-- | A refusal that is @reference-missing@ and names the role.
namesRole :: String -> Either DerivationRefusal a -> Bool
namesRole role = \case
    Left (ReferenceMissing why) -> role `isInfixOf` why
    _ -> False

{- | The worlds of a registry, with the published scripts each has: the five every registry has and the fact and change policies; the names are those the
derivation gives them.
-}
roleWorlds :: [(String, IO World, [(String, ReferenceRecord -> ScriptReference)])]
roleWorlds =
    [ ("a registry", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT", common <> policies)
    , ("a protected registry (F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT", common <> policies)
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

-- | The checkpoint validator the configuration record of a world's registry names, in hex, as the refusals print it.
checkpointOf :: World -> String
checkpointOf = T.unpack . TE.decodeUtf8 . convertToBase Base16 . scriptHash . recordCheckpoint . deployedRecord . worldDeployed

checkpointTitle, hashProofTitle, jointTitle :: Text
checkpointTitle = "checkpoint_register.checkpoint_register.spend"
hashProofTitle = "hash_proof.hash_proof.mint"
jointTitle = "advance_attestation.joint_advance.mint"

-- | The blueprint with one validator's compiled code replaced by another validator's: a blueprint that derives other scripts.
swappedCode :: Text -> Text -> Blueprint -> Blueprint
swappedCode target source blueprint = blueprint{validators = map swap (validators blueprint)}
  where
    code = listToMaybe [c | v <- validators blueprint, vTitle v == source, Just c <- [vCompiledCode v]]
    swap v
        | vTitle v == target = v{vCompiledCode = code}
        | otherwise = v

-- | The blueprint without the validator of the title.
withoutTitle :: Text -> Blueprint -> Blueprint
withoutTitle title blueprint = blueprint{validators = filter ((/= title) . vTitle) (validators blueprint)}

{- | A blueprint file of the blueprint at the path with the edit applied to its validators, as JSON: what a command given @--blueprint@ reads. The
file is written to the system's temporary directory.
-}
editedBlueprintFile :: ([Aeson.Value] -> [Aeson.Value]) -> FilePath -> IO FilePath
editedBlueprintFile edit path = do
    document <- either fail pure . Aeson.eitherDecodeStrict =<< BS.readFile path
    let edited = case document of
            Aeson.Object o -> Aeson.Object (KeyMap.insert "validators" (Aeson.toJSON (edit (maybe [] (\case Aeson.Array vs -> toList vs; _ -> []) (KeyMap.lookup "validators" o)))) o)
            other -> other
    writeSystemTempFile "edited-plutus.json" (BLC.unpack (Aeson.encode edited))

-- | The title of a validator of a blueprint document.
titleOf :: Aeson.Value -> Maybe Text
titleOf = \case
    Aeson.Object o | Just (Aeson.String t) <- KeyMap.lookup "title" o -> Just t
    _ -> Nothing

-- | The code of a validator of a blueprint document.
codeOf :: Aeson.Value -> Maybe Aeson.Value
codeOf = \case
    Aeson.Object o -> KeyMap.lookup "compiledCode" o
    _ -> Nothing

-- | A blueprint document without the validators of a title.
droppingTitle :: Text -> [Aeson.Value] -> [Aeson.Value]
droppingTitle title = filter ((/= Just title) . titleOf)

-- | A blueprint document with the code of one validator replaced by the code of another.
swappingCode :: Text -> Text -> [Aeson.Value] -> [Aeson.Value]
swappingCode target source validators' = map swap validators'
  where
    code = listToMaybe [c | v <- validators', titleOf v == Just source, Just c <- [codeOf v]]
    swap v = case (titleOf v == Just target, v, code) of
        (True, Aeson.Object o, Just c) -> Aeson.Object (KeyMap.insert "compiledCode" c o)
        _ -> v
