{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommand
Description : @ckeri registry deploy@: create a fresh registry

The command reads chain state only through the Koios provider its command line names: the wallet's outputs, the
protocol parameters, the outputs a transaction created. It opens no follower
store and reads no manifest of the first deployment. The registry's amounts are the
release's ("Cardano.KERI.Deployment.ReleaseTerms"); the command line gives the
registry's own configuration and where its two files go.

A deployment that completes leaves two files: the release identity and the
reference-output record ("Cardano.KERI.Deployment.RegistryFiles"). Neither is
overwritten, and the command asks that both can be written before it submits
anything.
-}
module Cardano.KERI.Deployment.RegistryCommand (
    RegistryDeploySettings (..),
    registryTermsOf,
    runRegistryDeploy,
    runRegistryDeployOver,
    renderFailureFor,
    renderStep,
    renderFailure,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.RegistryBookingCommand (openSignerFor, shippedOpeners)
import Cardano.KERI.Deployment.RegistryDeploy (
    DeployError (..),
    DeployFailure (..),
    DeployRequest (..),
    Deployed (..),
    Landed (..),
    Step (..),
    TermRefusal (..),
    deployRegistry,
 )
import Cardano.KERI.Deployment.RegistryFiles (FilesError (..), checkFilesWritable, writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryKeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.RegistryProvider (Counterpart (..), Openers (..), evidence, forCounterpart, reasonText, transliterateReports, withKoios)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseTerminationCarrier)
import Cardano.KERI.Deployment.Script (loadBlueprint)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (forM_)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString.Char8 qualified as B8
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (hFlush, hPutStrLn, stderr, stdout)

-- | Everything @ckeri registry deploy@ is given.
data RegistryDeploySettings = RegistryDeploySettings
    { rdBlueprint :: !FilePath
    , rdProvider :: !ProviderSettings
    , rdSigner :: !Signer
    , rdConfirmTimeout :: !(Maybe Int)
    , rdReferenceLovelace :: !(Maybe Integer)
    , rdReleaseIdentityOut :: !FilePath
    , rdReferenceRecordOut :: !FilePath
    , rdRegistrationCost :: !Integer
    , rdMinimumTip :: !Integer
    , rdProcessTime :: !Integer
    , rdBookingWidth :: !Integer
    , rdMinimumAda :: !Integer
    }
    deriving stock (Show, Eq)

{- | The terms the settings name. The checkpoint amounts and the termination carrier are the
release's; the chain is a test network, so the network discriminator is 0.
-}
registryTermsOf :: RegistryDeploySettings -> RegistryTerms
registryTermsOf settings =
    RegistryTerms
        { registryCheckpointTerms = releaseCheckpointTerms 0
        , registryParameters =
            ApplicationParameters
                { registrationCost = rdRegistrationCost settings
                , minimumTip = rdMinimumTip settings
                , processTime = rdProcessTime settings
                , bookingWidth = rdBookingWidth settings
                }
        , registryMinimumAda = rdMinimumAda settings
        , registryTerminationCarrier = releaseTerminationCarrier
        }

runRegistryDeploy :: RegistryDeploySettings -> IO ()
runRegistryDeploy = runRegistryDeployOver shippedOpeners

-- | Deploy a registry over the openers given: the Koios one is the one used. Write the two files and print what landed.
runRegistryDeployOver :: Openers -> RegistryDeploySettings -> IO ()
runRegistryDeployOver openers settings = do
    refuseTakenBundleOf "registry deploy" (rdSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    let counterpart = TheProvider
    opened <- openSignerFor "deploy" (rdProvider settings) (rdSigner settings)
    blueprint <- loadBlueprint (rdBlueprint settings) >>= either die' pure
    writable <-
        checkFilesWritable
            (rdReleaseIdentityOut settings)
            (rdReferenceRecordOut settings)
    either (die' . renderFilesError) pure writable
    withKoios openers (rdProvider settings) opened $ \(runtime, payer) -> do
        let request =
                DeployRequest
                    { requestTerms = registryTermsOf settings
                    , requestBlueprint = blueprint
                    , requestPayer = payer
                    , requestReferenceLovelace = rdReferenceLovelace settings
                    }
        outcome <- deployRegistry runtime printLanded request
        case outcome of
            Left failure -> do
                forM_ (renderFailureFor counterpart failure) (hPutStrLn stderr)
                exitFailure
            Right deployed -> do
                written <-
                    writeDeploymentFiles
                        (rdReleaseIdentityOut settings)
                        (rdReferenceRecordOut settings)
                        (deployedIdentity deployed)
                        (deployedRecord deployed)
                either (die' . renderFilesError) pure written
                putStrLn ("release identity: " <> rdReleaseIdentityOut settings)
                putStrLn ("reference outputs: " <> rdReferenceRecordOut settings)
                putStrLn "the advance, enforcement and entitlement observers and the bounty commitment program are not deployed by this command"
  where
    -- flushed at once: whoever collects the ids through a pipe has each as it settles
    printLanded landed = do
        putStrLn
            ( renderStep (landedStep landed)
                <> ": "
                <> T.unpack (renderTransactionId (landedTransaction landed))
                <> " fee="
                <> show (landedFee landed)
                <> " locked="
                <> show (landedLocked landed)
                <> " collateral="
                <> show (landedCollateral landed)
                <> " valid-until-slot="
                <> maybe "none" show (landedValidUntil landed)
            )
        hFlush stdout

die' :: String -> IO a
die' message = hPutStrLn stderr ("ckeri: " <> message) >> exitFailure

-- | The name of a step in what the command prints.
renderStep :: Step -> String
renderStep = \case
    PublishTemplate -> "publish-state-template"
    PublishAttestation -> "publish-booking-attestation"
    PublishApplication -> "publish-application"
    PublishState -> "publish-state-script"
    PublishHashProof -> "publish-hash-proof"
    PublishFactPolicy -> "publish-fact-policy"
    PublishChangePolicy -> "publish-change-policy"
    PublishCheckpoint -> "publish-checkpoint-validator"
    CreateRegistry -> "create-registry"

{- | What a failed deployment tells the person running the command: what landed, where it stopped
and why, and what did not land. Nothing is retried and a transaction that may
still land is said to be uncertain.
-}
renderFailure :: DeployFailure -> [String]
renderFailure = renderFailureFor TheNode

-- | The same, as it reads for the other end of the chain: on Koios the handoff may have sent the same signed bytes again, so only a new transaction is said not to have been made.
renderFailureFor :: Counterpart -> DeployFailure -> [String]
renderFailureFor counterpart failure =
    map (forCounterpart counterpart) $
        ["ckeri: registry deployment stopped: " <> renderCause (failureCause failure)]
            <> [ "landed: " <> renderStep step <> " " <> T.unpack (renderTransactionId txId)
               | Landed{landedStep = step, landedTransaction = txId} <- failureLanded failure
               ]
            <> maybe [] (\step -> ["stopped at: " <> renderStep step]) (failureStoppedAt failure)
            <> [ "not landed: " <> renderStep step
               | step <- failureNotLanded failure
               ]
            <> [ renderStep step <> " " <> T.unpack (renderTransactionId txId) <> " was refused by the node: " <> evidence (reasonText reason) <> "; it is not on chain"
               | SubmissionRefused txId reason <- [failureCause failure]
               , Just step <- [failureStoppedAt failure]
               ]
            <> [ "uncertain: " <> T.unpack (renderTransactionId txId) <> " may still land; " <> unsent
               | NotObserved txId _ <- [failureCause failure]
               ]
            <> [ "unconfirmed: " <> T.unpack (renderTransactionId txId) <> " was not seen before its deadline and may still be included; look it up by its identifier before anything is built again; " <> unsent
               | Unconfirmed txId _ <- [failureCause failure]
               ]
  where
    unsent = case counterpart of
        TheNode -> "it was not resubmitted"
        TheProvider -> "no other transaction was built or signed"

renderCause :: DeployError -> String
renderCause = \case
    TermsRefused refusals -> "terms-refused: " <> unwords (map renderRefusal refusals)
    NetworkDisagrees discriminator -> "network-disagrees: the terms name network " <> show discriminator
    ScriptsRefused message -> "scripts-refused: " <> evidence message
    NoSeedOutput -> "no-seed-output: the wallet holds no output of lovelace alone to create the registry from"
    SeedSpent (OutputReference transaction index) ->
        "seed-spent: the registry's seed "
            <> B8.unpack (convertToBase Base16 transaction)
            <> "#"
            <> show index
            <> " was spent before the genesis"
    FundsBelowRequirement needed held ->
        "funds-below-requirement: the publications need at least " <> show needed <> " lovelace of outputs that carry no script or datum, the wallet holds " <> show held
    ReferenceVanished (TxIn txId (TxIx index)) ->
        "reference-vanished: " <> T.unpack (renderTransactionId txId) <> "#" <> show index
    BuildRefused refusal -> "build-refused: " <> evidence (show refusal)
    EvaluationFailed message -> "evaluation-failed: " <> evidence message
    PurposesDiffer message -> "purposes-differ: " <> evidence message
    BudgetExceeded message -> "budget-exceeded: " <> evidence message
    SigningRefused message -> "signing-refused: " <> evidence message
    SubmissionRefused _ reason -> "submission-refused: " <> evidence (reasonText reason)
    NotObserved txId message ->
        "not-observed: " <> T.unpack (renderTransactionId txId) <> " " <> evidence message
    Unconfirmed txId message ->
        "unconfirmed: " <> T.unpack (renderTransactionId txId) <> " " <> evidence message
    NodeFailed message -> "node-failed: " <> evidence message
    NoWindow -> "no-usable-window: no validity interval at the tip is usable; the transaction was not built or handed over"

renderRefusal :: TermRefusal -> String
renderRefusal = \case
    NegativeTerm name -> "negative-" <> T.unpack name
    DepositBelowFloor -> "deposit-below-floor"
    FreezeBondBelowFloor -> "freeze-bond-below-floor"
    NetworkDiscriminatorNotZeroOrOne -> "network-discriminator-not-zero-or-one"
    MinimumAdaNotTheCheckpoints -> "minimum-ada-not-the-checkpoints"
    TerminationCarrierExceedsMinimumAda -> "termination-carrier-exceeds-minimum-ada"
    PremiumBelowOutputMinimum supplied required ->
        "premium-below-output-minimum (premium " <> show supplied <> " lovelace, the output that pays it needs at least " <> show required <> ")"

renderFilesError :: FilesError -> String
renderFilesError = \case
    FileExists path -> "file-exists: " <> path <> " is already there; it is not overwritten"
    DirectoryMissing path -> "directory-missing: " <> path
    DirectoryNotWritable path -> "directory-not-writable: " <> path
    FileIo path message -> "file-error: " <> path <> ": " <> message
    other -> "files: " <> show other
