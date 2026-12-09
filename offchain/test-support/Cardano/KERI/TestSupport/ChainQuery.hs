{- |
Module      : Cardano.KERI.TestSupport.ChainQuery
Description : An interpreter of the chain-query algebra that only records the calls

Several query specs need an interpreter that answers every operation with an
empty result and logs the operation's name, so that a program can be shown to
have called, or not called, an operation. The one that logs and answers the
same way everywhere is here.
-}
module Cardano.KERI.TestSupport.ChainQuery (
    loggingInterpreter,
) where

import Cardano.KERI.ChainQuery.Interpreter (
    ChainQueryInterpreter,
    chainQueryInterpreter,
 )
import Cardano.KERI.ChainQuery.Types (
    ChainQueryError (..),
    ColdOr (Cold),
    QuerySource (..),
    SnapshotConsistency (..),
 )
import Data.IORef (IORef, modifyIORef')

-- | Answers each operation with an empty result and appends its name to the log.
loggingInterpreter :: IORef [String] -> ChainQueryInterpreter IO
loggingInterpreter calls =
    chainQueryInterpreter
        (\_ _ -> observed "currentCheckpoint" (Right Nothing))
        (\_ -> observed "liveCheckpoints" (Right []))
        (\_ -> observed "referenceScripts" (Right []))
        (\_ -> observed "boardCatalog" (Right []))
        (\_ -> observed "boardCatalogWithOutputs" (Right []))
        (\_ -> observed "payerUtxos" (Right []))
        (\_ -> observed "outputAt" (Left (UnsupportedOperation "unexpected test effect")))
        (observed "storeWatermark" (Right Cold))
        SourceLocal
        AtomicLocal
  where
    observed label result = modifyIORef' calls (<> [label]) >> pure result
