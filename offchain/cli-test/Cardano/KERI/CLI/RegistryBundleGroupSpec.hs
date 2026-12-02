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
import Data.List (isInfixOf)
import Data.List.NonEmpty (NonEmpty)
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Error (ParseError)
import OptEnvConf.Run (runParserOn)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe)

-- | What a command's settings hold of its key: the key file, the vault and the descriptor.
type KeyFields = (Maybe FilePath, Maybe FilePath, Maybe Int)

data Command = Command
    { commandVerb :: String
    , commandOptions :: [(String, String)]
    -- ^ every option the command needs, none of them a key option
    , commandKey :: Instructions -> Maybe KeyFields
    , commandShown :: Instructions -> Maybe String
    -- ^ the settings as they show, to find a value in them
    }

commands :: [Command]
commands =
    [ Command "deploy" (common <> terms) deployKey deployShown
    , Command "register" (common <> files <> [("--kli-export", "export.cesr")]) registerKey registerShown
    , Command "advance" (common <> files <> [("--aid", "Dexample"), ("--rotation-export", "rotation.cesr")]) advanceKey advanceShown
    , Command "fold" (common <> files <> [("--request", request), ("--snapshot", "snapshot.json")]) foldKey foldShown
    , Command "return" (common <> files <> [("--request", request)]) returnKey returnShown
    ]
  where
    deployKey = \case RegistryDeploy s -> Just (rdSigningKeyFile s, rdVault s, rdPassphraseFd s); _ -> Nothing
    deployShown = \case RegistryDeploy s -> Just (show s); _ -> Nothing
    registerKey = \case RegistryRegister s -> Just (rgSigningKeyFile s, rgVault s, rgPassphraseFd s); _ -> Nothing
    registerShown = \case RegistryRegister s -> Just (show s); _ -> Nothing
    advanceKey = \case RegistryAdvance s -> Just (raSigningKeyFile s, raVault s, raPassphraseFd s); _ -> Nothing
    advanceShown = \case RegistryAdvance s -> Just (show s); _ -> Nothing
    foldKey = \case RegistryFold s -> Just (rfSigningKeyFile s, rfVault s, rfPassphraseFd s); _ -> Nothing
    foldShown = \case RegistryFold s -> Just (show s); _ -> Nothing
    returnKey = \case RegistryReturn s -> Just (rnSigningKeyFile s, rnVault s, rnPassphraseFd s); _ -> Nothing
    returnShown = \case RegistryReturn s -> Just (show s); _ -> Nothing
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
parseWith args =
    runParserOn
        allCapabilities
        Nothing
        (Opt.settingsParser :: Opt.Parser Instructions)
        (parseArgs args)
        (EnvMap.parse [])
        Nothing

-- | The instructions a command line gives, or the reason it is not parsed.
instructionsOf :: Command -> [(String, String)] -> IO Instructions
instructionsOf command extra =
    parseWith (["registry", commandVerb command] <> argumentsOf (commandOptions command <> extra)) >>= \case
        Right instructions -> pure instructions
        Left errors -> fail ("not parsed: " <> show errors)

spec :: Spec
spec = describe "#621 the registry commands write an unsigned bundle" $
    forM_ commands $ \command -> describe ("registry " <> commandVerb command) $ do
        it "takes --bundle FILE beside no key at all, and holds the file in its settings" $ do
            instructions <- instructionsOf command [("--bundle", "deploy.bundle")]
            commandKey command instructions `shouldBe` Just (Nothing, Nothing, Nothing)
            case commandShown command instructions of
                Just shown
                    | "deploy.bundle" `isInfixOf` shown -> pure ()
                    | otherwise -> expectationFailure ("the settings do not hold the bundle file: " <> shown)
                Nothing -> expectationFailure "the arguments were taken for another command"
        it "does not decide the key source at parse time: a vault given beside the bundle is a setting the command refuses by name" $ do
            instructions <- instructionsOf command [("--bundle", "deploy.bundle"), ("--vault", "wallet.vault"), ("--passphrase-fd", "3")]
            commandKey command instructions `shouldBe` Just (Nothing, Just "wallet.vault", Just 3)
        it "does not decide it with a key file beside the bundle either" $ do
            instructions <- instructionsOf command [("--bundle", "deploy.bundle"), ("--signing-key-file", "payment.skey")]
            commandKey command instructions `shouldBe` Just (Just "payment.skey", Nothing, Nothing)
