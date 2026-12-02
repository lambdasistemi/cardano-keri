{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBundleEntrySpec
Description : The five registry entries choose and refuse a bundle signer, with valid inputs

Every command is run at its own entry with inputs that are all valid (the real blueprint, the
two deployment files of a deployed registry, a decodable snapshot, a parsable request, a key file
and a vault that open): nothing a command reads before its provider can end it, so what ends it
is the choice of signer or the provider's own address check, and the test says which by observing
it. A file that is a named pipe is used nowhere; a command that does not end within ten seconds
fails with a diagnostic that names no cause.

Two runs are made.

* Scripted: the provider opener is replaced by one that records what it was handed (the exact
  payer text and whether the signer is a key a legacy source opened) and does not run the
  command's use of it. The opener is what distinguishes the selected source: a command that falls
  back to a legacy key source reaches it with that key; a command that selects the external
  signer reaches it with a payer and no key. The typed external source (the exact address and the
  bundle path) is not named by a test until the command hands it over: 'seenSource' in this spec is completed when 'NodeAccess' carries it, and no assertion of this spec pretends otherwise.
* Shipped: the command's own provider openers, whose address check is the enforcement point of the
  test-network rule. The node socket named does not exist, so a refusal at the address ends
  the command before anything is connected.

What each assertion observes is stated in its name; assertions that need an earlier fact are not
bundled with it, so each fails or passes on its own.
-}
module Cardano.KERI.Deployment.RegistryBundleEntrySpec (spec) where

import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.NodeSocketRuntime (KeySource (..), NodeAccess (..), RegistryOpener)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newWorld)
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryCommand
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryFiles (writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryProvider (ProviderChoice (..), nodeOnly)
import Cardano.KERI.Deployment.RegistrySnapshot (Snapshot (..), encodeSnapshot)
import Cardano.KERI.Deployment.RegistryVaultSpec (
    descriptorHolding,
    developmentMagic,
    envelopeOf,
    keyA,
    lineOn,
    release,
    rightPassphrase,
    runCaptured,
    sealed,
    vaultFileIn,
    withVariable,
 )
import Control.Exception (IOException, bracket, try)
import Control.Monad (forM_)
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Either (isRight)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Text (Text)
import Singular.CLI.FlagGroup (signerAddress)
import Singular.CLI.Passphrase (passphraseVariable)
import System.Directory (createDirectory, doesPathExist, withCurrentDirectory)
import System.Environment (lookupEnv)
import Paths_cardano_keri (getDataFileName)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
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
    , fxSnapshot :: FilePath
    , fxRotation :: FilePath
    , fxKeyFile :: FilePath
    , fxVault :: FilePath
    }

requestText :: Text
requestText = "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3"

-- | A payment-key address of a test network, a script address of one, and a main-network payment-key address (CIP-19).
testnetPayer, scriptPayer, mainnetPayer :: Text
testnetPayer = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
scriptPayer = "addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822"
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
                    , fxSnapshot = scratch </> "snapshot.json"
                    , fxRotation = scratch </> "rotation.cesr"
                    , fxKeyFile = scratch </> "payment.skey"
                    , fxVault = scratch </> "wallet.vault"
                    }
        mapM_ createDirectory [work, out]
        written <- writeDeploymentFiles (fxIdentity fixture) (fxRecord fixture) (deployedIdentity (worldDeployed world)) (deployedRecord (worldDeployed world))
        either (fail . show) pure written
        kli <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-single.cesr"
        BS.writeFile (fxKliExport fixture) kli
        BS.writeFile (fxSnapshot fixture) (encodeSnapshot (Snapshot "the bundle entry spec" [] []))
        rotation <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        BS.writeFile (fxRotation fixture) rotation
        BL.writeFile (fxKeyFile fixture) (encode (envelopeOf keyA))
        sealed rightPassphrase keyA >>= \bytes -> () <$ vaultFileIn scratch bytes
        action fixture

-- | What a command was given about its signer and its payer.
data Given = Given
    { givenPayer :: Text
    , givenFile :: Maybe FilePath
    , givenVault :: Maybe FilePath
    , givenDescriptor :: Maybe Int
    , givenBundle :: Maybe FilePath
    }

-- | Nothing but a payer.
bare :: Given
bare = Given testnetPayer Nothing Nothing Nothing Nothing

-- | A fresh bundle path, and one that is taken.
freshBundle, takenBundle :: Fixture -> FilePath
freshBundle fixture = fxOut fixture </> "fresh.bundle"
takenBundle fixture = fxOut fixture </> "taken.bundle"

-- ---------------------------------------------------------------------
-- The five entries
-- ---------------------------------------------------------------------

provider :: Fixture -> ProviderChoice
provider fixture = ProviderChoice (Just (fxOut fixture </> "no-node.socket")) Nothing Nothing Nothing

-- | A command at its entry: with an opener given it is the scripted run, without it the shipped one.
data Entry = Entry
    { entryName :: String
    , entryRun :: Maybe RegistryOpener -> Fixture -> Given -> IO ()
    , entryOutputs :: Fixture -> [FilePath]
    -- ^ the paths the command would create beside the bundle
    }

entries :: [Entry]
entries =
    [ Entry "registry deploy" deploy (\f -> [fxOut f </> "release-identity-out.json", fxOut f </> "reference-record-out.json"])
    , Entry "registry register" register (const [])
    , Entry "registry advance" advance (const [])
    , Entry "registry fold" fold (\f -> [fxOut f </> "snapshot-out.json"])
    , Entry "registry return" returned (const [])
    ]
  where
    deploy opener fixture given =
        let settings =
                RegistryDeploySettings
                    { rdNetworkMagic = developmentMagic
                    , rdBlueprint = fxBlueprint fixture
                    , rdProvider = provider fixture
                    , rdFundingAddress = givenPayer given
                    , rdSigningKeyFile = givenFile given
                    , rdVault = givenVault given
                    , rdPassphraseFd = givenDescriptor given
                    , rdBundle = givenBundle given
                    , rdTimeoutSeconds = 5
                    , rdReferenceLovelace = Nothing
                    , rdReleaseIdentityOut = fxOut fixture </> "release-identity-out.json"
                    , rdReferenceRecordOut = fxOut fixture </> "reference-record-out.json"
                    , rdRegistrationCost = 1_000_000
                    , rdMinimumTip = 500_000
                    , rdProcessTime = 90_000
                    , rdBookingWidth = 5_000
                    , rdDeposit = 1_000_000_000
                    , rdFreezeBond = 5_000_000
                    , rdPremium = 2_000_000
                    , rdMinimumAda = 2_000_000
                    , rdTerminationCarrier = 1_500_000
                    }
         in maybe (runRegistryDeploy settings) (`runRegistryDeployWith` settings) opener
    register opener fixture given =
        let settings =
                RegistryRegisterSettings
                    { rgNetworkMagic = developmentMagic
                    , rgBlueprint = fxBlueprint fixture
                    , rgProvider = provider fixture
                    , rgFundingAddress = givenPayer given
                    , rgSigningKeyFile = givenFile given
                    , rgVault = givenVault given
                    , rgPassphraseFd = givenDescriptor given
                    , rgBundle = givenBundle given
                    , rgTimeoutSeconds = 5
                    , rgReleaseIdentity = fxIdentity fixture
                    , rgReferenceRecord = fxRecord fixture
                    , rgKliExport = fxKliExport fixture
                    , rgDeposit = Nothing
                    }
         in maybe (runRegistryRegister settings) (`runRegistryRegisterWith` settings) opener
    advance opener fixture given =
        let settings =
                RegistryAdvanceSettings
                    { raNetworkMagic = developmentMagic
                    , raBlueprint = fxBlueprint fixture
                    , raProvider = provider fixture
                    , raFundingAddress = givenPayer given
                    , raSigningKeyFile = givenFile given
                    , raVault = givenVault given
                    , raPassphraseFd = givenDescriptor given
                    , raBundle = givenBundle given
                    , raTimeoutSeconds = 5
                    , raReleaseIdentity = fxIdentity fixture
                    , raReferenceRecord = fxRecord fixture
                    , raAid = "Dexample"
                    , raRotationExport = fxRotation fixture
                    }
         in maybe (runRegistryAdvance settings) (\o -> runRegistryAdvanceOver (\_ -> pure ()) (nodeOnly o) settings) opener
    fold opener fixture given =
        let settings =
                RegistryFoldSettings
                    { rfNetworkMagic = developmentMagic
                    , rfBlueprint = fxBlueprint fixture
                    , rfProvider = provider fixture
                    , rfFundingAddress = givenPayer given
                    , rfSigningKeyFile = givenFile given
                    , rfVault = givenVault given
                    , rfPassphraseFd = givenDescriptor given
                    , rfBundle = givenBundle given
                    , rfTimeoutSeconds = 5
                    , rfReleaseIdentity = fxIdentity fixture
                    , rfReferenceRecord = fxRecord fixture
                    , rfRequest = requestText
                    , rfSnapshot = fxSnapshot fixture
                    , rfSnapshotOut = Just (fxOut fixture </> "snapshot-out.json")
                    , rfPending = []
                    }
         in maybe (runRegistryFold settings) (`runRegistryFoldWith` settings) opener
    returned opener fixture given =
        let settings =
                RegistryReturnSettings
                    { rnNetworkMagic = developmentMagic
                    , rnBlueprint = fxBlueprint fixture
                    , rnProvider = provider fixture
                    , rnFundingAddress = givenPayer given
                    , rnSigningKeyFile = givenFile given
                    , rnVault = givenVault given
                    , rnPassphraseFd = givenDescriptor given
                    , rnBundle = givenBundle given
                    , rnTimeoutSeconds = 5
                    , rnReleaseIdentity = fxIdentity fixture
                    , rnReferenceRecord = fxRecord fixture
                    , rnRequest = requestText
                    }
         in maybe (runRegistryReturn settings) (`runRegistryReturnWith` settings) opener

-- ---------------------------------------------------------------------
-- What a run shows
-- ---------------------------------------------------------------------

-- | What the opener was handed: the exact payer text, and whether the signer is a key a legacy source opened.
data Seen = Seen
    { seenPayer :: Text
    , seenLegacyKey :: Bool
    }
    deriving stock (Eq, Show)

{- | The typed external source: when the external signer (the exact address and the bundle path) is handed to the opener, this match gains a constructor.
-}
seenOf :: NodeAccess -> Seen
seenOf access = Seen (naFundingAddress access) $ case naSigningKey access of
    KeyFile _ -> True
    KeyEnvelope _ -> True

data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranSeen :: [Seen]
    }

-- | Run an entry, scripted (the opener's notes are returned) or shipped (none); the passphrase variable is unset.
run :: Bool -> Entry -> Fixture -> Given -> IO Ran
run useOpener entry fixture given = do
    seen <- newIORef []
    let opener = \access _ -> modifyIORef' seen (seenOf access :)
    ended <-
        timeout 10_000_000 $
            withVariable passphraseVariable Nothing . withCurrentDirectory (fxWork fixture) . runCaptured $
                entryRun entry (if useOpener then Just opener else Nothing) fixture given
    (code, out, err) <- maybe (fail "the command did not end within ten seconds") pure ended
    Ran code out err . reverse <$> readIORef seen

scripted, shipped :: Entry -> Fixture -> Given -> IO Ran
scripted = run True
shipped = run False

-- | A descriptor holding a line, released whatever the assertions do.
withDescriptor :: (Int -> IO a) -> IO a
withDescriptor = bracket (descriptorHolding rightPassphrase) release

contains :: String -> String -> Bool
contains = isInfixOf

-- ---------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "the five entries choose a bundle signer and keep the network rule, with valid inputs" $ do
    it "Singular's signerAddress, called, accepts a main-network payment key that ckeri's own decoder refuses" $ do
        isRight (signerAddress mainnetPayer) `shouldBe` True
        isRight (decodePaymentAddress mainnetPayer) `shouldBe` False
    forM_ entries $ \entry -> describe (entryName entry) $ do
        describe "legacy baselines of today (green)" $ do
            it "nothing to sign with: key-source-neither, the opener not reached" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare
                    ranCode ran `shouldBe` ExitFailure 1
                    ranErr ran `shouldSatisfy` contains "key-source-neither"
                    ranSeen ran `shouldBe` []
            it "a descriptor beside a fresh bundle and no vault: passphrase-fd-without-vault, on its own" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- scripted entry fx bare{givenDescriptor = Just descriptor, givenBundle = Just (freshBundle fx)}
                    ranErr ran `shouldSatisfy` contains "passphrase-fd-without-vault"
                    ranSeen ran `shouldBe` []
            it "a vault alone reaches the opener with the payer and a key it opened" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- scripted entry fx bare{givenVault = Just (fxVault fx), givenDescriptor = Just descriptor}
                    ranSeen ran `shouldBe` [Seen testnetPayer True]
            it "a key file alone reaches the opener with the payer and that key" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenFile = Just (fxKeyFile fx)}
                    ranSeen ran `shouldBe` [Seen testnetPayer True]
        describe "a bundle path that exists, no other source" $ do
            let given fx = bare{givenBundle = Just (takenBundle fx)}
                prepare fx = BS.writeFile (takenBundle fx) (B8.pack "bytes of an earlier bundle")
            it "RED: the refusal names the path and says it exists" $
                withFixture $ \fx -> do
                    prepare fx
                    ran <- scripted entry fx (given fx)
                    ranErr ran `shouldSatisfy` contains (takenBundle fx)
                    ranErr ran `shouldSatisfy` contains "already exists"
            it "holds today: the opener is not reached" $
                withFixture $ \fx -> do
                    prepare fx
                    ran <- scripted entry fx (given fx)
                    ranSeen ran `shouldBe` []
            it "holds today: the bundle's bytes are as they were" $
                withFixture $ \fx -> do
                    prepare fx
                    _ <- scripted entry fx (given fx)
                    BS.readFile (takenBundle fx) >>= (`shouldBe` B8.pack "bytes of an earlier bundle")
            it "holds today: none of the command's own output paths was created" $
                withFixture $ \fx -> do
                    prepare fx
                    _ <- scripted entry fx (given fx)
                    forM_ (entryOutputs entry fx) $ \path -> doesPathExist path >>= (`shouldBe` False)
        describe "a fresh bundle path beside a vault" $ do
            it "RED: the refusal names the bundle and --vault" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- scripted entry fx bare{givenVault = Just (fxVault fx), givenDescriptor = Just descriptor, givenBundle = Just (freshBundle fx)}
                    ranErr ran `shouldSatisfy` contains "bundle"
                    ranErr ran `shouldSatisfy` contains "--vault"
            it "RED: the opener is not reached, with a key the vault gave" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- scripted entry fx bare{givenVault = Just (fxVault fx), givenDescriptor = Just descriptor, givenBundle = Just (freshBundle fx)}
                    ranSeen ran `shouldBe` []
            it "RED: the descriptor's line is still on it: the vault was never opened" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    _ <- scripted entry fx bare{givenVault = Just (fxVault fx), givenDescriptor = Just descriptor, givenBundle = Just (freshBundle fx)}
                    -- a descriptor a command has read is closed: reading it again is an error, which is the observation
                    still <- try @IOException (lineOn descriptor)
                    either (const Nothing) Just still `shouldBe` Just rightPassphrase
            it "the bundle path is not created" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    _ <- scripted entry fx bare{givenVault = Just (fxVault fx), givenDescriptor = Just descriptor, givenBundle = Just (freshBundle fx)}
                    doesPathExist (freshBundle fx) >>= (`shouldBe` False)
        describe "a fresh bundle path beside a key file" $ do
            it "RED: the refusal names the bundle and --signing-key-file" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenFile = Just (fxKeyFile fx), givenBundle = Just (freshBundle fx)}
                    ranErr ran `shouldSatisfy` contains "bundle"
                    ranErr ran `shouldSatisfy` contains "--signing-key-file"
            it "RED: the opener is not reached, with that key file's key" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenFile = Just (fxKeyFile fx), givenBundle = Just (freshBundle fx)}
                    ranSeen ran `shouldBe` []
            it "the bundle path is not created" $
                withFixture $ \fx -> do
                    _ <- scripted entry fx bare{givenFile = Just (fxKeyFile fx), givenBundle = Just (freshBundle fx)}
                    doesPathExist (freshBundle fx) >>= (`shouldBe` False)
        describe "a fresh bundle path alone" $ do
            it "RED: is not refused for want of a key" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    ranErr ran `shouldSatisfy` (not . contains "key-source-neither")
            it "RED: reaches the opener once, with the exact payer and no key a legacy source opened" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    map seenPayer (ranSeen ran) `shouldBe` [testnetPayer]
            it "RED: and the signer it is handed is not a legacy key" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    map seenLegacyKey (ranSeen ran) `shouldBe` [False]
        describe "a fresh bundle path with a payer that pays a script" $
            it "RED: the refusal is Singular's own words, from signerAddress" $
                withFixture $ \fx -> do
                    let singularsWords = either id (const "") (signerAddress scriptPayer)
                    ran <- scripted entry fx bare{givenPayer = scriptPayer, givenBundle = Just (freshBundle fx)}
                    singularsWords `shouldSatisfy` (/= "")
                    ranErr ran `shouldSatisfy` contains singularsWords
                    ranSeen ran `shouldBe` []
        describe "a main-network payment-key payer, at the shipped entry (one network rule for every key source)" $ do
            let existing = either id (const "") (decodePaymentAddress mainnetPayer)
                refused ran = do
                    ranCode ran `shouldBe` ExitFailure 1
                    (ranOut ran <> ranErr ran) `shouldSatisfy` contains existing
                    -- the existing public diagnostic, pinned as written: a change shared by the three routes is seen
                    (ranOut ran <> ranErr ran) `shouldSatisfy` contains "funding address must use addr_test"
                    -- the node socket does not exist: a refusal at the address ends the command before anything is connected
                    ranErr ran `shouldSatisfy` (not . contains "node-failed")
                    ranErr ran `shouldSatisfy` (not . contains "no-node.socket")
                untouched fx = forM_ (freshBundle fx : entryOutputs entry fx) $ \path -> doesPathExist path >>= (`shouldBe` False)
            it "holds today: --signing-key-file is refused with the existing public refusal, nothing created" $
                withFixture $ \fx -> do
                    ran <- shipped entry fx bare{givenPayer = mainnetPayer, givenFile = Just (fxKeyFile fx)}
                    refused ran
                    untouched fx
            it "holds today: --vault is refused with the same refusal, nothing created" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- shipped entry fx bare{givenPayer = mainnetPayer, givenVault = Just (fxVault fx), givenDescriptor = Just descriptor}
                    refused ran
                    untouched fx
            it "RED: --bundle is refused with the same refusal, nothing created, no bundle written" $
                withFixture $ \fx -> do
                    ran <- shipped entry fx bare{givenPayer = mainnetPayer, givenBundle = Just (freshBundle fx)}
                    refused ran
                    untouched fx
            it "RED: --bundle prints exactly what --signing-key-file printed" $
                withFixture $ \fx -> do
                    viaFile <- shipped entry fx bare{givenPayer = mainnetPayer, givenFile = Just (fxKeyFile fx)}
                    viaBundle <- shipped entry fx bare{givenPayer = mainnetPayer, givenBundle = Just (freshBundle fx)}
                    (ranCode viaBundle, ranOut viaBundle, ranErr viaBundle) `shouldBe` (ranCode viaFile, ranOut viaFile, ranErr viaFile)

getEnvOrFail :: String -> IO String
getEnvOrFail name = maybe (fail (name <> " is not set")) pure =<< lookupEnv name

dataFile :: FilePath -> IO FilePath
dataFile = getDataFileName
