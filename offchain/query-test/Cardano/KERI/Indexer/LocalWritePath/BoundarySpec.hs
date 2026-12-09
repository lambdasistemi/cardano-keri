{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Indexer.LocalWritePath.BoundarySpec
Description : The boundary of the write composition: what it may call, and the local runner that rejects before it opens a store transaction
-}
module Cardano.KERI.Indexer.LocalWritePath.BoundarySpec (
    writeCompositionRouteBoundary,
    eagerRejectionOpensNoStoreTransaction,
) where

import Cardano.KERI.ChainQuery.Program (
    ChainQuery,
    boardCatalog,
    boardCatalogWithOutputs,
    currentCheckpoint,
    liveCheckpoints,
    outputAt,
    payerUtxos,
    referenceScripts,
 )
import Cardano.KERI.ChainQuery.Types (BoardLocator (..), ChainQueryError (..), CheckpointLocator (..), OutputLocator (..))
import Cardano.KERI.Indexer.LocalWritePath.Fixtures
import Cardano.KERI.TestSupport.Indexer (blockHash)
import Cardano.Node.Client.UTxOIndexer.Indexer (IndexerHandle (..), withInMemoryIndexerRunner)
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Data.ByteString qualified as BS
import Data.Foldable (for_)
import Data.Functor (void)
import Data.IORef (newIORef, readIORef)
import Data.List (isSuffixOf)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Traversable (for)
import System.Directory (doesDirectoryExist, listDirectory)
import System.FilePath ((</>))
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldNotBe)

{- | \#262 INV-262-SOLE-ROUTE: the local interpreter is the sole build-phase
acquisition authority, expressed as an executing source\/component boundary
over the shipped write-composition module and the shipped interpreter
module's own export list (MOD-262-PROOF).

Be precise about what this establishes and what it cannot. It establishes
that the shipped write composition contains no direct local-store acquisition
route, and that the raw readers are not exported for one to be written
against -- which is what makes the compiler, not a convention, the thing
stopping a reintroduction. It does not observe routing at run time, and no
instrument in this repository can: a raw bundle and an algebra program both
enter the store runner exactly once, so the acquisition-count properties
above cannot tell them apart. That is why this boundary is a source and
export property rather than a counting one, and saying so is part of the
proof.

The detector proves itself against every marker it carries, so a marker that
has stopped matching anything is caught. What it cannot catch is a marker
never added to the list; the list is therefore the reviewable surface, and it
is derived from the mandate's own named routes rather than from what the
current source happens to contain.
-}
writeCompositionRouteBoundary :: Spec
writeCompositionRouteBoundary =
    describe
        "#262 INV-262-SOLE-ROUTE -- no direct local acquisition route survives \
        \in write composition, and none is exported for one to be written against"
        $ do
            it "the detector flags every direct-acquisition marker it carries, and ignores unrelated text (self-test)" $ do
                for_ directAcquisitionMarkers $ \marker -> do
                    let seeded = "    result <- " <> marker <> " scope locator"
                    directAcquisitionViolations [seeded] `shouldBe` [seeded]
                directAcquisitionViolations ["an ordinary line naming no acquisition route"]
                    `shouldBe` []

            it "the shipped write-composition module reaches no raw local acquisition route" $ do
                contents <- BS.readFile writeCompositionSourcePath
                directAcquisitionViolations (T.lines (TE.decodeUtf8 contents))
                    `shouldBe` []

            it "the export-list parser finds the interpreter module's real exports (self-test)" $ do
                exports <- moduleExportList localInterpreterSourcePath
                exports `shouldNotBe` []
                ("runLocalQuery" `elem` exports) `shouldBe` True

            it "the shipped interpreter module exports no raw build-acquisition function" $ do
                exports <- moduleExportList localInterpreterSourcePath
                filter (`elem` withdrawnLocalExports) exports `shouldBe` []

            unsafeRunnerApiIsAbsent

writeCompositionSourcePath :: FilePath
writeCompositionSourcePath = "write-composition/Cardano/KERI/Deployment/CLI.hs"

localInterpreterSourcePath :: FilePath
localInterpreterSourcePath = "indexer/Cardano/KERI/Indexer/ChainQuery.hs"

{- | Every way write composition could reach the local store without going
through the algebra: the store transaction module itself, the raw snapshot
runner, each raw build-phase reader, and the store transaction TYPE (which a
reintroduced bundle's own signature must name).

The settlement probes are deliberately absent. They are post-submit temporal
observations, never build-phase reads, and \#240 established them as a
separate capability -- flagging them here would make the steady state
unreachable and the whole boundary vacuous.
-}
directAcquisitionMarkers :: [Text]
directAcquisitionMarkers =
    [ "Database.KV.Transaction"
    , "runLocalSnapshotTx"
    , "localSnapshotTx"
    , "localOutputAtTx"
    , "localOutputAt"
    , "localBoardCatalogWithOutputs"
    , "localBoardCatalog"
    , "localCurrentCheckpoint"
    , "localLiveCheckpoints"
    , "localPayerUtxos"
    , "localReferenceScriptsTx"
    , "Transaction IO"
    ]

directAcquisitionViolations :: [Text] -> [Text]
directAcquisitionViolations =
    filter (\line -> any (`T.isInfixOf` line) directAcquisitionMarkers)

{- | A-262-02 (NOTE-003, A-001 ruling 1): the two snapshot runners that
appended a watermark read to EVERY program, including one that rejected its
own argument before building an operation.

Submission 2 kept them, documented them as dangerous, and forbade write
composition from naming them. The fresh audit was right to reject that: a
public API that still has the defect, guarded only by what today's caller
chooses to pass it, is avoided rather than prevented -- and this ticket
exists to replace convention with boundaries. They are now DELETED, and the
epic owner authorized the resulting change to \#257's public surface
(A-001).

The names are assembled from fragments because this module is one of the
files the scan below reads, so spelling them whole here would make the
property flag its own source and the absence it exists to prove could never
be reached.
-}
retiredUnsafeRunners :: [Text]
retiredUnsafeRunners =
    [ "runChainQuery" <> "Snapshot"
    , "runLocal" <> "ChainQuery"
    ]

{- | A name no shipped source contains, for the control that proves the
scanner can report a genuine absence.

Assembled from fragments for the same reason the retired names are, and the
first version of this control did NOT do that -- it searched for a literal
that its own source then contained, so the scanner found itself and the
control failed. That is the identical self-reference trap the invariant-name
scan documents, met a second time; keeping the fix beside both is cheaper
than meeting it a third.
-}
absentSentinel :: Text
absentSentinel = "aNameNoShipped" <> "SourceContains"

{- | A-262-02: the retired runners are absent from EVERY shipped Haskell
source, so no caller -- production, test, or future -- can import or call
one. This is the whole difference between the submission-2 repair and this
one.

A per-call-site scan rots: it can only forbid the callers that exist when it
is written, and a new module is a new hole. An absence over the whole
compiled surface cannot: the name a reintroduced caller would need does not
exist, and if it comes back this row fails wherever it comes back.

The scan reads every @.hs@ file under the component tree, production and
proof alike -- deliberately not a curated list, because a curated list is
exactly the narrowing A-001 forbids.
-}
unsafeRunnerApiIsAbsent :: Spec
unsafeRunnerApiIsAbsent =
    describe
        "#262 A-262-02 -- the retired unsafe snapshot runners are absent from \
        \every shipped source, so no caller can name one"
        $ do
            it "self-test: the scanner sees a name that IS present, so an absence is not vacuous" $ do
                sources <- shippedHaskellSources
                length sources `shouldNotBe` 0
                hits <- sourcesMentioning sources ["runChainQueryResultSnapshot"]
                hits `shouldNotBe` []

            it "self-test: the scanner reports a name that is genuinely absent" $ do
                sources <- shippedHaskellSources
                hits <- sourcesMentioning sources [absentSentinel]
                hits `shouldBe` []

            it "no shipped source mentions a retired unsafe runner, in code or in prose" $ do
                sources <- shippedHaskellSources
                hits <- sourcesMentioning sources retiredUnsafeRunners
                hits `shouldBe` []

{- | Every Haskell source the components and their suites are built from.
Walks the tree rather than naming files, and skips only build output.
-}
shippedHaskellSources :: IO [FilePath]
shippedHaskellSources = go "."
  where
    go directory = do
        entries <- listDirectory directory
        fmap concat . for entries $ \entry -> do
            let path = directory </> entry
            isDirectory <- doesDirectoryExist path
            if isDirectory
                then if entry `elem` skipped then pure [] else go path
                else pure [path | ".hs" `isSuffixOf` entry]
    skipped = ["dist-newstyle", ".git", "result"]

{- | Every @path:line@ in @sources@ mentioning any of @needles@. Returns the
locations rather than a bare count so a failure names where the retired
runner came back.
-}
sourcesMentioning :: [FilePath] -> [Text] -> IO [String]
sourcesMentioning sources needles =
    fmap concat . for sources $ \path -> do
        contents <- TE.decodeUtf8 <$> BS.readFile path
        pure
            [ path <> ":" <> show lineNumber
            | (lineNumber, line) <- zip [1 :: Int ..] (T.lines contents)
            , any (`T.isInfixOf` line) needles
            ]

{- | The raw build-acquisition functions that must not be exported once every
caller has migrated (RQ-262-05, T262-S1-10). They remain DEFINED -- the local
interpreter needs them -- but as private implementation details.
-}
withdrawnLocalExports :: [Text]
withdrawnLocalExports =
    [ "runLocalSnapshotTx"
    , "localOutputAtTx"
    , "localOutputAt"
    , "localBoardCatalogWithOutputs"
    , "localBoardCatalog"
    , "localCurrentCheckpoint"
    , "localPayerUtxos"
    , "localReferenceScriptsTx"
    ]

{- | The names a module's export list carries. Deliberately a small reader
over the header rather than a general Haskell parser: the region between the
@module@ keyword's own opening parenthesis and the closing @) where@ is
unambiguous in this codebase's single-style module headers, and the self-test
above requires the reader to find a known export before any absence it
reports is believed.
-}
moduleExportList :: FilePath -> IO [Text]
moduleExportList path = do
    contents <- TE.decodeUtf8 <$> BS.readFile path
    let afterModule = T.drop 1 (T.dropWhile (/= '(') (snd (T.breakOn "\nmodule " contents)))
        exportRegion = withoutComments (fst (T.breakOn ") where" afterModule))
    pure
        [ name
        | chunk <- T.splitOn "," exportRegion
        , let name = T.takeWhile (\c -> c /= ' ' && c /= '(') (T.strip chunk)
        , not (T.null name)
        ]
  where
    withoutComments =
        T.unwords
            . filter (not . ("--" `T.isPrefixOf`))
            . map T.strip
            . T.lines

{- | A-262-01 (RQ-262-03\/DATA-INV-262-01), the store-runner half: an eagerly
rejected locator opens NO store transaction at all through the write path's
own runner.

The companion property in "Cardano.KERI.ChainQuery.InterpreterSpec" proves
zero interpreter handlers, including the watermark handler. That is the
query layer, and it is not enough on its own: a runner can invoke zero
handlers and still have entered @RunTransaction@ to find that out. This is
the layer where "no store effect" is either true or false, and the counting
runner is the only instrument that can see it.

The count is proved non-vacuous in the same example set: a VALID locator
through the SAME runner must count exactly one. Without that row, "counted
zero" would also be true of a runner that never ran anything.
-}
eagerRejectionOpensNoStoreTransaction :: Spec
eagerRejectionOpensNoStoreTransaction =
    describe
        "#262 RQ-262-03/DATA-INV-262-01 -- an eagerly rejected locator opens no \
        \store transaction through the write path's runner (A-262-01)"
        $ do
            it "self-test: a VALID locator through the same runner opens exactly one, so a zero is not vacuous" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [exactOutputRow]
                    counter <- newIORef (0 :: Int)
                    let scope = bareScope (countingRunner counter runner)
                    outcome <-
                        runWritePathQuery
                            writePathRunner
                            scope
                            (outputAt (exactLocator exactOutputTxIdHex exactOutputIndex))
                    readIORef counter `shouldReturnCount` 1
                    case outcome of
                        Right _ -> pure ()
                        Left err ->
                            expectationFailure
                                ("expected the valid locator to resolve, got " <> show err)

            for_ rejectableLocalFamilies $ \(label, program) ->
                it (label <> ": zero store transactions, InvalidLocator") $
                    withInMemoryIndexerRunner $ \handle runner -> do
                        applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [exactOutputRow]
                        counter <- newIORef (0 :: Int)
                        let scope = boardOnlyScope (countingRunner counter runner)
                        outcome <- runWritePathQuery writePathRunner scope program
                        readIORef counter `shouldReturnCount` 0
                        case outcome of
                            Left (InvalidLocator _) -> pure ()
                            other ->
                                expectationFailure
                                    ("expected a named InvalidLocator, got " <> show other)

{- | Every family a write verb can build from a concrete locator, each with
an argument it must reject. Enumerated, not sampled: an omitted family is
one whose production runner nobody counts.
-}
rejectableLocalFamilies :: [(String, ChainQuery (Either ChainQueryError ()))]
rejectableLocalFamilies =
    [ ("outputAt", erased (outputAt badOutputLocator))
    , ("boardCatalogWithOutputs", erased (boardCatalogWithOutputs badBoardLocator))
    , ("boardCatalog", erased (boardCatalog badBoardLocator))
    , ("currentCheckpoint", erased (currentCheckpoint badCheckpointLocator parityCheckpointAid))
    , ("liveCheckpoints", erased (liveCheckpoints badCheckpointLocator))
    , ("payerUtxos", erased (payerUtxos ["not-an-address"]))
    , ("referenceScripts", erased (referenceScripts ["not-canonical-hex"]))
    ]

erased :: ChainQuery (Either ChainQueryError a) -> ChainQuery (Either ChainQueryError ())
erased = fmap void

exactLocator :: Text -> Int -> OutputLocator
exactLocator txIdHex index =
    OutputLocator{outputLocatorTxId = txIdHex, outputLocatorIndex = index}

badOutputLocator :: OutputLocator
badOutputLocator = exactLocator (T.replicate 64 "A") 0

badBoardLocator :: BoardLocator
badBoardLocator =
    BoardLocator{boardLocatorPolicyId = "not-a-policy-id", boardLocatorAddress = "not-an-address"}

badCheckpointLocator :: CheckpointLocator
badCheckpointLocator =
    CheckpointLocator
        { checkpointLocatorPolicyId = "not-a-policy-id"
        , checkpointLocatorAddress = "not-an-address"
        }

shouldReturnCount :: IO Int -> Int -> IO ()
shouldReturnCount action expected = action >>= (`shouldBe` expected)
