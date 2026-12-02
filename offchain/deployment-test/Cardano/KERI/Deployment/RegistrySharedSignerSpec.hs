{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySharedSignerSpec
Description : The registry entries take Singular's shared signer selection

The selection boundary is Singular's `Signer` (`Singular.CLI.FlagGroup`), produced by Singular's pure `parseFlagGroup` and made into a
wallet or a staged run by `Singular.CLI.Session.signerWallet`; ckeri adopts it. Two parts.

* The shared parse, called from ckeri's build (so that the public symbols are shown available at ckeri's Singular pin): its exact result for
  an external signer (the address and the bundle path), a key file and a vault, with the wrong-address and the wrong-path controls, and the
  refusals it makes, recorded verbatim for the inventory of differences from today's ckeri refusals.
* The production wiring, at each of the five entries: the signer the real provider opener is handed is Singular's, compared by the shape
  Singular's own `Show` renders (`SignerExternal "<address>" "<path>"`, `SignerKeyFile "<path>"`), so the assertion is exact on the address and
  on the path and does not depend on the name of the production field type.
-}
module Cardano.KERI.Deployment.RegistrySharedSignerSpec (spec) where

import Cardano.KERI.Deployment.NodeSocketRuntime (NodeAccess (..), RegistryOpener)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newWorld)
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryCommand
import Cardano.KERI.Deployment.RegistryDeploy (Deployed (..))
import Cardano.KERI.Deployment.RegistryFiles (writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryProvider (ProviderChoice (..), nodeOnly)
import Cardano.KERI.Deployment.RegistrySnapshot (Snapshot (..), encodeSnapshot)
import Cardano.KERI.Deployment.RegistryVaultSpec (
    developmentMagic,
    envelopeOf,
    keyA,
    rightPassphrase,
    runCaptured,
    sealed,
    vaultFileIn,
    withVariable,
 )
import Data.Bifunctor (first)
import Control.Monad (forM_)
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.Command (CLIError (..), ProviderSettings (..), renderCLIError)
import Singular.CLI.FlagGroup (Signer (..), parseFlagGroup, signerAddress)
import Singular.CLI.Passphrase (passphraseVariable)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (lookupEnv)
import Paths_cardano_keri (getDataFileName)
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
testnetPayer, scriptPayer :: Text
testnetPayer = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
scriptPayer = "addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822"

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
freshBundle :: Fixture -> FilePath
freshBundle fixture = fxOut fixture </> "fresh.bundle"

-- ---------------------------------------------------------------------
-- The five entries
-- ---------------------------------------------------------------------

provider :: Fixture -> ProviderChoice
provider fixture = ProviderChoice (Just (fxOut fixture </> "no-node.socket")) Nothing Nothing Nothing

-- | A command at its entry: with an opener given it is the scripted run, without it the shipped one.
data Entry = Entry
    { entryName :: String
    , entryRun :: Maybe RegistryOpener -> Fixture -> Given -> IO ()
    }

entries :: [Entry]
entries =
    [ Entry "registry deploy" deploy
    , Entry "registry register" register
    , Entry "registry advance" advance
    , Entry "registry fold" fold
    , Entry "registry return" returned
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
    , seenSigner :: String
    -- ^ the signer the opener was handed, as its own `Show` renders it
    }
    deriving stock (Eq, Show)

seenOf :: NodeAccess -> Seen
seenOf access = Seen (naFundingAddress access) (show (naSigningKey access))

newtype Ran = Ran {ranSeen :: [Seen]}

-- | Run an entry, scripted (the opener's notes are returned) or shipped (none); the passphrase variable is unset.
run :: Bool -> Entry -> Fixture -> Given -> IO Ran
run useOpener entry fixture given = do
    seen <- newIORef []
    let opener = \access _ -> modifyIORef' seen (seenOf access :)
    ended <-
        timeout 10_000_000 $
            withVariable passphraseVariable Nothing . withCurrentDirectory (fxWork fixture) . runCaptured $
                entryRun entry (if useOpener then Just opener else Nothing) fixture given
    _ <- maybe (fail "the command did not end within ten seconds") pure ended
    Ran . reverse <$> readIORef seen

scripted :: Entry -> Fixture -> Given -> IO Ran
scripted = run True

-- ---------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------

-- ---------------------------------------------------------------------
-- The shared parse, called from ckeri's build
-- ---------------------------------------------------------------------

-- | What Singular's one write reader makes of tokenized flags: the magic, the signer and the descriptor, or its refusal as Singular renders it.
parsed :: [(String, Maybe String)] -> Either String (Int, Signer, Maybe Int)
parsed flags =
    first renderCLIError $
        parseFlagGroup
            MissingFlag
            BadValue
            UnsafeSettings
            (\settings signer _ -> (fromIntegral (providerMagic settings), signer, Nothing))
            flags

-- | The provider flags every write carries to Singular's reader.
koios :: [(String, Maybe String)]
koios = [("--koios-url", Just "https://koios.example"), ("--network-magic", Just "42")]

-- | The signer a flag set yields, or its refusal text.
signerOfFlags :: [(String, Maybe String)] -> Either String Signer
signerOfFlags flags = (\(_, signer, _) -> signer) <$> parsed (flags <> koios)

-- | An external signer is exactly this address and this path.
externalIs :: Text -> FilePath -> Either String Signer -> Bool
externalIs address path = (== Right (SignerExternal address path))

-- ---------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "the registry entries take Singular's shared signer selection" $ do
    describe "the shared parse, from ckeri's build (public symbols available at ckeri's Singular pin; green)" $ do
        let address = testnetPayer
            path = "out/fresh.bundle"
            external = signerOfFlags [("--wallet-address", Just (T.unpack address)), ("--bundle", Just path)]
        it "an external signer: exactly SignerExternal <address> <path>" $
            external `shouldBe` Right (SignerExternal address path)
        it "the comparator accepts that and rejects a wrong address, a wrong path, a key file and a vault independently" $ do
            externalIs address path external `shouldBe` True
            externalIs address path (signerOfFlags [("--wallet-address", Just (T.unpack scriptPayer)), ("--bundle", Just path)]) `shouldBe` False
            externalIs address path (signerOfFlags [("--wallet-address", Just (T.unpack address)), ("--bundle", Just "out/other.bundle")]) `shouldBe` False
            externalIs address path (signerOfFlags [("--wallet-skey", Just "k.skey")]) `shouldBe` False
            externalIs address path (signerOfFlags [("--vault", Just "w.vault")]) `shouldBe` False
        it "a key file: exactly SignerKeyFile <path>" $
            signerOfFlags [("--wallet-skey", Just "k.skey")] `shouldBe` Right (SignerKeyFile "k.skey")
        it "a vault with a descriptor: exactly SignerVault <path> (Just <n>), and without one SignerVault <path> Nothing" $ do
            signerOfFlags [("--vault", Just "w.vault"), ("--passphrase-fd", Just "3")] `shouldBe` Right (SignerVault "w.vault" (Just 3))
            signerOfFlags [("--vault", Just "w.vault")] `shouldBe` Right (SignerVault "w.vault" Nothing)
        it "a script payer is refused by the shared parse with signerAddress's own words (the same words the entry must show)" $
            signerOfFlags [("--wallet-address", Just (T.unpack scriptPayer)), ("--bundle", Just "out/fresh.bundle")]
                `shouldBe` Left ("--wallet-address " <> either id (const "") (signerAddress scriptPayer))
    describe "the refusals of the shared parse, recorded verbatim for the inventory of differences from today's ckeri refusals (green: they are Singular's)" $ do
        let writeNeeds = "a write needs --koios-url, --network-magic and a signer: --vault FILE (recommended), or --wallet-address ADDR with --bundle FILE, or --wallet-skey FILE (a supported signer)"
            refused flags = either id (const "") (parsed flags)
            withProvider more = more <> koios
        it "no signer" $ refused koios `shouldBe` "partially configured write: no signer; " <> writeNeeds
        it "a key file and a vault" $ refused (withProvider [("--wallet-skey", Just "k"), ("--vault", Just "v")]) `shouldBe` "--vault cannot be combined with --wallet-skey: a write takes exactly one signer"
        it "a key file and an address" $ refused (withProvider [("--wallet-skey", Just "k"), ("--wallet-address", Just "a"), ("--bundle", Just "b")]) `shouldBe` "--wallet-address cannot be combined with --wallet-skey: a write takes exactly one signer"
        it "a vault and an address" $ refused (withProvider [("--vault", Just "v"), ("--wallet-address", Just (T.unpack testnetPayer)), ("--bundle", Just "b")]) `shouldBe` "--vault cannot be combined with --wallet-address: a write takes exactly one signer"
        it "a descriptor without a vault" $ refused (withProvider [("--passphrase-fd", Just "3"), ("--wallet-skey", Just "k")]) `shouldBe` "--passphrase-fd is meaningless without --vault: name the vault too"
        it "an address without a bundle" $ refused (withProvider [("--wallet-address", Just (T.unpack testnetPayer))]) `shouldBe` "--bundle is required with --wallet-address: the run's transactions are written to the bundle for signing elsewhere"
        it "a bundle without an address, alone, with a key file, and with a vault" $ do
            let expected = "--bundle is meaningless without --wallet-address: name the signer too"
            refused (withProvider [("--bundle", Just "b")]) `shouldBe` expected
            refused (withProvider [("--bundle", Just "b"), ("--wallet-skey", Just "k")]) `shouldBe` expected
            refused (withProvider [("--bundle", Just "b"), ("--vault", Just "v")]) `shouldBe` expected
        it "a descriptor that is not a number" $ refused (withProvider [("--vault", Just "v"), ("--passphrase-fd", Just "three")]) `shouldBe` "--passphrase-fd not a descriptor number"
        it "no provider URL: a node socket has none" $ refused [("--wallet-skey", Just "k"), ("--network-magic", Just "42")] `shouldBe` "partially configured write: missing --koios-url; " <> writeNeeds
        it "the main network by magic" $ refused [("--wallet-skey", Just "k"), ("--koios-url", Just "u"), ("--network-magic", Just "764824073")] `shouldBe` "mainnet is not supported"
    forM_ entries $ \entry -> describe (entryName entry) $ do
        describe "the production wiring: the opener is handed Singular's signer, exactly (RED)" $ do
            it "RED: a fresh bundle path alone: SignerExternal <the exact payer> <the exact bundle path>" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    ranSeen ran `shouldBe` [Seen testnetPayer (show (SignerExternal testnetPayer (freshBundle fx)))]
            it "RED: a different bundle path is a different signer (the wrong-path control on the wiring)" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    map seenSigner (ranSeen ran) `shouldNotBe` [show (SignerExternal testnetPayer (fxOut fx </> "other.bundle"))]
                    map seenSigner (ranSeen ran) `shouldBe` [show (SignerExternal testnetPayer (freshBundle fx))]
            it "RED: another payer is a different signer (the wrong-address control on the wiring)" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenBundle = Just (freshBundle fx)}
                    map seenSigner (ranSeen ran) `shouldNotBe` [show (SignerExternal scriptPayer (freshBundle fx))]
                    map seenSigner (ranSeen ran) `shouldBe` [show (SignerExternal testnetPayer (freshBundle fx))]
            it "RED: a key file alone: SignerKeyFile <the key file path>" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenFile = Just (fxKeyFile fx)}
                    map seenSigner (ranSeen ran) `shouldBe` [show (SignerKeyFile (fxKeyFile fx))]
            it "today's wiring, recorded: a key file alone reaches the opener as ckeri's own KeyFile (the difference the RED above names)" $
                withFixture $ \fx -> do
                    ran <- scripted entry fx bare{givenFile = Just (fxKeyFile fx)}
                    map seenSigner (ranSeen ran) `shouldBe` ["KeyFile " <> show (fxKeyFile fx)]

getEnvOrFail :: String -> IO String
getEnvOrFail name = maybe (fail (name <> " is not set")) pure =<< lookupEnv name

dataFile :: FilePath -> IO FilePath
dataFile = getDataFileName
