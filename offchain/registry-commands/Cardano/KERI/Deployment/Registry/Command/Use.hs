{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Use
Description : Record a registry's state token in the settings file (#912)

@ckeri registry use@ and @ckeri registry deploy@ keep a registry's state token as the key @state-token@ of the settings file
that Singular's reader reads (@--config@, @SINGULAR_CONFIG@, else @singular.json@ in the working directory), so that the
commands after them need no @--state-token@. The file's other keys stay, and it is written whole or not at all. A file that
names another registry, under @state-token@ or @registry@, is not changed without @--replace@.
-}
module Cardano.KERI.Deployment.Registry.Command.Use (
    RegistryUseSettings (..),
    runRegistryUse,
    Recording (..),
    recordStateToken,
    recordingSaid,
    recordCommand,
    shellWord,
) where

import Cardano.KERI.Deployment.Registry.Write (errorsAreATerminal, finishCommand, say)
import Control.Exception (IOException, bracketOnError, try)
import Control.Monad (when)
import Data.Aeson (Object, Value (..), eitherDecodeStrict, toJSON)
import Data.Aeson.Encode.Pretty (encodePretty)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Text qualified as T
import Singular.CLI.Failure (failWithFields)
import Singular.CLI.Live (receipt)
import Singular.CLI.Options (defaultConfigFile)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Address (parseRegistryAddress)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import System.Directory (Permissions (writable), canonicalizePath, copyPermissions, doesFileExist, getPermissions, removeFile, renameFile)
import System.FilePath (takeDirectory, takeFileName)
import System.IO (hClose, openTempFileWithDefaultPermissions, stderr)
import System.IO.Error (ioeGetErrorString, isDoesNotExistError)

-- | The settings of @ckeri registry use@.
data RegistryUseSettings = RegistryUseSettings
    { ruStateToken :: !Asset
    , ruSettingsFile :: !FilePath
    , ruReplace :: !Bool
    }
    deriving stock (Show, Eq)

-- | What recording a state token in a settings file came to.
data Recording
    = -- | the file now names the registry
      Recorded
    | -- | it already named it: nothing was written
      AlreadyThere
    | -- | it names another registry, under this key and with this value, and was not changed
      Another !T.Text !T.Text
    | -- | it could not take the state token, and was not changed: why
      Unusable !String
    deriving stock (Show, Eq)

{- | Keep the state token in the settings file, replacing another registry's name only when asked. Nothing that goes wrong with the
file is raised: it is answered.
-}
recordStateToken :: Bool -> FilePath -> Asset -> IO Recording
recordStateToken replace file token =
    try @IOException attempt >>= \case
        Right recording -> pure recording
        Left failure -> pure (Unusable ("cannot be written: " <> ioeGetErrorString failure))
  where
    attempt =
        readSettings file >>= \case
            Left why -> pure (Unusable why)
            Right keys -> do
                let named = [(key, value) | key <- ["state-token", "registry"], Just value <- [KeyMap.lookup (Key.fromText key) keys], value /= Null, value /= String ""]
                    others = [(key, value) | (key, value) <- named, tokenNamed key value /= Just token]
                case others of
                    (key, value) : _ | not replace -> pure (Another key (shown value))
                    [] | not (null named) -> pure AlreadyThere
                    _ -> do
                        let kept = foldr (KeyMap.delete . Key.fromText . fst) keys others
                        writeSettings file (KeyMap.insert "state-token" (toJSON (renderStateToken token)) kept)
    -- the registry a key of the file names, when it can be read
    tokenNamed key = \case
        String text
            | key == "state-token" -> either (const Nothing) Just (parseStateToken text)
            | otherwise -> either (const Nothing) (Just . snd) (parseRegistryAddress text)
        _ -> Nothing
    shown = \case
        String text -> text
        other -> T.pack (show other)

-- | The keys of the settings file: none when there is no file.
readSettings :: FilePath -> IO (Either String Object)
readSettings file =
    try @IOException (BS.readFile file) >>= \case
        Left failure
            | isDoesNotExistError failure -> pure (Right KeyMap.empty)
            | otherwise -> pure (Left ("cannot be read: " <> ioeGetErrorString failure))
        Right bytes -> pure $ case eitherDecodeStrict bytes of
            Right (Object keys) -> Right keys
            _ -> Left "does not hold one JSON object"

{- | Write the file whole or not at all: beside it under a new name, then renamed over it. A link is followed to the file it names,
whose permissions are kept, and a file marked read-only is left.
-}
writeSettings :: FilePath -> Object -> IO Recording
writeSettings file keys = do
    there <- doesFileExist file
    target <- if there then canonicalizePath file else pure file
    allowed <- if there then writable <$> getPermissions target else pure True
    if not allowed
        then pure (Unusable "cannot be written: it is read-only")
        else do
            bracketOnError
                (openTempFileWithDefaultPermissions (takeDirectory target) (takeFileName target <> ".new"))
                (\(made, handle) -> hClose handle >> removeFile made)
                $ \(made, handle) -> do
                    BL.hPut handle (encodePretty (Object keys) <> "\n")
                    hClose handle
                    when there (copyPermissions target made)
                    renameFile made target
            pure Recorded

{- | What is said of a recording, and the fields a receipt carries when the file was not written: why, and the line that records
the state token.
-}
recordingSaid :: FilePath -> Asset -> Recording -> ([String], [(T.Text, Value)])
recordingSaid file token = \case
    Recorded -> (["state token recorded in " <> file], [])
    AlreadyThere -> ([file <> " already names this registry; nothing written"], [])
    Another key value ->
        notRecorded
            (file <> " names another registry (" <> T.unpack key <> " " <> T.unpack value <> "); it was not replaced")
            "to record this one instead, run: "
            (recordCommand file True token)
    Unusable why ->
        notRecorded (file <> " " <> why <> "; the state token was not recorded") "once that is put right, run: " (recordCommand file False token)
  where
    notRecorded why lead line = ([why, lead <> line], [("notRecorded", toJSON why), ("recordCommand", toJSON line)])

-- | The @ckeri registry use@ line that records a state token in this file.
recordCommand :: FilePath -> Bool -> Asset -> String
recordCommand file replace token =
    unwords . map shellWord $
        ["ckeri", "registry", "use", "--state-token", T.unpack (renderStateToken token)]
            <> concat [["--config", file] | file /= defaultConfigFile]
            <> ["--replace" | replace]

-- | A word as a shell reads it back: as it is when nothing in it is special, quoted otherwise.
shellWord :: String -> String
shellWord word
    | not (null word), all plain word = word
    | otherwise = "'" <> concatMap quoted word <> "'"
  where
    plain c = isAsciiLower c || isAsciiUpper c || isDigit c || c `elem` ("-_./:=@%+," :: String)
    quoted '\'' = "'\\''"
    quoted c = [c]

-- | @ckeri registry use@: no chain is read and nothing is signed.
runRegistryUse :: RegistryUseSettings -> IO ()
runRegistryUse settings = finishCommand noTraceRequest "registry use" $ \_ -> do
    let file = ruSettingsFile settings
        token = ruStateToken settings
    recording <- recordStateToken (ruReplace settings) file token
    let (said, fields) = recordingSaid file token recording
    case recording of
        Recorded -> done True said
        AlreadyThere -> done False said
        _ -> failWithFields ClientRefusal (unlines said) fields
  where
    done written said = do
        terminal <- errorsAreATerminal
        when terminal $ mapM_ (say stderr) said
        pure . receipt "registry use" Success $
            [ ("stateToken", toJSON (renderStateToken (ruStateToken settings)))
            , ("settingsFile", toJSON (ruSettingsFile settings))
            , ("written", toJSON written)
            ]
