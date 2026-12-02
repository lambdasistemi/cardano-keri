{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceSelectionSpec
Description : the registry advance command over the blueprint it is given and the reference record it is given

The supported path of the advance command is the attested one: the blueprint of the attested generation, given with
@--blueprint@ (the packaged @ckeri@ exports it as @CKERI_ATTESTED_BLUEPRINT@), and the reference record of a registry
deployed from it. The command is run whole through its entry point over each pairing of a blueprint and a record, and
what it does is observed: it goes on to the chain only for the matching pair, and for every other pairing (the
packaged default blueprint, which is of the deployed generation, beside an attested record; an attested blueprint
beside a record of the deployed generation; an attested blueprint beside a record that names other policies, or one
policy only) it refuses by name before any reference output is read.
-}
module Cardano.KERI.Deployment.RegistryAdvanceSelectionSpec (spec) where

import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (keyAddressText, keyEnvelope, runCaptured)
import Cardano.KERI.Deployment.RegistryChain (RegistryRuntime (..))
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryFiles (ReferenceRecord (..), ScriptReference (..), writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryProvider (Openers (..), ProviderChoice (..))
import Cardano.Ledger.TxIn (TxIn)
import Control.Exception (Exception, IOException, bracket, catch, throwIO, try)
import Control.Monad (forM_, when)
import Data.Aeson (encode)
import Data.Bits ((.&.))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Either (fromLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, nub, sort)
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Foreign.C.Types (CSize)
import Foreign.Ptr (Ptr, castPtr, plusPtr)
import System.Directory (createDirectory, createFileLink, getSymbolicLinkTarget, listDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Error (isAlreadyExistsError)
import System.Posix.Directory qualified as Posix
import System.Posix.IO (OpenFileFlags (..), OpenMode (..), closeFd, defaultFileFlags, fdWriteBuf, openFd)
import System.Posix.Types (Fd)

import System.IO.Temp (withSystemTempDirectory)

import System.Posix.Files (fileMode, getSymbolicLinkStatus, setFdMode)
import Test.Hspec

-- | The registry the command is run over, and the blueprint it is given.
data Pairing = Pairing
    { pairingRegistry :: Registry
    , pairingBlueprint :: Blueprint'
    , pairingRecord :: ReferenceRecord -> ReferenceRecord
    }

data Registry = Attested | Deployed'

data Blueprint' = AttestedBlueprint | DeployedBlueprint

-- | What the command exited with, what it printed as an error, and the reference outputs it asked the chain for.
run :: Pairing -> IO (ExitCode, String, [TxIn])
run pairing = withSystemTempDirectory "advance-selection" $ \scratch -> do
    attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    world <- case pairingRegistry pairing of
        Attested -> newAttestedWorld 1_000
        Deployed' -> newWorld 1_000
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
        exportFile = scratch </> "rotation.cesr"
        blueprint = case pairingBlueprint pairing of
            AttestedBlueprint -> attestedPath
            DeployedBlueprint -> deployedPath
    createDirectory work
    BS.writeFile exportFile "the export is read only after the deployment is loaded"
    written <- writeDeploymentFiles identityFile recordFile (deployedIdentity (worldDeployed world)) (pairingRecord pairing (deployedRecord (worldDeployed world)))
    either (fail . show) pure written
    asked <- newIORef []
    let base = runtimeOf noFaults world
        runtime = base{rtOutputs = \refs -> modifyIORef' asked (<> Set.toList refs) >> rtOutputs base refs}
        openers =
            Openers
                { openersNode = \_ use -> use (runtime, walletAddress)
                , openersKoios = \_ _ -> fail "the Koios opener was reached"
                , openersKoiosFold = \_ _ -> fail "the Koios fold opener was reached"
                }
        settings =
            RegistryAdvanceSettings
                { raNetworkMagic = 42
                , raBlueprint = blueprint
                , raProvider = ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing
                , raFundingAddress = "addr_test1unused"
                , raSigningKeyFile = Just "no-key.skey"
                , raVault = Nothing
                , raPassphraseFd = Nothing
                , raBundle = Nothing
                , raTimeoutSeconds = 5
                , raReleaseIdentity = identityFile
                , raReferenceRecord = recordFile
                , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                , raRotationExport = exportFile
                }
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryAdvanceOver (hPutStrLn stderr) openers settings))
    (,,) code err <$> readIORef asked

-- | A policy reference of the record with another script hash.
other :: ScriptReference -> ScriptReference
other reference = reference{scriptHash = BS.map (+ 1) (scriptHash reference)}

spec :: Spec
spec = describe "the registry advance command over a blueprint and a reference record" $ do
    it "goes on to the chain over the attested blueprint and the record of a registry deployed from it: the reference outputs are read, and the checkpoint that is not there is the refusal" $ do
        (code, err, asked) <- run (Pairing Attested AttestedBlueprint id)
        code `shouldBe` ExitFailure 1
        err `shouldSatisfy` ("no-live-checkpoint" `isInfixOf`)
        length asked `shouldSatisfy` (>= 7)
    describe "refuses by name, before any reference output is read" $ do
        let refusedWith reason pairing = do
                (code, err, asked) <- run pairing
                (code, reason `isInfixOf` err, asked) `shouldBe` (ExitFailure 1, True, [])
        it "the packaged default blueprint, of the deployed generation, beside the record of an attested registry: it names the checkpoint validator and --blueprint" $ do
            (code, err, asked) <- run (Pairing Attested DeployedBlueprint id)
            code `shouldBe` ExitFailure 1
            forM_ ["checkpoint-validator", "--blueprint"] $ \named -> (named, named `isInfixOf` err) `shouldBe` (named, True)
            asked `shouldBe` []
        it "the attested blueprint beside the identity and the record of a registry of the deployed generation: the identity names other scripts" $
            refusedWith "the blueprint derives other scripts than the identity names" (Pairing Deployed' AttestedBlueprint id)
        it "the attested blueprint beside a record whose fact policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordFactPolicy = other <$> recordFactPolicy r}))
        it "the attested blueprint beside a record whose change policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordChangePolicy = other <$> recordChangePolicy r}))
    describe "the reference files of the attested registry the packaged check runs the installed command over" $ do
        it "are written from the registry this test deploys, into the new directory KERI_ATTESTED_REGISTRY_DUMP names when it is set, with a signing key and its own address" $ do
            target <- lookupEnv "KERI_ATTESTED_REGISTRY_DUMP"
            world <- newAttestedWorld 1_000
            withSystemTempDirectory "attested-registry" $ \scratch -> do
                files <- attestedRegistryFiles world scratch
                written <- writeFreshDirectory (const (pure ())) (fromMaybe (scratch </> "fresh") target) files
                either fail pure written
                let record = fromMaybe BS.empty (lookup recordName files)
                (BS.null (fromMaybe BS.empty (lookup identityName files)), BS.null record) `shouldBe` (False, False)
                -- the record names the two attestation policies, as a registry of the attested generation does
                forM_ ["fact_policy", "change_policy"] $ \field -> (field, B8.pack field `BS.isInfixOf` record) `shouldBe` (field, True)
        describe "are written into a directory this call creates, with files it never replaces, and nothing is removed" $ do
            let filesOf = [(name, "content of " <> B8.pack name) | name <- outputNames]
                none _ = pure ()
                modeOf path = (.&. 0o777) . fileMode <$> getSymbolicLinkStatus path
                entriesOf directory = sort <$> listDirectory directory
                refused directory = either (\message -> directory `isInfixOf` message && "nothing was written" `isInfixOf` message) (const False)
                injected target step = when (step == target) (ioError (userError "injected failure"))
            it "creates a private directory with the four files, private, holding exactly their content, and nothing else beside it" $
                withSystemTempDirectory "fresh" $ \root -> do
                    let directory = root </> "attested"
                    written <- writeFreshDirectory none directory filesOf
                    written `shouldBe` Right ()
                    modeOf directory `shouldReturn` 0o700
                    entriesOf directory `shouldReturn` sort outputNames
                    forM_ filesOf $ \(name, content) -> do
                        BS.readFile (directory </> name) `shouldReturn` content
                        modeOf (directory </> name) `shouldReturn` 0o600
                    entriesOf root `shouldReturn` ["attested"]
            it "refuses a directory that exists, empty or not, naming it and saying nothing was written, and leaves it as it was" $
                withSystemTempDirectory "fresh" $ \root -> do
                    let empty = root </> "empty"
                        full = root </> "full"
                    createDirectory empty
                    createDirectory full
                    BS.writeFile (full </> "kept.txt") "sentinel"
                    forM_ [empty, full] $ \directory -> do
                        written <- writeFreshDirectory none directory filesOf
                        written `shouldSatisfy` refused directory
                    listDirectory empty `shouldReturn` []
                    entriesOf full `shouldReturn` ["kept.txt"]
                    BS.readFile (full </> "kept.txt") `shouldReturn` "sentinel"
                    entriesOf root `shouldReturn` ["empty", "full"]
            it "refuses a file, and a link to a directory, and a link to nothing, and leaves each as it was" $
                withSystemTempDirectory "fresh" $ \root -> do
                    let file = root </> "a-file"
                        toDirectory = root </> "to-directory"
                        toNothing = root </> "to-nothing"
                        target = root </> "target"
                    BS.writeFile file "sentinel"
                    createDirectory target
                    createFileLink "target" toDirectory
                    createFileLink "nowhere" toNothing
                    forM_ [file, toDirectory, toNothing] $ \path -> do
                        written <- writeFreshDirectory none path filesOf
                        written `shouldSatisfy` refused path
                    BS.readFile file `shouldReturn` "sentinel"
                    getSymbolicLinkTarget toDirectory `shouldReturn` "target"
                    getSymbolicLinkTarget toNothing `shouldReturn` "nowhere"
                    listDirectory target `shouldReturn` []
                    entriesOf root `shouldReturn` ["a-file", "target", "to-directory", "to-nothing"]
            it "refuses a destination whose parent is not there, naming it, and creates nothing" $
                withSystemTempDirectory "fresh" $ \root -> do
                    let destination = root </> "absent" </> "attested"
                    written <- writeFreshDirectory none destination filesOf
                    written `shouldSatisfy` either (\message -> destination `isInfixOf` message && "nothing was written" `isInfixOf` message) (const False)
                    listDirectory root `shouldReturn` []
            forM_ outputNames $ \name ->
                it ("never replaces " <> name <> " when another writer has put one there: the write fails, names its path, and the file is as it was") $
                    withSystemTempDirectory "fresh" $ \root -> do
                        let directory = root </> "attested"
                            appears step = when (step == "open " <> name) (BS.writeFile (directory </> name) "foreign")
                        written <- writeFreshDirectory appears directory filesOf
                        written `shouldSatisfy` either (\message -> (directory </> name) `isInfixOf` message && "failed at" `isInfixOf` message) (const False)
                        BS.readFile (directory </> name) `shouldReturn` "foreign"
            it "removes nothing when a write fails, and reports the path it was writing and who owns it" $
                withSystemTempDirectory "fresh" $ \root -> do
                    let directory = root </> "attested"
                    written <- writeFreshDirectory (injected ("write " <> keyName)) directory filesOf
                    written `shouldSatisfy` either (\message -> (directory </> keyName) `isInfixOf` message && "injected failure" `isInfixOf` message && "removes nothing" `isInfixOf` message) (const False)
                    -- the producer keeps no cleanup: what it had written is still there, for the caller that owns the directory to remove
                    entriesOf directory `shouldReturn` sort [identityName, recordName, keyName]
            it "holds each descriptor only for the operation that needs it: after a failure injected at each point of a successful run, none is open" $
                withSystemTempDirectory "fresh" $ \root -> do
                    seen <- newIORef []
                    opened0 <- openDescriptors
                    control <- writeFreshDirectory (\step -> modifyIORef' seen (step :)) (root </> "control") filesOf
                    control `shouldBe` Right ()
                    openDescriptors `shouldReturn` opened0
                    points <- nub . reverse <$> readIORef seen
                    forM_ outputNames $ \name -> forM_ ["open " <> name, "write " <> name, "after write " <> name] $ \point -> (point, point `elem` points) `shouldBe` (point, True)
                    forM_ points $ \point ->
                        withSystemTempDirectory "fresh" $ \inner -> do
                            held <- openDescriptors
                            written <- writeFreshDirectory (injected point) (inner </> "attested") filesOf
                            (point, "failed at" `isInfixOf` fromLeft "" written && "injected failure" `isInfixOf` fromLeft "" written) `shouldBe` (point, True)
                            (,) point <$> openDescriptors `shouldReturn` (point, held)

identityName, recordName, keyName, addressName :: FilePath
identityName = "release-identity.json"
recordName = "reference-outputs.json"
keyName = "payment.skey"
addressName = "funding-address.txt"

-- | The four files of the attested registry the packaged check is given.
outputNames :: [FilePath]
outputNames = [identityName, recordName, keyName, addressName]

{- | The content of each: the identity and the record the world's deployment writes (through the writer that refuses
to overwrite, into a directory of its own), the signing key, and the address that is that key's own.
-}
attestedRegistryFiles :: World -> FilePath -> IO [(FilePath, BS.ByteString)]
attestedRegistryFiles world scratch = do
    let own = scratch </> "written"
    createDirectory own
    written <- writeDeploymentFiles (own </> identityName) (own </> recordName) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
    either (fail . show) pure written
    identity <- BS.readFile (own </> identityName)
    record <- BS.readFile (own </> recordName)
    pure
        [ (identityName, identity)
        , (recordName, record)
        , (keyName, BL.toStrict (encode keyEnvelope))
        , (addressName, TE.encodeUtf8 keyAddressText)
        ]

-- | Whether a path is taken: a file, a directory, or a link, including a link to nothing.
taken :: FilePath -> IO Bool
taken path = do
    status <- try @IOException (getSymbolicLinkStatus path)
    pure (either (const False) (const True) status)

{- | Write the files into a directory that this call creates, and into nothing else. A taken destination (a directory,
an empty one, a file, a link, a link to nothing) is refused, naming it, before anything is written. Otherwise the
directory is created (private to its owner, 0700; its parent must be there) and each file is created in it without
replacing anything (exclusively, without following a link; private, 0600), written, and its descriptor closed, each
descriptor being held only for the operation that needs it.

The producer keeps no cleanup. It removes nothing, ever: on a failure it reports the failed step and the path it was
writing, and that what it had written is left for the caller, which owns the destination and removes it (the packaged
check makes it inside its own private workspace and removes that workspace on success, failure and interruption).
The hook is called with the name of each point just before it is made: @create-directory@, then for each file
@open <name>@, @write <name>@ and @after write <name>@.
-}
writeFreshDirectory :: (String -> IO ()) -> FilePath -> [(FilePath, BS.ByteString)] -> IO (Either String ())
writeFreshDirectory step destination files = do
    isTaken <- taken destination
    if isTaken
        then pure (Left ("refused: " <> destination <> " already exists; nothing was written"))
        else do
            made <- try @IOException (step "create-directory" >> Posix.createDirectory destination 0o700)
            case made of
                Left failure
                    | isAlreadyExistsError failure -> pure (Left ("refused: " <> destination <> " already exists; nothing was written"))
                    | otherwise -> pure (Left ("failed at create-directory (" <> destination <> "): " <> show failure <> "; nothing was written"))
                Right () -> go files
  where
    go [] = pure (Right ())
    go ((name, content) : rest) = do
        let path = destination </> name
        written <- try @PhaseFailure (writeOne path name content)
        case written of
            Left (PhaseFailure point failure) ->
                pure (Left ("failed at " <> point <> " (" <> path <> "): " <> show failure <> "; the producer removes nothing: " <> destination <> " was created by this call and is the caller's to remove"))
            Right () -> go rest
    -- one file: created without replacing anything, written, and its descriptor closed, a failure naming the point it came at
    writeOne path name content = do
        let point label = label <> " " <> name
            labelled label action = action `catch` \(failure :: IOException) -> throwIO (PhaseFailure (point label) failure)
            flags = defaultFileFlags{creat = Just 0o600, exclusive = True, nofollow = True}
        bracket
            (labelled "open" (step (point "open") >> openFd path WriteOnly flags))
            (labelled "close" . closeFd)
            (\fd -> labelled "write" (step (point "write") >> setFdMode fd 0o600 >> writeAll fd content))
        labelled "after write" (step (point "after write"))

-- | A point of the producer failed: the point and why.
data PhaseFailure = PhaseFailure String IOException
    deriving stock (Show)

instance Exception PhaseFailure

-- | Write all of a string through a descriptor.
writeAll :: Fd -> BS.ByteString -> IO ()
writeAll fd bytes = BS.useAsCStringLen bytes $ \(start, size) -> go (castPtr start) (fromIntegral size)
  where
    go :: Ptr Word8 -> CSize -> IO ()
    go pointer remaining = when (remaining > 0) $ do
        written <- fdWriteBuf fd pointer remaining
        go (pointer `plusPtr` fromIntegral written) (remaining - fromIntegral written)

-- | The descriptors this process holds open (what the system lists of it), to compare before and after a run.
openDescriptors :: IO [FilePath]
openDescriptors = sort <$> listDirectory "/proc/self/fd"
