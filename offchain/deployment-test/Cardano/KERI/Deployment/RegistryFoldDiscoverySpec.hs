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

import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.RecordedHistory (outputsSession, recordedBlocks, recordedSession)
import Cardano.KERI.Deployment.RegistryApplication (keriApplication)
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    accepted,
    bookDirectly,
    folderOutputs,
    loadExport,
    newWorld,
    runtimeOf,
    worldDeployment,
    worldReferences,
 )
import Cardano.KERI.Deployment.RegistryBookingCommand (RegistryFoldSettings (..), renderNamedStop, runRegistryFoldOver)
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryFoldNamed (NamedFoldStop (..), refusedStop)
import Cardano.KERI.Deployment.RegistryProvider (Openers (..))
import Cardano.KERI.Deployment.RegistryTestSupport (testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (OutputQuery (..), Session (..))

import Singular.State.Fold (Application (..), FoldFailure (..), SkipReason (..), SkippedHolder (..))
import Singular.State.Refusal (Refusal (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | What a run of the command asked the provider for, what it exited with and what it printed as an error.
data Run = Run
    { runPolicy :: PolicyID
    , runQueries :: [OutputQuery]
    , runExit :: ExitCode
    , runError :: String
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
        openers =
            Openers
                { openersNode = \_ _ -> fail "the node was reached"
                , openersKoios = \_ _ -> fail "the Koios opener was reached"
                , openersKoiosFold = \_ use ->
                    use (KoiosOpened runtime (\_ -> pure ()) (\_ -> fail "a transaction was read") (\act -> Right <$> act recording)) walletAddress
                }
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
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryFoldOver (hPutStrLn stderr) (worldResolver world) openers settings))
    queries <- readIORef asked
    pure (Run (appPolicy (keriApplication deployment references)) queries code err, [first', second'])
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
        runError ran `shouldSatisfy` (not . ("pending-missing" `isInfixOf`))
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
        runExit ran `shouldBe` ExitFailure 1
        -- the failure is the provider's own typed read failure of the follow-up read (the protocol parameters the recorded session does not serve), named as a node read that could not be made
        runError ran `shouldSatisfy` ("the provider could not be read" `isInfixOf`)
        runError ran `shouldSatisfy` ("BackendReadFailure" `isInfixOf`)
        runError ran `shouldSatisfy` ("protocol parameters" `isInfixOf`)
        runError ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
        -- and it is neither the refusal of a missing --pending nor Singular's diagnostic of a completed, empty discovery, which is the devnet journey's own evidence
        runError ran `shouldSatisfy` (not . ("pending-missing" `isInfixOf`))
        runError ran `shouldSatisfy` (not . ("there is nothing to fold yet" `isInfixOf`))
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
