{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryVaultSpec
Description : The registry commands sign with a wallet vault, as the @singular@ command line does

A vault is made in these examples by the code of the @singular@ command line, from a fixed
key and a fixed passphrase, and the passphrase is given on a descriptor. The commands are run
whole over scripted openers: what they refuse, before which file is read and before which
transaction exists; and which key reaches the signer, and in what shape.

The words of a refusal that belongs to the vault or to the passphrase are those the
@singular@ modules render, obtained here by calling them; the words of a refusal that belongs
to the choice of a key source are spelled here.
-}
module Cardano.KERI.Deployment.RegistryVaultSpec (
    spec,
    terminalSpec,
    Outcome (..),
    inTwoDirectories,
    lockedPath,
    runIn,
    descriptorHolding,
    lineOn,
    withVariable,
    developmentMagic,
    zeroLine,
    commandBoundary,
    runCaptured,
    withBooking,
    sealed,
    vaultFileIn,
    keyA,
    envelopeOf,
    rightPassphrase,
    Wiring (..),
    Ran (..),
    runBuilt,
) where

import Cardano.Crypto.DSIGN (Ed25519DSIGN, SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Class (rawDeserialiseSignKeyDSIGN, rawSerialiseSignKeyDSIGN)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Write (resultKeysOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (Reached (..), Scripted, receiptField, scriptedDeployWriter, scriptedWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, trapToken, worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Wallet.Tools.Vault.File (VaultRefusal (..), createVaultFile, renderVaultRefusal)
import Cardano.Wallet.Tools.Vault.Passphrase (mkPassphrase, renderPassphraseRefusal)
import Cardano.Wallet.Tools.Vault.Payload (parseSigningKeyEnvelope)
import Cardano.Wallet.Tools.Vault.Scrypt (sealVault, vaultWorkFactorCap)
import Cardano.Wallet.Tools.Wallet.Passphrase (passphraseVariable, publicNetworks)
import Control.Concurrent (threadDelay)
import Control.Exception (IOException, bracket, finally, try)
import Control.Monad (forM_, unless, when)
import Crypto.Random (getRandomBytes)
import Data.Aeson (Value, encode, object, (.=))
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Either (isLeft, isRight)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, sortOn)
import Data.Maybe (fromJust, fromMaybe, isNothing)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (DevelopmentPassphrase (..), OpenedVault (..), Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Session (loadKeyFileWallet)
import Singular.CLI.Session qualified as Session
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Signing (signTx, signedTx)
import System.Directory (createDirectory, listDirectory, removeFile, withCurrentDirectory)
import System.Environment (getEnv, getEnvironment, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, takeFileName, (</>))
import System.INotify (Event (..), EventVariety (..), addWatch, initINotify, killINotify)
import System.IO (BufferMode (NoBuffering), hClose, hPutStrLn, hSetBinaryMode, hSetBuffering, stderr)
import System.IO.Error (isPermissionError)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (createNamedPipe, setFileMode)
import System.Posix.IO (OpenFileFlags (..), OpenMode (ReadWrite, WriteOnly), closeFd, createPipe, defaultFileFlags, dupTo, fdToHandle, openFd, stdError, stdInput, stdOutput)
import System.Posix.Process (ProcessStatus (..), createSession, executeFile, forkProcess, getProcessStatus)
import System.Posix.Signals (sigKILL, signalProcess)
import System.Posix.Terminal (getSlaveTerminalName, openPseudoTerminal)
import System.Posix.Types (Fd (..))
import System.Timeout (timeout)
import Test.Hspec

-- ---------------------------------------------------------------------
-- The fixed keys, passphrases and vaults
-- ---------------------------------------------------------------------

keyOf' :: Word -> SignKeyDSIGN Ed25519DSIGN
keyOf' seed = fromJust (rawDeserialiseSignKeyDSIGN (BS.replicate 32 (fromIntegral seed)))

-- | The key of the vault under test, and another key that stands for a wrong one.
keyA, keyB :: SignKeyDSIGN Ed25519DSIGN
keyA = keyOf' 0x41
keyB = keyOf' 0x42

{- | The passphrases carry a marker no output of any command may contain: the right one, and a
wrong one.
-}
rightPassphrase, wrongPassphrase :: ByteString
rightPassphrase = "marker-right-passphrase-7f3a91"
wrongPassphrase = "marker-wrong-passphrase-c20e55"

-- | A key in the shape of a key file, made here and not by the vault code.
envelopeOf :: SignKeyDSIGN Ed25519DSIGN -> Value
envelopeOf key =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("5820" <> B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN key)))
        ]

-- | The bytes of a vault of a key and a passphrase, made by the wallet library.
sealed :: ByteString -> SignKeyDSIGN Ed25519DSIGN -> IO ByteString
sealed passphrase key = case (mkPassphrase passphrase, parseSigningKeyEnvelope (BL.toStrict (encode (envelopeOf key)))) of
    (Left refusal, _) -> fail (T.unpack (renderPassphraseRefusal refusal))
    (_, Left refusal) -> fail (show refusal)
    (Right pass, Right signingKey) -> sealVault vaultWorkFactorCap pass signingKey >>= either (fail . T.unpack . renderVaultRefusal) pure

-- | A file of the vault's bytes, created as the wallet library creates one.
vaultFileIn :: FilePath -> ByteString -> IO FilePath
vaultFileIn directory bytes = do
    let path = directory </> "wallet.vault"
    createVaultFile path bytes >>= either (fail . T.unpack . renderVaultRefusal) pure
    pure path

{- | A descriptor of this process that holds one line, as @--passphrase-fd@ is given one. The number belongs to whoever reads it, and that read
closes it: nothing here closes it by number afterwards, when it may name something else. One that is not read stays open until the tests end.
-}
descriptorHolding :: ByteString -> IO Int
descriptorHolding line = do
    (readEnd, writeEnd) <- createPipe
    handle <- fdToHandle writeEnd
    BS.hPut handle (line <> "\n")
    hClose handle
    pure (fromIntegral readEnd)

-- | What is still on a descriptor, by reading its line: it is closed by the read.
lineOn :: Int -> IO ByteString
lineOn descriptor = do
    handle <- fdToHandle (Fd (fromIntegral descriptor))
    line <- B8.hGetLine handle
    hClose handle
    pure line

{- | An empty working directory for a command, and the directory beside it that holds what the command
is given: for each path a command takes, a named pipe that this process holds open and keeps empty,
so that whoever reads one waits for ever. A refusal before any read ends; a read does not.
-}
inTwoDirectories :: (FilePath -> FilePath -> IO a) -> IO a
inTwoDirectories action =
    withSystemTempDirectory "registry-vault" $ \root -> do
        let directory = root </> "cwd"
        createDirectory directory
        createDirectory (filesOf directory)
        let pipes = [lockedPath directory name | name <- ["blueprint", "identity", "record", "export", "snapshot", "key", "vault"]]
        bracket (mapM held pipes) (mapM_ closeFd) $ \_ -> action directory (filesOf directory)
  where
    held path = createNamedPipe path 0o600 >> openFd path ReadWrite defaultFileFlags

-- | The directory beside a command's working directory that holds the files it is given.
filesOf :: FilePath -> FilePath
filesOf directory = takeDirectory directory </> "files"

-- | A path a command is given, of a file whose reader waits for ever.
lockedPath :: FilePath -> String -> FilePath
lockedPath directory name = filesOf directory </> "unreadable-" <> name

-- | Run an action with an environment variable set or unset, and restore it.
withVariable :: String -> Maybe String -> IO a -> IO a
withVariable name value action =
    bracket
        (lookupEnv name <* set value)
        set
        (const action)
  where
    set = maybe (unsetEnv name) (setEnv name)

-- ---------------------------------------------------------------------
-- The four commands, run whole over an opener that is never used
-- ---------------------------------------------------------------------

-- | What is given to a command about its key.
data Given = Given
    { givenMagic :: Int
    , givenFile :: Maybe FilePath
    , givenVault :: Maybe FilePath
    , givenDescriptor :: Maybe Int
    , givenDevelopment :: Maybe ByteString
    -- ^ the development passphrase the shared settings resolved, as a vault is handed it
    }

data Outcome = Outcome
    { outcomeCode :: ExitCode
    , outcomeOut :: String
    , outcomeErr :: String
    , outcomeReached :: [Reached]
    , outcomeDirectory :: [FilePath]
    -- ^ the working directory after the command: the command is run in an empty one
    }

data Runner = Runner
    { runnerName :: String
    , runnerRun :: FilePath -> Given -> IO Outcome
    }

-- | An opener that notes the access and never runs the command's use of it.
noting :: IO (Scripted, IO [Reached])
noting = do
    reached <- newIORef []
    pure (\access _ -> modifyIORef' reached (access :), reverse <$> readIORef reached)

runIn :: FilePath -> (Scripted -> IO ()) -> IO Outcome
runIn directory command = do
    (opener, reachedBy) <- noting
    ran <- timeout 10_000_000 (withCurrentDirectory directory (runCaptured (command opener)))
    (code, out, err) <- maybe (fail "the command did not end: it read a file that waits for ever") pure ran
    reached <- reachedBy
    leftBehind <- listDirectory directory
    pure (Outcome code out err reached leftBehind)

-- | Four commands, none with a file it could read: every path they are given names a named pipe nobody writes to, so a command that reads one before it refuses never ends.
runners :: [Runner]
runners =
    [ Runner "registry deploy" deploy
    , Runner "registry register" register
    , Runner "registry fold" fold
    , Runner "registry return" returned
    ]
  where
    unreadable = lockedPath
    deploy directory given =
        runIn directory $ \opener ->
            runRegistryDeployWith
                (scriptedDeployWriter opener)
                RegistryDeploySettings
                    { rdProvider = testProvider (givenMagic given)
                    , rdBlueprint = unreadable directory "blueprint"
                    , rdSigner = signerOf given
                    , rdConfirmTimeout = Nothing
                    , rdTrace = noTraceRequest
                    , rdReferenceLovelace = Nothing
                    , rdReleaseIdentityOut = Just (unreadable directory "identity")
                    , rdReferenceRecordOut = Just (unreadable directory "record")
                    , rdRegistrationCost = 1_000_000
                    , rdMinimumTip = 500_000
                    , rdProcessTime = 90_000
                    , rdBookingWidth = 5_000
                    , rdMaxEquivocators = 1
                    , rdSettingsFile = unreadable directory "settings"
                    }
    register directory given =
        runIn directory $ \opener ->
            runRegistryRegisterWith
                (trapResolver "the command was refused before the registry was resolved")
                (scriptedWriter opener)
                RegistryRegisterSettings
                    { rgProvider = testProvider (givenMagic given)
                    , rgBlueprint = unreadable directory "blueprint"
                    , rgSigner = signerOf given
                    , rgConfirmTimeout = Nothing
                    , rgTrace = noTraceRequest
                    , rgRegistry = trapToken
                    , rgKliExport = unreadable directory "export"
                    , rgDeposit = Nothing
                    , rgYes = False
                    }
    fold directory given =
        runIn directory $ \opener ->
            runRegistryFoldWith
                (trapResolver "the command was refused before the registry was resolved")
                (scriptedWriter opener)
                RegistryFoldSettings
                    { rfProvider = testProvider (givenMagic given)
                    , rfBlueprint = unreadable directory "blueprint"
                    , rfSigner = signerOf given
                    , rfConfirmTimeout = Nothing
                    , rfTrace = noTraceRequest
                    , rfRegistry = trapToken
                    , rfPending = ["00000000000000000000000000000000000000000000000000000000000000aa#0"]
                    }
    returned directory given =
        runIn directory $ \opener ->
            runRegistryReturnWith
                (trapResolver "the command was refused before the registry was resolved")
                (scriptedWriter opener)
                RegistryReturnSettings
                    { rnProvider = testProvider (givenMagic given)
                    , rnBlueprint = unreadable directory "blueprint"
                    , rnSigner = signerOf given
                    , rnConfirmTimeout = Nothing
                    , rnTrace = noTraceRequest
                    , rnRegistry = trapToken
                    , rnRequest = ""
                    }

-- | A command run with the passphrase variable unset.
runClean :: Runner -> FilePath -> Given -> IO Outcome
runClean runner directory given =
    withVariable passphraseVariable Nothing (runnerRun runner directory given)

-- | A development network's magic, and the one of preprod.
developmentMagic :: Int
developmentMagic = 42

zeroLine, commandBoundary :: String
zeroLine = "nothing was submitted; nothing was spent"
commandBoundary = "refused by the command, before any transaction"

-- | Whether a text holds a passphrase of these examples, or the key of the vault.
printsASecret :: String -> Bool
printsASecret text =
    any ((`isInfixOf` text) . B8.unpack) [rightPassphrase, wrongPassphrase, convertToBase Base16 (rawSerialiseSignKeyDSIGN keyA)]

-- | No marker of any passphrase is in what a command printed.
neverShown :: Outcome -> Expectation
neverShown outcome = do
    forM_ [rightPassphrase, wrongPassphrase] $ \marker ->
        (B8.unpack marker, B8.unpack marker `isInfixOf` (outcomeOut outcome <> outcomeErr outcome)) `shouldBe` (B8.unpack marker, False)
    show (outcomeReached outcome) `shouldSatisfy` (not . ("marker-" `isInfixOf`))

{- | A refusal made by the command before any transaction: it names its cause, it says where it was made
nothing reached the opener, nothing was created in the
working directory, and no passphrase was printed.
-}
refusedWith :: Runner -> String -> Outcome -> Expectation
refusedWith runner cause outcome = do
    (runnerName runner, outcomeCode outcome) `shouldBe` (runnerName runner, exitCodeOf ClientRefusal)
    -- the refusal is the receipt on standard output: its reason names the cause and where it was made, and the zero spend is a field of its own
    let reason = receiptField "reason" (outcomeOut outcome)
    (runnerName runner, fmap (cause `isInfixOf`) reason) `shouldBe` (runnerName runner, Just True)
    (runnerName runner, fmap (commandBoundary `isInfixOf`) reason) `shouldBe` (runnerName runner, Just True)
    (runnerName runner, receiptField "spend" (outcomeOut outcome)) `shouldBe` (runnerName runner, Just zeroLine)
    (runnerName runner, outcomeErr outcome) `shouldSatisfy` (\(_, err) -> not (cause `isInfixOf` err))
    (runnerName runner, outcomeReached outcome) `shouldBe` (runnerName runner, [])
    (runnerName runner, outcomeDirectory outcome) `shouldBe` (runnerName runner, [])
    -- every file the command is given is one nobody may read: a read of any would be an error that names it
    forM_ ["unreadable-", "wallet.vault"] $ \mark ->
        (runnerName runner, mark, mark `isInfixOf` outcomeErr outcome) `shouldBe` (runnerName runner, mark, False)
    neverShown outcome

-- ---------------------------------------------------------------------
-- One booking, signed through the command
-- ---------------------------------------------------------------------

-- | A directory with the two files of the deployment, and the settings of a booking that name them.
withBooking :: World -> (FilePath -> RegistryRegisterSettings -> IO a) -> IO a
withBooking world action = withSystemTempDirectory "registry-vault" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    let work = scratch </> "work"
    createDirectory work
    action
        work
        RegistryRegisterSettings
            { rgProvider = testProvider developmentMagic
            , rgBlueprint = blueprint
            , rgSigner = SignerKeyFile testKeyFile
            , rgConfirmTimeout = Nothing
            , rgTrace = noTraceRequest
            , rgRegistry = worldToken world
            , rgKliExport = export
            , rgDeposit = Nothing
            , rgYes = False
            }

{- | What a signer made of the key the command was given produced for one transaction, next to
what the key file of the key we meant produced.
-}
data Probe = Probe
    { probeBothSigned :: Bool
    -- ^ neither signing was refused
    , probeSameWitness :: Bool
    -- ^ the two signed transactions are one
    , probeSigned :: Bool
    -- ^ the transaction the command's key signed is not the transaction it was given
    }

{- | An opener over a world whose signer is the one the command was given, a note of what it
produced for each transaction beside what the key file of the given key produces, and an action
run inside the command before it signs.
-}
signingOpener :: World -> Addr -> FilePath -> IO () -> IO (Scripted, IO [Probe], IO [Reached])
signingOpener world payer keyFile whileRunning = do
    reached <- newIORef []
    produced <- newIORef []
    pure
        ( \access use -> do
            modifyIORef' reached (access :)
            whileRunning
            let runtime = runtimeOf noFaults world
                transactions = rtTransactions runtime
            use
                ( runtime
                    { rtTransactions =
                        transactions
                            { trSign = \tx -> do
                                viaAccess <- signedBy (reachedSigner access) tx
                                viaFile <- signedBy (SignerKeyFile keyFile) tx
                                modifyIORef' produced (Probe (isRight viaAccess && isRight viaFile) (viaAccess == viaFile) (viaAccess /= Right tx) :)
                                -- the world prices a transaction as one a signer has yet to sign: what it receives is unsigned
                                pure (Right tx)
                            }
                    }
                , payer
                )
        , reverse <$> readIORef produced
        , reverse <$> readIORef reached
        )

{- | A booking signed through the command from a vault of the bytes, in a working directory and a
temporary directory nobody may write to while it runs: a write fails the run, whether or not the
file would have been removed before the end. The given action is run inside the command, at the
two directories, as a write of a key would be.
-}
signedReadOnly :: ByteString -> (FilePath -> IO ()) -> IO (Either IOException (ExitCode, String, String), [Probe])
signedReadOnly vaultBytes leak = do
    world <- newWorld 1_000
    withBooking world $ \work settings -> do
        let keyFile = work </> "payment.skey"
            temporary = work </> "tmp"
        BL.writeFile keyFile (encode (envelopeOf keyA))
        createDirectory temporary
        vault <- vaultFileIn work vaultBytes
        descriptor <- descriptorHolding rightPassphrase
        (opener, producedBy, _) <- signingOpener world walletAddress keyFile (leak work >> leak temporary)
        let command = runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = vaultSigner vault (Just descriptor)}
        outcome <-
            ( do
                setFileMode temporary 0o555
                setFileMode work 0o555
                try @IOException (withCurrentDirectory work (runCaptured (withVariable "TMPDIR" (Just temporary) command)))
            )
                `finally` (setFileMode work 0o755 >> setFileMode temporary 0o755)
        produced <- producedBy
        pure (outcome, produced)

{- | A booking signed through the command from a vault of the bytes, in a working directory and a temporary
directory that are writable and watched: every file created or moved into either while the command runs is
noted, as its directory and its name, whether or not it is gone by the end and whether or not a failure of
its write was swallowed. The given action is run inside the command, at the two directories, as a write of a
key would be; it is given the name of the barrier.

The barrier is a file of a random name, created after the run in a third watched directory the command is
never given. Events arrive in order, so once it is seen everything the run created has been seen. Only the
barrier's own event, matched by directory and name, is left out of what is given back.
-}
signedWatched :: ByteString -> (String -> FilePath -> IO ()) -> IO (Either IOException (ExitCode, String, String), [Probe], [(String, String)])
signedWatched vaultBytes leak = do
    world <- newWorld 1_000
    barrierName <- ("barrier-" <>) . B8.unpack . convertToBase Base16 <$> getRandomBytes @IO @ByteString 12
    withSystemTempDirectory "registry-vault-barrier" $ \barrierDirectory ->
        withBooking world $ \work settings -> do
            let keyFile = work </> "payment.skey"
                temporary = work </> "tmp"
            BL.writeFile keyFile (encode (envelopeOf keyA))
            createDirectory temporary
            vault <- vaultFileIn work vaultBytes
            descriptor <- descriptorHolding rightPassphrase
            (opener, producedBy, _) <- signingOpener world walletAddress keyFile (leak barrierName work >> leak barrierName temporary)
            let command = runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = vaultSigner vault (Just descriptor)}
            notify <- initINotify
            seen <- newIORef []
            let record directory = \case
                    Created{filePath = name} -> modifyIORef' seen ((directory, B8.unpack name) :)
                    MovedIn{filePath = name} -> modifyIORef' seen ((directory, B8.unpack name) :)
                    _ -> pure ()
                watched = [work, temporary, barrierDirectory]
            forM_ watched $ \directory -> addWatch notify [Create, MoveIn] (B8.pack directory) (record directory)
            outcome <- try @IOException (withCurrentDirectory work (runCaptured (withVariable "TMPDIR" (Just temporary) command)))
            produced <- producedBy
            writeFile (barrierDirectory </> barrierName) ""
            waitFor (elem (barrierDirectory, barrierName) <$> readIORef seen)
            killINotify notify
            events <- reverse <$> readIORef seen
            pure
                ( outcome
                , produced
                , [(takeFileName directory, name) | (directory, name) <- events, (directory, name) /= (barrierDirectory, barrierName)]
                )
  where
    waitFor condition = do
        done <- condition
        unless done $ threadDelay 20_000 >> waitFor condition

-- | A file made and removed at once: a key written to a file and gone before the command ends.
createAndRemove :: FilePath -> IO ()
createAndRemove path = writeFile path "leaked" >> removeFile path

-- | A write of a file named like a key, in a directory with the given name.
leakInto :: String -> FilePath -> IO ()
leakInto name directory = when (takeFileName directory == name) (writeFile (directory </> "plaintext-key") "leaked")

spec :: Spec
spec = describe "#553 the registry commands sign with a wallet vault" $ beforeAll ((,) <$> sealed rightPassphrase keyA <*> sealed rightPassphrase keyB) $ do
    describe "the witness" $ do
        let signedThroughPrinting printing vaultBytes = do
                world <- newWorld 1_000
                withBooking world $ \work settings -> do
                    let keyFile = work </> "payment.skey"
                    BL.writeFile keyFile (encode (envelopeOf keyA))
                    vault <- vaultFileIn work vaultBytes
                    descriptor <- descriptorHolding rightPassphrase
                    (opener, producedBy, _) <- signingOpener world walletAddress keyFile printing
                    (code, out, err) <-
                        withCurrentDirectory work $
                            runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = vaultSigner vault (Just descriptor)})
                    (code, err) `shouldBe` (ExitSuccess, err)
                    produced <- producedBy
                    not (null produced) `shouldBe` True
                    pure (produced, out, err)
            signedThrough vaultBytes = do
                (produced, out, err) <- signedThroughPrinting (pure ()) vaultBytes
                -- a successful run shows no passphrase and no key either, on either stream
                (out, printsASecret out) `shouldBe` (out, False)
                (err, printsASecret err) `shouldBe` (err, False)
                pure produced
        it "shows no passphrase on a successful run: the check sees one printed on either stream, so it means something" $ \(bytesA, _) -> do
            (_, out, _) <- signedThroughPrinting (putStrLn ("opened with " <> B8.unpack rightPassphrase)) bytesA
            printsASecret out `shouldBe` True
            (_, _, err) <- signedThroughPrinting (hPutStrLn stderr ("opened with " <> B8.unpack rightPassphrase)) bytesA
            printsASecret err `shouldBe` True
            (_, out', _) <- signedThroughPrinting (putStrLn (B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN keyA)))) bytesA
            printsASecret out' `shouldBe` True
        it "is the witness the key file of the same key gives, for a booking signed through the command" $ \(bytesA, _) -> do
            produced <- signedThrough bytesA
            -- both signings succeeded, to one transaction, which is signed
            forM_ produced $ \probe ->
                (probeBothSigned probe, probeSameWitness probe, probeSigned probe) `shouldBe` (True, True, True)
        it "is another witness, both signings succeeding, when the vault holds another key" $ \(_, bytesB) -> do
            produced <- signedThrough bytesB
            forM_ produced $ \probe ->
                (probeBothSigned probe, probeSameWitness probe, probeSigned probe) `shouldBe` (True, False, True)
    describe "the key reaches the signer as an envelope, never as a path" $ do
        it "gives the opener an opened envelope that shows as a marker" $ \(bytesA, _) -> do
            world <- newWorld 1_000
            withBooking world $ \work settings -> do
                let keyFile = work </> "payment.skey"
                BL.writeFile keyFile (encode (envelopeOf keyA))
                vault <- vaultFileIn work bytesA
                descriptor <- descriptorHolding rightPassphrase
                (opener, _, reachedBy) <- signingOpener world walletAddress keyFile (pure ())
                _ <-
                    withCurrentDirectory work $
                        runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = vaultSigner vault (Just descriptor)})
                reached <- reachedBy
                length reached `shouldBe` 1
                forM_ reached $ \access -> do
                    case reachedSigner access of
                        SignerVaultOpened _ -> pure ()
                        other -> expectationFailure ("the vault key took the shape of " <> show other)
                    show access `shouldSatisfy` ("SignerVaultOpened (OpenedVault " `isInfixOf`)
                    show access `shouldSatisfy` (not . (B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN keyA)) `isInfixOf`))
                    show access `shouldSatisfy` (not . (vault `isInfixOf`))
        it "creates no file while it signs, not even one it removes before it ends or whose write fails unheard: the working directory and the temporary directory are watched" $ \(bytesA, _) -> do
            (outcome, produced, created) <- signedWatched bytesA (\_ _ -> pure ())
            case outcome of
                Right (code, _, err) -> (code, err) `shouldBe` (ExitSuccess, err)
                Left failure -> expectationFailure ("the command failed: " <> show failure)
            not (null produced) `shouldBe` True
            created `shouldBe` []
        forM_ ["work", "tmp"] $ \name -> do
            it ("sees a file created in the " <> name <> " directory and removed before the end: the watch works") $ \(bytesA, _) -> do
                (_, _, created) <- signedWatched bytesA (\_ directory -> when (takeFileName directory == name) (createAndRemove (directory </> "plaintext-key")))
                created `shouldBe` [(name, "plaintext-key")]
            it ("sees a file created in the " <> name <> " directory under the name of a file named like the barrier, and removed before the end") $ \(bytesA, _) -> do
                (_, _, created) <- signedWatched bytesA (\barrier directory -> when (takeFileName directory == name) (createAndRemove (directory </> barrier)))
                map fst created `shouldBe` [name]
            it ("sees a file created in the " <> name <> " directory under the name 'sentinel', which a barrier of a fixed name would have hidden") $ \(bytesA, _) -> do
                (_, _, created) <- signedWatched bytesA (\_ directory -> when (takeFileName directory == name) (createAndRemove (directory </> "sentinel")))
                created `shouldBe` [(name, "sentinel")]
        it "writes nothing while it signs: the working directory and the temporary directory are read-only, as a further check" $ \(bytesA, _) -> do
            (outcome, produced) <- signedReadOnly bytesA (const (pure ()))
            case outcome of
                Right (code, _, err) -> (code, err) `shouldBe` (ExitSuccess, err)
                Left failure -> expectationFailure ("a write was attempted: " <> show failure)
            not (null produced) `shouldBe` True
            forM_ produced $ \probe -> (probeBothSigned probe, probeSameWitness probe) `shouldBe` (True, True)
        forM_ ["work", "tmp"] $ \name ->
            it ("catches a write of a file in the " <> name <> " directory that is removed before the end: the same run fails") $ \(bytesA, _) -> do
                (outcome, _) <- signedReadOnly bytesA (leakInto name)
                case outcome of
                    -- the write is refused by the read-only directory inside the write: the command ends as the receipt of a refusal that names it
                    Left failure -> isPermissionError failure `shouldBe` True
                    Right (code, out, _) -> do
                        code `shouldBe` exitCodeOf ClientRefusal
                        fmap ("ermission denied" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
        it "has files whose reader waits for ever: the check of a refusal before any read means something here" $ \_ ->
            inTwoDirectories $ \directory _ -> do
                outcome <- timeout 1_000_000 (BS.readFile (lockedPath directory "key"))
                fmap BS.length outcome `shouldBe` Nothing
        it "keeps a key file as a path" $ \_ -> do
            world <- newWorld 1_000
            withBooking world $ \work settings -> do
                let keyFile = work </> "payment.skey"
                BL.writeFile keyFile (encode (envelopeOf keyA))
                (opener, _, reachedBy) <- signingOpener world walletAddress keyFile (pure ())
                _ <- withCurrentDirectory work $ runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = SignerKeyFile keyFile})
                reached <- reachedBy
                map reachedSigner reached `shouldBe` [SignerKeyFile keyFile]
    describe "a wrong passphrase" $ do
        forM_ runners $ \runner ->
            it ("is refused by " <> runnerName runner <> " in Singular's words, with nothing built, signed or handed over") $ \(bytesA, _) ->
                inTwoDirectories $ \directory vaults -> do
                    vault <- vaultFileIn vaults bytesA
                    expected <- descriptorHolding wrongPassphrase >>= \held -> openingRefusal developmentMagic (vaultSigner vault (Just held))
                    descriptor <- descriptorHolding wrongPassphrase
                    outcome <- runClean runner directory (Given developmentMagic Nothing (Just vault) (Just descriptor) Nothing)
                    refusedWith runner expected outcome
        it "is refused in the same words however the vault fails to open: a vault that is not there, a descriptor that is not one, an empty line" $ \(bytesA, _) ->
            forM_ runners $ \runner -> inTwoDirectories $ \directory vaults -> do
                let missing = vaults </> "no-such.vault"
                    unreadableDescriptor = 987_654
                vault <- vaultFileIn vaults bytesA
                notThereWords <- descriptorHolding rightPassphrase >>= \held -> openingRefusal developmentMagic (vaultSigner missing (Just held))
                held <- descriptorHolding rightPassphrase
                notThere <- runClean runner directory (Given developmentMagic Nothing (Just missing) (Just held) Nothing)
                refusedWith runner notThereWords notThere
                unreadableWords <- openingRefusal developmentMagic (vaultSigner vault (Just unreadableDescriptor))
                unreadable <- runClean runner directory (Given developmentMagic Nothing (Just vault) (Just unreadableDescriptor) Nothing)
                refusedWith runner unreadableWords unreadable
                emptyWords <- descriptorHolding "" >>= \held' -> openingRefusal developmentMagic (vaultSigner vault (Just held'))
                empty <- descriptorHolding ""
                emptied <- runClean runner directory (Given developmentMagic Nothing (Just vault) (Just empty) Nothing)
                refusedWith runner emptyWords emptied
    describe "the development passphrase the shared settings resolved" $ do
        forM_ publicNetworks $ \(network, magic) ->
            forM_ runners $ \runner ->
                it ("is refused on " <> network <> " (network magic " <> show magic <> ") by " <> runnerName runner) $ \(bytesA, _) ->
                    inTwoDirectories $ \directory vaults -> do
                        vault <- vaultFileIn vaults bytesA
                        expected <- openingRefusal (fromIntegral magic) (SignerVault vault Nothing Nothing (Just (DevelopmentPassphrase rightPassphrase)))
                        outcome <- runnerRun runner directory (Given (fromIntegral magic) Nothing (Just vault) Nothing (Just rightPassphrase))
                        refusedWith runner expected outcome
        it "is accepted on a development network, and the opener is given the opened key" $ \(bytesA, _) -> do
            world <- newWorld 1_000
            withBooking world $ \work settings -> do
                vault <- vaultFileIn work bytesA
                (opener, reachedBy) <- noting
                (code, _, err) <-
                    withCurrentDirectory work $
                        runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgSigner = SignerVault vault Nothing Nothing (Just (DevelopmentPassphrase rightPassphrase))})
                (code, err) `shouldBe` (ExitSuccess, err)
                reached <- reachedBy
                length reached `shouldBe` 1
                forM_ reached $ \access -> case reachedSigner access of
                    SignerVaultOpened _ -> pure ()
                    other -> expectationFailure ("the development passphrase's vault key took the shape of " <> show other)
        it "gives way to a descriptor, also on a public network" $ \(bytesA, _) -> do
            world <- newWorld 1_000
            withBooking world $ \work settings -> do
                vault <- vaultFileIn work bytesA
                descriptor <- descriptorHolding rightPassphrase
                (opener, reachedBy) <- noting
                (code, _, err) <-
                    withCurrentDirectory work $
                        runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings{rgProvider = testProvider 1, rgSigner = SignerVault vault (Just descriptor) Nothing (Just (DevelopmentPassphrase "marker-variable-passphrase-00"))})
                (code, err) `shouldBe` (ExitSuccess, err)
                reachedBy >>= (\reached -> length reached `shouldBe` 1)
                err `shouldSatisfy` (not . ("marker-variable-passphrase-00" `isInfixOf`))

{- | The typed signer a given key choice names: a key file, or a vault with the descriptor its passphrase is read from. A choice of both, or of
neither, is the reader's to refuse and is covered where the reader is tested.
-}
signerOf :: Given -> Signer
signerOf given = case (givenFile given, givenVault given) of
    (Just path, _) -> SignerKeyFile path
    (Nothing, Just vault) -> SignerVault vault (givenDescriptor given) Nothing (DevelopmentPassphrase <$> givenDevelopment given)
    (Nothing, Nothing) -> SignerKeyFile ""

-- ---------------------------------------------------------------------
-- The built command at a terminal (#659)
-- ---------------------------------------------------------------------

{- | The command these examples run: the built @ckeri@, named by the runner. They run it as a person's shell does, under a pseudo-terminal that is its
controlling terminal, with a vault made here under a passphrase made for the run.

No assertion of these examples carries a screen, or any text that may hold the passphrase, to the test framework: a claim about a screen goes through 'claim', whose
failure shows the screen with the passphrase replaced, and the check that the passphrase is on no stream through 'neverShownOn', whose failure names the streams.
-}
builtCommand :: IO FilePath
builtCommand = lookupEnv "KERI_CKERI_EXE" >>= maybe (fail "KERI_CKERI_EXE names the built ckeri these examples run, and it is not set") pure

-- | Which of the command's streams are the terminal: all of them, only standard error (receipts on a file), or none (both on files).
data Wiring = AllOnTerminal | ErrorOnTerminal | NoTerminal
    deriving (Eq)

-- | What a run left: its status, what the terminal showed (carriage returns removed), and the files of the streams that were not the terminal.
data Ran = Ran
    { ranStatus :: ExitCode
    , ranScreen :: String
    , ranStdout :: String
    , ranStderr :: String
    }

terminalPrompt :: String
terminalPrompt = "Vault passphrase: "

-- | Run the built command in a directory.
runBuilt :: Wiring -> [(String, String)] -> [String] -> Maybe ByteString -> FilePath -> IO Ran
runBuilt wiring extraEnvironment args answer dir = do
    exe <- builtCommand
    runUnderTerminal exe wiring extraEnvironment args answer dir

{- | Run a program in a directory. A prompt that ends the screen is answered once with the line given, as a person types it: the answer is sent when the prompt is on the
screen, so the terminal's echo is the program's to have turned off. The run is bounded. Each run captures its standard output and standard error in files of its own,
made for the run, so what a run left is what that run wrote.
-}
runUnderTerminal :: FilePath -> Wiring -> [(String, String)] -> [String] -> Maybe ByteString -> FilePath -> IO Ran
runUnderTerminal exe wiring extraEnvironment args answer dir = withSystemTempDirectory "registry-terminal-run" $ \captures -> do
    inherited <- getEnvironment
    let environment =
            [kv | kv@(name, _) <- inherited, not ("CKERI_" `isPrefixOf` name), name /= passphraseVariable, name /= "TERM"]
                <> [("TERM", "dumb"), ("HOME", dir), ("XDG_STATE_HOME", dir </> "state")]
                <> extraEnvironment
        outFile = captures </> "stdout"
        errFile = captures </> "stderr"
    terminal <- if wiring == NoTerminal then pure Nothing else Just <$> openPseudoTerminal
    slaveName <- traverse (getSlaveTerminalName . fst) terminal
    pid <- forkProcess $ do
        _ <- createSession
        -- the first terminal a session leader opens, without asking not to, is its controlling terminal
        tty <- traverse (\name -> openFd name ReadWrite defaultFileFlags) slaveName
        devNull <- openFd "/dev/null" ReadWrite defaultFileFlags
        out <- openFd outFile WriteOnly defaultFileFlags{creat = Just 0o600}
        err <- openFd errFile WriteOnly defaultFileFlags{creat = Just 0o600}
        let (input, output, errors) = case (wiring, tty) of
                (AllOnTerminal, Just t) -> (t, t, t)
                (ErrorOnTerminal, Just t) -> (devNull, out, t)
                _ -> (devNull, out, err)
        _ <- dupTo input stdInput
        _ <- dupTo output stdOutput
        _ <- dupTo errors stdError
        mapM_ (closeFd . fst) terminal
        executeFile exe False args (Just environment)
    mapM_ (closeFd . snd) terminal
    shown <- case terminal of
        Nothing -> pure ""
        Just (master, _) -> do
            handle <- fdToHandle master
            hSetBinaryMode handle True
            hSetBuffering handle NoBuffering
            seen <- newIORef BS.empty
            answered <- newIORef False
            let loop = do
                    chunk <- try @IOException (BS.hGetSome handle 4096)
                    case chunk of
                        Right bytes | not (BS.null bytes) -> do
                            modifyIORef' seen (<> bytes)
                            screen <- B8.unpack <$> readIORef seen
                            done <- readIORef answered
                            case answer of
                                Just line
                                    | not done
                                    , terminalPrompt `isSuffixOf` screen -> do
                                        writeIORef answered True
                                        BS.hPut handle (line <> "\r")
                                _ -> pure ()
                            loop
                        _ -> pure ()
            finished <- timeout 180_000_000 loop
            when (isNothing finished) (signalProcess sigKILL pid)
            B8.unpack <$> readIORef seen
    status <- timeout 60_000_000 (getProcessStatus True False pid)
    code <- case status of
        Just (Just (Exited code)) -> pure code
        _ -> signalProcess sigKILL pid >> fail "the built command did not end"
    out <- B8.unpack <$> BS.readFile outFile
    err <- B8.unpack <$> BS.readFile errFile
    pure Ran{ranStatus = code, ranScreen = filter (/= '\r') shown, ranStdout = out, ranStderr = err}

-- | The text with every one of the secrets replaced, the longest first.
redacted :: [ByteString] -> String -> String
redacted secrets text = foldr replaceAll text (sortOn (negate . BS.length) secrets)
  where
    replaceAll secret = go
      where
        needle = B8.unpack secret
        go [] = []
        go hay@(c : cs)
            | not (null needle) && needle `isPrefixOf` hay = "<passphrase>" <> go (drop (length needle) hay)
            | otherwise = c : go cs

{- | A claim about a text that may hold a secret: when it does not hold, the failure is the claim and the text with the secrets replaced. The text itself never reaches the
framework.
-}
claim :: [ByteString] -> String -> String -> (String -> Bool) -> Expectation
claim secrets what text holds =
    unless (holds text) $
        expectationFailure (what <> "; text, with the passphrase replaced:\n" <> redacted secrets text)

-- | The streams of a run the secrets are on, by name.
streamsShowing :: [ByteString] -> Ran -> [String]
streamsShowing secrets ran =
    [name | (name, text) <- [("the screen", ranScreen ran), ("standard output", ranStdout ran), ("standard error", ranStderr ran)], any ((`isInfixOf` text) . B8.unpack) secrets]

{- | What a run leaking a secret says, if it did: that the passphrase appeared, on which streams, and the screen with the passphrase replaced. It is the message
'neverShownOn' fails with, and it holds none of the secrets.
-}
leakMessage :: [ByteString] -> Ran -> Maybe String
leakMessage secrets ran = case streamsShowing secrets ran of
    [] -> Nothing
    names -> Just ("the passphrase appeared on " <> intercalate " and " names <> "; screen, with the passphrase replaced:\n" <> redacted secrets (ranScreen ran))

-- | The passphrase made for the run is on no stream the run left, the terminal's screen included: the prompt turned the echo off.
neverShownOn :: [ByteString] -> Ran -> Expectation
neverShownOn secrets = maybe (pure ()) expectationFailure . leakMessage secrets

-- | A command line of the fold, which reads the signer, then the blueprint, and needs no chain to refuse at the blueprint.
foldLine :: FilePath -> [String] -> [String]
foldLine dir signer =
    ["registry", "fold", "--koios-url", "http://koios.invalid", "--network-magic", "42"]
        <> ["--blueprint", dir </> "no-such-blueprint.json"]
        <> ["--state-token", replicate 56 'a' <> "." <> replicate 64 'b']
        <> ["--pending", replicate 64 'c' <> "#1"]
        <> signer

-- | A deploy line that stops at the blueprint, the first read of the command, under a key file.
deployLine :: FilePath -> [String]
deployLine dir =
    ["registry", "deploy", "--koios-url", "http://koios.invalid", "--network-magic", "42"]
        <> ["--blueprint", dir </> "no-such-blueprint.json"]
        <> ["--release-identity-out", dir </> "identity.json", "--reference-record-out", dir </> "record.json"]
        <> ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000"]
        <> ["--max-equivocators", "1", "--signing-key", dir </> "payment.skey"]

bannerLine :: String
bannerLine = "ckeri: not for mainnet"

-- | The lines of a screen.
linesOf :: String -> [String]
linesOf = lines

-- | A passphrase made for the run, and the bytes of a vault of the key of these examples sealed under it.
terminalFixture :: IO (ByteString, ByteString)
terminalFixture = do
    raw <- getRandomBytes 12 :: IO ByteString
    let passphrase = "run-" <> convertToBase Base16 raw
    bytes <- sealed passphrase keyA
    pure (passphrase, bytes)

-- | A working directory with a vault file in it.
withVaultIn :: ByteString -> (FilePath -> FilePath -> IO a) -> IO a
withVaultIn bytes action = withSystemTempDirectory "registry-terminal" $ \dir -> do
    vault <- vaultFileIn dir bytes
    action dir vault

terminalSpec :: Spec
terminalSpec = describe "#659 the built ckeri at a terminal" $ beforeAll terminalFixture $ do
    it "T1: with a vault and no descriptor it reads the passphrase from the terminal, once, and gets past the vault to the blueprint" $ \(passphrase, bytes) ->
        withVaultIn bytes $ \dir vault -> do
            ran <- runBuilt AllOnTerminal [] (foldLine dir ["--signing-key-vault", vault]) (Just passphrase) dir
            let screen = ranScreen ran
                secrets = [passphrase]
            claim secrets "the command refused the vault for want of a descriptor" screen (not . ("vault-without-passphrase" `isInfixOf`))
            claim secrets "the vault was not opened" screen (not . ("cannot open vault" `isInfixOf`))
            -- the vault opened: the command went on to its first read after the signer, the blueprint
            claim secrets "the command did not get past the vault to its blueprint" screen ("no-such-blueprint.json" `isInfixOf`)
            ranStatus ran `shouldNotBe` ExitSuccess
            claim secrets "the prompt was not on the screen once" screen (\s -> length (filter (terminalPrompt `isInfixOf`) (linesOf s)) == 1)
            -- the echo was off: what was typed is not on any stream
            neverShownOn secrets ran
    it "T1: a wrong passphrase typed at the prompt is Singular's refusal of the vault, nothing is sent" $ \(passphrase, bytes) ->
        withVaultIn bytes $ \dir vault -> do
            let typed = passphrase <> "-not"
                secrets = [typed, passphrase]
            ran <- runBuilt AllOnTerminal [] (foldLine dir ["--signing-key-vault", vault]) (Just typed) dir
            let screen = ranScreen ran
            claim secrets "the refusal of the vault is not Singular's" screen (T.unpack (renderVaultRefusal VaultNotOpened) `isInfixOf`)
            claim secrets "the command refused the vault for want of a descriptor" screen (not . ("vault-without-passphrase" `isInfixOf`))
            ranStatus ran `shouldNotBe` ExitSuccess
            neverShownOn secrets ran
    it "T2: the banner ends its own line, and the prompt begins the next one" $ \(passphrase, bytes) ->
        withVaultIn bytes $ \dir vault -> do
            ran <- runBuilt AllOnTerminal [] (foldLine dir ["--signing-key-vault", vault]) (Just passphrase) dir
            let screen = ranScreen ran
                secrets = [passphrase]
            -- the banner is a whole line of the screen, and the line the prompt is on holds nothing but the prompt
            claim secrets "the banner is not a line of its own" screen ((bannerLine `elem`) . linesOf)
            claim secrets "no line begins with the prompt" screen (any (terminalPrompt `isPrefixOf`) . linesOf)
            claim secrets "the banner and the prompt share a line" screen (not . any (\l -> bannerLine `isInfixOf` l && terminalPrompt `isInfixOf` l) . linesOf)
            neverShownOn secrets ran
    it "T3: on a terminal a command that sends nothing says no more than the banner, --trace how shows its progress there, and with standard error on a file it shows none" $ \_ ->
        withSystemTempDirectory "registry-terminal" $ \dir -> do
            BL.writeFile (dir </> "payment.skey") (encode (envelopeOf keyA))
            shown <- runBuilt ErrorOnTerminal [] (deployLine dir) Nothing dir
            traced <- runBuilt ErrorOnTerminal [] (deployLine dir <> ["--trace", "how"]) Nothing dir
            quiet <- runBuilt NoTerminal [] (deployLine dir) Nothing dir
            let progress = any (("registry deploy " `isPrefixOf`) . dropWhile (== ' ')) . linesOf
            claim [] "the terminal says more than the banner for a command that sent nothing" (ranScreen shown) ((== [bannerLine]) . linesOf)
            claim [] "--trace how shows no progress line on the terminal" (ranScreen traced) progress
            claim [] "a standard error that is not a terminal shows a progress line" (ranStderr quiet) (not . progress)
            -- the receipt is the same either way: one document on standard output, the exit status of its class
            claim [] "the receipts of the two runs differ, or the redirected run printed none" (ranStdout quiet) (\out -> not (null out) && out == ranStdout shown)
            claim [] "--trace how changed the receipt" (ranStdout traced) (== ranStdout shown)
            ranStatus shown `shouldBe` ranStatus quiet
            ranStatus traced `shouldBe` ranStatus quiet
            claim [] "standard error that is not a terminal is more than the banner" (ranStderr quiet) ((== [bannerLine]) . lines)
    it "T6: with standard output a terminal the receipt is a summary and a file: the command, its outcome and a time, the reason, the file, and not the whole document" $ \_ ->
        withSystemTempDirectory "registry-terminal" $ \dir -> do
            BL.writeFile (dir </> "payment.skey") (encode (envelopeOf keyA))
            ran <- runBuilt AllOnTerminal [] (deployLine dir) Nothing dir
            let screen = ranScreen ran
            claim [] "no line names the command, its outcome and a time" screen (any ("registry deploy client-refusal (" `isPrefixOf`) . linesOf)
            claim [] "no line gives the reason" screen (any ("reason: " `isPrefixOf`) . linesOf)
            claim [] "no line names the file the whole receipt went to" screen (any ("receipt: " `isPrefixOf`) . linesOf)
            claim [] "a line opens the whole JSON document" screen (notElem "{" . linesOf)
    it "T7: the keys each write names for its summary are the runbook's, and each is a name in the receipt that command printed on a local chain" $ \_ ->
        tableVerdict (map T.unpack . resultKeysOf . T.pack) `shouldBe` Right ()
    it "T7 control: a table that drops a key of one command, renames one, or names a field the receipt does not have is seen" $ \_ -> do
        let correct command = concat [kept | (c, _, kept) <- recordedReceipts, c == command]
        tableVerdict correct `shouldBe` Right ()
        tableVerdict (\c -> if c == "registry fold" then drop 1 (correct c) else correct c) `shouldSatisfy` isLeft
        tableVerdict (\c -> if c == "registry return" then [if k == "refund-lovelace" then "refund-amount" else k | k <- correct c] else correct c) `shouldSatisfy` isLeft
        tableVerdict (\c -> if c == "registry register" then correct c <> ["note-of-the-deposit"] else correct c) `shouldSatisfy` isLeft
        tableVerdict (const ["stateToken"]) `shouldSatisfy` isLeft
    it "T3 control: a run that prints nothing on standard output after one that printed a receipt is seen" $ \_ ->
        withSystemTempDirectory "registry-terminal" $ \dir -> do
            printing <- runUnderTerminal "/bin/sh" NoTerminal [] ["-c", "echo receipt"] Nothing dir
            silent <- runUnderTerminal "/bin/sh" NoTerminal [] ["-c", ":"] Nothing dir
            ranStdout printing `shouldBe` "receipt\n"
            ranStdout silent `shouldBe` ""
            (ranStdout silent == ranStdout printing) `shouldBe` False
    it "T4: with a descriptor and no terminal, standard output and standard error are as they were: nothing, and the banner then the refusal" $ \(passphrase, bytes) ->
        withVaultIn bytes $ \dir vault -> do
            descriptor <- descriptorHolding passphrase
            ran <- runBuilt NoTerminal [] (foldLine dir ["--signing-key-vault", vault, "--passphrase-fd", show descriptor]) Nothing dir
            let secrets = [passphrase]
            -- the refusal of the missing blueprint is Singular.s receipt on standard output, with the status of its class; standard error holds the banner alone
            claim secrets "the receipt does not name the blueprint" (fromMaybe "" (receiptField "reason" (ranStdout ran))) (== ("blueprint-unreadable: " <> dir <> "/no-such-blueprint.json: no such file"))
            claim secrets "the receipt does not say that nothing was spent" (fromMaybe "" (receiptField "spend" (ranStdout ran))) (== zeroLine)
            claim secrets "standard error is not the banner alone" (ranStderr ran) (== unlines [bannerLine])
            ranStatus ran `shouldBe` exitCodeOf ClientRefusal
            neverShownOn secrets ran
    it "T5: --blueprint is optional when CKERI_BLUEPRINT names the file" $ \_ ->
        withSystemTempDirectory "registry-terminal" $ \dir -> do
            BL.writeFile (dir </> "payment.skey") (encode (envelopeOf keyA))
            let withoutFlag = withoutBlueprint (deployLine dir)
            ran <- runBuilt NoTerminal [("CKERI_BLUEPRINT", dir </> "from-the-variable.json")] withoutFlag Nothing dir
            let said = ranStdout ran <> ranStderr ran
            claim [] "the command did not read the file CKERI_BLUEPRINT names" said ("from-the-variable.json" `isInfixOf`)
            claim [] "the command refused a missing option" said (not . ("Missing option" `isInfixOf`))
    it "T5: with neither the flag nor the variable the refusal names both" $ \_ ->
        withSystemTempDirectory "registry-terminal" $ \dir -> do
            BL.writeFile (dir </> "payment.skey") (encode (envelopeOf keyA))
            ran <- runBuilt NoTerminal [] (withoutBlueprint (deployLine dir)) Nothing dir
            let said = ranStdout ran <> ranStderr ran
            forM_ ["--blueprint", "CKERI_BLUEPRINT"] $ \name -> claim [] ("the refusal does not name " <> name) said (name `isInfixOf`)
            ranStatus ran `shouldBe` ExitFailure 2
    describe "the check that the passphrase is on no stream" $ do
        it "control: a program that echoes what is typed is caught, and the failure holds no passphrase" $ \(passphrase, _) ->
            withSystemTempDirectory "registry-terminal" $ \dir -> do
                -- a prompt, a line read with the terminal's echo as it is: on
                ran <- runUnderTerminal "/bin/sh" AllOnTerminal [] ["-c", "printf 'Vault passphrase: '; read line; echo done"] (Just passphrase) dir
                streamsShowing [passphrase] ran `shouldBe` ["the screen"]
                let message = leakMessage [passphrase] ran
                fmap (isInfixOf "the passphrase appeared on the screen") message `shouldBe` Just True
                fmap (B8.unpack passphrase `isInfixOf`) message `shouldBe` Just False
        it "control: a program that turns the echo off is not caught" $ \(passphrase, _) ->
            withSystemTempDirectory "registry-terminal" $ \dir -> do
                ran <- runUnderTerminal "/bin/sh" AllOnTerminal [] ["-c", "stty -echo; printf 'Vault passphrase: '; read line; echo done"] (Just passphrase) dir
                leakMessage [passphrase] ran `shouldBe` Nothing
  where
    withoutBlueprint args = case break (== "--blueprint") args of
        (leading, _ : _ : trailing) -> leading <> trailing
        _ -> args

{- | What each write printed on a local chain, the names of the top-level fields of its receipt (recorded with the packaged command under a terminal), and what the runbook has a person keep
from it: the keys the summary shows. The lift's names, and the four an advance adds over a claim, are those of the golden receipts of the two commands.
-}
recordedReceipts :: [(String, [String], [String])]
recordedReceipts =
    [
        ( "registry deploy"
        , ["bundle", "command", "outcome", "reconciled", "referenceOutputs", "registry", "releaseIdentity", "stateToken", "steps", "submissions", "transactions"]
        , ["stateToken"]
        )
    ,
        ( "registry register"
        ,
            [ "actual-width-ms"
            , "booking-fee"
            , "booking-output"
            , "booking-transaction"
            , "bundle"
            , "command"
            , "deadline-ms"
            , "intended-width-ms"
            , "note"
            , "outcome"
            , "premint-fee"
            , "premint-transaction"
            , "proof-output"
            , "reconciled"
            , "submissions"
            , "time-left-ms"
            , "validity-interval-ms"
            , "validity-interval-slots"
            ]
        , ["booking-output", "deadline-ms"]
        )
    ,
        ( "registry fold"
        , ["bundle", "command", "fold-fee", "fold-outputs", "fold-transaction", "folded", "left", "outcome", "reconciled", "registry-state", "skipped", "submissions"]
        , ["fold-transaction", "fold-fee", "folded", "skipped", "left"]
        )
    ,
        ( "registry return"
        ,
            [ "bundle"
            , "command"
            , "deadline-ms"
            , "outcome"
            , "reconciled"
            , "refund-address"
            , "refund-lovelace"
            , "refund-output"
            , "return-fee"
            , "return-request"
            , "return-transaction"
            , "submissions"
            , "tip-lovelace"
            , "validity-interval-ms"
            , "validity-interval-slots"
            ]
        , ["return-transaction", "return-request", "refund-address", "refund-lovelace", "tip-lovelace", "return-fee"]
        )
    ,
        ( "registry advance"
        , ["advance-fee", "advance-transaction", "bundle", "checkpoint-output", "checkpoint-spent", "command", "outcome", "reconciled", "sequence", "submissions", "claim-refuted", "claim-stake-paid", "premium-paid", "treasury-donation"]
        , ["advance-transaction", "advance-fee", "sequence", "checkpoint-spent", "checkpoint-output", "claim-refuted", "claim-stake-paid", "premium-paid", "treasury-donation"]
        )
    ,
        ( "registry lift"
        , ["checkpoint-output", "checkpoint-spent", "command", "freeze-bond-restored", "lift-fee", "lift-transaction", "outcome", "premium-paid", "premium-paid-to", "sequence"]
        , ["lift-transaction", "lift-fee", "sequence", "checkpoint-spent", "checkpoint-output", "freeze-bond-restored", "premium-paid", "premium-paid-to"]
        )
    ]

{- | What a table of result keys must be: for each write, exactly the keys the runbook has a person keep, in that order, each of them a name in the receipt the command printed on a
local chain. A key that is dropped, renamed or invented fails it.
-}
tableVerdict :: (String -> [String]) -> Either String ()
tableVerdict table = case concatMap problem recordedReceipts of
    [] -> Right ()
    problems -> Left (unlines problems)
  where
    problem (command, namesInReceipt, kept) =
        [command <> ": the table names " <> show (table command) <> ", the runbook keeps " <> show kept | table command /= kept]
            <> [command <> ": " <> k <> " is not a name in its receipt" | k <- table command, k `notElem` namesInReceipt]

-- | A vault named by a path, its passphrase read from the descriptor given, and no development passphrase.
vaultSigner :: FilePath -> Maybe Int -> Signer
vaultSigner vault descriptor = SignerVault vault descriptor Nothing Nothing

{- | The sentence Singular's own opening of a signer refuses with, taken from the producer at run time: what the command is required to say when it refuses the same signer. A
descriptor is read by the opening, so the one given is a fresh one.
-}
openingRefusal :: Int -> Signer -> IO String
openingRefusal magic signer =
    Session.openSigner (fromIntegral magic) signer >>= either pure (const (fail "the signer was opened: it was expected to be refused"))

-- | The signing of a transaction by a signer the command was handed: a key file's wallet, or the wallet an opened vault holds.
signedBy :: Signer -> ConwayTx -> IO (Either String ConwayTx)
signedBy signer tx = case signer of
    SignerKeyFile path -> Right . (\wallet -> signedTx (signTx wallet tx)) <$> loadKeyFileWallet (fromIntegral developmentMagic) path
    SignerVaultOpened (OpenedVault wallet) -> pure (Right (signedTx (signTx wallet tx)))
    other -> pure (Left ("a signer that holds no key: " <> show other))
