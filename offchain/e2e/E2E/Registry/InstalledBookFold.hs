{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Registry.InstalledBookFold
Description : The installed commands book and fold
-}
module E2E.Registry.InstalledBookFold (
    FoldKey (..),
    registryBookingJourney,
    registryExternalJourney,
    registryExternalAdvanceJourney,
    walletMountJourney,
    walletMountGuardControl,
    registryGroupJourney,
    registryPlainRefundJourney,
    registryStakeRefundJourney,
    attestationCommandsJourney,
    bookingSettlementsJourney,
    bookingRefusedWithoutAttestationJourney,
    spellingExportJourney,
    sealFolderVault,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN, rawSerialiseSignKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (Action (..), ApplicationParameters (..), OutputReference (..), RegistrationData (..), actionData, configurationRecord)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.BountyCommitment (CommitmentFamily (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), KeyStateView (..), datumKeyState, rotatedLive)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData)
import Cardano.KERI.AID.Consumer qualified as Consumer
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.AID.E2E.DevnetTerms (devnetTerms)
import Cardano.KERI.AID.E2E.Rejection (refuseExpiry)
import Cardano.KERI.AID.E2E.Script (loadBlueprint)
import Cardano.KERI.AID.Freshness (Keys (..), Position (..), livePosition)
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.AID.Release (releaseClaimTerms)
import Cardano.KERI.AID.Release qualified as Rel
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.AttestationReplies qualified as Replies
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), parseInceptionExport, parseRotationExport)
import Cardano.KERI.Deployment.KelFixtures qualified as KelFixtures
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), purposeName, requireRefusedAt, verdictAt)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..), registryInitialFloor, registryMinimumDeposit)
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Attestation (deployedFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Deploy qualified as Deploy
import Cardano.KERI.Deployment.Registry.Files qualified as Files
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (providerRuntimeOf)
import Cardano.KERI.Deployment.Registry.Register (RegisterEvent (..), RegisterRequest (..), SettledCertificate (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Request (registrationOfOutput)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex)
import Cardano.KERI.Deployment.Registry.Transaction.Balance qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (certificateName, certificatePolicyId, chunkCertificatesOf)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.Script qualified as DeploymentScript
import Cardano.KERI.Deployment.StagingWindow (AttemptOutcome (..), StepPart (..), WindowVerdict (..), admitsStaging, attemptArguments, attemptOutcome, attemptPath, exclusiveOutputs, maxStagingAttempts, minimumStagedLifetime, needsAfterStaging, needsBeforeSigning, postSubmitCountRefusals, preSigningCountRefusals, receiptStatedBodies, stagedLifetime, timedPart, timedPartFrom, windowVerdict)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.KERI.TestSupport.Overlay (identifierIri, overlayIdentifiers)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.PParams (ppCostModelsL, ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), costModelsValid, getCostModelParams)
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.PParams (ppProtocolVersionL)
import Cardano.Ledger.Api.Tx (txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, inputsTxBodyL, mintTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (addrTxWitsL, bootAddrTxWitsL, rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (ProtVer (..), StrictMaybe (SJust, SNothing), TxIx (..))
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (bodyTxL, eraProtVerLow, hashScript, ppMaxTxSizeL)
import Cardano.Ledger.Credential (Credential (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisAddr, genesisSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Provider (mkN2CProvider)
import Cardano.Node.Client.N2C.Submitter (mkN2CSubmitter)
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Cardano.Node.Client.Provider (
    LedgerSnapshot (..),
    Provider (..),
    SlotNo (..),
 )
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Tx.Balance (computeScriptIntegrity)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), checkBundle, decodeBundle)
import Cardano.Wallet.Tools.Ledger.Envelope (decodeTransactionEnvelope)
import Cardano.Wallet.Tools.Vault.File (VaultRefusal (..), createVaultFile, renderVaultRefusal)
import Cardano.Wallet.Tools.Vault.Passphrase (mkPassphrase)
import Cardano.Wallet.Tools.Vault.Payload (PaymentSigningKey, VaultPayloadRefusal, parseSigningKeyEnvelope)
import Cardano.Wallet.Tools.Vault.Scrypt (sealVault, vaultWorkFactorCap)
import Control.Applicative ((<|>))
import Control.Concurrent (threadDelay)
import Control.Exception (IOException, SomeException, throwIO, try)
import Control.Monad (forM, forM_, unless, when, (>=>))
import Data.Aeson (Value (..), eitherDecodeFileStrict, eitherDecodeStrict', encode, object, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Either (fromRight, isRight)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Time.Clock.POSIX (getPOSIXTime, utcTimeToPOSIXSeconds)
import Data.Time.Format.ISO8601 (iso8601ParseM)
import Data.Word (Word32, Word8)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Registry.InstalledDeploy
import E2E.Registry.Library
import Lens.Micro ((%~), (&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data (Data (..))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.StateToken (renderStateToken)
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (stateDatum)
import System.Directory qualified as Dir
import System.Environment (getEnvironment, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeBaseName, takeDirectory, (</>))
import System.IO (IOMode (ReadMode), withBinaryFile)
import System.Process qualified as Proc
import Text.Read (readMaybe)

{- | The terms of the registry the journey deploys: the demonstration terms, the
processing time long enough for two parties to take turns.
-}
bookingJourneyTerms :: RegistryTerms
bookingJourneyTerms =
    RegistryTerms
        { registryCheckpointTerms =
            CheckpointTerms
                { termsNetwork = 0
                , termsDeposit = 50_000_000
                , termsFreezeBond = 5_000_000
                , termsPremium = 2_000_000
                , termsClaim = releaseClaimTerms
                }
        , registryParameters =
            ApplicationParameters
                { registrationCost = 1_000_000
                , minimumTip = 1_500_000
                , processTime = 180_000
                , bookingWidth = 100_000
                }
        , registryMinimumAda = 5_000_000
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = 1_500_000
        }

{- | The terms of the registries whose journeys sign outside the run: the booking journey's, with a booking width of 180 s and a processing time of 400 s. A step
there may be staged three times ('maxStagingAttempts'), each waiting for the bound of the one before it, and a staged body lives up to 1,768 slots of 0.1 s on
their chain (@externalWindowGenesis@ of @offchain\/flake.nix@): the three attempts fit before the deadline. The other journeys keep 'bookingJourneyTerms'.
-}
externalJourneyTerms :: RegistryTerms
externalJourneyTerms =
    bookingJourneyTerms
        { registryParameters = (registryParameters bookingJourneyTerms){processTime = 400_000, bookingWidth = 180_000}
        , registryMaxEquivocators = Just 1
        }

{- | The checkpoint a fold delivered: the output of the fold's transaction, named in the receipt it printed, that sits at the checkpoint validator's
address.
-}
checkpointOutputOf :: CheckpointEnv -> Provider IO -> String -> IO TxIn
checkpointOutputOf env provider foldOut = do
    references <- case eitherDecodeStrict' (B8.pack foldOut) of
        Right (Object receipt) | Just (Array outputs) <- KeyMap.lookup "fold-outputs" receipt -> pure [Text.unpack text | String text <- toList outputs]
        _ -> fail ("the fold's receipt names no outputs of its transaction: " <> foldOut)
    refs <- traverse outputReferenceText references
    found <- withinSecs 30 "fold outputs" (queryUTxOByTxIn provider (Set.fromList refs))
    case [ref | (ref, out) <- Map.toList found, out ^. addrTxOutL == roleAddress env Active] of
        [one] -> pure one
        delivered -> fail ("the fold's transaction delivered " <> show (length delivered) <> " outputs at the checkpoint validator's address, not one")

-- | The value of the first line of a command's output that starts with a label.
lineValue :: String -> String -> Maybe String
lineValue label output = case eitherDecodeStrict' (B8.pack output) of
    -- a command that ends as Singular's write ends prints one receipt: the report's labels are its fields
    Right (Object receipt) -> case KeyMap.lookup (Key.fromString label) receipt of
        Just (String text) -> Just (Text.unpack text)
        _ -> Nothing
    _ -> listToMaybe [drop (length label + 2) l | l <- lines output, (label <> ": ") `isPrefixOf` l]

-- | The state token a deploy's receipt prints, in the spelling the commands take.
stateTokenSpellingOfReceipt :: String -> IO String
stateTokenSpellingOfReceipt out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (String spelling) <- KeyMap.lookup "stateToken" receipt -> pure (Text.unpack spelling)
    _ -> fail ("the deploy's receipt prints no state token: " <> take 300 out)

-- | How the four commands that act on a registry name it.
tokenFlags :: String -> [String]
tokenFlags token = ["--state-token", token]

{- | A command that ends as Singular's write ends keeps, in its success receipt, the reconciliation of the earlier run that the write reports (the
value is an object; its content is Singular's).
-}
requireReconciled :: String -> String -> IO ()
requireReconciled label out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (Object _) <- KeyMap.lookup "reconciled" receipt -> pure ()
    _ -> fail (label <> ": the success receipt does not keep the reconciliation of the earlier run: " <> take 300 out)

{- | What a command says of a refusal: its standard error, and the reason and the sentence about what was spent (the field spend) of the receipt it printed when it
ended as Singular's write ends. The needles of the journeys are looked for in all of them.
-}
withReceiptReason :: String -> String -> String
withReceiptReason out err =
    err <> case eitherDecodeStrict' (B8.pack out) of
        Right (Object receipt) -> concat ["\n" <> Text.unpack said | key <- ["reason", "spend"], Just (String said) <- [KeyMap.lookup key receipt]]
        _ -> ""

-- | An output reference printed as @<transaction id>#<index>@.
outputReferenceText :: String -> IO TxIn
outputReferenceText text = case break (== '#') text of
    (transaction, '#' : index) -> do
        bytes <- either fail pure (convertFromBase Base16 (B8.pack transaction))
        pure (txInOfReference (OutputReference bytes (read index)))
    _ -> fail ("not an output reference: " <> text)

{- | Run the installed @ckeri@ to deploy a registry, then book twice and fold once with
it, from files alone: the first booking by the payer's wallet is folded by another
wallet, the second booking of the same identity is refused by the command on the
registry's own snapshot, and a stale snapshot is refused as stale. A direct read of
the node says what was delivered. The same-AID race, two folds built against one
registry state with the ledger refusing the second for its consumed registry input,
is the library journey 'duplicateRegistrationJourney' of the protocol-11 devnet
(@#136 register a small identity end to end@), not run again through the commands.
-}

{- | Which key signs the folds of the journey: the key file, as the journey always did, or a wallet vault made
here by the code of the @singular@ command line, its passphrase given to the installed command on descriptor 0.
-}
data FoldKey = FoldWithKeyFile | FoldWithVault
    deriving stock (Eq, Show)

registryBookingJourney :: FoldKey -> Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryBookingJourney foldKey _startMs socket lsq ltxs = do
    blueprintPath <- resolveAttestedBlueprintPath
    -- the commands plan their own bodies under the chain's forecast: the chain must forecast the wide window (externalWindowGenesis in the register-and-fold shard, wideWindowGenesis in the vault-fold one, offchain/flake.nix), not the stock 30 slots
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    witnessless <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    exportPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    exportBytes <- BS.readFile exportPath
    export <- either fail pure (parseInceptionExport exportBytes)
    let provider = mkN2CProvider lsq
        terms = bookingJourneyTerms{registryMaxEquivocators = Just 1}
        params' = registryParameters terms
        timeoutSeconds = 300 :: Int
    scratch <- freshScratch "registry-booking"
    let workDir = scratch </> "work"
        payerKeyFile = scratch </> "payer.skey"
        folderKeyFile = scratch </> "folder.skey"
        folderVaultFile = scratch </> "folder.vault"
        otherVaultFile = scratch </> "other.vault"
        returnerKeyFile = scratch </> "returner.skey"
        identityFile = workDir </> "release-identity.json"
        recordFile = workDir </> "reference-outputs.json"
    Dir.createDirectory workDir
    writeFile payerKeyFile (signingKeyEnvelope genesisSignKey)
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    -- the vault variant seals the folder's key from memory: no plaintext file of it is ever written
    when (foldKey == FoldWithKeyFile) $ writeFile folderKeyFile (signingKeyEnvelope folderKey)
    -- the check that no output holds a passphrase is shown to see one
    when (foldKey == FoldWithVault && not (printsAPassphrase ("opened with " <> folderPassphrase))) $
        fail "the check that no output holds a passphrase does not see one"
    when (foldKey == FoldWithVault) $ do
        sealFolderVault folderVaultFile folderPassphrase
        sealFolderVault otherVaultFile otherPassphrase
    writeFile returnerKeyFile (signingKeyEnvelope terminationFolderKey)
    multiExportPath <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr"
    let node = providerFlags <> ["--blueprint", blueprintPath]
        term name value = [name, show (value :: Integer)]
        deployArgs =
            ["registry", "deploy"]
                <> node
                <> ["--signing-key", payerKeyFile]
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> ["--release-identity-out", identityFile, "--reference-record-out", recordFile]
        registerArgsForTok tok export_ = ["registry", "register"] <> node <> ["--signing-key", payerKeyFile] <> tokenFlags tok <> ["--kli-export", export_]
        returnArgsTok tok request =
            ["registry", "return"]
                <> node
                <> ["--signing-key", returnerKeyFile]
                <> tokenFlags tok
                <> ["--request", requestText request]
        foldKeyArguments = case foldKey of
            FoldWithKeyFile -> ["--signing-key", folderKeyFile]
            FoldWithVault -> ["--signing-key-vault", folderVaultFile, "--passphrase-fd", "0"]
        -- the fold replays the registry's public history: it is told the booked request, and nothing else of the registry's state
        foldArgsTok tok request =
            ["registry", "fold"]
                <> node
                <> foldKeyArguments
                <> tokenFlags tok
                <> ["--pending", request]
        runCkeri label args =
            withinSecs (timeoutSeconds * 10) label $ do
                (code, out, err) <-
                    Proc.readCreateProcessWithExitCode (Proc.proc "ckeri" args){Proc.cwd = Just workDir, Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)} (if "--passphrase-fd" `elem` args then folderPassphrase <> "\n" else "")
                dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
                when (printsAPassphrase (out <> err)) $ fail (label <> ": the output of the command holds a passphrase")
                pure (code, out, withReceiptReason out err)
        succeeds label args = do
            (code, out, _) <- runCkeri label args
            unless (code == ExitSuccess) $ fail (label <> " failed: " <> show code)
            requireReconciled label out
            pure out
        refused label args needles = do
            before <- (,,) <$> walletLovelace provider genesisAddr <*> walletLovelace provider folderAddress <*> walletLovelace provider terminationFolderAddress
            (code, _, err) <- runCkeri label args
            unless (code `elem` [ExitFailure 1, ExitFailure 10]) $ fail (label <> " did not refuse: " <> show code)
            forM_ needles $ \needle ->
                unless (needle `isInfixOf` err) $ fail (label <> ": the refusal does not say " <> show needle <> ": " <> err)
            after <- (,,) <$> walletLovelace provider genesisAddr <*> walletLovelace provider folderAddress <*> walletLovelace provider terminationFolderAddress
            unless (before == after) $ fail (label <> " spent lovelace although the command refused it")
    deployOut <- succeeds "ckeri registry deploy" deployArgs
    tok <- stateTokenSpellingOfReceipt deployOut
    let registerArgsFor = registerArgsForTok tok
        registerArgs = registerArgsFor exportPath
        returnArgs = returnArgsTok tok
        foldArgs = foldArgsTok tok
    refused "witnessless protected inception" (registerArgsFor witnessless) ["witnessed tally"]
    (identity, _) <-
        Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    -- the registry the installed commands deployed is the one the library derives: the application the bookings run
    -- is the application of these deployed terms
    unless (Consumer.rlApplicationPolicy (Rel.riRelease identity) == scriptHashBytes (envApplicationHash env0)) $
        fail "the release identity does not name the application the library derives from its seed"
    let key = checkpointKey env0 export
        read' ref = do
            found <- withinSecs 30 "query output" (queryUTxOByTxIn provider (Set.singleton ref))
            requireJust "the node holds no such output" (Map.lookup ref found)
        booked label = do
            out <- succeeds label registerArgs
            dbg (label <> " stdout:\n" <> out)
            interval <- requireJust (label <> ": no validity interval printed") (lineValue "validity-interval-ms" out)
            let (lower, upper) = case break (== '.') interval of
                    (a, '.' : '.' : b) -> (read a :: Integer, read b :: Integer)
                    _ -> (0, 0)
            deadline <- requireJust (label <> ": no deadline printed") (lineValue "deadline-ms" out)
            left <- requireJust (label <> ": no time left printed") (lineValue "time-left-ms" out)
            unless (lower < upper && upper - lower <= bookingWidth params') $
                fail (label <> ": the interval is empty or wider than the booking width: " <> interval)
            unless (read deadline == upper + processTime params') $
                fail (label <> ": the deadline is not the interval's upper bound and the processing time")
            unless (read left > (0 :: Integer)) $ fail (label <> ": no time left")
            forM_ ["the requests the provider shows pending for this identifier", "it cannot see a terminal key", "the fold is where a duplicate is stopped"] $ \needle ->
                unless (needle `isInfixOf` out) $ fail (label <> ": the output does not say " <> show needle)
            ref <- lineValue "booking-output" out & requireJust (label <> ": no booking output printed") >>= outputReferenceText
            output <- read' ref
            booking <- requireJust (label <> ": the output is not a booked request") (registrationOfOutput output)
            unless (requestKey booking == key && requestBookedAt booking == upper && requestProcessDeadline booking == read deadline) $
                fail (label <> ": the booked request is not the one the export and the interval name")
            unless (requestDeposit booking == registryInitialFloor terms) $
                fail (label <> ": the deposit is not the registry's initial floor")
            pure (ref, booking, out)
    (firstRef, firstBooking, _) <- booked "first booking"
    (secondRef, _, secondOut) <- booked "second booking of the same identity"
    unless (firstRef /= secondRef) $ fail "the two bookings are one output"
    -- the second run found the first booking on the chain and named it; with nobody at a terminal it went on
    unless ("pending-requests" `isInfixOf` secondOut && requestText firstRef `isInfixOf` secondOut) $
        fail "the second booking does not name the first one as pending"
    -- the first booking is folded by the other wallet, from the registry's public history
    foldOut <- succeeds "fold of the first booking" (foldArgs (requestText firstRef))
    unless (isJust (lineValue "fold-transaction" foldOut)) $ fail "the fold does not report its transaction"
    when ("snapshot" `isInfixOf` foldOut) $ fail "the fold speaks of a snapshot, which it no longer takes"
    holding <- checkpointOutputOf env0 provider foldOut
    delivered <- read' holding
    -- a direct node read of what the fold delivered
    unless (delivered ^. addrTxOutL == roleAddress env0 Active) $ fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (delivered ^. coinTxOutL) == requestDeposit firstBooking) $ fail "the delivered checkpoint does not hold the committed deposit"
    unless (inlineDatumOf delivered == Just (requestInitialDatum firstBooking)) $ fail "the delivered checkpoint does not carry the committed datum"
    unless (holdsRegistrationToken env0 export delivered) $ fail "the delivered checkpoint does not hold the active token"
    stateOutputs <- withinSecs 30 "query the registry state" (queryUTxOs provider (Tx.stateAddress (deploymentOf env0)))
    unless (any (\(_, out) -> inlineDatumOf out == Just (stateDatum (registryRoot [key]))) stateOutputs) $
        fail "the registry's root is not the root of the one registered key"
    -- the readers, through the provider, on the registry the installed commands just deployed, booked and folded: the checkpoint is found and its link to the
    -- booking transaction is read by the id the fold holds, so the readers do not report a failed link on a valid registry
    forM_ ["status", "checkpoint"] $ \reader -> do
        let label = "ckeri " <> reader <> " of the delivered checkpoint"
        (readerCode, readerOut, readerErr) <- runCkeri label ([reader] <> node <> tokenFlags tok <> ["--aid", Text.unpack (inceptionAid export)])
        unless (readerCode == ExitSuccess) $ fail (label <> " failed: " <> show readerCode <> " " <> readerErr)
        unless ("links: complete" `isInfixOf` readerOut) $ fail (label <> " does not report links: complete: " <> readerOut)
        shownCheckpoint <- lineValue "checkpoint-output" readerOut & requireJust (label <> " prints no checkpoint output") >>= outputReferenceText
        unless (shownCheckpoint == holding) $ fail (label <> " names another checkpoint output than the one the fold delivered")
        shownBooking <- lineValue "pending-output" readerOut & requireJust (label <> " prints no booking output") >>= outputReferenceText
        unless (shownBooking == firstRef) $ fail (label <> " names another booking output than the first booking")
    -- a vault the passphrase on descriptor 0 does not open: Singular's own refusal, before any transaction
    when (foldKey == FoldWithVault) $
        refused
            "fold with a vault that the given passphrase does not open"
            (map (\argument -> if argument == folderVaultFile then otherVaultFile else argument) (foldArgs (requestText secondRef)))
            [Text.unpack (renderVaultRefusal VaultNotOpened), "refused by the command, before any transaction", "nothing was submitted; nothing was spent"]
    -- a dedicated sentence per refusal, and nothing spent by any of them
    refused
        "fold of the second booking of a key the registry already holds"
        (foldArgs (requestText secondRef))
        ["KeyAlreadyRegistered", "registry fold refused before anything was submitted"]
    refused
        "third registration of the identity"
        registerArgs
        ["already registered in this registry", "refused by the command, before any transaction"]
    -- a return before the deadline is refused by the command, with nothing spent
    refused
        "return of the second booking before its deadline"
        (returnArgs secondRef)
        ["deadline-not-reached", "left until the request's deadline of", "the command can be run again then", "refused by the command, before any transaction", "nothing was submitted; nothing was spent"]
    -- a booking whose deposit does not cover the initial floor is refused by the command before it builds the premint: nothing is staged,
    -- signed or sent, and nothing is spent. The initial floor is the registry's minimum ADA, checkpoint deposit, freeze bond and one premium.
    -- The application's own refusal of such a deposit is shown by the ledger evaluation of the deployment tests. Another identity is booked,
    -- as the first identity is registered by now.
    forM_
        [ ("one lovelace below the carrier floor", registryMinimumDeposit terms - 1)
        , ("at the carrier floor, which leaves no premium in the pool", registryMinimumDeposit terms)
        , ("one lovelace below the initial floor", registryInitialFloor terms - 1)
        ]
        $ \(what, deposit) ->
            refused
                ("booking with a deposit " <> what)
                (registerArgsFor multiExportPath <> ["--deposit", show deposit])
                ["deposit-below-floor", "refused by the command, before any transaction", "nothing was staged, signed or sent", "nothing was submitted; nothing was spent"]
    -- the control: the same booking at the initial floor is accepted by the node
    controlOut <-
        succeeds "booking at the initial floor, the control of the short deposit" (registerArgsFor multiExportPath <> ["--deposit", show (registryInitialFloor terms)])
    controlRef <- lineValue "booking-output" controlOut & requireJust "the control booking printed no output" >>= outputReferenceText
    controlOutput <- read' controlRef
    controlBooking <- requireJust "the control booking is not a request" (registrationOfOutput controlOutput)
    unless (requestDeposit controlBooking == registryInitialFloor terms) $ fail "the control booking does not commit the initial floor deposit"
    -- after the deadline of the second booking a third wallet returns it: the refund address the request
    -- names receives everything but the tip, the returner keeps the tip
    secondOutput <- read' secondRef
    secondBooking <- requireJust "the second booking is not a request" (registrationOfOutput secondOutput)
    let secondDeadline = requestProcessDeadline secondBooking
        refundExpected = unCoin (secondOutput ^. coinTxOutL) - minimumTip params'
        returnWhenReached = do
            (code, out, err) <- runCkeri "return of the second booking" (returnArgs secondRef)
            now <- nowMs
            case code of
                ExitSuccess -> requireReconciled "return of the second booking" out >> pure out
                _
                    | any (`isInfixOf` err) ["deadline-not-reached", "time-evidence-conflicts"]
                    , now < secondDeadline + 180_000 ->
                        threadDelay 3_000_000 >> returnWhenReached
                    | otherwise -> fail ("the return was refused after its deadline: " <> err)
    refundBefore <- walletLovelace provider genesisAddr
    returnerBefore <- walletLovelace provider terminationFolderAddress
    returnOut <- returnWhenReached
    -- the check that the receipt keeps the reconciliation fails when the field is taken out of the very receipt the return printed
    withoutReconciled <- case eitherDecodeStrict' (B8.pack returnOut) of
        Right (Object receipt) -> pure (B8.unpack (BSL.toStrict (encode (Object (KeyMap.delete "reconciled" receipt)))))
        _ -> fail "the return printed no receipt object"
    try @IOException (requireReconciled "return without its reconciliation" withoutReconciled) >>= \case
        Left _ -> pure ()
        Right () -> fail "the reconciliation check accepted the return's receipt with the reconciliation taken out"
    refundAfter <- walletLovelace provider genesisAddr
    returnerAfter <- walletLovelace provider terminationFolderAddress
    refundText <- either fail pure (testAddressText genesisAddr)
    forM_
        [ ("refund-address", refundText)
        , ("refund-lovelace", show refundExpected)
        , ("tip-lovelace", show (minimumTip params'))
        ]
        $ \(label, wanted) -> unless (lineValue label returnOut == Just wanted) $ fail ("the return does not report " <> label <> " " <> show wanted)
    fee <- lineValue "return-fee" returnOut & requireJust "the return printed no fee"
    refundRef <- lineValue "refund-output" returnOut & requireJust "the return printed no refund output" >>= outputReferenceText
    refundOutput <- read' refundRef
    -- direct reads of the node: the refund address holds what the request held less the tip, the returner the tip less its fee
    unless (refundOutput ^. addrTxOutL == genesisAddr) $ fail "the refund output is not at the refund address the booking named"
    unless (unCoin (refundOutput ^. coinTxOutL) == refundExpected) $ fail "the refund output does not hold the request's lovelace less the tip"
    unless (refundAfter - refundBefore == refundExpected) $ fail "the refund address did not gain exactly the refund"
    unless (returnerAfter - returnerBefore == minimumTip params' - read fee) $ fail "the returner did not gain exactly the tip less the fee"
    spentRequest <- withinSecs 30 "query the returned request" (queryUTxOByTxIn provider (Set.singleton secondRef))
    unless (Map.null spentRequest) $ fail "the returned request is still unspent"
    refused
        "return of a request that was returned"
        (returnArgs secondRef)
        ["request-unavailable", "refused by the command, before any transaction", "nothing was submitted; nothing was spent"]
    -- a registration by key file that stopped part way, run again, sends only what the chain lacks: the first run is made through the library,
    -- over the provider the command uses, and stops as soon as the step named has settled; what the run again sends is counted from the
    -- provider's record of what it forwarded to the node
    when (foldKey == FoldWithKeyFile) $ do
        blueprint <- loadBlueprint blueprintPath >>= either fail pure
        providerSettings <- facadeProviderSettings socket
        (_, deployedRecord) <- Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
        let deployment = deploymentOf env0
        certificates <- requireJust "the registry has no chunk-certificate policy" (certificatePolicyId deployment)
        let made name spec = do
                let bytes = KelFixtures.stream [KelFixtures.inception spec]
                    path = scratch </> name
                BS.writeFile path bytes
                export' <- either fail pure (parseInceptionExport bytes)
                pure (path, export')
            stoppedAfter label export' settled = do
                ran <- withRegistryProvider providerSettings $ \ledger -> do
                    base <- providerRuntimeOf 42 (SignerKeyFile payerKeyFile) Nothing ledger
                    seen <- newIORef []
                    let report event = do
                            modifyIORef' seen (event :)
                            when (settled event) $ throwIO (userError "the run stops here")
                    _ <-
                        try @SomeException $
                            registerRegistration
                                base{rtSettle = settledByNode provider ltxs}
                                report
                                (RegisterRequest blueprint identity deployedRecord export' genesisAddr Nothing True)
                    reverse <$> readIORef seen
                events <- either (fail . Text.unpack) pure ran
                unless (any settled events) $ fail (label <> ": the first run did not reach the step it was to stop after")
                pure events
            runAgain label path = do
                sentBefore <- submissionCount socket
                (code, out, err) <- runCkeri label (registerArgsFor path)
                sentAfter <- submissionCount socket
                unless (code == ExitSuccess) $ fail (label <> " failed: " <> show code <> " " <> err)
                requireReconciled label out
                ref <- lineValue "booking-output" out & requireJust (label <> ": no booking output printed") >>= outputReferenceText
                booking <- read' ref >>= requireJust (label <> ": the output is not a booked request") . registrationOfOutput
                pure (sentAfter - sentBefore, out, err, ref, booking)
            saysUsed label what held err =
                unless (("already on the chain, used: " <> what <> ", output " <> requestText held) `isInfixOf` err) $
                    fail (label <> ": the run does not name " <> what <> " it used: " <> err)
            holdersOf certificate = do
                outputs <- withinSecs 30 "query the payer" (queryUTxOs provider genesisAddr)
                pure [ref | (ref, out) <- outputs, holds (certificateName certificate) out]
            holds name out = case out ^. valueTxOutL of
                MaryValue _ (MultiAsset assets) -> maybe False (>= 1) (Map.lookup certificates assets >>= Map.lookup (AssetName (SBS.toShort name)))
        -- an event over 1,024 bytes, stopped after its first certificate: the other certificate, the premint and the booking are sent
        (largePath, large) <-
            made "run-again-large.cesr" (KelFixtures.Inception [51, 52, 53] (KelFixtures.Count 2) [54, 55, 56] (KelFixtures.Count 2) [60 .. 71] 9 [])
        needed <- either (fail . show) pure (chunkCertificatesOf large)
        unless (length needed == 2) $ fail ("the large event has " <> show (length needed) <> " chunks, not two")
        stoppedLarge <- stoppedAfter "the large event" large (\case CertificateSettled{} -> True; _ -> False)
        heldCertificate <- case [settledOutput settled | CertificateSettled settled <- stoppedLarge] of
            [ref] -> pure ref
            settled -> fail ("the first run of the large event settled " <> show (length settled) <> " certificates, not one")
        do
            let label = "the large event run again"
            (count, out, err, _, booking) <- runAgain label largePath
            unless (count == 3) $ fail (label <> " sent " <> show count <> " transactions, not the missing certificate, the premint and the booking")
            saysUsed label "the certificate of chunk 0" heldCertificate err
            unless (lineValue "certificate-0-held-output" out == Just (requestText heldCertificate)) $
                fail (label <> ": the receipt does not name the certificate it used")
            holders <- mapM holdersOf needed
            unless (take 1 holders == [[heldCertificate]] && map length holders == [1, 1]) $
                fail (label <> ": the payer does not hold one certificate of each chunk, the first run's for chunk 0: " <> show holders)
            unless (requestKey booking == checkpointKey env0 large) $ fail (label <> ": the booked request is not the event's identity")
        -- an event of one chunk, stopped after its premint: the booking is sent alone, over the hash proof the first run made, and folds
        (smallPath, small) <-
            made "run-again-small.cesr" (KelFixtures.Inception [81] (KelFixtures.Count 1) [82] (KelFixtures.Count 1) [20, 21, 22] 2 [])
        stoppedSmall <- stoppedAfter "the event of one chunk" small (\case PremintSettledForBooking{} -> True; _ -> False)
        proof <- case [eventProof event | event@PremintSettledForBooking{} <- stoppedSmall] of
            [ref] -> pure ref
            refs -> fail ("the first run of the event of one chunk made " <> show (length refs) <> " hash proofs, not one")
        let label = "the event of one chunk run again"
        (count, out, err, request, booking) <- runAgain label smallPath
        unless (count == 1) $ fail (label <> " sent " <> show count <> " transactions, not the booking alone")
        saysUsed label "the hash proof of this event" proof err
        unless (lineValue "held-proof-output" out == Just (requestText proof) && isNothing (lineValue "premint-transaction" out)) $
            fail (label <> ": the receipt does not name the hash proof it used, or names a premint")
        unspent <- withinSecs 30 "query the held proof" (queryUTxOByTxIn provider (Set.singleton proof))
        unless (Map.null unspent) $ fail (label <> ": the hash proof it used is still unspent")
        heldFold <- succeeds "fold of the booking made over the held proof" (foldArgs (requestText request))
        heldCheckpoint <- checkpointOutputOf env0 provider heldFold >>= read'
        unless (inlineDatumOf heldCheckpoint == Just (requestInitialDatum booking)) $
            fail "the fold of the booking made over the held proof did not deliver its checkpoint"
    Dir.removeDirectoryRecursive scratch

{- | A transaction settled for a run made through the library: signed with the payer's key, submitted through the journey's node channel, and
refused, not passed, unless its first output is seen on the node within the journey's usual wait.
-}
settledByNode :: Provider IO -> LTxSChannel -> Text.Text -> ConwayTx -> IO ConwayTx
settledByNode provider ltxs label tx = do
    let step = Text.unpack label
    txId <- submitWith (mkN2CSubmitter ltxs) genesisSignKey step tx
    seen <- pollOutput provider txId [0] (const True)
    maybe (fail (step <> ": the transaction " <> show txId <> " was not seen on the node")) (const (pure (addKeyWitness genesisSignKey tx))) seen

-- | Whether a text holds one of the passphrases of the vault journey.
printsAPassphrase :: String -> Bool
printsAPassphrase text = any (`isInfixOf` text) [folderPassphrase, otherPassphrase]

{- | The throwaway passphrases of the two vaults the vault journey makes of the folder's devnet key: the second is
not the one given on descriptor 0.
-}
folderPassphrase, otherPassphrase :: String
folderPassphrase = "devnet-folder-passphrase"
otherPassphrase = "devnet-other-passphrase"

-- | A vault of the folder's key under a passphrase, made by the code of the @singular@ command line.
sealFolderVault :: FilePath -> String -> IO ()
sealFolderVault = sealVaultOf folderKey

{- | A party that signs offline: the address its transactions are staged for and a vault of its devnet key, made by the code of the @singular@ command
line, that @singular wallet sign@ opens.
-}
data OfflineSigner = OfflineSigner
    { offlineAddress :: Addr
    , offlineVault :: FilePath
    }

-- | The throwaway passphrase of the vaults of the external journey, given to @singular wallet sign@ on descriptor 0.
externalPassphrase :: String
externalPassphrase = "devnet-external-passphrase"

-- | What an external journey needs of its surroundings: where it works, the provider flags, and the two helper executables it runs.
data ExternalWorld = ExternalWorld
    { worldWork :: FilePath
    , worldProvider :: [String]
    -- ^ @--koios-url URL --network-magic N --network-time DIR@, as the commands take them
    , worldSingular :: FilePath
    -- ^ the @singular@ command of the pinned Singular: offline signing and submission
    , worldBundleControl :: FilePath
    -- ^ the test helper that writes a copy of a bundle with one thing wrong, for Singular's bundle check to refuse
    , worldSubmissions :: IO Int
    -- ^ how many submissions the provider has forwarded to the node so far, from the provider's own record
    , worldTipSlot :: IO Integer
    -- ^ the slot the chain has reached, as the node reports it
    , worldEvidence :: Maybe FilePath
    -- ^ where the public evidence of each step is kept before the journey cleans up: receipts, bundles, inspection reports and counts, never a key or a vault
    }

{- The window of a staged body, and what the journeys that sign outside the run do about the chain's.

The validity upper bound of a staged body is Singular's, chosen when the body is built (pinned Singular e460fb4d):

- @lib\/Singular\/State\/Assemble.hs:239-245@, @windowFromTip@: the bound wanted is the slot at the tip's start plus the width, and every caller passes @usualSpan@
  (@Assemble.hs:250-251@: one hour);
- @local-services\/Singular\/Registry\/NetworkTime.hs:386-412@, @capValidityUpper@: the bound is @min wanted (horizon - 1)@;
- @local-services\/Singular\/Registry\/NetworkTime.hs:352-383@, @ledgerHorizon@: the horizon is the first slot of the epoch AFTER the one that holds @tip + ceil (3k\/f)@.

There is no option for the width. On PREPROD (slot 1 s, k 2160, f 0.05, epoch 432000) the horizon is 36 hours away and the bound is the hour: an offline signer has an
HOUR. On the facade chain of Singular's development chain the epoch is short (Singular @offchain\/e2e-test\/genesis-protocol-11\/shelley-genesis.json@: 100 slots of 0.1 s with
k 10 and f 1, selected by @E2E_GENESIS_DIR_PROTOCOL_11@, @devnet\/Main.hs:357-363@; the devnet wrapper only defaults it, @offchain\/flake.nix:316-321@), so a body built at the phase
@p@ of its epoch of @epochLength@ slots, with @h = ceil (3k\/f)@, lives

> epochLength - 1 - p          for p <= epochLength - h
> 2 * epochLength - 1 - p      for p >  epochLength - h

slots. At 100 slots the best a body gets is 129 and staging nine bodies takes 128 (runs 7 and 8 of the independent-register journey, evidence-621\/note399: the staging
duration is not the age of a body: the first body is the oldest when the receipt is complete); no phase leaves room for an offline signer, and a retry only moves the phase. The journeys that
sign outside the run therefore run on that genesis with its security parameter raised from 10 to 290 and its epochs lengthened to 900 slots, and nothing else changed (@externalWindowGenesis@ of @offchain\/flake.nix@,
cmp-checked against the pinned one; k 290 and f 1 make @h = ceil (3k\/f)@ 870 slots, so a body built at phase 31 lives 1,768 slots and one built at phase 599 lives 1,200), and they do not tune a sleep:
'awaitStagingPhase' waits, on a condition read from the chain (the facade's published genesis and the tip), until 'minimumStagedLifetime' slots or more lie between the tip and the bound of a body built at it (any tip from phase 31 to 599; the command builds the body some slots later, with a bound no earlier, so from its build it lives somewhat less; the rule is
'stagedLifetime' of the bundle-inspection library, Singular's horizon rule, tested at the boundaries there). What each part of a step is allowed is there too ('partAllowance', from run 51027059931: eleven staged steps,
staging 206 to 631 slots, the bundle check and the four refused copies 161 to 426, signing and handing over at least 55 in one). 'judgeWindow' asserts from the receipt, before anything is signed, that every body's bound
covers what is still to run after the staging ('needsAfterStaging') and, again, before the signing ('needsBeforeSigning'), naming each number, and fails loudly with the bound, the tip and the times. Each part prints the
slots it took against the slots it was allowed, pass or fail, in the log and in @part-times.txt@ of the step's public evidence.

The bound is fixed when the body is built, and the staging, the bundle check and the four refused copies take a time that depends on the runner: on a loaded one the bound has passed, or come within the slots the rest of the step needs, before anything is signed. The product's refusal is right, and a person who meets it stages again. The 100-slot epoch that once made a second staging pointless is gone: on the 900-slot epoch a fresh phase gives a fresh long bound. So 'externalStep' stages again when, and only when, the window is short ('WindowShort': the bundle and the receipt agree and the time is what is missing), at most 'maxStagingAttempts' times in all. A second staging needs two things of Singular, read at the pinned revision (where its own request-command test refuses a second write before the deadline, naming the bundle, and builds anew at it): the bundle file is created exclusively, so each attempt names a new path; and a write stops at status 19 on a bundle still waiting for signatures until the chain's tip reaches the nearest upper bound of its bodies, at which Singular marks it dead and builds anew (@Reconcile.hs@, @reconcileBundles@ and @refuseUnreconciled@; there is no command that discards it). The step therefore waits for the tip to reach that bound ('awaitTipAtOrPast'), waits for the staging phase again, stages a fresh bundle and repeats every check. Every exclusive output of the command (the bundle, and the value of any flag of its line whose name ends in @-out@, such as the attestation reference of @attestation publish@) has a name of its own at each attempt, and the files of the attempt that is signed are moved to the paths the command line names. A refusal of an attempt that is not about its window (a wallet that moved, a witness on a staged body, a submission that was forwarded) fails the step at once, before a short window may start another attempt ('attemptOutcome'). Every refused attempt keeps its full window line in the step's public evidence (@window-refusals.txt@, beside @phase-waits.txt@), and the final failure names every attempt. Any other failure (an exit code, a receipt, a decode, a check's refusal, the submission counts, a moved wallet, a window the receipt and the bundle disagree about) fails at once and is not tried again.
-}

-- | What the chain publishes of its time: the epoch's length in slots, @ceil (3k\/f)@ slots, and the slot's length in seconds.
data ChainTiming = ChainTiming
    { timingEpoch :: Integer
    , timingHorizon :: Integer
    , timingSlotSeconds :: Double
    }

-- | The timing of the chain the journey runs on, from the directory its commands are given with @--network-time@ (the genesis the node runs, as the facade publishes it).
chainTimingOf :: ExternalWorld -> IO ChainTiming
chainTimingOf world = do
    directory <- case dropWhile (/= "--network-time") (worldProvider world) of
        _ : d : _ -> pure d
        _ -> fail "the journey's provider flags name no --network-time directory"
    value <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
    let stated key = case value of
            Object o | Just (Number n) <- KeyMap.lookup key o -> pure n
            _ -> fail ("the chain's published genesis states no " <> show key)
    epoch <- stated "epochLength"
    k <- stated "securityParam"
    f <- stated "activeSlotsCoeff"
    slotLength <- stated "slotLength"
    pure ChainTiming{timingEpoch = round epoch, timingHorizon = ceiling (3 * toRational k / toRational f), timingSlotSeconds = realToFrac slotLength}

{- | Wait, on a condition read from the chain, until 'minimumStagedLifetime' slots or more lie between the tip and the bound of a body built at it ('admitsStaging', on Singular's horizon rule):
any such phase of the epoch starts a step, not only the first one. Single wait, no retry: it fails at once when no phase of this chain's epochs leaves that many,
and when the phase does not come within two epochs of the chain's time. The wait is kept in the step's public evidence. Returns the slot it admitted, which the
staging is timed from.
-}
awaitStagingPhase :: ExternalWorld -> String -> IO Integer
awaitStagingPhase world label = do
    timing <- chainTimingOf world
    let epoch = timingEpoch timing
        horizon = timingHorizon timing
        limit = 2 * fromIntegral epoch * timingSlotSeconds timing + 30 :: Double
    unless (any (admitsStaging epoch horizon) [0 .. epoch - 1]) $
        fail (label <> ": no phase of an epoch of " <> show epoch <> " slots, with a horizon of " <> show horizon <> ", leaves a staged body " <> show minimumStagedLifetime <> " slots")
    started <- getPOSIXTime
    let loop = do
            tip <- worldTipSlot world
            if admitsStaging epoch horizon tip
                then pure tip
                else do
                    now <- getPOSIXTime
                    when (realToFrac (now - started) > limit) $
                        fail (label <> ": the tip never reached a phase of " <> show epoch <> " that leaves a staged body " <> show minimumStagedLifetime <> " slots within " <> show limit <> " s (tip " <> show tip <> ")")
                    threadDelay 100_000
                    loop
    tip <- loop
    finished <- getPOSIXTime
    let waited = realToFrac (finished - started) :: Double
        line = label <> ": staging begins at tip slot " <> show tip <> ", phase " <> show (tip `mod` epoch) <> " of " <> show epoch <> " (a body built here lives " <> show (stagedLifetime epoch horizon tip) <> " slots, at least " <> show minimumStagedLifetime <> "); waited " <> show waited <> " s"
    dbg line
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/phase-waits.txt") (line <> "\n")
    pure tip

-- | The line a part of a step came to, in the log and in the step's public evidence, printed whether the part passed or failed.
keepPartTime :: ExternalWorld -> String -> IO ()
keepPartTime world line = do
    dbg line
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/part-times.txt") (line <> "\n")

{- | Judge, from the receipt and before anything is signed, that one integral upper bound is bound to each staged body (the identities and deadlines of the bundle file, which
Singular proves against the bodies) and that the nearest lies at least the slots the rest of the step needs after the tip as it is now. Nothing when the window holds. When it
does not, the verdict and the full line that says why: the bound, the tip, the times and the numbers, every refusal named. The bounds are not reduced to a minimum before each is
bound: a missing, non-numeric, fractional or unmatched one is a refusal, and a refusal of that kind is not a short window (see 'restageAfter').
-}
judgeWindow :: ExternalWorld -> String -> String -> Value -> Bundle -> [(String, Integer)] -> IO (Maybe (WindowVerdict, String))
judgeWindow world label moment receipt bundle needs = do
    tip <- worldTipSlot world
    now <- getPOSIXTime
    let stated = receiptStatedBodies receipt
        bodies = [(Text.pack (hexOf (bundleTxIdentity entry)), bundleTxDeadline entry) | entry <- toList (bundleTransactions bundle)]
        needed = sum (map snd needs)
        named = intercalate " + " [name <> " " <> show n | (name, n) <- needs]
        verdict = windowVerdict bodies stated tip needed
        said = label <> " (" <> moment <> "): tip slot " <> show tip <> ", validity upper bounds " <> show (map snd stated) <> ", the nearest leaves " <> (case [b | (_, Just b) <- stated] of [] -> "no slot (no bound)"; bounds -> show (minimum bounds - tip) <> " slots") <> "; needed " <> show needed <> " (" <> named <> ")"
        reasons = case verdict of
            WindowHolds -> []
            WindowShort _ reason -> [reason]
            WindowRefused refusals -> refusals
    dbg said
    pure $
        if null reasons
            then Nothing
            else Just (verdict, said <> "; at " <> show (round now :: Integer) <> " (epoch seconds): " <> Text.unpack (Text.intercalate "; " reasons))

-- | Keep one line in the step's public evidence, beside the waits of 'awaitStagingPhase': the window refusals of the attempts that were staged again.
keepWindowRefusal :: ExternalWorld -> String -> IO ()
keepWindowRefusal world line =
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/window-refusals.txt") (line <> "\n")

{- | Wait, on a condition read from the chain, until the tip is at or past this slot: the nearest upper bound of a bundle that was refused, at which Singular counts it dead and the
next write builds anew instead of stopping on it. Single wait, no retry: it fails when the slot does not come in twice the time the chain's own slot length gives, and sixty seconds.
The wait is kept in the step's public evidence.
-}
awaitTipAtOrPast :: ExternalWorld -> String -> Integer -> IO ()
awaitTipAtOrPast world label slot = do
    timing <- chainTimingOf world
    started <- getPOSIXTime
    first <- worldTipSlot world
    let limit = 2 * fromIntegral (max 0 (slot - first)) * timingSlotSeconds timing + 60 :: Double
        loop = do
            tip <- worldTipSlot world
            if tip >= slot
                then pure tip
                else do
                    now <- getPOSIXTime
                    when (realToFrac (now - started) > limit) $
                        fail (label <> ": the tip never reached slot " <> show slot <> " within " <> show limit <> " s (tip " <> show tip <> ")")
                    threadDelay 100_000
                    loop
    tip <- loop
    finished <- getPOSIXTime
    let line = label <> ": the tip is at slot " <> show tip <> ", at or past " <> show slot <> ", the nearest upper bound of the refused bundle; waited " <> show (realToFrac (finished - started) :: Double) <> " s"
    dbg line
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/phase-waits.txt") (line <> "\n")

{- | The time, in milliseconds since the epoch, at which the slot the chain's tip is in starts: the system start of the genesis the facade publishes plus the tip's slot times the
slot's length. This is the chain's own time evidence, which @ckeri registry return@ reads (@returnWindow@, RegistryChain.hs: the deadline is reached when the tip's slot starts at or after it).
-}
chainTipStartMs :: ExternalWorld -> IO Integer
chainTipStartMs world = do
    directory <- case dropWhile (/= "--network-time") (worldProvider world) of
        _ : d : _ -> pure d
        _ -> fail "the journey's provider flags name no --network-time directory"
    value <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
    start <- case value of
        Object o | Just (String s) <- KeyMap.lookup "systemStart" o -> iso8601ParseM (Text.unpack s)
        _ -> fail "the chain's published genesis states no systemStart"
    slotLength <- case value of
        Object o | Just (Number n) <- KeyMap.lookup "slotLength" o -> pure (round (n * 1000))
        _ -> fail "the chain's published genesis states no slotLength"
    tip <- worldTipSlot world
    pure (round (utcTimeToPOSIXSeconds start * 1000) + tip * slotLength)

{- | Wait, on the condition the return's refusal names, read from the chain: until the slot the tip is in starts at or after the request's process deadline. A condition on the chain's
time, not a poll of the command: the command is then called, and when it refuses for a reason of the product the caller fails loudly with the deadline, the tip's time and the refusal, and never calls it again for that. Only a short validity window before signing stages the return again ('externalStep' does that, and nothing else).
-}
awaitChainPastDeadline :: ExternalWorld -> String -> Integer -> IO ()
awaitChainPastDeadline world label deadlineMs = do
    started <- getPOSIXTime
    first <- chainTipStartMs world
    let limit = fromIntegral (max 0 (deadlineMs - first)) / 1_000 + 180 :: Double
        loop = do
            tipStart <- chainTipStartMs world
            if tipStart >= deadlineMs
                then pure tipStart
                else do
                    now <- getPOSIXTime
                    when (realToFrac (now - started) > limit) $
                        fail (label <> ": the chain's tip time " <> show tipStart <> " ms never reached the request's deadline " <> show deadlineMs <> " ms within " <> show limit <> " s")
                    threadDelay 200_000
                    loop
    tipStart <- loop
    finished <- getPOSIXTime
    let line = label <> ": the tip's slot starts at " <> show tipStart <> " ms, at or after the request's deadline " <> show deadlineMs <> " ms; waited " <> show (realToFrac (finished - started) :: Double) <> " s"
    dbg line
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/phase-waits.txt") (line <> "\n")

{- | What one staging of an external step leaves for the rest of it: the bundle and where it was written, its receipt, the inspection report, the decoded bodies and the provider's
submission count after the staging, the inspection and the controls.
-}
data StagedBundle
    = StagedBundle
        -- | the attempt that staged it, counted from 1
        Int
        -- | where the bundle was written
        FilePath
        -- | the receipt of the staging, as printed
        String
        -- | the receipt, decoded
        Value
        -- | the bundle's bytes
        BS.ByteString
        -- | the inspection report
        String
        -- | the bodies, in order
        [ConwayTx]
        -- | the provider's submission count after the staging and the inspection
        Int
        -- | the count immediately before signing, after the controls
        Int

{- | The harness-only variable that makes the first staging of every external step lose its window on purpose, so that the re-staging of 'externalStep' is exercised on a real chain:
its value is the number of slots the nearest upper bound may still leave when the window is judged before signing (a negative value lets the bound pass). Unset in every hosted job,
and in the sandbox of a flake check, which gives a build no variable of the caller.
-}
windowLossVariable :: String
windowLossVariable = "KERI_E2E_WINDOW_LEFT_SLOTS"

-- | Wait until the nearest upper bound of the receipt leaves at most the given slots after the tip, the loss of window the variable asks for. Only the harness waits here: the product is not touched.
injectWindowLoss :: ExternalWorld -> String -> Value -> Integer -> IO ()
injectWindowLoss world label receipt left = do
    nearest <- case [b | (_, Just b) <- receiptStatedBodies receipt] of
        [] -> fail (label <> ": " <> windowLossVariable <> " is set and the receipt states no upper bound")
        bounds -> pure (minimum bounds)
    started <- getPOSIXTime
    let loop = do
            tip <- worldTipSlot world
            if nearest - tip <= left
                then pure tip
                else do
                    now <- getPOSIXTime
                    when (realToFrac (now - started) > (600 :: Double)) $
                        fail (label <> ": the tip never came within " <> show left <> " slots of the bound " <> show nearest <> " (tip " <> show tip <> ")")
                    threadDelay 100_000
                    loop
    tip <- loop
    dbg (label <> ": " <> windowLossVariable <> " = " <> show left <> ": the window is lost on purpose, the tip is at slot " <> show tip <> ", the nearest upper bound " <> show nearest)

{- | One write command through the external route, as a wallet owner takes it: the command stages its transactions in a bundle for a signer's address and
sends none (exit 19, the waiting-for-signatures receipt), the bundle is inspected against the live chain (the helper must pass it, and refuse a
violated copy), the signer's vault witnesses it offline, and Singular's own submit sends it. The transactions of the bundle are returned, in order.

When the window of the staged bundle is short, before the inspection or before the signing (see 'judgeWindow'), nothing has been signed or sent and the step stages again, as the
module's documentation says: the tip is waited for to reach the nearest upper bound of the refused bundle, the staging phase is waited for again, a bundle is staged at a new path
and every check is made again; the exclusive outputs of the command take a path of their own at each attempt. At most 'maxStagingAttempts' stagings in all; every attempt that is refused keeps its window line in the evidence, and the failure names them all.
-}
externalStep ::
    (String -> [String] -> IO (ExitCode, String, String)) ->
    ExternalWorld ->
    (Addr -> IO Integer) ->
    String ->
    [String] ->
    OfflineSigner ->
    IO [ConwayTx]
externalStep run world lovelaceOf = externalStepJudged run world lovelaceOf Nothing (\_ _ _ -> pure ())

{- | 'externalStep' with a judgment of the caller's own over each staged bundle: it is given the attempt, the path the bundle was written to and its bodies, after the
step's own inspection and before the window is judged for the signing, so nothing is signed that it did not pass. The slots, when given, are the loss of the first window that
'windowLossVariable' asks for.
-}
externalStepJudged ::
    (String -> [String] -> IO (ExitCode, String, String)) ->
    ExternalWorld ->
    (Addr -> IO Integer) ->
    Maybe Integer ->
    (Int -> FilePath -> [ConwayTx] -> IO ()) ->
    String ->
    [String] ->
    OfflineSigner ->
    IO [ConwayTx]
externalStepJudged run world lovelaceOf lost judgment label args signer = do
    let stem = map (\c -> if c `elem` (" /:" :: String) then '-' else c) label
        witnessDir = worldWork world </> (stem <> ".witnesses")
    addressText <- either fail pure (testAddressText (offlineAddress signer))
    before <- lovelaceOf (offlineAddress signer)
    sentBefore <- worldSubmissions world
    asked <- lookupEnv windowLossVariable >>= traverse (maybe (fail (windowLossVariable <> " is not a number of slots")) pure . readMaybe)
    let injected = lost <|> asked
    let
        attemptLabel attempt = if attempt == 1 then label else label <> ", attempt " <> show (attempt :: Int)
        -- a part of a step, with the slots it took printed against its allowance, whether it passes or fails
        timed :: String -> StepPart -> IO a -> IO a
        timed = timedPart (worldTipSlot world) (keepPartTime world)
        -- one staging, and every check that comes before the signing; the checks that read the chain's time wait for a window that holds
        stage attempt earlier = do
            let stepLabel = attemptLabel attempt
                bundlePath = attemptPath attempt (worldWork world </> stem <> ".bundle")
            admitted <- awaitStagingPhase world stepLabel
            -- the staging: the command, what it wrote, and what shows that it sent nothing
            (out, receiptValue, bytes, bundle, transactions, untouched) <- timedPartFrom admitted (worldTipSlot world) (keepPartTime world) stepLabel Staging $ do
                (code, out, err) <- run (stepLabel <> ", staged for " <> addressText) (attemptArguments attempt args <> ["--wallet-address", addressText, "--bundle", bundlePath])
                unless (code == ExitFailure 19) $ fail (stepLabel <> ": the staged command did not exit 19: " <> show code <> "\n" <> err <> take 400 out)
                receiptValue <- case eitherDecodeStrict' (B8.pack out) of
                    Right v@(Object receipt)
                        | Just pending <- KeyMap.lookup "pendingBundle" receipt ->
                            fail (stepLabel <> ": the command stopped on a bundle still waiting for signatures, built nothing and wrote no bundle: " <> take 600 (B8.unpack (BSL.toStrict (encode pending))))
                        | KeyMap.lookup "outcome" receipt == Just (String "waiting-for-signatures") -> pure v
                    _ -> fail (stepLabel <> ": the staged command printed no waiting-for-signatures receipt: " <> take 400 out)
                bytes <- BS.readFile bundlePath
                bundle <- either (fail . (stepLabel <>) . (": the bundle is refused: " <>) . show) pure (decodeBundle bytes)
                -- the identities and deadlines the bundle records are proved against the bodies themselves (Singular's offline check): every identity is the hash of its body, every recorded deadline the body's upper bound
                either (fail . (stepLabel <>) . (": the bundle's recorded identities and deadlines are not those of its bodies: " <>) . show) pure (checkBundle bundle)
                -- and it is of version 2: it carries the transactions that made what its bodies use, so a signer can see what it spends with no chain
                unless (maybe False (not . null) (bundleProducers bundle)) $ fail (stepLabel <> ": the staged bundle is not of version 2 with the producers of what it uses")
                transactions <-
                    either (fail . (stepLabel <>) . (": a body does not decode: " <>)) pure $
                        traverse (decodeTransactionEnvelope . bundleTxEnvelope) (toList (bundleTransactions bundle))
                after <- lovelaceOf (offlineAddress signer)
                sentNow <- worldSubmissions world
                -- what this attempt shows that is not about its window, judged before the window may start another attempt: the wallet is where it was, the staged bodies are unsigned (not one of them
                -- carries a key witness, ordinary or bootstrap), and no submission left for the provider's node
                let untouched =
                        ["the wallet moved before anything was signed" | before /= after]
                            <> [ "the staged body " <> Text.pack (show position) <> " carries a signing witness before anything was signed"
                               | (position, tx) <- zip [1 :: Int ..] transactions
                               , not (null (tx ^. witsTxL . addrTxWitsL) && null (tx ^. witsTxL . bootAddrTxWitsL))
                               ]
                            <> countsOf (sentBefore, sentNow, sentNow)
                pure (out, receiptValue, bytes, bundle, transactions, untouched)
            -- the window of every body, before the inspection, the signing and the submit: the numbers are named in the failure
            afterStaging <- judgeWindow world stepLabel "after staging" receiptValue bundle needsAfterStaging
            settle attempt earlier afterStaging untouched $ do
                (report, sentStaged) <- timed stepLabel Inspection $ do
                    -- the owner's check, before signing: Singular's own check of every body against the live parameters, the tip and the outputs it names (it reads, opens no key, sends nothing)
                    (checked, report, checkErr) <- Proc.readProcessWithExitCode (worldSingular world) (["bundle-check"] <> worldProvider world <> [bundlePath]) ""
                    unless (checked == ExitSuccess) $ fail (stepLabel <> ": the pre-signing check refused the bundle: " <> take 30_000 report <> checkErr)
                    -- nothing has left for the provider's node: the submissions it forwarded are as many as before the command ran, after the staging and the check
                    sentStaged <- worldSubmissions world
                    -- the check can fail: a copy of the bundle with one thing wrong is refused at the check it names, at the violated body and at no earlier one
                    forM_ ["fee-zero", "validity-expired", "input-invented", "payer-unknown"] $ \control -> refusedAtItsCheck world stepLabel bundlePath control
                    judgment attempt bundlePath transactions
                    pure (report, sentStaged)
                -- the loss of window the variable asks for, on the first staging only
                forM_ injected $ \left -> when (attempt == 1) $ injectWindowLoss world stepLabel receiptValue left
                -- and again immediately before signing, now that the check and its controls are done: the signing, the handing over and the margin are still covered
                beforeSigning <- judgeWindow world stepLabel "before signing" receiptValue bundle needsBeforeSigning
                -- the count again, after every probe and immediately before signing: still the count before the command ran
                sentSigning <- worldSubmissions world
                settle attempt earlier beforeSigning (countsOf (sentBefore, sentStaged, sentSigning)) $
                    pure (StagedBundle attempt bundlePath out receiptValue bytes report transactions sentStaged sentSigning)
        -- the counts of the provider's submissions must show none forwarded since the command began
        countsOf counts@(first, staged, signing) =
            let refusals = preSigningCountRefusals first staged signing
             in refusals <> ["counts " <> Text.pack (show counts) | not (null refusals)]
        -- the end of an attempt's checks: a refusal that is not the window's fails the step at once, whatever the window shows; else the window decides, to go on, to stage again or to fail
        settle attempt earlier judged others proceed = do
            let verdict = maybe WindowHolds fst judged
                said = maybe "" snd judged
                attemptLine = "attempt " <> show attempt <> " of " <> show maxStagingAttempts <> ": " <> said
                everyAttempt = intercalate "; " (earlier <> [attemptLine | not (null said)])
            forM_ judged $ \_ -> keepWindowRefusal world attemptLine
            case attemptOutcome attempt others verdict of
                AttemptProceeds -> proceed
                AttemptFailsOn reasons ->
                    fail (label <> ", attempt " <> show attempt <> ": " <> Text.unpack (Text.intercalate "; " reasons) <> "; nothing is signed" <> (if null everyAttempt then "" else "; " <> everyAttempt))
                AttemptStagesAgainAfter slot -> do
                    dbg (label <> ": " <> attemptLine <> "; nothing was signed or sent, staging again once the tip is at slot " <> show slot)
                    awaitTipAtOrPast world label slot
                    stage (attempt + 1) (earlier <> [attemptLine])
                AttemptFailsOnWindow -> fail (label <> ": the validity window did not hold; nothing is signed; " <> everyAttempt)
    StagedBundle attempt bundlePath out receiptValue bytes report transactions sentStaged sentSigning <- stage 1 []
    -- the command's exclusive outputs of the attempt that holds the signed bundle are where the caller reads them: the path the command line names
    when (attempt > 1) $ forM_ (exclusiveOutputs args) $ \path -> Dir.renameFile (attemptPath attempt path) path
    timed (attemptLabel attempt) SigningAndHandingOver $ do
        (signed, _, signErr) <-
            Proc.readProcessWithExitCode
                "ckeri"
                ["wallet", "sign", bundlePath, "--signing-key-vault", offlineVault signer, "--passphrase-fd", "0", "--out", witnessDir]
                (externalPassphrase <> "\n")
        unless (signed == ExitSuccess) $ fail (label <> ": ckeri wallet sign failed: " <> signErr)
        (submitted, submitOut, submitErr) <- Proc.readProcessWithExitCode "ckeri" (["wallet", "submit", bundlePath, "--witnesses", witnessDir] <> worldProvider world) ""
        unless (submitted == ExitSuccess) $ do
            tipNow <- worldTipSlot world
            timeNow <- getPOSIXTime
            fail (label <> ": ckeri wallet submit failed at tip slot " <> show tipNow <> " (epoch seconds " <> show (round timeNow :: Integer) <> "), the validity upper bounds of the bundle " <> show (map snd (receiptStatedBodies receiptValue)) <> ": " <> take 600 submitErr <> take 600 submitOut)
    sentAfter <- worldSubmissions world
    unless (null (postSubmitCountRefusals sentSigning sentAfter (length transactions))) $
        fail (label <> ": " <> Text.unpack (Text.intercalate "; " (postSubmitCountRefusals sentSigning sentAfter (length transactions))) <> " (counts " <> show (sentSigning, sentAfter, length transactions) <> ")")
    -- the public evidence of the step, kept before the journey cleans up: no key, no vault, no passphrase
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        let counts = BSL.toStrict (encode (object ["before-command" .= sentBefore, "after-staging-and-inspection" .= sentStaged, "before-wallet-sign" .= sentSigning, "after-submit" .= sentAfter, "transactions" .= length transactions]))
            kept = [("receipt.json", B8.pack out), ("bundle.json", bytes), ("inspection.json", B8.pack report), ("submission-counts.json", counts)]
        forM_ kept $ \(name, content) -> do
            when (B8.pack externalPassphrase `BS.isInfixOf` content) $ fail (label <> ": the evidence " <> name <> " holds a passphrase")
            BS.writeFile (directory <> "/" <> stem <> "." <> name) content
    dbg (label <> ": signed offline and submitted by ckeri wallet; " <> show (length transactions) <> " transaction(s); provider submissions " <> show sentBefore <> " -> " <> show sentStaged <> " -> " <> show sentSigning <> " -> " <> show sentAfter)
    pure transactions

{- | How many submissions the provider has forwarded to the node, from the provider's own exchange record (the actual submissions to the node and the
requests to its submission endpoint): the record must be there and every line of it must read.
-}
submissionCount :: FilePath -> IO Int
submissionCount socket = do
    settings <- eitherDecodeFileStrict (takeDirectory socket <> "/facade-settings.json") >>= either fail pure :: IO Value
    directory <- case settings of
        Object o | Just (String d) <- KeyMap.lookup "independentSourceDirectory" o -> pure (Text.unpack d)
        _ -> fail "the facade devnet's settings name no exchange record"
    let recordFile = directory <> "/independent-facade-sources.jsonl"
    present <- Dir.doesFileExist recordFile
    unless present $ fail ("the provider's exchange record is not at " <> recordFile)
    contents <- BS.readFile recordFile
    rows <- forM (filter (not . BS.null) (B8.lines contents)) $ \line ->
        either (\e -> fail ("an unreadable line in the provider's exchange record: " <> e)) pure (eitherDecodeStrict' line :: Either String Value)
    let text key o = case KeyMap.lookup key o of
            Just (String s) -> Just s
            _ -> Nothing
        isSubmission (Object o) =
            text "kind" o == Just "actual-node-submission"
                || (text "kind" o == Just "http-ledger-exchange" && maybe False (Text.isSuffixOf "/submittx") (text "path" o))
        isSubmission _ = False
    pure (length (filter isSubmission rows))

-- | The environment variable a journey needs, or a refusal that names it.
requiredEnvironment :: String -> IO String
requiredEnvironment name = lookupEnv name >>= maybe (fail (name <> " is not set")) pure

{- | What every journey of the external route starts from: the registry deployed (by key file, in run) on a chain, the three parties that sign offline
with their vaults, and the one step that takes a command through staging, inspection, offline signing and Singular's submit.
-}
data ExternalSetup = ExternalSetup
    { setupScratch :: FilePath
    , setupProvider :: Provider IO
    , setupBlueprint :: FilePath
    , setupNode :: [String]
    , setupFiles :: [String]
    , setupParameters :: ApplicationParameters
    , setupEnv :: CheckpointEnv
    , setupRecord :: Files.ReferenceRecord
    -- ^ the record of the deployment: which of the scripts the deployment published it names
    , setupStep :: String -> [String] -> OfflineSigner -> IO [ConwayTx]
    , setupJudgedStep :: Maybe Integer -> (Int -> FilePath -> [ConwayTx] -> IO ()) -> String -> [String] -> OfflineSigner -> IO [ConwayTx]
    -- ^ the step with a judgment over each staged bundle before the signing, and with the slots of the loss of its first window, when it is to lose it
    , setupRun :: String -> [String] -> IO (ExitCode, String, String)
    -- ^ a command run as it is, in the journey's working directory and state root: its exit status, its standard output and its standard error with the receipt's reason
    , setupWorld :: ExternalWorld
    , setupPayer :: OfflineSigner
    , setupFolder :: OfflineSigner
    , setupReturner :: OfflineSigner
    }

{- | The scripts the deployment published beyond the application, the state program, the checkpoint validator and the freshness attestation policy, as the overlay names
them: each under its label, with the hash the blueprint derives for the deployment. Which of them the deployment published is the record's to say (the booking attestation
and the hash proof policy are always there); the hashes are the deployment's, not the record's.
-}
publishedEntries :: Files.ReferenceRecord -> Tx.RegistryDeployment -> [(String, String, String)]
publishedEntries record deployment =
    [ entry "ckeri.booking-attestation-policy" (scriptsAttestation scripts)
    , entry "ckeri.hash-proof-policy" (DeploymentScript.observerHashProof (scriptsObservers scripts))
    ]
        <> [entry "ckeri.chunk-certificate-policy" certificate | Just _ <- [Files.recordChunkCertificate record], Just certificate <- [DeploymentScript.observerChunkCertificate (scriptsObservers scripts)]]
        <> [entry "ckeri.fact-policy" (attestationFact attested) | Just _ <- [Files.recordFactPolicy record], Just attested <- [Tx.deploymentPolicies deployment]]
        <> [entry "ckeri.change-policy" (attestationChange attested) | Just _ <- [Files.recordChangePolicy record], Just attested <- [Tx.deploymentPolicies deployment]]
        <> [entry "ckeri.claim-policy" (scriptsClaim scripts) | Just _ <- [Files.recordClaimPolicy record]]
  where
    scripts = Tx.deploymentScripts deployment
    entry label artifact = (label, "PaymentScript", hexOf (scriptHashBytes (DeploymentScript.artifactScriptHash artifact)))

-- | The two observers a conviction withdraws 0 lovelace from, as the overlay names them, with the hashes the blueprint derives for the deployment.
observerEntries :: Tx.RegistryDeployment -> [(String, String, String)]
observerEntries deployment =
    [ entry "ckeri.enforcement-observer" DeploymentScript.observerEnforcement
    , entry "ckeri.entitlement-observer" DeploymentScript.observerEntitlement
    ]
  where
    entry label observer = (label, "StakeScript", hexOf (scriptHashBytes (DeploymentScript.artifactScriptHash (observer (scriptsObservers (Tx.deploymentScripts deployment))))))

-- | Deploy the registry in run by key file and make the parties that will sign offline.
externalSetup :: FilePath -> LSQChannel -> LTxSChannel -> IO ExternalSetup
externalSetup socket lsq ltxs = do
    -- the bundles are staged under the chain's forecast: the chain must be the one of the journeys that sign outside the run (externalWindowGenesis: epochs of 900 slots and the security parameter 290, as the block above states)
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    blueprintPath <- resolveAttestedBlueprintPath
    singularBinary <- requiredEnvironment "KERI_SINGULAR"
    controlBinary <- requiredEnvironment "KERI_BUNDLE_CONTROL"
    keptEvidence <- lookupEnv "KERI_EXTERNAL_EVIDENCE"
    let provider = mkN2CProvider lsq
        terms = externalJourneyTerms
        params' = registryParameters terms
        timeoutSeconds = 300 :: Int
    scratch <- freshScratch "registry-external"
    let workDir = scratch </> "work"
        payerKeyFile = scratch </> "payer.skey"
        payerVaultFile = scratch </> "payer.vault"
        folderVaultFile = scratch </> "folder.vault"
        returnerVaultFile = scratch </> "returner.vault"
        identityFile = workDir </> "release-identity.json"
        recordFile = workDir </> "reference-outputs.json"
    Dir.createDirectory workDir
    writeFile payerKeyFile (signingKeyEnvelope genesisSignKey)
    sealVaultOf genesisSignKey payerVaultFile externalPassphrase
    sealVaultOf folderKey folderVaultFile externalPassphrase
    sealVaultOf terminationFolderKey returnerVaultFile externalPassphrase
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let world = ExternalWorld workDir providerFlags singularBinary controlBinary (submissionCount socket) (withinSecs 30 "chain tip" (queryLedgerSnapshot provider) >>= \snapshot -> let SlotNo n = ledgerTipSlot snapshot in pure (fromIntegral n)) keptEvidence
        node = providerFlags <> ["--blueprint", blueprintPath]
        term name value = [name, show (value :: Integer)]
        deployArgs =
            ["registry", "deploy"]
                <> node
                <> ["--signing-key", payerKeyFile]
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> ["--release-identity-out", identityFile, "--reference-record-out", recordFile]
        runCkeri label args =
            withinSecs (timeoutSeconds * 10) label $ do
                (code, out, err) <-
                    Proc.readCreateProcessWithExitCode
                        (Proc.proc "ckeri" args){Proc.cwd = Just workDir, Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)}
                        ""
                dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
                pure (code, out, withReceiptReason out err)
    (deployCode, deployOut, _) <- runCkeri "ckeri registry deploy" deployArgs
    unless (deployCode == ExitSuccess) $ fail ("ckeri registry deploy failed: " <> show deployCode)
    -- the registry is named by the state token the deploy printed, as a party that holds no file of the deployment names it
    token <- stateTokenSpellingOfReceipt deployOut
    (identity, deployedRecord) <- Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    pure
        ExternalSetup
            { setupScratch = scratch
            , setupProvider = provider
            , setupBlueprint = blueprintPath
            , setupNode = node
            , setupFiles = tokenFlags token
            , setupParameters = params'
            , setupEnv = env0
            , setupRecord = deployedRecord
            , setupStep = externalStep runCkeri world (walletLovelace provider)
            , setupJudgedStep = externalStepJudged runCkeri world (walletLovelace provider)
            , setupRun = runCkeri
            , setupWorld = world
            , setupPayer = OfflineSigner genesisAddr payerVaultFile
            , setupFolder = OfflineSigner folderAddress folderVaultFile
            , setupReturner = OfflineSigner terminationFolderAddress returnerVaultFile
            }

-- | The one booked request among the outputs of a bundle's bodies, with the reference it has on the chain.
bookedIn :: String -> [ConwayTx] -> IO (TxIn, RegistrationData)
bookedIn label transactions =
    case [ (TxIn (txIdTx tx) (TxIx (fromIntegral ix)), booking)
         | tx <- transactions
         , (ix, out) <- zip [0 :: Int ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
         , Just booking <- [registrationOfOutput out]
         ] of
        [one] -> pure one
        found -> fail (label <> ": the bundle's bodies create " <> show (length found) <> " booked requests, not one")

{- | The booking, the fold and the return of the registry journey, each through the external route: the commands stage, the owner inspects, the vault of each
party signs offline and Singular sends. What the in-run commands print (the booking's output, the delivered checkpoint, the refund) is read from the
bundle's own bodies and from the chain.
-}
registryExternalJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryExternalJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    exportPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    exportBytes <- BS.readFile exportPath
    export <- either fail pure (parseInceptionExport exportBytes)
    let provider = setupProvider setup
        env0 = setupEnv setup
        params' = setupParameters setup
        step = setupStep setup
        node = setupNode setup
        files = setupFiles setup
        key = checkpointKey env0 export
        registerArgs = ["registry", "register"] <> node <> files <> ["--kli-export", exportPath]
        foldArgs request = ["registry", "fold"] <> node <> files <> ["--pending", requestText request]
        returnArgs request = ["registry", "return"] <> node <> files <> ["--request", requestText request]
        read' ref = do
            found <- withinSecs 30 "query output" (queryUTxOByTxIn provider (Set.singleton ref))
            requireJust "the node holds no such output" (Map.lookup ref found)
        booked label = do
            transactions <- step label registerArgs (setupPayer setup)
            (ref, booking) <- bookedIn label transactions
            onChain <- read' ref
            unless (registrationOfOutput onChain == Just booking) $ fail (label <> ": the chain holds another output than the bundle's booking")
            unless (requestKey booking == key) $ fail (label <> ": the booked request is not the one the export names")
            unless (requestDeposit booking == registryInitialFloor (envTerms env0)) $ fail (label <> ": the deposit is not the registry's initial floor")
            pure (ref, booking)
    (firstRef, firstBooking) <- booked "first booking, external"
    (secondRef, _) <- booked "second booking of the same identity, external"
    unless (firstRef /= secondRef) $ fail "the two bookings are one output"
    -- the first booking is folded by the other wallet from the registry's public history, signed offline from its vault
    _ <- step "fold of the first booking, external" (foldArgs firstRef) (setupFolder setup)
    activeOutputs <- withinSecs 30 "query the checkpoint address" (queryUTxOs provider (roleAddress env0 Active))
    delivered <- case [out | (_, out) <- activeOutputs, holdsRegistrationToken env0 export out] of
        [one] -> pure one
        found -> fail ("the checkpoint address holds " <> show (length found) <> " outputs with the active token, not one")
    unless (unCoin (delivered ^. coinTxOutL) == requestDeposit firstBooking) $ fail "the delivered checkpoint does not hold the committed deposit"
    unless (inlineDatumOf delivered == Just (requestInitialDatum firstBooking)) $ fail "the delivered checkpoint does not carry the committed datum"
    stateOutputs <- withinSecs 30 "query the registry state" (queryUTxOs provider (Tx.stateAddress (deploymentOf env0)))
    unless (any (\(_, out) -> inlineDatumOf out == Just (stateDatum (registryRoot [key]))) stateOutputs) $
        fail "the registry's root is not the root of the one registered key"
    -- after the deadline of the second booking a third wallet returns it, signed offline: the refund address receives everything but the tip
    secondOutput <- read' secondRef
    secondBooking <- requireJust "the second booking is not a request" (registrationOfOutput secondOutput)
    let secondDeadline = requestProcessDeadline secondBooking
        refundExpected = unCoin (secondOutput ^. coinTxOutL) - minimumTip params'
        -- the return is called after the condition its refusal names has held on the chain (the tip's slot starts at or after the request's process deadline); a refusal of the product fails the journey at once, and only a short validity window before signing stages the return again, inside the step
        returnAfterDeadline = do
            awaitChainPastDeadline (setupWorld setup) "return of the second booking, external" secondDeadline
            attempt <- try @SomeException (step "return of the second booking, external" (returnArgs secondRef) (setupReturner setup))
            case attempt of
                Right transactions -> pure transactions
                Left failure -> do
                    tipStart <- chainTipStartMs (setupWorld setup)
                    fail ("return of the second booking, external: refused after the chain reached the deadline: the request's deadline " <> show secondDeadline <> " ms, the tip's slot starts at " <> show tipStart <> " ms: " <> show failure)
    refundBefore <- walletLovelace provider genesisAddr
    returnerBefore <- walletLovelace provider terminationFolderAddress
    returned <- returnAfterDeadline
    refundAfter <- walletLovelace provider genesisAddr
    returnerAfter <- walletLovelace provider terminationFolderAddress
    returnFee <- case returned of
        [one] -> pure (unCoin (one ^. bodyTxL . feeTxBodyL))
        found -> fail ("the return stages " <> show (length found) <> " transactions, not one")
    unless (refundAfter - refundBefore == refundExpected) $ fail "the refund address did not gain exactly the request's lovelace less the tip"
    unless (returnerAfter - returnerBefore == minimumTip params' - returnFee) $ fail "the returner did not gain exactly the tip less the fee"
    spentRequest <- withinSecs 30 "query the returned request" (queryUTxOByTxIn provider (Set.singleton secondRef))
    unless (Map.null spentRequest) $ fail "the returned request is still unspent"
    Dir.removeDirectoryRecursive (setupScratch setup)

{- | The return of a booked request after its deadline, judged before it is signed: the returner's wallet runs the rule package @ckeri registry rules-package@ writes for the registry over the staged bundle, with the
returner's own overlay. The result takes a label, the loss of the first window when the step is to stage twice, the whole address the booking must name and the request; it returns the attempts the rules judged. The
chain must hold the transaction the rules judged last, with one output at that whole address, and the address must gain exactly the request's lovelace less the tip.
-}
judgedReturns :: ExternalSetup -> IO (String -> Maybe Integer -> Addr -> (TxIn, RegistrationData) -> IO [Int])
judgedReturns setup = do
    let provider = setupProvider setup
        params' = setupParameters setup
        node = setupNode setup
        files = setupFiles setup
        work = worldWork (setupWorld setup)
        returnArgs request = ["registry", "return"] <> node <> files <> ["--request", requestText request]
        read' ref = do
            found <- withinSecs 30 "query output" (queryUTxOByTxIn provider (Set.singleton ref))
            requireJust "the node holds no such output" (Map.lookup ref found)
        wallet label args input = do
            (code, out, err) <- withinSecs 600 label (Proc.readProcessWithExitCode "ckeri" ("wallet" : args) input)
            dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
            pure (code, out, err)
        wallet' label args input = do
            (code, out, err) <- wallet label args input
            unless (code == ExitSuccess) $ fail (label <> " exited " <> show code <> ": " <> take 900 err <> take 900 out)
            pure out
    let packagePath = work </> "step-package"
        overlayPath = work </> "returner.overlay.ttl"
    (packageCode, _, packageErr) <- setupRun setup "rules package" (["registry", "rules-package"] <> node <> files <> ["--package-out", packagePath])
    unless (packageCode == ExitSuccess) $ fail ("the rules package is not written: " <> take 900 packageErr)
    overlay <- wallet' "the returner's overlay" ["local-overlay", "--signing-key-vault", offlineVault (setupReturner setup), "--passphrase-fd", "0", "--network-magic", "42"] (externalPassphrase <> "\n")
    writeFile overlayPath overlay
    let settled label address = sum . map (unCoin . (^. coinTxOutL) . snd) <$> withinSecs 30 (label <> ": query the refund address") (queryUTxOs provider address)
        -- LOST is the loss of the first window, when the step is to stage twice; the result is the attempts the rules judged
        returned label lost address (ref, booking) = do
            request <- read' ref
            unless (requestRefundAddress booking == Tx.plutusAddressOf address) $ fail (label <> ": the booking does not name that refund address, stake part included")
            before <- settled label address
            awaitChainPastDeadline (setupWorld setup) ("return " <> label) (requestProcessDeadline booking)
            judged <- newIORef []
            let judgment attempt bundlePath transactions = do
                    let name = "rules over the return " <> label <> ", attempt " <> show attempt
                    (code, out, err) <- wallet name ["bundle", "check", bundlePath, "--rules", packagePath, "--local-overlay", overlayPath] ""
                    unless (code == ExitSuccess) $ fail (name <> ": the rules refuse an honest return: " <> show code <> ": " <> take 3000 (out <> err))
                    modifyIORef' judged ((attempt, map txIdTx transactions) :)
            transactions <- setupJudgedStep setup lost judgment ("return " <> label) (returnArgs ref) (setupReturner setup)
            one <- case transactions of
                [single] -> pure single
                found -> fail (label <> ": the return stages " <> show (length found) <> " transactions, not one")
            after <- settled label address
            unless (after - before == unCoin (request ^. coinTxOutL) - minimumTip params') $ fail (label <> ": the refund address did not gain exactly the request's lovelace less the tip")
            refund <- case [TxIn (txIdTx one) (TxIx (fromIntegral ix)) | (ix, out) <- zip [0 :: Int ..] (toList (one ^. bodyTxL . outputsTxBodyL)), out ^. addrTxOutL == address] of
                [output] -> pure output
                found -> fail (label <> ": the return has " <> show (length found) <> " outputs at the whole address the booking named, not one")
            -- the transaction the chain holds is the one the rules judged last, before it was signed; an earlier attempt's is another one
            _ <- read' refund
            attempts <- readIORef judged
            let earlier = concatMap snd (drop 1 attempts)
            unless (map snd (take 1 attempts) == [[txIdTx one]] && txIdTx one `notElem` earlier) $
                fail (label <> ": the rules did not judge the transaction the chain holds last: judged, the latest first, " <> show attempts <> "; on the chain " <> show (txIdTx one))
            pure (reverse (map fst attempts))
    pure returned

{- | The control of 'registryStakeRefundJourney': a request booked with an address without a stake part is returned after its deadline, judged by the package and an overlay written the same way. The return
loses its first window on purpose, so that the rules are seen to judge the bundle that is signed and not the one that was given up.
-}
registryPlainRefundJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryPlainRefundJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    exportPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    returned <- judgedReturns setup
    let payer = setupPayer setup
        registerArgs = ["registry", "register"] <> setupNode setup <> setupFiles setup <> ["--kli-export", exportPath]
    booking <- setupStep setup "booking without a stake part" registerArgs payer >>= bookedIn "without a stake part"
    attempts <- returned "without a stake part" (Just 0) (offlineAddress payer) booking
    unless (attempts == [1, 2]) $ fail ("the return that lost its first window was judged at the attempts " <> show attempts <> ", not at the first and the second")
    Dir.removeDirectoryRecursive (setupScratch setup)

{- | A request booked with a refund address that has a stake part is returned after its deadline, and the returner's wallet judges the return with the shipped rules before signing (issue 769). The chain accepts
the return, which pays the whole address the booking named.
-}
registryStakeRefundJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryStakeRefundJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    exportPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    returned <- judgedReturns setup
    let provider = setupProvider setup
        stakedAddress = seedAddress (offlineAddress (setupPayer setup))
        read' ref = do
            found <- withinSecs 30 "query output" (queryUTxOByTxIn provider (Set.singleton ref))
            requireJust "the node holds no such output" (Map.lookup ref found)
    -- the command of this release takes no wallet address with a stake part (Singular's issue 909), so the library books in the name of one
    let record = setupRecord setup
        resolveRef label reference = do
            let ix = txInOfReference reference
            out <- read' ix
            dbg (label <> " at " <> show ix)
            pure (ix, out)
    applicationRef <- resolveRef "application" (Files.scriptOutput (Files.recordApplication record))
    stateRef <- resolveRef "state" (Files.scriptOutput (Files.recordState record))
    attestationRef <- resolveRef "booking attestation" (Files.scriptOutput (Files.recordAttestation record))
    hashProofRef <- resolveRef "hash proof" (Files.scriptOutput (Files.recordHashProof record))
    configurationOut <- resolveRef "configuration" (Files.recordConfiguration record)
    let env =
            (setupEnv setup)
                { envRefund = stakedAddress
                , envApplicationReference = Just applicationRef
                , envStateReference = Just stateRef
                , envAttestationReference = Just attestationRef
                , envHashProofReference = Just hashProofRef
                , envConfiguration = Just configurationOut
                }
    inception <- BS.readFile exportPath >>= either fail pure . parseInceptionExport
    proof <- mintHashProof env (ownerParty env) inception
    submission <- retryExpired "booking with a stake part" $ do
        (validity, plannedAt) <- wideValidity env Nothing "booking with a stake part"
        submitTwoPassPlanned (Just plannedAt) (ownerParty env) env "booking with a stake part" (bookingTx env inception proof (registrationRecord env inception validity) validity 0)
    stakedBooking <- bookedIn "with a stake part" [submissionTx submission]
    _ <- pollOutput provider (submissionId submission) [0] (const True) >>= requireJust "the booking with a stake part did not settle"
    _ <- returned "with a stake part" Nothing stakedAddress stakedBooking
    Dir.removeDirectoryRecursive (setupScratch setup)

{- | The advance of a registered key through the external route: an identity whose export holds its inception and its rotation is booked and folded
(both external), then @ckeri registry advance@ stages the rotation for the payer's address, the owner inspects it, the vault signs it offline and Singular
sends it; the checkpoint the node then holds is the successor the rotation writes, at the active token of the rotated key state.
-}
registryExternalAdvanceJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryExternalAdvanceJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    exportPath <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    exportBytes <- BS.readFile exportPath
    inception <- either fail pure (parseInceptionExport exportBytes)
    let provider = setupProvider setup
        env0 = setupEnv setup
        step = setupStep setup
        node = setupNode setup
        files = setupFiles setup
        registerArgs = ["registry", "register"] <> node <> files <> ["--kli-export", exportPath]
        foldArgs request = ["registry", "fold"] <> node <> files <> ["--pending", requestText request]
        advanceArgs = ["registry", "advance"] <> node <> files <> ["--aid", Text.unpack (inceptionAid inception), "--rotation-export", exportPath]
        activeToken datum = do
            outputs <- withinSecs 30 "query the checkpoint address" (queryUTxOs provider (roleAddress env0 Active))
            case [held | held@(_, out) <- outputs, holdsCheckpointToken env0 datum out] of
                [one] -> pure one
                found -> fail ("the checkpoint address holds " <> show (length found) <> " outputs with the active token of that key state, not one")
    registered <- step "booking of the joint handover identity, external" registerArgs (setupPayer setup)
    (ref, booking) <- bookedIn "booking of the joint handover identity" registered
    unless (requestKey booking == checkpointKey env0 inception) $ fail "the booked request is not the export's identity"
    _ <- step "fold of the joint handover identity, external" (foldArgs ref) (setupFolder setup)
    deliveredAt <- activeToken (inceptionDatum inception)
    let delivered = snd deliveredAt
    unless (inlineDatumOf delivered == Just (requestInitialDatum booking)) $ fail "the delivered checkpoint does not carry the committed datum"
    facts <- case extractDatum delivered of
        Just (V2 f) -> pure f
        _ -> fail "the delivered checkpoint carries no version 2 datum"
    -- the protected registry's rotation is planned from the whole export, as the command plans it: the key state it writes is the joint handover's
    (_, rotation) <-
        either (fail . show) pure $
            planAdvanceFor (Just 1) exportBytes [reEventBytes (inceptionEvidence inception)] (envOwner env0) deliveredAt
    successorFacts <- requireJust "the checkpoint cannot be advanced by the export's rotation" (rotatedLive facts (rotationDatum rotation))
    advanced <- step "advance of the joint handover identity by its rotation, external" advanceArgs (setupPayer setup)
    unless (length advanced == 1) $ fail ("the advance stages " <> show (length advanced) <> " transactions, not one")
    successor <- snd <$> activeToken (rotationDatum rotation)
    unless (extractDatum successor == Just (V2 successorFacts)) $ fail "the successor the node holds is not the datum the rotation writes"
    unless (datumKeyState (V2 successorFacts) == Just (rotationDatum rotation)) $ fail "the successor is not the key state the rotation signs"
    Dir.removeDirectoryRecursive (setupScratch setup)

-- | A vault of a devnet key under a passphrase, made by the code of the @singular@ command line.
sealVaultOf :: SignKeyDSIGN Ed25519DSIGN -> FilePath -> String -> IO ()
sealVaultOf key path passphrase = do
    pass <- either (fail . show) pure (mkPassphrase (B8.pack passphrase))
    signingKey <- either (fail . show) pure (paymentSigningKeyOf key)
    bytes <- sealVault vaultWorkFactorCap pass signingKey >>= either (fail . Text.unpack . renderVaultRefusal) pure
    createVaultFile path bytes >>= either (fail . Text.unpack . renderVaultRefusal) pure

-- | The signing key of the wallet library that a devnet key is, read from the text envelope of the key the way a key file is read.
paymentSigningKeyOf :: SignKeyDSIGN Ed25519DSIGN -> Either VaultPayloadRefusal PaymentSigningKey
paymentSigningKeyOf key =
    parseSigningKeyEnvelope
        ( BSL.toStrict
            ( encode
                ( object
                    [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: Text.Text)
                    , "cborHex" .= ("5820" <> B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN key)))
                    ]
                )
            )
        )

{- | The lines that report a submitted transaction: its identifier, its serialized size in bytes and
the units each purpose used, the purposes of a booking named for the policy that runs.
-}
settlementReport :: CheckpointEnv -> String -> [(InceptionExport, RegistrationData)] -> Submission -> [String]
settlementReport env label requests submission =
    ("settlement " <> label <> ": transaction " <> show (submissionId submission) <> " serialized-bytes " <> show (submissionBytes submission))
        : [ "settlement " <> label <> ": redeemer " <> role purpose <> " memory " <> show memory <> " steps " <> show steps
          | (purpose, ExUnits memory steps) <- Map.toList (submissionUnits submission)
          ]
  where
    minted = bookingMinted env requests
    roles =
        [ (ConwayMinting (AsIx (mintingIndex (applicationPolicy env) minted)), "application mint")
        , (ConwayMinting (AsIx (mintingIndex (Tx.attestationPolicyId (deploymentOf env)) minted)), "attestation mint")
        , (ConwayMinting (AsIx (mintingIndex (envHashProofPolicy env) minted)), "hash-proof mint")
        ]
    role purpose = maybe (show purpose) (\name -> name <> " " <> show purpose) (lookup purpose roles)

{- | A booking of one request and a booking of two requests in one transaction, each settled on
the devnet: the identity, deposit and output position of each request differ, and the report
carries each transaction's signed identifier, its serialized size and the units each redeemer used.
-}
bookingSettlementsJourney :: CheckpointEnv -> IO ()
bookingSettlementsJourney env = do
    (single, _) <- loadLifecycleFixture
    rotated <- rsRegistration <$> loadRotateStoryFixture
    multiPath <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr"
    multi <- BS.readFile multiPath >>= either fail pure . parseInceptionExport
    params <-
        withinSecs 30 "settlements: query parameters" $
            queryProtocolParams (envProvider env)
    let terms = registryParameters (envTerms env)
        lovelaceOf record = requestDeposit record + registrationCost terms + minimumTip terms
        attestationPolicy = Tx.attestationPolicyId (deploymentOf env)
        held position record = hasAsset attestationPolicy (Tx.attestationName (deploymentOf env) position record)
    dbg ("settlement chain: protocol version " <> show (pvMajor (params ^. ppProtocolVersionL)))
    -- the application's purpose index the installed assertions bind to is the index of the real booking's mint map
    oneForIndex <- do
        -- a record read for its mint index: no body is built from it, no term caps it
        validity <- tipValidity env "settlement: index control"
        pure (registrationRecord env single validity)
    unless (bookingMintIndex env (applicationPolicy env) == mintingIndex (applicationPolicy env) (bookingMinted env [(single, oneForIndex)])) $
        fail "settlement: the application's purpose index of a booking is not its position among the booking's policies"
    -- one booking, its request at output 0 and the attestation in the change at output 1
    oneProof <- mintHashProof env (ownerParty env) single
    (oneRecord, oneSubmission) <- retryExpired "settlement: one booking" $ do
        (validity, plannedAt) <- wideValidity env Nothing "settlement: one booking"
        let record = registrationRecord env single validity
        submission <-
            submitTwoPassPlanned (Just plannedAt) (ownerParty env) env "settlement: one booking" (bookingTx env single oneProof record validity 0)
        pure (record, submission)
    requestOne <-
        pollOutput (envProvider env) (submissionId oneSubmission) [0] (hasAsset (applicationPolicy env) (Tx.approval oneRecord))
            >>= requireJust "settlement: the single request did not settle"
    changeOne <-
        pollOutput (envProvider env) (submissionId oneSubmission) [1] (held 0 oneRecord)
            >>= requireJust "settlement: the attestation of the single booking is not in the change"
    unless (unCoin (snd requestOne ^. coinTxOutL) == lovelaceOf oneRecord) $
        fail "settlement: the single request does not hold its deposit, its cost and the tip"
    dbg ("settlement one booking: request " <> show (fst requestOne) <> " attestation held in " <> show (fst changeOne))
    mapM_ (dbg . ("  " <>)) (settlementReport env "one booking" [(single, oneRecord)] oneSubmission)
    evidence <- evidenceDirectory
    forM_ evidence $ \directory -> do
        writeSettlementEvidence env directory "one-booking" oneSubmission
        writeRunningParameters env directory
    -- two bookings in one transaction: requests at outputs 0 and 1, both attestations in the change at output 2
    firstProof <- mintHashProof env (ownerParty env) rotated
    secondProof <- mintHashProof env (ownerParty env) multi
    (firstRecord, secondRecord, twoSubmission) <- retryExpired "settlement: two bookings" $ do
        (twoValidity, plannedAt) <- wideValidity env Nothing "settlement: two bookings"
        let first = Tx.registrationRecord (deploymentOf env) (envOwner env) (requestDeposit' env) rotated twoValidity
            second = Tx.registrationRecord (deploymentOf env) (envOwner env) (requestDeposit' env + 1_000_000) multi twoValidity
        unless (requestDeposit first /= requestDeposit second && requestKey first /= requestKey second) $
            fail "settlement: the two requests do not differ in deposit and identity"
        submission <-
            submitTwoPassPlanned
                (Just plannedAt)
                (ownerParty env)
                env
                "settlement: two bookings"
                (bookingsTx env [(rotated, firstProof, first), (multi, secondProof, second)] twoValidity 0)
        pure (first, second, submission)
    requestFirst <-
        pollOutput (envProvider env) (submissionId twoSubmission) [0] (hasAsset (applicationPolicy env) (Tx.approval firstRecord))
            >>= requireJust "settlement: the first of two requests did not settle"
    requestSecond <-
        pollOutput (envProvider env) (submissionId twoSubmission) [1] (hasAsset (applicationPolicy env) (Tx.approval secondRecord))
            >>= requireJust "settlement: the second of two requests did not settle"
    changeTwo <-
        pollOutput (envProvider env) (submissionId twoSubmission) [2] (\out -> held 0 firstRecord out && held 1 secondRecord out)
            >>= requireJust "settlement: the attestations of the two bookings are not both in the change, named for their real positions"
    unless (unCoin (snd requestFirst ^. coinTxOutL) == lovelaceOf firstRecord && unCoin (snd requestSecond ^. coinTxOutL) == lovelaceOf secondRecord) $
        fail "settlement: a request of the double booking does not hold its own deposit, its cost and the tip"
    dbg ("settlement two bookings: requests " <> show (fst requestFirst) <> " " <> show (fst requestSecond) <> " attestations held in " <> show (fst changeTwo))
    mapM_ (dbg . ("  " <>)) (settlementReport env "two bookings" [(rotated, firstRecord), (multi, secondRecord)] twoSubmission)
    forM_ evidence $ \directory -> writeSettlementEvidence env directory "two-bookings" twoSubmission

{- | The booking of a request without its inception attestation, as the same booking with it: the transaction
the application must refuse and the one it accepts differ in nothing but the attestation, its redeemer and
the output it would have been paid to.
-}
bookingWithoutAttestationTx ::
    CheckpointEnv ->
    InceptionExport ->
    (TxIn, TxOut ConwayEra) ->
    RegistrationData ->
    ValidityPlan ->
    IO ConwayTx
bookingWithoutAttestationTx env fixture proof record validity = do
    (honest, _) <- bookingTx env fixture proof record validity 0 Map.empty
    attestationReference <- attestationReferenceOf env
    params <-
        withinSecs 30 "booking without its attestation: query parameters" $
            queryProtocolParams (envProvider env)
    let attestation = Tx.attestationPolicyId (deploymentOf env)
        MultiAsset minted = honest ^. bodyTxL . mintTxBodyL
        withoutIt = MultiAsset (Map.delete attestation minted)
        paidWithout out =
            let MaryValue coin (MultiAsset held) = out ^. valueTxOutL
             in out & valueTxOutL .~ MaryValue coin (MultiAsset (Map.delete attestation held))
        purposes =
            [
                ( ConwayMinting (AsIx (mintingIndex (applicationPolicy env) withoutIt))
                , List [actionData (BookRegistration 0)]
                , Tx.scriptExUnits
                )
            ,
                ( ConwayMinting (AsIx (mintingIndex (PolicyID (envHashProofHash env)) withoutIt))
                , Tx.hashProofBurnRedeemer
                , Tx.hashProofBurnExUnits
                )
            ]
        redeemers = Tx.redeemerMap Map.empty purposes
    pure
        ( honest
            & bodyTxL . mintTxBodyL .~ withoutIt
            & bodyTxL . outputsTxBodyL %~ fmap paidWithout
            & bodyTxL . referenceInputsTxBodyL %~ Set.delete (fst attestationReference)
            & bodyTxL . scriptIntegrityHashTxBodyL
                .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
            & witsTxL . rdmrsTxWitsL .~ redeemers
        )

-- | What a transaction mints and pays of the attestation policy of the registry.
attestationsIn :: CheckpointEnv -> ConwayTx -> (Integer, Integer)
attestationsIn env tx =
    ( sum [n | (policy, assets) <- Map.toList minted, policy == policyOfAttestation, n <- Map.elems assets]
    , sum
        [ n
        | out <- toList (tx ^. bodyTxL . outputsTxBodyL)
        , let MaryValue _ (MultiAsset held) = out ^. valueTxOutL
        , n <- maybe [] Map.elems (Map.lookup policyOfAttestation held)
        ]
    )
  where
    MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
    policyOfAttestation = Tx.attestationPolicyId (deploymentOf env)

-- | The outputs at the application's address that hold an approval of the application.
approvedRequestsAt :: CheckpointEnv -> String -> IO [(TxIn, TxOut ConwayEra)]
approvedRequestsAt env label = do
    outputs <-
        withinSecs 30 (label <> ": query the application address") $
            queryUTxOs (envProvider env) (Tx.applicationAddress (deploymentOf env))
    pure
        [ held
        | held@(_, out) <- outputs
        , let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
        , Map.member (applicationPolicy env) assets
        ]

{- | A booking without its inception attestation is refused by the application's mint on the local node, and
nothing is booked; the same booking with the attestation settles. The refusal is read three ways, kept apart:
the node's evaluation per purpose (the executed script's typed failure at the application mint only), the node's
answer to the submission of the signed transaction, and the chain afterwards (the address queried successfully,
no approved request, the proof output unspent). The controls show that the assertion discriminates: the honest
booking is accepted at every purpose, the same assertion at another purpose of the refused booking and at a
purpose it does not have each fail.
-}
bookingRefusedWithoutAttestationJourney :: CheckpointEnv -> IO ()
bookingRefusedWithoutAttestationJourney env = do
    fixture <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr" >>= BS.readFile >>= either fail pure . parseInceptionExport
    proof <- mintHashProof env (ownerParty env) fixture
    -- the interval is planned inside the retried step: the controls below take as long as the node lets them
    retryExpired "refusal journey" $ do
        -- one attempt-local wide plan for the honest booking the node must accept and for its mutation, so a stall cannot expire the mutation before the application's refusal is observed
        (refusedValidity, _) <- wideValidity env Nothing "refusal: booking without its attestation"
        let refusedRecord = registrationRecord env fixture refusedValidity
            signed = addKeyWitness (partyKey (ownerParty env))
            hashProofPolicy = PolicyID (envHashProofHash env)
        evidence <- evidenceDirectory
        -- the control: the booking with its attestation is accepted by every script, so the refusal below is not a setup failure
        (honest, _) <- bookingTx env fixture proof refusedRecord refusedValidity 0 Map.empty
        honestObserved <-
            withinSecs 120 "refusal control: evaluate the honest booking" $ evaluateTx (envProvider env) (signed honest)
        unless (not (Map.null honestObserved) && all (either (const False) (const True)) (Map.elems honestObserved)) $
            fail "refusal control: the booking with its attestation is not accepted by every script"
        unless (attestationsIn env honest == (1, 1)) $
            fail "refusal control: the booking with its attestation does not mint it and pay it to the controller"
        -- nothing is approved at the application's address before the booking
        approvedBefore <- approvedRequestsAt env "refusal: before the refused booking"
        -- the booking without the attestation
        refusedTx <- bookingWithoutAttestationTx env fixture proof refusedRecord refusedValidity
        unless (attestationsIn env refusedTx == (0, 0)) $
            fail "refusal: the booking still mints or pays an attestation"
        let refusedMint = refusedTx ^. bodyTxL . mintTxBodyL
            MultiAsset refusedPolicies = refusedMint
            mintedOf policy name = fromMaybe 0 (Map.lookup policy refusedPolicies >>= Map.lookup (AssetName (SBS.toShort name)))
        unless (mintedOf (applicationPolicy env) (Tx.approval refusedRecord) == 1 && mintedOf hashProofPolicy (Tx.inceptionProofName fixture) == -1) $
            fail "refusal: the booking does not mint its approval and burn its proof"
        let applicationPurpose = ConwayMinting (AsIx (mintingIndex (applicationPolicy env) refusedMint))
            hashProofPurpose = ConwayMinting (AsIx (mintingIndex hashProofPolicy refusedMint))
            absentPurpose = ConwayMinting (AsIx (fromIntegral (Map.size refusedPolicies)))
        -- (1) the node's evaluation, per purpose
        observed <-
            withinSecs 120 "refusal: evaluate" $ evaluateTx (envProvider env) (signed refusedTx)
        requireRefusedAt "refusal: the application mint" observed applicationPurpose
        unless (verdictAt observed hashProofPurpose == Accepted) $
            fail "refusal: the hash-proof mint did not run to success beside the application's refusal"
        unless (Set.fromList [purpose | (purpose, Left _) <- Map.toList observed] == Set.singleton applicationPurpose) $
            fail ("refusal: the scripts that failed are not the application mint alone: " <> show (Map.keys (Map.filter (either (const True) (const False)) observed)))
        -- the controls of the assertion: another purpose, an absent purpose and an accepted one are not the application's refusal
        forM_ [("the hash-proof mint", hashProofPurpose), ("a purpose the transaction does not have", absentPurpose)] $ \(what, purpose) -> do
            refusal <- try (requireRefusedAt ("refusal control: " <> what) observed purpose)
            case refusal of
                Left (_ :: SomeException) -> pure ()
                Right () -> fail ("refusal control: the assertion counts " <> what <> " as the application's refusal")
        -- (2) the node's answer to the signed transaction
        let signedRefused = signed refusedTx
        answer <- withinSecs 60 "refusal: submit" $ submitTx (envSubmitter env) signedRefused
        reason <- case answer of
            Submitted _ -> fail "refusal: the node accepted a booking without its attestation"
            Rejected text -> refuseExpiry "refusal" text >> pure (B8.unpack text)
        dbg ("refusal: the node rejected the submission: " <> oneLine reason)
        forM_ ["BadInputsUTxO", "ExUnitsTooBigUTxO", "ValueNotConservedUTxO", "FeeTooSmallUTxO"] $ \other ->
            when (other `isInfixOf` reason) $ fail ("refusal: the node refused for a reason other than the scripts: " <> other)
        -- the node's own answer names the script that failed: the application's mint, and not the hash-proof's;
        -- the answer is a shown string, so its quotes arrive escaped
        let scriptHex policy = let PolicyID hash = policy in hexOf (scriptHashBytes hash)
            namesScript policy =
                ("ScriptInfo: MintingScript " <> scriptHex policy) `isInfixOf` reason
                    && ("The script hash is:ScriptHash \\\"" <> scriptHex policy) `isInfixOf` reason
        forM_ ["ValidationTagMismatch", "PlutusFailure"] $ \needle ->
            unless (needle `isInfixOf` reason) $ fail ("refusal: the node's answer does not say " <> needle)
        unless (namesScript (applicationPolicy env)) $
            fail "refusal: the node's answer does not name the application's mint as the script that failed"
        when (namesScript hashProofPolicy) $
            fail "refusal: the node's answer names the hash-proof mint as a script that failed"
        forM_ evidence $ \directory -> do
            Dir.createDirectoryIfMissing True directory
            BSL.writeFile (directory </> "refused-booking.tx.cbor") (serialize (eraProtVerLow @ConwayEra) signedRefused)
            writeFile (directory </> "refused-booking.evaluation.txt") $
                unlines [purposeName purpose <> ": " <> either (take 400 . oneLine . show) (const "accepted") verdict | (purpose, verdict) <- Map.toList observed]
            writeFile (directory </> "refused-booking.submit.txt") (reason <> "\n")
        -- (3) the chain afterwards: the address answered, nothing is approved, the proof is unspent, the transaction left nothing
        approvedAfter <- approvedRequestsAt env "refusal: after the refused booking"
        unless (Set.fromList (map fst approvedAfter) == Set.fromList (map fst approvedBefore)) $
            fail "refusal: the application's address changed although the booking was refused"
        when (any (hasAsset (applicationPolicy env) (Tx.approval refusedRecord) . snd) approvedAfter) $
            fail "refusal: the refused booking left an approved request"
        proofLeft <-
            withinSecs 30 "refusal: read the proof output" $ queryUTxOByTxIn (envProvider env) (Set.singleton (fst proof))
        unless (Map.member (fst proof) proofLeft) $
            fail "refusal: the proof output of the refused booking is spent"
        left <-
            withinSecs 30 "refusal: read the outputs of the refused transaction" $
                queryUTxOByTxIn (envProvider env) (Set.fromList [TxIn (txIdTx signedRefused) (TxIx position) | position <- [0 .. 3]])
        unless (Map.null left) $ fail "refusal: the refused transaction left outputs on the chain"
        -- the valid counterpart, the same booking with its attestation: it settles, and its approved request reads back
        (validValidity, validPlannedAt) <- wideValidity env Nothing "refusal: the booking with its attestation"
        let validRecord = registrationRecord env fixture validValidity
            validName = Tx.approval validRecord
        validId <-
            submissionId <$> submitTwoPassPlanned (Just validPlannedAt) (ownerParty env) env "refusal: the valid booking" (bookingTx env fixture proof validRecord validValidity 0)
        request <-
            pollOutput (envProvider env) validId [0] (hasAsset (applicationPolicy env) validName)
                >>= requireJust "refusal: the valid booking did not settle"
        approvedLater <- approvedRequestsAt env "refusal: after the valid booking"
        unless (Set.fromList (map fst approvedLater) == Set.insert (fst request) (Set.fromList (map fst approvedBefore)) && length approvedLater == length approvedBefore + 1) $
            fail
                ( "refusal: the application's address does not hold exactly the one approved request the valid booking booked: "
                    <> show (map fst approvedBefore, map fst approvedLater, fst request)
                )
        dbg ("refusal: refused " <> show (txIdTx signedRefused) <> ", then the valid booking " <> show validId <> " approved " <> show (fst request))

{- | Where a run keeps the public artifacts of its settlements, when it is asked to: a directory
named by @KERI_EVIDENCE_DIR@. Nothing secret is written: the signed transactions, what the node
reads back of their reference outputs and of their own outputs, and the running parameters.
-}
evidenceDirectory :: IO (Maybe FilePath)
evidenceDirectory = lookupEnv "KERI_EVIDENCE_DIR"

{- | The public artifacts of a settled booking transaction: the signed bytes the node was given, its
identifier and length, the outputs the chain holds for it, and for each of its minting purposes the policy that ran, the
output referenced for its script and the script hash that output holds, read back from the node and
compared with the program the production derivation gives the registry.
-}
writeSettlementEvidence :: CheckpointEnv -> FilePath -> String -> Submission -> IO ()
writeSettlementEvidence env directory label submission = do
    Dir.createDirectoryIfMissing True directory
    let tx = submissionTx submission
        body = tx ^. bodyTxL
        bodyId = txIdTx tx
        MultiAsset policies = body ^. mintTxBodyL
        references = body ^. referenceInputsTxBodyL
        outputCount = length (body ^. outputsTxBodyL)
        roles =
            [ (PolicyID (envHashProofHash env), "hash-proof")
            , (Tx.attestationPolicyId (deploymentOf env), "booking-attestation")
            , (applicationPolicy env, "application")
            ]
    unless (bodyId == submissionId submission) $
        fail (label <> ": the body of the signed transaction does not hash to the identifier the node gave")
    BSL.writeFile (directory </> label <> ".tx.cbor") (submissionCbor submission)
    readBack <-
        withinSecs 30 (label <> ": read back the reference outputs") $
            queryUTxOByTxIn (envProvider env) references
    onChain <-
        withinSecs 30 (label <> ": read back the outputs of the transaction") $
            queryUTxOByTxIn
                (envProvider env)
                (Set.fromList [TxIn (submissionId submission) (TxIx (fromIntegral position)) | position <- [0 .. outputCount - 1]])
    purposeLines <-
        forM (zip [0 :: Int ..] (Map.keys policies)) $ \(position, policy@(PolicyID hash)) -> do
            role <- requireJust (label <> ": mint purpose " <> show position <> " is no policy of the registry") (lookup policy roles)
            let carriers =
                    [ (ref, hashScript script)
                    | (ref, out) <- Map.toList readBack
                    , SJust script <- [out ^. referenceScriptTxOutL]
                    , hashScript script == hash
                    ]
            (ref, embedded) <- case carriers of
                [carrier] -> pure carrier
                _ -> fail (label <> ": mint purpose " <> show position <> " has " <> show (length carriers) <> " referenced outputs that hold its script")
            pure
                ( unwords
                    [ "mint-purpose"
                    , show position
                    , "role"
                    , role
                    , "policy"
                    , hexOf (scriptHashBytes hash)
                    , "reference-input"
                    , requestText ref
                    , "embedded-script-hash"
                    , hexOf (scriptHashBytes embedded)
                    , "production-derived-hash"
                    , hexOf (scriptHashBytes hash)
                    ]
                )
    let outputLine (TxIn _ (TxIx position), out) =
            unwords
                [ "output"
                , show position
                , "address"
                , fromRight "?" (testAddressText (out ^. addrTxOutL))
                , "lovelace"
                , show (unCoin (out ^. coinTxOutL))
                , "assets"
                , assetsText (out ^. valueTxOutL)
                ]
        assetsText (MaryValue _ (MultiAsset assets)) =
            show [(hexOf (scriptHashBytes policyHash), hexOf (SBS.fromShort name), quantity) | (PolicyID policyHash, names) <- Map.toList assets, (AssetName name, quantity) <- Map.toList names]
    blueprint <- lookupEnv "KERI_ATTESTED_BLUEPRINT"
    writeFile
        (directory </> label <> ".txt")
        ( unlines $
            [ "label " <> label
            , "node-transaction-id " <> show (submissionId submission)
            , "body-hash-transaction-id " <> show bodyId
            , "signed-cbor-bytes " <> show (BSL.length (submissionCbor submission))
            , "serialized-bytes-reported " <> show (submissionBytes submission)
            , "blueprint " <> fromMaybe "unset" blueprint
            ]
                <> purposeLines
                <> map outputLine (Map.toList onChain)
        )

-- | The running cost models and the parameters the transaction limits come from, as the node reports them.
writeRunningParameters :: CheckpointEnv -> FilePath -> IO ()
writeRunningParameters env directory = do
    Dir.createDirectoryIfMissing True directory
    params <- withinSecs 30 "evidence: query the running parameters" (queryProtocolParams (envProvider env))
    let models = params ^. ppCostModelsL
        coefficients = maybe [] getCostModelParams (Map.lookup PlutusV3 (costModelsValid models))
    writeFile (directory </> "cost-model-plutus-v3.txt") (unlines (map show coefficients))
    BSL.writeFile (directory </> "cost-models.cbor") (serialize (eraProtVerLow @ConwayEra) models)
    writeFile
        (directory </> "protocol.txt")
        ( unlines
            [ "protocol-version " <> show (pvMajor (params ^. ppProtocolVersionL))
            , "plutus-v3-coefficients " <> show (length coefficients)
            , "max-tx-ex-units " <> show (params ^. ppMaxTxExUnitsL)
            , "max-tx-size " <> show (params ^. ppMaxTxSizeL)
            ]
        )

{- | The policies a booking mints under: the hash proof it burns, the attestation it issues and the
application's approvals.
-}
bookingPolicies :: CheckpointEnv -> [PolicyID]
bookingPolicies env = [envHashProofPolicy env, Tx.attestationPolicyId (deploymentOf env), applicationPolicy env]

{- | The index of a policy's minting purpose in a booking: its position among the policies the booking mints
under, in the order of their identifiers.
-}
bookingMintIndex :: CheckpointEnv -> PolicyID -> Word32
bookingMintIndex env policy = fromIntegral (length (filter (< policy) (bookingPolicies env)))

{- | The signed exports of the spellings keripy admits, through the entry points a controller uses on the devnet: the installed
@ckeri registry register@ books each inception from its export file, the installed @ckeri registry fold@ folds it, the node
holds the checkpoint the fold delivers with the datum the export signs, and the rotation of an export (numeric @kt@, a group)
is submitted with the controller signatures of the export attached, and its successor read back from the node. The exports
were not changed for the journey (@spelling-exports.sha256@).
-}
spellingExportJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
spellingExportJourney _startMs socket lsq ltxs = do
    blueprintPath <- lookupEnv "KERI_ATTESTED_BLUEPRINT" >>= maybe (fail "the current blueprint is missing") pure
    let provider = mkN2CProvider lsq
        terms = bookingJourneyTerms
        timeoutSeconds = 300 :: Int
    scratch <- freshScratch "spelling-exports"
    let workDir = scratch </> "work"
        payerKeyFile = scratch </> "payer.skey"
        folderKeyFile = scratch </> "folder.skey"
        identityFile = workDir </> "release-identity.json"
        recordFile = workDir </> "reference-outputs.json"
    Dir.createDirectory workDir
    writeFile payerKeyFile (signingKeyEnvelope genesisSignKey)
    writeFile folderKeyFile (signingKeyEnvelope folderKey)
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let node = providerFlags <> ["--blueprint", blueprintPath]
        registerArgsForTok tok export_ = ["registry", "register"] <> node <> ["--signing-key", payerKeyFile] <> tokenFlags tok <> ["--kli-export", export_]
        -- the fold replays the registry's public history and is told the booked request
        foldArgsTok tok request =
            ["registry", "fold"]
                <> node
                <> ["--signing-key", folderKeyFile]
                <> tokenFlags tok
                <> ["--pending", request]
        attempt label args = do
            (code, out, err) <-
                withinSecs (timeoutSeconds * 10) label $
                    Proc.readCreateProcessWithExitCode
                        (Proc.proc "ckeri" args){Proc.cwd = Just workDir, Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)}
                        ""
            dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
            pure (code, out, withReceiptReason out err)
        succeeds label args = do
            (code, out, err) <- attempt label args
            unless (code == ExitSuccess) $ fail (label <> " failed: " <> show code <> ": " <> err)
            requireReconciled label out
            pure out
        read' ref = do
            found <- withinSecs 30 "query output" (queryUTxOByTxIn provider (Set.singleton ref))
            requireJust "the node holds no such output" (Map.lookup ref found)
    -- These spelling cases include witnessless historical inceptions. Create
    -- their original generation through the builder, then run each public
    -- register/fold/read operation on that historical identity.
    historicalBlueprint <- loadBlueprint blueprintPath >>= either fail pure
    providerSettings <- facadeProviderSettings socket
    -- Test support, run by the hosted job of this journey (the shard registry-signed-exports in flake.nix): the commands write through Singular's submit core, and this journey deploys the witnessless
    -- historical generation in process (the command deploys joint-witness registries only).
    deployedOver <- withRegistryProvider providerSettings $ \ledger -> do
        base <- providerRuntimeOf 42 (SignerKeyFile payerKeyFile) Nothing ledger
        Deploy.deployRegistry base{rtSettle = settledByNode provider ltxs} (const (pure ())) (Deploy.DeployRequest terms historicalBlueprint genesisAddr Nothing)
    deployed <- either (fail . Text.unpack) pure deployedOver >>= either (fail . show) pure
    Files.writeDeploymentFiles identityFile recordFile (Deploy.deployedIdentity deployed) (Deploy.deployedRecord deployed) >>= either (fail . show) pure
    tok <- either fail (pure . Text.unpack . renderStateToken) (registryToken (Deploy.deployedIdentity deployed))
    let registerArgsFor = registerArgsForTok tok
        foldArgs = foldArgsTok tok
    (identity, record) <-
        Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    let resolveRef label reference = do
            let ix = txInOfReference (Files.scriptOutput reference)
            found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
            out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
            pure (ix, out')
    factOut <- requireJust "the record names no fact policy" (Files.recordFactPolicy record) >>= resolveRef "fact policy"
    changeOut <- requireJust "the record names no change policy" (Files.recordChangePolicy record) >>= resolveRef "change policy"
    checkpointRefOut <- resolveRef "checkpoint validator" (Files.recordCheckpoint record)
    let book name = do
            exportPath <- getDataFileName ("deployment-test/fixtures/spelling-export-" <> name <> ".cesr")
            exportBytes <- BS.readFile exportPath
            export <- either fail pure (parseInceptionExport exportBytes)
            out <- succeeds ("booking of " <> name) (registerArgsFor exportPath)
            ref <- lineValue "booking-output" out & requireJust (name <> ": no booking output printed") >>= outputReferenceText
            booking <- read' ref >>= \output -> requireJust (name <> ": the output is not a booked request") (registrationOfOutput output)
            unless (requestKey booking == checkpointKey env0 export) $ fail (name <> ": the booked request is not the export's identity")
            foldOut <- succeeds ("fold of " <> name) (foldArgs (requestText ref))
            holding <- checkpointOutputOf env0 provider foldOut
            delivered <- read' holding
            unless (inlineDatumOf delivered == Just (requestInitialDatum booking)) $ fail (name <> ": the delivered checkpoint does not carry the committed datum")
            unless (holdsCheckpointToken env0 (inceptionDatum export) delivered) $ fail (name <> ": the delivered checkpoint does not hold the active token")
            -- the datum the node holds names the thresholds the export signs
            case extractDatum delivered of
                Just (V2 facts) ->
                    unless (datumKeyState (V2 facts) == Just (inceptionDatum export)) $
                        fail (name <> ": the checkpoint the node holds is not the key state the export signs")
                _ -> fail (name <> ": the delivered checkpoint carries no version 2 datum")
            dbg (name <> ": booked and folded; thresholds " <> show (cdCurThreshold (inceptionDatum export), cdNextThreshold (inceptionDatum export)))
            pure (holding, delivered, export, exportBytes)
        bookings = ["i20", "i21", "i23", "i30", "i38", "i39"]
    -- six inceptions: numeric kt, numeric nt, a hexadecimal prefix and a plus sign, an escaped tab, a group, a group in a clause
    forM_ bookings book
    -- two rotations: numeric kt, a group of both keys; each export holds its inception, booked and folded, then the rotation
    let rotated name = do
            (holding, delivered, inception, exportBytes) <- book name
            rotation <- either fail pure (parseRotationExport exportBytes)
            let evidence = (rotationEvidence rotation){aeCtrlSigs = rotationEventSignatures rotation}
                before = inceptionDatum inception
                facts = case extractDatum delivered of
                    Just (V2 f) -> f
                    _ -> error "the delivered checkpoint carries no version 2 datum"
                input = CheckpointInput{checkpointUtxo = (holding, delivered), checkpointDatum = before, checkpointFacts = facts}
            successorFacts <- requireJust (name <> ": the checkpoint cannot be advanced") (rotatedLive facts (rotationDatum rotation))
            params <- withinSecs 30 "query the advance's protocol parameters" (queryProtocolParams provider)
            payer <- payerOf env0 (ownerParty env0)
            let references =
                    Tx.AttestedReferences
                        { Tx.attestedCheckpointScript = checkpointRefOut
                        , Tx.attestedFactScript = factOut
                        , Tx.attestedConfiguration = Nothing
                        , Tx.attestedChangeScript = changeOut
                        , Tx.attestedClaimScript = Nothing
                        }
                move =
                    Tx.CheckpointMove
                        { Tx.moveSpent = checkpointUtxo input
                        , Tx.moveSuccessor = asPlcData (V2 successorFacts)
                        , Tx.movePayload = advanceEvidenceData evidence
                        , Tx.moveOutgoingReceipts = []
                        , Tx.movePayee = envOwner env0
                        }
            submission <-
                submitTwoPassReported (ownerParty env0) env0 ("attested advance of " <> name) $ \budgets ->
                    either (fail . show) pure (Tx.advanceAttested params (deploymentOf env0) references payer move Keep budgets)
            successor <-
                pollOutput provider (submissionId submission) [0] (holdsCheckpointToken env0 (rotationDatum rotation))
                    >>= requireJust (name <> ": the attested advance did not settle")
            unless (extractDatum (snd successor) == Just (V2 successorFacts)) $
                fail (name <> ": the successor the node holds is not the datum the rotation writes")
            unless (datumKeyState (V2 successorFacts) == Just (rotationDatum rotation)) $
                fail (name <> ": the successor is not the key state the rotation signs")
            dbg (name <> ": rotated; signed bytes " <> show (submissionBytes submission) <> " units " <> show (Map.toList (submissionUnits submission)))
            pure ()
    forM_ ["r19", "r30", "r33", "r34"] rotated
    -- a refusal before the premint: the identity of i20 is registered and folded, a second booking of it is refused by the command
    -- with nothing submitted and nothing spent, and no premint is made
    funds <- fmap (Set.fromList . map fst) (withinSecs 30 "payer funds" (queryUTxOs provider genesisAddr))
    i20Path <- getDataFileName "deployment-test/fixtures/spelling-export-i20.cesr"
    (againCode, againOut, againErr) <- attempt "ckeri registry register of i20 again" (registerArgsFor i20Path)
    unless (againCode /= ExitSuccess) $ fail "the second booking of a registered identity was not refused"
    unless (null (lineValue "premint-transaction" againOut)) $ fail ("a premint was made for a refused booking: " <> againOut)
    unless ("already registered in this registry" `isInfixOf` againErr && "nothing was submitted; nothing was spent" `isInfixOf` againErr) $
        fail ("the refusal before the premint does not say what it is: " <> againErr)
    fundsAfterRefusal <- fmap (Set.fromList . map fst) (withinSecs 30 "payer funds" (queryUTxOs provider genesisAddr))
    unless (fundsAfterRefusal == funds) $ fail "the payer's outputs changed on a refusal before the premint"
    -- a threshold that spells a denominator of 700 digits is booked: what it needs is within the memory of a transaction, though not with the whole
    -- margin a booking declares otherwise
    longPath <- getDataFileName "deployment-test/fixtures/long-denominator-inception.cesr"
    (fittingCode, fittingOut, fittingErr) <- attempt "ckeri registry register of the denominator of 700 digits" (registerArgsFor longPath)
    unless (fittingCode == ExitSuccess) $ fail ("the booking of a denominator of 700 digits, which fits a transaction, was refused: " <> fittingErr)
    when (null (lineValue "booking-transaction" fittingOut)) $ fail ("the booking of a denominator of 700 digits names no transaction: " <> fittingOut)
    fundsBeforeLong <- fmap (Set.fromList . map fst) (withinSecs 30 "payer funds" (queryUTxOs provider genesisAddr))
    when (fundsBeforeLong == funds) $ fail "the payer's outputs did not change on a booking that was sent"
    -- the booking that does not fit is refused before anything is sent: the threshold spells a denominator of 800 digits, the booking needs more
    -- memory than a transaction may hold (760 digits were measured to fit), so no premint is made, no proof output exists and the payer's outputs stay
    let tooLongPath = scratch </> "denominator-of-800-digits.cesr"
        tooLong = KelFixtures.inception (KelFixtures.Inception [1, 2] (KelFixtures.Raw ("[\"1\",\"0/" <> B8.replicate 800 '9' <> "\"]")) [] (KelFixtures.Count 0) [] 0 [])
    B8.writeFile tooLongPath (KelFixtures.madeMessage tooLong)
    (longCode, longOut, longErr) <- attempt "ckeri registry register of the denominator of 800 digits" (registerArgsFor tooLongPath)
    unless (longCode /= ExitSuccess) $ fail "the booking of a denominator of 800 digits was not refused"
    forM_ ["premint-transaction", "proof-output", "booking-output"] $ \label ->
        unless (null (lineValue label longOut)) $ fail (label <> " was printed for a booking refused before anything was sent: " <> longOut)
    let said needle = unless (needle `isInfixOf` longErr) $ fail ("the refusal does not say " <> show needle <> ": " <> longErr)
    said "budget-exceeded: the declared units are"
    said "over in memory"
    when ("over in memory and steps" `isInfixOf` longErr) $ fail "the refusal names steps, which are within the limit"
    said "800 decimal digits as an integer"
    said "802 bytes"
    said "above 673 denominator digits is stated as not fitting"
    said "the booking was not submitted"
    said "nothing was submitted; nothing was spent"
    fundsAfterLong <- fmap (Set.fromList . map fst) (withinSecs 30 "payer funds" (queryUTxOs provider genesisAddr))
    unless (fundsAfterLong == fundsBeforeLong) $ fail "the payer's outputs changed on a booking refused before anything was sent"
    Dir.removeDirectoryRecursive scratch

-- ---------------------------------------------------------------------
-- The largest denominators the 1,024-byte event cap admits, in whole transactions
-- ---------------------------------------------------------------------

{- | A 2-of-3 group with twelve witnesses registers through the installed commands, the external route signing every transaction: the
inception is 1,050 bytes, two chunks, so the registration is two certificates, the premint and the booking, four bodies of one
bundle. The group's events are made here from seeds the test holds, the signatures of its members and the receipts of its witnesses
over the exact bytes; nothing of the chain is seeded. The fold delivers the checkpoint, the group rotates to its next keys and the
rotation advances the checkpoint. The size and the declared units of every transaction of the journey are printed.
-}
registryGroupJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryGroupJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    let icp = KelFixtures.inception (KelFixtures.Inception [1, 2, 3] (KelFixtures.Count 2) [4, 5, 6] (KelFixtures.Count 2) [20 .. 31] 9 [])
        rot =
            KelFixtures.rotation
                KelFixtures.Rotation
                    { KelFixtures.rotAid = KelFixtures.madeAid icp
                    , KelFixtures.rotSn = 1
                    , KelFixtures.rotPrior = KelFixtures.madeDigest icp
                    , KelFixtures.rotPriorNext = KelFixtures.madeNext icp
                    , KelFixtures.rotKeys = [4, 5, 6]
                    , KelFixtures.rotThreshold = KelFixtures.Count 2
                    , KelFixtures.rotNext = [7, 8, 9]
                    , KelFixtures.rotNextThreshold = KelFixtures.Count 2
                    , KelFixtures.rotCuts = []
                    , KelFixtures.rotAdds = []
                    , KelFixtures.rotToad = 9
                    , KelFixtures.rotSigners = [4, 5]
                    , KelFixtures.rotWitnesses = [20 .. 31]
                    }
        exportBytes = KelFixtures.stream [icp, rot]
        exportPath = setupScratch setup </> "group.cesr"
        oversizedPath = setupScratch setup </> "group-oversized.cesr"
        oversized = KelFixtures.inception (KelFixtures.Inception [1, 2, 3] (KelFixtures.Count 2) [4, 5, 6] (KelFixtures.Count 2) [20 .. 53] 9 [])
    BS.writeFile exportPath exportBytes
    BS.writeFile oversizedPath (KelFixtures.madeMessage oversized)
    inception <- either fail pure (parseInceptionExport exportBytes)
    unless (BS.length (reEventBytes (inceptionEvidence inception)) == 1_050) $
        fail ("the group inception is not 1,050 bytes: " <> show (BS.length (reEventBytes (inceptionEvidence inception))))
    let provider = setupProvider setup
        env0 = setupEnv setup
        step = setupStep setup
        node = setupNode setup
        files = setupFiles setup
        registerArgs path = ["registry", "register"] <> node <> files <> ["--kli-export", path]
        -- the folder is given nothing of the registerer: the registry's state token and the chain are all it has, and it finds the booked request itself
        foldArgs = ["registry", "fold"] <> node <> files
        advanceArgs = ["registry", "advance"] <> node <> files <> ["--aid", Text.unpack (inceptionAid inception), "--rotation-export", exportPath]
        activeToken datum = do
            outputs <- withinSecs 30 "query the checkpoint address" (queryUTxOs provider (roleAddress env0 Active))
            case [held | held@(_, out) <- outputs, holdsCheckpointToken env0 datum out] of
                [one] -> pure one
                found -> fail ("the checkpoint address holds " <> show (length found) <> " outputs with the active token of that key state, not one")
        measured label transactions =
            forM_ (zip [1 :: Int ..] transactions) $ \(position, tx) -> do
                let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
                    units = [(purposeName purpose, memory, steps) | (purpose, (_, ExUnits memory steps)) <- Map.toList redeemers]
                    size = BSL.length (serialize (eraProtVerLow @ConwayEra) tx)
                putStrLn ("measure: " <> label <> " transaction " <> show position <> ": " <> show size <> " bytes, declared " <> show units)
    -- an event above the bound is refused before any transaction, with the length error, and nothing is spent. The invocation is the one of
    -- the real registration (the signer's address and a bundle to stage in), so only the event's length differs from a run that stages;
    -- that control is shown first: the same invocation over the group stages and exits 19, nothing sent
    do
        addressText <- either fail pure (testAddressText genesisAddr)
        let signed path bundle = registerArgs path <> ["--wallet-address", addressText, "--bundle", bundle]
            controlBundle = setupScratch setup </> "control.bundle"
            refusedBundle = setupScratch setup </> "oversized.bundle"
        before <- walletLovelace provider genesisAddr
        (stagedCode, stagedOut, stagedErr) <- runRefused setup "staging" (signed exportPath controlBundle)
        unless (stagedCode == ExitFailure 19) $ fail ("the control invocation does not stage: " <> show stagedCode <> " " <> stagedErr <> take 3000 stagedOut)
        (code, refusedOut, err) <- runRefused setup "oversized" (signed oversizedPath refusedBundle)
        -- the refusal is Singular's receipt on standard output (the class of its exit status), the reason in it
        unless (code /= ExitSuccess && code /= ExitFailure 19 && "ErrLengthBound" `isInfixOf` (err <> refusedOut)) $
            fail ("the event over 2,048 bytes is not refused with the length error: " <> show code <> " " <> err <> take 1500 refusedOut)
        written <- Dir.doesFileExist refusedBundle
        when written $ fail "the refusal of an event over 2,048 bytes staged a bundle"
        after <- walletLovelace provider genesisAddr
        unless (before == after) $ fail "the refusal of an event over 2,048 bytes spent lovelace"
    -- before anything is booked the same fold has nothing to find, and says so: discovery names no request it was not given
    do
        addressText <- either fail pure (testAddressText genesisAddr)
        (foldCode, foldOut, foldErr) <- runRefused setup "empty-fold" (foldArgs <> ["--wallet-address", addressText, "--bundle", setupScratch setup </> "empty-fold.bundle"])
        unless (foldCode /= ExitSuccess && foldCode /= ExitFailure 19 && "nothing to fold" `isInfixOf` (foldErr <> foldOut)) $
            fail ("the fold of an empty registry did not say there is nothing to fold: " <> show foldCode <> " " <> foldErr <> take 1500 foldOut)
    registered <- step "registration of the 1,050-byte group, external" (registerArgs exportPath) (setupPayer setup)
    unless (length registered == 4) $ fail ("the registration stages " <> show (length registered) <> " transactions, not two certificates, the premint and the booking")
    measured "registration" registered
    (ref, booking) <- bookedIn "registration of the 1,050-byte group" registered
    unless (requestKey booking == checkpointKey env0 inception) $ fail "the booked request is not the group's identity"
    folded <- step "fold of the 1,050-byte group, external, discovering the request itself" foldArgs (setupFolder setup)
    -- the fold took the request the registration booked: discovery found it, and nothing named it
    unless (any (\tx -> ref `Set.member` (tx ^. bodyTxL . inputsTxBodyL)) folded) $ fail "the fold did not spend the booked request"
    measured "fold" folded
    deliveredAt <- activeToken (inceptionDatum inception)
    unless (inlineDatumOf (snd deliveredAt) == Just (requestInitialDatum booking)) $ fail "the delivered checkpoint does not carry the committed datum"
    facts <- case extractDatum (snd deliveredAt) of
        Just (V2 f) -> pure f
        _ -> fail "the delivered checkpoint carries no version 2 datum"
    (_, rotation) <-
        either (fail . show) pure $
            planAdvanceFor (Just 1) exportBytes [reEventBytes (inceptionEvidence inception)] (envOwner env0) deliveredAt
    successorFacts <- requireJust "the checkpoint cannot be advanced by the group's rotation" (rotatedLive facts (rotationDatum rotation))
    advanced <- step "advance of the 1,050-byte group by its rotation, external" advanceArgs (setupPayer setup)
    unless (length advanced == 1) $ fail ("the advance stages " <> show (length advanced) <> " transactions, not one")
    measured "advance" advanced
    successor <- snd <$> activeToken (rotationDatum rotation)
    unless (extractDatum successor == Just (V2 successorFacts)) $ fail "the successor the node holds is not the datum the rotation writes"
    Dir.removeDirectoryRecursive (setupScratch setup)
  where
    -- each control runs under a state root of its own below the example's scratch: a control that stages leaves a pending bundle in the journal it runs in, and the
    -- steps of the journey must find their own journal clean
    runRefused setup name args = do
        inherited <- getEnvironment
        Proc.readCreateProcessWithExitCode
            (Proc.proc "ckeri" args){Proc.cwd = Just (setupScratch setup </> "work"), Proc.env = Just (("XDG_STATE_HOME", setupScratch setup </> ("state-control-" <> name)) : filter ((/= "XDG_STATE_HOME") . fst) inherited)}
            ""

{- | One control of the bundle check: a copy of the bundle with the named thing wrong, written by the test helper beside the bundle, is checked by Singular's own
command. It must exit 1, the check the helper names must be among the failed ones of the violated body, and every body before it must pass.
-}
refusedAtItsCheck :: ExternalWorld -> String -> FilePath -> String -> IO ()
refusedAtItsCheck world label bundlePath control = do
    let violatedPath = takeDirectory bundlePath </> ("violated-" <> control <> ".json")
        failWith reason = fail (label <> ": the control " <> control <> " " <> reason)
    (written, said, writeErr) <- Proc.readProcessWithExitCode (worldBundleControl world) [control, bundlePath, violatedPath] ""
    unless (written == ExitSuccess) $ failWith ("could not be written: " <> take 400 said <> take 400 writeErr)
    (mustFail, position) <- case eitherDecodeStrict' (B8.pack said) of
        Right (Object o)
            | Just (String check) <- KeyMap.lookup "must-fail" o
            , Just (Number n) <- KeyMap.lookup "position" o ->
                pure (check, round n :: Int)
        _ -> failWith ("named no check and position: " <> take 400 said)
    (code, report, checkErr) <- Proc.readProcessWithExitCode (worldSingular world) (["bundle-check"] <> worldProvider world <> [violatedPath]) ""
    unless (code == ExitFailure 1) $ failWith ("was not refused by exit 1 but by " <> show code <> ": " <> take 600 report <> take 400 checkErr)
    transactions <- case eitherDecodeStrict' (B8.pack report) of
        Right (Object o) | Just (Array txs) <- KeyMap.lookup "transactions" o -> pure (toList txs)
        _ -> failWith ("was refused without a report of its transactions: " <> take 600 report)
    let failedChecks tx = case tx of
            Object o | Just (Array checks) <- KeyMap.lookup "checks" o -> [name | Object c <- toList checks, Just (String "failed") <- [KeyMap.lookup "verdict" c], Just (String name) <- [KeyMap.lookup "check" c]]
            _ -> []
    unless (length transactions >= position && position >= 1) $ failWith ("was refused at a position the report does not hold: " <> show position)
    unless (mustFail `elem` failedChecks (transactions !! (position - 1))) $
        failWith ("was not refused at " <> Text.unpack mustFail <> " in body " <> show position <> ": " <> take 600 report)
    unless (all (null . failedChecks) (take (position - 1) transactions)) $
        failWith ("failed a check before body " <> show position <> ": " <> take 600 report)

-- ---------------------------------------------------------------------
-- The attestation commands, through the installed command (#731)
-- ---------------------------------------------------------------------

{- | A registry deployed, a witnessed identifier registered and folded, and then the four commands of the freshness attestation through the installed
@ckeri@, every one that spends through the external route (staged, inspected, signed offline, sent by Singular): the policy is published as a reference
script, the replies of the identifier's twelve witnesses (signed here by their seeds, the state they report the checkpoint's) are minted, @read@ reports the
attestation as naming the checkpoint's state, the checkpoint advances by the identifier's rotation, @read@ reports it as no longer naming the state, a mint of
the replies of the state before the advance is refused by the command with nothing spent, a burn of a unit nobody holds is refused with nothing spent, the
holder burns the attestation, and @read@ finds none.

The verdicts come from the model's stories (@advance-retires-the-attestation@: the attestation of a state names it until the checkpoint advances), never from
the commands: what @read@ prints is compared with what the journey signed and with what the chain holds. @KERI_ATTESTATION_STEPS@ stops the journey after the
step it names (@publish@, @mint@, @advance@); with none it runs to the burn.
-}
attestationCommandsJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
attestationCommandsJourney _startMs socket lsq ltxs = do
    setup <- externalSetup socket lsq ltxs
    stopAfter <- lookupEnv "KERI_ATTESTATION_STEPS"
    let witnesses = [20 .. 31] :: [Word8]
        inceptionSpec = KelFixtures.Inception [1] (KelFixtures.Count 1) [2] (KelFixtures.Count 1) witnesses 9 []
        icp = KelFixtures.inception inceptionSpec
        rot =
            KelFixtures.rotation
                KelFixtures.Rotation
                    { KelFixtures.rotAid = KelFixtures.madeAid icp
                    , KelFixtures.rotSn = 1
                    , KelFixtures.rotPrior = KelFixtures.madeDigest icp
                    , KelFixtures.rotPriorNext = KelFixtures.madeNext icp
                    , KelFixtures.rotKeys = [2]
                    , KelFixtures.rotThreshold = KelFixtures.Count 1
                    , KelFixtures.rotNext = [3]
                    , KelFixtures.rotNextThreshold = KelFixtures.Count 1
                    , KelFixtures.rotCuts = []
                    , KelFixtures.rotAdds = []
                    , KelFixtures.rotToad = 9
                    , KelFixtures.rotSigners = [2]
                    , KelFixtures.rotWitnesses = witnesses
                    }
        exportBytes = KelFixtures.stream [icp, rot]
        scratch = setupScratch setup
        exportPath = scratch </> "attested.cesr"
        referencePath = scratch </> "attestation-reference.json"
        repliesPath = scratch </> "replies-before-the-advance.cesr"
    BS.writeFile exportPath exportBytes
    inception <- either fail pure (parseInceptionExport exportBytes)
    let provider = setupProvider setup
        env0 = setupEnv setup
        step = setupStep setup
        run = setupRun setup
        node = setupNode setup
        files = setupFiles setup
        aid = Text.unpack (inceptionAid inception)
        registerArgs = ["registry", "register"] <> node <> files <> ["--kli-export", exportPath]
        foldArgs = ["registry", "fold"] <> node <> files
        advanceArgs = ["registry", "advance"] <> node <> files <> ["--aid", aid, "--rotation-export", exportPath]
        publishArgs = ["attestation", "publish"] <> node <> files <> ["--attestation-reference-out", referencePath]
        mintArgs path = ["attestation", "mint"] <> node <> files <> ["--aid", aid, "--replies", path, "--attestation-reference", referencePath]
        readArgs = ["attestation", "read"] <> node <> files <> ["--aid", aid]
        burnArgs name = ["attestation", "burn"] <> node <> files <> ["--token-name", name, "--attestation-reference", referencePath]
        goesOn name = stopAfter /= Just name
        exactlyOne what = \case
            [one] -> pure one
            other -> fail (what <> " stages " <> show (length other) <> " transactions, not one")
        -- the one token of the one output found, as its name and as the whole asset, the policy followed by the name, both in hexadecimal
        tokenOfTheOne what = \case
            [out]
                | MaryValue _ (MultiAsset assets) <- out ^. valueTxOutL
                , [(PolicyID (ScriptHash policy), names)] <- Map.toList assets
                , [(AssetName name, 1)] <- Map.toList names ->
                    pure (hexOf (SBS.fromShort name), hexOf (hashToBytes policy) <> hexOf (SBS.fromShort name))
            found -> fail (what <> " is not one output holding one token: " <> show found)
        activeToken datum = do
            outputs <- withinSecs 30 "query the checkpoint address" (queryUTxOs provider (roleAddress env0 Active))
            case [held | held@(_, out) <- outputs, holdsCheckpointToken env0 datum out] of
                [one] -> pure one
                found -> fail ("the checkpoint address holds " <> show (length found) <> " outputs with the active token of that key state, not one")
        field label out = maybe (fail ("the command printed no " <> label <> ":\n" <> take 1500 out)) pure (lineValue label out)
        expectField label out wanted = field label out >>= \printed -> unless (printed == wanted) (fail (label <> ": wanted " <> wanted <> ", the command printed " <> printed))
    -- the identifier is registered and folded: the booking and the fold are the registry's own commands, not this slice's
    _ <- step "registration of the attested identifier, external" registerArgs (setupPayer setup)
    _ <- step "fold of the attested identifier, external" foldArgs (setupFolder setup)
    -- publish: one transaction, one output that holds the policy's script, and a record that names it
    published <- step "attestation publish, external" publishArgs (setupPayer setup)
    published0 <- exactlyOne "the publication" published
    recorded <- BS.readFile referencePath >>= either fail pure . eitherDecodeStrict' :: IO Value
    (policyHex, referenceTx, referenceIx) <- case recorded of
        Object o
            | Just (String policy) <- KeyMap.lookup "policy" o
            , Just (Object reference) <- KeyMap.lookup "reference" o
            , Just (String transaction) <- KeyMap.lookup "transaction" reference
            , Just (Number index) <- KeyMap.lookup "index" reference ->
                pure (Text.unpack policy, Text.unpack transaction, round index :: Integer)
        _ -> fail ("the record of the publication names no policy and reference: " <> take 400 (show recorded))
    policyRaw <- either (fail . ("the policy id of the record is not hexadecimal: " <>)) pure (convertFromBase Base16 (B8.pack policyHex) :: Either String BS.ByteString)
    unless (BS.length policyRaw == 28) $ fail "the policy id of the record is not a script hash"
    -- the policy of the release, derived here from the blueprint and the two constants of the registry the chain holds, never from the record under test
    blueprint <- resolveAttestedBlueprintPath >>= DeploymentScript.loadBlueprint >>= either fail pure
    expected <-
        either fail pure $
            deriveFreshnessPolicy blueprint (AttestationContext (scriptHashBytes (envStateHash env0)) (scriptHashBytes (envApplicationHash env0)))
    -- the commitment script both observers are applied to: the release's, held by no record of a registry
    commitment <- either fail pure (DeploymentScript.deriveCommitmentFamily blueprint)
    let policyId = PolicyID (ScriptHash (fromMaybe (error "a 28-byte hash") (hashFromBytes policyRaw)))
        expectedPolicy = PolicyID (DeploymentScript.artifactScriptHash expected)
        carriesScript out = out ^. referenceScriptTxOutL /= SNothing
        scriptOutputs = [ix | (ix, out) <- zip [0 :: Integer ..] (toList (published0 ^. bodyTxL . outputsTxBodyL)), carriesScript out]
    unless (scriptOutputs == [referenceIx]) $ fail ("the output that carries the script is " <> show scriptOutputs <> ", the record names " <> show referenceIx)
    unless (Text.unpack (renderTransactionId (txIdTx published0)) == referenceTx) $
        fail "the record names another transaction than the one the bundle holds"
    unless (policyId == expectedPolicy) $ fail "the policy the record names is not the release's policy applied to the registry's two constants"
    -- and it is the policy the identities page publishes for the registries `ckeri registry deploy` creates: the page derives it with this very function
    identitiesPolicy <- either fail pure (deployedFreshnessPolicy devnetTerms blueprint)
    unless (policyId == PolicyID (DeploymentScript.artifactScriptHash identitiesPolicy)) $
        fail "the policy this journey publishes is not the one the identities page derives for the registries ckeri creates"
    held <- withinSecs 30 "query the payer after the publication" (queryUTxOs provider genesisAddr)
    referenceOutput <- case [out | (TxIn txId (TxIx ix), out) <- held, txId == txIdTx published0, toInteger ix == referenceIx] of
        [one] -> pure one
        _ -> fail "the output the record names is not on the chain"
    -- and the script the chain holds at that output is the release's policy, not merely a script
    case referenceOutput ^. referenceScriptTxOutL of
        SJust script | hashScript script == DeploymentScript.artifactScriptHash expected -> pure ()
        _ -> fail "the output the record names does not carry the release's policy as its script"
    when (goesOn "publish") $ do
        -- the replies of the identifier's witnesses to the state the checkpoint holds, signed by their seeds, dated a few seconds ago
        now <- nowMs
        let state = Replies.stateOfInception inceptionSpec icp
            repliesFor st = BS.concat [Replies.replyStream st w (now - 4_000 + 100 * i) (now - 3_600_000) | (i, w) <- zip [0 ..] witnesses]
        BS.writeFile repliesPath (repliesFor state)
        minted <- step "attestation mint, external" (mintArgs repliesPath) (setupPayer setup)
        mintTx <- exactlyOne "the mint" minted
        -- the mint reads the published policy by reference and carries no script of its own
        unless (TxIn (txIdTx published0) (TxIx (fromInteger referenceIx)) `Set.member` (mintTx ^. bodyTxL . referenceInputsTxBodyL)) $
            fail "the mint does not read the published policy as a reference input"
        unless (Map.null (mintTx ^. witsTxL . scriptTxWitsL)) $ fail "the mint carries a script in its witnesses instead of reading the published one"
        let MultiAsset mintedAssets = mintTx ^. bodyTxL . mintTxBodyL
        name <- case [SBS.fromShort n | Just names <- [Map.lookup policyId mintedAssets], (AssetName n, 1) <- Map.toList names] of
            [one] | Map.size mintedAssets == 1 -> pure one
            other -> fail ("the mint is not one unit of one name under the published policy: " <> show other)
        let nameHex = B8.unpack (convertToBase Base16 name :: BS.ByteString)
        heldAfterMint <- withinSecs 30 "query the payer after the mint" (queryUTxOs provider genesisAddr)
        unless (any (hasAsset policyId name . snd) heldAfterMint) $ fail "the minted token is not on the chain at the payer"
        -- read: the attestation the command minted, as the journey signed it, naming the checkpoint's state
        (readCode, readOut, readErr) <- run "attestation read, before the advance" readArgs
        unless (readCode == ExitSuccess) $ fail ("attestation read failed: " <> show readCode <> " " <> readErr <> take 1500 readOut)
        expectField "attestations" readOut "1"
        expectField "attestation" readOut nameHex
        expectField "attestation-replies" readOut "12"
        -- every fact of the attestation, against what the journey signed and what the chain holds: the replies state the inception (s 0, its digest, the establishment 0), and the keys
        -- and thresholds are those of the checkpoint datum the fold delivered, read from the chain here and not from the command
        checkpointOut <- activeToken (inceptionDatum inception)
        position <- maybe (fail "the delivered checkpoint is not a live version 2 datum") pure (inlineDatumOf (snd checkpointOut) >>= livePosition)
        let cbor = B8.unpack . convertToBase Base16 . canonicalCborData
        expectField "attestation-output" readOut (renderTxIn (TxIn (txIdTx mintTx) (TxIx 0)))
        expectField "attestation-sequence" readOut "0"
        expectField "attestation-digest" readOut (B8.unpack (KelFixtures.madeDigest icp))
        expectField "attestation-establishment" readOut (show (psSn position))
        expectField "attestation-keys" readOut (unwords (map B8.unpack (keyDigests (psK position))))
        expectField "attestation-keys-threshold" readOut (cbor (keyThreshold (psK position)))
        expectField "attestation-next-keys" readOut (unwords (map (B8.unpack . convertToBase Base16) (keyDigests (psN position))))
        expectField "attestation-next-keys-threshold" readOut (cbor (keyThreshold (psN position)))
        expectField "attestation-attested-at" readOut (show (now - 4_000))
        expectField "attestation-names-current-state" readOut "yes"
        -- the age is the chain time at the read less the attested time, within the second the block time is read to and the slot it starts in
        tipBefore <- chainTipStartMs (setupWorld setup)
        (agedCode, agedOut, agedErr) <- run "attestation read, for its age" readArgs
        tipAfter <- chainTipStartMs (setupWorld setup)
        unless (agedCode == ExitSuccess) $ fail ("attestation read failed: " <> show agedCode <> " " <> agedErr <> take 1500 agedOut)
        ageNow <- field "attestation-age" agedOut
        unless (not (null ageNow) && all (`elem` ("0123456789" :: String)) ageNow) $ fail ("the age of the attestation is not a number of milliseconds: " <> ageNow)
        let age = read ageNow :: Integer
            attestedAt = now - 4_000
            slack = 2_000
        unless (tipBefore - attestedAt - slack <= age && age <= tipAfter - attestedAt + slack) $
            fail ("the age " <> ageNow <> " ms is not the chain time (" <> show tipBefore <> ".." <> show tipAfter <> ") less the attested time " <> show attestedAt <> ", within " <> show slack <> " ms")
        when (goesOn "mint") $ do
            -- the checkpoint advances by the identifier's rotation: the attestation of the state before it names the state no longer
            _ <- step "advance of the attested identifier, external" advanceArgs (setupPayer setup)
            (afterCode, afterOut, afterErr) <- run "attestation read, after the advance" readArgs
            unless (afterCode == ExitSuccess) $ fail ("attestation read failed after the advance: " <> show afterCode <> " " <> afterErr <> take 1500 afterOut)
            expectField "attestations" afterOut "1"
            expectField "attestation" afterOut nameHex
            expectField "attestation-names-current-state" afterOut "no"
            -- a mint of the replies of the state before the advance is refused by the command, with nothing sent and nothing spent
            addressText <- either fail pure (testAddressText genesisAddr)
            lovelaceBefore <- walletLovelace provider genesisAddr
            let staleBundle = scratch </> "stale-mint.bundle"
            (staleCode, staleOut, staleErr) <- run "attestation mint of the replies of the state before the advance" (mintArgs repliesPath <> ["--wallet-address", addressText, "--bundle", staleBundle])
            unless (staleCode /= ExitSuccess && staleCode /= ExitFailure 19 && "notCheckpointState" `isInfixOf` (staleErr <> staleOut)) $
                fail ("the mint of the replies of the state before the advance is not refused as notCheckpointState: " <> show staleCode <> " " <> staleErr <> take 1500 staleOut)
            stagedStale <- Dir.doesFileExist staleBundle
            when stagedStale $ fail "the refused mint staged a bundle"
            lovelaceAfter <- walletLovelace provider genesisAddr
            unless (lovelaceBefore == lovelaceAfter) $ fail "the refused mint spent lovelace"
            when (goesOn "advance") $ do
                -- a unit nobody holds is refused by the command, before anything is built
                let nobody = replicate 32 'a' <> replicate 32 'b'
                (idleCode, idleOut, idleErr) <- run "attestation burn of a unit nobody holds" (burnArgs nobody <> ["--wallet-address", addressText, "--bundle", scratch </> "idle-burn.bundle"])
                unless (idleCode /= ExitSuccess && idleCode /= ExitFailure 19 && "nothing-held" `isInfixOf` (idleErr <> idleOut)) $
                    fail ("the burn of a unit nobody holds is not refused as nothing held: " <> show idleCode <> " " <> idleErr <> take 1500 idleOut)
                idleStaged <- Dir.doesFileExist (scratch </> "idle-burn.bundle")
                when idleStaged $ fail "the refused burn staged a bundle"
                -- the signer's overlay of this deployment (#749), written before anything is signed: its identifiers are the deployed scripts' hashes, obtained here
                -- from the deployment and the blueprint, and the attestation chosen to be burnt. A second overlay chooses a name nobody holds, for the rule below
                let chosenOverlay = scratch </> "chosen.overlay.ttl"
                    otherOverlay = scratch </> "other.overlay.ttl"
                    unpaidOverlay = scratch </> "unpaid.overlay.ttl"
                    -- the payer is the address the burn pays from and returns its change to, as a wallet writes the overlay
                    overlayArgs chosen path = ["registry", "overlay"] <> node <> files <> ["--burn-attestation", chosen, "--payer", addressText, "--overlay-out", path]
                    hashHex = hexOf . scriptHashBytes
                payerKeyHex <- case genesisAddr of
                    Addr _ (KeyHashObj (KeyHash key)) _ -> pure (hexOf (hashToBytes key))
                    _ -> fail "the payer of the journey is not a key address"
                forM_ [(nameHex, chosenOverlay), (nobody, otherOverlay)] $ \(chosen, path) -> do
                    (code, out, err) <- run "registry overlay" (overlayArgs chosen path)
                    unless (code == ExitSuccess) $ fail ("registry overlay failed: " <> show code <> " " <> err <> take 1500 out)
                -- the same overlay written without a payer: the payment rule has no payer to judge against
                (unpaidCode, unpaidOut, unpaidErr) <- run "registry overlay without a payer" (["registry", "overlay"] <> node <> files <> ["--burn-attestation", nameHex, "--overlay-out", unpaidOverlay])
                unless (unpaidCode == ExitSuccess) $ fail ("registry overlay without a payer failed: " <> show unpaidCode <> " " <> unpaidErr <> take 1500 unpaidOut)
                -- read as the rule checker reads it: each name followed to the identifier it references
                written <- overlayIdentifiers chosenOverlay
                -- the registry's two tokens, read from the outputs that hold them and not derived as the overlay derives them: the state token from the state
                -- output, whose datum is the root of the registered identifier, and the configuration token from the record held at the application address
                stateOutputs <- withinSecs 30 "query the registry state" (queryUTxOs provider (Tx.stateAddress (deploymentOf env0)))
                (stateName, stateToken) <- tokenOfTheOne "the registry state" [out | (_, out) <- stateOutputs, inlineDatumOf out == Just (stateDatum (registryRoot [checkpointKey env0 inception]))]
                applicationOutputs <- withinSecs 30 "query the application address" (queryUTxOs provider (Tx.applicationAddress (deploymentOf env0)))
                (_, configurationToken) <- tokenOfTheOne "the configuration record" [out | (_, out) <- applicationOutputs, isJust (inlineDatumOf out >>= configurationRecord)]
                let deployed =
                        [ ("ckeri.application", "PaymentScript", hashHex (envApplicationHash env0))
                        , ("ckeri.state-program", "PaymentScript", hashHex (envStateHash env0))
                        , ("ckeri.checkpoint", "PaymentScript", hashHex (envCheckpointHash env0))
                        , ("ckeri.freshness-attestation-policy", "PaymentScript", hashHex (DeploymentScript.artifactScriptHash expected))
                        , ("ckeri.bounty-commitment", "PaymentScript", hexOf (cfPolicy commitment))
                        ]
                            <> publishedEntries (setupRecord setup) (deploymentOf env0)
                            <> observerEntries (deploymentOf env0)
                            <> [ ("ckeri.registry", "AssetClass", stateToken)
                               , (stateName, "AssetClass", stateToken)
                               , ("ckeri.registry-configuration", "AssetClass", configurationToken)
                               , ("signer.burn-attestation", "AssetClass", hashHex (DeploymentScript.artifactScriptHash expected) <> nameHex)
                               , ("signer.payer", "PaymentKey", payerKeyHex)
                               , (addressText, "PaymentKey", payerKeyHex)
                               ]
                let named = [(label, identifierIri kind bytes) | (label, kind, bytes) <- deployed]
                unless (sort written == sort named) $ fail ("the overlay does not name the deployment: " <> show written <> ", the chain holds " <> show named)
                burned <- step "attestation burn, external" (burnArgs nameHex) (setupPayer setup)
                burnTx <- exactlyOne "the burn" burned
                unless (TxIn (txIdTx published0) (TxIx (fromInteger referenceIx)) `Set.member` (burnTx ^. bodyTxL . referenceInputsTxBodyL)) $
                    fail "the burn does not read the published policy as a reference input"
                unless (Map.null (burnTx ^. witsTxL . scriptTxWitsL)) $ fail "the burn carries a script in its witnesses instead of reading the published one"
                let MultiAsset burnedAssets = burnTx ^. bodyTxL . mintTxBodyL
                unless (Map.lookup policyId burnedAssets == Just (Map.singleton (AssetName (SBS.toShort name)) (-1))) $
                    fail ("the burn is not one unit of the attestation burnt: " <> show burnedAssets)
                -- the shipped rule, run by cq-rdf over the burn as it was signed: it passes under the overlay that chose this attestation, and under the overlay
                -- that chose another it reports a violation, so the pass comes from the two naming the same asset
                -- the rule on what lies outside the outputs and the rule on the scripts that run are judged apart: the graph of a transaction alone does not say who paid its collateral or
                -- what guards an output it spends, so the two refuse this honest burn here, and for that alone; the wallet, which is given the producers, is where they pass
                shipped <- requiredEnvironment "KERI_SIGNER_RULES"
                let rules = scratch </> "rules-by-hand"
                    outsideRules = scratch </> "rule-outside-the-outputs"
                    outsideRule = "nothing-outside-the-outputs.shacl.ttl"
                    scriptsRules = scratch </> "rule-scripts-that-run"
                    scriptsRule = "only-the-deployments-scripts.shacl.ttl"
                    folderOf file
                        | file == outsideRule = outsideRules
                        | file == scriptsRule = scriptsRules
                        | otherwise = rules
                shippedFiles <- filter (".shacl.ttl" `isSuffixOf`) <$> Dir.listDirectory shipped
                forM_ [outsideRule, scriptsRule] $ \file -> unless (file `elem` shippedFiles) $ fail ("the shipped rules do not hold " <> file <> ": " <> show shippedFiles)
                forM_ [rules, outsideRules, scriptsRules] Dir.createDirectory
                forM_ shippedFiles $ \file -> Dir.copyFile (shipped </> file) (folderOf file </> file)
                (outsideCode, outsideReport) <- signerRulesOn scratch outsideRules burnTx chosenOverlay
                unless (outsideCode == ExitFailure 1 && "does not carry the transaction that made the collateral" `isInfixOf` outsideReport && length (filter (== "sh:resultMessage") (words outsideReport)) == 1) $
                    fail ("the rule on what lies outside the outputs does not refuse the burn for its untraced collateral alone: " <> show outsideCode <> " " <> take 1500 outsideReport)
                (scriptsCode, scriptsReport) <- signerRulesOn scratch scriptsRules burnTx chosenOverlay
                let spentByBurn = Set.size (burnTx ^. bodyTxL . inputsTxBodyL)
                    said = length (filter (== "sh:resultMessage") (words scriptsReport))
                    unread = length (filter ("nobody can tell what guards an output" `isInfixOf`) (lines scriptsReport))
                unless (scriptsCode == ExitFailure 1 && said == unread && unread == spentByBurn) $
                    fail ("the rule on the scripts that run does not refuse the burn for its " <> show spentByBurn <> " untraced inputs alone: " <> show scriptsCode <> " " <> take 1500 scriptsReport)
                (chosenCode, chosenReport) <- signerRulesOn scratch rules burnTx chosenOverlay
                unless (chosenCode == ExitSuccess) $ fail ("the rule refuses the burn of the chosen attestation: " <> take 1500 chosenReport)
                (otherCode, otherReport) <- signerRulesOn scratch rules burnTx otherOverlay
                unless (otherCode == ExitFailure 1 && ["sh:conforms", "false"] `isInfixOf` words otherReport && "the chosen attestation is not burnt with quantity -1" `isInfixOf` otherReport) $
                    fail ("the rule accepts a burn of an attestation that was not chosen, or reports it for another reason: " <> show otherCode <> " " <> take 1500 otherReport)
                -- an overlay without a payer is not passed, whatever the burn: the payment rule reports that it has no payer to judge against
                (unpaidRuleCode, unpaidReport) <- signerRulesOn scratch rules burnTx unpaidOverlay
                unless (unpaidRuleCode == ExitFailure 1 && "the overlay names no payer" `isInfixOf` unpaidReport) $
                    fail ("the rules pass the chosen burn under an overlay that names no payer: " <> show unpaidRuleCode <> " " <> take 1500 unpaidReport)
                heldAfterBurn <- withinSecs 30 "query the payer after the burn" (queryUTxOs provider genesisAddr)
                when (any (hasAsset policyId name . snd) heldAfterBurn) $ fail "the burnt token is still held"
                (goneCode, goneOut, goneErr) <- run "attestation read, after the burn" readArgs
                unless (goneCode == ExitSuccess) $ fail ("attestation read failed after the burn: " <> show goneCode <> " " <> goneErr <> take 1500 goneOut)
                expectField "attestations" goneOut "0"
    Dir.removeDirectoryRecursive scratch

{- | The rule files of a folder run by @cq-rdf@ over the body of a signed transaction and one overlay: the exit of the check and its report.
The graphs and the report pass through files and are read as bytes: a body graph carries characters outside ASCII, and the suite's sandbox has no UTF-8 locale.
-}
signerRulesOn :: FilePath -> FilePath -> ConwayTx -> FilePath -> IO (ExitCode, String)
signerRulesOn scratch rules tx overlayPath = do
    let file suffix = scratch </> (takeBaseName overlayPath <> suffix)
        convert args out = do
            (code, _, err) <- Proc.readProcessWithExitCode "cq-rdf" (args <> ["--out", out]) ""
            unless (code == ExitSuccess) $ fail ("cq-rdf " <> unwords args <> " failed: " <> show code <> " " <> take 1500 err)
    BSL.writeFile (file ".tx.cbor") (serialize (eraProtVerLow @ConwayEra) tx)
    convert ["body", "--in", file ".tx.cbor"] (file ".body.ttl")
    convert ["overlay", "--in", overlayPath] (file ".names.ttl")
    graph <- (<>) <$> BS.readFile (file ".body.ttl") <*> BS.readFile (file ".names.ttl")
    BS.writeFile (file ".graph.ttl") graph
    code <- withBinaryFile (file ".graph.ttl") ReadMode $ \input ->
        Proc.withCreateProcess
            (Proc.proc "cq-rdf" ["shacl", "--shapes", rules, "--out", file ".report.ttl"]){Proc.std_in = Proc.UseHandle input}
            (\_ _ _ process -> Proc.waitForProcess process)
    report <- BS.readFile (file ".report.ttl")
    pure (code, B8.unpack report)

{- | @ckeri wallet send@, @sign@ and @submit@ on a devnet, run through the mount of the installed command and read back from the chain (#740). The payer's vault holds the devnet's genesis
key; the recipient is the folder's address. The payment is made twice: by @send@ alone, which signs from the vault and submits; and by @send --bundle@, which writes the bundle for the payer's
address and opens no vault, then @sign@ from the vault, then @submit@. Each is found on the chain as the recipient's balance, and the second is found as the transaction the bundle names: the output
the recipient holds is read from the node by the identity the bundle records, which is obtained from the command that wrote it.
-}
walletMountJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
walletMountJourney _startMs socket lsq _ltxs = do
    let provider = mkN2CProvider lsq
    scratch <- freshScratch "wallet-mount"
    let vaultFile = scratch </> "payer.vault"
        bundlePath = scratch </> "payment.bundle"
        witnessDir = scratch </> "witnesses"
    sealVaultOf genesisSignKey vaultFile externalPassphrase
    providerFlags <- providerArgsFor socket
    payerText <- either fail pure (testAddressText genesisAddr)
    recipientText <- either fail pure (testAddressText folderAddress)
    -- the tree is reached through ckeri alone: the program runs in an environment that holds neither Singular nor cwt by name (its PATH is a folder with ckeri in it) and none of the variables of the suite,
    -- and each of the three steps is first shown to be refused by ckeri's own mount when a removed name is present, which a step handled elsewhere would not do
    ckeriExe <- Dir.findExecutable "ckeri" >>= maybe (fail "ckeri is not on the PATH") pure
    let binDirectory = scratch </> "bin"
    Dir.createDirectory binDirectory
    Dir.createFileLink ckeriExe (binDirectory </> "ckeri")
    forM_ walletSteps (mountRefuses ckeriExe >=> either fail pure)
    let ckeri label args input =
            withinSecs 300 label $ do
                (code, out, err) <-
                    Proc.readCreateProcessWithExitCode
                        (Proc.proc "ckeri" args){Proc.cwd = Just scratch, Proc.env = Just [("PATH", binDirectory), ("HOME", scratch), ("XDG_STATE_HOME", scratch </> "state")]}
                        input
                dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
                unless (code == ExitSuccess) $ fail (label <> " exited " <> show code <> ": " <> take 600 err <> take 600 out)
                pure out
        held = sum . map (unCoin . (^. coinTxOutL) . snd) <$> withinSecs 30 "query the recipient" (queryUTxOs provider folderAddress)
    before <- held
    _ <- ckeri "ckeri wallet send" (["wallet", "send", "--to", recipientText <> " 5 ada", "--signing-key-vault", vaultFile, "--passphrase-fd", "0", "--yes"] <> providerFlags) (externalPassphrase <> "\n")
    afterSend <- held
    unless (afterSend - before == 5_000_000) $ fail ("ckeri wallet send: the recipient holds " <> show (afterSend - before) <> " lovelace more, not 5000000")
    _ <- ckeri "ckeri wallet send --bundle" (["wallet", "send", "--bundle", bundlePath, "--from", payerText, "--to", recipientText <> " 7 ada", "--yes"] <> providerFlags) ""
    unsigned <- BS.readFile bundlePath
    bundle <- either (fail . ("the bundle ckeri wallet send wrote is refused: " <>) . show) pure (decodeBundle unsigned)
    either (fail . ("the bundle ckeri wallet send wrote is not consistent: " <>) . show) pure (checkBundle bundle)
    afterWrite <- held
    unless (afterWrite == afterSend) $ fail "writing the bundle moved lovelace: it must send nothing"
    _ <- ckeri "ckeri wallet sign" ["wallet", "sign", bundlePath, "--signing-key-vault", vaultFile, "--passphrase-fd", "0", "--out", witnessDir] (externalPassphrase <> "\n")
    afterSign <- held
    unless (afterSign == afterSend) $ fail "signing moved lovelace: it must send nothing"
    _ <- ckeri "ckeri wallet submit" (["wallet", "submit", bundlePath, "--witnesses", witnessDir] <> providerFlags) ""
    afterSubmit <- held
    unless (afterSubmit - afterSend == 7_000_000) $ fail ("ckeri wallet submit: the recipient holds " <> show (afterSubmit - afterSend) <> " lovelace more, not 7000000")
    -- the transaction the chain holds is the one the bundle names: the recipient's output of 7 ada is the output of a transaction under an identity the bundle records
    outputs <- withinSecs 30 "query the recipient" (queryUTxOs provider folderAddress)
    let identities = [Text.pack (hexOf (bundleTxIdentity entry)) | entry <- toList (bundleTransactions bundle)]
        sevenAda = [txIn | (txIn@(TxIn txId _), out) <- outputs, unCoin (out ^. coinTxOutL) == 7_000_000, renderTransactionId txId `elem` identities]
    unless (length sevenAda == 1) $ fail ("the chain holds " <> show (length sevenAda) <> " outputs of 7 ada under the bundle's identities, not one")
    dbg ("wallet mount: send, sign and submit found on the chain; the bundle's transaction " <> show identities)

-- | The three commands of the wallet tree the journey runs.
walletSteps :: [String]
walletSteps = ["send", "sign", "submit"]

{- | Whether a step of the wallet tree is reached through the mount of the program: the removed variable CKERI_KOIOS_URL, alone in an environment with no PATH, is refused by the mount before the library
reads anything, with the status of a refused line and the name in the first line. A step the program handles itself, or hands to another program, does not say it.
-}
mountRefuses :: FilePath -> String -> IO (Either String ())
mountRefuses executable step = do
    (code, _, err) <-
        Proc.readCreateProcessWithExitCode
            (Proc.proc executable ["wallet", step]){Proc.env = Just [("PATH", ""), ("CKERI_KOIOS_URL", "probe")]}
            ""
    pure $
        if code == ExitFailure 2 && "ckeri: CKERI_KOIOS_URL was removed:" `isPrefixOf` takeWhile (/= '\n') err
            then Right ()
            else Left ("ckeri wallet " <> step <> " is not refused by the mount for a removed name: exit " <> show code <> ", standard error " <> show (take 200 err))

{- | The control of the guard: with ckeri itself every step is found to go through the mount, and with a program that routes one step around it (it answers that step without the mount, and hands every
other to ckeri) exactly that step is found out, each of the three in turn. Needs no chain.
-}
walletMountGuardControl :: IO ()
walletMountGuardControl = do
    ckeriExe <- Dir.findExecutable "ckeri" >>= maybe (fail "ckeri is not on the PATH") pure
    scratch <- freshScratch "wallet-mount-guard"
    through <- mapM (mountRefuses ckeriExe) walletSteps
    unless (all isRight through) $ fail ("ckeri's own steps were not all found to go through the mount: " <> show through)
    forM_ walletSteps $ \routed -> do
        let wrapper = scratch </> ("around-" <> routed)
        writeFile wrapper ("#!/bin/sh\nif [ \"$2\" = " <> routed <> " ]; then exit 0; fi\nexec " <> ckeriExe <> " \"$@\"\n")
        permissions <- Dir.getPermissions wrapper
        Dir.setPermissions wrapper (Dir.setOwnerExecutable True permissions)
        found <- mapM (\step -> (,) step . isRight <$> mountRefuses wrapper step) walletSteps
        unless (found == [(step, step /= routed) | step <- walletSteps]) $
            fail ("a program routing " <> routed <> " around the mount was not found out by that step alone: " <> show found)
