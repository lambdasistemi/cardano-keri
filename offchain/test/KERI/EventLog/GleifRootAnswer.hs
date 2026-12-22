{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : KERI.EventLog.GleifRootAnswer
Description : The GLEIF Root's witness answer, committed once, and the mutated copies the specs read it by (#917)

The file is the answer of one of the GLEIF Root's witnesses, fetched on 2026-12-21 and committed with its source, date
and hash (@test\/keri-fixtures\/fixtures\/gleif-root-witness.md@). A spec reads these bytes and never fetches them.
-}
module KERI.EventLog.GleifRootAnswer (
    answer,
    answerPath,
    replaceFirst,
) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Paths_cardano_keri (getDataFileName)

-- | Where the committed answer is, for a command that reads a file.
answerPath :: IO FilePath
answerPath = getDataFileName "test/keri-fixtures/fixtures/gleif-root-witness.cesr"

-- | The committed witness answer of the GLEIF Root.
answer :: IO ByteString
answer = answerPath >>= BS.readFile

{- | The stream with the first place the pattern occurs replaced: the mutated copy. A pattern the stream does not hold
fails the example, so a mutation that applies to nothing cannot read as a refusal.
-}
replaceFirst :: ByteString -> ByteString -> ByteString -> IO ByteString
replaceFirst from to bytes = case BS.breakSubstring from bytes of
    (before, found)
        | BS.null found -> fail ("the stream holds no " <> show from)
        | otherwise -> pure (before <> to <> BS.drop (BS.length from) found)
