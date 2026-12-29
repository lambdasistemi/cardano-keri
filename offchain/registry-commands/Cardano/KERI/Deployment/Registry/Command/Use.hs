{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Use
Description : Record a registry's state token in the settings file (#912)

@ckeri registry use@ and @ckeri registry deploy@ keep a registry's state token as the key @state-token@ of the settings file
that Singular's reader reads (@--config@, @SINGULAR_CONFIG@, else @singular.json@ in the working directory), so that the
commands after them need no @--state-token@. The file's other keys stay, and it is written whole or not at all. A file that
names another registry, under @state-token@ or @registry@, is not changed without @--replace@. One ckeri at a time writes it,
as git writes its index: through a new file of one fixed name beside it. A name that is an address, or a link that leads to
one, is no settings file's: the line is refused before anything is read, so that nothing said later of the file can hold one.
-}
module Cardano.KERI.Deployment.Registry.Command.Use (
    RegistryUseSettings (..),
    runRegistryUse,
    Recording (..),
    recordStateToken,
    recordingSaid,
    recordCommand,
    shellWord,
    leadsToAddress,
) where

import Cardano.KERI.Deployment.Registry.Addresses (refusedAsAddress)
import Cardano.KERI.Deployment.Registry.Write (errorsAreATerminal, finishCommand, say)
import Control.Concurrent (threadDelay)
import Control.Exception (IOException, bracket, mask_, throwIO, try)
import Control.Monad (void, when)
import Data.Aeson (Object, Value (..), eitherDecodeStrict, toJSON)
import Data.Aeson.Encode.Pretty (encodePretty)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bits (complement)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Either (fromLeft, isRight)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.Text qualified as T
import Singular.CLI.Failure (failWithFields)
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Address (parseRegistryAddress)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import System.Directory (Permissions (writable), doesFileExist, getPermissions, getSymbolicLinkTarget, pathIsSymbolicLink, removeFile, renameFile)
import System.FilePath (takeDirectory, (</>))
import System.IO (Handle, hClose, stderr)
import System.IO.Error (ioeGetErrorString, isAlreadyExistsError, isDoesNotExistError)
import System.Posix.Files (fileMode, getFileStatus, intersectFileModes, setFileCreationMask, setFileMode)
import System.Posix.IO (OpenFileFlags (..), OpenMode (WriteOnly), defaultFileFlags, fdToHandle, openFd)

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
    | -- | another run is writing it, with the new file of this name, and it was not changed
      Held !FilePath
    deriving stock (Show, Eq)

{- | Keep the state token in the settings file, replacing another registry's name only when asked. Reading the file, deciding and
writing it are one step no other ckeri enters: the new file is made under one name beside the target before the target is read,
and whoever cannot make it has nothing to write. Nothing that goes wrong with the file is raised: it is answered.
-}
recordStateToken :: Bool -> FilePath -> Asset -> IO Recording
recordStateToken replace file token =
    try @IOException attempt >>= \case
        Right recording -> pure recording
        Left failure -> pure (Unusable ("cannot be written: " <> ioeGetErrorString failure))
  where
    attempt = do
        target <- linkedFile (40 :: Int) file
        let new = target <> ".ckeri-writing"
        claiming new $ \case
            HeldByAnother -> pure (Held new)
            Claimed handle ours ->
                decided target >>= \case
                    Left answer -> pure answer
                    Right keys -> save handle ours new target keys
            -- with no new file nothing can be written; what the file already says is still answered
            NotMade why -> fromLeft (Unusable why) <$> decided target

    -- what there is to say of the target without writing it, or the keys it is to hold
    decided :: FilePath -> IO (Either Recording Object)
    decided target =
        readSettings target >>= \case
            Left why -> pure (Left (Unusable why))
            Right keys -> do
                let named = [(key, value) | key <- ["state-token", "registry"], Just value <- [KeyMap.lookup (Key.fromText key) keys], value /= Null, value /= String ""]
                    others = [(key, value) | (key, value) <- named, tokenNamed key value /= Just token]
                there <- doesFileExist target
                allowed <- if there then writable <$> getPermissions target else pure True
                pure $ case others of
                    (key, value) : _ | not replace -> Left (Another key (shown value))
                    [] | not (null named) -> Left AlreadyThere
                    _
                        | not allowed -> Left (Unusable "cannot be written: it is read-only")
                        | otherwise ->
                            let kept = foldr (KeyMap.delete . Key.fromText . fst) keys others
                             in Right (KeyMap.insert "state-token" (toJSON (renderStateToken token)) kept)
    -- the registry a key of the file names, when it can be read
    tokenNamed key = \case
        String text
            | key == "state-token" -> either (const Nothing) Just (parseStateToken text)
            | otherwise -> either (const Nothing) (Just . snd) (parseRegistryAddress text)
        _ -> Nothing
    -- the file may hold anything: only a value that names a registry is repeated
    shown = \case
        String text
            | isRight (parseStateToken text) || isRight (parseRegistryAddress text) -> text
        _ -> "another value"

{- | The file a path names: itself, or the file at the end of its links, which need not be there yet. The links are kept, and the
file they name is the one written.
-}
linkedFile :: Int -> FilePath -> IO FilePath
linkedFile hops path =
    try @IOException (pathIsSymbolicLink path) >>= \case
        Left failure
            | isDoesNotExistError failure -> pure path
            | otherwise -> throwIO failure
        Right False -> pure path
        Right True
            | hops == 0 -> ioError (userError "its links lead back to one another")
            | otherwise -> getSymbolicLinkTarget path >>= linkedFile (hops - 1) . (takeDirectory path </>)

-- | Whether a path is a link that leads, by itself or through further links, to a name that is an address.
leadsToAddress :: FilePath -> IO Bool
leadsToAddress = follow (40 :: Int)
  where
    follow hops path =
        try @IOException (getSymbolicLinkTarget path) >>= \case
            Left _ -> pure False
            Right target ->
                -- the target is judged as a name given in the link's folder
                refusedAsAddress (takeDirectory path) target >>= \address ->
                    if address || hops == 0
                        then pure address
                        else follow (hops - 1) (takeDirectory path </> target)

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

-- | What came of making the new file beside the target.
data Claim
    = -- | made by this run: its handle, and whether the file of that name is still this run's to remove
      Claimed !Handle !(IORef Bool)
    | -- | another run has it, and kept it while this one waited
      HeldByAnother
    | -- | it could not be made: why
      NotMade !String

{- | The use of the new file: made only when no file has its name, readable and writable by its owner alone, and removed on every
way out on which it was not renamed over the target. A run that finds it made waits two seconds for it to go.
-}
claiming :: FilePath -> (Claim -> IO a) -> IO a
claiming new = bracket (claim (40 :: Int)) release
  where
    claim left =
        try @IOException (openFd new WriteOnly defaultFileFlags{exclusive = True, creat = Just 0o600}) >>= \case
            Right descriptor -> Claimed <$> fdToHandle descriptor <*> newIORef True
            Left failure
                | isAlreadyExistsError failure, left > 0 -> threadDelay 50_000 >> claim (left - 1)
                | isAlreadyExistsError failure -> pure HeldByAnother
                | isDoesNotExistError failure -> pure (NotMade "cannot be written: the folder it is in is not there")
                | otherwise -> pure (NotMade ("cannot be written: " <> ioeGetErrorString failure))
    release = \case
        Claimed handle ours -> do
            hClose handle
            mine <- readIORef ours
            when mine $ void (try @IOException (removeFile new))
        _ -> pure ()

{- | Write the new file, give it the target's mode, or with no target the mode an ordinary new file has, and rename it over the
target: the target is written whole or not at all.
-}
save :: Handle -> IORef Bool -> FilePath -> FilePath -> Object -> IO Recording
save handle ours new target keys = do
    there <- doesFileExist target
    BL.hPut handle (encodePretty (Object keys) <> "\n")
    hClose handle
    mode <- if there then fileMode <$> getFileStatus target else ordinaryMode
    setFileMode new (intersectFileModes 0o7777 mode)
    -- once renamed the name is free for another run, whose file this one must not remove
    mask_ (renameFile new target >> writeIORef ours False)
    pure Recorded
  where
    ordinaryMode = do
        mask <- mask_ $ do
            mask <- setFileCreationMask 0o077
            _ <- setFileCreationMask mask
            pure mask
        pure (intersectFileModes 0o666 (complement mask))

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
    Held new ->
        notRecorded
            ("another ckeri is writing " <> file <> "; if none runs, remove " <> new)
            "the state token was not recorded; then run: "
            (recordCommand file False token)
  where
    notRecorded why lead line = ([why, lead <> line], [("notRecorded", toJSON why), ("recordCommand", toJSON line)])

-- | The @ckeri registry use@ line that records a state token in this file, whatever settings file is named where the line is run.
recordCommand :: FilePath -> Bool -> Asset -> String
recordCommand file replace token =
    unwords . map shellWord $
        ["ckeri", "registry", "use", "--state-token", T.unpack (renderStateToken token)]
            <> ["--config", file]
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
