{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryFoldDiscoverySpec
Description : @ckeri registry fold@ finds the booked requests on the chain when none is named, and folds exactly the named ones when some are

Premise declared in docs/design/registry-as-mpfs.md ("Technical premise: discovery of booked requests"): the provider
returns the unspent outputs that carry the approval policy of the registry's application, and the fold selects among them
through Singular's own discovery. This is the boundary between the command and Singular, observed on the one thing it
decides: which read of the provider the command asks for. The selection itself (take order, first request of a key,
deadline, capacity, the skipped holders and their reasons) is Singular's and is tested upstream; what the application
contributes to it (the decoding of a booking, the configuration output) is in "Cardano.KERI.Deployment.RegistryApplicationSpec".

The command is run in production form over a registry that was deployed and two identities booked and left unfolded, with a
provider that serves the registry's public history and its live outputs and records every output read it is asked. Nothing
is signed or sent: the provider refuses every read this example does not serve, which ends the command after the discovery.
-}
module Cardano.KERI.Deployment.RegistryFoldDiscoverySpec (spec) where

import Cardano.KERI.Deployment.RecordedHistory (outputsSession, recordedSession, recordedSteps)
import Cardano.KERI.Deployment.Registry.Application (keriApplication)
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), renderNamedStop, runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.FoldNamed (NamedFoldStop (..), refusedStop)
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    accepted,
    bookDirectly,
    folderAddress,
    folderOutputs,
    loadExport,
    newWorld,
    runtimeOf,
    stateOutputOf,
    submissionsMade,
    worldDeployment,
    worldReferences,
 )
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), librarySaid, providerOver, receiptField, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (IOException, finally, try)
import Control.Monad (when)
import Data.Aeson (Value (..), decodeStrict)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (chr)
import Data.Either (fromLeft)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf, stripPrefix, tails)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe)
import Data.Text qualified as T
import Numeric (readHex)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.LedgerProvider (OutputQuery (..), Session (..))

import Singular.State.Fold (Application (..), FoldFailure (..), SkipReason (..), SkippedHolder (..))
import Singular.State.Refusal (Refusal (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hClose, hFlush, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.IO (closeFd, dup, dupTo, fdToHandle, stdOutput)
import System.Posix.Terminal (openPseudoTerminal)
import Test.Hspec

-- | What a run of the command asked the provider for, what it exited with and what it printed.
data Run = Run
    { runPolicy :: PolicyID
    , runQueries :: [OutputQuery]
    , runExit :: ExitCode
    , runOutput :: String
    }

-- | The command over a registry with two booked, unfolded requests, given the references it is told to fold.
foldWith :: ([TxIn] -> [TxIn]) -> IO (Run, [TxIn])
foldWith named = withSystemTempDirectory "fold-discovery" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newWorld 1_000
    single <- loadExport "kli-export-single.cesr"
    multi <- loadExport "kli-export-2-of-5.cesr"
    (first', _) <- bookDirectly world single
    (second', _) <- bookDirectly world multi
    txs <- accepted world
    deployment <- worldDeployment world
    references <- worldReferences world
    chain <- readIORef (worldChain world)
    asked <- newIORef []
    let live = chainOutputs chain
        history = recordedSession (recordedSteps (Map.fromList (walletOutputs <> folderOutputs)) txs)
        served = outputsSession live
        recording =
            history
                { outputs = \query -> modifyIORef' asked (<> [query]) >> outputs served query
                }
        runtime = runtimeOf noFaults world
        script _ use = use (Provided runtime (providerOver recording)) walletAddress
        wanted = named [first', second']
        settings =
            RegistryFoldSettings
                { rfBlueprint = blueprint
                , rfProvider = testProvider 42
                , rfSigner = SignerKeyFile testKeyFile
                , rfConfirmTimeout = Nothing
                , rfTrace = noTraceRequest
                , rfRegistry = worldToken world
                , rfPending = map renderReference wanted
                }
    let work = scratch </> "work"
    createDirectory work
    (code, out, _) <- withCurrentDirectory work (runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) settings))
    queries <- readIORef asked
    pure (Run (appPolicy (keriApplication deployment references)) queries code out, [first', second'])
  where
    renderReference (TxIn txId (TxIx ix)) = T.pack (T.unpack (renderTransactionId txId) <> "#" <> show ix)

isPolicyRead :: PolicyID -> OutputQuery -> Bool
isPolicyRead policy = \case
    HoldingPolicy asked -> asked == policy
    _ -> False

isReferenceRead :: OutputQuery -> Bool
isReferenceRead = \case
    AtTxIn _ -> True
    _ -> False

spec :: Spec
spec = describe "#631 ckeri registry fold: the booked request is found on the chain" $ do
    it "names no request: the command asks the provider for the outputs of the application's approval policy, and does not refuse the missing --pending" $ do
        (ran, _) <- foldWith (const [])
        runOutput ran `shouldSatisfy` (not . ("pending-missing" `isInfixOf`))
        filter (isPolicyRead (runPolicy ran)) (runQueries ran) `shouldSatisfy` (not . null)
    it "names no request: it reads the policy and asks for no output by reference, the folder holding none" $ do
        (ran, _) <- foldWith (const [])
        filter (isPolicyRead (runPolicy ran)) (runQueries ran) `shouldSatisfy` (not . null)
        filter isReferenceRead (runQueries ran) `shouldBe` []
    it "CONTROL, named mode as on main: one request is named, the command reads that output by its reference, and does not discover" $ do
        (ran, booked) <- foldWith (take 1)
        [ref | AtTxIn ref <- runQueries ran] `shouldBe` take 1 booked
        filter (isPolicyRead (runPolicy ran)) (runQueries ran) `shouldBe` []
    it "CONTROL, named mode as on main: both are named, each is read by its reference, in the order given, and none is discovered" $ do
        (ran, booked) <- foldWith id
        [ref | AtTxIn ref <- runQueries ran] `shouldBe` booked
        filter (isPolicyRead (runPolicy ran)) (runQueries ran) `shouldBe` []
    it "the provider serves the policy read and then fails the next read: the command stops with that typed read failure named as a provider read that could not be made, before anything is signed, with the zero-spend line" $ do
        (ran, _) <- foldWith (const [])
        filter (isPolicyRead (runPolicy ran)) (runQueries ran) `shouldSatisfy` (not . null)
        runExit ran `shouldBe` exitCodeOf NodeUnavailable
        -- the failure is the provider's own typed read failure of the follow-up read (the protocol parameters the recorded session does not serve), named as a node read that could not be made
        runOutput ran `shouldSatisfy` ("the provider could not be read" `isInfixOf`)
        -- the output is the receipt, which is JSON: the quotation is read through the reason it holds
        fromMaybe "" (receiptField "reason" (runOutput ran)) `shouldSatisfy` (librarySaid "the recorded session serves no protocol parameters" `isInfixOf`)
        runOutput ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
        -- and it is neither the refusal of a missing --pending nor Singular's diagnostic of a completed, empty discovery, which is the devnet journey's own evidence
        runOutput ran `shouldSatisfy` (not . ("pending-missing" `isInfixOf`))
        runOutput ran `shouldSatisfy` (not . ("there is nothing to fold yet" `isInfixOf`))
    describe "a fold of nothing is Singular's own refusal, and a failed provider read is another stop" $ do
        it "a completed discovery that found nothing to fold: Singular's sentence, the holders it left and the foldable requests it counted, then the zero-spend line; not a failed read" $
            case walletOutputs of
                [] -> expectationFailure "the fixture holds no output"
                ((ref, _) : _) -> do
                    let observed = Just ([SkippedHolder ref HeldAtKeyAddress], 0)
                        lined = renderNamedStop (refusedStop (FoldFailure NothingToFold observed))
                    lined `shouldSatisfy` any ("there is nothing to fold yet" `isInfixOf`)
                    lined `shouldSatisfy` any ("skipped: " `isInfixOf`)
                    lined `shouldSatisfy` any ("left: 0" `isInfixOf`)
                    last lined `shouldBe` "nothing was submitted; nothing was spent"
                    lined `shouldSatisfy` (not . any ("could not be read" `isInfixOf`))
                    lined `shouldSatisfy` (not . any ("NothingToFold" `isInfixOf`))
        it "a failed provider read: the typed failure named as a read that could not be made, never Singular's sentence for an empty discovery" $ do
            let lined = renderNamedStop (NamedReadFailed "BackendReadFailure \"the provider served no protocol parameters\"")
            lined `shouldSatisfy` any ("the provider could not be read" `isInfixOf`)
            lined `shouldSatisfy` any ("BackendReadFailure" `isInfixOf`)
            lined `shouldSatisfy` (not . any ("there is nothing to fold yet" `isInfixOf`))
        it "every other reason keeps the name the command has always printed, so what a folder naming its requests is told does not change" $ do
            let lined = renderNamedStop (refusedStop (FoldFailure (KeyAlreadyRegistered "key") (Just ([], 1))))
            lined `shouldSatisfy` any ("KeyAlreadyRegistered" `isInfixOf`)
            lined `shouldSatisfy` (not . any ("there is nothing to fold yet" `isInfixOf`))
            last lined `shouldBe` "nothing was submitted; nothing was spent"
    describe "what a fold says of its requests, through the fold command" $ do
        it "names at a terminal each folded request with its identifier and each skipped one with its reason, no list as JSON; off a terminal the receipt is as it was, and it is the file the terminal names" $ do
            ((offCode, printed, _), unfoldable, fresh) <- foldSelecting True runCaptured
            ((code, screen, filed), unfoldable', fresh') <- foldSelecting True onATerminal
            (offCode, code) `shouldBe` (ExitSuccess, ExitSuccess)
            (unfoldable', fresh') `shouldBe` (unfoldable, fresh)
            -- the receipt: one JSON document, its lists as they were, and the terminal's file holds the same bytes
            filed `shouldBe` printed
            identifier <- foldedIdentifier printed
            (length identifier, take 1 identifier) `shouldSatisfy` (\(size, lead) -> size == 44 && lead `elem` ["B", "D", "E"])
            let shownLines = lines (filter (/= '\r') screen)
            filter ("folded:" `isPrefixOf`) shownLines `shouldBe` ["folded: " <> renderTxIn fresh <> " registration " <> identifier]
            case (unfoldable, filter ("skipped:" `isPrefixOf`) shownLines) of
                ([request], [said]) -> said `shouldSatisfy` (("skipped: " <> renderTxIn request <> " UnfoldableRequest (KeyAlreadyRegistered") `isPrefixOf`)
                other -> expectationFailure ("not one skipped request and one line for it: " <> show other)
            screen `shouldSatisfy` (not . ("[" `isInfixOf`))
            shownLines `shouldSatisfy` elem "left: 0"
        it "says at a terminal in a plain line that nothing was skipped" $ do
            ((code, screen, _), _, _) <- foldSelecting False onATerminal
            code `shouldBe` ExitSuccess
            filter ("skipped:" `isPrefixOf`) (lines (filter (/= '\r') screen)) `shouldBe` ["skipped: none"]
    describe "a fold built against a registry state another fold has since spent, through the fold command" $ do
        it "is refused by the ledger at its one attempt, for the registry state input alone, and not retried" $ do
            (code, out, oldState, sent, sentAfter) <- secondFold True
            -- a refusal by the node, as every other write ends it: the class of a ledger refusal, its reason carrying the ledger's words
            code `shouldBe` exitCodeOf LedgerRefusal
            out `shouldSatisfy` ("\"outcome\": \"ledger-refusal\"" `isInfixOf`)
            -- the one unspent input the ledger names is the registry state the second folder read; its funding was live
            unspentNamed out `shouldBe` Just [renderTxIn oldState]
            -- one submission, the fold, and nothing after
            sentAfter `shouldBe` sent + 1
        it "CONTROL: the same second fold over the current registry state lands, with one submission" $ do
            (code, out, _, sent, sentAfter) <- secondFold False
            when (code /= ExitSuccess) (expectationFailure ("the second fold was refused over the current state: " <> out))
            sentAfter `shouldBe` sent + 1
    describe "a discovery that completes and has nothing to fold, through the fold command, with the receipt Singular's write prints" $ do
        it "found no request at all: Singular's retry sentence, nothing skipped, the refusal's class, nothing submitted" $ do
            (code, out, _) <- completedFold False
            code `shouldBe` exitCodeOf ClientRefusal
            out `shouldSatisfy` ("\"outcome\": \"client-refusal\"" `isInfixOf`)
            out `shouldSatisfy` ("there is nothing to fold yet" `isInfixOf`)
            out `shouldSatisfy` ("retry" `isInfixOf`)
            out `shouldSatisfy` (not . ("no request can be folded" `isInfixOf`))
            out `shouldSatisfy` (not . ("skipped: " `isInfixOf`))
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
        it "found a request the registry cannot fold: the headline says that no request can be folded and never asks for a retry, the skipped reference is listed with its index and its reason, the refusal's class, nothing submitted" $ do
            (code, out, duplicates) <- completedFold True
            code `shouldBe` exitCodeOf ClientRefusal
            out `shouldSatisfy` ("\"outcome\": \"client-refusal\"" `isInfixOf`)
            out `shouldSatisfy` ("no request can be folded" `isInfixOf`)
            out `shouldSatisfy` (not . ("there is nothing to fold yet" `isInfixOf`))
            out `shouldSatisfy` (not . ("retry" `isInfixOf`))
            case duplicates of
                [TxIn txId (TxIx ix)] ->
                    out `shouldSatisfy` (("skipped: " <> T.unpack (renderTransactionId txId) <> "#" <> show ix <> " UnfoldableRequest (KeyAlreadyRegistered") `isInfixOf`)
                other -> expectationFailure ("not one booking that cannot be folded: " <> show other)
            out `shouldSatisfy` ("left: 0" `isInfixOf`)
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)

{- | The fold command as the package composes it, over a registry whose discovery completes: nothing is booked, or the identity is registered and
the same identity was booked a second time, which the registry cannot fold. The write prints the receipt and exits as Singular's does. The references
of the requests that cannot be folded are returned.
-}
completedFold :: Bool -> IO (ExitCode, String, [TxIn])
completedFold withDuplicate = withSystemTempDirectory "fold-completed" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newWorld 1_000
    single <- loadExport "kli-export-single.cesr"
    duplicates <-
        if withDuplicate
            then do
                (first', _) <- bookDirectly world single
                (second', _) <- bookDirectly world single
                _ <- foldedOrFail world first'
                pure [second']
            else pure []
    txs <- accepted world
    chain <- readIORef (worldChain world)
    (code, out) <- foldCommandOver scratch blueprint world chain txs walletAddress []
    pure (code, out, duplicates)

{- | The fold command as the package composes it, reading the chain as the session of the given chain state and its transactions, and leaving through
the world's own chain: the references it is told to fold (none: discovery). The write prints the receipt and exits as Singular's does. A session
behind the world is a folder that built its transaction before another fold landed.
-}
foldCommandOver :: FilePath -> FilePath -> World -> Chain -> [ConwayTx] -> Addr -> [TxIn] -> IO (ExitCode, String)
foldCommandOver scratch blueprint world chain txs payer named = do
    (code, out, _) <- foldCommandRunBy runCaptured scratch blueprint world chain txs payer named
    pure (code, out)

{- | A fold that discovers its requests, through the command, over a registry where a booking of an identity not yet registered waits, which it folds,
and, when asked, a second booking of an identity already registered, which it cannot. The command is run by the given runner; the requests that cannot
be folded and the one that can are returned with what the runner gives.
-}
foldSelecting :: Bool -> (IO () -> IO a) -> IO (a, [TxIn], TxIn)
foldSelecting withDuplicate run = withSystemTempDirectory "fold-summary" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newWorld 1_000
    single <- loadExport "kli-export-single.cesr"
    multi <- loadExport "kli-export-2-of-5.cesr"
    unfoldable <-
        if withDuplicate
            then do
                (first', _) <- bookDirectly world single
                (second', _) <- bookDirectly world single
                _ <- foldedOrFail world first'
                pure [second']
            else pure []
    (fresh, _) <- bookDirectly world multi
    txs <- accepted world
    chain <- readIORef (worldChain world)
    ran <- foldCommandRunBy run scratch blueprint world chain txs walletAddress []
    pure (ran, unfoldable, fresh)

{- | Run a command with a pseudo-terminal as its standard output, its receipts kept under a state directory of its own: what it exited with, what the
terminal showed and the receipt file the terminal named.
-}
onATerminal :: IO () -> IO (ExitCode, String, String)
onATerminal command = withSystemTempDirectory "fold-terminal" $ \state -> do
    previous <- lookupEnv "XDG_STATE_HOME"
    setEnv "XDG_STATE_HOME" state
    (master, slave) <- openPseudoTerminal
    hFlush stdout
    saved <- dup stdOutput
    _ <- dupTo slave stdOutput
    let putBack = do
            hFlush stdout
            _ <- dupTo saved stdOutput
            closeFd saved
            closeFd slave
            maybe (unsetEnv "XDG_STATE_HOME") (setEnv "XDG_STATE_HOME") previous
    (ended, _) <- capturing stderr (try command) `finally` putBack
    reading <- fdToHandle master
    let drain read' =
            try @IOException (BS.hGetSome reading 4096) >>= \case
                Right chunk | not (BS.null chunk) -> drain (read' <> chunk)
                _ -> pure read'
    screen <- B8.unpack <$> drain BS.empty `finally` hClose reading
    filed <- case [path | line <- lines (filter (/= '\r') screen), Just path <- [stripPrefix "receipt: " line]] of
        [path] -> B8.unpack <$> BS.readFile path
        _ -> fail ("the terminal names no receipt file: " <> screen)
    pure (fromLeft ExitSuccess ended, screen, filed)

-- | The identifier of the one request a printed receipt says it folded, from the bytes it gives in hexadecimal.
foldedIdentifier :: String -> IO String
foldedIdentifier printed = case decodeStrict (B8.pack printed) of
    Just (Object receipt)
        | Just (Array folded') <- KeyMap.lookup "folded" receipt
        , [Object one] <- toList folded'
        , Just (String key) <- KeyMap.lookup "key" one ->
            pure (bytesOf (T.unpack key))
    _ -> fail ("not a receipt of one folded request: " <> printed)
  where
    bytesOf = \case
        high : low : rest | [(value, "")] <- readHex [high, low] -> chr value : bytesOf rest
        _ -> ""

-- | 'foldCommandOver', the command run by the given runner.
foldCommandRunBy :: (IO () -> IO a) -> FilePath -> FilePath -> World -> Chain -> [ConwayTx] -> Addr -> [TxIn] -> IO a
foldCommandRunBy run scratch blueprint world chain txs payer named = do
    let runtime = runtimeOf noFaults world
    session <- sessionOf runtime chain txs
    let provided = Provided runtime (providerOver session)
        script _ use = use provided payer
        settings =
            RegistryFoldSettings
                { rfBlueprint = blueprint
                , rfProvider = testProvider 42
                , rfSigner = SignerKeyFile testKeyFile
                , rfConfirmTimeout = Nothing
                , rfTrace = noTraceRequest
                , rfRegistry = worldToken world
                , rfPending = map renderReference named
                }
        work = scratch </> "work"
    createDirectory work
    withCurrentDirectory work (run (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) settings))
  where
    renderReference (TxIn txId (TxIx ix)) = T.pack (T.unpack (renderTransactionId txId) <> "#" <> show ix)

{- | Two bookings; the first is folded by the folder, funded at its own address; then the second is folded by another payer whose funding is live, over a view of the chain in which the
registry state is what it was before the first fold (@stale@: the state output it spent is still there, the one it made is not, and the public history ends before it) or what it
is now. Returns the exit and the receipt of the second fold, the registry state input the first fold spent, and the submissions made before and after the second.
-}
secondFold :: Bool -> IO (ExitCode, String, TxIn, Int, Int)
secondFold stale = withSystemTempDirectory "fold-stale" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newWorld 1_000
    single <- loadExport "kli-export-single.cesr"
    multi <- loadExport "kli-export-2-of-5.cesr"
    (firstRef, _) <- bookDirectly world single
    (secondRef, _) <- bookDirectly world multi
    (oldState, oldOut) <- stateOutputOf world >>= maybe (fail "the registry holds no state output") pure
    historyBefore <- accepted world
    chainBefore <- readIORef (worldChain world)
    createDirectory (scratch </> "first")
    (firstCode, firstOut) <- foldCommandOver (scratch </> "first") blueprint world chainBefore historyBefore folderAddress [firstRef]
    when (firstCode /= ExitSuccess) (expectationFailure ("the first fold did not land: " <> firstOut))
    (newState, _) <- stateOutputOf world >>= maybe (fail "the registry holds no state output") pure
    current <- readIORef (worldChain world)
    historyNow <- accepted world
    let behind = current{chainOutputs = Map.insert oldState oldOut (Map.delete newState (chainOutputs current))}
        (view, history) = if stale then (behind, historyBefore) else (current, historyNow)
    sent <- submissionsMade world
    createDirectory (scratch </> "second")
    (code, out) <- foldCommandOver (scratch </> "second") blueprint world view history walletAddress [secondRef]
    sentAfter <- submissionsMade world
    pure (code, out, oldState, sent, sentAfter)

-- | The inputs a receipt names as not unspent, as the chain fixture words its refusal: @an input is not unspent: a#0, b#1@; none when the receipt carries no such refusal.
unspentNamed :: String -> Maybe [String]
unspentNamed out =
    listToMaybe
        [ map T.unpack (T.splitOn ", " (T.pack (takeWhile (`notElem` ['\\', '"']) (drop (length marker) rest))))
        | rest <- tails out
        , marker `isPrefixOf` rest
        ]
  where
    marker = "an input is not unspent: "
