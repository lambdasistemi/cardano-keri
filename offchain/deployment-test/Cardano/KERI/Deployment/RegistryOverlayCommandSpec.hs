{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryOverlayCommandSpec
Description : @ckeri registry overlay@ run whole: the file it writes and what it refuses (#749)

The command is run as the packaged one is, from the line a person types to the file on disk, over a registry the mock chain deployed and in a directory of
its own. A line is read by the reader the program uses and dispatched by the program's own dispatcher, with the resolver handed in.

The hashes the file must name are obtained from their producers at run time, none is written here: the application, the state program and the checkpoint
validator from the release identity of the deployed registry, and the freshness attestation policy from the record @ckeri attestation publish@ writes for
that registry.
-}
module Cardano.KERI.Deployment.RegistryOverlayCommandSpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.BountyCommitment (CommitmentFamily (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome, runInstructionsWith)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Command.Attestation (runAttestationPublishWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, hex, renderAddress)
import Cardano.KERI.Deployment.Registry.Command.Overlay (OverlayScripts (..), renderOverlay)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Derivation (DerivationRefusal (..), renderDerivationRefusal)
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..), readAttestationPolicyRecord)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.RegistryAttestationCommandSpec (openerOver, publishSettings)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedWriter, testKeyFile)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, trapToken, worldResolver, worldToken)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), deriveCommitmentFamily, scriptHashBytes)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.KERI.TestSupport.Overlay (identifierIri, overlayIdentifiers)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx.Out (valueTxOutL)
import Cardano.Ledger.BaseTypes (Network (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Char (digitToInt)
import Data.List (isInfixOf, nub, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Text.IO qualified as TIO
import Lens.Micro ((^.))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.LedgerProvider (Asset)
import System.Directory (listDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The address a payer is given as and the credentials it and a stake credential hold; the key hash of a hexadecimal string.
payerEnterprise :: String
payerEnterprise = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"

payerBase :: String
payerBase = "addr_test1qzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgy5jvc4ekfwkhvvgvzwv7m7z6hrd4sax3gzd9r90qg69j8q8mlcsz"

keyHashOf :: String -> KeyHash r
keyHashOf = KeyHash . fromMaybe (error "a key hash is 28 bytes") . hashFromBytes . unhex

unhex :: String -> BS.ByteString
unhex (a : b : rest) = BS.cons (fromIntegral (digitToInt a * 16 + digitToInt b)) (unhex rest)
unhex _ = BS.empty

payerKey, payerStakeKey :: String
payerKey = "8883cdb714313b7ac38246c1dd8d6fc3f804f153c1f1c4ca38561ba0"
payerStakeKey = "9493315cd92eb5d8c4304e67b7e16ae36d61d34502694657811a2c8e"

-- | The scripts and tokens the rendering examples name, and the entities the two tokens of the registry are written as.
renderedScripts :: OverlayScripts
renderedScripts = OverlayScripts (BS.replicate 28 1) (BS.replicate 28 2) (BS.replicate 28 3) (BS.replicate 28 4) [] (BS.replicate 32 5) (BS.replicate 32 6) (BS.replicate 28 7) (BS.replicate 28 8) (BS.replicate 28 9)

renderedRegistry :: [(String, String)]
renderedRegistry = [("ckeri.registry", stateToken), (hex (BS.replicate 32 5), stateToken), ("ckeri.registry-configuration", asset 1 6)]
  where
    stateToken = asset 2 5
    asset policy name = identifierIri "AssetClass" (hex (BS.replicate 28 policy) <> hex (BS.replicate 32 name))

zeroLine :: String
zeroLine = "nothing was submitted; nothing was spent"

-- | The name of a freshness attestation, as a signer gives it: thirty-two bytes.
chosen :: String
chosen = concat (replicate 32 "5a")

tokenText :: Asset -> String
tokenText (PolicyID (ScriptHash policy), AssetName name) = hex (hashToBytes policy) <> "." <> hex (SBS.fromShort name)

-- | The line a signer types, without the burn and the output.
overlayLine :: String -> Asset -> [String]
overlayLine blueprint token =
    ["registry", "overlay", "--blueprint", blueprint, "--state-token", tokenText token, "--koios-url", "http://koios.invalid", "--network-magic", "42"]

{- | Read the line with the program's reader and run it with the program's dispatcher, over the resolver given and no provider: the exit, what was printed
and what was printed as an error. A line the reader refuses ends as the program ends it.
-}
runLine :: RegistryResolver -> [String] -> IO (ExitCode, String, String)
runLine resolver args =
    parseInstructionsFor args >>= \case
        Left errors -> let (code, said) = registryRefusalOutcome errors in pure (code, "", unlines said)
        Right instructions -> runCaptured (runInstructionsWith unreached resolver instructions)
  where
    unreached _ _ = fail "the overlay command reached the provider it has no use for"

{- | The deployment's own identifiers, from the registry the world deployed and the record its publication writes, each name with the identifier the rule
checker must read for it; and the freshness attestation policy's bytes.
-}
deploymentIdentifiers :: World -> FilePath -> IO ([(String, String)], String)
deploymentIdentifiers world work = do
    let identity = deployedIdentity (worldDeployed world)
        release = riRelease identity
        recordPath = work </> "attestation-reference.json"
        script name bytes = (name, identifierIri "PaymentScript" bytes)
    settings <- publishSettings world (SignerKeyFile testKeyFile) recordPath
    opener <- openerOver world walletAddress
    (code, _, err) <- runCaptured (runAttestationPublishWith (worldResolver world) (scriptedWriter opener) settings)
    (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
    record <- readAttestationPolicyRecord recordPath >>= either (fail . show) pure
    deployment <- either (const (fail "the deployment of the world is not derived from its record")) pure (deriveRecordedDeployment (worldBlueprint world) identity (deployedRecord (worldDeployed world)))
    commitment <- either fail pure (deriveCommitmentFamily (worldBlueprint world))
    let policy = hex (attestationPolicy record)
    -- the registry's own two tokens, read where the chain holds them: the state token the command is given, and the token on the configuration record
    references <- worldReferences world
    let (PolicyID (ScriptHash stateHash), AssetName stateName) = worldToken world
        asset (ScriptHash policyHash) name = identifierIri "AssetClass" (hex (hashToBytes policyHash) <> hex (SBS.fromShort name))
        stateToken = asset (ScriptHash stateHash) stateName
    configurationToken <- case Tx.referenceConfiguration references of
        (_, output)
            | MaryValue _ (MultiAsset held) <- output ^. valueTxOutL
            , [(PolicyID policyOf, tokens)] <- Map.toList held
            , [(AssetName name, 1)] <- Map.toList tokens ->
                pure (asset policyOf name)
        _ -> fail "the configuration record of the world does not hold exactly one token"
    pure
        ( [ script "ckeri.application" (hex (rlApplicationPolicy release))
          , script "ckeri.state-program" (hex (rlStateProgram release))
          , script "ckeri.checkpoint" (hex (riCheckpointValidator identity))
          , script "ckeri.freshness-attestation-policy" policy
          ]
            <> publishedOf deployment
            <> observersOf deployment
            <> [script "ckeri.bounty-commitment" (hex (cfPolicy commitment))]
            <> [("ckeri.registry", stateToken), (hex (SBS.fromShort stateName), stateToken), ("ckeri.registry-configuration", configurationToken)]
        , policy
        )

{- | The scripts a deployment publishes beyond the application, the state program and the checkpoint validator, as the blueprint derives them and not as a record
names them: the booking attestation policy, the hash proof policy, the chunk certificate policy, the fact policy, the change policy and the claim policy.
-}
publishedOf :: RegistryDeployment -> [(String, String)]
publishedOf deployment =
    [ named "ckeri.booking-attestation-policy" (scriptsAttestation scripts)
    , named "ckeri.hash-proof-policy" (observerHashProof (scriptsObservers scripts))
    ]
        <> [named "ckeri.chunk-certificate-policy" certificate | Just certificate <- [observerChunkCertificate (scriptsObservers scripts)]]
        <> [named "ckeri.fact-policy" (attestationFact attested) | Just attested <- [deploymentPolicies deployment]]
        <> [named "ckeri.change-policy" (attestationChange attested) | Just attested <- [deploymentPolicies deployment]]
        <> [named "ckeri.claim-policy" (scriptsClaim scripts)]
  where
    scripts = deploymentScripts deployment
    named label artifact = (label, identifierIri "PaymentScript" (hex (scriptHashBytes (artifactScriptHash artifact))))

{- | The two observers a conviction runs, as the blueprint derives them for the deployment: identifiers of stake scripts, the kind of a withdrawal's account. That they are the
two its checkpoint validator is applied to is an example of its own in 'spec', which reads the hashes in the program.
-}
observersOf :: RegistryDeployment -> [(String, String)]
observersOf deployment =
    [ ("ckeri.enforcement-observer", identifierIri "StakeScript" (hashOf observerEnforcement))
    , ("ckeri.entitlement-observer", identifierIri "StakeScript" (hashOf observerEntitlement))
    ]
  where
    hashOf observer = hex (scriptHashBytes (artifactScriptHash (observer (scriptsObservers (deploymentScripts deployment)))))

{- | An overlay as written, with the identifiers two of its names reference exchanged and everything else left as it was: each name then resolves to the
other's hash.
-}
exchanged :: String -> String -> String -> String
exchanged one other = unlines . map swap . lines
  where
    reference name = "  cardano:hasIdentifier _:" <> map (\c -> if c `elem` (".-" :: String) then '_' else c) name <> " ."
    swap line
        | line == reference one = reference other
        | line == reference other = reference one
        | otherwise = line

spec :: Spec
spec = describe "#749 ckeri registry overlay, run whole" $ around_ withinOneMinute $ do
    it "names the registry's deployed scripts by the hashes of that deployment, and writes the one file" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            (expected, _) <- deploymentIdentifiers world work
            let out = work </> "out.ttl"
            earlier <- listDirectory work
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            overlayIdentifiers out >>= (`shouldMatchList` expected)
            listDirectory work >>= (`shouldMatchList` ("out.ttl" : earlier))
    it "is not taken for the deployment's when the identifiers of two of its names are exchanged" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            (expected, _) <- deploymentIdentifiers world work
            let out = work </> "out.ttl"
                swapped = work </> "swapped.ttl"
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            readFile out >>= writeFile swapped . exchanged "ckeri.application" "ckeri.checkpoint"
            named <- overlayIdentifiers swapped
            sort named `shouldNotBe` sort expected
            lookup "ckeri.application" named `shouldBe` lookup "ckeri.checkpoint" expected
            lookup "ckeri.checkpoint" named `shouldBe` lookup "ckeri.application" expected
    it "names the chosen attestation as the asset of the freshness attestation policy, beside the scripts" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            (expected, policy) <- deploymentIdentifiers world work
            let out = work </> "out.ttl"
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--burn-attestation", chosen, "--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            overlayIdentifiers out >>= (`shouldMatchList` (expected <> [("signer.burn-attestation", identifierIri "AssetClass" (policy <> chosen))]))
    it "names the payer by the payment key of the address it is given, and by the whole address as an entity of that key" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            (expected, _) <- deploymentIdentifiers world work
            let out = work </> "payer.ttl"
            (code, _, err) <- runLine (worldResolver world) (overlayLine blueprint (worldToken world) <> ["--payer", payerEnterprise, "--overlay-out", out])
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            overlayIdentifiers out >>= (`shouldMatchList` (expected <> [("signer.payer", identifierIri "PaymentKey" payerKey), (payerEnterprise, identifierIri "PaymentKey" payerKey)]))
    it "names the payment key and the whole address text of a payer, whatever stake reference the address has" $
        withSystemTempDirectory "overlay-render" $ \work -> do
            let scripts = renderedScripts
                address = Addr Testnet (KeyHashObj (keyHashOf payerKey))
                render stake = do
                    let out = work </> "rendered.ttl"
                    TIO.writeFile out (renderOverlay scripts Nothing (Just (address stake)))
                    overlayIdentifiers out
                scriptEntities =
                    [ ("ckeri.application", identifierIri "PaymentScript" (hex (BS.replicate 28 1)))
                    , ("ckeri.state-program", identifierIri "PaymentScript" (hex (BS.replicate 28 2)))
                    , ("ckeri.checkpoint", identifierIri "PaymentScript" (hex (BS.replicate 28 3)))
                    , ("ckeri.freshness-attestation-policy", identifierIri "PaymentScript" (hex (BS.replicate 28 4)))
                    , ("ckeri.enforcement-observer", identifierIri "StakeScript" (hex (BS.replicate 28 7)))
                    , ("ckeri.entitlement-observer", identifierIri "StakeScript" (hex (BS.replicate 28 8)))
                    , ("ckeri.bounty-commitment", identifierIri "PaymentScript" (hex (BS.replicate 28 9)))
                    ]
                        <> renderedRegistry
                payer = ("signer.payer", identifierIri "PaymentKey" payerKey)
                addressNamed text = (text, identifierIri "PaymentKey" payerKey)
                scriptStake = StakeRefBase (ScriptHashObj (ScriptHash (fromMaybe (error "hash") (hashFromBytes (BS.replicate 28 7)))))
            render StakeRefNull >>= (`shouldMatchList` (scriptEntities <> [payer, addressNamed payerEnterprise]))
            render (StakeRefBase (KeyHashObj (keyHashOf payerStakeKey))) >>= (`shouldMatchList` (scriptEntities <> [payer, addressNamed payerBase]))
            render scriptStake >>= (`shouldMatchList` (scriptEntities <> [payer, addressNamed (renderAddress (address scriptStake))]))
    it "names no payer when the overlay is written without one" $
        withSystemTempDirectory "overlay-render" $ \work -> do
            let out = work </> "rendered.ttl"
            TIO.writeFile out (renderOverlay renderedScripts Nothing Nothing)
            named <- overlayIdentifiers out
            map fst named `shouldMatchList` (["ckeri.application", "ckeri.state-program", "ckeri.checkpoint", "ckeri.freshness-attestation-policy", "ckeri.enforcement-observer", "ckeri.entitlement-observer", "ckeri.bounty-commitment"] <> map fst renderedRegistry)
    it "names as observers two scripts the deployed checkpoint validator is applied to: their hashes are in its program, and the same bytes in reverse are not" $ do
        world <- newAttestedWorld 1_000
        deployment <- either (const (fail "the deployment of the world is not derived from its record")) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world)))
        let program = SBS.fromShort (artifactProgram (scriptsCheckpoint (deploymentScripts deployment)))
            hashOf observer = scriptHashBytes (artifactScriptHash (observer (scriptsObservers (deploymentScripts deployment))))
            hashes = [hashOf observerEnforcement, hashOf observerEntitlement]
        length (nub hashes) `shouldBe` 2
        forM_ hashes $ \hash -> do
            hash `shouldSatisfy` (`BS.isInfixOf` program)
            BS.reverse hash `shouldNotSatisfy` (`BS.isInfixOf` program)
    it "names as commitment script the one both observers of the deployment are applied to: its hash is in their programs, and the same bytes in reverse are not" $ do
        world <- newAttestedWorld 1_000
        deployment <- either (const (fail "the deployment of the world is not derived from its record")) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world)))
        commitment <- cfPolicy <$> either fail pure (deriveCommitmentFamily (worldBlueprint world))
        forM_ [observerEnforcement, observerEntitlement] $ \observer -> do
            let program = SBS.fromShort (artifactProgram (observer (scriptsObservers (deploymentScripts deployment))))
            commitment `shouldSatisfy` (`BS.isInfixOf` program)
            BS.reverse commitment `shouldNotSatisfy` (`BS.isInfixOf` program)
    it "refuses a state token the chain does not resolve, with nothing spent and nothing written" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            -- a well-formed token of a registry the chain does not have
            let unknown = (fst trapToken, AssetName (SBS.toShort (BS.replicate 32 0xbb)))
            (code, out, err) <- runLine (worldResolver world) (overlayLine blueprint unknown <> ["--overlay-out", work </> "out"])
            code `shouldBe` exitCodeOf ClientRefusal
            receiptField "reason" out `shouldSatisfy` maybe False ("registry-unresolved" `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            listDirectory work `shouldReturn` []
            err `shouldNotContain` "Usage:"
    it "refuses a registry of an earlier generation in the words of its derivation, naming the blueprint given" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        let earlier = renderDerivationRefusal (RegistryPredatesAttestation (Right (BS.replicate 28 0x11)) Nothing (BS.replicate 28 0x22))
            resolver _ _ _ _ = pure (Left earlier)
        withSystemTempDirectory "overlay-command" $ \work -> do
            (code, out, _) <- runLine resolver (overlayLine blueprint (worldToken world) <> ["--overlay-out", work </> "out"])
            code `shouldBe` exitCodeOf ClientRefusal
            let reason = receiptField "reason" out
            reason `shouldSatisfy` maybe False ("registry-predates-attestation" `isInfixOf`)
            reason `shouldSatisfy` maybe False (blueprint `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            listDirectory work `shouldReturn` []
    it "refuses an output file that is already there, before the registry is resolved, and leaves it as it was" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work -> do
            let path = work </> "out"
            writeFile path "someone else's file"
            (code, out, _) <- runLine (trapResolver "the registry was resolved for a file that cannot be written") (overlayLine blueprint (worldToken world) <> ["--overlay-out", path])
            code `shouldBe` exitCodeOf ClientRefusal
            receiptField "reason" out `shouldSatisfy` maybe False (("file-exists: " <> path) `isInfixOf`)
            receiptField "spend" out `shouldBe` Just zeroLine
            readFile path `shouldReturn` "someone else's file"
    it "refuses a burn token name that is not 64 hexadecimal digits when the line is read, with nothing resolved and nothing written" $ do
        world <- newAttestedWorld 1_000
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        withSystemTempDirectory "overlay-command" $ \work ->
            forM_ ["", "zz" <> drop 2 chosen, drop 1 chosen, chosen <> "5a", drop 2 chosen, take 63 chosen <> "\353"] $ \name -> do
                (code, _, err) <-
                    runLine
                        (trapResolver "the registry was resolved for a token name that is no token name")
                        (overlayLine blueprint (worldToken world) <> ["--burn-attestation", name, "--overlay-out", work </> "out"])
                (name, code) `shouldBe` (name, ExitFailure 2)
                err `shouldContain` "ckeri: --burn-attestation "
                err `shouldContain` "Try 'ckeri registry overlay --help'."
                listDirectory work `shouldReturn` []
