{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.TestSupport.Capture
Description : Run an action and keep what it prints and how it exits

A command under test prints on the standard handles and may exit. The
actions here give back what it printed, read from a file the handle was
pointed at, and the exit code it ended with.
-}
module Cardano.KERI.TestSupport.Capture (
    capturing,
    capturingLive,
    runCaptured,
) where

import Control.Exception (IOException, bracket, try)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (fromLeft)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8With)
import Data.Text.Encoding.Error (lenientDecode)
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import System.Exit (ExitCode (..))
import System.IO (BufferMode (..), Handle, hClose, hFlush, hSetBuffering, stderr, stdout)
import System.IO.Error (isEOFError)
import System.IO.Temp (withSystemTempFile)
import System.Posix.IO.ByteString qualified as Posix

-- | Run an action with what it prints on a handle, and give both.
capturing :: Handle -> IO a -> IO (a, String)
capturing handle action = capturingLive handle (const action)

-- | Like 'capturing', and the action is given a way to read what has been printed so far.
capturingLive :: Handle -> (IO String -> IO a) -> IO (a, String)
capturingLive handle action =
    withSystemTempFile "captured" $ \path file -> do
        saved <- hDuplicate handle
        outcome <-
            bracket
                (hFlush handle >> hDuplicateTo file handle >> hSetBuffering handle (BlockBuffering Nothing))
                (\_ -> hFlush handle >> hDuplicateTo saved handle >> hClose saved >> hSetBuffering handle LineBuffering)
                (const (action (readRaw path)))
        hClose file
        -- what a command printed is bytes of UTF-8, whatever the locale of the process that reads it
        text <- T.unpack . decodeUtf8With lenientDecode <$> BS.readFile path
        length text `seq` pure (outcome, text)

readRaw :: FilePath -> IO String
readRaw path =
    bracket (Posix.openFd (B8.pack path) Posix.ReadOnly Posix.defaultFileFlags) Posix.closeFd $ \fd ->
        let go chunks = do
                chunk <- either (\e -> if isEOFError e then pure BS.empty else ioError e) pure =<< try @IOException (Posix.fdRead fd 65_536)
                if BS.null chunk then pure (BS.concat (reverse chunks)) else go (chunk : chunks)
         in B8.unpack <$> go []

-- | Run an action that may exit: its exit code, what it printed on stdout and on stderr.
runCaptured :: IO () -> IO (ExitCode, String, String)
runCaptured action = do
    ((outcome, out), err) <- capturing stderr (capturing stdout (try @ExitCode action))
    pure (fromLeft ExitSuccess outcome, out, err)
