{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Registry.IdentifierStatus
Description : What the built ckeri says of one identifier at each step of its story

The termination journey of a convicted identity runs on the chain behind the provider the commands read, and at each of its
steps the built @ckeri status@ and @ckeri checkpoint@ are asked about the identifier: before its booking, booked, folded,
advanced, convicted, its termination booked, and folded. A second identifier that nothing was ever booked for is asked before
and after. Every expectation is the status the model gives that step (lean\/CardanoKeri\/ReaderStatus.lean), and each output
reference is the one the journey itself holds.
-}
module E2E.Registry.IdentifierStatus (
    identifierStatusJourney,
) where

import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.E2E.DevnetTerms (checkpointJourneyTerms)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Transaction.Types (scriptOfProgram)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..))
import Cardano.Ledger.Mary.Value (AssetName (..))
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Control.Monad (forM, forM_, unless, void)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.List (isPrefixOf)
import Data.Text qualified as Text
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Registry.InstalledDeploy (freshScratch, providerArgsFor)
import E2E.Registry.Termination (Between (..), terminationJourneyReading)
import Paths_cardano_keri (getDataFileName)
import Singular.Registry.StateToken (renderStateToken)
import System.Directory qualified as Dir
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.Process qualified as Proc

identifierStatusJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
identifierStatusJourney _startMs socket lsq ltxs = do
    blueprintPath <- resolveAttestedBlueprintPath
    providerFlags <- providerArgsFor socket
    env <- deployCheckpointEnv False checkpointJourneyTerms blueprintPath lsq ltxs
    -- the commands derive the registry from the chain and ask for every script of the release published: the checkpoint validator,
    -- the claim policy and the chunk certificate among them, which the library journeys publish only where they use them
    let scripts = envRegistry env
        publish label program = void (deployReferenceScript env label (scriptOfProgram program))
    void (deployReferenceScript env "checkpoint validator reference deployment" (envCheckpointScript env))
    publish "claim policy reference deployment" (artifactProgram (scriptsClaim scripts))
    forM_ (observerChunkCertificate (scriptsObservers scripts)) $
        publish "chunk certificate reference deployment" . artifactProgram
    fixture <- loadConvictStoryFixture
    otherPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    other <- BS.readFile otherPath >>= either fail (pure . Text.unpack . inceptionAid) . parseInceptionExport
    scratch <- freshScratch "identifier-status"
    inherited <- getEnvironment
    let workDir = scratch </> "work"
        identifier = Text.unpack (inceptionAid (rsRegistration (fsFirstRotation fixture)))
        token = Text.unpack (renderStateToken (statePolicyId env, AssetName (SBS.toShort (registryName (registryIdentity env)))))
        run command aid = do
            let arguments = [command, "--aid", aid, "--state-token", token, "--blueprint", blueprintPath] <> providerFlags
                state = ("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited
            (code, out, err) <-
                withinSecs 300 ("ckeri " <> command) $
                    Proc.readCreateProcessWithExitCode (Proc.proc "ckeri" arguments){Proc.cwd = Just workDir, Proc.env = Just state} ""
            dbg ("ckeri " <> command <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
            unless (code == ExitSuccess) $ fail ("ckeri " <> command <> " of " <> aid <> " ended " <> show code <> ": " <> err)
            pure (lines out)
        -- each command's answer carries exactly the one status line and every wanted line, and the two answers are the same line for line
        says step aid status wanted = do
            answers <- forM ["status", "checkpoint"] $ \command -> do
                out <- run command aid
                let statuses = filter ("status:" `isPrefixOf`) out
                    wrong what = fail (step <> ": " <> command <> " " <> what <> " in " <> unlines out)
                unless (statuses == ["status: " <> status]) $ wrong ("does not carry the one line status: " <> status)
                forM_ wanted $ \(what, holds) -> unless (any holds out) $ wrong ("has no line " <> what)
                unless (any ("checkpoint" `isPrefixOf`) out) $ wrong "has no line that begins checkpoint"
                pure out
            case answers of
                [first, second] | first == second -> pure ()
                _ -> fail (step <> ": status and checkpoint do not say the same: " <> show answers)
        line text = (show text, (== text))
        begins text = ("beginning " <> show text, (text `isPrefixOf`))
        proved folds = begins ("proof: " <> folds <> " from ")
        stage name checkpoint = case (name, checkpoint) of
            (Standing, Just live) ->
                says "advanced" identifier "checkpoint-live" [line ("checkpoint-output: " <> renderTxIn (fst (checkpointUtxo live)))]
            (Convicted, Just convicted) ->
                let holding = renderTxIn (fst (checkpointUtxo convicted))
                 in says "convicted" identifier "checkpoint-convicted" [line ("holder: convicted checkpoint " <> holding)]
            (Terminated, Nothing) -> says "terminated" identifier "key-terminal" [proved "2 folds"]
            _ -> fail "the termination journey handed a stage this journey does not read"
        between =
            Between
                { betweenBooked = \request ->
                    let waiting = "pending-request: " <> renderTxIn request <> " (booked, not folded yet), "
                     in says "booked" identifier "never-registered" [proved "0 folds", begins waiting]
                , betweenFolded = says "folded" identifier "checkpoint-live" []
                , betweenTerminationBooked = \request ->
                    says
                        "termination booked"
                        identifier
                        "checkpoint-convicted"
                        [ line ("holder: termination request " <> renderTxIn request)
                        , line "checkpoint: none (the booked termination holds its token)"
                        ]
                }
    Dir.createDirectory workDir
    says "before any booking" identifier "never-registered" [proved "0 folds"]
    says "another identifier, before any booking" other "never-registered" [proved "0 folds"]
    terminationJourneyReading between env stage
    says "terminated, after the refused booking of the terminated key" identifier "key-terminal" [proved "2 folds"]
    says "another identifier, after the folds" other "never-registered" [proved "2 folds"]
