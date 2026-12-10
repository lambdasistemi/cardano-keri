{- |
Module      : Cardano.KERI.TestSupport.PipeWatch
Description : A named pipe that tells whether anything read it

An example that needs to show that a command never read a file gives it a named pipe in the file's place. The pipe holds a small JSON document
that nobody has read, and its own reader keeps it from being discarded: when the action has ended the document is still there if nothing read the
pipe, and gone if something did. A reader that opens the pipe is never made to wait: the document is already in it and the writer has gone.
-}
module Cardano.KERI.TestSupport.PipeWatch (
    withWatchedPipe,
) where

import Control.Exception (bracket)
import Data.ByteString qualified as BS
import System.IO (hClose)
import System.Posix.Files (createNamedPipe, ownerReadMode, ownerWriteMode, unionFileModes)
import System.Posix.IO (OpenFileFlags (..), OpenMode (..), defaultFileFlags, fdToHandle, openFd)

{- | Make a named pipe at the path that holds one JSON document, run the action, and answer what it returned and whether something read the pipe
while it ran.
-}
withWatchedPipe :: FilePath -> IO a -> IO (a, Bool)
withWatchedPipe path action = do
    createNamedPipe path (ownerReadMode `unionFileModes` ownerWriteMode)
    -- our own reader first, so that the writer does not wait and the document is kept
    bracket (openFd path ReadOnly defaultFileFlags{nonBlock = True} >>= fdToHandle) hClose $ \keeper -> do
        bracket (openFd path WriteOnly defaultFileFlags >>= fdToHandle) hClose (\writer -> BS.hPut writer document)
        result <- action
        left <- BS.hGetNonBlocking keeper (BS.length document)
        pure (result, left /= document)
  where
    document = "{}\n"
