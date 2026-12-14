{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAttestationPublishSpec
Description : the attestation policy is published once, as a reference script, and the record names the output that carries it (#731)

The policy is applied to the two constants of a registry's release: its state script and its application. Publishing it is one transaction of the payer's
wallet whose one output carries the script, and the record names that output, the policy's hash and the network. The record is a file of its own that is
never replaced. The expected policy is derived here from the constants the deployed registry holds, by the library's derivation, with the constants named
one by one; the record and the chain are read from outside.
-}
module Cardano.KERI.Deployment.RegistryAttestationPublishSpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Attestation (
    AttestationFailure (..),
    AttestationRefusal (..),
    PublishRequest (..),
    Published (..),
    publishPolicy,
 )
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Files
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), loadBlueprint, scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.TxIn (TxIn (..), unTxId)
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (forM_, toList)
import Data.Text qualified as T
import Lens.Micro ((^.))
import System.Directory (listDirectory)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | A record with every field a different, recognisable value.
sample :: AttestationPolicyRecord
sample = AttestationPolicyRecord 0 (BS.replicate 28 0xaa) (OutputReference (BS.replicate 32 0xbb) 3) 9_810

spec :: Spec
spec = describe "#731 publishing the attestation policy" $ do
    describe "the record of a publication" $ do
        it "carries the network, the policy, the output and the size, and reads back as it was written" $ do
            decodeAttestationPolicyRecord (encodeAttestationPolicyRecord sample) `shouldBe` Right sample
            decodeAttestationPolicyRecord (encodeAttestationPolicyRecord sample{attestationNetwork = 1}) `shouldBe` Right sample{attestationNetwork = 1}
        it "is a document of exactly its five fields, in the spelling the docs state" $
            case Aeson.eitherDecodeStrict (encodeAttestationPolicyRecord sample) of
                Right (Aeson.Object fields) -> do
                    KeyMap.keys fields `shouldMatchList` map Key.fromString ["schema_version", "network", "policy", "reference", "program_bytes"]
                    KeyMap.lookup "policy" fields `shouldBe` Just (Aeson.String (T.replicate 28 "aa"))
                    KeyMap.lookup "reference" fields
                        `shouldBe` Just (Aeson.object ["transaction" Aeson..= T.replicate 32 "bb", "index" Aeson..= (3 :: Int)])
                other -> expectationFailure ("the record is not an object: " <> show other)
        it "refuses what is not a record, naming what is wrong" $
            forM_ refusals $ \(name, bytes, refused) ->
                (name, either refused (const False) (decodeAttestationPolicyRecord bytes)) `shouldBe` (name, True)
        it "is written to a file that is not there and never replaces one" $
            withSystemTempDirectory "attestation-record" $ \dir -> do
                let path = dir </> "attestation-reference.json"
                checkFileWritable path `shouldReturn` Right ()
                writeAttestationPolicyRecord path sample `shouldReturn` Right ()
                readAttestationPolicyRecord path `shouldReturn` Right sample
                writeAttestationPolicyRecord path sample{attestationNetwork = 1} `shouldReturn` Left (FileExists path)
                readAttestationPolicyRecord path `shouldReturn` Right sample
                checkFileWritable path `shouldReturn` Left (FileExists path)
                checkFileWritable (dir </> "missing" </> "x.json") `shouldReturn` Left (DirectoryMissing (dir </> "missing"))
                listDirectory dir `shouldReturn` ["attestation-reference.json"]
    describe "the publication over a registry" $ around_ withinOneMinute $ do
        it "publishes the policy of the registry's two constants as the script of one output of the payer, and names that output" $ do
            world <- newAttestedWorld 1_000
            deployment <- worldDeployment world
            let scripts = deploymentScripts deployment
                constants = AttestationContext (scriptsStateHash scripts) (scriptHashBytes (artifactScriptHash (scriptsApplication scripts)))
            expected <- either fail pure (deriveFreshnessPolicy (worldBlueprint world) constants)
            outcome <- publishPolicy (runtimeOf noFaults world){rtValidityEnd = pure (EndAt (SlotNo 20_000))} (const (pure ())) (request world deployment)
            published <- either (\failure -> expectationFailure (show failure) >> fail "not published") pure outcome
            publishedPolicy published `shouldBe` scriptHashBytes (artifactScriptHash expected)
            publishedProgramBytes published `shouldBe` toInteger (SBS.length (artifactProgram expected))
            txs <- accepted world
            case reverse txs of
                tx : _ -> do
                    transactionId tx `shouldBe` publishedTransaction published
                    let carrying = [(ix, hashScript script) | (ix, out) <- zip [0 :: Integer ..] (toList (tx ^. bodyTxL . outputsTxBodyL)), SJust script <- [out ^. referenceScriptTxOutL]]
                    carrying `shouldBe` [(attestationIndex published, artifactScriptHash expected)]
                    [out ^. addrTxOutL | out <- toList (tx ^. bodyTxL . outputsTxBodyL), out ^. referenceScriptTxOutL /= SNothing] `shouldBe` [walletAddress]
                [] -> expectationFailure "nothing was submitted"
            publishedRecord published
                `shouldBe` AttestationPolicyRecord
                    0
                    (scriptHashBytes (artifactScriptHash expected))
                    (OutputReference (hashToBytes (extractHash (unTxId (publishedTransaction published)))) (attestationIndex published))
                    (toInteger (SBS.length (artifactProgram expected)))
            publishedReference published `shouldBe` TxIn (publishedTransaction published) (TxIx (fromInteger (attestationIndex published)))
        it "gives the policy of another pair of constants another id, so the context is the registry's and not a fixed one" $ do
            world <- newAttestedWorld 1_000
            deployment <- worldDeployment world
            let scripts = deploymentScripts deployment
                state = scriptsStateHash scripts
                application = scriptHashBytes (artifactScriptHash (scriptsApplication scripts))
                idOf constants = either fail (pure . scriptHashBytes . artifactScriptHash) (deriveFreshnessPolicy (worldBlueprint world) constants)
            same <- idOf (AttestationContext state application)
            swapped <- idOf (AttestationContext application state)
            other <- idOf (AttestationContext state (BS.replicate 28 0x42))
            [same == swapped, same == other] `shouldBe` [False, False]
        it "refuses, before it builds, a blueprint that does not hold the policy, a node with no usable window, and sends nothing" $ do
            world <- newAttestedWorld 1_000
            deployment <- worldDeployment world
            absentBefore <- submissionsMade world
            emptyBlueprint <- withSystemTempDirectory "empty-blueprint" $ \dir -> do
                let path = dir <> "/plutus.json"
                BS.writeFile path "{\"validators\":[]}"
                loadBlueprint path >>= either fail pure
            absent <- publishPolicy (runtimeOf noFaults world){rtValidityEnd = pure (EndAt (SlotNo 20_000))} (const (pure ())) (request world deployment){publishBlueprint = emptyBlueprint}
            absent `shouldSatisfy` \case Left (AttestationRefused (PolicyNotDerived _)) -> True; _ -> False
            attested <- newAttestedWorld 1_000
            attestedDeployment <- worldDeployment attested
            windowlessBefore <- submissionsMade attested
            windowless <- publishPolicy (runtimeOf noFaults attested){rtValidityEnd = pure NoUsableWindow} (const (pure ())) (request attested attestedDeployment)
            windowless `shouldBe` Left (AttestationRefused NoValidityWindow)
            submissionsMade world `shouldReturn` absentBefore
            submissionsMade attested `shouldReturn` windowlessBefore
  where
    refusals :: [(String, ByteString, ReferenceRecordError -> Bool)]
    refusals =
        [ ("not json", "not json", isNotJson)
        , ("a list", "[]", (== RecordNotAnObject ""))
        , ("another version", mutate (KeyMap.insert "schema_version" (Aeson.toJSON (2 :: Int))), (== RecordUnknownSchemaVersion 2))
        , ("a network that is none", mutate (KeyMap.insert "network" (Aeson.toJSON (2 :: Int))), (== RecordNetworkOutOfRange 2))
        , ("a policy of the wrong length", mutate (KeyMap.insert "policy" (Aeson.toJSON (T.replicate 27 "aa"))), (== RecordWrongLength "policy" 28 27))
        , ("a policy that is not hexadecimal", mutate (KeyMap.insert "policy" (Aeson.toJSON (T.replicate 28 "zz"))), (== RecordNotHex "policy"))
        , ("no reference", mutate (KeyMap.delete "reference"), (== RecordMissingField "reference"))
        , ("a negative index", mutate (KeyMap.insert "reference" (Aeson.object ["transaction" Aeson..= T.replicate 32 "bb", "index" Aeson..= (-1 :: Int)])), (== RecordNegativeIndex "reference.index"))
        , ("no size", mutate (KeyMap.delete "program_bytes"), (== RecordMissingField "program_bytes"))
        ]
    request world deployment = PublishRequest{publishBlueprint = worldBlueprint world, publishDeployment = deployment, publishPayer = walletAddress}
    attestationIndex published = case attestationReference (publishedRecord published) of OutputReference _ ix -> ix
    isNotJson = \case RecordNotJson _ -> True; _ -> False
    -- the document of the sample with one thing changed
    mutate change = case Aeson.decodeStrict (encodeAttestationPolicyRecord sample) of
        Just (Aeson.Object fields) -> BL.toStrict (Aeson.encode (Aeson.Object (change fields)))
        _ -> error "the sample is not an object"
