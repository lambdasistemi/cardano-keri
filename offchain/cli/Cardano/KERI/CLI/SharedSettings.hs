{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI.SharedSettings
Description : checkpoint and status read the settings the registry commands read (#661)

The five registry commands read their standing settings through Singular's reader: the flag on the line, then the @SINGULAR_*@ variable, then the flat
JSON file (@--config@, @SINGULAR_CONFIG@, or @singular.json@ in the working directory). @ckeri checkpoint@ and @ckeri status@ read theirs with
opt-env-conf, which knows none of that. This module gives them the same reading without a reader of its own: the line is read by "Singular.CLI.Command"
over the registry commands' program with the two read commands declared beside them, so the same keys of the file are good for all seven; the settings
the variables and the file give are added to the line as flags, and the line that results is read by opt-env-conf exactly as it was, so that its help,
its refusals, its YAML file and its @CKERI_@ variables are untouched. A line that names a registry has the blueprint fall back to @CKERI_BLUEPRINT@, as for the registry commands; the packaged command always sets that variable, so a line that names none is refused by the command.

The network and the provider are the shared wallet settings, read here as Singular reads them: the flags of the line, the @CWT_@ variables and the wallet configuration file, and given to opt-env-conf as flags. The names ckeri read them from before, the variables @CKERI_KOIOS_URL@ and its neighbours and the keys of its own configuration file, are refused by name.
-}
module Cardano.KERI.CLI.SharedSettings (
    sharedSettingsArgs,
    readCommands,
    readFlagNames,
    retiredConfigurationKeys,
    retiredKeyOfFile,
) where

import Cardano.KERI.Deployment.Registry.Command.Line (ckeriBinary, ckeriProgram, settingsNameRefusal)
import Control.Exception (IOException, try)
import Data.Aeson (Value (..))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Either (isRight)
import Data.List (isInfixOf, isPrefixOf, stripPrefix)
import Data.Maybe (listToMaybe)
import Data.Yaml qualified as Yaml
import Singular.CLI.Command (CLIError (..), InvocationBinary (..), loadInvocationSourcesFor, readInvocationFrom)
import Singular.CLI.Declared (blueprint, nodeShape, registryShape)
import Singular.CLI.Options (Flag (..), Leaf (..), Node (..), Program (..), Raw (..), Shape (..), shapeFlags, valued)
import Singular.CLI.Sources (noSources)

-- | The two commands this module reads for, by name.
readCommands :: [String]
readCommands = ["checkpoint", "status"]

{- | The flags the two read commands own beyond Singular's shared settings, as opt-env-conf spells them; the YAML file's flag is among them, so that the
reading lets it through to opt-env-conf.
-}
ownFlags :: [String]
ownFlags =
    [ "--aid"
    , "--qualified-export"
    , "--config-file"
    ]

-- | The registry commands' program with the two read commands declared beside them, with the same shared settings.
readProgram :: Program
readProgram = ckeriProgram{programNodes = programNodes ckeriProgram <> map (Runs . leaf) readCommands}
  where
    leaf name =
        Leaf
            { leafName = name
            , leafSummary = "Read the registry"
            , leafDescription = []
            , leafShape = readShape
            , leafWord = Nothing
            , leafEnvironment = []
            , leafExamples = []
            , leafNotes = []
            }

-- | What either read command takes.
readShape :: Shape
readShape = Each ([nodeShape, registryShape, Takes blueprint] <> map (\flag -> Takes (valued flag "VALUE" "")) ownFlags)

-- | Every flag @checkpoint@ and @status@ take, by the declaration their line is read with.
readFlagNames :: [String]
readFlagNames = map flagName (shapeFlags readShape)

-- | The binary the read commands are read as: the registry binary with the read commands' own flags, and the same retired variables.
readBinary :: InvocationBinary
readBinary = ckeriBinary{binaryProgram = readProgram, binaryValued = binaryValued ckeriBinary <> ownFlags}

{- | The arguments opt-env-conf reads for a line of @checkpoint@ or @status@: the line, without Singular's @--config@, and with the settings the
environment and the file give added as flags where the line has none, in Singular's order, and, for a line that names a registry, the blueprint from @CKERI_BLUEPRINT@ last. Any other line,
a request for help or the version, and a line that opt-env-conf is the one to refuse, come back as they are. A file that cannot be used, a passphrase in
it and a setting that conflicts are refused here, in Singular's words.
-}
sharedSettingsArgs :: [(String, String)] -> [String] -> IO (Either CLIError [String])
sharedSettingsArgs environment args
    | any (`elem` ["--help", "--version", "-h"]) args = pure (Right args)
    | otherwise = do
        -- a settings file named by an address is refused before any file is read, the older configuration file among them
        named <- if isReadLine environment args then settingsNameRefusal environment args else pure Nothing
        refused <- maybe (maybe (pure Nothing) retiredKeyOfFile (configFileOf environment args)) (pure . Just) named
        maybe (readShared environment args) (pure . Left) refused

{- | Whether a line is one of @checkpoint@ or @status@. The command is found first, over no sources: a line of another command is none of this module's
business, whatever the file and the variables hold.
-}
isReadLine :: [(String, String)] -> [String] -> Bool
isReadLine environment = isRight . readInvocationFrom readBinary{binaryRetiredEnvironment = []} decideRead (const False) (noSources environment)

decideRead :: Raw -> Either CLIError ([String], [(String, Maybe String)])
decideRead (Raw ws flags)
    | ws `elem` map pure readCommands = Right (ws, flags)
    | otherwise = Left (UnknownCommand ws)

readShared :: [(String, String)] -> [String] -> IO (Either CLIError [String])
readShared environment args
    | not (isReadLine environment args) = pure (Right args)
    | otherwise = do
        sources <- loadInvocationSourcesFor readBinary environment args
        pure $ case readInvocationFrom readBinary decideRead (const False) sources args of
            Right ((_, filled), _) -> Right (rebuilt filled)
            Left (UnknownCommand _) -> Right args
            Left (BadValue _ why) | notOurs why -> Right args
            Left err -> Left err
  where
    notOurs why = "is not a flag" `isInfixOf` why || why == "needs a value"
    typed = [takeWhile (/= '=') arg | arg <- args, "--" `isPrefixOf` arg]
    namesRegistry filled = any (`elem` (typed <> map fst filled)) ["--state-token", "--registry"]
    rebuilt filled =
        withoutConfig args
            <> concat [[flag] <> maybe [] pure value | (flag, value) <- filled, flag `notElem` typed, flag `notElem` ["--config", "--wallet-config"]]
            <> concat [["--blueprint", path] | namesRegistry filled, "--blueprint" `notElem` (typed <> map fst filled), Just path <- [lookup "CKERI_BLUEPRINT" environment], not (null path)]
    withoutConfig = \case
        flag : _ : rest | flag `elem` ["--config", "--wallet-config"] -> withoutConfig rest
        arg : rest | any (`isPrefixOf` arg) ["--config=", "--wallet-config="] -> withoutConfig rest
        arg : rest -> arg : withoutConfig rest
        [] -> []

{- | The keys ckeri's own configuration file used to carry for the network and the provider, each with the shared wallet setting that replaces it. The shared settings took them over, so a file
that still names one is refused by name.
-}
retiredConfigurationKeys :: [(String, String)]
retiredConfigurationKeys =
    [ ("koios-url", "koios-url in the wallet configuration file, or CWT_KOIOS_URL")
    , ("koios-token-file", "koios-token-file in the wallet configuration file, or CWT_KOIOS_TOKEN_FILE")
    , ("network-magic", "network-magic in the wallet configuration file, or CWT_NETWORK_MAGIC")
    , ("network-time", "network-time in the wallet configuration file, or CWT_NETWORK_TIME")
    , ("vault", "signing-key-vault in the wallet configuration file, or CWT_SIGNING_KEY_VAULT")
    , ("wallet-skey", "signing-key in the wallet configuration file, or CWT_SIGNING_KEY")
    ]

-- | The ckeri configuration file a line names: the flag @--config-file@, then the variable @CKERI_CONFIG_FILE@.
configFileOf :: [(String, String)] -> [String] -> Maybe FilePath
configFileOf environment args = case [value | (flag, value) <- zip args (drop 1 args), flag == "--config-file"] <> [value | arg <- args, Just value <- [stripPrefix "--config-file=" arg]] of
    path : _ -> Just path
    [] -> lookup "CKERI_CONFIG_FILE" environment

{- | The refusal of a configuration file that still names a retired key, by name: the file is parsed as YAML, the parser the configuration reader of opt-env-conf
uses, and every key of every mapping in it, at any depth and in any spelling (a block key, a quoted key, a key inside a flow mapping), is compared with the retired ones.
A file that does not parse or cannot be read is not this check's to refuse: opt-env-conf refuses it, in its own words, when it reads the line.
-}
retiredKeyOfFile :: FilePath -> IO (Maybe CLIError)
retiredKeyOfFile path = do
    parsed <- try (Yaml.decodeFileEither path) :: IO (Either IOException (Either Yaml.ParseException Value))
    pure $ case parsed of
        Right (Right value) ->
            listToMaybe
                [ ConfigRefused ("the configuration file " <> path <> " names " <> key <> ", which was removed from it: the network, the provider and the signer are shared wallet settings, set " <> replacement)
                | (key, replacement) <- retiredConfigurationKeys
                , key `elem` keysOf value
                ]
        _ -> Nothing

-- | Every key of every mapping in a YAML value, at any depth.
keysOf :: Value -> [String]
keysOf = \case
    Object mapping -> [Key.toString key | key <- KeyMap.keys mapping] <> concatMap keysOf (KeyMap.elems mapping)
    Array items -> concatMap keysOf items
    _ -> []
