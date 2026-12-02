{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI.RegistryBundleGroupSpec
Description : The registry commands write an unsigned bundle, as Singular's writes do (#621)

The production 'Instructions' parser is run with no environment and no
configuration file. Each of @registry deploy@, @register@, @advance@, @fold@ and
@return@ takes @--bundle FILE@: the file Singular's bundle format is written to,
for @singular wallet sign@ and @singular submit@. It is a key source beside
@--vault@ and @--signing-key-file@, so a command line may carry it with either, or
with neither: the choice among them is made when the command runs, as the vault's
is, and the key fields the settings hold stay as they were.
-}
module Cardano.KERI.CLI.RegistryBundleGroupSpec (spec) where

import Cardano.KERI.CLI (Instructions (..))
import Cardano.KERI.Deployment.RegistryBookingCommand (
    RegistryAdvanceSettings (..),
    RegistryFoldSettings (..),
    RegistryRegisterSettings (..),
    RegistryReturnSettings (..),
 )
import Cardano.KERI.Deployment.RegistryCommand (RegistryDeploySettings (..))
import Control.Monad (forM_)
import Data.List.NonEmpty (NonEmpty)
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Error (ParseError)
import OptEnvConf.Run (runParserOn)
import Test.Hspec (Spec, describe, it, shouldBe)

-- | What a command's settings hold of its key: the key file, the vault and the descriptor.
type KeyFields = (Maybe FilePath, Maybe FilePath, Maybe Int)

data Command = Command
    { commandVerb :: String
    , commandOptions :: [(String, String)]
    -- ^ every option the command needs, none of them a key option
    , commandFields :: Instructions -> Maybe (Maybe FilePath, KeyFields)
    -- ^ the bundle file and the key fields the settings hold, read through the settings' own fields
    }

commands :: [Command]
commands =
    [ Command "deploy" (common <> terms) deployFields
    , Command "register" (common <> files <> [("--kli-export", "export.cesr")]) registerFields
    , Command "advance" (common <> files <> [("--aid", "Dexample"), ("--rotation-export", "rotation.cesr")]) advanceFields
    , Command "fold" (common <> files <> [("--request", request), ("--snapshot", "snapshot.json")]) foldFields
    , Command "return" (common <> files <> [("--request", request)]) returnFields
    ]
  where
    deployFields = \case RegistryDeploy s -> Just (rdBundle s, (rdSigningKeyFile s, rdVault s, rdPassphraseFd s)); _ -> Nothing
    registerFields = \case RegistryRegister s -> Just (rgBundle s, (rgSigningKeyFile s, rgVault s, rgPassphraseFd s)); _ -> Nothing
    advanceFields = \case RegistryAdvance s -> Just (raBundle s, (raSigningKeyFile s, raVault s, raPassphraseFd s)); _ -> Nothing
    foldFields = \case RegistryFold s -> Just (rfBundle s, (rfSigningKeyFile s, rfVault s, rfPassphraseFd s)); _ -> Nothing
    returnFields = \case RegistryReturn s -> Just (rnBundle s, (rnSigningKeyFile s, rnVault s, rnPassphraseFd s)); _ -> Nothing
    request = "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3"
    common =
        [ ("--network-magic", "42")
        , ("--blueprint", "plutus.json")
        , ("--node-socket", "node.socket")
        , ("--funding-address", "addr_test1qexample")
        , ("--timeout-seconds", "77")
        ]
    files = [("--release-identity", "identity.json"), ("--reference-record", "references.json")]
    terms =
        [ ("--registration-cost", "1000001")
        , ("--minimum-tip", "500002")
        , ("--process-time", "90003")
        , ("--booking-width", "5004")
        , ("--deposit", "1000000005")
        , ("--freeze-bond", "5000006")
        , ("--premium", "2000007")
        , ("--minimum-ada", "2000008")
        , ("--termination-carrier", "1500009")
        ]

argumentsOf :: [(String, String)] -> [String]
argumentsOf options = concat [[name, value] | (name, value) <- options]

parseWith :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseWith = parseWithEnvironment []

parseWithEnvironment :: [(String, String)] -> [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseWithEnvironment environment args =
    runParserOn
        allCapabilities
        Nothing
        (Opt.settingsParser :: Opt.Parser Instructions)
        (parseArgs args)
        (EnvMap.parse environment)
        Nothing

-- | The instructions a command line gives, or the reason it is not parsed.
instructionsOf :: Command -> [(String, String)] -> IO Instructions
instructionsOf command extra =
    parseWith (["registry", commandVerb command] <> argumentsOf (commandOptions command <> extra)) >>= \case
        Right instructions -> pure instructions
        Left errors -> fail ("not parsed: " <> show errors)

-- | The bundle file a command line names: one per command, so that no command can pass by another's.
bundleOf :: Command -> FilePath
bundleOf command = commandVerb command <> ".bundle"

-- | The bundle file and the key fields the settings of a command line hold, or the reason it is not parsed.
fieldsOf :: Command -> [(String, String)] -> IO (Maybe (Maybe FilePath, KeyFields))
fieldsOf command extra = commandFields command <$> instructionsOf command extra

spec :: Spec
spec = describe "#621 the registry commands write an unsigned bundle" $
    forM_ commands $ \command -> describe ("registry " <> commandVerb command) $ do
        let bundle = ("--bundle", bundleOf command)
        it "takes --bundle FILE beside no key at all, and holds exactly that file and no key" $
            fieldsOf command [bundle]
                >>= (`shouldBe` Just (Just (bundleOf command), (Nothing, Nothing, Nothing)))
        it "holds no bundle when none is given, as before" $
            fieldsOf command [("--vault", "wallet.vault"), ("--passphrase-fd", "3")]
                >>= (`shouldBe` Just (Nothing, (Nothing, Just "wallet.vault", Just 3)))
        it "does not decide the key source at parse time: a vault beside the bundle keeps both" $
            fieldsOf command [bundle, ("--vault", "wallet.vault"), ("--passphrase-fd", "3")]
                >>= (`shouldBe` Just (Just (bundleOf command), (Nothing, Just "wallet.vault", Just 3)))
        it "does not decide it with a key file beside the bundle either: both are kept" $
            fieldsOf command [bundle, ("--signing-key-file", "payment.skey")]
                >>= (`shouldBe` Just (Just (bundleOf command), (Just "payment.skey", Nothing, Nothing)))
        it "keeps a passphrase descriptor beside the bundle alone, for the command to refuse by name" $
            fieldsOf command [bundle, ("--passphrase-fd", "3")]
                >>= (`shouldBe` Just (Just (bundleOf command), (Nothing, Nothing, Just 3)))
        it "takes the bundle from no environment variable" $ do
            result <-
                parseWithEnvironment
                    [("CKERI_BUNDLE", "from-environment.bundle")]
                    (["registry", commandVerb command] <> argumentsOf (commandOptions command))
            case result of
                Right instructions -> commandFields command instructions `shouldBe` Just (Nothing, (Nothing, Nothing, Nothing))
                Left errors -> fail ("not parsed: " <> show errors)
