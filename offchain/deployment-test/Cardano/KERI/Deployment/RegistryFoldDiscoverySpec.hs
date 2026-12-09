{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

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

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.RecordedHistory (outputsSession, recordedBlocks, recordedSession)
import Cardano.KERI.Deployment.Registry.Application (keriApplication)
import Cardano.KERI.Deployment.Registry.Chain (Observation (..), RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), renderNamedStop, runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Fold (FoldInput (..), foldBookedRequest)
import Cardano.KERI.Deployment.Registry.FoldNamed (NamedFoldStop (..), refusedStop)
import Cardano.KERI.Deployment.Registry.Snapshot (Snapshot (..))
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    accepted,
    bookDirectly,
    folderAddress,
    folderOutputs,
    loadExport,
    newWorld,
    runtimeOf,
    submissionsMade,
    worldDeployment,
    worldReferences,
 )
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryTestSupport (scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TestNetworkTime (TestNetwork (..), testNetworkTime)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId)
import Cardano.Ledger.BaseTypes (ProtVer (..), TxIx (..), natVersion)
import Cardano.Ledger.Core (ppProtocolVersionL)
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (when)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Lens.Micro ((&), (.~))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.Evidence (Evidenced (..))
import Singular.Registry.LedgerProvider (OutputQuery (..), Session (..), TipObservation (..))

import Singular.State.Fold (Application (..), FoldFailure (..), SkipReason (..), SkippedHolder (..))
import Singular.State.Refusal (Refusal (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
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
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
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
        history = recordedSession (recordedBlocks (Map.fromList (walletOutputs <> folderOutputs)) txs)
        served = outputsSession live
        recording =
            history
                { outputs = \query -> modifyIORef' asked (<> [query]) >> outputs served query
                }
        runtime = runtimeOf noFaults world
        script _ use = use (KoiosOpened runtime (\_ -> fail "a transaction was read") (\act -> Right <$> act recording)) walletAddress
        wanted = named [first', second']
        settings =
            RegistryFoldSettings
                { rfBlueprint = blueprint
                , rfProvider = testProvider 42
                , rfSigner = SignerKeyFile testKeyFile
                , rfConfirmTimeout = Nothing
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
        runExit ran `shouldBe` exitCodeOf ClientRefusal
        -- the failure is the provider's own typed read failure of the follow-up read (the protocol parameters the recorded session does not serve), named as a node read that could not be made
        runOutput ran `shouldSatisfy` ("the provider could not be read" `isInfixOf`)
        runOutput ran `shouldSatisfy` ("BackendReadFailure" `isInfixOf`)
        runOutput ran `shouldSatisfy` ("protocol parameters" `isInfixOf`)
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
    describe "a fold built against a registry state another fold has since spent, through the fold command" $
        it "is refused by the ledger at its one attempt and not retried: the second consumed registry input is not unspent" $
            withSystemTempDirectory "fold-stale" $ \scratch -> do
                blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                world <- newWorld 1_000
                single <- loadExport "kli-export-single.cesr"
                multi <- loadExport "kli-export-2-of-5.cesr"
                (firstRef, _) <- bookDirectly world single
                (secondRef, _) <- bookDirectly world multi
                -- the second folder reads the registry as it was before the first fold
                behind <- readIORef (worldChain world)
                behindTxs <- accepted world
                current <- readIORef (worldChain world)
                createDirectory (scratch </> "first")
                (firstCode, firstOut) <- foldCommandOver (scratch </> "first") blueprint world current behindTxs [firstRef]
                when (firstCode /= ExitSuccess) (expectationFailure ("the first fold did not land: " <> firstOut))
                sent <- submissionsMade world
                createDirectory (scratch </> "second")
                (code, out) <- foldCommandOver (scratch </> "second") blueprint world behind behindTxs [secondRef]
                -- the command ends in a refusal that carries the ledger's words; which outcome class it prints is not asserted here
                when (code == ExitSuccess) (expectationFailure ("the stale fold was not refused: " <> out))
                out `shouldSatisfy` ("an input is not unspent" `isInfixOf`)
                -- one submission, the fold, and nothing after
                submissionsMade world >>= (`shouldBe` (sent + 1))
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
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    world <- newWorld 1_000
    single <- loadExport "kli-export-single.cesr"
    let deployed = worldDeployed world
    duplicates <-
        if withDuplicate
            then do
                (first', _) <- bookDirectly world single
                (second', _) <- bookDirectly world single
                _ <-
                    foldBookedRequest (runtimeOf noFaults world) (const (pure ())) (FoldInput (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed) first' (Snapshot "empty" [] []) folderAddress)
                        >>= either (fail . show) pure
                pure [second']
            else pure []
    txs <- accepted world
    chain <- readIORef (worldChain world)
    (code, out) <- foldCommandOver scratch blueprint world chain txs []
    pure (code, out, duplicates)

{- | The fold command as the package composes it, reading the chain as the session of the given chain state and its transactions, and leaving through
the world's own chain: the references it is told to fold (none: discovery). The write prints the receipt and exits as Singular's does. A session
behind the world is a folder that built its transaction before another fold landed.
-}
foldCommandOver :: FilePath -> FilePath -> World -> Chain -> [ConwayTx] -> [TxIn] -> IO (ExitCode, String)
foldCommandOver scratch blueprint world chain txs named = do
    let history = recordedSession (recordedBlocks (Map.fromList (walletOutputs <> folderOutputs)) txs)
        runtime = runtimeOf noFaults world
        session =
            history
                { outputs = outputs (outputsSession (chainOutputs chain))
                , protocolParameters = (\params -> Right (Evidenced (params & ppProtocolVersionL .~ ProtVer (natVersion @11) 0) Nothing)) <$> trQueryProtocolParams (rtTransactions runtime)
                , tipObservation = do
                    observed <- rtObserve runtime
                    pure (Right (Evidenced (TipObservation (obsTipSlot observed) (BS.replicate 32 0xaa) 1 (fromInteger (obsTipStartMs observed `div` 1_000))) Nothing))
                , networkTime = (\time -> Right (Evidenced time Nothing)) <$> testNetworkTime network
                }
        network = TestNetwork{slotSeconds = 1, epochLength = 432_000, securityParam = 2_160, activeSlotsCoeff = 0.05, zeroMs = 1_800_000_000_000, laterEra = Nothing}
        koios = KoiosOpened runtime (\_ -> fail "a transaction was read") (\act -> Right <$> act session)
        script _ use = use koios walletAddress
        settings =
            RegistryFoldSettings
                { rfBlueprint = blueprint
                , rfProvider = testProvider 42
                , rfSigner = SignerKeyFile testKeyFile
                , rfConfirmTimeout = Nothing
                , rfRegistry = worldToken world
                , rfPending = map renderReference named
                }
        work = scratch </> "work"
    createDirectory work
    (code, out, _) <- withCurrentDirectory work (runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) settings))
    pure (code, out)
  where
    renderReference (TxIn txId (TxIx ix)) = T.pack (T.unpack (renderTransactionId txId) <> "#" <> show ix)
