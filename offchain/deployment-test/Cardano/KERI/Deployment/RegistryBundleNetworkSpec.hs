{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBundleNetworkSpec
Description : The test-network rule is one rule for every key source, at its own enforcement point

A signer's address is chosen by Singular's rule ('Singular.CLI.FlagGroup.signerAddress'): a payment
key passes, whatever its network. The network agreement is not a selection rule. ckeri's existing
restriction to a test network stays where it is today, in the provider opener, which reads the funding
address through 'decodePaymentAddress' before anything is built or written, and it is the same
refusal whatever the key source is: @--vault@, @--signing-key-file@ or @--bundle@.

Each command is run whole, at its shipped entry (its own provider openers, not a scripted one), with
a real blueprint, a main-network payment-key address as the payer and a node socket that does not
exist: a refusal at the address ends the command before the socket is touched. The three sources are
run in turn and what each printed is compared with the others and with the words
'decodePaymentAddress' gives. The vault and key-file runs are baselines of today; the bundle run is
the successor test.
-}
module Cardano.KERI.Deployment.RegistryBundleNetworkSpec (spec) where

import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.RegistryBookingChain (newWorld)
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryCommand
import Cardano.KERI.Deployment.RegistryProvider (ProviderChoice (..))
import Cardano.KERI.Deployment.RegistryVaultSpec (
    descriptorHolding,
    developmentMagic,
    envelopeOf,
    keyA,
    rightPassphrase,
    runCaptured,
    sealed,
    vaultFileIn,
    withBooking,
 )
import Data.Aeson (encode)
import Data.ByteString.Lazy qualified as BL
import Data.Either (isLeft, isRight)
import Data.List (isInfixOf)
import Data.Text (Text)
import Singular.CLI.FlagGroup (signerAddress)
import Singular.CLI.Passphrase (passphraseVariable)
import System.Directory (listDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec
import Control.Exception (bracket)

-- | A main-network payment-key address (the CIP-19 enterprise example).
mainnetPaymentKeyAddress :: Text
mainnetPaymentKeyAddress = "addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8"

data Source = ViaBundle | ViaVault | ViaKeyFile
    deriving stock (Eq, Show, Enum, Bounded)

-- | What a command printed, and what it left in its working directory.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranLeft :: [FilePath]
    }
    deriving stock (Eq, Show)

-- | The key-source options a source gives, made in the directory: the vault and the key file are real ones.
optionsOf :: Source -> FilePath -> IO (Maybe FilePath, Maybe FilePath, Maybe Int, Maybe FilePath)
optionsOf source directory = case source of
    ViaBundle -> pure (Nothing, Nothing, Nothing, Just (directory </> "out.bundle"))
    ViaKeyFile -> do
        let path = directory </> "payment.skey"
        BL.writeFile path (encode (envelopeOf keyA))
        pure (Just path, Nothing, Nothing, Nothing)
    ViaVault -> do
        bytes <- sealed rightPassphrase keyA
        vault <- vaultFileIn directory bytes
        descriptor <- descriptorHolding rightPassphrase
        pure (Nothing, Just vault, Just descriptor, Nothing)

withVariableUnset :: String -> IO a -> IO a
withVariableUnset name action =
    bracket (lookupEnv name <* unsetEnv name) (maybe (unsetEnv name) (setEnv name)) (const action)

deployRan :: Source -> IO Ran
deployRan source = withSystemTempDirectory "registry-network" $ \root -> do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    (file, vault, descriptor, bundle) <- optionsOf source root
    (code, out, err) <-
        withVariableUnset passphraseVariable . withCurrentDirectory root . runCaptured $
            runRegistryDeploy
                RegistryDeploySettings
                    { rdNetworkMagic = developmentMagic
                    , rdBlueprint = blueprint
                    , rdProvider = ProviderChoice (Just (root </> "no-node.socket")) Nothing Nothing Nothing
                    , rdFundingAddress = mainnetPaymentKeyAddress
                    , rdSigningKeyFile = file
                    , rdVault = vault
                    , rdPassphraseFd = descriptor
                    , rdBundle = bundle
                    , rdTimeoutSeconds = 5
                    , rdReferenceLovelace = Nothing
                    , rdReleaseIdentityOut = root </> "identity.json"
                    , rdReferenceRecordOut = root </> "references.json"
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
    Ran code out err . filter (`notElem` ["payment.skey", "wallet.vault"]) <$> listDirectory root

registerRan :: Source -> IO Ran
registerRan source = do
    world <- newWorld 1_000
    withBooking world $ \work settings -> do
        (file, vault, descriptor, bundle) <- optionsOf source work
        listedBefore <- listDirectory work
        (code, out, err) <-
            withVariableUnset passphraseVariable . withCurrentDirectory work . runCaptured $
                runRegistryRegister
                    settings
                        { rgFundingAddress = mainnetPaymentKeyAddress
                        , rgProvider = ProviderChoice (Just (work </> "no-node.socket")) Nothing Nothing Nothing
                        , rgSigningKeyFile = file
                        , rgVault = vault
                        , rgPassphraseFd = descriptor
                        , rgBundle = bundle
                        }
        listedAfter <- listDirectory work
        pure (Ran code out err (filter (`notElem` ("payment.skey" : "wallet.vault" : listedBefore)) listedAfter))

spec :: Spec
spec = describe "the test-network rule is one rule for every key source" $ do
    it "Singular's selection rule passes a main-network payment key that ckeri's own rule refuses" $ do
        isRight (signerAddress mainnetPaymentKeyAddress) `shouldBe` True
        isLeft (decodePaymentAddress mainnetPaymentKeyAddress) `shouldBe` True
    forM_' [("registry deploy", deployRan), ("registry register", registerRan)] $ \(name, ran) ->
        describe name $ do
            let existing = either id (const "") (decodePaymentAddress mainnetPaymentKeyAddress)
                refusedAsExisting source outcome = do
                    (source, ranCode outcome) `shouldBe` (source, ExitFailure 1)
                    (source, existing `isInfixOf` (ranOut outcome <> ranErr outcome)) `shouldBe` (source, True)
                    (source, ranLeft outcome) `shouldBe` (source, [])
            it "baseline of today: the vault and the key file are refused with the existing public refusal, the same, creating nothing" $ do
                viaVault <- ran ViaVault
                viaKeyFile <- ran ViaKeyFile
                refusedAsExisting ViaVault viaVault
                refusedAsExisting ViaKeyFile viaKeyFile
                (ranCode viaVault, ranOut viaVault, ranErr viaVault) `shouldBe` (ranCode viaKeyFile, ranOut viaKeyFile, ranErr viaKeyFile)
            it "successor: the bundle is refused with the same refusal, before any body is built or bundle written" $ do
                viaBundle <- ran ViaBundle
                refusedAsExisting ViaBundle viaBundle
            it "successor: what the bundle printed is what the vault printed" $ do
                viaBundle <- ran ViaBundle
                viaVault <- ran ViaVault
                (ranCode viaBundle, ranOut viaBundle, ranErr viaBundle) `shouldBe` (ranCode viaVault, ranOut viaVault, ranErr viaVault)
  where
    forM_' xs f = mapM_ f xs
