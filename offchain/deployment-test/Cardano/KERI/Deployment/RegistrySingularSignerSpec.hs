{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySingularSignerSpec
Description : The five registry commands take Singular's signer and provider flags and hand Singular's typed Signer to the Koios opener

The supplied-state fold is retired: no `--request`, `--snapshot` or `--snapshot-out` on fold, only `--pending`. The five commands take Singular's own spellings
(@--wallet-skey@, @--wallet-address@ with @--bundle@, @--vault@ with @--passphrase-fd@, @--koios-url@,
@--network-magic@) directly, on the Koios provider only, and no alias of the old spellings.

Every example goes through production parsing: the arguments are parsed by the production
'Instructions' parser and the parsed command is run at its own @Over@ entry over scripted Koios
openers, for each of the five call sites (deploy, register, advance, fold from public history, return). The openers record what they are handed. The load-bearing observation is
typed: the type of the signer the opener receives is checked by its type constructor's module and
name ('Singular.CLI.FlagGroup.Signer', so a local type that merely renders alike is refused) and
its value by the exact rendering of the expected 'Signer'. The one production field read for it is
'koiosSigningKey', which is the 'Signer'; the projection 'signerSeen' below reads it.

Controls on the real boundary, each run on the real candidate path with the other field held
correct and a valid control run first: a different valid payment-key address with the same bundle
path, and the same address with a different bundle path. Old spellings are refused one by one.
The main network by magic is refused by the shared reader; a main-network payment-key address with a
test-network magic passes the shared selection (the scripted opener, which makes no network check,
receives it) and is stopped by the kept address check at the shipped Koios opener, before the build
continuation is entered and before any bundle is written.

Not exercised here (named, with where they are): the printed hints and the exit statuses 2, 10 and 19
(scripts/check-ckeri-signer-flags.sh, the packaged binary), and the signer session and bundle
writing (the staged component).
-}
module Cardano.KERI.Deployment.RegistrySingularSignerSpec (spec) where

import Cardano.KERI.CLI (Instructions (..))

import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newWorld)
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryCommand
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryFiles (writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryProvider (Openers (..))
import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosAccess (..))
import Cardano.KERI.Deployment.RegistryVaultSpec (
    descriptorHolding,
    envelopeOf,
    keyA,
    release,
    rightPassphrase,
    runCaptured,
    sealed,
    vaultFileIn,
    withVariable,
 )
import Control.Exception (bracket)
import Control.Monad (forM_)
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.List.NonEmpty (NonEmpty)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Typeable (Typeable, tyConModule, tyConName, typeOf, typeRepTyCon)
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Error (ParseError)
import OptEnvConf.Run (runParserOn)
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..), signerAddress)
import Singular.CLI.Passphrase (passphraseVariable)
import Singular.Registry.Wallet (bech32Address, walletAddr, walletFromSignKey)
import System.Directory (createDirectory, doesPathExist)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)
import Test.Hspec

-- ---------------------------------------------------------------------
-- The inputs: every one valid
-- ---------------------------------------------------------------------

data Fixture = Fixture
    { fxWork :: FilePath
    -- ^ the command's working directory
    , fxOut :: FilePath
    -- ^ a directory of fresh output paths, none of which exists
    , fxBlueprint :: FilePath
    , fxIdentity :: FilePath
    , fxRecord :: FilePath
    , fxKliExport :: FilePath
    , fxRotation :: FilePath
    , fxKeyFile :: FilePath
    , fxVault :: FilePath
    }

requestText :: Text
requestText = "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3"

-- | A payment-key address of a test network, a script address of one, and a main-network payment-key address (CIP-19).
testnetPayer, mainnetPayer :: Text
testnetPayer = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
mainnetPayer = "addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8"

withFixture :: (Fixture -> IO a) -> IO a
withFixture action = do
    world <- newWorld 1_000
    blueprint <- getEnvOrFail "KERI_CHECKPOINT_BLUEPRINT"
    withSystemTempDirectory "registry-bundle-entry" $ \scratch -> do
        let work = scratch </> "work"
            out = scratch </> "out"
            fixture =
                Fixture
                    { fxWork = work
                    , fxOut = out
                    , fxBlueprint = blueprint
                    , fxIdentity = scratch </> "release-identity.json"
                    , fxRecord = scratch </> "reference-outputs.json"
                    , fxKliExport = scratch </> "export.cesr"
                    , fxRotation = scratch </> "rotation.cesr"
                    , fxKeyFile = scratch </> "payment.skey"
                    , fxVault = scratch </> "wallet.vault"
                    }
        mapM_ createDirectory [work, out]
        written <- writeDeploymentFiles (fxIdentity fixture) (fxRecord fixture) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
        either (fail . show) pure written
        kli <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-single.cesr"
        BS.writeFile (fxKliExport fixture) kli
        rotation <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        BS.writeFile (fxRotation fixture) rotation
        BL.writeFile (fxKeyFile fixture) (encode (envelopeOf keyA))
        sealed rightPassphrase keyA >>= \bytes -> () <$ vaultFileIn scratch bytes
        action fixture

getEnvOrFail :: String -> IO String
getEnvOrFail name = maybe (fail (name <> " is not set")) pure =<< lookupEnv name

dataFile :: FilePath -> IO FilePath
dataFile = getDataFileName

-- ---------------------------------------------------------------------
-- Routes, arguments, production parsing
-- ---------------------------------------------------------------------

-- | How the command is told to sign: Singular's own spellings.
data Route
    = ByBundle Text FilePath
    | ByKeyFile FilePath
    | ByVault FilePath Int

signerArgs :: Route -> [String]
signerArgs = \case
    ByBundle address path -> ["--wallet-address", T.unpack address, "--bundle", path]
    ByKeyFile path -> ["--wallet-skey", path]
    ByVault path descriptor -> ["--vault", path, "--passphrase-fd", show descriptor]

-- | Singular's provider spellings; the URL names no server and is never connected.
providerArgs :: [String]
providerArgs = ["--koios-url", "http://koios.invalid", "--network-magic", "42"]

-- | One of the six call sites of the five commands.
data Entry = Entry
    { entryName :: String
    , entryArgs :: Fixture -> [String]
    -- ^ the command's own options, with no signer and no provider
    }

entries :: [Entry]
entries =
    [ Entry "registry deploy" $ \fx ->
        ["registry", "deploy", "--blueprint", fxBlueprint fx]
            <> ["--release-identity-out", fxOut fx </> "release-identity-out.json", "--reference-record-out", fxOut fx </> "reference-record-out.json"]
            <> ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000"]
            <> ["--deposit", "1000000000", "--freeze-bond", "5000000", "--premium", "2000000", "--minimum-ada", "2000000", "--termination-carrier", "1500000"]
    , Entry "registry register" $ \fx ->
        ["registry", "register", "--blueprint", fxBlueprint fx, "--release-identity", fxIdentity fx, "--reference-record", fxRecord fx, "--kli-export", fxKliExport fx]
    , Entry "registry advance" $ \fx ->
        ["registry", "advance", "--blueprint", fxBlueprint fx, "--release-identity", fxIdentity fx, "--reference-record", fxRecord fx]
            <> ["--aid", "Dexample", "--rotation-export", fxRotation fx]
    , Entry "registry fold (public history only)" $ \fx ->
        ["registry", "fold", "--blueprint", fxBlueprint fx, "--release-identity", fxIdentity fx, "--reference-record", fxRecord fx, "--pending", T.unpack requestText]
    , Entry "registry return" $ \fx ->
        ["registry", "return", "--blueprint", fxBlueprint fx, "--release-identity", fxIdentity fx, "--reference-record", fxRecord fx, "--request", T.unpack requestText]
    ]

-- | The production parser, with no environment and no configuration file.
parseInstructions :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseInstructions args =
    runParserOn
        allCapabilities
        Nothing
        (Opt.settingsParser :: Opt.Parser Instructions)
        (parseArgs args)
        (EnvMap.parse [])
        Nothing

-- ---------------------------------------------------------------------
-- What the opener is handed
-- ---------------------------------------------------------------------

-- | The signer an opener is handed: the module and name of its type constructor, and how it renders.
data SignerSeen = SignerSeen
    { seenTypeModule :: String
    , seenTypeName :: String
    , seenShown :: String
    }
    deriving stock (Eq, Show)

-- | What the opener is handed in all.
data Seen = Seen
    { seenPayer :: Text
    , seenUrl :: Text
    , seenSigner :: SignerSeen
    }
    deriving stock (Eq, Show)

describeSigner :: (Typeable a, Show a) => a -> SignerSeen
describeSigner signer =
    let constructor = typeRepTyCon (typeOf signer)
     in SignerSeen (tyConModule constructor) (tyConName constructor) (show signer)

{- | The one place the production field is read: 'koiosSigningKey' is Singular's 'Signer' and this projection reads it.
-}
signerSeen :: KoiosAccess -> SignerSeen
signerSeen access = describeSigner (koiosSigningKey access)

-- | What a Singular 'Signer' is expected to look like at the opener.
expectedSigner :: Signer -> SignerSeen
expectedSigner = describeSigner

-- | Scripted Koios openers that note what they are handed and do not run the command's use of it.
scriptedOpeners :: IORef [Seen] -> Openers
scriptedOpeners seen =
    Openers
        { openersNode = \_ _ -> fail "a node-socket opener was reached: the five commands take Koios only"
        , openersKoios = \access _ -> note access
        , openersKoiosFold = \access _ -> note access
        }
  where
    note access = modifyIORef' seen (Seen (koiosFundingAddress access) (koiosUrl access) (signerSeen access) :)

-- | Run the instructions a command line parses to, at the command's own entry, over the given openers.
dispatch :: Openers -> Instructions -> IO ()
dispatch openers = \case
    RegistryDeploy settings -> runRegistryDeployOver openers settings
    RegistryRegister settings -> runRegistryRegisterOver quiet openers settings
    RegistryAdvance settings -> runRegistryAdvanceOver quiet openers settings
    RegistryFold settings -> runRegistryFoldOver quiet openers settings
    RegistryReturn settings -> runRegistryReturnOver quiet openers settings
    _ -> fail "the arguments were taken for another command"
  where
    quiet = hPutStrLn stderr

newtype Ran = Ran {ranSeen :: [Seen]}

-- | Parse and run a command line over scripted openers; a parse refusal is a failure that shows the refusal.
runScripted :: [String] -> IO Ran
runScripted args = do
    seen <- newIORef []
    instructions <- parseInstructions args >>= either (\errors -> fail ("not parsed: " <> show errors)) pure
    ended <-
        timeout 10_000_000 $
            withVariable passphraseVariable Nothing . runCaptured $
                dispatch (scriptedOpeners seen) instructions
    _ <- maybe (fail "the command did not end within ten seconds") pure ended
    Ran . reverse <$> readIORef seen

-- | The expected signer shows its exact rendering, from Singular's own type.
withDescriptor :: (Int -> IO a) -> IO a
withDescriptor = bracket (descriptorHolding rightPassphrase) release

-- | The address of a key on the test magic, as Singular's wallet shows it: a valid payment-key address other than the fixtures'.
keyAAddress :: Text
keyAAddress = T.pack (bech32Address (walletAddr (walletFromSignKey 42 keyA)))

-- ---------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "the five commands take Singular's flags and hand Singular's Signer to the Koios opener" $ do
    it "the controls' payment-key addresses are valid under Singular's own rule and differ" $ do
        signerAddress testnetPayer `shouldSatisfy` either (const False) (const True)
        signerAddress keyAAddress `shouldSatisfy` either (const False) (const True)
        keyAAddress `shouldNotBe` testnetPayer
    describe "the observation discriminates (green: it runs on constructed signers, before any command is run)" $ do
        let address = testnetPayer
            path = "out/fresh.bundle"
            right = expectedSigner (SignerExternal address path)
        it "the same address and path are equal; a different address, a different path, a key file and a vault are not" $ do
            expectedSigner (SignerExternal address path) `shouldBe` right
            expectedSigner (SignerExternal keyAAddress path) `shouldNotBe` right
            expectedSigner (SignerExternal address "out/other.bundle") `shouldNotBe` right
            expectedSigner (SignerKeyFile path) `shouldNotBe` right
            expectedSigner (SignerVault path (Just 3)) `shouldNotBe` right
        it "a local type that renders exactly alike is told apart by its type constructor" $ do
            let imitation = describeSigner (ImitationExternal address path)
            seenShown imitation `shouldBe` seenShown right
            (seenTypeModule imitation, seenTypeName imitation) `shouldNotBe` (seenTypeModule right, seenTypeName right)
            (seenTypeModule right, seenTypeName right) `shouldBe` ("Singular.CLI.FlagGroup", "Signer")
    retiredFoldOptions
    forM_ entries $ \entry -> describe (entryName entry) $ do
        let run fx route = runScripted (entryArgs entry fx <> signerArgs route <> providerArgs)
            external address path = expectedSigner (SignerExternal address path)
        describe "typed signer at the Koios opener (production parsing, real boundary)" $ do
            it "RED: --wallet-skey: Singular's Signer, SignerKeyFile <path>" $
                withFixture $ \fx -> do
                    ran <- run fx (ByKeyFile (fxKeyFile fx))
                    map seenSigner (ranSeen ran) `shouldBe` [expectedSigner (SignerKeyFile (fxKeyFile fx))]
            it "RED: --vault with --passphrase-fd: Singular's Signer, the vault and its descriptor, or the vault opened" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- run fx (ByVault (fxVault fx) descriptor)
                    let unopened = expectedSigner (SignerVault (fxVault fx) (Just descriptor))
                        opened = expectedSigner (SignerVaultOpened (OpenedVault (walletFromSignKey 42 keyA)))
                    map seenSigner (ranSeen ran) `shouldSatisfy` (\seen -> seen == [unopened] || seen == [opened])
            describe "--wallet-address with --bundle: Singular's Signer, SignerExternal <address> <path>" $ do
                it "RED: the exact payer address and the exact bundle path" $
                    withFixture $ \fx -> do
                        ran <- run fx (ByBundle testnetPayer (freshBundle fx))
                        map seenSigner (ranSeen ran) `shouldBe` [external testnetPayer (freshBundle fx)]
                it "RED: the control with a key file runs first and is itself Singular's typed signer" $
                    withFixture $ \fx -> do
                        control <- run fx (ByKeyFile (fxKeyFile fx))
                        map (seenTypeName . seenSigner) (ranSeen control) `shouldBe` ["Signer"]
                it "RED: a different valid payment-key address, the same path: that address and no other" $
                    withFixture $ \fx -> do
                        control <- run fx (ByBundle testnetPayer (freshBundle fx))
                        control `seq` pure ()
                        ran <- run fx (ByBundle keyAAddress (freshBundle fx))
                        map seenSigner (ranSeen ran) `shouldBe` [external keyAAddress (freshBundle fx)]
                it "RED: the same address, a different path: that path and no other" $
                    withFixture $ \fx -> do
                        control <- run fx (ByBundle testnetPayer (freshBundle fx))
                        control `seq` pure ()
                        ran <- run fx (ByBundle testnetPayer (fxOut fx </> "other.bundle"))
                        map seenSigner (ranSeen ran) `shouldBe` [external testnetPayer (fxOut fx </> "other.bundle")]
                it "RED: the type of the signer is Singular's own Signer, not a local type that renders alike" $
                    withFixture $ \fx -> do
                        ran <- run fx (ByBundle testnetPayer (freshBundle fx))
                        map (\s -> (seenTypeModule (seenSigner s), seenTypeName (seenSigner s))) (ranSeen ran)
                            `shouldBe` [("Singular.CLI.FlagGroup", "Signer")]
        describe "the old spellings are refused one by one, and no alias" $
            forM_ [("--signing-key-file", ["--signing-key-file", "payment.skey"]), ("--funding-address", ["--funding-address", T.unpack testnetPayer]), ("--node-socket", ["--node-socket", "node.socket"]), ("--timeout-seconds", ["--timeout-seconds", "5"])] $ \(spelling, extra) ->
                it ("RED: " <> spelling <> " is refused beside Singular's flags, while the same line without it is accepted") $
                    withFixture $ \fx -> do
                        let valid = entryArgs entry fx <> signerArgs (ByKeyFile (fxKeyFile fx)) <> providerArgs
                        -- the control first: without the old spelling the line parses, so the refusal below can only be the old spelling's
                        control <- parseInstructions valid
                        either (\errors -> "refused: " <> show errors) (const "accepted") control `shouldBe` "accepted"
                        parsed <- parseInstructions (valid <> extra)
                        either (const "refused") (const "accepted") parsed `shouldBe` ("refused" :: String)
        describe "the network (the main network by magic, and the kept address check)" $ do
            it "RED: the shared reader refuses the main-network magic (its own text), for every key source" $
                withFixture $ \fx -> do
                    parsed <- parseInstructions (entryArgs entry fx <> signerArgs (ByKeyFile (fxKeyFile fx)) <> ["--koios-url", "http://koios.invalid", "--network-magic", "764824073"])
                    either (\errors -> "mainnet is not supported" `isInfixOf` show errors) (const False) parsed `shouldBe` True
            it "RED: a main-network payment-key address with a test-network magic passes the shared selection (the scripted opener, which checks no network, is handed it)" $
                withFixture $ \fx -> do
                    ran <- run fx (ByBundle mainnetPayer (freshBundle fx))
                    map seenSigner (ranSeen ran) `shouldBe` [external mainnetPayer (freshBundle fx)]
            it "RED: and the kept address check at the shipped Koios opener stops it before the build continuation and before any bundle is written" $
                withFixture $ \fx -> do
                    noted <- newIORef (Boundary False False)
                    instructions <- parseInstructions (entryArgs entry fx <> signerArgs (ByBundle mainnetPayer (freshBundle fx)) <> providerArgs) >>= either (\errors -> fail ("not parsed: " <> show errors)) pure
                    ended <- timeout 10_000_000 (withVariable passphraseVariable Nothing (runCaptured (dispatch (wrapping noted shippedOpeners) instructions)))
                    (_, out, err) <- maybe (fail "the command did not end within ten seconds") pure ended
                    boundary <- readIORef noted
                    (out <> err) `shouldSatisfy` isInfixOf "funding address must use addr_test"
                    boundary `shouldBe` Boundary True False
                    doesPathExist (freshBundle fx) >>= (`shouldBe` False)

-- | Whether the real Koios opener was entered, and whether the continuation that encloses the build was invoked.
data Boundary = Boundary
    { boundaryEntered :: Bool
    , boundaryUsed :: Bool
    }
    deriving stock (Eq, Show)

wrapping :: IORef Boundary -> Openers -> Openers
wrapping note real =
    real
        { openersKoios = \access use -> do
            modifyIORef' note (\b -> b{boundaryEntered = True})
            openersKoios real access (\r -> modifyIORef' note (\b -> b{boundaryUsed = True}) >> use r)
        , openersKoiosFold = \access use -> do
            modifyIORef' note (\b -> b{boundaryEntered = True})
            openersKoiosFold real access (\r p -> modifyIORef' note (\b -> b{boundaryUsed = True}) >> use r p)
        }

-- | A local type that renders as Singular's external signer does, to show the observation tells it apart.
data Signer2 = ImitationExternal Text FilePath

instance Show Signer2 where
    showsPrec p (ImitationExternal a b) = showParen (p > 10) (showString "SignerExternal " . showsPrec 11 a . showString " " . showsPrec 11 b)

-- | A fresh bundle path, never created by the fixture.
freshBundle :: Fixture -> FilePath
freshBundle fixture = fxOut fixture </> "fresh.bundle"

-- ---------------------------------------------------------------------
-- the supplied-state fold is retired with the node socket
-- ---------------------------------------------------------------------

retiredFoldOptions :: Spec
retiredFoldOptions = describe "registry fold: the supplied-state options no longer exist" $
    forM_ [("--request", T.unpack requestText), ("--snapshot", "snapshot.json"), ("--snapshot-out", "snapshot-out.json")] $ \(option, value) ->
        it ("RED: " <> option <> " is refused by the shared parser's unknown-option diagnostic, while the public-history line without it parses") $
            withFixture $ \fx -> do
                let valid =
                        ["registry", "fold", "--blueprint", fxBlueprint fx, "--release-identity", fxIdentity fx, "--reference-record", fxRecord fx, "--pending", T.unpack requestText]
                            <> signerArgs (ByKeyFile (fxKeyFile fx))
                            <> providerArgs
                control <- parseInstructions valid
                either (\errors -> "refused: " <> show errors) (const "accepted") control `shouldBe` "accepted"
                parsed <- parseInstructions (valid <> [option, value])
                either (const "refused") (const "accepted") parsed `shouldBe` ("refused" :: String)
