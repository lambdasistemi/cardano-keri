{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryFilesSpec
Description : the reference-output record and the two files a deployment writes

The record holds facts a reader rebuilds from the chain and nothing else: its
leaf fields are spelled out here, and a document with one more is not what the
encoder writes. Each field deleted, cut, lengthened, made non-hexadecimal, given
the wrong type or a value outside its range has its own refusal, naming the
field. The two files are written without replacing either, read back together,
and refused when they describe different registries.
-}
module Cardano.KERI.Deployment.RegistryFilesSpec (spec) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.ChainQuery.ReleaseIdentity (decodeReleaseIdentity)
import Cardano.KERI.Deployment.Registry.Files
import Control.Exception (finally)
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.List (sort)
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word8)
import Paths_cardano_keri (getDataFileName)
import System.Directory (createDirectory, doesFileExist, listDirectory)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (createSymbolicLink, setFileMode)
import System.Posix.User (getEffectiveUserID)
import Test.Hspec (Spec, describe, it, pendingWith, shouldBe, shouldReturn, shouldSatisfy)

-- | A record whose every hash and transaction id is distinct from the next record's.
recordOf :: Word8 -> ReferenceRecord
recordOf n =
    ReferenceRecord
        { recordNetwork = fromIntegral (n `mod` 2)
        , recordApplication = script 0x20 1
        , recordState = script 0x30 2
        , recordAttestation = script 0x40 3
        , recordHashProof = script 0x50 4
        , recordChunkCertificate = Nothing
        , recordCheckpoint = script 0x60 5
        , recordFactPolicy = Nothing
        , recordChangePolicy = Nothing
        , recordClaimPolicy = Nothing
        , recordConfiguration = out 0x70 1
        , recordRegistryState = out 0x70 0
        , recordGenesis = BS.replicate 32 (n + 0x90)
        }
  where
    out base = OutputReference (BS.replicate 32 (n + base))
    script base index =
        ScriptReference (out base index) (BS.replicate 28 (n + base + 1))

-- | A record of the attested generation: the same, and the two policies it publishes.
attestedRecordOf :: Word8 -> ReferenceRecord
attestedRecordOf n =
    (recordOf n)
        { recordFactPolicy = Just (ScriptReference (OutputReference (BS.replicate 32 (n + 0xa0)) 6) (BS.replicate 28 (n + 0xa1)))
        , recordChangePolicy = Just (ScriptReference (OutputReference (BS.replicate 32 (n + 0xb0)) 7) (BS.replicate 28 (n + 0xb1)))
        , recordClaimPolicy = Just (ScriptReference (OutputReference (BS.replicate 32 (n + 0xc0)) 8) (BS.replicate 28 (n + 0xc1)))
        }

-- | The identity a record agrees with.
identityOf :: ReferenceRecord -> ReleaseIdentity
identityOf record =
    ReleaseIdentity
        { riNetwork = recordNetwork record
        , riRelease =
            Release
                { rlApplicationPolicy = scriptHash (recordApplication record)
                , rlApplicationCredential = scriptHash (recordApplication record)
                , rlStateProgram = scriptHash (recordState record)
                , rlStatePolicy = scriptHash (recordState record)
                }
        , riSeed = OutputReference (BS.replicate 32 0x0a) 7
        , riCheckpointValidator = scriptHash (recordCheckpoint record)
        , riDeposit = 1_000_000_000
        , riFreezeBond = 5_000_000
        , riPremium = 2_000_000
        , riMinimumAda = 5_000_000
        , riTerminationCarrier = 1_500_000
        , riMaxEquivocators = Nothing
        , riApplicationParameters =
            ApplicationParameters
                { registrationCost = 1_000_000
                , minimumTip = 500_000
                , processTime = 90_000
                , bookingWidth = 5_000
                }
        , riClaimTerms = Nothing
        }

-- | Every leaf of the document, by dotted path: the whole schema of the record.
schemaLeaves :: [Text]
schemaLeaves =
    sort $
        ["schema_version", "network", "genesis"]
            <> [ field <> "." <> leaf
               | field <- ["configuration", "registry_state"]
               , leaf <- ["transaction_id", "index"]
               ]
            <> [ field <> ".output." <> leaf
               | field <- scripts
               , leaf <- ["transaction_id", "index"]
               ]
            <> [field <> ".script_hash" | field <- scripts]
  where
    scripts =
        [ "application"
        , "state"
        , "booking_attestation"
        , "hash_proof"
        , "checkpoint_validator"
        ]

leavesOf :: Value -> [Text]
leavesOf = sort . go []
  where
    go path (Object fields) =
        concat
            [ go (path <> [Key.toText key]) value
            | (key, value) <- KeyMap.toList fields
            ]
    go path _ = [T.intercalate "." path]

documentOf :: ReferenceRecord -> Value
documentOf record =
    case Aeson.decodeStrict (encodeReferenceRecord record) of
        Just value -> value
        Nothing -> error "the encoder wrote something that is not JSON"

reencode :: Value -> ByteString
reencode = BL.toStrict . Aeson.encode

alter :: [Text] -> (Maybe Value -> Maybe Value) -> Value -> Value
alter [] _ value = value
alter [key] change (Object fields) =
    Object (alterKey (Key.fromText key) change fields)
alter (key : rest) change (Object fields) =
    Object (alterKey (Key.fromText key) (fmap (alter rest change)) fields)
alter _ _ value = value

alterKey :: Key.Key -> (Maybe Value -> Maybe Value) -> KeyMap.KeyMap Value -> KeyMap.KeyMap Value
alterKey key change fields =
    case change (KeyMap.lookup key fields) of
        Nothing -> KeyMap.delete key fields
        Just value -> KeyMap.insert key value fields

valueAt :: [Text] -> Value -> Maybe Value
valueAt [] value = Just value
valueAt (key : rest) (Object fields) =
    KeyMap.lookup (Key.fromText key) fields >>= valueAt rest
valueAt _ _ = Nothing

spec :: Spec
spec = describe "#351 the reference-output record and the deployment's two files" $ do
    describe "the record" $ do
        it "names the two policies of the attested generation, written and read back, and names none for the deployed generation" $ do
            mapM_
                ( \n ->
                    decodeReferenceRecord (encodeReferenceRecord (attestedRecordOf n))
                        `shouldBe` Right (attestedRecordOf n)
                )
                [0, 1, 2, 3]
            let attested = documentOf (attestedRecordOf 1)
            valueAt ["fact_policy", "script_hash"] attested `shouldSatisfy` isJust
            valueAt ["change_policy", "script_hash"] attested `shouldSatisfy` isJust
            -- the deployed generation's document is as it was: neither key
            valueAt ["fact_policy"] (documentOf (recordOf 1)) `shouldBe` Nothing
            valueAt ["change_policy"] (documentOf (recordOf 1)) `shouldBe` Nothing
        it "names the attested generation beside the two policies, and no generation without them" $ do
            valueAt ["generation"] (documentOf (attestedRecordOf 1)) `shouldBe` Just (String "attested")
            valueAt ["generation"] (documentOf (recordOf 1)) `shouldBe` Nothing
        it "is refused when the generation it names is not the one its policies show" $ do
            let attested = documentOf (attestedRecordOf 2)
                deployed = documentOf (recordOf 2)
            -- policies without the generation: no reader of the earlier generation can take the record for its own
            decodeReferenceRecord (reencode (alter ["generation"] (const Nothing) attested)) `shouldBe` Left (RecordGenerationDisagrees "")
            -- the attested generation without the policies
            decodeReferenceRecord (reencode (alter ["generation"] (const (Just (String "attested"))) deployed)) `shouldBe` Left (RecordGenerationDisagrees "attested")
            -- another generation beside the policies
            decodeReferenceRecord (reencode (alter ["generation"] (const (Just (String "deployed"))) attested)) `shouldBe` Left (RecordGenerationDisagrees "deployed")
            -- a generation that is not text
            decodeReferenceRecord (reencode (alter ["generation"] (const (Just (Number 2))) attested)) `shouldBe` Left (RecordWrongType "generation")
        it "names the two policies together: a document with one is refused, naming the other" $ do
            let without key = reencode (alter [key] (const Nothing) (documentOf (attestedRecordOf 2)))
            decodeReferenceRecord (without "change_policy") `shouldBe` Left (RecordMissingField "change_policy")
            decodeReferenceRecord (without "fact_policy") `shouldBe` Left (RecordMissingField "fact_policy")
        it "is read back as written, for records that share no byte" $
            mapM_
                ( \n ->
                    decodeReferenceRecord (encodeReferenceRecord (recordOf n))
                        `shouldBe` Right (recordOf n)
                )
                [0, 1, 2, 3, 4, 5]
        it "states the facts of its schema and no other: no identity of a registrant, no key set" $
            mapM_
                (\n -> leavesOf (documentOf (recordOf n)) `shouldBe` schemaLeaves)
                [0, 1, 2]
        it "names the booking attestation policy beside the hash-proof policy, and no registration observer or credential registration" $ do
            let document = documentOf (recordOf 2)
            valueAt ["booking_attestation", "script_hash"] document `shouldSatisfy` isJust
            valueAt ["registration_observer"] document `shouldBe` Nothing
            valueAt ["credential_registration"] document `shouldBe` Nothing
            valueAt ["booking_attestation", "script_hash"] document
                `shouldSatisfy` (/= valueAt ["hash_proof", "script_hash"] document)
        it "carries a schema version, and a reader of another version refuses it by name" $ do
            valueAt ["schema_version"] (documentOf (recordOf 1)) `shouldBe` Just (Number 3)
            -- version 1 is a record of its own kind, with its own fields: a current document that claims it lacks them
            decodeStoredRecord
                (reencode (alter ["schema_version"] (const (Just (Number 1))) (documentOf (recordOf 1))))
                `shouldBe` Left (RecordMissingField "template")
            decodeReferenceRecord
                (reencode (alter ["schema_version"] (const (Just (Number 4))) (documentOf (recordOf 1))))
                `shouldBe` Left (RecordUnknownSchemaVersion 4)
            -- the record of the earlier design (version 2, with the template of the state script) is refused by name
            decodeReferenceRecord
                (reencode (alter ["schema_version"] (const (Just (Number 2))) (documentOf (recordOf 1))))
                `shouldBe` Left (RecordUnknownSchemaVersion 2)
        it "refuses a document that is not JSON, and one that is not an object" $ do
            case decodeReferenceRecord "not json" of
                Left (RecordNotJson _) -> pure ()
                other -> fail ("expected not JSON, got " <> show other)
            decodeReferenceRecord "[]" `shouldBe` Left (RecordNotAnObject "")
        it "names the field a document lacks, for every field of the schema" $
            mapM_
                ( \leaf ->
                    decodeReferenceRecord
                        (reencode (alter (T.splitOn "." leaf) (const Nothing) (documentOf (recordOf 2))))
                        `shouldBe` Left (RecordMissingField (missingNameFor leaf))
                )
                [leaf | leaf <- schemaLeaves, leaf /= "schema_version"]
        it "names the hash a document cuts, lengthens or writes in no hexadecimal" $ do
            let hashes =
                    [ ("application.script_hash", 28)
                    , ("state.script_hash", 28)
                    , ("booking_attestation.script_hash", 28)
                    , ("hash_proof.script_hash", 28)
                    , ("checkpoint_validator.script_hash", 28)
                    , ("genesis", 32)
                    , ("configuration.transaction_id", 32)
                    , ("registry_state.transaction_id", 32)
                    , ("application.output.transaction_id", 32)
                    ]
                alterHash leaf text =
                    reencode (alter (T.splitOn "." leaf) (const (Just (String text))) (documentOf (recordOf 2)))
            mapM_
                ( \(leaf, size) -> do
                    decodeReferenceRecord (alterHash leaf (T.replicate (size - 1) "ab"))
                        `shouldBe` Left (RecordWrongLength leaf size (size - 1))
                    decodeReferenceRecord (alterHash leaf (T.replicate (size + 1) "ab"))
                        `shouldBe` Left (RecordWrongLength leaf size (size + 1))
                    decodeReferenceRecord (alterHash leaf (T.replicate size "zz"))
                        `shouldBe` Left (RecordNotHex leaf)
                )
                hashes
        it "refuses a negative output index, a network that is neither 0 nor 1, and a field of the wrong type" $ do
            let withValue path value =
                    reencode (alter (T.splitOn "." path) (const (Just value)) (documentOf (recordOf 2)))
            decodeReferenceRecord (withValue "application.output.index" (Number (-3)))
                `shouldBe` Left (RecordNegativeIndex "application.output.index")
            decodeReferenceRecord (withValue "network" (Number 2))
                `shouldBe` Left (RecordNetworkOutOfRange 2)
            decodeReferenceRecord (withValue "network" (String "0"))
                `shouldBe` Left (RecordWrongType "network")
            decodeReferenceRecord (withValue "genesis" (Number 7))
                `shouldBe` Left (RecordWrongType "genesis")
            decodeReferenceRecord (withValue "state" (String "x"))
                `shouldBe` Left (RecordNotAnObject "state")

    describe "the agreement of the record with the release identity" $ do
        it "finds nothing between files that describe one registry" $
            mapM_
                (\n -> recordMismatches (identityOf (recordOf n)) (recordOf n) `shouldBe` [])
                [0, 1, 2, 3]
        it "names each fact the two files state differently" $ do
            let record = recordOf 1
                identity = identityOf record
                other = BS.replicate 28 0xee
            recordMismatches identity record{recordNetwork = 1 - recordNetwork record}
                `shouldBe` [NetworkDiffers]
            recordMismatches identity record{recordApplication = (recordApplication record){scriptHash = other}}
                `shouldBe` [ApplicationHashDiffers]
            recordMismatches identity record{recordState = (recordState record){scriptHash = other}}
                `shouldBe` [StateHashDiffers]
            recordMismatches identity record{recordCheckpoint = (recordCheckpoint record){scriptHash = other}}
                `shouldBe` [CheckpointHashDiffers]

    describe "version 1 records: read from a genuine local deployment, never written" $ do
        it "reads the record of a local-chain deployment as a legacy record that keeps its observer under its own name" $ do
            record <- legacyFixture
            case decodeStoredRecord record of
                Right (LegacyRecord legacy) -> do
                    scriptHash (legacyRegistrationObserver legacy)
                        `shouldBe` hexBytes "ae83b475c9644bac95cb41445635a3e9350ac6e25cf42d7127a01369"
                    scriptHash (legacyHashProof legacy)
                        `shouldBe` hexBytes "2f4f20ad4e4362ce8e18848c7a69515a0de5a5efe561cc4ebcdd5221"
                    legacyCredentialRegistration legacy
                        `shouldBe` Just (hexBytes "cc1c6f60c0b43852cbdb8e559909386b16e409de189bb869c338cad545121bef")
                    legacyNetwork legacy `shouldBe` 0
                other -> fail ("not a legacy record: " <> show other)
        it "agrees with the release identity of the same deployment, and disagrees with another registry's" $ do
            record <- legacyFixture
            identityBytes <- fixtureBytes "release-identity.json"
            identity <- either (fail . show) pure (decodeReleaseIdentity identityBytes)
            legacy <- case decodeStoredRecord record of
                Right (LegacyRecord found) -> pure found
                other -> fail ("not a legacy record: " <> show other)
            legacyRecordMismatches identity legacy `shouldBe` []
            legacyRecordMismatches identity{riNetwork = 1} legacy `shouldBe` [NetworkDiffers]
            legacyRecordMismatches identity{riCheckpointValidator = BS.replicate 28 0x99} legacy
                `shouldBe` [CheckpointHashDiffers]
        it "is refused by the current reader by name, and its observer is never read as the attestation" $ do
            record <- legacyFixture
            decodeReferenceRecord record `shouldBe` Left RecordPredatesAttestation
            -- the same document called version 3 has no booking attestation: the observer is not taken for it
            let renumbered = reencode (alter ["schema_version"] (const (Just (Number 3))) (jsonOf record))
            decodeStoredRecord renumbered `shouldBe` Left (RecordMissingField "booking_attestation")
        it "is a record no function writes: what is written is version 3, and reads back as the current record" $
            mapM_
                ( \n -> do
                    let written = encodeReferenceRecord (recordOf n)
                    valueAt ["schema_version"] (jsonOf written) `shouldBe` Just (Number 3)
                    decodeStoredRecord written `shouldBe` Right (CurrentRecord (recordOf n))
                )
                [0, 1, 2]
        it "is read with its identity by the reader of both versions, and refused by name by the reader a command uses" $ do
            recordPath <- fixturePath "reference-outputs.json"
            identityPath <- fixturePath "release-identity.json"
            readStoredDeploymentFiles identityPath recordPath >>= \case
                Right (_, LegacyRecord _) -> pure ()
                other -> fail ("not read as a legacy record: " <> show other)
            readDeploymentFiles identityPath recordPath >>= \case
                Left (RecordFileInvalid path RecordPredatesAttestation) -> path `shouldBe` recordPath
                other -> fail ("not refused by name: " <> show other)

    describe "the files" $ do
        it "are written, and read back together as the identity and the record" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 3
                    identity = identityOf record
                    identityFile = directory </> "release-identity.json"
                    recordFile = directory </> "reference-outputs.json"
                checkFilesWritable identityFile recordFile `shouldReturn` Right ()
                writeDeploymentFiles identityFile recordFile identity record
                    `shouldReturn` Right ()
                readDeploymentFiles identityFile recordFile
                    `shouldReturn` Right (identity, record)
                BS.readFile identityFile >>= \bytes ->
                    decodeReleaseIdentity bytes `shouldBe` Right identity
                sort <$> listDirectory directory
                    `shouldReturn` ["reference-outputs.json", "release-identity.json"]
        it "are not written over: either file already there stops the deployment before it spends" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 1
                    identityFile = directory </> "release-identity.json"
                    recordFile = directory </> "reference-outputs.json"
                BS.writeFile recordFile "someone else's"
                checkFilesWritable identityFile recordFile
                    `shouldReturn` Left (FileExists recordFile)
                writeDeploymentFiles identityFile recordFile (identityOf record) record
                    `shouldReturn` Left (FileExists recordFile)
                doesFileExist identityFile `shouldReturn` False
                BS.readFile recordFile `shouldReturn` "someone else's"
                BS.writeFile identityFile "another's"
                checkFilesWritable identityFile (directory </> "other.json")
                    `shouldReturn` Left (FileExists identityFile)
        it "need the directory they go to" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let missing = directory </> "absent"
                checkFilesWritable (missing </> "a.json") (directory </> "b.json")
                    `shouldReturn` Left (DirectoryMissing missing)
                createDirectory missing
                checkFilesWritable (missing </> "a.json") (directory </> "b.json")
                    `shouldReturn` Right ()
        it "need a directory a file can be created in: a read-only one is refused by name before anything is spent" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                root <- (== 0) <$> getEffectiveUserID
                if root
                    then pendingWith "a superuser can create files in a read-only directory"
                    else do
                        let record = recordOf 1
                            writable = directory </> "writable"
                            readOnly = directory </> "read-only"
                            identityFile = writable </> "release-identity.json"
                            recordFile = readOnly </> "reference-outputs.json"
                        createDirectory writable
                        createDirectory readOnly
                        setFileMode readOnly 0o555
                        ( do
                                checkFilesWritable identityFile recordFile
                                    `shouldReturn` Left (DirectoryNotWritable readOnly)
                                writeDeploymentFiles identityFile recordFile (identityOf record) record
                                    `shouldReturn` Left (DirectoryNotWritable readOnly)
                                -- nothing was written in the directory that could be
                                listDirectory writable `shouldReturn` []
                            )
                            `finally` setFileMode readOnly 0o755
        it "are not given one destination: the same path, however spelled, stops the deployment before it spends" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 1
                    one = directory </> "both.json"
                    spelledOtherwise = directory </> "." </> "both.json"
                checkFilesWritable one one `shouldReturn` Left (SameDestination one)
                checkFilesWritable one spelledOtherwise `shouldReturn` Left (SameDestination one)
                writeDeploymentFiles one spelledOtherwise (identityOf record) record
                    `shouldReturn` Left (SameDestination one)
                listDirectory directory `shouldReturn` []
        it "are not given one destination under two names: a symlinked directory is the same destination, and two distinct paths are not" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 1
                    out = directory </> "out"
                    alias = directory </> "alias"
                    other = directory </> "other"
                createDirectory out
                createDirectory other
                createSymbolicLink out alias
                let viaOut = out </> "result.json"
                    viaAlias = alias </> "result.json"
                checkFilesWritable viaOut viaAlias `shouldReturn` Left (SameDestination viaOut)
                writeDeploymentFiles viaOut viaAlias (identityOf record) record
                    `shouldReturn` Left (SameDestination viaOut)
                listDirectory out `shouldReturn` []
                -- the control: genuinely distinct destinations, one of them through the link
                checkFilesWritable viaAlias (other </> "result.json") `shouldReturn` Right ()
                checkFilesWritable (out </> "a.json") (alias </> "b.json") `shouldReturn` Right ()
        it "are not written where something other than a file is: a directory is refused by name before anything is spent" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 1
                    identityFile = directory </> "release-identity.json"
                    recordFile = directory </> "reference-outputs.json"
                createDirectory recordFile
                checkFilesWritable identityFile recordFile `shouldReturn` Left (NotAFile recordFile)
                writeDeploymentFiles identityFile recordFile (identityOf record) record
                    `shouldReturn` Left (NotAFile recordFile)
                doesFileExist identityFile `shouldReturn` False
        it "are never written over, whatever appears between the check and the write" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let path = directory </> "appeared.json"
                BS.writeFile path "another's"
                writeFileNew path "ours" `shouldReturn` Left (FileExists path)
                BS.readFile path `shouldReturn` "another's"
                sort <$> listDirectory directory `shouldReturn` ["appeared.json"]
                let fresh = directory </> "fresh.json"
                writeFileNew fresh "ours" `shouldReturn` Right ()
                BS.readFile fresh `shouldReturn` "ours"
                sort <$> listDirectory directory `shouldReturn` ["appeared.json", "fresh.json"]
        it "are refused as a pair when they describe different registries" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let record = recordOf 2
                    identityFile = directory </> "release-identity.json"
                    recordFile = directory </> "reference-outputs.json"
                    foreign' = recordOf 3
                writeDeploymentFiles identityFile recordFile (identityOf record) foreign'
                    `shouldReturn` Right ()
                readDeploymentFiles identityFile recordFile
                    >>= (`shouldBe` Left (FilesDisagree (recordMismatches (identityOf record) foreign')))
                recordMismatches (identityOf record) foreign' `shouldBe` [NetworkDiffers, ApplicationHashDiffers, StateHashDiffers, CheckpointHashDiffers]
        it "are refused when either is not what it says: an identity file with a field cut names the field" $
            withSystemTempDirectory "registry-files" $ \directory -> do
                let identityFile = directory </> "release-identity.json"
                    recordFile = directory </> "reference-outputs.json"
                BS.writeFile identityFile "{}"
                BS.writeFile recordFile (encodeReferenceRecord (recordOf 1))
                result <- readDeploymentFiles identityFile recordFile
                case result of
                    Left (IdentityFileInvalid path _) -> path `shouldBe` identityFile
                    other -> fail ("expected the identity file refused, got " <> show other)

missingNameFor :: Text -> Text
missingNameFor leaf = leaf

-- | The path of a file of the genuine version 1 deployment the fixtures hold.
fixturePath :: FilePath -> IO FilePath
fixturePath name = getDataFileName ("deployment-test/fixtures/registry-v1/" <> name)

fixtureBytes :: FilePath -> IO ByteString
fixtureBytes name = fixturePath name >>= BS.readFile

-- | The reference-output record a local-chain deployment of the earlier design wrote.
legacyFixture :: IO ByteString
legacyFixture = fixtureBytes "reference-outputs.json"

-- | The document of some bytes.
jsonOf :: ByteString -> Value
jsonOf bytes = either (error . ("not JSON: " <>)) id (Aeson.eitherDecodeStrict bytes)

hexBytes :: ByteString -> ByteString
hexBytes text = either (error "not hexadecimal") id (convertFromBase Base16 text)
