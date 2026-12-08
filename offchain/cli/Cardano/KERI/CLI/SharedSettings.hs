{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI.SharedSettings
Description : checkpoint and status read the settings the registry commands read (#661)

The five registry commands read their standing settings through Singular's reader: the flag on the line, then the @SINGULAR_*@ variable, then the flat
JSON file (@--config@, @SINGULAR_CONFIG@, or @singular.json@ in the working directory). @ckeri checkpoint@ and @ckeri status@ read theirs with
opt-env-conf, which knows none of that. This module gives them the same reading without a reader of its own: the line is read by "Singular.CLI.Command"
over the registry commands' program with the two read commands declared beside them, so the same keys of the file are good for all seven; the settings
the variables and the file give are added to the line as flags, and the line that results is read by opt-env-conf exactly as it was, so that its help,
its refusals, its YAML file and its @CKERI_@ variables are untouched. A line that names a registry has the blueprint fall back to @CKERI_BLUEPRINT@, as for the registry commands; the packaged command always sets that variable, so a line that names none (a read of the first deployment) is left alone.

The old sources keep a place below Singular's: a value the YAML file or a @CKERI_@ variable gave is replaced by one that a @SINGULAR_*@ variable or
the file of this reading gives, because that is a flag by the time opt-env-conf reads the line; a flag typed on the line is never replaced.
-}
module Cardano.KERI.CLI.SharedSettings (
    sharedSettingsArgs,
    readCommands,
) where

import Cardano.KERI.Deployment.Registry.Command.Line (ckeriBinary, ckeriProgram)
import Data.List (isInfixOf, isPrefixOf)
import Singular.CLI.Command (CLIError (..), InvocationBinary (..), loadInvocationSourcesFor, readInvocationFrom)
import Singular.CLI.Declared (blueprint, nodeShape, registryShape)
import Singular.CLI.Options (Leaf (..), Node (..), Program (..), Raw (..), Shape (..), valued)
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
    , "--backend"
    , "--endpoint"
    , "--store"
    , "--manifest"
    , "--board-manifest"
    , "--koios-token"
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
            , leafShape = Each ([nodeShape, registryShape, Takes blueprint] <> map (\flag -> Takes (valued flag "VALUE" "")) ownFlags)
            , leafWord = Nothing
            , leafEnvironment = []
            , leafExamples = []
            , leafNotes = []
            }

-- | The binary the read commands are read as: the registry binary with the read commands' own flags, and no retired variable (the old ones still work).
readBinary :: InvocationBinary
readBinary = ckeriBinary{binaryProgram = readProgram, binaryValued = binaryValued ckeriBinary <> ownFlags, binaryRetiredEnvironment = []}

{- | The arguments opt-env-conf reads for a line of @checkpoint@ or @status@: the line, without Singular's @--config@, and with the settings the
environment and the file give added as flags where the line has none, in Singular's order, and, for a line that names a registry, the blueprint from @CKERI_BLUEPRINT@ last. Any other line,
a request for help or the version, and a line that opt-env-conf is the one to refuse, come back as they are. A file that cannot be used, a passphrase in
it and a setting that conflicts are refused here, in Singular's words.
-}
sharedSettingsArgs :: [(String, String)] -> [String] -> IO (Either CLIError [String])
sharedSettingsArgs environment args
    | any (`elem` ["--help", "--version", "-h"]) args = pure (Right args)
    | otherwise = case readInvocationFrom readBinary decide (const False) (noSources environment) args of
        -- the command is found first, over no sources: a line of another command is none of this module's business, whatever the file and the variables hold
        Left _ -> pure (Right args)
        Right _ -> do
            sources <- loadInvocationSourcesFor readBinary environment args
            pure $ case readInvocationFrom readBinary decide (const False) sources args of
                Right ((_, filled), _) -> Right (rebuilt filled)
                Left (UnknownCommand _) -> Right args
                Left (BadValue _ why) | notOurs why -> Right args
                Left err -> Left err
  where
    notOurs why = "is not a flag" `isInfixOf` why || why == "needs a value"
    decide (Raw ws flags)
        | ws `elem` map pure readCommands = Right (ws, flags)
        | otherwise = Left (UnknownCommand ws)
    typed = [takeWhile (/= '=') arg | arg <- args, "--" `isPrefixOf` arg]
    namesRegistry filled = any (`elem` (typed <> map fst filled)) ["--state-token", "--registry"]
    rebuilt filled =
        withoutConfig args
            <> concat [[flag] <> maybe [] pure value | (flag, value) <- filled, flag `notElem` typed, flag /= "--config"]
            <> concat [["--blueprint", path] | namesRegistry filled, "--blueprint" `notElem` (typed <> map fst filled), Just path <- [lookup "CKERI_BLUEPRINT" environment], not (null path)]
    withoutConfig = \case
        "--config" : _ : rest -> withoutConfig rest
        arg : rest | "--config=" `isPrefixOf` arg -> withoutConfig rest
        arg : rest -> arg : withoutConfig rest
        [] -> []
