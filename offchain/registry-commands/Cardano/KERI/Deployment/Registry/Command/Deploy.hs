{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Deploy
Description : @ckeri registry deploy@: create a fresh registry

The command reads chain state only through the ledger provider its command line names: the wallet's outputs, the
protocol parameters, the outputs a transaction created. It opens no follower
store and reads no manifest of the first deployment. The registry's amounts are the
release's ("Cardano.KERI.Deployment.ReleaseTerms"); the command line gives the
registry's own configuration and, when it wants them, where its two files go.

A deployment writes a file only when asked: the release identity and the
reference-output record ("Cardano.KERI.Deployment.Registry.Files") each have an
option, and a file whose option is not given is not written; its content is in the
receipt, under the key that names the file's path when the option is given. A file
that is asked for is never overwritten, and the command asks that the files asked
for can be written before it submits anything.
-}
module Cardano.KERI.Deployment.Registry.Command.Deploy (
    RegistryDeploySettings (..),
    registryTermsOf,
    runRegistryDeploy,
    runRegistryDeployWith,
    renderStep,
    renderFailure,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..))
import Cardano.KERI.ChainQuery.ReleaseIdentity (releaseIdentityValue)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..), registryCreationPolicy)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), renderUnderDeclared)
import Cardano.KERI.Deployment.Registry.Command.Common (Handled (..), carryingRebuilds, loadPrimaryBlueprint, noteRebuild, openSignerFor, orRefuse, sayingClosedWindow, sayingWhatLanded)
import Cardano.KERI.Deployment.Registry.Deploy (
    DeployError (..),
    DeployFailure (..),
    DeployRequest (..),
    Deployed (..),
    Landed (..),
    Step (..),
    TermRefusal (..),
    deployRegistry,
    stepName,
    stepsFor,
 )
import Cardano.KERI.Deployment.Registry.Files (FilesError (..), checkRequestedFilesWritable, referenceRecordValue, writeRequestedFiles)
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner (..), refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (evidence, inProviderWords)
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildsField)
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..), DeployWriter, finishCommand, preflight, productionDeployWriter, registryToken, stopClass, zeroSpend)
import Cardano.KERI.Deployment.ReleaseTerms (releaseCheckpointTerms, releaseMinimumAda, releaseTerminationCarrier)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (unless)
import Control.Tracer (Tracer)
import Data.Aeson (Value, toJSON)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString.Char8 qualified as B8
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (intercalate)
import Data.Maybe (isJust)
import Data.Text qualified as T
import Numeric.Natural (Natural)
import Singular.CLI.Failure (failWith, failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Steps (creationToken)
import Singular.CLI.Trace (Trace, TraceRequest)
import Singular.Registry.Address (renderRegistryAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (renderStateToken)
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri registry deploy@ is given.
data RegistryDeploySettings = RegistryDeploySettings
    { rdBlueprint :: !FilePath
    , rdProvider :: !ProviderSettings
    , rdSigner :: !Signer
    , rdConfirmTimeout :: !(Maybe Int)
    , rdTrace :: !TraceRequest
    , rdReferenceLovelace :: !(Maybe Integer)
    , rdReleaseIdentityOut :: !(Maybe FilePath)
    -- ^ where to write the release identity; none writes no file and the receipt carries it
    , rdReferenceRecordOut :: !(Maybe FilePath)
    -- ^ where to write the reference-output record; none writes no file and the receipt carries it
    , rdRegistrationCost :: !Integer
    , rdMinimumTip :: !Integer
    , rdProcessTime :: !Integer
    , rdBookingWidth :: !Integer
    , rdMaxEquivocators :: !Natural
    }
    deriving stock (Show, Eq)

{- | The terms the settings name. The checkpoint amounts, the minimum ADA and the termination carrier are the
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
        , registryMinimumAda = releaseMinimumAda
        , registryMaxEquivocators = Just (rdMaxEquivocators settings)
        , registryTerminationCarrier = releaseTerminationCarrier
        }

{- | Deploy a registry through Singular's write path, whichever way it is signed: the key file and the vault sign and send each
transaction and wait for it, the external signer's run stages the ten bodies and ends waiting for signatures. The journal is under
the state policy of the release with no asset name (the registry's own token does not exist before its seed is chosen), the run
reconciles an earlier one first, and the command's one output is Singular's receipt with its exit status.
-}
runRegistryDeploy :: RegistryDeploySettings -> IO ()
runRegistryDeploy = runRegistryDeployWith productionDeployWriter

-- | The deploy command over the write it is given: the packaged command is this with the production one.
runRegistryDeployWith :: DeployWriter -> RegistryDeploySettings -> IO ()
runRegistryDeployWith writer settings = finishCommand (rdTrace settings) "registry deploy" $ \tracer -> do
    opened <- preflight $ do
        refuseTakenBundleOf (rdSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        openSignerFor "deploy" (rdProvider settings) (rdSigner settings)
    writeDeployment writer tracer opened settings

-- | The deployment as a write: the journal's token, the ten steps through the write context, and the receipt.
writeDeployment :: DeployWriter -> Tracer IO Trace -> OpenedSigner -> RegistryDeploySettings -> IO Value
writeDeployment writer tracer opened settings = do
    blueprint <- loadPrimaryBlueprint (rdBlueprint settings) >>= orRefuse
    writable <- checkRequestedFilesWritable (rdReleaseIdentityOut settings) (rdReferenceRecordOut settings)
    either (failWith ClientRefusal . renderFilesError) pure writable
    let terms = registryTermsOf settings
    policy <- either (failWith ClientRefusal . ("scripts-refused: " <>)) pure (registryCreationPolicy terms blueprint)
    hash <- maybe (failWith ClientRefusal "scripts-refused: the registry's state policy is not a script hash") (pure . ScriptHash) (hashFromBytes policy)
    outcomeRef <- newIORef Nothing
    rebuilt <- newIORef []
    -- what this run hands over and sees on the chain, for what is said when it stops
    handed <- newIORef []
    seen <- newIORef []
    let handledSoFar = do
            built <- readIORef outcomeRef
            over <- readIORef handed
            settled <- readIORef seen
            let batch = case openedSigner opened of
                    SignerVaultOpened{} -> isJust built
                    _ -> False
            pure Handled{handledOver = over, handledSeen = settled, handledBatch = batch}
    receiptValue <- sayingWhatLanded (length (stepsFor blueprint)) handledSoFar $ carryingRebuilds rebuilt $ writer tracer opened (rdProvider settings) (rdConfirmTimeout settings) (creationToken hash) $ \run -> do
        let base = deployRuntime run
            runtime = base{rtRebuilt = noteRebuild rebuilt, rtSettle = if rtStaged base then rtSettle base else counted (rtSettle base)}
            counted settle name tx = do
                modifyIORef' handed (<> [renderTransactionId (transactionId tx)])
                left <- settle name tx
                modifyIORef' seen (<> [renderTransactionId (transactionId left)])
                pure left
            payer = deployPayer run
            reconciled = deployReconciled run
        outcome <-
            sayingClosedWindow rebuilt $
                deployRegistry
                    runtime
                    (\_ -> pure ())
                    DeployRequest
                        { requestTerms = terms
                        , requestBlueprint = blueprint
                        , requestPayer = payer
                        , requestReferenceLovelace = rdReferenceLovelace settings
                        }
        deployed <-
            either
                ( \failure ->
                    let said = unlines (renderFailure (rtStaged runtime) failure)
                     in case deployStopClass (rtStaged runtime) failure of
                            NodeUnavailable -> failWithFields NodeUnavailable said [("spend", toJSON zeroSpend)]
                            class' -> failWith class' said
                )
                pure
                outcome
        -- the files asked for are written when the whole deployment settled: here for the key file, whose steps settled one by one; after
        -- the run for the vault, which signs and sends the staged bodies at its end; never for the external signer, whose run only stages
        writeIORef outcomeRef (Just deployed)
        unless (rtStaged runtime) (writeFiles deployed)
        rebuilds <- readIORef rebuilt
        pure . receipt "registry deploy" Success $
            [ ("reconciled", reconciled)
            , ("steps", toJSON [stepName (landedStep landed) | landed <- deployedLanded deployed])
            , ("transactions", toJSON [renderTransactionId (landedTransaction landed) | landed <- deployedLanded deployed])
            ]
                -- the registry as Singular's create prints it: its state token, and its address (which holds the token and the network)
                <> [ ("stateToken", toJSON (renderStateToken token))
                   | Right token <- [registryToken (deployedIdentity deployed)]
                   ]
                <> [ ("registry", toJSON address)
                   | Right token <- [registryToken (deployedIdentity deployed)]
                   , Just address <- [renderRegistryAddress (fromIntegral (providerMagic (rdProvider settings))) token]
                   ]
                <> rebuildsField rebuilds
                -- each file, by the path it was written to when asked for, and by what it holds when not
                <> if writesFiles
                    then
                        [ ("releaseIdentity", maybe (releaseIdentityValue (deployedIdentity deployed)) toJSON (rdReleaseIdentityOut settings))
                        , ("referenceOutputs", maybe (referenceRecordValue (deployedRecord deployed)) toJSON (rdReferenceRecordOut settings))
                        ]
                    else []
    case openedSigner opened of
        SignerVaultOpened{} -> readIORef outcomeRef >>= mapM_ writeFiles
        _ -> pure ()
    pure receiptValue
  where
    writesFiles = case openedSigner opened of
        SignerExternal{} -> False
        _ -> True
    writeFiles deployed = do
        written <-
            writeRequestedFiles
                (rdReleaseIdentityOut settings)
                (rdReferenceRecordOut settings)
                (deployedIdentity deployed)
                (deployedRecord deployed)
        either (failWith ClientRefusal . renderFilesError) pure written

{- | The class a stopped deployment ends in: node-unavailable when the provider was down and nothing of this run was sent (a step that landed in a run that is not staged is a send),
a client refusal otherwise, which Singular's write makes partial, naming what was sent, when its journal records a send.
-}
deployStopClass :: Bool -> DeployFailure -> OutcomeClass
deployStopClass staged failure = case failureCause failure of
    NodeDown _ -> stopClass (not staged && not (null (failureLanded failure))) True
    _ -> ClientRefusal

-- | The name of a step in what the command prints.
renderStep :: Step -> String
renderStep = T.unpack . stepName

{- | What a failed deployment tells the person running the command: what landed, where it stopped
and why, and what did not land. A staged run sends what it built only after it built all of it, so
one that stops while it builds has sent nothing: it says so, and names what it built and what it did
not. Nothing is retried and a transaction that may still land is said to be uncertain.
-}
renderFailure :: Bool -> DeployFailure -> [String]
renderFailure staged failure =
    map inProviderWords $
        ["ckeri: registry deployment stopped: " <> renderCause (length (failureNotLanded failure)) (failureCause failure)]
            <> ["nothing of this run was sent, so none of it is on the chain" | staged]
            <> map done (failureLanded failure)
            <> maybe [] (\step -> ["stopped at: " <> renderStep step]) (failureStoppedAt failure)
            <> [ missing <> renderStep step
               | step <- failureNotLanded failure
               ]
  where
    done Landed{landedStep = step, landedTransaction = txId}
        | staged = "built, not sent: " <> renderStep step
        | otherwise = "landed: " <> renderStep step <> " " <> T.unpack (renderTransactionId txId)
    missing = if staged then "not built: " else "not landed: "

{- | What a run refused for the time a body built now has to live says: how long that is, how long the run needs, and what to do. The wait
it names, the whole life rounded up, takes the tip into the next epoch, where a body lives longer, unless the epochs themselves are shorter
than the run.
-}
shortWindow :: Int -> Integer -> Integer -> String
shortWindow transactions life need =
    "window-too-short: a transaction built now can still reach the chain for "
        <> seconds (life `div` 1_000)
        <> ", and this run of "
        <> show transactions
        <> " transactions needs "
        <> seconds ((need + 999) `div` 1_000)
        <> "; nothing was built or sent. Wait "
        <> seconds ((life + 999) `div` 1_000)
        <> " and run it again; if it refuses again, start the chain with longer epochs"
  where
    seconds n = show n <> " s"

-- | The cause in one line; the number is how many transactions the run that stopped had still to send.
renderCause :: Int -> DeployError -> String
renderCause transactions = \case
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
        "funds-below-requirement: the publications need at least " <> show needed <> " lovelace in outputs this command may spend (not a published script, nor a datum that is not a repayment of this application), the wallet holds " <> show held
    ReferenceVanished (TxIn txId (TxIx index)) ->
        "reference-vanished: " <> T.unpack (renderTransactionId txId) <> "#" <> show index
    BuildRefused refusal -> "build-refused: " <> evidence (show refusal)
    EvaluationFailed message -> "evaluation-failed: " <> evidence message
    PurposesDiffer message -> "purposes-differ: " <> evidence message
    BudgetExceeded message -> "budget-exceeded: " <> evidence message
    UnitsUnderDeclared under -> "units-under-declared: " <> evidence (intercalate "; " (map renderUnderDeclared (toList under)))
    SigningRefused message -> "signing-refused: " <> evidence message
    NodeFailed message -> "node-failed: " <> evidence message
    NodeDown message -> "node-failed: " <> evidence message
    NoWindow -> "no-usable-window: no validity interval at the tip is usable; the transaction was not built or handed over"
    WindowEndsTooSoon life need -> shortWindow transactions life need

renderRefusal :: TermRefusal -> String
renderRefusal = \case
    NegativeTerm name -> "negative-" <> T.unpack name
    DepositBelowFloor -> "deposit-below-floor"
    FreezeBondBelowFloor -> "freeze-bond-below-floor"
    NetworkDiscriminatorNotZeroOrOne -> "network-discriminator-not-zero-or-one"
    MinimumAdaNotTheCheckpoints -> "minimum-ada-not-the-checkpoints"
    ClaimTermsNotAdmitted -> "claim-terms-not-admitted"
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
