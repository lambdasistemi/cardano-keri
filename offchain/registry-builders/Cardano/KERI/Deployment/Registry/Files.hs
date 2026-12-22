{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Files
Description : The two files a registry deployment writes when asked

A deployment of a registry writes two files, each only when asked for: without the option that names it the file is not written and the receipt carries its content. The release identity is the
document of "Cardano.KERI.ChainQuery.ReleaseIdentity": everything a program
needs to follow and read the registry. The reference-output record says where
the deployment published what its transactions read by reference: the application, the state script, the booking attestation policy, the
hash-proof policy and the checkpoint validator, and the registry's
configuration record. It holds only facts a reader can rebuild from the chain:
output references, script hashes, transaction ids and the network. It names no
registered identity.

This is the one module of the deployment that touches the release identity's
file codec: the commands take and give an identity through here.
-}
module Cardano.KERI.Deployment.Registry.Files (
    -- * The reference-output record
    ScriptReference (..),
    ReferenceRecord (..),
    LegacyReferenceRecord (..),
    StoredRecord (..),
    ReferenceRecordError (..),
    encodeReferenceRecord,
    referenceRecordValue,
    decodeReferenceRecord,
    decodeStoredRecord,

    -- * Agreement of the two files
    RecordMismatch (..),
    recordMismatches,
    legacyRecordMismatches,

    -- * The record of a published attestation policy
    AttestationPolicyRecord (..),
    encodeAttestationPolicyRecord,
    decodeAttestationPolicyRecord,
    readAttestationPolicyRecord,
    writeAttestationPolicyRecord,
    checkFileWritable,

    -- * The files
    FilesError (..),
    checkFilesWritable,
    checkRequestedFilesWritable,
    writeDeploymentFiles,
    writeRequestedFiles,
    writeFileNew,
    readDeploymentFiles,
    readStoredDeploymentFiles,
    renderIdentity,
) where

import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.ChainQuery.ReleaseIdentity (
    ReleaseIdentityError,
    decodeReleaseIdentity,
    encodeReleaseIdentity,
 )
import Control.Exception (IOException, try)
import Control.Monad (forM_, unless, when)
import Data.Aeson (Value (..), object, (.=))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing)
import Data.Scientific (base10Exponent, floatingOrInteger, isInteger)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import System.Directory (
    canonicalizePath,
    doesDirectoryExist,
    doesFileExist,
    removeFile,
 )
import System.FilePath (takeDirectory, takeFileName, (</>))
import System.IO (hClose, openBinaryTempFile)
import System.IO.Error (isAlreadyExistsError)
import System.Posix.Files (createLink)

-- | A published script: the output that holds it and its script hash.
data ScriptReference = ScriptReference
    { scriptOutput :: !OutputReference
    , scriptHash :: !ByteString
    -- ^ the 28 bytes of the script's hash
    }
    deriving stock (Eq, Show)

{- | Where a deployment published what its transactions read by reference. The
transaction ids are 32 bytes, the hashes 28.
-}
data ReferenceRecord = ReferenceRecord
    { recordNetwork :: !Integer
    -- ^ the network discriminator the deployment ran on: 0 or 1
    , recordApplication :: !ScriptReference
    , recordState :: !ScriptReference
    , recordAttestation :: !ScriptReference
    -- ^ the booking attestation policy the application is applied to, distinct from the historical registration observer
    , recordHashProof :: !ScriptReference
    , recordChunkCertificate :: !(Maybe ScriptReference)
    -- ^ the chunk-certificate policy the hash-proof policy is applied to; absent from a record whose generation has none
    , recordCheckpoint :: !ScriptReference
    , recordFactPolicy :: !(Maybe ScriptReference)
    -- ^ the fact policy of the attested generation; absent in a record of the deployed generation
    , recordChangePolicy :: !(Maybe ScriptReference)
    -- ^ the change policy of the attested generation; absent exactly when the fact policy is
    , recordClaimPolicy :: !(Maybe ScriptReference)
    -- ^ the claim policy; absent from a record written before checkpoints could be claimed
    , recordConfiguration :: !OutputReference
    -- ^ the registry's configuration record
    , recordRegistryState :: !OutputReference
    -- ^ the output the genesis created to hold the registry's state
    , recordGenesis :: !ByteString
    -- ^ the transaction that created the registry
    }
    deriving stock (Eq, Show)

{- | A version 1 record, as an earlier deployment wrote it: it names the registration observer and the transaction
that registered its credential. It is read, never written, and its observer is never a booking attestation.
-}
data LegacyReferenceRecord = LegacyReferenceRecord
    { legacyNetwork :: !Integer
    , legacyTemplate :: !OutputReference
    , legacyApplication :: !ScriptReference
    , legacyState :: !ScriptReference
    , legacyRegistrationObserver :: !ScriptReference
    , legacyHashProof :: !ScriptReference
    , legacyCheckpoint :: !ScriptReference
    , legacyConfiguration :: !OutputReference
    , legacyRegistryState :: !OutputReference
    , legacyCredentialRegistration :: !(Maybe ByteString)
    , legacyGenesis :: !ByteString
    }
    deriving stock (Eq, Show)

-- | A record a file holds, of either version.
data StoredRecord
    = CurrentRecord !ReferenceRecord
    | LegacyRecord !LegacyReferenceRecord
    deriving stock (Eq, Show)

-- | Why a document is not a reference-output record: one constructor per kind of problem.
data ReferenceRecordError
    = -- | the text is not JSON
      RecordNotJson !String
    | -- | the value at this path (empty for the document) is not an object
      RecordNotAnObject !Text
    | -- | no value at this path
      RecordMissingField !Text
    | -- | the value at this path is not of the type of the field
      RecordWrongType !Text
    | -- | the schema version of the document is not the one this reader knows
      RecordUnknownSchemaVersion !Integer
    | -- | the document is a version 1 record: it names the registration observer, not the booking attestation policy
      RecordPredatesAttestation
    | {- | the generation the record names (empty when it names none) is not the one its policies show: a record that names
      the attestation policies names the attested generation, and one that names the attested generation names the policies
      -}
      RecordGenerationDisagrees !Text
    | -- | the text at this path is not hexadecimal
      RecordNotHex !Text
    | -- | the hash or transaction id at this path has this many bytes where it needs that many
      RecordWrongLength !Text !Int !Int
    | -- | the output index at this path is below zero
      RecordNegativeIndex !Text
    | -- | the network is neither 0 nor 1
      RecordNetworkOutOfRange !Integer
    deriving stock (Eq, Show)

recordSchemaVersion :: Integer
recordSchemaVersion = 3

-- | The version of the records an earlier design wrote: read, never written.
legacySchemaVersion :: Integer
legacySchemaVersion = 1

-- | The document of a record, as the text of its file.
encodeReferenceRecord :: ReferenceRecord -> ByteString
encodeReferenceRecord = BL.toStrict . Aeson.encode . referenceRecordValue

-- | The document of a record, as a JSON value: what its file holds.
referenceRecordValue :: ReferenceRecord -> Value
referenceRecordValue record =
    object $
        [ "schema_version" .= recordSchemaVersion
        , "network" .= recordNetwork record
        , "application" .= scriptValue (recordApplication record)
        , "state" .= scriptValue (recordState record)
        , "booking_attestation" .= scriptValue (recordAttestation record)
        , "hash_proof" .= scriptValue (recordHashProof record)
        , "checkpoint_validator" .= scriptValue (recordCheckpoint record)
        , "configuration" .= outputValue (recordConfiguration record)
        , "registry_state" .= outputValue (recordRegistryState record)
        , "genesis" .= hex (recordGenesis record)
        ]
            <> ["generation" .= attestedGeneration | isJust (recordFactPolicy record)]
            <> ["chunk_certificate" .= scriptValue reference | Just reference <- [recordChunkCertificate record]]
            <> ["fact_policy" .= scriptValue reference | Just reference <- [recordFactPolicy record]]
            <> ["change_policy" .= scriptValue reference | Just reference <- [recordChangePolicy record]]
            <> ["claim_policy" .= scriptValue reference | Just reference <- [recordClaimPolicy record]]
  where
    outputValue (OutputReference transaction index) =
        object ["transaction_id" .= hex transaction, "index" .= index]
    scriptValue (ScriptReference output hash) =
        object
            [ "output" .= outputValue output
            , "script_hash" .= hex hash
            ]

hex :: ByteString -> Text
hex = TE.decodeUtf8 . convertToBase Base16

-- | The current record a document names, or why it names none. A version 1 document is named, not unknown.
decodeReferenceRecord :: ByteString -> Either ReferenceRecordError ReferenceRecord
decodeReferenceRecord bytes =
    decodeStoredRecord bytes >>= \case
        CurrentRecord record -> Right record
        LegacyRecord _ -> Left RecordPredatesAttestation

-- | The record a document names, of either version, or why it names none.
decodeStoredRecord :: ByteString -> Either ReferenceRecordError StoredRecord
decodeStoredRecord bytes = do
    document <- either (Left . RecordNotJson) Right (Aeson.eitherDecodeStrict bytes)
    root <- objectOf "" document
    version <- integerAt [] root "schema_version"
    unless (version `elem` [legacySchemaVersion, recordSchemaVersion]) $
        Left (RecordUnknownSchemaVersion version)
    network <- integerAt [] root "network"
    unless (network `elem` [0, 1]) $
        Left (RecordNetworkOutOfRange network)
    if version == recordSchemaVersion
        then
            fmap CurrentRecord $
                ReferenceRecord network
                    <$> scriptAt root "application"
                    <*> scriptAt root "state"
                    <*> scriptAt root "booking_attestation"
                    <*> scriptAt root "hash_proof"
                    <*> optionalScriptAt root "chunk_certificate"
                    <*> scriptAt root "checkpoint_validator"
                    <*> optionalScriptAt root "fact_policy"
                    <*> optionalScriptAt root "change_policy"
                    <*> optionalScriptAt root "claim_policy"
                    <*> outputAt [] root "configuration"
                    <*> outputAt [] root "registry_state"
                    <*> hashAt [] root "genesis" 32
                    >>= bothPoliciesOrNeither
                    >>= generationAgrees root
        else
            fmap LegacyRecord $
                LegacyReferenceRecord network
                    <$> outputAt [] root "template"
                    <*> scriptAt root "application"
                    <*> scriptAt root "state"
                    <*> scriptAt root "registration_observer"
                    <*> scriptAt root "hash_proof"
                    <*> scriptAt root "checkpoint_validator"
                    <*> outputAt [] root "configuration"
                    <*> outputAt [] root "registry_state"
                    <*> optionalHashAt [] root "credential_registration" 32
                    <*> hashAt [] root "genesis" 32

-- | A published script that may be absent: the policies of the attested generation.
optionalScriptAt :: Fields -> Text -> Either ReferenceRecordError (Maybe ScriptReference)
optionalScriptAt fields name = case KeyMap.lookup (Key.fromText name) fields of
    Nothing -> Right Nothing
    Just _ -> Just <$> scriptAt fields name

-- | The generation of a registry whose record names the attestation policies: the wire version of the attested generation.
attestedGeneration :: Text
attestedGeneration = "attested"

{- | The generation the record names is the one its policies show. The attested generation is a wire version of its own, with its
own evidence, its own script identities and its own reader of the signed event, and a record names it: a record that carries the
attestation policies without naming the generation, or names it without the policies, or names another generation, is refused
and no reader of the earlier generation can take it for its own. A record of the earlier generation names none.
-}
generationAgrees :: Fields -> ReferenceRecord -> Either ReferenceRecordError ReferenceRecord
generationAgrees root record = do
    named <- case KeyMap.lookup (Key.fromText "generation") root of
        Nothing -> Right Nothing
        Just (String text) -> Right (Just text)
        Just _ -> Left (RecordWrongType "generation")
    let attested = isJust (recordFactPolicy record)
    if (attested && named == Just attestedGeneration) || (not attested && isNothing named)
        then Right record
        else Left (RecordGenerationDisagrees (fromMaybe "" named))

-- | The two policies of the attested generation are named together or not at all.
bothPoliciesOrNeither :: ReferenceRecord -> Either ReferenceRecordError ReferenceRecord
bothPoliciesOrNeither record = case (recordFactPolicy record, recordChangePolicy record) of
    (Just _, Nothing) -> Left (RecordMissingField "change_policy")
    (Nothing, Just _) -> Left (RecordMissingField "fact_policy")
    _ -> Right record

scriptAt :: Fields -> Text -> Either ReferenceRecordError ScriptReference
scriptAt fields name = do
    script <- objectAt [] fields name
    ScriptReference
        <$> outputAt [name] script "output"
        <*> hashAt [name] script "script_hash" 28

type Fields = KeyMap.KeyMap Value

pathOf :: [Text] -> Text -> Text
pathOf parents name = T.intercalate "." (parents <> [name])

objectOf :: Text -> Value -> Either ReferenceRecordError Fields
objectOf _ (Object fields) = Right fields
objectOf at _ = Left (RecordNotAnObject at)

fieldAt :: [Text] -> Fields -> Text -> Either ReferenceRecordError Value
fieldAt parents fields name =
    maybe
        (Left (RecordMissingField (pathOf parents name)))
        Right
        (KeyMap.lookup (Key.fromText name) fields)

objectAt :: [Text] -> Fields -> Text -> Either ReferenceRecordError Fields
objectAt parents fields name =
    fieldAt parents fields name >>= objectOf (pathOf parents name)

integerAt :: [Text] -> Fields -> Text -> Either ReferenceRecordError Integer
integerAt parents fields name = do
    value <- fieldAt parents fields name
    case value of
        Number n
            | isInteger n
            , base10Exponent n < 100_000
            , Right integer <- floatingOrInteger @Double n ->
                Right integer
        _ -> Left (RecordWrongType (pathOf parents name))

hashAt ::
    [Text] -> Fields -> Text -> Int -> Either ReferenceRecordError ByteString
hashAt parents fields name expected = do
    value <- fieldAt parents fields name
    text <- case value of
        String t -> Right t
        _ -> Left (RecordWrongType (pathOf parents name))
    bytes <-
        either
            (const (Left (RecordNotHex (pathOf parents name))))
            Right
            (convertFromBase Base16 (TE.encodeUtf8 text))
    if BS.length bytes /= expected
        then Left (RecordWrongLength (pathOf parents name) expected (BS.length bytes))
        else Right bytes

optionalHashAt ::
    [Text] -> Fields -> Text -> Int -> Either ReferenceRecordError (Maybe ByteString)
optionalHashAt parents fields name expected = do
    value <- fieldAt parents fields name
    case value of
        Null -> Right Nothing
        _ -> Just <$> hashAt parents fields name expected

outputAt ::
    [Text] -> Fields -> Text -> Either ReferenceRecordError OutputReference
outputAt parents fields name = do
    output <- objectAt parents fields name
    let at = parents <> [name]
    transaction <- hashAt at output "transaction_id" 32
    index <- integerAt at output "index"
    if index < 0
        then Left (RecordNegativeIndex (pathOf at "index"))
        else Right (OutputReference transaction index)

-- | Where a version 1 record and the release identity say different things.
legacyRecordMismatches :: ReleaseIdentity -> LegacyReferenceRecord -> [RecordMismatch]
legacyRecordMismatches identity record =
    agreement
        identity
        (legacyNetwork record)
        (scriptHash (legacyApplication record))
        (scriptHash (legacyState record))
        (scriptHash (legacyCheckpoint record))

-- | Both files, the record of either version.
readStoredDeploymentFiles ::
    FilePath -> FilePath -> IO (Either FilesError (ReleaseIdentity, StoredRecord))
readStoredDeploymentFiles identityPath recordPath = do
    identityBytes <- readOneFile identityPath
    recordBytes <- readOneFile recordPath
    pure $ do
        identityText <- identityBytes
        recordText <- recordBytes
        identity <-
            either (Left . IdentityFileInvalid identityPath) Right (decodeReleaseIdentity identityText)
        record <-
            either (Left . RecordFileInvalid recordPath) Right (decodeStoredRecord recordText)
        let mismatches = case record of
                CurrentRecord current -> recordMismatches identity current
                LegacyRecord legacy -> legacyRecordMismatches identity legacy
        forM_ [() | not (null mismatches)] $ \() -> Left (FilesDisagree mismatches)
        pure (identity, record)

-- | A fact the two files state differently.
data RecordMismatch
    = NetworkDiffers
    | ApplicationHashDiffers
    | StateHashDiffers
    | CheckpointHashDiffers
    deriving stock (Eq, Show)

{- | Where the reference-output record and the release identity say different
things about one registry: the network, and the script hash of the
application, of the state script and of the checkpoint validator.
-}
recordMismatches :: ReleaseIdentity -> ReferenceRecord -> [RecordMismatch]
recordMismatches identity record =
    agreement
        identity
        (recordNetwork record)
        (scriptHash (recordApplication record))
        (scriptHash (recordState record))
        (scriptHash (recordCheckpoint record))

-- | The facts both versions of a record state, against the release identity.
agreement :: ReleaseIdentity -> Integer -> ByteString -> ByteString -> ByteString -> [RecordMismatch]
agreement identity network application state checkpoint =
    [NetworkDiffers | network /= riNetwork identity]
        <> [ ApplicationHashDiffers
           | application /= rlApplicationPolicy release || application /= rlApplicationCredential release
           ]
        <> [StateHashDiffers | state /= rlStatePolicy release]
        <> [CheckpointHashDiffers | checkpoint /= riCheckpointValidator identity]
  where
    release = riRelease identity

-- | Why the files were not written or read.
data FilesError
    = -- | a file is already there; a deployment does not overwrite another's
      FileExists !FilePath
    | -- | the directory the file goes to does not exist
      DirectoryMissing !FilePath
    | -- | files cannot be created in the directory the file goes to
      DirectoryNotWritable !FilePath
    | -- | something other than a file is where a file goes
      NotAFile !FilePath
    | -- | the two files are given the same destination
      SameDestination !FilePath
    | -- | the system refused this file
      FileIo !FilePath !String
    | -- | the release identity file is not a release identity
      IdentityFileInvalid !FilePath !ReleaseIdentityError
    | -- | the reference-output record file is not a record
      RecordFileInvalid !FilePath !ReferenceRecordError
    | -- | the two files describe different registries
      FilesDisagree ![RecordMismatch]
    deriving stock (Eq, Show)

{- | Whether the two files can be written: neither is there and their
directories are. A deployment asks before it spends anything.
-}
checkFilesWritable :: FilePath -> FilePath -> IO (Either FilesError ())
checkFilesWritable identityPath recordPath = do
    sameIdentity <- canonical identityPath
    sameRecord <- canonical recordPath
    if sameIdentity == sameRecord
        then pure (Left (SameDestination identityPath))
        else do
            results <- traverse check [identityPath, recordPath]
            pure (sequence_ results)
  where
    canonical path = do
        parent <- canonicalizePath (directoryOf path)
        pure (parent </> takeFileName path)
    check = checkFileWritable

{- | Whether the files that are asked for can be written: each path that is given is free and its directory is, and the two are not one destination. A file that is not asked for
is not looked at. A deployment asks before it spends anything.
-}
checkRequestedFilesWritable :: Maybe FilePath -> Maybe FilePath -> IO (Either FilesError ())
checkRequestedFilesWritable identityPath recordPath = case (identityPath, recordPath) of
    (Just identity, Just record) -> checkFilesWritable identity record
    _ -> sequence_ <$> traverse checkFileWritable (catMaybes [identityPath, recordPath])

-- | Whether one file can be written: nothing is there and its directory is. A command asks before it spends anything.
checkFileWritable :: FilePath -> IO (Either FilesError ())
checkFileWritable path = do
    isDirectory <- doesDirectoryExist path
    isFile <- doesFileExist path
    parent <- doesDirectoryExist (directoryOf path)
    probed <- if parent then probeWritable (directoryOf path) else pure True
    pure $
        if isDirectory
            then Left (NotAFile path)
            else
                if isFile
                    then Left (FileExists path)
                    else
                        if not parent
                            then Left (DirectoryMissing (directoryOf path))
                            else
                                if probed
                                    then Right ()
                                    else Left (DirectoryNotWritable (directoryOf path))

{- | Whether a file can be created in a directory: one is created there and
removed, because the permission bits do not say what a user, a mount or a
quota allows.
-}
probeWritable :: FilePath -> IO Bool
probeWritable directory = do
    probe <- try @IOException $ do
        (temporary, handle) <- openBinaryTempFile directory ".ckeri-registry.probe"
        hClose handle
        removeFile temporary
    pure (either (const False) (const True) probe)

directoryOf :: FilePath -> FilePath
directoryOf path = case takeDirectory path of
    "" -> "."
    directory -> directory

-- | The text of the release identity file.
renderIdentity :: ReleaseIdentity -> ByteString
renderIdentity = encodeReleaseIdentity

{- | Write both files, each linked into place from a finished temporary file,
refusing to replace anything that is there.
-}
writeDeploymentFiles ::
    FilePath -> FilePath -> ReleaseIdentity -> ReferenceRecord -> IO (Either FilesError ())
writeDeploymentFiles identityPath recordPath identity record = do
    checked <- checkFilesWritable identityPath recordPath
    case checked of
        Left refusal -> pure (Left refusal)
        Right () -> do
            first <- writeFileNew identityPath (renderIdentity identity <> "\n")
            case first of
                Left failure -> pure (Left failure)
                Right () -> do
                    second <- writeFileNew recordPath (encodeReferenceRecord record <> "\n")
                    case second of
                        Left failure -> do
                            _ <- try @IOException (removeFile identityPath)
                            pure (Left failure)
                        Right () -> pure (Right ())

{- | Write the files that are asked for, each linked into place from a finished temporary file, refusing to replace anything that is there. A file that is not asked for is not
written; when both are, one that cannot be written leaves the other unwritten.
-}
writeRequestedFiles ::
    Maybe FilePath -> Maybe FilePath -> ReleaseIdentity -> ReferenceRecord -> IO (Either FilesError ())
writeRequestedFiles identityPath recordPath identity record = case (identityPath, recordPath) of
    (Just identityFile, Just recordFile) -> writeDeploymentFiles identityFile recordFile identity record
    (Just identityFile, Nothing) -> writeFileNew identityFile (renderIdentity identity <> "\n")
    (Nothing, Just recordFile) -> writeFileNew recordFile (encodeReferenceRecord record <> "\n")
    (Nothing, Nothing) -> pure (Right ())

{- | Write a file that is not there: the contents are finished in a temporary
file and linked to the destination, which fails if anything is already there, so
a file that appeared in the meantime is never replaced.
-}
writeFileNew :: FilePath -> ByteString -> IO (Either FilesError ())
writeFileNew path contents = do
    created <- try @IOException $ openBinaryTempFile (directoryOf path) ".ckeri-registry.tmp"
    case created of
        Left failure -> pure (Left (FileIo path (show failure)))
        Right (temporary, handle) -> do
            result <- try @IOException $ do
                BS.hPut handle contents
                hClose handle
                createLink temporary path
            _ <- try @IOException (removeFile temporary)
            pure $ case result of
                Right () -> Right ()
                Left failure
                    | isAlreadyExistsError failure -> Left (FileExists path)
                    | otherwise -> Left (FileIo path (show failure))

{- | Read both files and refuse the pair unless each decodes and they agree on
the registry.
-}
readDeploymentFiles ::
    FilePath -> FilePath -> IO (Either FilesError (ReleaseIdentity, ReferenceRecord))
readDeploymentFiles identityPath recordPath = do
    identityBytes <- readOneFile identityPath
    recordBytes <- readOneFile recordPath
    pure $ do
        identityText <- identityBytes
        recordText <- recordBytes
        identity <-
            either (Left . IdentityFileInvalid identityPath) Right (decodeReleaseIdentity identityText)
        record <-
            either (Left . RecordFileInvalid recordPath) Right (decodeReferenceRecord recordText)
        let mismatches = recordMismatches identity record
        forM_ [() | not (null mismatches)] $ \() -> Left (FilesDisagree mismatches)
        pure (identity, record)

readOneFile :: FilePath -> IO (Either FilesError ByteString)
readOneFile path = do
    result <- try @IOException (BS.readFile path)
    pure (either (Left . FileIo path . show) Right result)

-- ---------------------------------------------------------------------
-- The record of a published attestation policy
-- ---------------------------------------------------------------------

{- | Where the freshness attestation policy was published as a reference script (#731). It is a file of its own: the policy is applied to the two release constants
and not to a registry, so a registry deployed by an earlier release needs no change, and the commands that mint and burn read this record and nothing of a
deployment. It holds only facts a reader can rebuild from the chain: the network, the policy's hash, the output that carries its script and the script's size.
-}
data AttestationPolicyRecord = AttestationPolicyRecord
    { attestationNetwork :: !Integer
    -- ^ the network discriminator the policy was published on: 0 or 1
    , attestationPolicy :: !ByteString
    -- ^ the 28 bytes of the policy's hash, which is its policy id
    , attestationReference :: !OutputReference
    -- ^ the output that carries the policy's script
    , attestationProgramBytes :: !Integer
    -- ^ the bytes of the applied program the output carries
    }
    deriving stock (Eq, Show)

attestationRecordVersion :: Integer
attestationRecordVersion = 1

-- | The document of a record.
encodeAttestationPolicyRecord :: AttestationPolicyRecord -> ByteString
encodeAttestationPolicyRecord record =
    BL.toStrict . Aeson.encode . object $
        [ "schema_version" .= attestationRecordVersion
        , "network" .= attestationNetwork record
        , "policy" .= hex (attestationPolicy record)
        , "reference" .= object ["transaction" .= hex transaction, "index" .= index]
        , "program_bytes" .= attestationProgramBytes record
        ]
  where
    OutputReference transaction index = attestationReference record

-- | The record a document names, or why it names none.
decodeAttestationPolicyRecord :: ByteString -> Either ReferenceRecordError AttestationPolicyRecord
decodeAttestationPolicyRecord bytes = do
    document <- either (Left . RecordNotJson) Right (Aeson.eitherDecodeStrict bytes)
    root <- objectOf "" document
    version <- integerAt [] root "schema_version"
    unless (version == attestationRecordVersion) $
        Left (RecordUnknownSchemaVersion version)
    network <- integerAt [] root "network"
    unless (network `elem` [0, 1]) $
        Left (RecordNetworkOutOfRange network)
    policy <- hashAt [] root "policy" 28
    reference <- objectAt [] root "reference"
    transaction <- hashAt ["reference"] reference "transaction" 32
    index <- integerAt ["reference"] reference "index"
    when (index < 0) $
        Left (RecordNegativeIndex "reference.index")
    programBytes <- integerAt [] root "program_bytes"
    when (programBytes <= 0) $
        Left (RecordWrongType "program_bytes")
    pure (AttestationPolicyRecord network policy (OutputReference transaction index) programBytes)

-- | Read a record from a file: the file's own failure, or the problem with its document.
readAttestationPolicyRecord :: FilePath -> IO (Either FilesError AttestationPolicyRecord)
readAttestationPolicyRecord path = do
    bytes <- readOneFile path
    pure (bytes >>= either (Left . RecordFileInvalid path) Right . decodeAttestationPolicyRecord)

-- | Write a record to a file that is not there; nothing is replaced.
writeAttestationPolicyRecord :: FilePath -> AttestationPolicyRecord -> IO (Either FilesError ())
writeAttestationPolicyRecord path record =
    checkFileWritable path >>= \case
        Left refusal -> pure (Left refusal)
        Right () -> writeFileNew path (encodeAttestationPolicyRecord record <> "\n")
