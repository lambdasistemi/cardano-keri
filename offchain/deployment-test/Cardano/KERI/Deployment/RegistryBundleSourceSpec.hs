{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBundleSourceSpec
Description : The registry commands choose their signer at the command entry, with a bundle

Each of @registry deploy@, @register@, @advance@, @fold@ and @return@ is run whole, at its
own entry, over an opener that notes every provider access and never runs the command's use of
it. Every path a command is given, other than the bundle, names a named pipe that nobody
writes to, so a read of a key, a vault, a blueprint or a record would never end: a refusal
that comes before any read ends at once.

What is shown, command by command:

* the baseline of today: nothing to sign with is @key-source-neither@, and a descriptor without
  a vault is @passphrase-fd-without-vault@, each with the bundle absent or present and fresh;
* a bundle path that already exists, with no other source, is refused by itself, its bytes
  untouched, before the provider, a write or a staged run;
* a fresh bundle path with a vault, or with a key file, is refused by itself, before either is
  opened and before the provider, without creating the path;
* a fresh bundle path alone, with the payer's payment-key address, reaches the provider;
* the payer's address is chosen by Singular's own rule: an address that pays a script is refused
  with the words 'Singular.CLI.FlagGroup.signerAddress' gives, although the command's own
  decoder accepts it.

Observations, each at the command entry: the provider (the notes of the opener), the write (the
working directory, the bundle's bytes, the two record paths), the signing (no key, vault or
descriptor is read: the pipes), the staging (no journal directory appears in the working
directory). No staged component exists yet, so the staging observation is the directory.
-}
module Cardano.KERI.Deployment.RegistryBundleSourceSpec (spec) where

import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryCommand
import Cardano.KERI.Deployment.RegistryProvider (ProviderChoice (..), nodeOnly)
import Cardano.KERI.Deployment.RegistryVaultSpec (
    Outcome (..),
    commandBoundary,
    descriptorHolding,
    developmentMagic,
    inTwoDirectories,
    lineOn,
    lockedPath,
    release,
    runIn,
    withVariable,
    zeroLine,
 )
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (isRight)
import Data.List (isInfixOf)
import Data.Text (Text)
import Singular.CLI.FlagGroup (signerAddress)
import Singular.CLI.Passphrase (passphraseVariable)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import Test.Hspec

-- | What a command is given about its signer.
data Given = Given
    { givenMagic :: Int
    , givenPayer :: Text
    , givenFile :: Maybe FilePath
    , givenVault :: Maybe FilePath
    , givenDescriptor :: Maybe Int
    , givenBundle :: Maybe FilePath
    }

data Runner = Runner
    { runnerName :: String
    , runnerRun :: FilePath -> Given -> IO Outcome
    }

-- | A payment-key address and a script address of a test network.
paymentKeyAddress, scriptAddress :: Text
paymentKeyAddress = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
scriptAddress = "addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822"

runners :: [Runner]
runners =
    [ Runner "registry deploy" deploy
    , Runner "registry register" register
    , Runner "registry advance" advance
    , Runner "registry fold" fold
    , Runner "registry return" returned
    ]
  where
    provider = ProviderChoice (Just "no-node.socket") Nothing Nothing Nothing
    unreadable = lockedPath
    deploy directory given =
        runIn directory $ \opener ->
            runRegistryDeployWith
                opener
                RegistryDeploySettings
                    { rdNetworkMagic = givenMagic given
                    , rdBlueprint = unreadable directory "blueprint"
                    , rdProvider = provider
                    , rdFundingAddress = givenPayer given
                    , rdSigningKeyFile = givenFile given
                    , rdVault = givenVault given
                    , rdPassphraseFd = givenDescriptor given
                    , rdBundle = givenBundle given
                    , rdTimeoutSeconds = 5
                    , rdReferenceLovelace = Nothing
                    , rdReleaseIdentityOut = unreadable directory "identity"
                    , rdReferenceRecordOut = unreadable directory "record"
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
    register directory given =
        runIn directory $ \opener ->
            runRegistryRegisterWith
                opener
                RegistryRegisterSettings
                    { rgNetworkMagic = givenMagic given
                    , rgBlueprint = unreadable directory "blueprint"
                    , rgProvider = provider
                    , rgFundingAddress = givenPayer given
                    , rgSigningKeyFile = givenFile given
                    , rgVault = givenVault given
                    , rgPassphraseFd = givenDescriptor given
                    , rgBundle = givenBundle given
                    , rgTimeoutSeconds = 5
                    , rgReleaseIdentity = unreadable directory "identity"
                    , rgReferenceRecord = unreadable directory "record"
                    , rgKliExport = unreadable directory "export"
                    , rgDeposit = Nothing
                    }
    advance directory given =
        runIn directory $ \opener ->
            runRegistryAdvanceOver
                (\_ -> pure ())
                (nodeOnly opener)
                RegistryAdvanceSettings
                    { raNetworkMagic = givenMagic given
                    , raBlueprint = unreadable directory "blueprint"
                    , raProvider = provider
                    , raFundingAddress = givenPayer given
                    , raSigningKeyFile = givenFile given
                    , raVault = givenVault given
                    , raPassphraseFd = givenDescriptor given
                    , raBundle = givenBundle given
                    , raTimeoutSeconds = 5
                    , raReleaseIdentity = unreadable directory "identity"
                    , raReferenceRecord = unreadable directory "record"
                    , raAid = "Dexample"
                    , raRotationExport = unreadable directory "export"
                    }
    fold directory given =
        runIn directory $ \opener ->
            runRegistryFoldWith
                opener
                RegistryFoldSettings
                    { rfNetworkMagic = givenMagic given
                    , rfBlueprint = unreadable directory "blueprint"
                    , rfProvider = provider
                    , rfFundingAddress = givenPayer given
                    , rfSigningKeyFile = givenFile given
                    , rfVault = givenVault given
                    , rfPassphraseFd = givenDescriptor given
                    , rfBundle = givenBundle given
                    , rfTimeoutSeconds = 5
                    , rfReleaseIdentity = unreadable directory "identity"
                    , rfReferenceRecord = unreadable directory "record"
                    , rfRequest = ""
                    , rfSnapshot = unreadable directory "snapshot"
                    , rfSnapshotOut = Nothing
                    , rfPending = []
                    }
    returned directory given =
        runIn directory $ \opener ->
            runRegistryReturnWith
                opener
                RegistryReturnSettings
                    { rnNetworkMagic = givenMagic given
                    , rnBlueprint = unreadable directory "blueprint"
                    , rnProvider = provider
                    , rnFundingAddress = givenPayer given
                    , rnSigningKeyFile = givenFile given
                    , rnVault = givenVault given
                    , rnPassphraseFd = givenDescriptor given
                    , rnBundle = givenBundle given
                    , rnTimeoutSeconds = 5
                    , rnReleaseIdentity = unreadable directory "identity"
                    , rnReferenceRecord = unreadable directory "record"
                    , rnRequest = ""
                    }

-- | Nothing given beyond a payer, on a development network.
bare :: Given
bare = Given developmentMagic paymentKeyAddress Nothing Nothing Nothing Nothing

-- | A command run with the passphrase variable unset, in a fresh pair of directories.
runWith :: Runner -> (FilePath -> IO Given) -> (Outcome -> FilePath -> IO ()) -> Expectation
runWith runner givenIn check =
    inTwoDirectories $ \directory _ -> do
        given <- givenIn directory
        outcome <- withVariable passphraseVariable Nothing (runnerRun runner directory given)
        check outcome directory

-- | A refusal made by the command before any transaction, naming its cause, with nothing reached or created.
refusedBefore :: Runner -> [String] -> Outcome -> [FilePath] -> Expectation
refusedBefore runner causes outcome leftBehind = do
    let name = runnerName runner
    (name, outcomeCode outcome) `shouldBe` (name, ExitFailure 1)
    forM_ causes $ \cause ->
        (name, cause, cause `isInfixOf` outcomeErr outcome) `shouldBe` (name, cause, True)
    (name, commandBoundary `isInfixOf` outcomeErr outcome) `shouldBe` (name, True)
    (name, zeroLine `isInfixOf` outcomeErr outcome) `shouldBe` (name, True)
    (name, outcomeReached outcome) `shouldBe` (name, [])
    (name, outcomeDirectory outcome) `shouldBe` (name, leftBehind)
    forM_ ["unreadable-", "wallet.vault"] $ \mark ->
        (name, mark, mark `isInfixOf` outcomeErr outcome) `shouldBe` (name, mark, False)

spec :: Spec
spec = describe "the registry commands choose a signer with a bundle, at the command entry" $
    forM_ runners $ \runner -> describe (runnerName runner) $ do
        it "baseline: nothing to sign with, and no bundle, is key-source-neither" $
            runWith runner (\_ -> pure bare) $ \outcome _ ->
                refusedBefore runner ["key-source-neither"] outcome []
        it "baseline: a descriptor beside a fresh bundle and no vault is passphrase-fd-without-vault, on its own" $
            runWith runner (\d -> pure bare{givenDescriptor = Just 3, givenBundle = Just (d </> "out.bundle")}) $ \outcome _ ->
                refusedBefore runner ["passphrase-fd-without-vault"] outcome []
        it "a bundle path that exists, with no other source, is refused by itself: its bytes kept, nothing reached, nothing else created" $ do
            let sentinel = B8.pack "bytes of an earlier bundle"
            runWith
                runner
                ( \d -> do
                    BS.writeFile (d </> "taken.bundle") sentinel
                    pure bare{givenBundle = Just (d </> "taken.bundle")}
                )
                $ \outcome d -> do
                    refusedBefore runner ["taken.bundle", "already exists"] outcome ["taken.bundle"]
                    (runnerName runner, "key-source-neither" `isInfixOf` outcomeErr outcome) `shouldBe` (runnerName runner, False)
                    BS.readFile (d </> "taken.bundle") >>= (`shouldBe` sentinel)
        it "a fresh bundle path beside a vault is refused by itself, before the vault is opened and before the provider" $ do
            descriptor <- descriptorHolding "not-a-passphrase-of-any-vault"
            runWith
                runner
                ( \d ->
                    pure bare{givenVault = Just (lockedPath d "vault"), givenDescriptor = Just descriptor, givenBundle = Just (d </> "out.bundle")}
                )
                ( \outcome _ -> do
                    refusedBefore runner ["bundle", "--vault"] outcome []
                    lineOn descriptor >>= (`shouldBe` "not-a-passphrase-of-any-vault")
                )
            release descriptor
        it "a fresh bundle path beside a key file is refused by itself, before the key file is read and before the provider" $
            runWith
                runner
                (\d -> pure bare{givenFile = Just (lockedPath d "key"), givenBundle = Just (d </> "out.bundle")})
                $ \outcome _ ->
                    refusedBefore runner ["bundle", "--signing-key-file"] outcome []
        it "a fresh bundle path alone, with the payer's payment-key address, is not refused for want of a key and reaches the provider" $
            runWith runner (\d -> pure bare{givenBundle = Just (d </> "out.bundle")}) $ \outcome _ -> do
                ("key-source-neither" `isInfixOf` outcomeErr outcome) `shouldBe` False
                length (outcomeReached outcome) `shouldBe` 1
        it "the payer's address is chosen by Singular's rule: an address that pays a script is refused with Singular's words" $ do
            let singularsWords = either id (const "") (signerAddress scriptAddress)
            (singularsWords /= "") `shouldBe` True
            -- the command's own decoder accepts it, which is why the rule must be Singular's
            isRight (decodePaymentAddress scriptAddress) `shouldBe` True
            runWith runner (\d -> pure bare{givenPayer = scriptAddress, givenBundle = Just (d </> "out.bundle")}) $ \outcome _ ->
                refusedBefore runner [singularsWords] outcome []
