{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : CheckpointTxBuilder
Description : Production-shaped #114 checkpoint transactions for withDevnet

Loads the tracked-source Aiken blueprint, applies the production checkpoint
validator's deployment parameters in order, and builds real Conway
transactions for Register, Advance and Convict.

The pinned devnet's 251-entry Plutus V3 model cannot price the Plomin builtins
used by the real hash-proof policy.  This boundary therefore executes and
asserts that exact mint failure.  Advance remains a real production-script
staging rejection.
-}
module CheckpointTxBuilder (
    CheckpointEnv (..),
    CheckpointInput (..),
    RejectionEvidence,
    stagedCheckpointDevnet,
    stagedProtectedCheckpointDevnet,
    stagedCheckpointDevnetSocket,
    advanceRejection,
    hashProofMintOldCostRejection,
    rejectionIsOldCostPlominBoundary,
    rejectionReachedProductionScript,
    productionRegisterScenario,
    bookingSettlementsJourney,
    bookingRefusedWithoutAttestationJourney,
    registryJourney,
    DeployTiming (..),
    stagedBareDevnet,
    stagedBareDevnetWithin,
    stagedBareDevnetStarted,
    stagedFacadeDevnetStarted,
    registryDeployJourney,
    attestedDeployJourney,
    FoldKey (..),
    registryBookingJourney,
    registryExternalJourney,
    registryExternalAdvanceJourney,
    largeDenominatorJourney,
    referenceInputMarginsRotationFixture,
    referenceInputMarginsRotationLargest,
    referenceInputMarginsFreeze,
    spellingExportJourney,
    productionRegisterAdvanceScenario,
    productionRegisterConvictScenario,
    productionRegisterFreezeScenario,
    freezeThenDepositJourney,
    productionRegisterTopUpScenario,
    productionFrozenTopUpScenario,
    terminationJourney,
    Stage (..),
    Observer,
    Party (..),
    consumerParty,
    registrySeed,
    awaitChainTime,
    resolveAttestedBlueprintPath,
    buildAdvanceTx,
) where

import Cardano.Crypto.DSIGN (
    SignKeyDSIGN,
    deriveVerKeyDSIGN,
    genKeyDSIGN,
    rawSerialiseSigDSIGN,
    rawSerialiseSignKeyDSIGN,
    rawSerialiseVerKeyDSIGN,
    signDSIGN,
 )
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.KERI.AID.Application (
    Action (..),
    ApplicationParameters (..),
    Change (..),
    OutputReference (..),
    RegistrationData (..),
    RegistryIdentity (..),
    SpendAction (..),
    StateMint (..),
    actionData,
    activeLeaf,
    activeTokenName,
    configurationTokenName,
    spendActionData,
    stateDatumData,
    stateMintData,
    stateSpendData,
    stateTokenName,
    terminalLeaf,
    terminationApprovalName,
 )
import Cardano.KERI.AID.Application.StateTemplate (stateTemplate)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.CESR (Primitive (..), parsePrimitive, qb64Aid, qb64Verkey)
import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEvidence (..),
    advancePredicate,
 )
import Cardano.KERI.AID.Checkpoint.BountyCommitment (
    BountyCommitment (..),
    BountyCommitmentPlan (..),
    BountyMint (..),
    BountyScope (..),
    BountySpend (..),
    CommitmentFamily (..),
    CommitmentParameters (..),
    CommitmentPayout (..),
    ConvictionTarget (..),
    ResolvedCommitment (..),
    SlotRange (..),
    atOrAfter,
    atOrBefore,
    prepareBountyCommitment,
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyStateView (..),
    checkpointDatumToData,
    convictedOf,
    datumKeyState,
    keyMaterialOf,
    liveOfInception,
    liveOfKeyState,
    rotatedLive,
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (
    BondOption (..),
    DepositFacts (..),
    DepositInput (..),
    DepositIntent (..),
    DepositParams (..),
    DepositRefusal,
    depositIntentPreimage,
    depositVerdict,
    requiredIntent,
 )
import Cardano.KERI.AID.Checkpoint.Enforcement (EnforcementEvidence (..))
import Cardano.KERI.AID.Checkpoint.Entitlement (
    EntitledEnforcementPlan (..),
    enforcementEvidenceDigest,
    prepareEntitledEnforcement,
 )
import Cardano.KERI.AID.Checkpoint.Freeze (
    FreezeEvidence (..),
    FreezeParams (..),
    FreezeSettlement (..),
    freezeSettlement,
    frozenLive,
 )
import Cardano.KERI.AID.Checkpoint.FreezeBond (
    Inclusivity (..),
    RawBound (..),
    Role (..),
 )
import Cardano.KERI.AID.Checkpoint.Message (
    SpentCheckpoint (..),
    deriveAidAssetName,
 )
import Cardano.KERI.AID.Checkpoint.Registration (
    RegistrationEvidence (..),
    hex6,
    listJson,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..))
import Cardano.KERI.AID.Checkpoint.TopUp (
    TopUpParams (..),
    TopUpSettlement (..),
    markedLive,
    topUpSettlement,
 )
import Cardano.KERI.AID.Checkpoint.Value (
    RotationSettlement (..),
    checkpointMinAda,
    heldValue,
    rotationSettlement,
    withValue,
 )
import Cardano.KERI.AID.Checkpoint.Wire (
    advanceEvidenceData,
    advanceSpendRedeemerData,
    asPlcData,
    convictObserverRedeemerData,
    convictSpendRedeemerData,
    freezeEvidenceData,
    releaseSpendRedeemerData,
    topUpSpendRedeemerData,
 )
import Cardano.KERI.AID.Consumer qualified as Consumer
import Cardano.KERI.AID.E2E.Datum (extractDatum, mkInlineDatum, rawInlineData)
import Cardano.KERI.AID.E2E.DevnetTerms (checkpointForecastSlots, checkpointJourneyTerms, checkpointValiditySlots, devnetTerms)
import Cardano.KERI.AID.E2E.EvaluationParity (evaluationsOf)
import Cardano.KERI.AID.E2E.FoldGuard (
    BookingRefusal (..),
    FoldRefusal (..),
    bookingRefusal,
 )
import Cardano.KERI.AID.E2E.MpfProof (prove)
import Cardano.KERI.AID.E2E.MpfTrie qualified as Registry
import Cardano.KERI.AID.E2E.Rejection (consumedInputAlone, ledgerRejection, refuseExpiry, refuseExpiryBeside, refuseSpentInterval, retryExpiredWith)
import Cardano.KERI.AID.E2E.Script (
    ScriptArtifact (..),
    applyCommitmentParams,
    computeScriptHash,
    deriveCommitmentFamily,
    extractCompiledCodeExact,
    loadBlueprint,
    mkCageScript,
    observerArtifacts,
    scriptHashBytes,
    v1CommitmentParameters,
 )
import Cardano.KERI.AID.Migration.Types (OutputRef (..))
import Cardano.KERI.AID.Release qualified as Rel
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.BundleInspection (postSubmitCountRefusals, preSigningCountRefusals, receiptStatedBodies, stagesLongBound, windowRefusals)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), inceptionFromEvent, parseInceptionExport, parseRotationExport)
import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosAccess (..), KoiosOpened (..), openKoios, renderKoiosStartFailure)
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), purposeName, requireRefusedAt, verdictAt)
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    registryInitialFloor,
    registryMinimumDeposit,
 )
import Cardano.KERI.Deployment.RegistryAdvance (planAdvanceFor)
import Cardano.KERI.Deployment.RegistryChain (bookingDenominatorLimit, rotationDenominatorLimit)
import Cardano.KERI.Deployment.RegistryDeploy qualified as Deploy
import Cardano.KERI.Deployment.RegistryDerivation (deriveDeployment, koiosDerivationAccess, renderDerivationRefusal)
import Cardano.KERI.Deployment.RegistryFiles qualified as Files
import Cardano.KERI.Deployment.RegistryRequest (registrationOfOutput)
import Cardano.KERI.Deployment.RegistryTransactions (
    Booking (..),
    ValidityPlan (..),
    mintingIndex,
    outputReferenceOf,
    redeemerMap,
    registryProof,
    registryRootOf,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.RegistryTransactions qualified as Tx
import Cardano.KERI.Deployment.RegistryWrite (registryToken)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.WalletHolding (requireNoneHeld)
import Cardano.Ledger.Address (
    AccountAddress (..),
    AccountId (..),
    Addr (..),
    Withdrawals (..),
    serialiseAddr,
 )
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppCostModelsL, ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), costModelsValid, getCostModelParams)
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.PParams (ppProtocolVersionL)
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    certsTxBodyL,
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    referenceInputsTxBodyL,
    reqSignerHashesTxBodyL,
    totalCollateralTxBodyL,
    treasuryDonationTxBodyL,
    vldtTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    addrTxOutL,
    coinTxOutL,
    datumTxOutL,
    getMinCoinTxOut,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.Api.Tx.Wits (addrTxWitsL, bootAddrTxWitsL, rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (
    Inject (..),
    Network (Testnet),
    ProtVer (..),
    StrictMaybe (SJust, SNothing),
    TxIx (..),
 )
import Cardano.Ledger.Binary (decCBOR, decodeFullAnnotator, serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.PParams (ppMaxRefScriptSizePerTxG)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxCert (ConwayDelegCert (..), ConwayTxCert (..))
import Cardano.Ledger.Core (
    Script,
    bodyTxL,
    eraProtVerHigh,
    eraProtVerLow,
    fromNativeScript,
    hashScript,
    ppKeyDepositL,
    ppMaxTxSizeL,
 )
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash, unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), asWitness)
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.Shelley.Scripts (pattern RequireSignature)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Devnet (withCardanoNode)
import Cardano.Node.Client.E2E.Governance (enactPV11Transition)
import Cardano.Node.Client.E2E.Setup (
    DevnetConfig (devnetTargetPV),
    TargetPV (PV11),
    addKeyWitness,
    assertPV11Enacted,
    defaultDevnetConfig,
    devnetMagic,
    genesisAddr,
    genesisDir,
    genesisSignKey,
    keyHashFromSignKey,
    mkSignKey,
    withDevnetConfig,
 )
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Connection (
    newLSQChannel,
    newLTxSChannel,
    runNodeClient,
 )
import Cardano.Node.Client.N2C.Provider (mkN2CProvider)
import Cardano.Node.Client.N2C.Submitter (mkN2CSubmitter)
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Cardano.Node.Client.Provider (
    LedgerSnapshot (..),
    Provider (..),
    SlotNo (..),
 )
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Node.Client.Validity (ValidityChoice (AutoLongest))
import Cardano.Tx.Balance (
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTx,
    balanceTxWith,
    computeScriptIntegrity,
    refScriptsSize,
 )
import Codec.Binary.Bech32 qualified as Bech32
import Control.Applicative ((<|>))
import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (async, cancel)
import Control.Exception (IOException, SomeException, finally, throwIO, try)
import Control.Monad (forM, forM_, unless, when)
import Data.Aeson (Value (..), eitherDecodeFileStrict, eitherDecodeStrict', encode, object, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor qualified as Bifunctor
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft, fromRight, rights)
import Data.Foldable (toList)
import Data.Functor ((<&>))
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.List (elemIndex, find, intercalate, isInfixOf, isPrefixOf, isSuffixOf, nub, sort, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, listToMaybe, mapMaybe)
import Data.Ord (Down (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Text
import Data.Time.Clock.POSIX (getPOSIXTime, utcTimeToPOSIXSeconds)
import Data.Time.Format.ISO8601 (iso8601ParseM)
import Data.Word (Word32, Word8)
import Lens.Micro ((%~), (&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data (Data (..))
import PlutusCore.Data qualified as PLC
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Passphrase (mkPassphrase)
import Singular.CLI.Vault (VaultRefusal (..), createVaultFile, renderVaultRefusal, sealVault, vaultWorkFactor)
import Singular.Registry.Bundle (Bundle (..), BundleTransaction (..), checkBundle, decodeBundle, decodeTransactionEnvelope)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.StateToken (parseStateToken, renderStateToken)
import System.Directory qualified as Dir
import System.Environment (getEnvironment, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO (
    BufferMode (LineBuffering),
    hGetLine,
    hPutStrLn,
    hSetBuffering,
    stderr,
    stdout,
 )
import System.IO.Unsafe (unsafePerformIO)
import System.Process qualified as Proc
import System.Timeout (timeout)
import Text.Read (readMaybe)

data CheckpointEnv = CheckpointEnv
    { envCheckpointScript :: !(Script ConwayEra)
    , envCheckpointBytes :: !SBS.ShortByteString
    , envCheckpointHash :: !ScriptHash
    , envCheckpointPolicy :: !PolicyID
    , envLifecycleScript :: !(Script ConwayEra)
    , envLifecycleBytes :: !SBS.ShortByteString
    , envLifecycleHash :: !ScriptHash
    , envAdvanceScript :: !(Script ConwayEra)
    , envAdvanceBytes :: !SBS.ShortByteString
    , envAdvanceHash :: !ScriptHash
    , envPolicies :: !AdvanceAttestation
    -- ^ the fact policy and the change policy the registry's key-state moves mint under
    , envFactReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envChangeReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envEnforcementScript :: !(Script ConwayEra)
    , envEnforcementBytes :: !SBS.ShortByteString
    , envEnforcementHash :: !ScriptHash
    , envEnforcementReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envEntitlementScript :: !(Script ConwayEra)
    , envEntitlementBytes :: !SBS.ShortByteString
    , envEntitlementHash :: !ScriptHash
    , envEntitlementReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envCommitmentFamily :: !CommitmentFamily
    {- ^ #280 DM-280-ENV: the applied #271 family both enforcement observers
    were parameterised with, retained so a settlement cannot be planned
    against any other reservation program.
    -}
    , envCommitmentScript :: !(Script ConwayEra)
    , envCommitmentBytes :: !SBS.ShortByteString
    , envCommitmentHash :: !ScriptHash
    , envCommitmentPolicy :: !PolicyID
    , envCommitmentReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envHashProofScript :: !(Script ConwayEra)
    , envHashProofBytes :: !SBS.ShortByteString
    , envHashProofHash :: !ScriptHash
    , envHashProofPolicy :: !PolicyID
    , envRegistry :: !RegistryScripts
    -- ^ the registry the run is built on, and the scripts derived for it
    , envTerms :: !RegistryTerms
    , envWideValiditySlots :: !Integer
    -- ^ the width, in slots, of the validity interval of a registration booking and of a registration fold: 25 on a chain with the stock genesis, 'checkpointValiditySlots' on the chain of the checkpoint journeys
    , envApplicationScript :: !(Script ConwayEra)
    , envApplicationHash :: !ScriptHash
    , envStateScript :: !(Script ConwayEra)
    , envAttestationScript :: !(Script ConwayEra)
    , envStateHash :: !ScriptHash
    , envTemplateOutput :: !(Maybe (TxIn, TxOut ConwayEra))
    , envApplicationReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envStateReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envAttestationReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envHashProofReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envConfiguration :: !(Maybe (TxIn, TxOut ConwayEra))
    -- ^ the registry's configuration record, once its genesis has settled
    , envProvider :: !(Provider IO)
    , envSubmitter :: !(Submitter IO)
    , envOwner :: !Addr
    }

data CheckpointInput = CheckpointInput
    { checkpointUtxo :: !(TxIn, TxOut ConwayEra)
    , checkpointDatum :: !KeyStateView
    -- ^ the key state of the output's datum
    , checkpointFacts :: !CheckpointDatumV2
    -- ^ the version 2 datum the output carries, as read from the chain
    }

data RejectionEvidence = RejectionEvidence
    { rejectionLabel :: !String
    , rejectionTxId :: !TxId
    , rejectionDiagnostic :: !String
    , rejectionIsPhase2 :: !Bool
    , rejectionCostModelEntries :: !Int
    }
    deriving stock (Show)

{- | The amounts of the registry the devnet journeys create: the release's terms ('devnetTerms'), not those of the deployed M1 generation, so the floors the
journeys expect a checkpoint to hold are the ones its registry was created with.
-}
registrationBond :: Integer
registrationBond = termsDeposit (registryCheckpointTerms devnetTerms)

freezeBond :: Integer
freezeBond = termsFreezeBond (registryCheckpointTerms devnetTerms)

premium :: Integer
premium = termsPremium (registryCheckpointTerms devnetTerms)

{- | The pool a registration funds beyond its deposit and bond: enough for
the premium of one rotation and a remainder the conviction refunds.
-}
initialPool :: Integer
initialPool = premium + 1_000_000

scriptFee :: Integer
scriptFee = 3_000_000

pollAttempts :: Int
pollAttempts = 40

stagedCheckpointDevnet :: (CheckpointEnv -> IO ()) -> IO ()
stagedCheckpointDevnet = stagedCheckpointDevnetWith checkpointJourneyTerms

{- | The same chain with a protected registry: the terms of the checkpoint journeys with the bound of equivocating witnesses set to one, as the
product deploys it (the registry holds its authenticated configuration, and every move reads it and carries the joint witness evidence).
-}
stagedProtectedCheckpointDevnet :: (CheckpointEnv -> IO ()) -> IO ()
stagedProtectedCheckpointDevnet = stagedCheckpointDevnetWith checkpointJourneyTerms{registryMaxEquivocators = Just 1}

stagedCheckpointDevnetWith :: RegistryTerms -> (CheckpointEnv -> IO ()) -> IO ()
stagedCheckpointDevnetWith terms action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    blueprintPath <- resolveAttestedBlueprintPath
    assertPinnedPv11Fixture
    withinSecs 600 "checkpoint withDevnet"
        $ withDevnetConfig
            defaultDevnetConfig{devnetTargetPV = PV11}
        $ \lsq ltxs -> setupCheckpointEnv terms blueprintPath lsq ltxs action

{- | Like 'stagedCheckpointDevnet' but also hands the caller the devnet's real
N2C socket path, needed by a consumer that brings its own client up against
the same node (#175's live follower composition smoke).

Uses the plain, non-restartable 'withCardanoNode' bracket — the same PV11 +
N2C bring-up 'withDevnetConfig' performs internally, just with the socket
exposed. No restart, pause, or signal capability is exposed: the retained
SC-1 leg needs none of it.
-}
stagedCheckpointDevnetSocket ::
    (FilePath -> CheckpointEnv -> IO a) -> IO a
stagedCheckpointDevnetSocket action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    blueprintPath <- resolveAttestedBlueprintPath
    assertPinnedPv11Fixture
    gDir <- genesisDir
    withinSecs 600 "follower withDevnet+socket" $
        withCardanoNode gDir $
            \sock _startMs -> do
                lsq <- newLSQChannel 16
                ltxs <- newLTxSChannel 16
                client <- async $ runNodeClient devnetMagic sock lsq ltxs
                ( do
                        enactPV11Transition lsq ltxs
                        setupCheckpointEnv checkpointJourneyTerms blueprintPath lsq ltxs (action sock)
                    )
                    `finally` cancel client

{- | The blueprint of the attested generation, the registry the journeys run on: the policies carry the reader the
builders write for, and the earlier generation's scripts reject what the builders write (NOTE-136: that registry is
abandoned).
-}
resolveAttestedBlueprintPath :: IO FilePath
resolveAttestedBlueprintPath =
    lookupEnv "KERI_ATTESTED_BLUEPRINT" >>= maybe (fail "KERI_ATTESTED_BLUEPRINT not set") pure

{- | The chain of the checkpoint journeys and of the handover journey is the one whose forecast admits their validity window: the genesis the node is started on (the directory the given variable names) states a security parameter
and an active-slot coefficient whose 3k/f is at least 'checkpointForecastSlots', above 'checkpointValiditySlots', at the slot length the booking width assumes. A
chain with the stock genesis (3k/f = 30) stops here, before anything is built, instead of failing evaluation on a bound the node cannot convert.
-}
assertGenesisAdmitsValidityWindow :: String -> IO ()
assertGenesisAdmitsValidityWindow variable = do
    directory <- lookupEnv variable >>= maybe (fail (variable <> " not set")) pure
    genesis <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
    let stated key = case genesis of
            Object o | Just (Number n) <- KeyMap.lookup key o -> pure (toRational n)
            _ -> fail ("the genesis states no " <> show key)
    k <- stated "securityParam"
    f <- stated "activeSlotsCoeff"
    slotLength <- stated "slotLength"
    let forecast = ceiling (3 * k / f) :: Integer
    unless (slotLength * 10 == 1) $
        fail ("the checkpoint journeys assume slots of 0.1 s (the booking width is the window in milliseconds); the genesis states " <> show (fromRational slotLength :: Double))
    unless (forecast >= checkpointForecastSlots && checkpointForecastSlots > checkpointValiditySlots) $
        fail
            ( "the node of this genesis forecasts "
                <> show forecast
                <> " slots past its tip, fewer than the "
                <> show checkpointForecastSlots
                <> " the validity window of "
                <> show checkpointValiditySlots
                <> " slots is placed under"
            )

setupCheckpointEnv ::
    RegistryTerms -> FilePath -> LSQChannel -> LTxSChannel -> (CheckpointEnv -> IO a) -> IO a
setupCheckpointEnv terms blueprintPath lsq ltxs action = do
    let provider = mkN2CProvider lsq
    assertPV11Enacted provider
    assertLivePv11Boundary provider
    prepareWallet provider (mkN2CSubmitter ltxs) genesisAddr
    seedUtxos <-
        withinSecs 30 "query the registry seed" $
            queryUTxOs provider (seedAddress genesisAddr)
    seed <- requireJust "the registry seed output is absent" (listToMaybe seedUtxos)
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR"
    attested <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (fst seed)
    let env = attested{envWideValiditySlots = checkpointValiditySlots}
    verifyRegisterScriptSizes env
    _ <- registerLifecycleStakeCredential env
    -- the attested generation moves a key state through the fact policy and the change policy, published here; the
    -- advance and freeze observer of the earlier design is above the reference script budget and is not published (#601)
    factRef <-
        deployReferenceScript
            env
            "fact policy reference deployment"
            (mkCageScript (artifactProgram (attestationFact (envPolicies env))))
    changeRef <-
        deployReferenceScript
            env
            "change policy reference deployment"
            (mkCageScript (artifactProgram (attestationChange (envPolicies env))))
    enforcementRef <-
        deployReferenceScript
            env
            "observer_enforcement reference deployment"
            (envEnforcementScript env)
    _ <- registerEnforcementStakeCredential env enforcementRef
    entitlementRef <-
        deployReferenceScript
            env
            "observer_entitlement reference deployment"
            (envEntitlementScript env)
    _ <- registerEntitlementStakeCredential env entitlementRef
    -- #280: the commitment program is a spend-and-mint validator, so it needs a
    -- published reference script but no stake credential of its own.
    commitmentRef <-
        deployReferenceScript
            env
            "bounty_commitment reference deployment"
            (envCommitmentScript env)
    genesisRegistry
        env
            { envFactReference = Just factRef
            , envChangeReference = Just changeRef
            , envEnforcementReference = Just enforcementRef
            , envEntitlementReference = Just entitlementRef
            , envCommitmentReference = Just commitmentRef
            }
        >>= action

-- | The environment of a registry of the attested generation: the scripts its derivation gives, the checkpoint among them.
mkCheckpointEnvAttested :: RegistryTerms -> FilePath -> LSQChannel -> LTxSChannel -> TxIn -> IO CheckpointEnv
mkCheckpointEnvAttested registryTerms blueprintPath lsq ltxs seed = do
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    attested <-
        either fail pure (deriveAttestedRegistryScripts stateTemplate registryTerms (outputReferenceOf seed) blueprint)
    let registry = attestedScripts attested
        artifacts = observerArtifacts (scriptsObservers registry) <> [scriptsCheckpoint registry]
    hashProof <- requireArtifact "hash-proof" artifacts
    lifecycle <- requireArtifact "observer-lifecycle" artifacts
    advance <- requireArtifact "observer-advance" artifacts
    enforcement <- requireArtifact "observer-enforcement" artifacts
    entitlement <- requireArtifact "observer-entitlement" artifacts
    checkpoint <- requireArtifact "checkpoint-register" artifacts
    commitmentProgram <-
        requireJust
            "bounty_commitment compiled code is absent from the production blueprint"
            (extractCompiledCodeExact commitmentValidatorTitle blueprint)
    commitmentFamily <- either fail pure (deriveCommitmentFamily blueprint)
    let hashProofCode = artifactProgram hashProof
        hashProofScript = mkCageScript hashProofCode
        hashProofHash = artifactScriptHash hashProof
        hashProofPolicy = PolicyID hashProofHash
        appliedLifecycle = artifactProgram lifecycle
        lifecycleScript = mkCageScript appliedLifecycle
        lifecycleHash = artifactScriptHash lifecycle
        appliedAdvance = artifactProgram advance
        advanceScript = mkCageScript appliedAdvance
        advanceHash = artifactScriptHash advance
        appliedEnforcement = artifactProgram enforcement
        enforcementScript = mkCageScript appliedEnforcement
        enforcementHash = artifactScriptHash enforcement
        appliedEntitlement = artifactProgram entitlement
        entitlementScript = mkCageScript appliedEntitlement
        entitlementHash = artifactScriptHash entitlement
        appliedCheckpoint = artifactProgram checkpoint
        checkpointScript = mkCageScript appliedCheckpoint
        checkpointHash = artifactScriptHash checkpoint
        checkpointPolicy = PolicyID checkpointHash
        appliedCommitment =
            applyCommitmentParams v1CommitmentParameters commitmentProgram
        commitmentScript = mkCageScript appliedCommitment
        commitmentScriptHash = computeScriptHash appliedCommitment
        commitmentPolicy = PolicyID commitmentScriptHash
    -- #280 DM-280-ENV: the family the enforcement and entitlement observers
    -- were applied to must be the family of the program this environment is
    -- about to deploy, open and spend.  Re-deriving the applied program here
    -- and comparing hashes is what makes that an observation rather than an
    -- assumption; a different applied magnitude yields a different hash and
    -- stops the run before any reservation exists.
    unless (cfPolicy commitmentFamily == scriptHashBytes commitmentScriptHash) $
        fail
            ( "applied #271 commitment program is not the family pinned into\
              \ the observers: family="
                <> show (cfPolicy commitmentFamily)
                <> " applied="
                <> show (scriptHashBytes commitmentScriptHash)
            )
    dbg ("checkpoint_register script hash: " <> show checkpointHash)
    dbg ("bounty_commitment script hash: " <> show commitmentScriptHash)
    dbg ("observer_lifecycle script hash: " <> show lifecycleHash)
    dbg ("observer_advance script hash: " <> show advanceHash)
    dbg ("observer_enforcement script hash: " <> show enforcementHash)
    dbg ("observer_entitlement script hash: " <> show entitlementHash)
    dbg ("hash-proof script hash: " <> show hashProofHash)
    pure
        CheckpointEnv
            { envCheckpointScript = checkpointScript
            , envCheckpointBytes = appliedCheckpoint
            , envCheckpointHash = checkpointHash
            , envCheckpointPolicy = checkpointPolicy
            , envLifecycleScript = lifecycleScript
            , envLifecycleBytes = appliedLifecycle
            , envLifecycleHash = lifecycleHash
            , envAdvanceScript = advanceScript
            , envAdvanceBytes = appliedAdvance
            , envAdvanceHash = advanceHash
            , envPolicies = attestedPolicies attested
            , envFactReference = Nothing
            , envChangeReference = Nothing
            , envEnforcementScript = enforcementScript
            , envEnforcementBytes = appliedEnforcement
            , envEnforcementHash = enforcementHash
            , envEnforcementReference = Nothing
            , envEntitlementScript = entitlementScript
            , envEntitlementBytes = appliedEntitlement
            , envEntitlementHash = entitlementHash
            , envEntitlementReference = Nothing
            , envCommitmentFamily = commitmentFamily
            , envCommitmentScript = commitmentScript
            , envCommitmentBytes = appliedCommitment
            , envCommitmentHash = commitmentScriptHash
            , envCommitmentPolicy = commitmentPolicy
            , envCommitmentReference = Nothing
            , envHashProofScript = hashProofScript
            , envHashProofBytes = hashProofCode
            , envHashProofHash = hashProofHash
            , envHashProofPolicy = hashProofPolicy
            , envRegistry = registry
            , envTerms = registryTerms
            , envWideValiditySlots = 25
            , envApplicationScript = mkCageScript (artifactProgram (scriptsApplication registry))
            , envApplicationHash = artifactScriptHash (scriptsApplication registry)
            , envStateScript = mkCageScript (scriptsStateProgram registry)
            , envAttestationScript = mkCageScript (artifactProgram (scriptsAttestation registry))
            , envStateHash = computeScriptHash (scriptsStateProgram registry)
            , envTemplateOutput = Nothing
            , envApplicationReference = Nothing
            , envStateReference = Nothing
            , envAttestationReference = Nothing
            , envHashProofReference = Nothing
            , envConfiguration = Nothing
            , envProvider = mkN2CProvider lsq
            , envSubmitter = delayedSubmitter (mkN2CSubmitter ltxs)
            , envOwner = genesisAddr
            }

{- | Fault injection of the harness (#382): when @KERI_E2E_PRE_SUBMIT_DELAY_MS@ is set, wait that many
milliseconds before every submission, so that a validity interval computed earlier expires the way it does
on a loaded runner. Unset or zero, nothing changes.
-}
delayedSubmitter :: Submitter IO -> Submitter IO
delayedSubmitter inner =
    inner
        { submitTx = \tx -> do
            delay <- injectedSubmitDelayMs
            targets <- injectedSubmitDelayAt
            count <- atomicModifyIORef' submissionCounter (\n -> (n + 1, n + 1))
            let stalled = delay > 0 && (null targets || count `elem` targets)
                ValidityInterval lower upper = tx ^. bodyTxL . vldtTxBodyL
            when stalled $ do
                dbg ("injected pre-submit delay: " <> show delay <> " ms before submission " <> show count)
                threadDelay (delay * 1000)
            result <- submitTx inner tx
            when stalled $
                dbg
                    ( "stalled submission "
                        <> show count
                        <> ": signed validity bounds "
                        <> show (strictMaybeSlot lower)
                        <> ".."
                        <> show (strictMaybeSlot upper)
                        <> "; ledger outcome: "
                        <> case result of
                            Submitted txId -> "accepted as " <> show txId
                            Rejected reason -> oneLine (B8.unpack reason)
                    )
            pure result
        }

-- | The slot of a bound of the signed interval, for the receipt of a stalled submission.
strictMaybeSlot :: StrictMaybe SlotNo -> Maybe Integer
strictMaybeSlot = \case
    SJust (SlotNo slot) -> Just (fromIntegral slot)
    SNothing -> Nothing

-- | The submissions made so far, for the injection that stalls chosen ones.
{-# NOINLINE submissionCounter #-}
submissionCounter :: IORef Int
submissionCounter = unsafePerformIO (newIORef 0)

{- | @KERI_E2E_PRE_SUBMIT_DELAY_AT@: the numbers of the submissions to stall, as a comma-separated list (empty or
unset, every submission). The schedule is fixed by the list alone, so that the same schedule runs on the
unrepaired and the repaired harness, whatever the ledger answers.
-}
injectedSubmitDelayAt :: IO [Int]
injectedSubmitDelayAt = maybe [] (mapMaybe readMaybe . splitOnComma) <$> lookupEnv "KERI_E2E_PRE_SUBMIT_DELAY_AT"
  where
    splitOnComma text = case break (== ',') text of
        (chunk, ',' : rest) -> chunk : splitOnComma rest
        (chunk, _) -> [chunk | not (null chunk)]

injectedSubmitDelayMs :: IO Int
injectedSubmitDelayMs = maybe 0 (fromMaybe 0 . readMaybe) <$> lookupEnv "KERI_E2E_PRE_SUBMIT_DELAY_MS"

{- | Run a step that plans its validity interval, builds, submits and settles. When it throws the sole
expiry of its interval (or, for a negative control, an expiry beside other failures), run the whole step
again: it plans a fresh interval from the node's current tip and rebuilds from fresh state. Any other failure
passes through at once, and the third expiry of one step fails: that is no longer jitter.
-}
retryExpired :: String -> IO a -> IO a
retryExpired = retryExpiredWith dbg expiryAttempts

-- | The attempts of a step whose interval expires: the first and two more, each with a fresh interval.
expiryAttempts :: Int
expiryAttempts = 3

requireArtifact :: Text -> [ScriptArtifact] -> IO ScriptArtifact
requireArtifact name artifacts =
    case filter ((== name) . artifactName) artifacts of
        [artifact] -> pure artifact
        _ -> fail ("V1 artifact not found uniquely: " <> Text.unpack name)

{- | Prove the Register programs and the Advance observer fit both the applied
program budget and signed reference-script creation transactions.
-}
verifyRegisterScriptSizes :: CheckpointEnv -> IO ()
verifyRegisterScriptSizes env = do
    params <-
        withinSecs 30 "query Register script-size parameters" $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 "query Register script-size wallet" $
            queryUTxOs (envProvider env) (envOwner env)
    seed <- requireJust "Register script-size check: no wallet UTxO" (largestFirst wallet)
    let measure label script programBytes = do
            unless (programBytes <= productionMaxReferenceProgramBytes) $
                fail
                    ( label
                        <> " program exceeds applied 16,133-byte budget: "
                        <> show programBytes
                    )
            let output =
                    mkBasicTxOut (envOwner env) (inject (Coin 100_000_000))
                        & referenceScriptTxOutL .~ SJust script
                skeleton =
                    mkBasicTx
                        (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton output)
            balanced <-
                either
                    (fail . ((label <> ": balance failed: ") <>) . show)
                    (pure . balancedTx)
                    (balanceTx params [seed] [] (envOwner env) skeleton)
            let signed = addKeyWitness genesisSignKey balanced
                txBytes =
                    fromIntegral
                        (BSL.length (serialize (eraProtVerLow @ConwayEra) signed))
            dbg (label <> " program=" <> show programBytes <> " signed-tx=" <> show txBytes)
            unless (txBytes <= productionMaxTxBytes) $
                fail (label <> " exceeds stock maxTxSize: " <> show txBytes)
    measure "checkpoint_register reference script" (envCheckpointScript env) (SBS.length (envCheckpointBytes env))
    measure "observer_lifecycle reference script" (envLifecycleScript env) (SBS.length (envLifecycleBytes env))
    measure "observer_enforcement reference script" (envEnforcementScript env) (SBS.length (envEnforcementBytes env))
    measure "observer_entitlement reference script" (envEntitlementScript env) (SBS.length (envEntitlementBytes env))
    measure "hash_proof reference script" (envHashProofScript env) (SBS.length (envHashProofBytes env))
    measure "bounty_commitment reference script" (envCommitmentScript env) (SBS.length (envCommitmentBytes env))
    -- the advance and freeze observer of the earlier design is above the budget and is not published (#601): the attested
    -- generation moves a key state through the fact and change policies. When it fits the budget it is measured like every other program.
    let advanceBytes = SBS.length (envAdvanceBytes env)
    when (advanceBytes <= productionMaxReferenceProgramBytes) $
        measure "observer_advance reference script" (envAdvanceScript env) advanceBytes

-- | The published references of the fact policy and the change policy, which every key-state move reads.
data MoveReferences = MoveReferences
    { mrFact :: !(TxIn, TxOut ConwayEra)
    , mrChange :: !(TxIn, TxOut ConwayEra)
    }

requireMoveReferences :: CheckpointEnv -> IO MoveReferences
requireMoveReferences env =
    case (envFactReference env, envChangeReference env) of
        (Just fact, Just change) -> pure (MoveReferences fact change)
        _ -> fail "the fact and change policy references were not deployed during setup"

productionMaxReferenceProgramBytes :: Int
productionMaxReferenceProgramBytes = 16_133

productionMaxTxBytes :: Int
productionMaxTxBytes = 16_384

productionPv11MaxTxExUnits :: ExUnits
productionPv11MaxTxExUnits = ExUnits 16_500_000 10_000_000_000

assertLivePv11Boundary :: Provider IO -> IO ()
assertLivePv11Boundary provider = do
    params <- withinSecs 30 "query live PV11 parameters" (queryProtocolParams provider)
    let observedExUnits = params ^. ppMaxTxExUnitsL
        observedMaxTxSize = fromIntegral (params ^. ppMaxTxSizeL)
        v3Entries =
            maybe 0 (length . getCostModelParams) $
                Map.lookup PlutusV3 (costModelsValid (params ^. ppCostModelsL))
    unless (observedExUnits == productionPv11MaxTxExUnits) $
        fail ("live PV11 maxTxExUnits mismatch: " <> show observedExUnits)
    unless (observedMaxTxSize == productionMaxTxBytes) $
        fail ("live PV11 maxTxSize mismatch: " <> show observedMaxTxSize)
    unless (v3Entries == 350) $
        fail ("live PV11 PlutusV3 cost model has " <> show v3Entries <> " entries")

{- | Load the committed nodeclients PV11 pparams fixture before booting. Only
the three fields the fixture actually carries are claimed here.
-}
assertPinnedPv11Fixture :: IO ()
assertPinnedPv11Fixture = do
    fixtureGenesisDir <-
        lookupEnv "E2E_GENESIS_DIR"
            >>= maybe (fail "E2E_GENESIS_DIR not set") pure
    let path =
            takeDirectory fixtureGenesisDir
                </> "fixtures"
                </> "pparams-pv11-mainnet.json"
    value <- eitherDecodeFileStrict path >>= either fail pure
    protocol <- either fail pure (atKey "protocolVersion" value)
    execution <- either fail pure (atKey "maxTxExecutionUnits" value)
    models <- either fail pure (atKey "costModels" value)
    major <- either fail pure (integerAt "major" protocol)
    memory <- either fail pure (integerAt "memory" execution)
    steps <- either fail pure (integerAt "steps" execution)
    v3 <- either fail pure (atKey "PlutusV3" models)
    entries <- either fail (pure . length) (arrayValues v3)
    unless
        ( major == 11
            && memory == 16_500_000
            && steps == 10_000_000_000
            && entries == 350
        )
        (fail ("PV11 pparams fixture mismatch: " <> show (major, memory, steps, entries)))
    dbg ("loaded PV11 pparams fixture: " <> path)

policyBytes :: PolicyID -> ByteString
policyBytes (PolicyID (ScriptHash hash)) = hashToBytes hash

registerLifecycleStakeCredential :: CheckpointEnv -> IO TxId
registerLifecycleStakeCredential env =
    registerObserverStakeCredential
        env
        (envLifecycleHash env)
        (envLifecycleScript env)
        Nothing
        "observer_lifecycle"

registerEnforcementStakeCredential ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    IO TxId
registerEnforcementStakeCredential env enforcementRef =
    registerObserverStakeCredential
        env
        (envEnforcementHash env)
        (envEnforcementScript env)
        (Just enforcementRef)
        "observer_enforcement"

registerEntitlementStakeCredential ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    IO TxId
registerEntitlementStakeCredential env entitlementRef =
    registerObserverStakeCredential
        env
        (envEntitlementHash env)
        (envEntitlementScript env)
        (Just entitlementRef)
        "observer_entitlement"

registerObserverStakeCredential ::
    CheckpointEnv ->
    ScriptHash ->
    Script ConwayEra ->
    Maybe (TxIn, TxOut ConwayEra) ->
    String ->
    IO TxId
registerObserverStakeCredential env observerHash observerScript reference label = do
    params <-
        withinSecs 30 ("query " <> label <> " registration parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 ("query " <> label <> " registration wallet") $
            queryUTxOs (envProvider env) (envOwner env)
    let referenceUtxos = maybe [] pure reference
    (seed, collateral) <- pickDisjoint wallet (map fst referenceUtxos)
    let keyDeposit = params ^. ppKeyDepositL
        certificate =
            ConwayTxCertDeleg
                (ConwayRegCert (ScriptHashObj observerHash) (SJust keyDeposit))
        redeemers =
            Redeemers $
                Map.singleton
                    (ConwayCertifying (AsIx 0))
                    (ledgerData (I 0), scriptExUnits)
        body =
            mkBasicTxBody
                & certsTxBodyL .~ StrictSeq.singleton certificate
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL
                    .~ Set.fromList (map fst referenceUtxos)
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
        skeleton =
            mkBasicTx body
                & witsTxL . scriptTxWitsL
                    .~ maybe
                        (Map.singleton observerHash observerScript)
                        (const Map.empty)
                        reference
                & witsTxL . rdmrsTxWitsL .~ redeemers
    balanced <-
        either
            (fail . ((label <> " registration balance failed: ") <>) . show)
            (pure . balancedTx)
            ( balanceTxWith
                params
                [seed]
                (CollateralUtxos [collateral])
                referenceUtxos
                (envOwner env)
                Nothing
                skeleton
            )
    txId <- submitSettling env (label <> " registration") balanced
    _ <-
        pollOutput
            (envProvider env)
            txId
            [0, 1]
            (const True)
            >>= requireJust (label <> " registration did not settle")
    pure txId

roleAddress :: CheckpointEnv -> Role -> Addr
roleAddress env Active =
    Addr Testnet (ScriptHashObj (envCheckpointHash env)) StakeRefNull

deployReferenceScript ::
    CheckpointEnv ->
    String ->
    Script ConwayEra ->
    IO (TxIn, TxOut ConwayEra)
deployReferenceScript env label script = do
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (ownerParty env)
    tx <- unwrapBuild (Tx.publishReferenceScript Nothing params payer (Coin 100_000_000) script)
    txId <- submitSettling env label tx
    pollOutput
        (envProvider env)
        txId
        [0]
        ((== SJust script) . (^. referenceScriptTxOutL))
        >>= requireJust (label <> ": reference script did not settle")

productionRegisterScenario :: CheckpointEnv -> IO CheckpointInput
productionRegisterScenario env = do
    (fixture, _) <- loadLifecycleFixture
    productionRegisterScenarioWith env fixture

productionRegisterScenarioWith :: CheckpointEnv -> InceptionExport -> IO CheckpointInput
productionRegisterScenarioWith env fixture =
    fst <$> productionRegisterScenarioWithReference env fixture

productionRegisterScenarioWithReference ::
    CheckpointEnv ->
    InceptionExport ->
    IO (CheckpointInput, (TxIn, TxOut ConwayEra))
productionRegisterScenarioWithReference env fixture = do
    referenceUtxos <- deployRegisterReferences env
    productionRegisterScenarioUsingReferences env referenceUtxos fixture

deployRegisterReferences ::
    CheckpointEnv ->
    IO [(TxIn, TxOut ConwayEra)]
deployRegisterReferences env = do
    checkpointRef <-
        deployReferenceScript
            env
            "checkpoint_register reference deployment"
            (envCheckpointScript env)
    lifecycleRef <-
        deployReferenceScript
            env
            "observer_lifecycle reference deployment"
            (envLifecycleScript env)
    hashProofRef <-
        deployReferenceScript
            env
            "hash_proof reference deployment"
            (envHashProofScript env)
    pure [checkpointRef, lifecycleRef, hashProofRef]

productionRegisterAdvanceScenario :: CheckpointEnv -> IO ()
productionRegisterAdvanceScenario env = do
    fixture <- loadRotateStoryFixture
    (registered, checkpointRef) <-
        productionRegisterScenarioWithReference env (rsRegistration fixture)
    advanceRef <- requireMoveReferences env
    let honest =
            signedRotateEvidence
                env
                registered
                fixture
                (rsRotationSigners fixture)
                (aeWitReceipts (rsUnsignedEvidence fixture))
        stolen =
            signedRotateEvidence
                env
                registered
                fixture
                (rsCurrentSigners fixture)
                (aeWitReceipts (rsUnsignedEvidence fixture))
        belowThreshold = honest{aeCtrlSigs = take 1 (aeCtrlSigs honest)}
        underWitnessed =
            honest{aeWitReceipts = take 1 (aeWitReceipts honest)}
        spent = rotateSpentCheckpoint env registered
        created = rsCreated fixture
    case advancePredicate spent created (spellingOfView created) honest of
        Left predicateError ->
            fail
                ( "checkpoint Advance: signed evidence failed the pure predicate: "
                    <> show predicateError
                )
        Right () -> pure ()
    sequence_
        [ rejectRotateEvidence
            env
            checkpointRef
            advanceRef
            registered
            created
            "Advance stolen-current"
            stolen
        , rejectRotateEvidence
            env
            checkpointRef
            advanceRef
            registered
            created
            "Advance below-successor-threshold"
            belowThreshold
        , rejectRotateEvidence
            env
            checkpointRef
            advanceRef
            registered
            created
            "Advance under-witnessed"
            underWitnessed
        ]
    advanceTxId <-
        submitTwoPassAdvance
            env
            "checkpoint Advance"
            checkpointRef
            advanceRef
            registered
            created
            honest
    successor <-
        pollOutput
            (envProvider env)
            advanceTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Advance successor did not settle"
    unless
        (snd successor ^. addrTxOutL == roleAddress env Active)
        (fail "Advance successor is not at the ACTIVE address")
    _ <- settledAdvance env "Advance" registered created advanceTxId successor
    remaining <-
        withinSecs 30 "query advanced checkpoint input" $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo registered)))
    unless (Map.null remaining) $
        fail "Advance left the registered checkpoint input unspent"
    dbg
        ( "Advance settled; tx id="
            <> show advanceTxId
            <> "; successor="
            <> show (fst successor)
        )

{- | A freeze, end to end: register with a pool that covers the premium, advance
once (the premium leaves the pool, which drops below it), then present the
controller's own next witnessed rotation as a freeze. The refusals are the
freeze's evidence premises, each judged by the production script; the accepted
freeze settles a frozen datum on the old keys and pays the bond.
-}
productionRegisterFreezeScenario :: CheckpointEnv -> IO ()
productionRegisterFreezeScenario env = do
    fixture <- loadConvictStoryFixture
    let laterRotation = fsResponseRotation fixture
    (checkpointRef, advanceRef, advanced) <-
        advanceOnceForRotationStory env fixture
    let created = rsCreated laterRotation
        honest =
            signedRotateEvidence
                env
                advanced
                laterRotation
                (rsRotationSigners laterRotation)
                (aeWitReceipts (rsUnsignedEvidence laterRotation))
        stolen =
            signedRotateEvidence
                env
                advanced
                laterRotation
                (rsCurrentSigners laterRotation)
                (aeWitReceipts (rsUnsignedEvidence laterRotation))
        belowThreshold = honest{aeCtrlSigs = take 1 (aeCtrlSigs honest)}
        underWitnessed = honest{aeWitReceipts = take 1 (aeWitReceipts honest)}
        rejected label evidence =
            rejectRotation
                (freezeOp created evidence)
                env
                checkpointRef
                advanceRef
                advanced
                created
                label
    case advancePredicate (rotateSpentCheckpoint env advanced) created (spellingOfView created) honest of
        Left predicateError ->
            fail
                ( "checkpoint Freeze: signed evidence failed the pure predicate: "
                    <> show predicateError
                )
        Right () -> pure ()
    sequence_
        [ rejected "Freeze stolen-current" stolen
        , rejected "Freeze below-successor-threshold" belowThreshold
        , rejected "Freeze under-witnessed" underWitnessed
        ]
    freezeTxId <-
        submitTwoPassRotation
            (freezeOp created honest)
            env
            "checkpoint Freeze"
            checkpointRef
            advanceRef
            advanced
            created
    frozenUtxo <-
        pollOutput
            (envProvider env)
            freezeTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Freeze successor did not settle"
    settledFreeze env "Freeze" advanced freezeTxId frozenUtxo
    remaining <-
        withinSecs 30 "query frozen checkpoint input" $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo advanced)))
    unless (Map.null remaining) $
        fail "Freeze left the advanced checkpoint input unspent"
    dbg ("Freeze settled; tx id=" <> show freezeTxId)

{- | Register the story's identity and land its first rotation with the keep
option: the shared start of the freeze and the deposit journeys, which leaves
the pool below the premium. Returns the checkpoint and observer references and
the settled advanced checkpoint.
-}
advanceOnceForRotationStory ::
    CheckpointEnv ->
    ConvictStoryFixture ->
    IO ((TxIn, TxOut ConwayEra), MoveReferences, CheckpointInput)
advanceOnceForRotationStory env fixture = do
    let firstRotation = fsFirstRotation fixture
    (registered, checkpointRef) <-
        productionRegisterScenarioWithReference env (rsRegistration firstRotation)
    advanceRef <- requireMoveReferences env
    let firstEvidence =
            signedRotateEvidence
                env
                registered
                firstRotation
                (rsRotationSigners firstRotation)
                (aeWitReceipts (rsUnsignedEvidence firstRotation))
    firstAdvanceTxId <-
        submitTwoPassAdvance
            env
            "Freeze setup Advance"
            checkpointRef
            advanceRef
            registered
            (rsCreated firstRotation)
            firstEvidence
    firstAdvancedUtxo <-
        pollOutput
            (envProvider env)
            firstAdvanceTxId
            [0, 1]
            (holdsCheckpointToken env (rsCreated firstRotation))
            >>= requireJust "Freeze setup Advance did not settle"
    advanced <-
        settledAdvance
            env
            "Freeze setup Advance"
            registered
            (rsCreated firstRotation)
            firstAdvanceTxId
            firstAdvancedUtxo
    pure (checkpointRef, advanceRef, advanced)

{- | What a settled freeze left: the successor at the ACTIVE address carrying
the exact frozen datum on the old keys and the minimum ADA, the deposit and the
pool, and the hunter output carrying the freeze bond.
-}
settledFreeze ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    TxId ->
    (TxIn, TxOut ConwayEra) ->
    IO ()
settledFreeze env row before freezeTxId utxo = do
    settlement <-
        requireJust
            (row <> ": the frozen checkpoint was not freezable")
            ( freezeSettlement
                freezeParams
                (checkpointFacts before)
                (unCoin (snd (checkpointUtxo before) ^. coinTxOutL))
            )
    expected <-
        requireJust
            (row <> ": the frozen checkpoint was not live")
            (frozenLive (checkpointFacts before))
    unless
        (snd utxo ^. addrTxOutL == roleAddress env Active)
        (fail (row <> ": successor is not at the ACTIVE address"))
    case extractDatum (snd utxo) of
        Just (V2 facts)
            | facts == expected -> pure ()
        _ -> fail (row <> ": successor does not carry the exact frozen version 2 datum")
    unless
        (unCoin (snd utxo ^. coinTxOutL) == fsSuccessorLovelace settlement)
        (fail (row <> ": successor lovelace is not the minimum ADA, the deposit and the pool"))
    let hunterRef = TxIn freezeTxId (TxIx (fromIntegral premiumOutputIndex))
    hunter <-
        withinSecs 30 (row <> ": query hunter output") $
            queryUTxOByTxIn (envProvider env) (Set.singleton hunterRef)
    case Map.lookup hunterRef hunter of
        Just out
            | unCoin (out ^. coinTxOutL) >= fsHunterPaid settlement -> pure ()
        _ -> fail (row <> ": the hunter output is missing or short of the bond")

productionRegisterConvictScenario :: CheckpointEnv -> IO ()
productionRegisterConvictScenario env = do
    fixture <- loadConvictStoryFixture
    references <- deployRegisterReferences env
    checkpointRef <-
        requireJust "Convict checkpoint reference is absent" (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <-
        requireJust
            "observer_enforcement reference was not deployed during setup"
            (envEnforcementReference env)
    let convictor = beneficiaryPkh storyConvictor
        conflict = fsConflictEvidence fixture
        unwitnessed = conflict{eneWitSigs = take 1 (eneWitSigs conflict)}
        recorded = fsRecordedEvidence fixture
    -- #280: a conviction settles only against the convictor's own matured
    -- reservation, opened over the exact evidence it reveals.
    active <-
        prepareConvictActive
            env
            references
            checkpointRef
            advanceRef
            "ACTIVE"
            fixture
    mapM_
        ( \(row, payload, nonceLabel) -> do
            plan <-
                prepareLiveEntitlement
                    env
                    active
                    payload
                    convictor
                    (commitmentNonce nonceLabel)
            rejectConvictEvidence
                env
                checkpointRef
                enforcementRef
                active
                convictor
                row
                plan
        )
        [ ("Convict unwitnessed conflict", unwitnessed, "151-unwitnessed")
        ,
            ( "Convict generated recorded no-conflict event"
            , recorded
            , "151-recorded-no-conflict"
            )
        ]
    activePlan <-
        prepareLiveEntitlement
            env
            active
            conflict
            convictor
            (commitmentNonce "151-active-conflict")
    activeTxId <-
        submitTwoPassConvict
            env
            "checkpoint Convict ACTIVE"
            checkpointRef
            enforcementRef
            active
            convictor
            activePlan
    assertConvictSettlement
        env
        "ACTIVE"
        active
        convictor
        activeTxId

prepareConvictActive ::
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    String ->
    ConvictStoryFixture ->
    IO CheckpointInput
prepareConvictActive env references checkpointRef advanceRef row fixture = do
    let firstRotation = fsFirstRotation fixture
        recordedRotation = fsResponseRotation fixture
    (registered, _) <-
        productionRegisterScenarioUsingReferences
            env
            references
            (rsRegistration firstRotation)
    let firstEvidence =
            signedRotateEvidence
                env
                registered
                firstRotation
                (rsRotationSigners firstRotation)
                (aeWitReceipts (rsUnsignedEvidence firstRotation))
    case advancePredicate
        (rotateSpentCheckpoint env registered)
        (rsCreated firstRotation)
        (spellingOfView (rsCreated firstRotation))
        firstEvidence of
        Left predicateError ->
            fail
                ( "Convict "
                    <> row
                    <> " setup first Advance failed the pure predicate: "
                    <> show predicateError
                )
        Right () -> pure ()
    firstAdvanceTxId <-
        submitTwoPassAdvance
            env
            ("Convict " <> row <> " setup first Advance")
            checkpointRef
            advanceRef
            registered
            (rsCreated firstRotation)
            firstEvidence
    firstAdvancedUtxo <-
        pollOutput
            (envProvider env)
            firstAdvanceTxId
            [0, 1]
            (holdsCheckpointToken env (rsCreated firstRotation))
            >>= requireJust ("Convict " <> row <> " first Advance did not settle")
    firstAdvanced <-
        settledAdvance
            env
            ("Convict " <> row <> " setup first Advance")
            registered
            (rsCreated firstRotation)
            firstAdvanceTxId
            firstAdvancedUtxo
    let recordedEvidence =
            signedRotateEvidence
                env
                firstAdvanced
                recordedRotation
                (rsRotationSigners recordedRotation)
                (aeWitReceipts (rsUnsignedEvidence recordedRotation))
    case advancePredicate
        (rotateSpentCheckpoint env firstAdvanced)
        (rsCreated recordedRotation)
        (spellingOfView (rsCreated recordedRotation))
        recordedEvidence of
        Left predicateError ->
            fail
                ( "Convict "
                    <> row
                    <> " setup recorded Advance failed the pure predicate: "
                    <> show predicateError
                )
        Right () -> pure ()
    recordedAdvanceTxId <-
        submitTwoPassAdvance
            env
            ("Convict " <> row <> " setup recorded Advance")
            checkpointRef
            advanceRef
            firstAdvanced
            (rsCreated recordedRotation)
            recordedEvidence
    advancedUtxo <-
        pollOutput
            (envProvider env)
            recordedAdvanceTxId
            [0, 1]
            (holdsCheckpointToken env (rsCreated recordedRotation))
            >>= requireJust ("Convict " <> row <> " ACTIVE source did not settle")
    settledAdvance
        env
        ("Convict " <> row <> " ACTIVE source")
        firstAdvanced
        (rsCreated recordedRotation)
        recordedAdvanceTxId
        advancedUtxo

advanceRejection :: CheckpointEnv -> IO RejectionEvidence
advanceRejection env = do
    prepareWallet (envProvider env) (envSubmitter env) (envOwner env)
    (fixture, _) <- loadLifecycleFixture
    staged <- stageCheckpointInput env (inceptionDatum fixture)
    validity <- tipValidity env "advance negative control"
    tx <-
        buildAdvanceTx
            env
            staged
            (checkpointDatum staged)
            validity
    expectProductionScriptRejection env "Advance" tx

hashProofMintOldCostRejection :: CheckpointEnv -> IO RejectionEvidence
hashProofMintOldCostRejection env = do
    prepareWallet (envProvider env) (envSubmitter env) (envOwner env)
    (fixture, _) <- loadLifecycleFixture
    costModelEntries <- pinnedPlutusV3CostModelEntries env
    unless
        (costModelEntries == oldCostModelEntries)
        ( fail
            ( "hash-proof old-cost boundary requires the pinned "
                <> show oldCostModelEntries
                <> "-entry Plutus V3 model, observed "
                <> show costModelEntries
            )
        )
    tx <- withinSecs 90 "build old-cost hash-proof mint" (buildHashProofMintTx env (ownerParty env) fixture)
    expectOldCostHashProofRejection env costModelEntries tx

rejectionIsOldCostPlominBoundary :: RejectionEvidence -> Bool
rejectionIsOldCostPlominBoundary RejectionEvidence{rejectionDiagnostic, rejectionCostModelEntries} =
    rejectionCostModelEntries == oldCostModelEntries
        && all (`isInfixOf` rejectionDiagnostic) oldCostFailureMarkers

oldCostModelEntries :: Int
oldCostModelEntries = 251

{- | Plomin extends the V3 cost model beyond the 251 entries baked into the
old devnet genesis.  The exact CEK overspend below is the node-visible failure
of trying to evaluate the BLAKE3 policy against that incomplete model.
-}
oldCostFailureMarkers :: [String]
oldCostFailureMarkers =
    [ "CekError"
    , "overspending the budget"
    , "protocol version is: Version 10"
    , "MintingScript"
    ]

pinnedPlutusV3CostModelEntries :: CheckpointEnv -> IO Int
pinnedPlutusV3CostModelEntries env = do
    params <- withinSecs 30 "query pinned Plutus V3 cost model" (queryProtocolParams (envProvider env))
    pure $
        maybe 0 (length . getCostModelParams) $
            Map.lookup PlutusV3 (costModelsValid (params ^. ppCostModelsL))

rejectionReachedProductionScript :: RejectionEvidence -> Bool
rejectionReachedProductionScript = rejectionIsPhase2

expectProductionScriptRejection ::
    CheckpointEnv -> String -> ConwayTx -> IO RejectionEvidence
expectProductionScriptRejection env label tx = do
    let txId = txIdTx tx
    result <-
        withinSecs 60 ("submit " <> label) $
            submitTx (envSubmitter env) (addKeyWitness genesisSignKey tx)
    case result of
        Submitted submitted ->
            fail $
                label
                    <> " staging transaction unexpectedly submitted as "
                    <> show submitted
        Rejected raw -> do
            let diagnostic = B8.unpack raw
                phase1 = any (`isInfixOf` diagnostic) phase1Markers
                phase2 = any (`isInfixOf` diagnostic) phase2Markers
            dbg
                ( label
                    <> " rejected; tx id="
                    <> show txId
                    <> "; diagnostic="
                    <> oneLine diagnostic
                )
            if phase1
                then fail (label <> " failed at Phase-1: " <> diagnostic)
                else
                    if not phase2
                        then fail (label <> " rejection was not recognisably Phase-2: " <> diagnostic)
                        else
                            pure
                                RejectionEvidence
                                    { rejectionLabel = label
                                    , rejectionTxId = txId
                                    , rejectionDiagnostic = diagnostic
                                    , rejectionIsPhase2 = True
                                    , rejectionCostModelEntries = 0
                                    }

expectOldCostHashProofRejection ::
    CheckpointEnv -> Int -> ConwayTx -> IO RejectionEvidence
expectOldCostHashProofRejection env costModelEntries tx = do
    let txId = txIdTx tx
    result <-
        withinSecs 60 "submit old-cost hash-proof mint" $
            submitTx (envSubmitter env) (addKeyWitness genesisSignKey tx)
    case result of
        Submitted submitted ->
            fail $
                "old-cost hash-proof mint unexpectedly submitted as "
                    <> show submitted
        Rejected raw -> do
            let diagnostic = B8.unpack raw
                evidence =
                    RejectionEvidence
                        { rejectionLabel = "hash-proof mint"
                        , rejectionTxId = txId
                        , rejectionDiagnostic = diagnostic
                        , rejectionIsPhase2 = False
                        , rejectionCostModelEntries = costModelEntries
                        }
            dbg $
                "hash-proof mint rejected at old-cost boundary; tx id="
                    <> show txId
                    <> "; model entries="
                    <> show costModelEntries
                    <> "; diagnostic="
                    <> oneLine diagnostic
            unless
                (rejectionIsOldCostPlominBoundary evidence)
                (fail ("hash-proof mint was not the exact old-cost Plomin boundary: " <> diagnostic))
            pure evidence

phase1Markers :: [String]
phase1Markers =
    [ "BadInputsUTxO"
    , "FeeTooSmallUTxO"
    , "InsufficientCollateral"
    , "OutsideValidityIntervalUTxO"
    , "PPViewHashesDontMatch"
    , "MissingRedeemers"
    , "ValueNotConservedUTxO"
    , "OutputTooSmallUTxO"
    , "ExUnitsTooBigUTxO"
    , "MaxTxSizeUTxO"
    ]

phase2Markers :: [String]
phase2Markers =
    [ "FailedUnexpectedly"
    , "PlutusFailure"
    , "ValidationTagMismatch"
    , "ScriptWitnessNotValidatingUTXOW"
    ]

{- | Split the genesis wallet into the small outputs the transactions pick from,
the registry's seed output, and the funds of the party that folds.
-}
prepareWallet :: Provider IO -> Submitter IO -> Addr -> IO ()
prepareWallet provider submitter owner = do
    _ <- awaitWalletCount provider owner 1
    splitTx <- withinSecs 60 "build checkpoint wallet split" (buildSplitTx provider owner)
    _ <- submitWith submitter genesisSignKey "checkpoint wallet split" splitTx
    _ <- awaitWalletCount provider owner 5
    pure ()

buildSplitTx :: Provider IO -> Addr -> IO ConwayTx
buildSplitTx provider owner = do
    params <- withinSecs 30 "query protocol parameters" (queryProtocolParams provider)
    wallet <- withinSecs 30 "query wallet for split" (queryUTxOs provider owner)
    input <- requireJust "buildSplitTx: no wallet UTxO" (listToMaybe wallet)
    let small = mkBasicTxOut owner (inject (Coin 20_000_000))
        seedOut = mkBasicTxOut (seedAddress owner) (inject (Coin 20_000_000))
        folderOut = mkBasicTxOut folderAddress (inject (Coin 100_000_000))
        terminationFolderOut = mkBasicTxOut terminationFolderAddress (inject (Coin 100_000_000))
        consumerOut = mkBasicTxOut consumerAddress (inject (Coin 300_000_000))
        body =
            mkBasicTxBody
                & outputsTxBodyL
                    .~ StrictSeq.fromList
                        [ small
                        , small
                        , small
                        , small
                        , seedOut
                        , folderOut
                        , folderOut
                        , folderOut
                        , folderOut
                        , terminationFolderOut
                        , terminationFolderOut
                        , consumerOut
                        ]
    either
        (fail . ("buildSplitTx: balance failed: " <>) . show)
        (pure . balancedTx)
        (balanceTx params [input] [] owner (mkBasicTx body))

data RotateStoryFixture = RotateStoryFixture
    { rsRegistration :: !InceptionExport
    , rsCreated :: !KeyStateView
    , rsUnsignedEvidence :: !AdvanceEvidence
    , rsRotationSigners :: ![SignKeyDSIGN Ed25519DSIGN]
    , rsCurrentSigners :: ![SignKeyDSIGN Ed25519DSIGN]
    }

data ConvictStoryFixture = ConvictStoryFixture
    { fsFirstRotation :: !RotateStoryFixture
    , fsConflictEvidence :: !EnforcementEvidence
    , fsRecordedEvidence :: !EnforcementEvidence
    , fsResponseRotation :: !RotateStoryFixture
    }

{- | Use one committed KEL lineage for both the permissionless inception and
the later signed rotation that Arms it.  That keeps the live test on the real
Register output instead of manufacturing a checkpoint-shaped input.
-}
loadLifecycleFixture :: IO (InceptionExport, EnforcementEvidence)
loadLifecycleFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/honest_2key.json"
    value <- eitherDecodeFileStrict path >>= either fail pure
    inception <- either fail pure (atKey "icp" value)
    inceptionSignatures <- either fail pure (indexedSignaturesAt "icp_sigs" value)
    rotation <- either fail pure (atKey "rot" value)
    rotationSignatures <- either fail pure (indexedSignaturesAt "rot_sigs" value)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    rotationWithOffsets <- either fail pure (withDerivedOffsets rotation)
    registration <- either fail pure (registrationFixtureFrom inceptionWithOffsets inceptionSignatures [])
    armEvidence <- either fail pure (enforcementEvidenceFrom rotationWithOffsets rotationSignatures)
    pure (registration, armEvidence)

loadRotateStoryFixture :: IO RotateStoryFixture
loadRotateStoryFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/advance.json"
    root <- eitherDecodeFileStrict path >>= either fail pure
    family <- either fail pure (atKey "adv_wit_2key" root)
    inception <- either fail pure (atKey "icp" family)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    inceptionSignatures <-
        either fail pure (indexedSignaturesAt "icp_sigs" family)
    seeds <- either fail pure (atKey "signer_seeds" family)
    outgoingWitnessSigners <-
        either fail pure (signersAt "witness_outgoing" seeds)
    inceptionRaw <-
        either fail pure (textAt "raw_hex" inception >>= decodeHex)
    let inceptionReceipts =
            indexedSignaturesOver inceptionRaw outgoingWitnessSigners
    registration <-
        either fail pure $
            registrationFixtureFrom
                inceptionWithOffsets
                inceptionSignatures
                inceptionReceipts
    rotation <- either fail pure (atKey "rot" family)
    rotationKed <- either fail pure (atKey "ked" rotation)
    raw <- either fail pure (textAt "raw_hex" rotation >>= decodeHex)
    currentKeys <-
        either fail pure $
            textArrayAt "k" rotationKed >>= traverse verkeyRaw
    nextKeys <-
        either fail pure $
            textArrayAt "n" rotationKed >>= traverse digestRaw
    oldWitnesses <-
        either fail pure $
            atKey "ked" inception
                >>= textArrayAt "b"
                >>= traverse verkeyRaw
    cuts <-
        either fail pure $
            textArrayAt "br" rotationKed >>= traverse verkeyRaw
    adds <-
        either fail pure $
            textArrayAt "ba" rotationKed >>= traverse verkeyRaw
    currentThreshold <- either fail pure (thresholdAt "kt" rotationKed)
    nextThreshold <- either fail pure (thresholdAt "nt" rotationKed)
    toad <- either fail pure (hexIntegerAt "bt" rotationKed)
    nativeSn <- either fail pure (hexIntegerAt "s" rotationKed)
    rotationSigners <-
        either fail pure (signersAt "rotation_current" seeds)
    currentSigners <-
        either fail pure (signersAt "inception_current" seeds)
    witnessReceipts <-
        either fail pure (indexedSignaturesAt "rot_witness_receipts" family)
    let created =
            KeyStateView
                { cdCesrAid = cdCesrAid (inceptionDatum registration)
                , cdCurKeys = currentKeys
                , cdCurThreshold = currentThreshold
                , cdNextKeys = nextKeys
                , cdNextThreshold = nextThreshold
                , cdWitnesses = filter (`notElem` cuts) oldWitnesses <> adds
                , cdToad = toad
                , cdSeq = cdSeq (inceptionDatum registration) + 1
                , cdNativeSn = nativeSn
                }
        unsignedEvidence =
            AdvanceEvidence
                { aeEventBytes = raw
                , aeWitCut = cuts
                , aeWitAdd = adds
                , aeCtrlSigs = []
                , aeWitReceipts = witnessReceipts
                }
    pure
        RotateStoryFixture
            { rsRegistration = registration
            , rsCreated = created
            , rsUnsignedEvidence = unsignedEvidence
            , rsRotationSigners = rotationSigners
            , rsCurrentSigners = currentSigners
            }
  where
    signersAt key value =
        atKey key value
            >>= arrayValues
            >>= traverse
                ( \entry ->
                    textAt "seed_hex" entry
                        >>= decodeHex
                        <&> genKeyDSIGN . mkSeedFromBytes
                )

loadConvictStoryFixture :: IO ConvictStoryFixture
loadConvictStoryFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/freeze_story.json"
    root <- eitherDecodeFileStrict path >>= either fail pure
    inception <- either fail pure (atKey "icp" root)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    inceptionSignatures <- either fail pure (indexedSignaturesAt "icp_sigs" root)
    inceptionReceipts <-
        either fail pure (indexedSignaturesAt "icp_witness_receipts" root)
    registration <-
        either fail pure $
            registrationFixtureFrom
                inceptionWithOffsets
                inceptionSignatures
                inceptionReceipts
    seeds <- either fail pure (atKey "signer_seeds" root)
    inceptionSigners <-
        either fail pure (seedSignersAt "inception_current" seeds)
    firstSigners <-
        either fail pure (seedSignersAt "rotation_1_current" seeds)
    responseSigners <-
        either fail pure (seedSignersAt "rotation_2_current" seeds)
    firstRecord <- either fail pure (atKey "rot_1" root)
    first <-
        either fail pure $
            rotateStoryFrom
                registration
                (inceptionDatum registration)
                firstRecord
                firstSigners
                inceptionSigners
    conflictRecord <- either fail pure (atKey "rot_2_conflict" root)
    conflictEvent <- either fail pure (atKey "event" conflictRecord)
    conflictWithOffsets <- either fail pure (withDerivedOffsets conflictEvent)
    conflictSignatures <-
        either fail pure (indexedSignaturesAt "controller_sigs" conflictRecord)
    conflictReceipts <-
        either fail pure (indexedSignaturesAt "witness_receipts" conflictRecord)
    unsignedConflict <-
        either fail pure $
            enforcementEvidenceFrom conflictWithOffsets conflictSignatures
    let conflictEvidence = unsignedConflict{eneWitSigs = conflictReceipts}
    responseRecord <- either fail pure (atKey "rot_2_recorded" root)
    responseEvent <- either fail pure (atKey "event" responseRecord)
    responseWithOffsets <- either fail pure (withDerivedOffsets responseEvent)
    responseControllerSignatures <-
        either fail pure (indexedSignaturesAt "controller_sigs" responseRecord)
    responseReceipts <-
        either fail pure (indexedSignaturesAt "witness_receipts" responseRecord)
    unsignedRecorded <-
        either fail pure $
            enforcementEvidenceFrom
                responseWithOffsets
                responseControllerSignatures
    let recordedEvidence =
            unsignedRecorded{eneWitSigs = responseReceipts}
    response <-
        either fail pure $
            rotateStoryFrom
                registration
                (rsCreated first)
                responseRecord
                responseSigners
                firstSigners
    pure
        ConvictStoryFixture
            { fsFirstRotation = first
            , fsConflictEvidence = conflictEvidence
            , fsRecordedEvidence = recordedEvidence
            , fsResponseRotation = response
            }

rotateStoryFrom ::
    InceptionExport ->
    KeyStateView ->
    Value ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    Either String RotateStoryFixture
rotateStoryFrom registration prior record rotationSigners currentSigners = do
    event <- atKey "event" record
    ked <- atKey "ked" event
    raw <- textAt "raw_hex" event >>= decodeHex
    currentKeys <- textArrayAt "k" ked >>= traverse verkeyRaw
    nextKeys <- textArrayAt "n" ked >>= traverse digestRaw
    cuts <- textArrayAt "br" ked >>= traverse verkeyRaw
    adds <- textArrayAt "ba" ked >>= traverse verkeyRaw
    currentThreshold <- thresholdAt "kt" ked
    nextThreshold <- thresholdAt "nt" ked
    toad <- hexIntegerAt "bt" ked
    nativeSn <- hexIntegerAt "s" ked
    witnessReceipts <- indexedSignaturesAt "witness_receipts" record
    let created =
            KeyStateView
                { cdCesrAid = cdCesrAid prior
                , cdCurKeys = currentKeys
                , cdCurThreshold = currentThreshold
                , cdNextKeys = nextKeys
                , cdNextThreshold = nextThreshold
                , cdWitnesses =
                    filter (`notElem` cuts) (cdWitnesses prior) <> adds
                , cdToad = toad
                , cdSeq = cdSeq prior + 1
                , cdNativeSn = nativeSn
                }
        unsignedEvidence =
            AdvanceEvidence
                { aeEventBytes = raw
                , aeWitCut = cuts
                , aeWitAdd = adds
                , aeCtrlSigs = []
                , aeWitReceipts = witnessReceipts
                }
    pure
        RotateStoryFixture
            { rsRegistration = registration
            , rsCreated = created
            , rsUnsignedEvidence = unsignedEvidence
            , rsRotationSigners = rotationSigners
            , rsCurrentSigners = currentSigners
            }

seedSignersAt ::
    Text ->
    Value ->
    Either String [SignKeyDSIGN Ed25519DSIGN]
seedSignersAt key value =
    atKey key value
        >>= arrayValues
        >>= traverse
            ( \entry ->
                textAt "seed_hex" entry
                    >>= decodeHex
                    <&> genKeyDSIGN . mkSeedFromBytes
            )

indexedSignaturesOver ::
    ByteString ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [(Int, ByteString)]
indexedSignaturesOver message signers =
    [ (index, rawSerialiseSigDSIGN (signDSIGN () message signer))
    | (index, signer) <- zip [0 ..] signers
    ]

rotateSpentCheckpoint ::
    CheckpointEnv ->
    CheckpointInput ->
    SpentCheckpoint
rotateSpentCheckpoint env input =
    case fst (checkpointUtxo input) of
        TxIn (TxId safeHash) (TxIx outputIndex) ->
            SpentCheckpoint
                { scNetworkId = 0
                , scPolicyId = policyBytes (envCheckpointPolicy env)
                , scAidAssetName =
                    deriveAidAssetName (cdCesrAid (checkpointDatum input))
                , scTxid = hashToBytes (extractHash safeHash)
                , scIndex = fromIntegral outputIndex
                , scCesrAid = cdCesrAid (checkpointDatum input)
                , scWitnesses = cdWitnesses (checkpointDatum input)
                , scNextKeys = cdNextKeys (checkpointDatum input)
                , scNextThreshold = cdNextThreshold (checkpointDatum input)
                , scSeq = cdSeq (checkpointDatum input)
                , scNativeSn = cdNativeSn (checkpointDatum input)
                }

{- | #219: 'aeCtrlSigs' sign the KERI event's own bytes directly, not a
reconstructed Cardano-domain message preimage.
-}
signedRotateEvidence ::
    CheckpointEnv ->
    CheckpointInput ->
    RotateStoryFixture ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [(Int, ByteString)] ->
    AdvanceEvidence
signedRotateEvidence _env _input fixture signers receipts =
    unsigned
        { aeCtrlSigs = indexedSignaturesOver (aeEventBytes unsigned) signers
        , aeWitReceipts = receipts
        }
  where
    unsigned = rsUnsignedEvidence fixture

registrationFixtureFrom ::
    Value -> [(Int, ByteString)] -> [(Int, ByteString)] -> Either String InceptionExport
registrationFixtureFrom event signatures receipts = do
    raw <- textAt "raw_hex" event >>= decodeHex
    inceptionFromEvent raw signatures receipts

enforcementEvidenceFrom :: Value -> [(Int, ByteString)] -> Either String EnforcementEvidence
enforcementEvidenceFrom event signatures = do
    ked <- atKey "ked" event
    offsets <- atKey "offsets" event
    raw <- textAt "raw_hex" event >>= decodeHex
    said <- textAt "said" event >>= digestRaw
    currentKeys <- textArrayAt "k" ked >>= traverse verkeyRaw
    nextKeys <- textArrayAt "n" ked >>= traverse digestRaw
    currentThreshold <- thresholdAt "kt" ked
    nextThreshold <- thresholdAt "nt" ked
    toad <- hexIntegerAt "bt" ked
    nativeSn <- hexIntegerAt "s" ked
    (EnforcementEvidence raw . fromInteger <$> integerAt "t" offsets)
        <*> (fromInteger <$> integerAt "i" offsets)
        <*> (fromInteger <$> integerAt "s" offsets)
        <*> (fromInteger <$> integerAt "d" offsets)
        <*> (map fromInteger <$> integerArrayAt "k" offsets)
        <*> (fromInteger <$> integerAt "kt" offsets)
        <*> (map fromInteger <$> integerArrayAt "n" offsets)
        <*> (fromInteger <$> integerAt "nt" offsets)
        <*> (fromInteger <$> integerAt "bt" offsets)
        <*> pure nativeSn
        <*> pure said
        <*> pure currentKeys
        <*> pure nextKeys
        <*> pure currentThreshold
        <*> pure nextThreshold
        <*> pure toad
        <*> pure signatures
        <*> pure []

{- | The long-lived #116 enforcement fixtures intentionally preserve their
original raw KERI events without an offsets envelope.  Re-derive the exact
locations from those raw event bytes for this E2E-only wire builder; values are
still checked against the event's KED before they are used as redeemer fields.
-}
withDerivedOffsets :: Value -> Either String Value
withDerivedOffsets event@(Object fields) = do
    ked <- atKey "ked" event
    raw <- textAt "raw_hex" event >>= decodeHex
    aid <- textAt "pre" event
    said <- textAt "said" event
    eventType <- textAt "t" ked
    sequenceNo <- textAt "s" ked
    currentKeys <- textArrayAt "k" ked
    currentThreshold <- textAt "kt" ked
    nextKeys <- textArrayAt "n" ked
    nextThreshold <- textAt "nt" ked
    witnesses <- textArrayAt "b" ked
    toad <- textAt "bt" ked
    let scalar = fieldValueOffset raw
        array field = traverse (arrayValueOffset raw field)
    offsets <-
        object
            <$> sequence
                [ ("t" .=) <$> scalar "t" eventType
                , ("i" .=) <$> scalar "i" aid
                , ("s" .=) <$> scalar "s" sequenceNo
                , ("d" .=) <$> scalar "d" said
                , ("k" .=) <$> array "k" currentKeys
                , ("kt" .=) <$> scalar "kt" currentThreshold
                , ("n" .=) <$> array "n" nextKeys
                , ("nt" .=) <$> scalar "nt" nextThreshold
                , ("b" .=) <$> array "b" witnesses
                , ("bt" .=) <$> scalar "bt" toad
                ]
    pure (Object (KeyMap.insert (Key.fromText "offsets") offsets fields))
withDerivedOffsets _ = Left "event is not an object"

fieldValueOffset :: ByteString -> Text -> Text -> Either String Integer
fieldValueOffset raw field value = do
    let prefix = Text.encodeUtf8 ("\"" <> field <> "\":\"")
        needle = Text.encodeUtf8 value
    start <- maybe (Left (Text.unpack field <> " field not found")) Right (findSubsequence prefix raw)
    let offset = start + BS.length prefix
    if needle `BS.isPrefixOf` BS.drop offset raw
        then Right (fromIntegral offset)
        else Left (Text.unpack field <> " value does not match raw event")

arrayValueOffset :: ByteString -> Text -> Text -> Either String Integer
arrayValueOffset raw field value = do
    let prefix = Text.encodeUtf8 ("\"" <> field <> "\":[")
        needle = Text.encodeUtf8 value
    start <- maybe (Left (Text.unpack field <> " array not found")) Right (findSubsequence prefix raw)
    offset <- maybe (Left (Text.unpack field <> " array value not found")) Right (findSubsequence needle (BS.drop start raw))
    pure (fromIntegral (start + offset))

buildHashProofMintTx ::
    CheckpointEnv -> Party -> InceptionExport -> IO ConwayTx
buildHashProofMintTx env party fixture = do
    params <- withinSecs 30 "query hash-proof protocol parameters" (queryProtocolParams (envProvider env))
    payer <- payerOf env party
    validity <- tipValidity env "hash-proof mint"
    unwrapBuild (Tx.mintHashProof params (deploymentOf env) payer fixture validity)

{- | The datum a registration writes: the fixture's key state born at the end of
the validity interval, refunding the registering wallet.
-}
registeredFacts :: CheckpointEnv -> InceptionExport -> ValidityPlan -> CheckpointDatumV2
registeredFacts env fixture validity =
    liveOfInception
        (serialiseAddr (envOwner env))
        (upperPosixMs validity)
        (inceptionDatum fixture)
        (inceptionQualified fixture)

{- | What differs between the transactions that present a rotation to the
rotation observer: an Advance writes the rotated datum and pays the premium, a
Freeze writes the frozen datum and pays the freeze bond.
-}
data RotationOp = RotationOp
    { roSettle ::
        CheckpointInput ->
        KeyStateView ->
        IO (CheckpointDatumV2, Integer, Integer)
    {- ^ the successor datum, the lovelace it holds, and the lovelace the
    second output receives (none when zero)
    -}
    , roMove :: RotationMove
    -- ^ which move of the attested generation the operation is
    , roPayload :: PLC.Data
    -- ^ the evidence the move carries
    }

-- | The two moves of a key state: an advance with its bond option, or a freeze.
data RotationMove = MoveAdvance BondOption | MoveFreeze

-- | The Advance of a checkpoint on this rotation evidence.
advanceOp :: AdvanceEvidence -> RotationOp
advanceOp evidence =
    RotationOp
        { roSettle = \input successor -> do
            settlement <-
                requireJust
                    "Advance: the checkpoint is not a live output holding its floor"
                    ( rotationSettlement
                        checkpointMinAda
                        registrationBond
                        freezeBond
                        premium
                        (checkpointFacts input)
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            successorFacts <-
                requireJust
                    "Advance: the checkpoint is not live"
                    (rotatedLive (checkpointFacts input) successor)
            pure
                ( successorFacts
                , heldValue
                    checkpointMinAda
                    registrationBond
                    freezeBond
                    successorFacts
                    (settlementPoolAfter settlement)
                , settlementPaid settlement
                )
        , roMove = MoveAdvance Keep
        , roPayload = advanceEvidenceData evidence
        }

-- | The Freeze of a checkpoint on this rotated key state and its evidence.
freezeOp :: KeyStateView -> AdvanceEvidence -> RotationOp
freezeOp rotated evidence =
    RotationOp
        { roSettle = \input _ -> do
            let facts = checkpointFacts input
            settlement <-
                requireJust
                    "Freeze: the checkpoint cannot be frozen"
                    ( freezeSettlement
                        freezeParams
                        facts
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            successorFacts <-
                requireJust "Freeze: the checkpoint is not live" (frozenLive facts)
            pure
                ( successorFacts
                , fsSuccessorLovelace settlement
                , fsHunterPaid settlement
                )
        , roMove = MoveFreeze
        , roPayload =
            freezeEvidenceData
                FreezeEvidence
                    { feRotatedKeys = keyMaterialOf rotated
                    , feRotatedSn = cdNativeSn rotated
                    , feRotation = evidence
                    }
        }

{- | The Deposit of a frozen checkpoint on this rotation evidence, with the
signatures of the rotation's new keys over the deposit intent: the rotated
datum unfrozen, holding the minimum ADA, the deposit, the freeze bond and the
pool that is left after the premium.
-}
depositOp :: AdvanceEvidence -> [(Int, ByteString)] -> RotationOp
depositOp evidence signatures =
    RotationOp
        { roSettle = \input successor -> do
            settlement <-
                requireJust
                    "Deposit: the checkpoint is not a live output holding its floor"
                    ( rotationSettlement
                        checkpointMinAda
                        registrationBond
                        freezeBond
                        premium
                        (checkpointFacts input)
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            rotated <-
                requireJust
                    "Deposit: the checkpoint is not live"
                    (rotatedLive (checkpointFacts input) successor)
            let successorFacts = case rotated of
                    live@Live{} -> live{lvFrozen = False}
                    other -> other
            pure
                ( successorFacts
                , heldValue
                    checkpointMinAda
                    registrationBond
                    freezeBond
                    successorFacts
                    (settlementPoolAfter settlement)
                , settlementPaid settlement
                )
        , roMove = MoveAdvance (Deposit signatures)
        , roPayload = advanceEvidenceData evidence
        }

freezeParams :: FreezeParams
freezeParams =
    FreezeParams
        { fpMinAda = checkpointMinAda
        , fpDeposit = registrationBond
        , fpBond = freezeBond
        , fpPremium = premium
        }

{- | A move of the attested generation: the checkpoint spent, its successor written, and the change and fact
attestations minted under the two policies the move reads by reference.
-}
buildRotationTxWith ::
    RotationOp ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildRotationTxWith op budgets env checkpointRef references input successor = do
    params <-
        withinSecs 30 "query the move's protocol parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (ownerParty env)
    (successorFacts, _, _) <- roSettle op input successor
    let referencesOf =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRef
                , Tx.attestedFactScript = mrFact references
                , Tx.attestedConfiguration = Nothing
                , Tx.attestedChangeScript = mrChange references
                }
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = checkpointUtxo input
                , Tx.moveSuccessor = asPlcData (V2 successorFacts)
                , Tx.movePayload = roPayload op
                , Tx.moveOutgoingReceipts = []
                , Tx.movePayee = envOwner env
                }
    either (fail . show) pure $ case roMove op of
        MoveAdvance bond -> Tx.advanceAttested params (deploymentOf env) referencesOf payer move bond budgets
        MoveFreeze -> Tx.freezeAttested params (deploymentOf env) referencesOf payer move budgets

advanceSpendExUnits :: ExUnits
advanceSpendExUnits = ExUnits 2_000_000 1_000_000_000

buildConvictStoryTxWith ::
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    ValidityPlan ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildConvictStoryTxWith budgets env checkpointRef enforcementRef reservation input convictor plan validity = do
    entitlementRef <-
        requireJust
            "observer_entitlement reference was not deployed during setup"
            (envEntitlementReference env)
    commitmentRef <-
        requireJust
            "bounty_commitment reference was not deployed during setup"
            (envCommitmentReference env)
    unless (eepBountyPayee plan == convictor) $
        fail "Convict envelope does not name the convictor this settlement pays"
    unless (cpoIndex (eepRefund plan) == settlementRefundIndex) $
        fail "Convict reservation refund is not planned at the settlement index"
    params <-
        withinSecs 30 "query Convict protocol parameters" $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 "query Convict wallet" $
            queryUTxOs (envProvider env) (envOwner env)
    (feeUtxo, collateralUtxo) <-
        pickDisjoint
            wallet
            [ stateIn
            , reservationIn
            , fst checkpointRef
            , fst enforcementRef
            , fst entitlementRef
            , fst commitmentRef
            ]
    pendingFacts <-
        requireJust
            "Convict: the checkpoint is not live"
            (convictedOf (checkpointFacts input))
    _ <-
        requireJust
            "Convict: the checkpoint holds less than its floor"
            ( withValue
                checkpointMinAda
                registrationBond
                freezeBond
                (checkpointFacts input)
                (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
            )
    let (feeIn, feeOut) = feeUtxo
        collateralIn = fst collateralUtxo
        allInputs = Set.fromList [stateIn, reservationIn, feeIn]
        stateIndex = spendingIndex stateIn allInputs
        spendPurpose = ConwaySpending (AsIx stateIndex)
        revealPurpose =
            ConwaySpending (AsIx (spendingIndex reservationIn allInputs))
        (withdrawalMap, enforcementPurpose, entitlementPurpose) =
            observerWithdrawals env
        expected =
            Set.fromList
                [ retirePurpose
                , spendPurpose
                , revealPurpose
                , enforcementPurpose
                , entitlementPurpose
                ]
        markerName = AssetName (SBS.toShort (fst (eepBurn plan)))
        minted =
            MultiAsset $
                Map.singleton
                    (envCommitmentPolicy env)
                    (Map.singleton markerName (snd (eepBurn plan)))
        retirePurpose =
            ConwayMinting (AsIx (mintingIndex (envCommitmentPolicy env) minted))
        -- #280: the deposit refund sits at output zero for every settlement
        -- shape, so the payouts the register indexes shift one place along.
        refundOut =
            mkBasicTxOut
                (keyAddress (cpoRecipientPkh (eepRefund plan)))
                (inject (Coin (cpoLovelace (eepRefund plan))))
        convictorOutputIndex = 1
        -- What the pending termination and the convictor do not take: the
        -- bond (unless frozen) and the pool.
        refundLovelace =
            unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
                - checkpointMinAda
                - registrationBond
        -- The pending termination keeps the token at the checkpoint address and
        -- holds the minimum ADA; the convictor receives the deposit; the bond
        -- and the pool go to the refund address the datum committed.
        pendingOut =
            mkStateOutput
                env
                Active
                ( MaryValue
                    (Coin checkpointMinAda)
                    (let MaryValue _ assets = snd (checkpointUtxo input) ^. valueTxOutL in assets)
                )
                (asPlcData (V2 pendingFacts))
        convictorOut =
            mkBasicTxOut
                (keyAddress convictor)
                (inject (Coin registrationBond))
        refundToOut =
            mkBasicTxOut
                (envOwner env)
                (inject (Coin refundLovelace))
        changeOut =
            mkBasicTxOut
                (envOwner env)
                (addLovelace (-scriptFee) (feeOut ^. valueTxOutL))
        outputs = [refundOut, convictorOut, pendingOut, refundToOut, changeOut]
        observerRedeemer =
            ledgerData
                ( convictObserverRedeemerData
                    (policyBytes (envCheckpointPolicy env))
                    spentTxIdBytes
                    spentIndex
                    (eepProof plan)
                )
        redeemers =
            Redeemers $
                Map.fromList
                    [
                        ( retirePurpose
                        ,
                            ( ledgerData (asPlcData Retire)
                            , Map.findWithDefault
                                commitmentExUnits
                                retirePurpose
                                budgets
                            )
                        )
                    ,
                        ( spendPurpose
                        ,
                            ( ledgerData
                                ( convictSpendRedeemerData
                                    convictor
                                    convictorOutputIndex
                                )
                            , Map.findWithDefault
                                (ExUnits 2_000_000 1_200_000_000)
                                spendPurpose
                                budgets
                            )
                        )
                    ,
                        ( revealPurpose
                        ,
                            ( ledgerData (asPlcData (Reveal (eepReveal plan)))
                            , Map.findWithDefault
                                commitmentExUnits
                                revealPurpose
                                budgets
                            )
                        )
                    ,
                        ( enforcementPurpose
                        ,
                            ( observerRedeemer
                            , Map.findWithDefault
                                (ExUnits 13_000_000 8_000_000_000)
                                enforcementPurpose
                                budgets
                            )
                        )
                    ,
                        ( entitlementPurpose
                        ,
                            ( observerRedeemer
                            , Map.findWithDefault
                                (ExUnits 13_000_000 8_000_000_000)
                                entitlementPurpose
                                budgets
                            )
                        )
                    ]
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ allInputs
                & outputsTxBodyL .~ StrictSeq.fromList outputs
                & feeTxBodyL .~ Coin scriptFee
                & mintTxBodyL .~ minted
                & withdrawalsTxBodyL .~ Withdrawals withdrawalMap
                & collateralInputsTxBodyL .~ Set.singleton collateralIn
                & referenceInputsTxBodyL
                    .~ Set.fromList
                        [ fst checkpointRef
                        , fst enforcementRef
                        , fst entitlementRef
                        , fst commitmentRef
                        ]
                & reqSignerHashesTxBodyL
                    .~ Set.fromList
                        (map requiredSignerHash (eepRequiredSigners plan))
                & vldtTxBodyL
                    .~ ValidityInterval
                        (SJust (lowerSlot validity))
                        (SJust (upperSlot validity))
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
    pure
        ( mkBasicTx body
            & witsTxL . rdmrsTxWitsL .~ redeemers
        , expected
        )
  where
    stateIn = fst (checkpointUtxo input)
    reservationIn = fst reservation
    (spentTxIdBytes, spentIndex) =
        case stateIn of
            TxIn (TxId safeHash) (TxIx outputIndex) ->
                ( hashToBytes (extractHash safeHash)
                , fromIntegral outputIndex
                )

rejectConvictEvidence ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    String ->
    EntitledEnforcementPlan ->
    IO ()
rejectConvictEvidence env checkpointRef enforcementRef input convictor label plan = do
    (reservation, resolved) <- liveReservation env label plan
    validity <- reservationSpanValidity env label resolved
    awaitSpanOpen env label validity
    payeeKey <- beneficiarySignKey label (eepBountyPayee plan)
    (candidate, expected) <-
        withinSecs 90 (label <> ": build evaluation-only candidate") $
            buildConvictStoryTxWith
                Map.empty
                env
                checkpointRef
                enforcementRef
                reservation
                input
                convictor
                plan
                validity
    observed <-
        withinSecs 120 (label <> ": evaluate without submission") $
            evaluateTx
                (envProvider env)
                (addKeyWitness payeeKey (addKeyWitness genesisSignKey candidate))
    unless (Map.keysSet observed == expected) $
        fail
            ( label
                <> ": unexpected evaluator purpose set: "
                <> show (Map.keysSet observed)
            )
    assertEnforcementAttribution env label observed
    dbg
        ( label
            <> " rejected by evaluation without submission; tx id="
            <> show (txIdTx candidate)
            <> "; outcomes="
            <> show observed
        )

{- | A negative evidence row must fail where it claims to.

Each such row opens its own reservation over its own evidence digest, so the
entitlement observer has to ACCEPT it and the enforcement observer has to
REJECT it.  Asserting both halves keeps the row attributable: otherwise a
reservation bound to the wrong digest would reject the transaction for a reason
the row never meant to exercise, and the story would still look green.
-}
assertEnforcementAttribution ::
    CheckpointEnv ->
    String ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) (Either a b) ->
    IO ()
assertEnforcementAttribution env label observed = do
    let (_, enforcementPurpose, entitlementPurpose) = observerWithdrawals env
        outcome purpose =
            case Map.lookup purpose observed of
                Just (Right _) -> Just True
                Just (Left _) -> Just False
                Nothing -> Nothing
    unless (outcome entitlementPurpose == Just True) $
        fail
            ( label
                <> ": the entitlement observer did not accept this row's own\
                   \ matured reservation, so its rejection is not attributable\
                   \ to the evidence under test"
            )
    unless (outcome enforcementPurpose == Just False) $
        fail
            ( label
                <> ": the enforcement observer did not reject this evidence"
            )

submitTwoPassConvict ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO TxId
submitTwoPassConvict env label checkpointRef enforcementRef input convictor plan =
    retryExpired label (submitTwoPassConvictOnce env label checkpointRef enforcementRef input convictor plan)

-- | One attempt of the conviction: it reads the reservation, plans its interval, builds and submits.
submitTwoPassConvictOnce ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO TxId
submitTwoPassConvictOnce env label checkpointRef enforcementRef input convictor plan = do
    (reservation, resolved) <- liveReservation env label plan
    validity <- reservationSpanValidity env label resolved
    payeeKey <- beneficiarySignKey label (eepBountyPayee plan)
    let sign = addKeyWitness payeeKey . addKeyWitness genesisSignKey
    (discovery, expected) <-
        withinSecs 90 (label <> ": build discovery binding") $
            buildConvictStoryTxWith
                Map.empty
                env
                checkpointRef
                enforcementRef
                reservation
                input
                convictor
                plan
                validity
    discoveryObserved <-
        withinSecs 120 (label <> ": evaluate discovery binding") $
            evaluateTx (envProvider env) (sign discovery)
    discoveryUnits <-
        requireExactAllRight (label <> ": discovery") expected discoveryObserved
    let finalBudgets = Map.map deterministicMargin discoveryUnits
    (final, finalExpected) <-
        withinSecs 90 (label <> ": rebuild final binding") $
            buildConvictStoryTxWith
                finalBudgets
                env
                checkpointRef
                enforcementRef
                reservation
                input
                convictor
                plan
                validity
    unless (finalExpected == expected) $
        fail (label <> ": final purpose set changed after budget binding")
    let signedFinal = sign final
        finalBytes = serialize (eraProtVerLow @ConwayEra) signedFinal
    finalObserved <-
        withinSecs 120 (label <> ": evaluate final binding") $
            evaluateTx (envProvider env) signedFinal
    finalUnits <-
        requireExactAllRight (label <> ": final") expected finalObserved
    mapM_
        ( \(purpose, observed) ->
            let declared = Map.findWithDefault (ExUnits 0 0) purpose finalBudgets
             in unless (withinDeclared observed declared) $
                    fail
                        ( label
                            <> ": observed units exceed final declaration for "
                            <> show purpose
                        )
        )
        (Map.toList finalUnits)
    params <-
        withinSecs 30 (label <> ": query final maximum") $
            queryProtocolParams (envProvider env)
    let aggregate = foldr addExUnits (ExUnits 0 0) (Map.elems finalBudgets)
        maximumUnits = params ^. ppMaxTxExUnitsL
    unless (withinDeclared aggregate maximumUnits) $
        fail
            ( label
                <> ": aggregate declared exunits exceed ppMaxTxExUnits: "
                <> show aggregate
                <> "; observed by purpose "
                <> show (Map.toList finalUnits)
                <> ", in total "
                <> show (foldr addExUnits (ExUnits 0 0) (Map.elems finalUnits))
            )
    dbg
        ( label
            <> ": source-input="
            <> show (fst (checkpointUtxo input))
            <> "; two-pass final bytes="
            <> show (BSL.length finalBytes)
            <> "; observed="
            <> show finalUnits
            <> "; declared="
            <> show finalBudgets
        )
    reportCollateral (envProvider env) label signedFinal
    -- the body is complete: what is left of the span after eligibility is for the submission alone
    awaitSpanOpen env label validity
    arrived <-
        withinSecs 30 (label <> ": query the tip at submission") $
            queryLedgerSnapshot (envProvider env)
    -- a tip at or past the interval's end means the ledger would reject this body: it is not sent, and the attempt is run again over the span that is left
    refuseSpentInterval
        label
        (toInteger (unSlotNo (lowerSlot validity)))
        (toInteger (unSlotNo (upperSlot validity)))
        (toInteger (unSlotNo (ledgerTipSlot arrived)))
    dbg
        ( label
            <> ": submitting at tip slot "
            <> show (unSlotNo (ledgerTipSlot arrived))
            <> " into the interval ["
            <> show (unSlotNo (lowerSlot validity))
            <> ","
            <> show (unSlotNo (upperSlot validity))
            <> ")"
        )
    result <-
        withinSecs 60 ("submit unchanged " <> label) $
            submitTx (envSubmitter env) signedFinal
    case result of
        Submitted txId -> pure txId
        Rejected reason -> ledgerRejection label reason

rejectRotateEvidence ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    String ->
    AdvanceEvidence ->
    IO ()
rejectRotateEvidence env checkpointRef advanceRef input successor label evidence =
    rejectRotation (advanceOp evidence) env checkpointRef advanceRef input successor label

rejectRotation ::
    RotationOp ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    String ->
    IO ()
rejectRotation op env checkpointRef advanceRef input successor label = do
    (candidate, expected) <-
        withinSecs 90 (label <> ": build applied candidate") $
            buildRotationTxWith
                op
                Map.empty
                env
                checkpointRef
                advanceRef
                input
                successor
    observed <-
        withinSecs 120 (label <> ": evaluate without submission") $
            evaluateTx (envProvider env) (addKeyWitness genesisSignKey candidate)
    unless (Map.keysSet observed == expected) $
        fail (label <> ": unexpected evaluator purpose set: " <> show (Map.keysSet observed))
    -- a script that ran refused the evidence; a purpose the ledger failed without running its script is no refusal
    let verdicts = [(purposeName purpose, verdictAt observed purpose) | purpose <- Set.toList expected]
    unless (any ((== ExecutedFailure) . snd) verdicts) $
        fail (label <> ": no script ran and refused the evidence: " <> show verdicts)
    when (NotExecuted `elem` map snd verdicts) $
        fail (label <> ": a purpose failed without its script running: " <> show verdicts)
    dbg (label <> " refused by evaluation without submission; tx id=" <> show (txIdTx candidate) <> "; verdicts=" <> show verdicts)

submitTwoPassAdvance ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    AdvanceEvidence ->
    IO TxId
submitTwoPassAdvance env label checkpointRef advanceRef input successor evidence =
    submitTwoPassRotation
        (advanceOp evidence)
        env
        label
        checkpointRef
        advanceRef
        input
        successor

submitTwoPassRotation ::
    RotationOp ->
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    IO TxId
submitTwoPassRotation op env label checkpointRef advanceRef input successor =
    submitTwoPassWith env label $ \budgets ->
        buildRotationTxWith
            op
            budgets
            env
            checkpointRef
            advanceRef
            input
            successor

{- | Build a transaction twice: once with no execution budget to discover the
units each script needs, once with those units and a margin declared; submit
the second unchanged. The builder is given the budgets by purpose.
-}
submitTwoPassWith ::
    CheckpointEnv ->
    String ->
    ( Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
      IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    ) ->
    IO TxId
submitTwoPassWith env = submitTwoPassBy (ownerParty env) env

-- | What a submitted transaction left: its identifier, its serialized size and the units each purpose used.
data Submission = Submission
    { submissionId :: !TxId
    , submissionBytes :: !Int
    , submissionUnits :: !(Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits)
    , submissionTx :: !ConwayTx
    -- ^ the signed transaction submitted
    , submissionCbor :: !BSL.ByteString
    -- ^ its serialization, the bytes the node was given
    }

submitTwoPassBy ::
    Party ->
    CheckpointEnv ->
    String ->
    ( Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
      IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    ) ->
    IO TxId
submitTwoPassBy party env label build = submissionId <$> submitTwoPassReported party env label build

-- | The same, and what the transaction was: the signed bytes it was submitted as, and the units its scripts used.
submitTwoPassReported ::
    Party ->
    CheckpointEnv ->
    String ->
    ( Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
      IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    ) ->
    IO Submission
submitTwoPassReported = submitTwoPassPlanned Nothing

{- | The same for a body that owns the plan of its interval: the instant, in POSIX milliseconds, at which that interval was planned.
The phase line reports the span from that instant (or, for a body without a plan of its own, from the start of the submission).
-}
submitTwoPassPlanned ::
    Maybe Integer ->
    Party ->
    CheckpointEnv ->
    String ->
    ( Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
      IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    ) ->
    IO Submission
submitTwoPassPlanned planned party env label build = do
    startedAt <- nowMs
    let spanFrom = fromMaybe startedAt planned
        spanOf = maybe "the start of the submission (no plan of its own)" (\at -> "the plan at " <> show at <> " ms") planned
    (discovery, expected) <-
        withinSecs 90 (label <> ": build discovery binding") $
            build Map.empty
    discoveryBuiltAt <- nowMs
    discoveryObserved <-
        withinSecs 120 (label <> ": evaluate discovery binding") $
            evaluateTx (envProvider env) (addKeyWitness (partyKey party) discovery)
    discoveryEvaluatedAt <- nowMs
    discoveryUnits <-
        requireExactAllRight (label <> ": discovery") expected discoveryObserved
    let finalBudgets = Map.map deterministicMargin discoveryUnits
    (final, finalExpected) <-
        withinSecs 90 (label <> ": rebuild final binding") $
            build finalBudgets
    finalBuiltAt <- nowMs
    unless (finalExpected == expected) $
        fail (label <> ": final purpose set changed after budget binding")
    let signedFinal = addKeyWitness (partyKey party) final
        finalBytes = serialize (eraProtVerLow @ConwayEra) signedFinal
    finalObserved <-
        withinSecs 120 (label <> ": evaluate final binding") $
            evaluateTx (envProvider env) signedFinal
    finalEvaluatedAt <- nowMs
    finalUnits <-
        requireExactAllRight (label <> ": final") expected finalObserved
    mapM_
        ( \(purpose, observed) ->
            let declared = Map.findWithDefault (ExUnits 0 0) purpose finalBudgets
             in unless (withinDeclared observed declared) $
                    fail
                        ( label
                            <> ": observed units exceed final declaration for "
                            <> show purpose
                        )
        )
        (Map.toList finalUnits)
    params <-
        withinSecs 30 (label <> ": query final maximum") $
            queryProtocolParams (envProvider env)
    let aggregate = foldr addExUnits (ExUnits 0 0) (Map.elems finalBudgets)
        maximumUnits = params ^. ppMaxTxExUnitsL
    unless (withinDeclared aggregate maximumUnits) $
        fail
            ( label
                <> ": aggregate declared exunits exceed ppMaxTxExUnits: "
                <> show aggregate
                <> "; observed by purpose "
                <> show (Map.toList finalUnits)
                <> ", in total "
                <> show (foldr addExUnits (ExUnits 0 0) (Map.elems finalUnits))
            )
    dbg
        ( label
            <> ": two-pass final bytes="
            <> show (BSL.length finalBytes)
            <> " observed="
            <> show finalUnits
            <> " declared="
            <> show finalBudgets
        )
    reportCollateral (envProvider env) label signedFinal
    result <-
        withinSecs 60 ("submit unchanged " <> label) $
            submitTx (envSubmitter env) signedFinal
    submittedAt <- nowMs
    -- phase by phase, from the plan of the body's own interval: when a body expires, this line names the slow phase
    dbg
        ( label
            <> ": phases after "
            <> spanOf
            <> ": discovery built +"
            <> show (discoveryBuiltAt - spanFrom)
            <> ", discovery evaluated +"
            <> show (discoveryEvaluatedAt - spanFrom)
            <> ", final built +"
            <> show (finalBuiltAt - spanFrom)
            <> ", final evaluated +"
            <> show (finalEvaluatedAt - spanFrom)
            <> ", submitted +"
            <> show (submittedAt - spanFrom)
            <> " ms"
        )
    case result of
        Submitted txId ->
            pure
                Submission
                    { submissionId = txId
                    , submissionBytes = fromIntegral (BSL.length finalBytes)
                    , submissionUnits = finalUnits
                    , submissionTx = signedFinal
                    , submissionCbor = finalBytes
                    }
        Rejected reason -> ledgerRejection label reason

deterministicMargin :: ExUnits -> ExUnits
deterministicMargin (ExUnits memory steps) =
    ExUnits (bump memory) (bump steps)
  where
    bump value = value + max 1 ((value + 9) `div` 10)

addExUnits :: ExUnits -> ExUnits -> ExUnits
addExUnits (ExUnits memoryA stepsA) (ExUnits memoryB stepsB) =
    ExUnits (memoryA + memoryB) (stepsA + stepsB)

withinDeclared :: ExUnits -> ExUnits -> Bool
withinDeclared (ExUnits memory steps) (ExUnits declaredMemory declaredSteps) =
    memory <= declaredMemory && steps <= declaredSteps

requireExactAllRight ::
    (Show failure) =>
    String ->
    Set.Set (ConwayPlutusPurpose AsIx ConwayEra) ->
    Map.Map
        (ConwayPlutusPurpose AsIx ConwayEra)
        (Either failure ExUnits) ->
    IO (Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits)
requireExactAllRight label expected observed = do
    unless (Map.keysSet observed == expected) $
        fail
            ( label
                <> ": unexpected evaluator purpose set: "
                <> show (Map.keysSet observed)
            )
    Map.traverseWithKey
        ( \purpose outcome -> case outcome of
            Right units -> pure units
            Left failure ->
                fail
                    ( label
                        <> ": failed purpose "
                        <> show purpose
                        <> ": "
                        <> show failure
                    )
        )
        observed

{- | The old-cost devnet cannot create the hash-proof input required for a
real Register.  This deliberately tokenless output is therefore used only for
the independent Advance negative staging check below; it is never a
substitute for the blocked positive Register lineage.
-}
stageCheckpointInput ::
    CheckpointEnv -> KeyStateView -> IO CheckpointInput
stageCheckpointInput env datum = do
    let facts = liveOfKeyState (serialiseAddr (envOwner env)) 0 datum
    params <- withinSecs 30 "query staging protocol parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "query staging wallet" (queryUTxOs (envProvider env) (envOwner env))
    feeUtxo <- requireJust "stageCheckpointInput: no wallet UTxO" (largestFirst wallet)
    let stagedOut =
            mkBasicTxOut
                (roleAddress env Active)
                (inject (Coin (checkpointMinAda + registrationBond + freezeBond)))
                & datumTxOutL .~ mkInlineDatum (asPlcData (V2 facts))
        tx = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton stagedOut)
    balanced <-
        either
            (fail . ("stageCheckpointInput: balance failed: " <>) . show)
            (pure . balancedTx)
            (balanceTx params [feeUtxo] [] (envOwner env) tx)
    txId <- submitSettling env "manual checkpoint staging input" balanced
    utxo <-
        pollOutput
            (envProvider env)
            txId
            [0]
            (const True)
            >>= requireJust "manual checkpoint staging input did not settle"
    dbg
        "manual ACTIVE checkpoint input has no production token lineage; only Advance rejection is asserted"
    pure
        CheckpointInput
            { checkpointUtxo = utxo
            , checkpointDatum = datum
            , checkpointFacts = facts
            }

buildAdvanceTx ::
    CheckpointEnv ->
    CheckpointInput ->
    KeyStateView ->
    ValidityPlan ->
    IO ConwayTx
buildAdvanceTx env input successor validity = do
    successorFacts <-
        requireJust
            "Advance: the checkpoint is not live"
            (rotatedLive (checkpointFacts input) successor)
    buildCheckpointSpend
        env
        input
        (advanceSpendRedeemerData premiumOutputIndex Keep)
        validity
        [ mkStateOutput
            env
            Active
            (snd (checkpointUtxo input) ^. valueTxOutL)
            (asPlcData (V2 successorFacts))
        ]
        0

buildCheckpointSpend ::
    CheckpointEnv ->
    CheckpointInput ->
    PLC.Data ->
    ValidityPlan ->
    [TxOut ConwayEra] ->
    Integer ->
    IO ConwayTx
buildCheckpointSpend env input redeemerData validity outputs walletContribution = do
    params <- withinSecs 30 "query checkpoint spend parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "query checkpoint spend wallet" (queryUTxOs (envProvider env) (envOwner env))
    (feeUtxo, collateralUtxo) <- pickDisjoint wallet [stateIn]
    let (feeIn, feeOut) = feeUtxo
        collateralIn = fst collateralUtxo
        allInputs = Set.fromList [stateIn, feeIn]
        stateIndex = spendingIndex stateIn allInputs
        feeChange = unCoin (feeOut ^. coinTxOutL) - scriptFee - walletContribution
        changeOut = mkBasicTxOut (envOwner env) (inject (Coin feeChange))
        redeemers =
            Redeemers $
                Map.singleton
                    (ConwaySpending (AsIx stateIndex))
                    (ledgerData redeemerData, scriptExUnits)
        interval = ValidityInterval (SJust (lowerSlot validity)) (SJust (upperSlot validity))
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ allInputs
                & outputsTxBodyL .~ StrictSeq.fromList (outputs <> [changeOut])
                & feeTxBodyL .~ Coin scriptFee
                & collateralInputsTxBodyL .~ Set.singleton collateralIn
                & vldtTxBodyL .~ interval
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
    pure $
        mkBasicTx body
            & witsTxL . scriptTxWitsL
                .~ Map.singleton (envCheckpointHash env) (envCheckpointScript env)
            & witsTxL . rdmrsTxWitsL .~ redeemers
  where
    stateIn = fst (checkpointUtxo input)

mkStateOutput ::
    CheckpointEnv -> Role -> MaryValue -> PLC.Data -> TxOut ConwayEra
mkStateOutput env role value datum =
    mkBasicTxOut (roleAddress env role) value
        & datumTxOutL .~ mkInlineDatum datum

-- | The index of the output that receives the premium.
premiumOutputIndex :: Integer
premiumOutputIndex = 1

-- | The value with its lovelace replaced.
withLovelace :: Integer -> MaryValue -> MaryValue
withLovelace lovelace (MaryValue _ assets) = MaryValue (Coin lovelace) assets

addLovelace :: Integer -> MaryValue -> MaryValue
addLovelace amount (MaryValue (Coin lovelace) assets) =
    MaryValue (Coin (lovelace + amount)) assets

keyAddress :: ByteString -> Addr
keyAddress bytes =
    Addr
        Testnet
        ( KeyHashObj $
            KeyHash $
                fromMaybe
                    (error "keyAddress: key hash is not 28 bytes")
                    (hashFromBytes bytes)
        )
        StakeRefNull

assertConvictSettlement ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    ByteString ->
    TxId ->
    IO ()
assertConvictSettlement env row input convictor convictTxId = do
    let outputIndexes = [0, 1, 2, 3]
        outputRefs =
            Set.fromList
                [ TxIn convictTxId (TxIx (fromIntegral outputIndex))
                | outputIndex <- outputIndexes
                ]
        aidName = checkpointToken env (checkpointDatum input)
        sourceCoin = unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
    pending <-
        requireJust
            ("Convict " <> row <> " source is not live")
            (convictedOf (checkpointFacts input))
    _ <-
        pollOutput
            (envProvider env)
            convictTxId
            outputIndexes
            (isExactKeyPayout convictor registrationBond)
            >>= requireJust ("Convict " <> row <> " payout did not settle")
    outputs <-
        withinSecs 30 ("query Convict " <> row <> " outputs") $
            queryUTxOByTxIn (envProvider env) outputRefs
    unless (Map.keysSet outputs == outputRefs) $
        fail
            ( "Convict "
                <> row
                <> " settlement query did not return every output: "
                <> show (Map.keysSet outputs)
            )
    let outputAt index =
            requireJust
                ("Convict " <> row <> " output index " <> show index <> " is absent")
                (Map.lookup (TxIn convictTxId (TxIx index)) outputs)
    -- #280: output zero is the reservation's deposit refund, so the convictor
    -- payout, the pending termination and the refund sit after it.  Asserting
    -- the refund from settled chain state is what proves the reveal returned
    -- exactly the applied deposit to exactly the committed beneficiary.
    refundOut <- outputAt 0
    unless
        ( isExactKeyPayout
            convictor
            (cpCommitDeposit (cfParameters (envCommitmentFamily env)))
            refundOut
        )
        ( fail
            ( "Convict "
                <> row
                <> " output 0 is not the exact reservation deposit refund"
            )
        )
    convictorOut <- outputAt 1
    unless
        (isExactKeyPayout convictor registrationBond convictorOut)
        (fail ("Convict " <> row <> " output 1 is not the exact convictor payout"))
    -- The token stays: the pending termination holds the minimum ADA, the
    -- AID token and the datum the Lean conviction writes.
    pendingOut <- outputAt 2
    unless
        ( pendingOut ^. addrTxOutL == roleAddress env Active
            && hasAsset (statePolicyId env) aidName pendingOut
            && unCoin (pendingOut ^. coinTxOutL) == checkpointMinAda
        )
        (fail ("Convict " <> row <> " output 2 is not the pending termination holding the token"))
    case extractDatum pendingOut of
        Just (V2 facts)
            | facts == pending -> pure ()
        _ -> fail ("Convict " <> row <> " pending output does not carry the termination pending datum")
    -- The bond (unless frozen) and the pool go to the committed refund
    -- address, with no token.
    refundToOut <- outputAt 3
    unless
        ( refundToOut ^. addrTxOutL == envOwner env
            && not (hasAsset (statePolicyId env) aidName refundToOut)
            && unCoin (refundToOut ^. coinTxOutL)
                == sourceCoin - checkpointMinAda - registrationBond
        )
        (fail ("Convict " <> row <> " output 3 is not the refund of the bond and the pool"))
    remaining <-
        withinSecs 30 ("query Convict " <> row <> " source input") $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo input)))
    unless (Map.null remaining) $
        fail ("Convict " <> row <> " left its source input unspent")
    dbg
        ( "Convict "
            <> row
            <> " settled; tx id="
            <> show convictTxId
            <> "; source-input="
            <> show (fst (checkpointUtxo input))
            <> "; convictor-output=1:"
            <> show registrationBond
            <> "; pending-output=2; refund-output=3:"
            <> show (sourceCoin - checkpointMinAda - registrationBond)
        )

isExactKeyPayout :: ByteString -> Integer -> TxOut ConwayEra -> Bool
isExactKeyPayout recipient amount output =
    output ^. addrTxOutL == keyAddress recipient
        && case output ^. valueTxOutL of
            MaryValue (Coin lovelace) (MultiAsset assets) ->
                lovelace == amount && Map.null assets

slotStartPosixMs :: CheckpointEnv -> SlotNo -> IO Integer
slotStartPosixMs env target = do
    now <- round . (* 1000) <$> getPOSIXTime
    let lo0 = now - 5_000
        -- The stock genesis declares StandardSafeZone 30 at slotLength 0.1s,
        -- so its node forecasts exactly 3,000 ms past its tip: a +3,000 probe
        -- sat ON that boundary and lost that race by one millisecond. Two
        -- seconds leaves ten slots of margin against the declared safe zone;
        -- the genesis of the checkpoint journeys forecasts 21,000 ms and only
        -- widens that margin.
        hi0 = now + 2_000
        provider = envProvider env
        slotAt ms = withinSecs 10 "node POSIX-to-slot conversion" (posixMsToSlot provider ms)
    loSlot <- slotAt lo0
    hiSlot <- slotAt hi0
    unless (loSlot <= target && target <= hiSlot) $
        fail
            ( "slotStartPosixMs: target "
                <> show target
                <> " outside node-derived bracket "
                <> show (loSlot, hiSlot)
            )
    search slotAt lo0 hi0
  where
    search slotAt lo hi
        | lo + 1 >= hi = pure hi
        | otherwise = do
            let mid = (lo + hi) `div` 2
            slot <- slotAt mid
            if slot < target
                then search slotAt mid hi
                else search slotAt lo mid

ledgerData :: PLC.Data -> Ledger.Data ConwayEra
ledgerData = Ledger.Data

pickDisjoint ::
    [(TxIn, TxOut ConwayEra)] ->
    [TxIn] ->
    IO ((TxIn, TxOut ConwayEra), (TxIn, TxOut ConwayEra))
pickDisjoint wallet excluded =
    case sortByCoin (filter ((`notElem` excluded) . fst) wallet) of
        (first : second : _) -> pure (first, second)
        _ -> fail "need two disjoint wallet UTxOs (fee/seed and collateral)"

largestFirst :: [(TxIn, TxOut ConwayEra)] -> Maybe (TxIn, TxOut ConwayEra)
largestFirst = listToMaybe . sortByCoin

sortByCoin :: [(TxIn, TxOut ConwayEra)] -> [(TxIn, TxOut ConwayEra)]
sortByCoin = sortOn (Down . unCoin . (^. coinTxOutL) . snd)

spendingIndex :: TxIn -> Set.Set TxIn -> Word32
spendingIndex needle inputs = go 0 (Set.toAscList inputs)
  where
    go _ [] = error "spendingIndex: input missing"
    go index (candidate : rest)
        | candidate == needle = index
        | otherwise = go (index + 1) rest

submitSettling :: CheckpointEnv -> String -> ConwayTx -> IO TxId
submitSettling env = submitSettlingBy env (ownerParty env)

submitSettlingBy :: CheckpointEnv -> Party -> String -> ConwayTx -> IO TxId
submitSettlingBy env party label tx =
    reportCollateral (envProvider env) label tx
        >> submitWith (envSubmitter env) (partyKey party) label tx

{- | Say what the transaction posts as collateral: the lovelace of the outputs it names, read
from the node before it is submitted. Posted, and taken only if a script fails.
-}
reportCollateral :: Provider IO -> String -> ConwayTx -> IO ()
reportCollateral provider label tx = do
    let refs = tx ^. bodyTxL . collateralInputsTxBodyL
    found <- withinSecs 30 (label <> ": query collateral") (queryUTxOByTxIn provider refs)
    dbg
        ( "collateral posted: "
            <> label
            <> " lovelace="
            <> show (sum [unCoin (out ^. coinTxOutL) | out <- Map.elems found])
            <> " outputs="
            <> show (Set.size refs)
        )

submitWith ::
    Submitter IO ->
    SignKeyDSIGN Ed25519DSIGN ->
    String ->
    ConwayTx ->
    IO TxId
submitWith submitter key label tx = do
    result <-
        withinSecs 60 ("submit " <> label) $
            submitTx submitter (addKeyWitness key tx)
    case result of
        Submitted txId -> pure txId
        Rejected reason -> ledgerRejection label reason

awaitWalletCount :: Provider IO -> Addr -> Int -> IO [(TxIn, TxOut ConwayEra)]
awaitWalletCount provider address count = go pollAttempts
  where
    go remaining
        | remaining <= 0 = fail "wallet UTxO poll timed out"
        | otherwise = do
            utxos <- withinSecs 30 "query wallet UTxOs" (queryUTxOs provider address)
            if length utxos >= count
                then pure utxos
                else threadDelay 1_000_000 >> go (remaining - 1)

pollOutput ::
    Provider IO ->
    TxId ->
    [Integer] ->
    (TxOut ConwayEra -> Bool) ->
    IO (Maybe (TxIn, TxOut ConwayEra))
pollOutput provider txId indices accepts = go pollAttempts
  where
    candidates = [TxIn txId (TxIx (fromInteger index)) | index <- indices]
    go remaining
        | remaining <= 0 = pure Nothing
        | otherwise = do
            found <-
                withinSecs 30 "query submitted transaction output" $
                    queryUTxOByTxIn provider (Set.fromList candidates)
            case find (accepts . snd) (Map.toList found) of
                Just output -> pure (Just output)
                Nothing -> threadDelay 1_000_000 >> go (remaining - 1)

hasAsset :: PolicyID -> ByteString -> TxOut ConwayEra -> Bool
hasAsset policy name output =
    case output ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) ->
            ( Map.lookup policy assets
                >>= Map.lookup (AssetName (SBS.toShort name))
            )
                == Just 1

requireJust :: String -> Maybe a -> IO a
requireJust message = maybe (fail message) pure

withinSecs :: Int -> String -> IO a -> IO a
withinSecs seconds label action =
    timeout (seconds * 1_000_000) action
        >>= maybe (fail (label <> ": timed out")) pure

dbg :: String -> IO ()
dbg = hPutStrLn stderr . ("[checkpoint-e2e] " <>)

oneLine :: String -> String
oneLine = take 480 . map (\character -> if character == '\n' then ' ' else character)

atKey :: Text -> Value -> Either String Value
atKey key (Object objectValue) =
    maybe (Left (Text.unpack key <> " missing")) Right $
        KeyMap.lookup (Key.fromText key) objectValue
atKey key _ = Left (Text.unpack key <> ": parent is not an object")

textAt :: Text -> Value -> Either String Text
textAt key value =
    atKey key value >>= \case
        String textValue -> Right textValue
        _ -> Left (Text.unpack key <> " is not text")

integerAt :: Text -> Value -> Either String Integer
integerAt key value =
    atKey key value >>= \case
        Number number -> Right (truncate number)
        _ -> Left (Text.unpack key <> " is not an integer")

textArrayAt :: Text -> Value -> Either String [Text]
textArrayAt key value = atKey key value >>= arrayValues >>= traverse asText
  where
    asText (String textValue) = Right textValue
    asText _ = Left (Text.unpack key <> " contains a non-text value")

integerArrayAt :: Text -> Value -> Either String [Integer]
integerArrayAt key value = atKey key value >>= arrayValues >>= traverse asInteger
  where
    asInteger (Number number) = Right (truncate number)
    asInteger _ = Left (Text.unpack key <> " contains a non-integer value")

arrayValues :: Value -> Either String [Value]
arrayValues (Array values) = Right (toList values)
arrayValues _ = Left "expected an array"

thresholdAt :: Text -> Value -> Either String Threshold
thresholdAt key value =
    textAt key value >>= \textValue ->
        case reads (Text.unpack textValue) of
            [(threshold, "")] -> Right (Unweighted threshold)
            _ -> Left (Text.unpack key <> " is not an unweighted threshold")

hexIntegerAt :: Text -> Value -> Either String Integer
hexIntegerAt key value =
    textAt key value >>= \textValue ->
        case reads ("0x" <> Text.unpack textValue) of
            [(integer, "")] -> Right integer
            _ -> Left (Text.unpack key <> " is not hexadecimal")

decodeHex :: Text -> Either String ByteString
decodeHex = convertFromBase Base16 . Text.encodeUtf8

digestRaw :: Text -> Either String ByteString
digestRaw textValue =
    parseFull textValue >>= \case
        SelfAddressing raw -> Right raw
        _ -> Left (Text.unpack textValue <> ": not a self-addressing digest")

verkeyRaw :: Text -> Either String ByteString
verkeyRaw textValue =
    parseFull textValue >>= \case
        Ed25519PublicKey raw -> Right raw
        _ -> Left (Text.unpack textValue <> ": not an Ed25519 public key")

parseFull :: Text -> Either String Primitive
parseFull textValue =
    case parsePrimitive (Text.encodeUtf8 textValue) of
        Right (primitive, rest)
            | BS.null rest -> Right primitive
            | otherwise -> Left (Text.unpack textValue <> ": trailing CESR bytes")
        Left err -> Left (Text.unpack textValue <> ": " <> err)

indexedSignaturesAt :: Text -> Value -> Either String [(Int, ByteString)]
indexedSignaturesAt key value =
    atKey key value >>= arrayValues >>= traverse indexedSignature

indexedSignature :: Value -> Either String (Int, ByteString)
indexedSignature value = do
    index <- fromInteger <$> integerAt "index" value
    signature <- textAt "sig_hex" value >>= decodeHex
    pure (index, signature)

findSubsequence :: ByteString -> ByteString -> Maybe Int
findSubsequence needle haystack =
    find
        (\offset -> needle `BS.isPrefixOf` BS.drop offset haystack)
        [0 .. BS.length haystack - BS.length needle]

{- | #280: a story beneficiary the harness can actually witness.

Both @validate_commitment_open@ and @validate_commitment_reveal@ require
@list.has(tx.extra_signatories, payee_pkh)@, so a convictor
is a real Ed25519 key pair here rather than a constant byte pattern: without
the signing key no reservation could be opened over it and none could be
revealed.
-}
data Beneficiary = Beneficiary
    { beneficiaryKey :: !(SignKeyDSIGN Ed25519DSIGN)
    , beneficiaryPkh :: !ByteString
    }

beneficiaryFromSeed :: Word8 -> Beneficiary
beneficiaryFromSeed tag =
    Beneficiary
        { beneficiaryKey = key
        , beneficiaryPkh = case keyHashFromSignKey key of
            KeyHash hash -> hashToBytes hash
        }
  where
    key = mkSignKey (BS.replicate 32 tag)

-- | The convictor every live enforcement story pays.
storyConvictor :: Beneficiary
storyConvictor = beneficiaryFromSeed 0x51

beneficiarySignKey :: String -> ByteString -> IO (SignKeyDSIGN Ed25519DSIGN)
beneficiarySignKey label payee =
    case filter ((== payee) . beneficiaryPkh) [storyConvictor] of
        [beneficiary] -> pure (beneficiaryKey beneficiary)
        _ ->
            fail
                ( label
                    <> ": no harness signing key for beneficiary "
                    <> show payee
                )

{- | The exact output index every entitled settlement refunds the deposit at.
Fixing it at zero keeps the refund index from becoming a per-shape argument
of the reveal.
-}
settlementRefundIndex :: Integer
settlementRefundIndex = 0

-- | Declared ex-unit ceiling for the two commitment-program legs.
commitmentExUnits :: ExUnits
commitmentExUnits = ExUnits 2_000_000 1_500_000_000

-- | The blueprint title of the #271 commitment program.
commitmentValidatorTitle :: Text
commitmentValidatorTitle = "bounty_commitment.bounty_commitment.spend"

{- | The two paired observer withdrawal accounts and their reward purposes.

Shared by the Convict builder and by the negative rows, so a row
asserting "the enforcement observer is the leg that rejected this evidence"
names the very purpose the builder declared, rather than a re-derivation that
could drift away from it.
-}
observerWithdrawals ::
    CheckpointEnv ->
    ( Map.Map AccountAddress Coin
    , ConwayPlutusPurpose AsIx ConwayEra
    , ConwayPlutusPurpose AsIx ConwayEra
    )
observerWithdrawals env =
    (withdrawalMap, purposeOf enforcementAccount, purposeOf entitlementAccount)
  where
    enforcementAccount =
        AccountAddress
            Testnet
            (AccountId (ScriptHashObj (envEnforcementHash env)))
    entitlementAccount =
        AccountAddress
            Testnet
            (AccountId (ScriptHashObj (envEntitlementHash env)))
    withdrawalMap =
        Map.fromList
            [(enforcementAccount, Coin 0), (entitlementAccount, Coin 0)]
    purposeOf account =
        ConwayRewarding . AsIx . fromIntegral $
            fromMaybe
                (error "paired observer account missing from withdrawals")
                (elemIndex account (Map.keys withdrawalMap))

-- | The enterprise address the applied commitment program holds reservations at.
commitmentAddress :: CheckpointEnv -> Addr
commitmentAddress env =
    Addr Testnet (ScriptHashObj (envCommitmentHash env)) StakeRefNull

-- | One distinct hidden nonce per reservation, at the mandated 32-byte width.
commitmentNonce :: String -> ByteString
commitmentNonce label =
    blake3Hash (B8.pack ("cardano-keri/#280/reservation/" <> label))

outputRefOf :: TxIn -> OutputRef
outputRefOf (TxIn (TxId safeHash) (TxIx index)) =
    OutputRef
        { orTransactionId = hashToBytes (extractHash safeHash)
        , orOutputIndex = fromIntegral index
        }

requiredSignerHash :: ByteString -> KeyHash r
requiredSignerHash bytes =
    KeyHash $
        fromMaybe
            (error "requiredSignerHash: key hash is not 28 bytes")
            (hashFromBytes bytes)

{- | The Plutus reading of a declared ledger validity interval.

@Cardano.Ledger.Conway.TxInfo.transValidityInterval@ maps
@ValidityInterval (SJust lo) (SJust hi)@ to the POSIX-millisecond interval whose
lower bound is INCLUSIVE at the start of @lo@ and whose upper bound is STRICT at
the start of @hi@.  Every #271 magnitude — @commit_upper@, @eligible_after@ and
@expires_at@ — is therefore in milliseconds.  A wrong inclusivity makes the
opening fail on chain against
@scope.commit_upper == raw_upper(tx.validity_range)@ rather than silently
mis-age the reservation.
-}
declaredSlotRange :: ValidityPlan -> SlotRange
declaredSlotRange validity =
    SlotRange
        { srLowerBound = Finite (lowerPosixMs validity) Inclusive
        , srUpperBound = Finite (upperPosixMs validity) Exclusive
        }

{- | Read one reservation out of chain state, exactly as @own_commitment@ reads
it.  Nothing here is synthesized: a caller can only describe an output the node
returned.
-}
resolveCommitmentOutput ::
    CheckpointEnv -> (TxIn, TxOut ConwayEra) -> IO ResolvedCommitment
resolveCommitmentOutput env (ref, output) = do
    datum <-
        requireJust
            "resolved reservation output carries no inline commitment datum"
            (extractDatum output)
    policy <-
        case output ^. addrTxOutL of
            Addr _ (ScriptHashObj hash) _ -> pure (scriptHashBytes hash)
            _ -> fail "resolved reservation output is not at a script credential"
    let MaryValue (Coin lovelace) (MultiAsset assets) = output ^. valueTxOutL
        marker = AssetName (SBS.toShort (bcMarker datum))
        ownAssets = Map.findWithDefault Map.empty (envCommitmentPolicy env) assets
        countOther entryPolicy names accumulated
            | entryPolicy == envCommitmentPolicy env =
                accumulated + Map.size (Map.delete marker names)
            | otherwise = accumulated + Map.size names
        others = Map.foldrWithKey countOther (0 :: Int) assets
    pure
        ResolvedCommitment
            { rcRef = outputRefOf ref
            , rcPolicy = policy
            , rcDatum = datum
            , rcLovelace = lovelace
            , rcMarkerQuantity = Map.findWithDefault 0 marker ownAssets
            , rcHoldsOtherAssets = others > 0
            }

{- | Re-read the reservation a prepared reveal names, from chain state.

This is the live half of @INV-280-LIVE-OPEN@: a settlement is built only out of
an output the node still returns at the deployed commitment credential, so no
reveal can be paired with an entitlement that only ever existed in memory.
-}
liveReservation ::
    CheckpointEnv ->
    String ->
    EntitledEnforcementPlan ->
    IO ((TxIn, TxOut ConwayEra), ResolvedCommitment)
liveReservation env label plan = do
    utxos <-
        withinSecs 30 (label <> ": query live reservations") $
            queryUTxOs (envProvider env) (commitmentAddress env)
    entry <-
        requireJust
            (label <> ": the opened reservation is no longer on chain")
            (find ((== eepCommitmentRef plan) . outputRefOf . fst) utxos)
    resolved <- resolveCommitmentOutput env entry
    pure (entry, resolved)

{- | Poll the node until the tip reaches the first slot of a settlement interval: the tip is polled against that slot, and the wait follows how far
it is (the opening's window is as wide as the chain's widest), not a fixed polling budget.
-}
awaitSpanOpen :: CheckpointEnv -> String -> ValidityPlan -> IO ()
awaitSpanOpen env label validity =
    awaitTipPast
        env
        (label <> ": the reservation eligibility slot " <> show (unSlotNo (lowerSlot validity)))
        (SlotNo (unSlotNo (lowerSlot validity) - 1))

{- | The interval an entitled settlement declares: the whole span of the reservation, from its first slot at or after the stored eligibility
instant to its last slot at or before the stored expiry, one slot short of the node's horizon at most.

It is read out of the reservation and not planned from the tip, so a body can be built and evaluated against it before the tip reaches
eligibility, and only its submission waits for it ('awaitSpanOpen'): the span after eligibility is at most 7,199 ms under the applied
v1CommitmentParameters (minimum age 1, lifetime 7,200), and work done inside it is work the span has to hold. Slots follow the era's slot length
from the tip, because the node converts only what lies near the tip. The interval is proved, through the component's own raw-range predicates,
wholly at or after eligibility and wholly at or before expiry (@INV-280-MATURE@ enforced at the transaction that actually settles), and a span
the tip has already left is refused: no later attempt can fit inside it.
-}
reservationSpanValidity ::
    CheckpointEnv -> String -> ResolvedCommitment -> IO ValidityPlan
reservationSpanValidity env label resolved = do
    let scope = bcScope (rcDatum resolved)
        provider = envProvider env
    snapshot <-
        withinSecs 30 (label <> ": query settlement tip") $
            queryLedgerSnapshot provider
    horizon <-
        withinSecs 30 (label <> ": query the node horizon") (queryUpperBoundSlot provider AutoLongest)
            >>= either (\failure -> fail (label <> ": the node horizon is not known: " <> show failure)) pure
    let tip = ledgerTipSlot snapshot
        tipSlot = toInteger (unSlotNo tip)
    tipMs <- slotStartPosixMs env tip
    nextMs <- slotStartPosixMs env (SlotNo (unSlotNo tip + 1))
    let slotLengthMs = nextMs - tipMs
    unless (slotLengthMs > 0) $
        fail (label <> ": the node reported a non-positive slot length")
    let first = tipSlot - (tipMs - bsEligibleAfter scope) `div` slotLengthMs
        final = min (tipSlot + (bsExpiresAt scope - tipMs) `div` slotLengthMs) (toInteger (unSlotNo horizon) - 1)
        slotStart slot = tipMs + (slot - tipSlot) * slotLengthMs
        validity =
            ValidityPlan
                { lowerSlot = SlotNo (fromInteger first)
                , upperSlot = SlotNo (fromInteger final)
                , lowerPosixMs = slotStart first
                , upperPosixMs = slotStart final
                }
        range = declaredSlotRange validity
    unless (first < final) $
        fail
            ( label
                <> ": no slot lies between the stored eligibility instant "
                <> show (bsEligibleAfter scope)
                <> " and the earlier of the stored expiry "
                <> show (bsExpiresAt scope)
                <> " and the node horizon "
                <> show (unSlotNo horizon)
            )
    unless (tipSlot < final) $
        fail
            ( label
                <> ": the span of the reservation is spent: the tip is at slot "
                <> show tipSlot
                <> " and its last slot is "
                <> show final
            )
    unless (atOrAfter range (bsEligibleAfter scope)) $
        fail
            ( label
                <> ": the declared settlement interval is not wholly at or\
                   \ after the stored eligibility instant "
                <> show (bsEligibleAfter scope)
            )
    unless (atOrBefore range (bsExpiresAt scope)) $
        fail
            ( label
                <> ": the declared settlement interval is not wholly at or\
                   \ before the stored expiry "
                <> show (bsExpiresAt scope)
            )
    dbg
        ( label
            <> ": settlement interval ["
            <> show first
            <> ","
            <> show final
            <> ") of the reservation span, read at tip slot "
            <> show tipSlot
        )
    pure validity

{- | The default planner: the widest window of the chain ('envWideValiditySlots': 170 slots on the chain of the checkpoint journeys, 25 elsewhere).
A body is narrower only through a process-deadline cap on 'wideValidity' (the term that caps it is written at the call) or, for the settlement of a reservation, through the span of that reservation ('reservationSpanValidity').
-}
tipValidity :: CheckpointEnv -> String -> IO ValidityPlan
tipValidity env label = fst <$> wideValidity env Nothing label

{- | The widest interval a registration booking or fold is planned with ('envWideValiditySlots'), and the instant it was planned at.
A fold passes the process deadline of its booking, and its interval ends there when the window would pass it.
-}
wideValidity :: CheckpointEnv -> Maybe Integer -> String -> IO (ValidityPlan, Integer)
wideValidity env latestUpper = tipValidityPlanned (envWideValiditySlots env) latestUpper env

{- | A validity interval from the tip, of at most the given number of slots and, when a latest upper bound in POSIX milliseconds is given, no later
than it; with the instant, in POSIX milliseconds, at which the tip it starts from was read.
-}
tipValidityPlanned :: Integer -> Maybe Integer -> CheckpointEnv -> String -> IO (ValidityPlan, Integer)
tipValidityPlanned slots latestUpper env label = do
    snapshot <-
        withinSecs 30 (label <> ": query settlement tip") $
            queryLedgerSnapshot (envProvider env)
    plannedAt <- nowMs
    let lower = ledgerTipSlot snapshot
    lowerMs <- slotStartPosixMs env lower
    -- Both conversions sit AT the tip and the endpoint is derived from the
    -- era's own slot length: the window is inside the node's forecast but
    -- outside the reduced search bracket above.
    nextMs <- slotStartPosixMs env (SlotNo (unSlotNo lower + 1))
    let slotLengthMs = nextMs - lowerMs
    unless (slotLengthMs > 0) $
        fail (label <> ": the node reported a non-positive slot length")
    let fitting = maybe slots (\latest -> min slots ((latest - lowerMs) `div` slotLengthMs)) latestUpper
    unless (fitting > 0) $
        fail (label <> ": no slot is left between the tip and the latest upper bound " <> show latestUpper)
    pure
        ( ValidityPlan
            { lowerSlot = lower
            , upperSlot = SlotNo (unSlotNo lower + fromInteger fitting)
            , lowerPosixMs = lowerMs
            , upperPosixMs = lowerMs + fitting * slotLengthMs
            }
        , plannedAt
        )

{- | Wait until the ledger tip is in a slot after the given one: the chain-time precondition of a body whose lower bound must come strictly after
an earlier body's upper bound. The tip is polled against that slot; nothing waits for a fixed time.
-}
awaitTipPast :: CheckpointEnv -> String -> SlotNo -> IO ()
awaitTipPast env label target = do
    now <- tipSlot
    go ((if now >= target then 0 else fromIntegral (unSlotNo target - unSlotNo now)) + 300 :: Int)
  where
    tipSlot =
        ledgerTipSlot
            <$> withinSecs 30 (label <> ": query the tip") (queryLedgerSnapshot (envProvider env))
    go remaining
        | remaining <= 0 = fail (label <> ": the chain did not pass slot " <> show (unSlotNo target))
        | otherwise = do
            now <- tipSlot
            if now > target then pure () else threadDelay 100_000 >> go (remaining - 1)

{- | Where a conviction of this checkpoint is settled: the checkpoint program
and the identifier, epoch and sequence number its datum carries.
-}
convictionTargetOf ::
    CheckpointEnv -> String -> CheckpointInput -> IO ConvictionTarget
convictionTargetOf env label input = case checkpointFacts input of
    Live{lvAid, lvEpoch, lvSn} ->
        pure
            ConvictionTarget
                { ctCheckpointPolicy = policyBytes (envCheckpointPolicy env)
                , ctAid = lvAid
                , ctEpoch = lvEpoch
                , ctSn = lvSn
                }
    _ -> fail (label <> ": the checkpoint is not live")

{- | Submit one authentic #271 opening and resolve the output it created.

Everything the transaction carries comes from 'prepareBountyCommitment': the
marker derived from the consumed seed, the inline datum, the exact deposit and
the beneficiary's creation-time consent.  The declared opening window is what
the program stores as @commit_upper@, from which the applied parameters derive
eligibility and expiry — so this harness cannot choose a maturity boundary.
-}
openLiveReservation ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO ResolvedCommitment
openLiveReservation env label checkpointInput evidence payee nonce =
    retryExpired (label <> ": commitment opening") (openLiveReservationOnce env label checkpointInput evidence payee nonce)

openLiveReservationOnce ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO ResolvedCommitment
openLiveReservationOnce env label checkpointInput evidence payee nonce = do
    commitmentRef <-
        requireJust
            "bounty_commitment reference was not deployed during setup"
            (envCommitmentReference env)
    payeeKey <- beneficiarySignKey label payee
    params <-
        withinSecs 30 (label <> ": query opening parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query opening wallet") $
            queryUTxOs (envProvider env) (envOwner env)
    (seed, collateral) <-
        pickDisjoint
            wallet
            [fst commitmentRef, fst (checkpointUtxo checkpointInput)]
    -- no domain term caps the width of an opening: the application requires a nonempty interval with a finite raw upper bound and stores that bound
    -- (onchain/lib/cardano_keri/bounty_commitment.ak:624-630), and the eligibility and expiry instants both move with it (:311-314), so the span the
    -- settlement must fit is the same whatever the opening's width. The wait for eligibility follows the stored instant (awaitSpanOpen), after the settlement is built.
    opening <- tipValidity env "commitment opening"
    target <- convictionTargetOf env label checkpointInput
    let family = envCommitmentFamily env
    plan <-
        either
            (fail . ((label <> ": opening could not be planned: ") <>) . show)
            pure
            ( prepareBountyCommitment
                (cfParameters family)
                (cfPolicy family)
                (outputRefOf (fst seed))
                (declaredSlotRange opening)
                target
                (enforcementEvidenceDigest evidence)
                payee
                nonce
            )
    let (marker, quantity) = bcplMint plan
        markerName = AssetName (SBS.toShort marker)
        minted =
            MultiAsset $
                Map.singleton
                    (envCommitmentPolicy env)
                    (Map.singleton markerName quantity)
        commitmentOut =
            mkBasicTxOut
                (commitmentAddress env)
                (MaryValue (Coin (bcplScriptOutputLovelace plan)) minted)
                & datumTxOutL .~ mkInlineDatum (asPlcData (bcplDatum plan))
        redeemers =
            Redeemers $
                Map.singleton
                    ( ConwayMinting
                        (AsIx (mintingIndex (envCommitmentPolicy env) minted))
                    )
                    ( ledgerData (asPlcData (bcplMintRedeemer plan))
                    , commitmentExUnits
                    )
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ Set.singleton (fst seed)
                & outputsTxBodyL .~ StrictSeq.singleton commitmentOut
                & mintTxBodyL .~ minted
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL .~ Set.singleton (fst commitmentRef)
                & reqSignerHashesTxBodyL
                    .~ Set.fromList
                        (map requiredSignerHash (bcplRequiredSigners plan))
                & vldtTxBodyL
                    .~ ValidityInterval
                        (SJust (lowerSlot opening))
                        (SJust (upperSlot opening))
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
        skeleton = mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
    balanced <-
        either
            (fail . ((label <> ": opening balance failed: ") <>) . show)
            (pure . balancedTx)
            ( balanceTxWith
                params
                [seed]
                (CollateralUtxos [collateral])
                [commitmentRef]
                (envOwner env)
                Nothing
                skeleton
            )
    txId <- submitSettling env label (addKeyWitness payeeKey balanced)
    settled <-
        pollOutput
            (envProvider env)
            txId
            [0, 1]
            (hasAsset (envCommitmentPolicy env) marker)
            >>= requireJust (label <> ": the opening did not settle")
    resolveCommitmentOutput env settled

{- | @FN-280-PREPARE-LIVE-ENTITLEMENT@ — open, resolve, and reveal: the plan declares the span of the reservation, and nothing here waits for it.

The reservation is opened in its own strictly earlier transaction, observed
back from chain state, and only then turned into a reveal plan by the
production builder.  The digest is derived from the COMPLETE actual evidence
rather than supplied, so a row that varies its evidence necessarily varies its
reservation: no envelope here can be re-pointed at another row's commitment,
and no negative row fails on an entitlement mismatch it never meant to test.
-}
prepareLiveEntitlement ::
    CheckpointEnv ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO EntitledEnforcementPlan
prepareLiveEntitlement env checkpointInput evidence payee nonce = do
    resolved <-
        openLiveReservation env label checkpointInput evidence payee nonce
    validity <- reservationSpanValidity env label resolved
    target <- convictionTargetOf env label checkpointInput
    plan <-
        either
            (fail . ((label <> ": reveal could not be planned: ") <>) . show)
            pure
            ( prepareEntitledEnforcement
                (envCommitmentFamily env)
                resolved
                evidence
                (outputRefOf (fst (checkpointUtxo checkpointInput)))
                target
                nonce
                settlementRefundIndex
                (declaredSlotRange validity)
            )
    dbg
        ( label
            <> " prepared: reservation="
            <> show (eepCommitmentRef plan)
            <> "; checkpoint="
            <> show (fst (checkpointUtxo checkpointInput))
            <> "; payee="
            <> show (eepBountyPayee plan)
        )
    pure plan
  where
    label = "live conviction"

{- | The checkpoint input an Advance settled. The successor carries the rotated
version 2 datum and exactly the lovelace the Lean @heldValue@ gives it once the
premium left the pool, and the premium reached the output the redeemer names.
-}
settledAdvance ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    KeyStateView ->
    TxId ->
    (TxIn, TxOut ConwayEra) ->
    IO CheckpointInput
settledAdvance env row before created advanceTxId utxo = do
    settlement <-
        requireJust
            (row <> ": the advanced checkpoint was not a live output holding its floor")
            ( rotationSettlement
                checkpointMinAda
                registrationBond
                freezeBond
                premium
                (checkpointFacts before)
                (unCoin (snd (checkpointUtxo before) ^. coinTxOutL))
            )
    expected <-
        requireJust
            (row <> ": the advanced checkpoint was not live")
            (rotatedLive (checkpointFacts before) created)
    unless
        (snd utxo ^. addrTxOutL == roleAddress env Active)
        (fail (row <> ": successor is not at the ACTIVE address"))
    case extractDatum (snd utxo) of
        Just (V2 facts)
            | facts == expected -> pure ()
        _ -> fail (row <> ": successor does not carry the exact rotated version 2 datum")
    unless
        ( unCoin (snd utxo ^. coinTxOutL)
            == heldValue
                checkpointMinAda
                registrationBond
                freezeBond
                expected
                (settlementPoolAfter settlement)
        )
        (fail (row <> ": successor lovelace is not the held value after the premium"))
    when (settlementPaid settlement > 0) $ do
        let payeeRef = TxIn advanceTxId (TxIx (fromIntegral premiumOutputIndex))
        payee <-
            withinSecs 30 (row <> ": query premium output") $
                queryUTxOByTxIn (envProvider env) (Set.singleton payeeRef)
        case Map.lookup payeeRef payee of
            Just out
                | unCoin (out ^. coinTxOutL) >= settlementPaid settlement -> pure ()
            _ -> fail (row <> ": the premium output is missing or short")
    pure
        CheckpointInput
            { checkpointUtxo = utxo
            , checkpointDatum = created
            , checkpointFacts = expected
            }

{- | The points of a connected journey at which a relying contract can read the
registry's checkpoint: the output exists on the chain, with its genuine datum,
for as long as the journey has not spent it.
-}
data Stage
    = -- | a registered checkpoint standing, before any conviction
      Standing
    | -- | a checkpoint the controller's rotation, presented as a freeze, froze
      Frozen
    | -- | a frozen checkpoint a deposit rotation restored
      Restored
    | -- | the output a conviction left: termination pending, no key material
      Pending
    | -- | after the terminating fold: the registry holds no checkpoint of the key
      Terminated
    deriving stock (Show, Eq)

-- | What a journey hands out at a stage: the checkpoint, when one exists.
type Observer = Stage -> Maybe CheckpointInput -> IO ()

{- | #345: the connected journey register, advance, freeze, then the deposit
rotation that restores the bond and makes the checkpoint consumable again.

The controller's later witnessed rotation is first presented by a hunter as a
freeze, which leaves the datum on the old keys and sets the frozen flag. The
same rotation then lands as a deposit, signed over the deposit intent of the
frozen output by the rotation's new keys. The refusals are judged by the
production scripts: an intent that names another amount, an intent for another
output, signatures by the spent keys, and one signature below the threshold.
The accepted deposit settles the rotated datum unfrozen on the new keys,
holding the minimum ADA, the deposit, the bond and the pool.

"Consumable again" is what the deposit decides: the settled datum is neither
frozen nor poisoned, where the frozen output was not. The maturity window is a
consumer's parameter over the unchanged birth slot; the journey hands the
frozen output and the restored output to the observer, which is where a
relying contract reads them.
-}
freezeThenDepositJourney :: CheckpointEnv -> Observer -> IO ()
freezeThenDepositJourney env observe = do
    fixture <- loadConvictStoryFixture
    let laterRotation = fsResponseRotation fixture
        created = rsCreated laterRotation
    (checkpointRef, advanceRef, advanced) <-
        advanceOnceForRotationStory env fixture
    let honest =
            signedRotateEvidence
                env
                advanced
                laterRotation
                (rsRotationSigners laterRotation)
                (aeWitReceipts (rsUnsignedEvidence laterRotation))
    freezeTxId <-
        submitTwoPassRotation
            (freezeOp created honest)
            env
            "checkpoint Freeze (deposit journey)"
            checkpointRef
            advanceRef
            advanced
            created
    frozenUtxo <-
        pollOutput
            (envProvider env)
            freezeTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Freeze successor did not settle"
    settledFreeze env "Freeze" advanced freezeTxId frozenUtxo
    frozenFacts <-
        requireJust
            "the advanced checkpoint was not freezable"
            (frozenLive (checkpointFacts advanced))
    let frozen =
            CheckpointInput
                { checkpointUtxo = frozenUtxo
                , checkpointDatum = checkpointDatum advanced
                , checkpointFacts = frozenFacts
                }
    when (notFrozenNorPoisoned frozenFacts) $
        fail "the frozen checkpoint is already consumable"
    observe Frozen (Just frozen)
    let (spentTx, spentIx) = spentOutputBytes frozen
        intentAt (txBytes, ix) deposit =
            fmap
                (\intent -> depositIntentPreimage intent{diDeposit = deposit})
                ( requiredIntent
                    freezeBond
                    DepositFacts
                        { dfNetworkId = 0
                        , dfPolicy = policyBytes (envCheckpointPolicy env)
                        , dfTxId = txBytes
                        , dfOutputIndex = ix
                        }
                    frozenFacts
                    (cdNativeSn created)
                )
        intentFor ref deposit =
            requireJust "the frozen checkpoint has no deposit intent" (intentAt ref deposit)
        newKeys = rsRotationSigners laterRotation
    required <- intentFor (spentTx, spentIx) freezeBond
    namesNothing <- intentFor (spentTx, spentIx) 0
    otherOutput <- intentFor (spentTx, spentIx + 1) freezeBond
    let good = indexedSignaturesOver required newKeys
        rejected label signatures =
            rejectRotation
                (depositOp honest signatures)
                env
                checkpointRef
                advanceRef
                frozen
                created
                label
    -- The Haskell verdict accepts the deposit the production scripts are about
    -- to judge, and refuses the one that names another amount.
    depositVerdictOf env frozen created honest good
        >>= either (fail . ("the Haskell verdict refuses the honest deposit: " <>) . show) pure
    depositVerdictOf env frozen created honest (indexedSignaturesOver namesNothing newKeys)
        >>= either (const (pure ())) (const (fail "the Haskell verdict accepts a deposit that names another amount"))
    sequence_
        [ rejected "Deposit names another amount" (indexedSignaturesOver namesNothing newKeys)
        , rejected "Deposit signed for another output" (indexedSignaturesOver otherOutput newKeys)
        , rejected
            "Deposit signed by the spent keys"
            (indexedSignaturesOver required (rsCurrentSigners laterRotation))
        , rejected "Deposit below the threshold" (take 1 good)
        ]
    depositTxId <-
        submitTwoPassRotation
            (depositOp honest good)
            env
            "checkpoint Deposit"
            checkpointRef
            advanceRef
            frozen
            created
    depositUtxo <-
        pollOutput
            (envProvider env)
            depositTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Deposit successor did not settle"
    settledDeposit env "Deposit" frozen created depositUtxo
    remaining <-
        withinSecs 30 "query the frozen checkpoint input" $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo frozen)))
    unless (Map.null remaining) $
        fail "Deposit left the frozen checkpoint input unspent"
    dbg ("Deposit settled; tx id=" <> show depositTxId)
    restoredFacts <- case extractDatum (snd depositUtxo) of
        Just (V2 facts) -> pure facts
        _ -> fail "the restored checkpoint carries no version 2 datum"
    observe
        Restored
        ( Just
            CheckpointInput
                { checkpointUtxo = depositUtxo
                , checkpointDatum = created
                , checkpointFacts = restoredFacts
                }
        )

-- | Neither frozen nor poisoned: what a deposit decides of a live checkpoint.
notFrozenNorPoisoned :: CheckpointDatumV2 -> Bool
notFrozenNorPoisoned = \case
    Live{lvFrozen = False, lvPoisoned = False} -> True
    _ -> False

-- | The transaction id and output index of the spent output, as bytes and an integer.
spentOutputBytes :: CheckpointInput -> (ByteString, Integer)
spentOutputBytes input = case fst (checkpointUtxo input) of
    TxIn (TxId safeHash) (TxIx outputIndex) ->
        (hashToBytes (extractHash safeHash), fromIntegral outputIndex)

{- | The Haskell verdict of the deposit the journey is about to submit, from
the chain's own view of the frozen output and what the deposit settles.
-}
depositVerdictOf ::
    CheckpointEnv ->
    CheckpointInput ->
    KeyStateView ->
    AdvanceEvidence ->
    [(Int, ByteString)] ->
    IO (Either DepositRefusal ())
depositVerdictOf env input successor evidence signatures = do
    (successorFacts, successorLovelace, payee) <-
        roSettle (depositOp evidence signatures) input successor
    let (spentTx, spentIx) = spentOutputBytes input
    pure $
        depositVerdict
            DepositParams
                { dpNetworkId = 0
                , dpMinAda = checkpointMinAda
                , dpDeposit = registrationBond
                , dpBond = freezeBond
                , dpPremium = premium
                }
            DepositInput
                { dnPolicy = policyBytes (envCheckpointPolicy env)
                , dnSpentTxId = spentTx
                , dnSpentIndex = spentIx
                , dnSpentDatum = checkpointFacts input
                , dnSpentLovelace = unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
                , dnSuccessorDatum = successorFacts
                , dnSuccessorLovelace = successorLovelace
                , dnPayeeLovelace = if payee > 0 then Just payee else Nothing
                , dnMinted = False
                , dnSignatures = signatures
                , dnRotation = evidence
                }

{- | What a settled deposit left: the successor at the ACTIVE address carrying
the exact rotated datum unfrozen on the new keys, holding the minimum ADA, the
deposit, the freeze bond and the pool, and not frozen where the spent output was.
-}
settledDeposit ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    KeyStateView ->
    (TxIn, TxOut ConwayEra) ->
    IO ()
settledDeposit env row before created utxo = do
    settlement <-
        requireJust
            (row <> ": the frozen checkpoint was not a live output holding its floor")
            ( rotationSettlement
                checkpointMinAda
                registrationBond
                freezeBond
                premium
                (checkpointFacts before)
                (unCoin (snd (checkpointUtxo before) ^. coinTxOutL))
            )
    rotated <-
        requireJust
            (row <> ": the frozen checkpoint was not live")
            (rotatedLive (checkpointFacts before) created)
    let expected = case rotated of
            live@Live{} -> live{lvFrozen = False}
            other -> other
    unless
        (snd utxo ^. addrTxOutL == roleAddress env Active)
        (fail (row <> ": successor is not at the ACTIVE address"))
    case extractDatum (snd utxo) of
        Just (V2 facts)
            | facts == expected -> pure ()
        _ -> fail (row <> ": successor does not carry the exact rotated, unfrozen version 2 datum")
    unless
        (notFrozenNorPoisoned expected)
        (fail (row <> ": the settled checkpoint is still frozen or poisoned"))
    unless
        ( unCoin (snd utxo ^. coinTxOutL)
            == heldValue
                checkpointMinAda
                registrationBond
                freezeBond
                expected
                (settlementPoolAfter settlement)
        )
        (fail (row <> ": successor lovelace is not the minimum ADA, the deposit, the bond and the pool"))

-- ---------------------------------------------------------------------------
-- The bounded top-up (#346, #522)
-- ---------------------------------------------------------------------------

topUpParams :: TopUpParams
topUpParams =
    TopUpParams
        { tuMinAda = checkpointMinAda
        , tuDeposit = registrationBond
        , tuBond = freezeBond
        , tuPremium = premium
        }

{- | What a top-up of this checkpoint by this amount writes and holds, by the
Haskell model of the Lean's @topUp@: the marked datum and the lovelace of the
successor. 'fail' when the model refuses.
-}
topUpOf :: CheckpointInput -> Integer -> IO (CheckpointDatumV2, Integer)
topUpOf input amount = do
    settlement <-
        requireJust
            "TopUp: the checkpoint cannot be topped up by this amount"
            ( topUpSettlement
                topUpParams
                (checkpointFacts input)
                (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                amount
            )
    facts <-
        requireJust
            "TopUp: the checkpoint is not live or was topped up since its last rotation"
            (markedLive (checkpointFacts input))
    pure (facts, tsSuccessorLovelace settlement)

{- | A top-up transaction: the checkpoint output is spent with the TopUp
redeemer and a successor that holds @successorLovelace@; the wallet funds the
difference. The successor datum is a parameter so a refusal can be built from
the same shape. There is no observer, no withdrawal and no validity range.
-}
buildTopUpTxWith ::
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    Integer ->
    CheckpointDatumV2 ->
    Integer ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildTopUpTxWith budgets env checkpointRef input amount successorFacts successorLovelace = do
    params <-
        withinSecs 30 "query TopUp protocol parameters" $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 "query TopUp wallet" $
            queryUTxOs (envProvider env) (envOwner env)
    (feeUtxo, collateralUtxo) <-
        pickDisjoint wallet [stateIn, fst checkpointRef]
    let (feeIn, feeOut) = feeUtxo
        collateralIn = fst collateralUtxo
        allInputs = Set.fromList [stateIn, feeIn]
        spendPurpose = ConwaySpending (AsIx (spendingIndex stateIn allInputs))
        expected = Set.singleton spendPurpose
        stateOut =
            mkStateOutput
                env
                Active
                ( withLovelace
                    successorLovelace
                    (snd (checkpointUtxo input) ^. valueTxOutL)
                )
                (asPlcData (V2 successorFacts))
        inflow =
            successorLovelace
                - unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
        changeOut =
            mkBasicTxOut
                (envOwner env)
                (addLovelace (-(scriptFee + inflow)) (feeOut ^. valueTxOutL))
        redeemers =
            Redeemers $
                Map.singleton
                    spendPurpose
                    ( ledgerData (topUpSpendRedeemerData amount)
                    , Map.findWithDefault advanceSpendExUnits spendPurpose budgets
                    )
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ allInputs
                & outputsTxBodyL .~ StrictSeq.fromList [stateOut, changeOut]
                & feeTxBodyL .~ Coin scriptFee
                & collateralInputsTxBodyL .~ Set.singleton collateralIn
                & referenceInputsTxBodyL .~ Set.singleton (fst checkpointRef)
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
    pure
        ( mkBasicTx body
            & witsTxL . rdmrsTxWitsL .~ redeemers
        , expected
        )
  where
    stateIn = fst (checkpointUtxo input)

-- | Submit the honest top-up of a checkpoint by an amount.
submitTwoPassTopUp ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    Integer ->
    IO TxId
submitTwoPassTopUp env label checkpointRef input amount = do
    (facts, lovelace) <- topUpOf input amount
    submitTwoPassWith env label $ \budgets ->
        buildTopUpTxWith budgets env checkpointRef input amount facts lovelace

{- | A top-up the production script must refuse, judged by the node: the
successor datum and lovelace are given, so the refusal is the transaction's
own and not the model's.
-}
rejectTopUp ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    Integer ->
    CheckpointDatumV2 ->
    Integer ->
    IO ()
rejectTopUp env label checkpointRef input amount facts lovelace = do
    (candidate, _) <-
        withinSecs 90 (label <> ": build applied candidate") $
            buildTopUpTxWith Map.empty env checkpointRef input amount facts lovelace
    _ <- expectProductionScriptRejection env label candidate
    pure ()

{- | The two datums are the same bytes but for the top-up mark, field 7 of the
live datum: the mark is the only field that moved.
-}
sameButMark :: PLC.Data -> PLC.Data -> Bool
sameButMark (PLC.Constr 1 [PLC.Constr 0 before]) (PLC.Constr 1 [PLC.Constr 0 after]) =
    length before == 9
        && length after == 9
        && [f | (i, f) <- zip [0 :: Int ..] before, i /= 7]
            == [f | (i, f) <- zip [0 :: Int ..] after, i /= 7]
        && (before !! 7, after !! 7) == (PLC.Constr 0 [], PLC.Constr 1 [])
sameButMark _ _ = False

{- | What a settled top-up left: the successor at the ACTIVE address carrying
the datum of the spent output with the top-up mark set and nothing else
changed, holding exactly the amount more.
-}
settledTopUp ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    Integer ->
    (TxIn, TxOut ConwayEra) ->
    IO CheckpointInput
settledTopUp env row before amount utxo = do
    (expected, expectedLovelace) <- topUpOf before amount
    unless
        (snd utxo ^. addrTxOutL == roleAddress env Active)
        (fail (row <> ": successor is not at the ACTIVE address"))
    onChain <- case extractDatum (snd utxo) of
        Just datum@(V2 facts)
            | facts == expected -> pure datum
        _ -> fail (row <> ": successor does not carry the marked version 2 datum")
    unless
        (sameButMark (checkpointDatumToData (V2 (checkpointFacts before))) (checkpointDatumToData onChain))
        (fail (row <> ": the successor datum differs from the spent one in more than the top-up mark"))
    unless
        ( unCoin (snd utxo ^. coinTxOutL)
            == unCoin (snd (checkpointUtxo before) ^. coinTxOutL) + amount
        )
        (fail (row <> ": the successor did not grow by exactly the amount"))
    unless
        (unCoin (snd utxo ^. coinTxOutL) == expectedLovelace)
        (fail (row <> ": successor lovelace is not the held value of the grown pool"))
    pure
        CheckpointInput
            { checkpointUtxo = utxo
            , checkpointDatum = checkpointDatum before
            , checkpointFacts = expected
            }

{- | #346, #522: register with a first pool that covers the premium, top it up by
one premium, and try a second top-up in the same key state.

The refusals are judged by the production script: an amount one lovelace below
the premium, and a successor holding one lovelace more than the amount. The
accepted top-up settles the registered datum with only the mark set, holding
exactly the amount more. The second top-up of the marked output, which the
Lean refuses, is refused by the node.
-}
productionRegisterTopUpScenario :: CheckpointEnv -> IO ()
productionRegisterTopUpScenario env = do
    (fixture, _) <- loadLifecycleFixture
    (registered, checkpointRef) <-
        productionRegisterScenarioWithReference env fixture
    let amount = premium
        lovelaceBefore = unCoin (snd (checkpointUtxo registered) ^. coinTxOutL)
    unless (initialPool >= premium) $
        fail "the registration's first pool does not cover the premium"
    marked <-
        requireJust
            "TopUp: the registered checkpoint was not live"
            (markedLive (checkpointFacts registered))
    sequence_
        [ rejectTopUp
            env
            "TopUp below the premium"
            checkpointRef
            registered
            (premium - 1)
            marked
            (lovelaceBefore + premium - 1)
        , rejectTopUp
            env
            "TopUp whose successor holds one lovelace too many"
            checkpointRef
            registered
            amount
            marked
            (lovelaceBefore + amount + 1)
        , rejectTopUp
            env
            "TopUp that leaves the mark clear"
            checkpointRef
            registered
            amount
            (checkpointFacts registered)
            (lovelaceBefore + amount)
        ]
    topUpTxId <-
        submitTwoPassTopUp env "checkpoint TopUp" checkpointRef registered amount
    successor <-
        pollOutput
            (envProvider env)
            topUpTxId
            [0, 1]
            (holdsCheckpointToken env (checkpointDatum registered))
            >>= requireJust "TopUp successor did not settle"
    toppedUp <- settledTopUp env "TopUp" registered amount successor
    remaining <-
        withinSecs 30 "query the spent registered checkpoint" $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo registered)))
    unless (Map.null remaining) $
        fail "TopUp left the registered checkpoint input unspent"
    -- A second top-up in the same key state: the Lean refuses it, so the node does.
    rejectTopUp
        env
        "second TopUp in the same key state"
        checkpointRef
        toppedUp
        amount
        (checkpointFacts toppedUp)
        (unCoin (snd (checkpointUtxo toppedUp) ^. coinTxOutL) + amount)
    dbg ("TopUp settled; tx id=" <> show topUpTxId)

{- | #346, #522: a frozen checkpoint (its pool below the premium, frozen by the
freeze path) is topped up to a pool that covers the premium; the controller's
own rotation then lands with the keep option: it pays one premium from the
pool, stays frozen and clears the mark.
-}
productionFrozenTopUpScenario :: CheckpointEnv -> IO ()
productionFrozenTopUpScenario env = do
    fixture <- loadConvictStoryFixture
    let laterRotation = fsResponseRotation fixture
        created = rsCreated laterRotation
    (checkpointRef, advanceRef, advanced) <-
        advanceOnceForRotationStory env fixture
    let honest =
            signedRotateEvidence
                env
                advanced
                laterRotation
                (rsRotationSigners laterRotation)
                (aeWitReceipts (rsUnsignedEvidence laterRotation))
    freezeTxId <-
        submitTwoPassRotation
            (freezeOp created honest)
            env
            "checkpoint Freeze (top-up journey)"
            checkpointRef
            advanceRef
            advanced
            created
    frozenUtxo <-
        pollOutput
            (envProvider env)
            freezeTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Freeze successor did not settle"
    settledFreeze env "Freeze" advanced freezeTxId frozenUtxo
    frozenFacts <-
        requireJust
            "the advanced checkpoint was not freezable"
            (frozenLive (checkpointFacts advanced))
    let frozen =
            CheckpointInput
                { checkpointUtxo = frozenUtxo
                , checkpointDatum = checkpointDatum advanced
                , checkpointFacts = frozenFacts
                }
        frozenPool =
            unCoin (snd frozenUtxo ^. coinTxOutL)
                - (checkpointMinAda + registrationBond)
    unless (frozenPool < premium) $
        fail "the frozen checkpoint's pool already covers the premium"
    topUpTxId <-
        submitTwoPassTopUp env "checkpoint TopUp (frozen)" checkpointRef frozen premium
    toppedUtxo <-
        pollOutput
            (envProvider env)
            topUpTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "TopUp of the frozen checkpoint did not settle"
    topped <- settledTopUp env "TopUp (frozen)" frozen premium toppedUtxo
    let toppedPool =
            unCoin (snd toppedUtxo ^. coinTxOutL)
                - (checkpointMinAda + registrationBond)
    unless (toppedPool >= premium) $
        fail "the topped-up pool does not cover the premium"
    -- The controller's rotation, with the keep option: one premium leaves the
    -- pool, the checkpoint stays frozen, the mark is clear.
    advanceTxId <-
        submitTwoPassRotation
            (advanceOp honest)
            env
            "checkpoint Advance (topped-up frozen)"
            checkpointRef
            advanceRef
            topped
            created
    rotatedUtxo <-
        pollOutput
            (envProvider env)
            advanceTxId
            [0, 1]
            (holdsCheckpointToken env created)
            >>= requireJust "Advance of the topped-up frozen checkpoint did not settle"
    rotated <-
        settledAdvance env "Advance (topped-up frozen)" topped created advanceTxId rotatedUtxo
    case checkpointFacts rotated of
        Live{lvFrozen = True, lvToppedUp = False} -> pure ()
        other -> fail ("the rotated checkpoint must stay frozen with the mark clear: " <> show other)
    unless
        ( unCoin (snd rotatedUtxo ^. coinTxOutL) - (checkpointMinAda + registrationBond)
            == toppedPool - premium
        )
        (fail "the rotation did not pay exactly one premium from the pool")
    dbg ("Frozen TopUp then Advance settled; tx id=" <> show advanceTxId)

-- ---------------------------------------------------------------------
-- The registry: genesis, booking, fold and return
-- ---------------------------------------------------------------------

{- | Who signs and pays a transaction: an address and the key that controls it.
The identity owner books, a different party folds.
-}
data Party = Party
    { partyAddr :: !Addr
    , partyKey :: !(SignKeyDSIGN Ed25519DSIGN)
    }

-- | The wallet the node's genesis funds: the identity owner.
ownerParty :: CheckpointEnv -> Party
ownerParty env = Party (envOwner env) genesisSignKey

-- | The key of the party that folds requests into the registry.
folderKey :: SignKeyDSIGN Ed25519DSIGN
folderKey = mkSignKey (BS.replicate 32 0x66)

folderAddress :: Addr
folderAddress =
    Addr Testnet (KeyHashObj (keyHashFromSignKey folderKey)) StakeRefNull

-- | The party that folds.
folderParty :: Party
folderParty = Party folderAddress folderKey

{- | The relying contract's wallet: it funds, locks and spends the outputs of
the consumer example, and takes no part in any registry transaction.
-}
consumerKey :: SignKeyDSIGN Ed25519DSIGN
consumerKey = mkSignKey (BS.replicate 32 0x68)

consumerAddress :: Addr
consumerAddress =
    Addr Testnet (KeyHashObj (keyHashFromSignKey consumerKey)) StakeRefNull

consumerParty :: Party
consumerParty = Party consumerAddress consumerKey

{- | The party that folds a termination: neither the identity's owner, nor the
convictor, nor the party that books it.
-}
terminationFolderKey :: SignKeyDSIGN Ed25519DSIGN
terminationFolderKey = mkSignKey (BS.replicate 32 0x67)

terminationFolderAddress :: Addr
terminationFolderAddress =
    Addr Testnet (KeyHashObj (keyHashFromSignKey terminationFolderKey)) StakeRefNull

terminationFolderParty :: Party
terminationFolderParty = Party terminationFolderAddress terminationFolderKey

{- | The address that holds the seed of a registry: the wallet's payment
credential with a stake credential, so no wallet query that lists the wallet
by its plain address sees it, and none spends it.
-}
seedAddress :: Addr -> Addr
seedAddress (Addr network payment _) =
    Addr
        network
        payment
        ( StakeRefBase
            ( ScriptHashObj
                ( ScriptHash
                    ( fromMaybe
                        (error "seedAddress: filler is not a hash")
                        (hashFromBytes (BS.replicate 28 0x5e))
                    )
                )
            )
        )
seedAddress other = other

-- | The deposit a request commits: the fold's floor and the pool beyond it.
requestDeposit' :: CheckpointEnv -> Integer
requestDeposit' env =
    registryInitialFloor (envTerms env) + (initialPool - premium)

{- | The lovelace the journeys expect a booked request to hold: the deposit they
commit, the registration cost and the minimum tip of the devnet's own terms.
It is not read from a builder.
-}
expectedRequestLovelace :: CheckpointEnv -> Integer
expectedRequestLovelace env =
    requestDeposit' env
        + registrationCost (registryParameters (envTerms env))
        + minimumTip (registryParameters (envTerms env))

-- | The active token of a key state's AID: the representative asset of the checkpoint.
checkpointToken :: CheckpointEnv -> KeyStateView -> ByteString
checkpointToken env view =
    activeTokenName (registryIdentity env) (liveAid (liveOfKeyState "" 0 view))
  where
    liveAid = \case
        Live{lvAid} -> lvAid
        TerminationPending{} -> error "checkpointToken: a key state is live"

applicationPolicy :: CheckpointEnv -> PolicyID
applicationPolicy = Tx.applicationPolicyId . deploymentOf

statePolicyId :: CheckpointEnv -> PolicyID
statePolicyId = Tx.statePolicyId . deploymentOf

applicationAddress :: CheckpointEnv -> Addr
applicationAddress = Tx.applicationAddress . deploymentOf

stateAddress :: CheckpointEnv -> Addr
stateAddress = Tx.stateAddress . deploymentOf

registryIdentity :: CheckpointEnv -> RegistryIdentity
registryIdentity = scriptsRegistry . envRegistry

registrySeed :: CheckpointEnv -> OutputReference
registrySeed = scriptsSeed . envRegistry

-- | A token of the registry's state policy held once by the output.
holdsRegistryToken :: CheckpointEnv -> ByteString -> TxOut ConwayEra -> Bool
holdsRegistryToken env = hasAsset (statePolicyId env)

-- | Whether the output holds the active token of a registration's identifier, as signed (B, D or E).
holdsRegistrationToken :: CheckpointEnv -> InceptionExport -> TxOut ConwayEra -> Bool
holdsRegistrationToken env fixture =
    holdsRegistryToken env (activeTokenName (registryIdentity env) (checkpointKey env fixture))

{- | Whether the output holds the checkpoint of the AID: its active token. The name is the E-code
spelling of the key state's digest: it is the signed identifier only of a self-addressing
fixture; a registration is checked with 'holdsRegistrationToken'.
-}
holdsCheckpointToken :: CheckpointEnv -> KeyStateView -> TxOut ConwayEra -> Bool
holdsCheckpointToken env view =
    holdsRegistryToken env (checkpointToken env view)

{- | Publish the template of the state script: an output whose inline datum is
the template bytes, referenced by the genesis transaction.
-}
publishTemplate :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
publishTemplate env = do
    let label = "state template publication"
        template = scriptsTemplate (envRegistry env)
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (ownerParty env)
    tx <- unwrapBuild (Tx.publishTemplate Nothing params payer (Coin 100_000_000) template)
    txId <- submitSettling env label tx
    pollOutput (envProvider env) txId [0] ((== mkInlineDatum (B template)) . (^. datumTxOutL))
        >>= requireJust (label <> ": the template did not settle")

{- | The genesis of the registry: spend the seed, mint the state token into an
empty state and the configuration token into the configuration record, with the
template and the two scripts by reference.
-}
genesisRegistry :: CheckpointEnv -> IO CheckpointEnv
genesisRegistry env = do
    let label = "registry genesis"
    templateOut <- publishTemplate env
    applicationRef <-
        deployReferenceScript
            env
            "keri_application reference deployment"
            (envApplicationScript env)
    stateRef <-
        deployReferenceScript
            env
            "singular_state reference deployment"
            (envStateScript env)
    attestationRef <-
        deployReferenceScript
            env
            "booking_attestation reference deployment"
            (envAttestationScript env)
    hashProofRef <-
        deployReferenceScript
            env
            "hash_proof reference deployment (registry)"
            (envHashProofScript env)
    payer <- payerOf env (ownerParty env)
    seedUtxo <-
        withinSecs 30 (label <> ": query seed") (queryUTxOs (envProvider env) (seedAddress (envOwner env)))
            >>= requireJust (label <> ": the seed output is absent") . listToMaybe
    let stateName = stateTokenName (registrySeed env)
        configName = configurationTokenName (registryIdentity env)
        minted =
            tokenValue (statePolicyId env) stateName 1
                <> tokenValue (applicationPolicy env) configName 1
        appIx = fromIntegral (mintingIndex (applicationPolicy env) minted)
        build parameters budgets = do
            params <-
                withinSecs 30 (label <> ": query parameters") $
                    queryProtocolParams (envProvider env)
            unwrapBuild
                ( Tx.createConfiguration
                    Nothing
                    params
                    (deploymentOf env)
                    [templateOut, applicationRef, stateRef]
                    payer
                    seedUtxo
                    parameters
                    budgets
                )
    let terms = registryParameters (envTerms env)
    -- the same genesis with one fact changed, a negative registration cost, is refused
    refusal <- fst <$> build terms{registrationCost = -1} Map.empty
    refusedAt env "genesis with a negative registration cost" (ownerParty env) (ConwayMinting (AsIx appIx)) refusal
    txId <- submitTwoPassBy (ownerParty env) env label (build terms)
    stateUtxo <-
        pollOutput (envProvider env) txId [0] (holdsRegistryToken env stateName)
            >>= requireJust (label <> ": the state output did not settle")
    configUtxo <-
        pollOutput (envProvider env) txId [1] (hasAsset (applicationPolicy env) configName)
            >>= requireJust (label <> ": the configuration record did not settle")
    dbg (label <> ": state " <> show (fst stateUtxo) <> " configuration " <> show (fst configUtxo))
    dbg
        ( label
            <> ": registry identity: state policy "
            <> hexOf (registryStatePolicy (registryIdentity env))
            <> " name "
            <> hexOf (registryName (registryIdentity env))
            <> " checkpoint validator "
            <> hexOf (scriptHashBytes (envCheckpointHash env))
            <> " application "
            <> hexOf (scriptHashBytes (envApplicationHash env))
            <> " genesis transaction "
            <> show txId
        )
    pure
        env
            { envTemplateOutput = Just templateOut
            , envApplicationReference = Just applicationRef
            , envStateReference = Just stateRef
            , envAttestationReference = Just attestationRef
            , envHashProofReference = Just hashProofRef
            , envConfiguration = Just configUtxo
            }

-- | Bytes as lowercase hexadecimal text, for the lines a run prints.
hexOf :: ByteString -> String
hexOf = B8.unpack . convertToBase Base16

-- | The registry a transaction is built against: this run's devnet, terms and scripts.
deploymentOf :: CheckpointEnv -> Tx.RegistryDeployment
deploymentOf env = Tx.RegistryDeployment Testnet (envTerms env) (envRegistry env) (Just (envPolicies env))

-- | A party's wallet, as the outputs a library builder spends.
payerOf :: CheckpointEnv -> Party -> IO Tx.Payer
payerOf env party =
    (\funds -> Tx.Payer (partyAddr party) funds singularFundingRules)
        <$> withinSecs
            30
            "query the payer's wallet"
            (queryUTxOs (envProvider env) (partyAddr party))

{- | The result of a library builder, or its failure thrown: a refused fold is
thrown as the refusal the journeys name.
-}
unwrapBuild :: Either Tx.RegistryTransactionError a -> IO a
unwrapBuild = \case
    Right result -> pure result
    Left (Tx.FoldRefused refusal) -> throwIO refusal
    Left failure -> fail (show failure)

-- | What the registry's transactions read by reference, once its genesis has settled.
registryReferences :: CheckpointEnv -> IO Tx.RegistryReferences
registryReferences env =
    Tx.RegistryReferences
        <$> applicationReferenceOf env
        <*> stateReferenceOf env
        <*> configurationOf env
        <*> attestationReferenceOf env
        <*> hashProofReferenceOf env

{- | The record a request commits for an identity, booked over the validity
interval: the devnet owner refunds and controls it, and the deposit is the
registry's floor and the pool beyond it.
-}
registrationRecord ::
    CheckpointEnv -> InceptionExport -> ValidityPlan -> RegistrationData
registrationRecord env =
    Tx.registrationRecord (deploymentOf env) (envOwner env) (requestDeposit' env)

-- | A reference input holding the configuration record.
configurationOf :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
configurationOf env =
    requireJust "the registry's configuration record is absent" (envConfiguration env)

applicationReferenceOf :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
applicationReferenceOf env =
    requireJust "the application reference script is absent" (envApplicationReference env)

stateReferenceOf :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
stateReferenceOf env =
    requireJust "the state reference script is absent" (envStateReference env)

attestationReferenceOf :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
attestationReferenceOf env =
    requireJust "the booking attestation reference script is absent" (envAttestationReference env)

hashProofReferenceOf :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
hashProofReferenceOf env =
    requireJust "the hash-proof reference script is absent" (envHashProofReference env)

{- | Book a registration: the identity owner premints the hash proof of the inception,
then pays the request, which holds the deposit, the registration cost and the tip;
the booking spends and burns the proof, the application mints its approval and the
attestation policy mints the attestation, which returns in change.
-}
bookRegistration :: CheckpointEnv -> InceptionExport -> IO Booking
bookRegistration env fixture = do
    let label = "registration booking"
    proof <- mintHashProof env (ownerParty env) fixture
    retryExpired label $ do
        (validity, plannedAt) <- wideValidity env Nothing label
        let record = registrationRecord env fixture validity
            approval = Tx.approval record
        txId <- submissionId <$> submitTwoPassPlanned (Just plannedAt) (ownerParty env) env label (bookingTx env fixture proof record validity 0)
        booked <-
            pollOutput (envProvider env) txId [0] (hasAsset (applicationPolicy env) approval)
                >>= requireJust (label <> ": the request did not settle")
        pure Booking{bookingOutput = booked, bookingRecord = record, bookingValidity = validity}

{- | The booking transaction of a request over a validity interval, spending the proof
the inception's premint left. The request holds the lovelace the registry requires,
moved by the given difference: zero is the booking the application accepts.
-}
bookingTx ::
    CheckpointEnv ->
    InceptionExport ->
    (TxIn, TxOut ConwayEra) ->
    RegistrationData ->
    ValidityPlan ->
    Integer ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
bookingTx env fixture proof record = bookingsTx env [(fixture, proof, record)]

{- | The booking transaction of several requests, each with the proof its inception's
premint left: the requests are the first outputs in the order given, and the attestations
return in the change.
-}
bookingsTx ::
    CheckpointEnv ->
    [(InceptionExport, (TxIn, TxOut ConwayEra), RegistrationData)] ->
    ValidityPlan ->
    Integer ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
bookingsTx env requests validity difference budgets = do
    params <-
        withinSecs 30 "registration booking: query parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (ownerParty env)
    references <- registryReferences env
    unwrapBuild
        ( Tx.bookRegistrations
            params
            (deploymentOf env)
            references
            payer
            [Tx.BookedRequest{Tx.bookedRecord = record, Tx.bookedInception = fixture, Tx.bookedProof = proof} | (fixture, proof, record) <- requests]
            validity
            difference
            budgets
        )

simpleFee :: Integer
simpleFee = 3_000_000

foldFee :: Integer
foldFee = 4_000_000

{- | What a journey asks of a fold: the booking and the party that pays. The booking
attested the inception, so the fold needs no inception, no proof and no observer. The
builder resolves the registry state output when none is given, and the party's
outputs, from the chain.
-}
data FoldRequest = FoldRequest
    { foldBooking :: !Booking
    , foldRegistered :: ![ByteString]
    -- ^ the keys the registry already holds as active
    , foldTerminated :: ![ByteString]
    -- ^ the keys the registry holds as terminal, as the caller recorded them
    , foldState :: !(Maybe (TxIn, TxOut ConwayEra))
    -- ^ the registry state output the fold spends; the chain's current one when absent
    , foldValidity :: !ValidityPlan
    , foldParty :: !Party
    }

buildFoldTx ::
    CheckpointEnv ->
    FoldRequest ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildFoldTx env request budgets = do
    params <-
        withinSecs 30 "registration fold: query parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (foldParty request)
    stateUtxo <- maybe (currentState env) pure (foldState request)
    references <- registryReferences env
    unwrapBuild
        ( Tx.foldRegistration
            params
            (deploymentOf env)
            references
            Tx.FoldPlan
                { Tx.foldRequest = bookingOutput (foldBooking request)
                , Tx.foldBooked = bookingRecord (foldBooking request)
                , Tx.foldRegistered = foldRegistered request
                , Tx.foldTerminated = foldTerminated request
                , Tx.foldState = stateUtxo
                , Tx.foldValidity = foldValidity request
                , Tx.foldPayer = payer
                }
            budgets
        )

-- | The root of a registry holding exactly the given keys.
registryRoot :: [ByteString] -> ByteString
registryRoot registered = registryRootOf registered []

-- | The state output of the registry, as the chain holds it now.
currentState :: CheckpointEnv -> IO (TxIn, TxOut ConwayEra)
currentState env = do
    outputs <-
        withinSecs 30 "query the registry state" $
            queryUTxOs (envProvider env) (stateAddress env)
    requireJust
        "the registry state output is absent"
        ( find
            ( holdsRegistryToken
                env
                (stateTokenName (registrySeed env))
                . snd
            )
            outputs
        )

{- | The hash-proof mint of a registration fixture, paid to a party: the
evidence the fold burns.
-}
mintHashProof :: CheckpointEnv -> Party -> InceptionExport -> IO (TxIn, TxOut ConwayEra)
mintHashProof env party fixture = do
    proofTxId <- retryExpired "hash-proof mint" $ do
        proofTx <-
            withinSecs 90 "build hash-proof mint" (buildHashProofMintTx env party fixture)
        submitSettlingBy env party "hash-proof mint" proofTx
    pollOutput
        (envProvider env)
        proofTxId
        [0, 1]
        (hasAsset (envHashProofPolicy env) (Tx.inceptionProofName fixture))
        >>= requireJust "hash-proof output did not settle"

-- | Fold a booked request into the registry; the party pays and signs.
foldRegistration ::
    CheckpointEnv ->
    Party ->
    Booking ->
    IO (TxId, ValidityPlan)
foldRegistration env party booking = retryExpired "registration fold" $ do
    -- the fold ends at the latest by the process deadline its booking set (the model: a fold must end by the booking's upper bound plus the processing time)
    (validity, plannedAt) <- wideValidity env (Just (requestProcessDeadline (bookingRecord booking))) "registration fold"
    let plan =
            FoldRequest
                { foldBooking = booking
                , foldRegistered = []
                , foldTerminated = []
                , foldState = Nothing
                , foldValidity = validity
                , foldParty = party
                }
    txId <- submissionId <$> submitTwoPassPlanned (Just plannedAt) party env "registration fold" (buildFoldTx env plan)
    pure (txId, validity)

{- | The return of a booked request after its deadline: the refund address is
paid everything but the tip, and the returner keeps the tip.
-}
buildReturnTx ::
    CheckpointEnv ->
    Party ->
    Booking ->
    ValidityPlan ->
    Addr ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildReturnTx env party booking validity refundTo = buildReturnBurningTx env party booking validity refundTo []

{- | The same return, composed with the burn of the attestations the party holds in the given
outputs: the one transaction returns the request and retires what its booking attested.
-}
buildReturnBurningTx ::
    CheckpointEnv ->
    Party ->
    Booking ->
    ValidityPlan ->
    Addr ->
    [(TxIn, TxOut ConwayEra)] ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildReturnBurningTx env party booking validity refundTo held budgets = do
    params <-
        withinSecs 30 "registration return: query parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env party
    references <- registryReferences env
    unwrapBuild
        ( Tx.returnRequestsBurning
            params
            (deploymentOf env)
            references
            payer
            booking
            validity
            refundTo
            held
            budgets
        )

{- | Whether the node's evaluation of a transaction fails in the script of the
purpose and in no other way: the executed script's typed refusal, not a
failure to set the script up and not a failure at another purpose.
-}
refusedAt ::
    CheckpointEnv ->
    String ->
    Party ->
    ConwayPlutusPurpose AsIx ConwayEra ->
    ConwayTx ->
    IO ()
refusedAt env label party purpose tx = do
    observed <-
        withinSecs 120 (label <> ": evaluate") $
            evaluateTx (envProvider env) (addKeyWitness (partyKey party) tx)
    -- only the typed failure of a script that ran counts: a set-up failure at the purpose, an acceptance, a failure
    -- at another purpose and a purpose the evaluation did not cover each fail the assertion
    requireRefusedAt label observed purpose
    dbg (label <> ": refused by an executed script at " <> show purpose <> ": " <> take 200 (oneLine (show (Map.lookup purpose observed))))

-- | The spend purpose of a booked request in a transaction that spends it.
requestSpendPurpose ::
    Booking -> ConwayTx -> ConwayPlutusPurpose AsIx ConwayEra
requestSpendPurpose booking tx =
    ConwaySpending
        ( AsIx
            ( spendingIndex
                (fst (bookingOutput booking))
                (tx ^. bodyTxL . inputsTxBodyL)
            )
        )

{- | The journey of identities through the registry. The first books, a
different party folds, and the checkpoint stands at the validator's address
holding its deposit and the active token, with the registry's root moved. A
second identity books and is not folded: the same fold is accepted inside its
window and refused after the deadline, a return that pays another address is
refused, and the return to the refund address is accepted and pays everything
but the tip.
-}
registryJourney :: CheckpointEnv -> IO ()
registryJourney env = do
    (fixture, _) <- loadLifecycleFixture
    other <- rsRegistration <$> loadRotateStoryFixture
    references <- deployRegisterReferences env
    shortProof <- mintHashProof env (ownerParty env) fixture
    -- no domain term caps this body: the application refuses it for its lovelace, whatever the width
    shortValidity <- tipValidity env "booking one lovelace short"
    let shortRecord = registrationRecord env fixture shortValidity
    (shortTx, _) <- bookingTx env fixture shortProof shortRecord shortValidity (-1) Map.empty
    refusedAt env "booking one lovelace short" (ownerParty env) (ConwayMinting (AsIx (bookingApplicationIx env fixture shortRecord))) shortTx
    (checkpoint, _) <- productionRegisterScenarioUsingReferences env references fixture
    let (checkpointIn, checkpointOut) = checkpointUtxo checkpoint
        key = checkpointKey env fixture
    unless (holdsCheckpointToken env (checkpointDatum checkpoint) checkpointOut) $
        fail "the delivered checkpoint does not hold the active token of its AID"
    unless (checkpointOut ^. addrTxOutL == roleAddress env Active) $
        fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (checkpointOut ^. coinTxOutL) == requestDeposit' env) $
        fail "the delivered checkpoint does not hold the committed deposit"
    unless (extractDatum checkpointOut == Just (V2 (checkpointFacts checkpoint))) $
        fail "the delivered checkpoint does not carry the initial datum of the request"
    (_, stateAfter) <- currentState env
    unless (rawInlineData stateAfter == Just (stateDatumData (snd (registryProof [] [] key)))) $
        fail "the registry's root is not the root of the one registered key"
    dbg ("delivered checkpoint " <> show checkpointIn)
    -- a second identity, booked and left unfolded
    second <- bookRegistration env other
    let foldOf validity =
            buildFoldTx
                env
                FoldRequest
                    { foldBooking = second
                    , foldRegistered = [key]
                    , foldTerminated = []
                    , foldState = Nothing
                    , foldValidity = validity
                    , foldParty = folderParty
                    }
                Map.empty
        deadline = requestProcessDeadline (bookingRecord second)
    -- a positive application evaluation: planned like the fold of the main journey, wide and ending no later than its booking's process deadline
    (inWindow, _) <- wideValidity env (Just deadline) "second fold inside its window"
    (controlTx, controlPurposes) <- foldOf inWindow
    controlObserved <-
        withinSecs 120 "second fold inside its window: evaluate" $
            evaluateTx (envProvider env) (addKeyWitness (partyKey folderParty) controlTx)
    _ <- requireExactAllRight "second fold inside its window" controlPurposes controlObserved
    awaitChainTime env "second request deadline" deadline
    -- the late-fold control: the process deadline is the term, and the interval starts at or after it (awaitChainTime above), so it ends after it whatever its width
    late <- tipValidity env "second fold after its deadline"
    (lateTx, _) <- foldOf late
    refusedAt env "fold after the deadline" folderParty (requestSpendPurpose second lateTx) lateTx
    -- a return: its term is a lower bound at or after the process deadline and a nonempty interval (application/clock.ak), which does not cap the width
    returnValidity <- tipValidity env "registration return"
    unless (lowerPosixMs returnValidity >= deadline) $
        fail "the return interval does not start at the deadline"
    (strayTx, _) <-
        buildReturnTx env folderParty second returnValidity folderAddress Map.empty
    refusedAt
        env
        "return paying another address"
        folderParty
        (requestSpendPurpose second strayTx)
        strayTx
    -- the controller returns its own request after the deadline and, in the same transaction, burns the
    -- attestation its booking left in its change: the return composed with the burn
    attestationHeld <- heldAttestation env (ownerParty env) second
    returnTxId <- retryExpired "registration return composed with the burn of its attestation" $ do
        -- the interval is planned here, after the controls above, as late as the build allows
        -- a return: the same lower-bound term, no cap on the width
        burnValidity <- tipValidity env "registration return, with the burn"
        unless (lowerPosixMs burnValidity >= deadline) $
            fail "the return interval does not start at the deadline"
        submitTwoPassBy
            (ownerParty env)
            env
            "registration return composed with the burn of its attestation"
            (buildReturnBurningTx env (ownerParty env) second burnValidity (envOwner env) [attestationHeld])
    refunded <-
        pollOutput
            (envProvider env)
            returnTxId
            [0]
            ( \out ->
                out ^. addrTxOutL == envOwner env
                    && unCoin (out ^. coinTxOutL)
                        == expectedRequestLovelace env - minimumTip (registryParameters (envTerms env))
            )
    unless (isJust refunded) $
        fail "the return did not pay the refund address everything but the tip"
    -- the node is asked, and answers, and the wallet holds none of the attestation: a failed query fails the journey
    requireNoneHeld
        "the attestation of the returned booking, after its burn"
        ( fmap (map snd) $
            withinSecs 30 "query the wallet after the return" $
                queryUTxOs (envProvider env) (partyAddr (ownerParty env))
        )
        (Tx.attestationPolicyId (deploymentOf env))
        (Tx.attestationName (deploymentOf env) 0 (bookingRecord second))
    duplicateRegistrationJourney env (checkpointUtxo checkpoint) key other

{- | A second registration of a registered AID cannot be folded. A new identity
is booked twice and the registry, which holds one key, is the state both folds
are built against. The second fold is accepted by the scripts when built; the
first is submitted and lands, delivering the booking's initial state although
the fold came later; the second, submitted after that, is refused by the ledger
because the registry state output it spends is consumed; and a fold of the same
booking built afterwards is refused by the builder. No refusal touches a
checkpoint or the registry's root.
-}
duplicateRegistrationJourney ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    ByteString ->
    InceptionExport ->
    IO ()
duplicateRegistrationJourney env (heldIn, heldOut) heldKey fixture = do
    let newKey = checkpointKey env fixture
        secondParty = ownerParty env
        planFor booking party registered state validity =
            FoldRequest
                { foldBooking = booking
                , foldRegistered = registered
                , foldTerminated = []
                , foldState = state
                , foldValidity = validity
                , foldParty = party
                }
    firstBooking <- bookRegistration env fixture
    secondBooking <- bookRegistration env fixture
    preFold <- currentState env
    let secondPlan = planFor secondBooking secondParty
        secondFold registered state validity = buildFoldTx env (secondPlan registered state validity)
    -- the second fold, built against the registry as it stands, is accepted by the scripts
    (built, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, built before the first lands"
    (beforeTx, beforePurposes) <- secondFold [heldKey] (Just preFold) built Map.empty
    beforeObserved <-
        withinSecs 120 "second fold, built before the first lands: evaluate" $
            evaluateTx (envProvider env) (addKeyWitness (partyKey secondParty) beforeTx)
    beforeUnits <-
        requireExactAllRight "second fold, built before the first lands" beforePurposes beforeObserved
    -- the first fold comes strictly after its booking: the chain must have passed the booking's upper bound before the fold is planned
    awaitTipPast env "first fold" (upperSlot (bookingValidity firstBooking))
    -- the first fold, for a new key, lands
    (firstTxId, firstValidity) <- retryExpired "first fold" $ do
        (validity, plannedAt) <- wideValidity env (Just (requestProcessDeadline (bookingRecord firstBooking))) "first fold"
        txId <-
            submissionId
                <$> submitTwoPassPlanned
                    (Just plannedAt)
                    folderParty
                    env
                    "first fold"
                    (buildFoldTx env (planFor firstBooking folderParty [heldKey] Nothing validity))
        pure (txId, validity)
    (deliveredIn, deliveredOut) <-
        pollOutput (envProvider env) firstTxId [0] (holdsRegistrationToken env fixture)
            >>= requireJust "the delivered checkpoint of the first fold did not settle"
    dbg ("registration fold transaction " <> show firstTxId <> " (new key)")
    unless (extractDatum deliveredOut == Just (V2 (registeredFacts env fixture (bookingValidity firstBooking)))) $
        fail "the delivered checkpoint does not carry the booking's initial state"
    unless (upperPosixMs (bookingValidity firstBooking) < lowerPosixMs firstValidity) $
        fail "the first fold did not come after its booking"
    (_, stateAfter) <- currentState env
    let rootAfter = stateDatumData (registryRoot [heldKey, newKey])
        unchangedAfter what = do
            -- both checkpoints and the registry's root are as the first fold left them
            held <-
                withinSecs 30 "query the checkpoints" $
                    queryUTxOByTxIn (envProvider env) (Set.fromList [heldIn, deliveredIn])
            unless
                ( Map.lookup heldIn held == Just heldOut
                    && Map.lookup deliveredIn held == Just deliveredOut
                )
                $ fail ("a checkpoint changed after " <> what)
            (_, stateNow) <- currentState env
            unless (rawInlineData stateNow == Just rootAfter) $
                fail ("the registry's root changed after " <> what)
    unless (rawInlineData stateAfter == Just rootAfter) $
        fail "the registry's root is not the root of its two keys"
    -- the second fold, built against the state the first consumed, is refused by the ledger
    retryExpired "second fold against a consumed state" $ do
        -- a fold: capped by its booking's process deadline
        (retry, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, submitted after the first landed"
        (retryTx, _) <-
            secondFold [heldKey] (Just preFold) retry (Map.map deterministicMargin beforeUnits)
        refused <-
            withinSecs 60 "submit the second fold" $
                submitTx (envSubmitter env) (addKeyWitness (partyKey secondParty) retryTx)
        case refused of
            Submitted _ -> fail "the ledger accepted a second fold against a consumed registry state"
            Rejected reason -> do
                refuseExpiryBeside (consumedInputAlone (show (fst preFold)) (fromIntegral (spendingIndex (fst preFold) (retryTx ^. bodyTxL . inputsTxBodyL)))) "the second fold" reason
                dbg ("second fold refused: " <> oneLine (B8.unpack reason))
                unless
                    ( consumedInputAlone
                        (show (fst preFold))
                        (fromIntegral (spendingIndex (fst preFold) (retryTx ^. bodyTxL . inputsTxBodyL)))
                        (B8.unpack reason)
                    )
                    $ fail "the second fold was refused, but not for the consumed registry state alone"
    unchangedAfter "the ledger's refusal of the second fold"
    -- the second fold built honestly now is refused by the builder
    -- a fold: capped by its booking's process deadline
    (now, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, built after the first landed"
    asBuilt <- try (secondFold [heldKey, newKey] Nothing now Map.empty)
    case asBuilt of
        Left (KeyAlreadyRegistered refusedKey)
            | refusedKey == newKey -> pure ()
        Left refusal -> fail ("the builder refused for another reason: " <> show refusal)
        Right _ -> fail "the builder built a fold for a registered key"
    unchangedAfter "the builder's refusal of a registered key"
    staleList <- try (secondFold [heldKey] Nothing now Map.empty)
    case staleList of
        Left KeysAreNotTheRegistry -> pure ()
        Left refusal -> fail ("the builder refused for another reason: " <> show refusal)
        Right _ -> fail "the builder trusted keys that are not the registry"
    unchangedAfter "the builder's refusal of keys that are not the registry"

{- | Wait until the start of the ledger tip's slot is at or after an instant,
which may be farther away than the node's forecast reaches.
-}
awaitChainTime :: CheckpointEnv -> String -> Integer -> IO ()
awaitChainTime env label instant = go (pollAttempts * 8)
  where
    go remaining
        | remaining <= 0 = fail (label <> ": the chain did not reach " <> show instant)
        | otherwise = do
            snapshot <-
                withinSecs 30 (label <> ": query the tip") $
                    queryLedgerSnapshot (envProvider env)
            now <- slotStartPosixMs env (ledgerTipSlot snapshot)
            if now >= instant
                then pure ()
                else threadDelay 1_000_000 >> go (remaining - 1 :: Int)

-- | The key a registration fixture registers: the AID's qualified text.
checkpointKey :: CheckpointEnv -> InceptionExport -> ByteString
checkpointKey env fixture =
    case registeredFacts env fixture (ValidityPlan (SlotNo 0) (SlotNo 0) 0 0) of
        Live{lvAid} -> lvAid
        TerminationPending{} -> error "checkpointKey: a fixture is live"

-- | Book a registration, mint its proof, and fold it with the other party.
productionRegisterScenarioUsingReferences ::
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    InceptionExport ->
    IO (CheckpointInput, (TxIn, TxOut ConwayEra))
productionRegisterScenarioUsingReferences env references fixture = do
    checkpointRef <- requireJust "checkpoint_register reference is absent" (listToMaybe references)
    booking <- bookRegistration env fixture
    (foldTxId, validity) <- foldRegistration env folderParty booking
    let facts = registeredFacts env fixture (bookingValidity booking)
    delivered <-
        pollOutput
            (envProvider env)
            foldTxId
            [0]
            (holdsRegistrationToken env fixture)
            >>= requireJust "the delivered checkpoint did not settle"
    dbg ("registration fold transaction " <> show foldTxId)
    dbg ("fold validity " <> show validity)
    pure
        ( CheckpointInput
            { checkpointUtxo = delivered
            , checkpointDatum = inceptionDatum fixture
            , checkpointFacts = facts
            }
        , checkpointRef
        )

-- ---------------------------------------------------------
-- The termination of a convicted identity
-- ---------------------------------------------------------

{- | A termination request: the output a booking placed at the application
address, and the key it terminates.
-}
data TerminationRequest = TerminationRequest
    { trOutput :: !(TxIn, TxOut ConwayEra)
    , trKey :: !ByteString
    }

-- | The lovelace a termination request holds: its carrier and the registry's minimum tip.
terminationRequestLovelace :: CheckpointEnv -> Integer
terminationRequestLovelace env =
    registryTerminationCarrier (envTerms env)
        + minimumTip (registryParameters (envTerms env))

-- | The approval token of the termination of a key.
terminationApprovalOf :: CheckpointEnv -> ByteString -> ByteString
terminationApprovalOf env = terminationApprovalName (registryIdentity env)

{- | The keys of the pending outputs of convicted checkpoints at the checkpoint
validator, read from the chain: the outputs whose datum is a pending termination.
-}
pendingKeys :: CheckpointEnv -> IO [ByteString]
pendingKeys env = do
    outputs <-
        withinSecs 30 "query the checkpoint validator's outputs" $
            queryUTxOs (envProvider env) (roleAddress env Active)
    pure
        [ tpAid pendingFacts
        | (_, out) <- outputs
        , Just (V2 pendingFacts@TerminationPending{}) <- [extractDatum out]
        ]

{- | The booking transaction of a termination: anyone spends the pending output
of a convicted checkpoint, mints the termination approval and places the
request. The booker signs nothing but the spend of their own fee input. The
mint is the given approval name, which a control changes to a name the
checkpoint validator and the application refuse.
-}
bookTerminationTx ::
    CheckpointEnv ->
    Party ->
    [(TxIn, TxOut ConwayEra)] ->
    (TxIn, TxOut ConwayEra) ->
    ByteString ->
    Maybe ByteString ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
bookTerminationTx env party references (pendingIn, pendingOut) key approvalOverride budgets = do
    let label = "termination booking"
        approval = fromMaybe (terminationApprovalOf env key) approvalOverride
        active = activeTokenName (registryIdentity env) key
        minted = tokenValue (applicationPolicy env) approval 1
        held = terminationRequestLovelace env
        requestOut =
            mkBasicTxOut
                (applicationAddress env)
                ( MaryValue
                    (Coin held)
                    (tokenValue (statePolicyId env) active 1 <> minted)
                )
        pendingCoin = unCoin (pendingOut ^. coinTxOutL)
    checkpointRef <- requireJust "checkpoint_register reference is absent" (listToMaybe references)
    applicationRef <- applicationReferenceOf env
    configuration <- configurationOf env
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query wallet") $
            queryUTxOs (envProvider env) (partyAddr party)
    (feeUtxo, collateral) <- pickDisjoint wallet []
    let (feeIn, feeOut) = feeUtxo
        changeOut =
            mkBasicTxOut
                (partyAddr party)
                (inject (Coin (unCoin (feeOut ^. coinTxOutL) + pendingCoin - held - simpleFee)))
        inputs = Set.fromList [pendingIn, feeIn]
        purposes =
            [
                ( ConwaySpending (AsIx (spendingIndex pendingIn inputs))
                , releaseSpendRedeemerData
                , scriptExUnits
                )
            ,
                ( ConwayMinting (AsIx 0)
                , List
                    [ actionData
                        ( BookTermination
                            (outputReferenceOf pendingIn)
                            0
                            (registryIdentity env)
                            key
                        )
                    ]
                , scriptExUnits
                )
            ]
        redeemers = redeemerMap budgets purposes
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ inputs
                & outputsTxBodyL .~ StrictSeq.fromList [requestOut, changeOut]
                & feeTxBodyL .~ Coin simpleFee
                & mintTxBodyL .~ minted
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL
                    .~ Set.fromList [fst configuration, fst applicationRef, fst checkpointRef]
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
    pure
        ( mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
        , Set.fromList [purpose | (purpose, _, _) <- purposes]
        )

{- | Book the termination of a key from the chain's pending output of it: the
builder asks for the pending outputs first and refuses a key with none.
-}
bookTermination ::
    CheckpointEnv ->
    Party ->
    [(TxIn, TxOut ConwayEra)] ->
    ByteString ->
    IO TerminationRequest
bookTermination env party references key = do
    let label = "termination booking"
    keys <- pendingKeys env
    mapM_ throwIO (bookingRefusal keys key)
    pending <- pendingOutputOf env key
    txId <-
        submitTwoPassBy party env label (bookTerminationTx env party references pending key Nothing)
    dbg ("termination booking transaction " <> show txId)
    booked <-
        pollOutput
            (envProvider env)
            txId
            [0]
            (hasAsset (applicationPolicy env) (terminationApprovalOf env key))
            >>= requireJust (label <> ": the termination request did not settle")
    pure TerminationRequest{trOutput = booked, trKey = key}

-- | The pending output the chain holds for a key.
pendingOutputOf :: CheckpointEnv -> ByteString -> IO (TxIn, TxOut ConwayEra)
pendingOutputOf env key = do
    outputs <-
        withinSecs 30 "query the checkpoint validator's outputs" $
            queryUTxOs (envProvider env) (roleAddress env Active)
    case [ found
         | found@(_, out) <- outputs
         , Just (V2 TerminationPending{tpAid}) <- [extractDatum out]
         , tpAid == key
         ] of
        [found] -> pure found
        _ -> fail "the chain does not hold exactly one pending output of the key"

{- | The terminating fold of a termination request by a party: the registry's
state script marks the key terminal, the application burns the approval, the
registry burns the key's active token, and the treasury receives the request
less the tip. The proof is the registry's for the key being terminated, which
the registry holds as active.
-}
data TerminationFoldPlan = TerminationFoldPlan
    { tfRequest :: !TerminationRequest
    , tfActive :: ![ByteString]
    -- ^ the keys the registry holds as active, the terminated key among them
    , tfTerminated :: ![ByteString]
    -- ^ the keys the registry holds as terminal
    , tfState :: !(Maybe (TxIn, TxOut ConwayEra))
    , tfParty :: !Party
    }

buildTerminationFoldTx ::
    CheckpointEnv ->
    TerminationFoldPlan ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildTerminationFoldTx env plan budgets = do
    let label = "termination fold"
        TerminationRequest{trOutput = (requestIn, requestOut), trKey = key} = tfRequest plan
        party = tfParty plan
        active = activeTokenName (registryIdentity env) key
        approval = terminationApprovalOf env key
        tip = minimumTip (registryParameters (envTerms env))
        donation = unCoin (requestOut ^. coinTxOutL) - tip
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query wallet") $
            queryUTxOs (envProvider env) (partyAddr party)
    stateUtxo <- maybe (currentState env) pure (tfState plan)
    when (rawInlineData (snd stateUtxo) /= Just (stateDatumData (registryRootOf (tfActive plan) (tfTerminated plan)))) $
        throwIO KeysAreNotTheRegistry
    (feeUtxo, collateral) <- pickDisjoint wallet []
    applicationRef <- applicationReferenceOf env
    stateRef <- stateReferenceOf env
    configuration <- configurationOf env
    let (stateIn, stateOutBefore) = stateUtxo
        (feeIn, feeOut) = feeUtxo
        (proofSteps, newRoot) = terminationProof (tfActive plan) (tfTerminated plan) key
        minted =
            tokenValue (applicationPolicy env) approval (-1)
                <> tokenValue (statePolicyId env) active (-1)
        stateOut =
            mkBasicTxOut
                (stateAddress env)
                ( MaryValue
                    (stateOutBefore ^. coinTxOutL)
                    (tokenValue (statePolicyId env) (stateTokenName (registrySeed env)) 1)
                )
                & datumTxOutL .~ mkInlineDatum (stateDatumData newRoot)
        changeCoin =
            unCoin (requestOut ^. coinTxOutL)
                + unCoin (feeOut ^. coinTxOutL)
                - donation
                - foldFee
        changeOut = mkBasicTxOut (partyAddr party) (inject (Coin changeCoin))
        inputs = Set.fromList [requestIn, stateIn, feeIn]
        mintIx policy = fromIntegral (mintingIndex policy minted)
        purposes =
            [
                ( ConwaySpending (AsIx (spendingIndex requestIn inputs))
                , spendActionData (FoldTermination (registryIdentity env) key)
                , scriptExUnits
                )
            ,
                ( ConwaySpending (AsIx (spendingIndex stateIn inputs))
                , stateSpendData
                    (registrySeed env)
                    [Terminate (outputReferenceOf requestIn) key proofSteps]
                , scriptExUnits
                )
            , (ConwayMinting (AsIx (mintIx (applicationPolicy env))), List [], scriptExUnits)
            , (ConwayMinting (AsIx (mintIx (statePolicyId env))), stateMintData Folded, scriptExUnits)
            ]
        redeemers = redeemerMap budgets purposes
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ inputs
                & outputsTxBodyL .~ StrictSeq.fromList [stateOut, changeOut]
                & feeTxBodyL .~ Coin foldFee
                & mintTxBodyL .~ minted
                & treasuryDonationTxBodyL .~ Coin donation
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL
                    .~ Set.fromList [fst configuration, fst applicationRef, fst stateRef]
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
    pure
        ( mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
        , Set.fromList [purpose | (purpose, _, _) <- purposes]
        )

{- | The root of a registry holding the given active keys and the given terminal
keys, and the proof of a present key with the root after it is marked terminal.
Nothing is computed for a key that is not present as active.
-}
terminationProof :: [ByteString] -> [ByteString] -> ByteString -> ([PLC.Data], ByteString)
terminationProof active terminated key =
    ( map asPlcData (prove treeBefore key)
    , Registry.rootOf treeAfter
    )
  where
    leaves marked =
        [(held, if held == marked then terminalLeaf else activeLeaf) | held <- active]
            <> [(held, terminalLeaf) | held <- terminated]
    treeBefore = Registry.build ([(held, activeLeaf) | held <- active] <> [(held, terminalLeaf) | held <- terminated])
    treeAfter = Registry.build (leaves key)

{- | A transaction that spends the pending output of a convicted checkpoint with
the checkpoint validator's release and mints nothing: the control of a release
without an approval.
-}
releaseWithoutApprovalTx ::
    CheckpointEnv ->
    Party ->
    [(TxIn, TxOut ConwayEra)] ->
    (TxIn, TxOut ConwayEra) ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
releaseWithoutApprovalTx env party references (pendingIn, pendingOut) budgets = do
    let label = "release without an approval"
    checkpointRef <- requireJust "checkpoint_register reference is absent" (listToMaybe references)
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query wallet") $
            queryUTxOs (envProvider env) (partyAddr party)
    (feeUtxo, collateral) <- pickDisjoint wallet []
    let (feeIn, feeOut) = feeUtxo
        MaryValue _ pendingAssets = pendingOut ^. valueTxOutL
        takenOut =
            mkBasicTxOut
                (partyAddr party)
                ( MaryValue
                    ( Coin
                        ( unCoin (feeOut ^. coinTxOutL)
                            + unCoin (pendingOut ^. coinTxOutL)
                            - simpleFee
                        )
                    )
                    pendingAssets
                )
        inputs = Set.fromList [pendingIn, feeIn]
        purposes =
            [
                ( ConwaySpending (AsIx (spendingIndex pendingIn inputs))
                , releaseSpendRedeemerData
                , scriptExUnits
                )
            ]
        redeemers = redeemerMap budgets purposes
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ inputs
                & outputsTxBodyL .~ StrictSeq.fromList [takenOut]
                & feeTxBodyL .~ Coin simpleFee
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL .~ Set.fromList [fst checkpointRef]
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
    pure
        ( mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
        , Set.fromList [purpose | (purpose, _, _) <- purposes]
        )

{- | A transaction that burns the approval of a termination request while
spending the request with the return's redeemer, not the terminating fold's:
the control of a burn without the fold.
-}
burnWithoutFoldTx ::
    CheckpointEnv ->
    Party ->
    TerminationRequest ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
burnWithoutFoldTx env party request budgets = do
    let label = "burn without the fold"
        TerminationRequest{trOutput = (requestIn, requestOut), trKey = key} = request
        burned = tokenValue (applicationPolicy env) (terminationApprovalOf env key) (-1)
        active = tokenValue (statePolicyId env) (activeTokenName (registryIdentity env) key) 1
    applicationRef <- applicationReferenceOf env
    params <-
        withinSecs 30 (label <> ": query parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query wallet") $
            queryUTxOs (envProvider env) (partyAddr party)
    (feeUtxo, collateral) <- pickDisjoint wallet []
    let (feeIn, feeOut) = feeUtxo
        takenOut =
            mkBasicTxOut
                (partyAddr party)
                ( MaryValue
                    ( Coin
                        ( unCoin (feeOut ^. coinTxOutL)
                            + unCoin (requestOut ^. coinTxOutL)
                            - simpleFee
                        )
                    )
                    active
                )
        inputs = Set.fromList [requestIn, feeIn]
        purposes =
            [
                ( ConwaySpending (AsIx (spendingIndex requestIn inputs))
                , spendActionData ReturnRegistration
                , scriptExUnits
                )
            , (ConwayMinting (AsIx 0), List [], scriptExUnits)
            ]
        redeemers = redeemerMap budgets purposes
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ inputs
                & outputsTxBodyL .~ StrictSeq.fromList [takenOut]
                & feeTxBodyL .~ Coin simpleFee
                & mintTxBodyL .~ burned
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL .~ Set.fromList [fst applicationRef]
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
    pure
        ( mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
        , Set.fromList [purpose | (purpose, _, _) <- purposes]
        )

{- | Whether the node's evaluation of a transaction fails in exactly the scripts
of the given purposes and runs every other script to success: the refusal of
exactly those scripts, not a setup failure and not a further one.
-}
refusedExactlyAt ::
    CheckpointEnv ->
    String ->
    Party ->
    [ConwayPlutusPurpose AsIx ConwayEra] ->
    ConwayTx ->
    IO ()
refusedExactlyAt env label party expected tx = do
    observed <-
        withinSecs 120 (label <> ": evaluate") $
            evaluateTx (envProvider env) (addKeyWitness (partyKey party) tx)
    let failing = Set.fromList [purpose | (purpose, Left _) <- Map.toList observed]
        passing = Set.fromList [purpose | (purpose, Right _) <- Map.toList observed]
        wanted = Set.fromList expected
    unless (failing == wanted) $
        fail
            ( label
                <> ": the scripts that refused are "
                <> show (Set.toList failing)
                <> ", expected "
                <> show expected
            )
    unless (Set.null (passing `Set.intersection` wanted)) $
        fail (label <> ": an expected refusal also passed")
    dbg (label <> ": refused by exactly " <> show expected)
    submitted <-
        withinSecs 60 (label <> ": submit") $
            submitTx (envSubmitter env) (addKeyWitness (partyKey party) tx)
    case submitted of
        Submitted _ -> fail (label <> ": the ledger accepted a transaction that must be refused")
        Rejected reason -> do
            refuseExpiry label reason
            dbg (label <> ": rejected by the ledger: " <> oneLine (B8.unpack reason))
            when (any (`isInfixOf` B8.unpack reason) ["BadInputsUTxO", "ExUnitsTooBigUTxO", "ValueNotConservedUTxO", "FeeTooSmallUTxO"]) $
                fail (label <> ": the ledger refused it for a reason other than the scripts")

{- | The budgets a control declares: each purpose a modest share of the transaction
maximum, so that the transaction is not refused for declaring too much.
-}
modestBudgets :: Set.Set (ConwayPlutusPurpose AsIx ConwayEra) -> Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits
modestBudgets = Map.fromSet (const (ExUnits 2_000_000 1_500_000_000))

-- | What a refusal must leave untouched: the registry's root, and what sits at the validators.
data ChainShot = ChainShot
    { shotRoot :: !(Maybe PLC.Data)
    , shotCheckpoints :: ![TxIn]
    , shotApplication :: ![TxIn]
    }
    deriving stock (Eq, Show)

chainShot :: CheckpointEnv -> IO ChainShot
chainShot env = do
    (_, state) <- currentState env
    checkpoints <-
        withinSecs 30 "query the checkpoint validator" $
            queryUTxOs (envProvider env) (roleAddress env Active)
    application <-
        withinSecs 30 "query the application" $
            queryUTxOs (envProvider env) (applicationAddress env)
    pure
        ChainShot
            { shotRoot = rawInlineData state
            , shotCheckpoints = sort (map fst checkpoints)
            , shotApplication = sort (map fst application)
            }

{- | The journey of a convicted identity's termination. A registered identity is
convicted. Controls are built, evaluated and refused by exactly the scripts
that judge the clause each one violates. A third party books the termination
and an honest second booking of the same pending output, built before the first
landed, is refused by the ledger as a consumed input alone. Another party folds
the request; the registry, the validators' outputs and the treasury donation
are read back from the chain. A booking of the terminated key is refused by the
builder, a registration of it is booked and cannot be folded, and is returned
after its deadline. The observer is handed the standing checkpoint before the
conviction, the pending output the conviction left, and the terminal state.
-}
terminationJourney :: CheckpointEnv -> Observer -> IO ()
terminationJourney env observe = do
    fixture <- loadConvictStoryFixture
    references <- deployRegisterReferences env
    checkpointRef <- requireJust "checkpoint reference is absent" (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <-
        requireJust
            "observer_enforcement reference was not deployed during setup"
            (envEnforcementReference env)
    let convictor = beneficiaryPkh storyConvictor
        booker = folderParty
        folder = terminationFolderParty
        regFixture = rsRegistration (fsFirstRotation fixture)
    active <-
        prepareConvictActive env references checkpointRef advanceRef "TERMINATION" fixture
    observe Standing (Just active)
    convictPlan <-
        prepareLiveEntitlement
            env
            active
            (fsConflictEvidence fixture)
            convictor
            (commitmentNonce "350-termination")
    convictTxId <-
        submitTwoPassConvict
            env
            "termination: Convict"
            checkpointRef
            enforcementRef
            active
            convictor
            convictPlan
    assertConvictSettlement env "TERMINATION" active convictor convictTxId
    let pendingIn = TxIn convictTxId (TxIx 2)
    pending@(_, pendingOut) <-
        withinSecs 30 "query the pending output" (queryUTxOByTxIn (envProvider env) (Set.singleton pendingIn))
            >>= maybe (fail "the pending output is absent") (pure . (,) pendingIn) . Map.lookup pendingIn
    dbg ("pending output " <> show pendingIn)
    pendingFacts <- case extractDatum pendingOut of
        Just (V2 facts@TerminationPending{}) -> pure facts
        _ -> fail "the conviction did not leave a pending termination"
    let key = tpAid pendingFacts
    unless (key == checkpointKey env regFixture) $
        fail "the pending termination is not of the identity that was registered"
    observe
        Pending
        ( Just
            CheckpointInput
                { checkpointUtxo = pending
                , checkpointDatum = checkpointDatum active
                , checkpointFacts = pendingFacts
                }
        )
    let approval = terminationApprovalOf env key
        activeName = activeTokenName (registryIdentity env) key
        rootBefore = stateDatumData (registryRootOf [key] [])
    (_, stateOutBefore) <- currentState env
    unless (rawInlineData stateOutBefore == Just rootBefore) $
        fail "the registry's root is not the root of the one registered key"
    shotBefore <- chainShot env

    -- controls, each honestly built and refused by exactly the scripts of its clause
    (_, releasePurposes) <- releaseWithoutApprovalTx env booker references pending Map.empty
    (releaseTx, _) <-
        releaseWithoutApprovalTx env booker references pending (modestBudgets releasePurposes)
    refusedExactlyAt
        env
        "a release without an approval"
        booker
        [ConwaySpending (AsIx (spendingIndex pendingIn (releaseTx ^. bodyTxL . inputsTxBodyL)))]
        releaseTx
    let anotherApproval = Just (terminationApprovalOf env (key <> "-another"))
    (_, otherPurposes) <-
        bookTerminationTx env booker references pending key anotherApproval Map.empty
    (otherTx, _) <-
        bookTerminationTx env booker references pending key anotherApproval (modestBudgets otherPurposes)
    refusedExactlyAt
        env
        "a booking that mints the approval of another key"
        booker
        [ ConwaySpending (AsIx (spendingIndex pendingIn (otherTx ^. bodyTxL . inputsTxBodyL)))
        , ConwayMinting (AsIx 0)
        ]
        otherTx
    unchangedSince env "the controls of the booking" shotBefore

    -- the honest race: a second booking, built before the first lands
    (raceDiscovery, racePurposes) <-
        bookTerminationTx env folder references pending key Nothing Map.empty
    raceObserved <-
        withinSecs 120 "second booking, built before the first lands: evaluate" $
            evaluateTx (envProvider env) (addKeyWitness (partyKey folder) raceDiscovery)
    raceUnits <-
        requireExactAllRight "second booking, built before the first lands" racePurposes raceObserved
    (raceTx, _) <-
        bookTerminationTx env folder references pending key Nothing (Map.map deterministicMargin raceUnits)

    -- the booking by a third party lands, with its own fee only
    request <- bookTermination env booker references key
    let (requestIn, requestOut) = trOutput request
    unless (requestOut ^. addrTxOutL == applicationAddress env) $
        fail "the termination request is not at the application address"
    unless (requestOut ^. datumTxOutL == Ledger.NoDatum) $
        fail "the termination request carries a datum"
    unless (unCoin (requestOut ^. coinTxOutL) == terminationRequestLovelace env) $
        fail "the termination request does not hold the carrier and the tip"
    unless (hasAsset (statePolicyId env) activeName requestOut && hasAsset (applicationPolicy env) approval requestOut) $
        fail "the termination request does not hold the active token and the approval"
    pendingGone <-
        withinSecs 30 "query the pending output" $
            queryUTxOByTxIn (envProvider env) (Set.singleton pendingIn)
    unless (Map.null pendingGone) $
        fail "the pending output is still unspent after its booking"
    let shotBooked =
            ChainShot
                (shotRoot shotBefore)
                (filter (/= pendingIn) (shotCheckpoints shotBefore))
                (sort (requestIn : shotApplication shotBefore))
    afterBooking <- chainShot env
    unless (afterBooking == shotBooked) $
        fail "the booking changed more than the pending output and the request"

    -- the second booking is refused: by the builder, and by the ledger as a consumed input
    secondBuilder <- try (bookTermination env folder references key)
    case secondBuilder of
        Left (NoPendingOutput refused) | refused == key -> pure ()
        Left other -> fail ("the builder refused for another reason: " <> show other)
        Right _ -> fail "the builder booked a termination twice"
    raceResult <-
        withinSecs 60 "submit the second booking" $
            submitTx (envSubmitter env) (addKeyWitness (partyKey folder) raceTx)
    case raceResult of
        Submitted _ -> fail "the ledger accepted a second booking of a consumed pending output"
        Rejected reason -> do
            refuseExpiryBeside (consumedInputAlone (show pendingIn) (fromIntegral (spendingIndex pendingIn (raceTx ^. bodyTxL . inputsTxBodyL)))) "the second booking" reason
            dbg ("second booking refused: " <> oneLine (B8.unpack reason))
            unless
                ( consumedInputAlone
                    (show pendingIn)
                    (fromIntegral (spendingIndex pendingIn (raceTx ^. bodyTxL . inputsTxBodyL)))
                    (B8.unpack reason)
                )
                $ fail "the second booking was refused, but not for the consumed pending output alone"
    unchangedSince env "the second booking's refusals" afterBooking

    -- a burn of the approval without the terminating fold is refused by the request's spend alone
    (_, burnPurposes) <- burnWithoutFoldTx env folder request Map.empty
    (burnTx, _) <- burnWithoutFoldTx env folder request (modestBudgets burnPurposes)
    refusedExactlyAt
        env
        "a burn without the terminating fold"
        folder
        [ConwaySpending (AsIx (spendingIndex requestIn (burnTx ^. bodyTxL . inputsTxBodyL)))]
        burnTx
    unchangedSince env "the burn without the fold" afterBooking

    -- the terminating fold, by another party
    folderCoinBefore <- walletCoin env folder
    foldTxId <-
        submitTwoPassBy
            folder
            env
            "termination fold"
            ( buildTerminationFoldTx
                env
                TerminationFoldPlan
                    { tfRequest = request
                    , tfActive = [key]
                    , tfTerminated = []
                    , tfState = Nothing
                    , tfParty = folder
                    }
            )
    dbg ("termination fold transaction " <> show foldTxId)
    terminalReadback env key request foldTxId booker folder folderCoinBefore
    observe Terminated Nothing
    terminalKeyJourney env references regFixture key

-- | The coin of a party's wallet.
walletCoin :: CheckpointEnv -> Party -> IO Integer
walletCoin env party = do
    wallet <-
        withinSecs 30 "query the wallet" $
            queryUTxOs (envProvider env) (partyAddr party)
    pure (sum [unCoin (out ^. coinTxOutL) | (_, out) <- wallet])

-- | The chain is as a shot left it.
unchangedSince :: CheckpointEnv -> String -> ChainShot -> IO ()
unchangedSince env what before = do
    now <- chainShot env
    unless (now == before) $
        fail ("the chain changed after " <> what)

{- | What the terminating fold left, read from the chain: the registry's root is
the tree with the key's terminal leaf, no unspent output holds the key's active
token, the approval is gone, the treasury received the request less the tip and
the folder kept the tip.
-}
terminalReadback ::
    CheckpointEnv ->
    ByteString ->
    TerminationRequest ->
    TxId ->
    Party ->
    Party ->
    Integer ->
    IO ()
terminalReadback env key request foldTxId booker folder folderCoinBefore = do
    let (requestIn, requestOut) = trOutput request
        tip = minimumTip (registryParameters (envTerms env))
        activeName = activeTokenName (registryIdentity env) key
        approval = terminationApprovalOf env key
    settled <-
        pollOutput
            (envProvider env)
            foldTxId
            [0]
            (\out -> rawInlineData out == Just (stateDatumData (registryRootOf [] [key])))
    unless (isJust settled) $
        fail "the registry's root is not the tree with the key's terminal leaf"
    mapM_
        ( \(what, address) -> do
            outputs <-
                withinSecs 30 ("query " <> what) $
                    queryUTxOs (envProvider env) address
            when (any (hasAsset (statePolicyId env) activeName . snd) outputs) $
                fail ("an unspent output at " <> what <> " holds the key's active token")
            when (any (hasAsset (applicationPolicy env) approval . snd) outputs) $
                fail ("an unspent output at " <> what <> " holds the termination approval")
        )
        [ ("the checkpoint validator", roleAddress env Active)
        , ("the application", applicationAddress env)
        , ("the state script", stateAddress env)
        , ("the booker", partyAddr booker)
        , ("the folder", partyAddr folder)
        , ("the owner", envOwner env)
        ]
    gone <-
        withinSecs 30 "query the request" $
            queryUTxOByTxIn (envProvider env) (Set.singleton requestIn)
    unless (Map.null gone) $ fail "the termination request is still unspent after its fold"
    folderCoinAfter <- walletCoin env folder
    -- the ledger conserves value: what the request held, less what the folder's
    -- wallet gained on the chain and the declared fee, is what went to the treasury
    let donation = unCoin (requestOut ^. coinTxOutL) - (folderCoinAfter - folderCoinBefore) - foldFee
    unless (donation == unCoin (requestOut ^. coinTxOutL) - tip) $
        fail "the treasury donation, derived from the chain, is not the request less the tip"
    unless (folderCoinAfter == folderCoinBefore + tip - foldFee) $
        fail "the folder did not keep exactly the tip beyond the fee"
    dbg ("terminal key read back from the chain: " <> show (key, foldTxId))

{- | After the key is terminal: a registration of it is booked (booking reads no
registry) and cannot be folded, the builder refusing it by name before anything
is computed, and the request is returned after its deadline, its refund address
paid everything but the tip; a termination booking of the key is refused by the
builder. The chain is as it was after each refusal.
-}
terminalKeyJourney ::
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    InceptionExport ->
    ByteString ->
    IO ()
terminalKeyJourney env references fixture key = do
    shot <- chainShot env
    again <- bookRegistration env fixture
    -- a fold: capped by its booking's process deadline
    (now, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord again))) "fold of a terminal key"
    refused <-
        try
            ( buildFoldTx
                env
                FoldRequest
                    { foldBooking = again
                    , foldRegistered = []
                    , foldTerminated = [key]
                    , foldState = Nothing
                    , foldValidity = now
                    , foldParty = folderParty
                    }
                Map.empty
            )
    case refused of
        Left (KeyIsTerminal named) | named == key -> pure ()
        Left other -> fail ("the builder refused for another reason: " <> show other)
        Right _ -> fail "the builder built a fold for a terminal key"
    bookedShot <- chainShot env
    unless (shotRoot bookedShot == shotRoot shot) $
        fail "the registry's root changed after the builder's refusal of a terminal key"
    termination <- try (bookTermination env folderParty references key)
    case termination of
        Left (NoPendingOutput named) | named == key -> pure ()
        Left other -> fail ("the builder refused for another reason: " <> show other)
        Right _ -> fail "the builder booked the termination of a terminal key"
    afterTermination <- chainShot env
    unless (afterTermination == bookedShot) $
        fail "the chain changed after the builder's refusal of a termination booking"
    let deadline = requestProcessDeadline (bookingRecord again)
    awaitChainTime env "terminal key request deadline" deadline
    returnTxId <- retryExpired "return of a terminal key's registration" $ do
        -- a return: its term is a lower bound at or after the process deadline, which does not cap the width
        returnValidity <- tipValidity env "return of a terminal key's registration"
        submitTwoPassBy
            folderParty
            env
            "return of a terminal key's registration"
            (buildReturnTx env folderParty again returnValidity (envOwner env))
    refunded <-
        pollOutput
            (envProvider env)
            returnTxId
            [0]
            ( \out ->
                out ^. addrTxOutL == envOwner env
                    && unCoin (out ^. coinTxOutL)
                        == expectedRequestLovelace env - minimumTip (registryParameters (envTerms env))
            )
    unless (isJust refunded) $
        fail "the return did not pay the refund address everything but the tip"
    dbg ("return of a terminal key's registration " <> show returnTxId)
    finalShot <- chainShot env
    unless (shotRoot finalShot == shotRoot shot) $
        fail "the registry's root changed while a terminal key's registration was booked and returned"

-- ---------------------------------------------------------------------
-- The installed command creates the registry the library books into
-- ---------------------------------------------------------------------

-- | The devnet a deployment journey runs on: the hosted one, or one with preprod's timing.
data DeployTiming = HostedTiming | PreprodTiming
    deriving stock (Eq, Show)

{- | The terms the journey deploys with: the checkpoint journeys' (the devnet's own, with a booking width that holds their 170-slot window), and for preprod's timing a
booking width that holds the validity interval of its slow blocks.
-}
deployJourneyTerms :: DeployTiming -> RegistryTerms
deployJourneyTerms = \case
    HostedTiming -> checkpointJourneyTerms
    PreprodTiming ->
        devnetTerms
            { registryParameters = (registryParameters devnetTerms){bookingWidth = 70_000}
            }

-- | How many slots a validity interval of the journey spans.
deploySlots :: DeployTiming -> Integer
deploySlots = \case
    HostedTiming -> checkpointValiditySlots
    PreprodTiming -> 60

{- | A protocol-11 devnet whose wallet is split, with its socket and channels, and no
registry on it.
-}
stagedBareDevnet :: DeployTiming -> (FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnet timing = stagedBareDevnetWithin (if timing == PreprodTiming then 1_800 else 300)

{- | The same devnet, for a journey that has its own time: the seconds the whole journey may take, a
return waiting for the deadline of a request included.
-}
stagedBareDevnetWithin :: Int -> (FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnetWithin seconds action = stagedBareDevnetStarted seconds (const action)

-- | The same, for a journey that also wants the instant the node started, in POSIX milliseconds.
stagedBareDevnetStarted :: Int -> (Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnetStarted seconds action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    gDir <- genesisDir
    withinSecs seconds "deployment withDevnet+socket" $
        withCardanoNode gDir $
            \sock startMs -> do
                lsq <- newLSQChannel 16
                ltxs <- newLTxSChannel 16
                client <- async $ runNodeClient devnetMagic sock lsq ltxs
                ( do
                        enactPV11Transition lsq ltxs
                        let provider = mkN2CProvider lsq
                        assertPV11Enacted provider
                        assertLivePv11Boundary provider
                        prepareWallet provider (mkN2CSubmitter ltxs) genesisAddr
                        action startMs sock lsq ltxs
                    )
                    `finally` cancel client

{- | Singular's development chain, behind the Koios-shaped provider the registry commands read, in place of the node-clients devnet: its launcher is
the executable the variable @KERI_SINGULAR_DEVNET@ names, started at protocol 11 or at its default, and the journeys' own node channels attach to
its private probe socket, which is what they are given as their socket. The provider's settings are written beside that socket, so that
'providerArgsFor' names them for any command of the journey. The chain's genesis wallet is split as the journeys expect.
-}
stagedFacadeDevnetStarted :: Bool -> Int -> (Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedFacadeDevnetStarted protocolEleven seconds action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    launcher <-
        lookupEnv "KERI_SINGULAR_DEVNET" >>= maybe (fail "KERI_SINGULAR_DEVNET is not set: the launcher of Singular's development chain") pure
    inherited <- getEnvironment
    -- Singular's chain reads its genesis by the same variable the node client library's does: the one of the journeys is replaced for it
    singularGenesis <- lookupEnv "KERI_SINGULAR_GENESIS_DIR"
    scratch <- freshScratch "facade-devnet"
    let overridden = ["TMPDIR"] <> ["E2E_GENESIS_DIR" | Just _ <- [singularGenesis]]
        process =
            (Proc.proc launcher (if protocolEleven then ["--protocol-version", "11"] else []))
                { Proc.std_out = Proc.CreatePipe
                , Proc.env =
                    Just
                        ( [("TMPDIR", scratch)]
                            <> [("E2E_GENESIS_DIR", dir) | Just dir <- [singularGenesis]]
                            <> filter ((`notElem` overridden) . fst) inherited
                        )
                , Proc.cwd = Just scratch
                }
    withinSecs seconds "facade devnet" $
        Proc.withCreateProcess process $ \_ mout _ handle -> do
            out <- maybe (fail "facade devnet: no standard output") pure mout
            first <- withinSecs 600 "facade devnet settings" (hGetLine out)
            settings <- either fail pure (eitherDecodeStrict' (B8.pack first)) :: IO Value
            sock <- case settings of
                Object o | Just (String s) <- KeyMap.lookup "privateProbeSocket" o -> pure (Text.unpack s)
                _ -> fail ("facade devnet: no probe socket in its settings: " <> first)
            writeFile (takeDirectory sock </> "facade-settings.json") first
            lsq <- newLSQChannel 16
            ltxs <- newLTxSChannel 16
            client <- async $ runNodeClient devnetMagic sock lsq ltxs
            ( do
                    let provider = mkN2CProvider lsq
                    when protocolEleven (assertPV11Enacted provider)
                    assertChainTiming provider (singularGenesis <|> lookup "E2E_GENESIS_DIR" inherited)
                    prepareWallet provider (mkN2CSubmitter ltxs) genesisAddr
                    -- the genesis the chain runs on is the copy the launcher made and started: the journeys that evaluate locally read it, and the
                    -- instant it starts is the chain's own; the launcher names its run directory itself (a fresh name for each run), and the probe
                    -- socket it published lives in that directory
                    let runDirectory = takeDirectory sock
                    setEnv "E2E_GENESIS_DIR" runDirectory
                    started <- chainStartMs runDirectory
                    action started sock lsq ltxs
                )
                `finally` (cancel client >> Proc.terminateProcess handle >> maybe (unsetEnv "E2E_GENESIS_DIR") (setEnv "E2E_GENESIS_DIR") (lookup "E2E_GENESIS_DIR" inherited))

{- | A journey that measures time asks the chain it runs on to be the one it names (the variable is slot length in seconds and active-slot
coefficient, as @1:0.05@): the genesis the chain was given states both, and the chain forges: its tip slot advances
within a window, and no tip is later than the wall clock allows. A chain that was given another genesis, or forges nothing, stops the journey before anything is measured.
-}
assertChainTiming :: Provider IO -> Maybe FilePath -> IO ()
assertChainTiming provider genesisDirectory = do
    wanted <- lookupEnv "KERI_EXPECT_CHAIN_TIMING"
    forM_ wanted $ \spec -> do
        (slotLength, coefficient) <- case break (== ':') spec of
            (l, ':' : c) | [(l', "")] <- reads l, [(c', "")] <- reads c -> pure (l' :: Double, c' :: Double)
            _ -> fail ("KERI_EXPECT_CHAIN_TIMING is not <slot length>:<coefficient>: " <> spec)
        directory <- maybe (fail "the chain's genesis directory is not named") pure genesisDirectory
        genesis <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
        let stated key = case genesis of
                Object o | Just (Number n) <- KeyMap.lookup key o -> pure (realToFrac n :: Double)
                _ -> fail ("the genesis states no " <> show key)
        statedLength <- stated "slotLength"
        statedCoefficient <- stated "activeSlotsCoeff"
        unless (statedLength == slotLength && statedCoefficient == coefficient) $
            fail ("the chain's genesis states slot length " <> show statedLength <> " and active-slot coefficient " <> show statedCoefficient <> ", not " <> spec)
        -- the executing chain forges: its tip slot advances (a block of a later slot) twice within the window, and no tip slot is later than the
        -- wall clock allows at the slot length stated; a chain that forges nothing (the shared launcher does not, at this timing) stops here
        let tipSlot = do
                snapshot <- withinSecs 30 "chain tip" (queryLedgerSnapshot provider)
                let SlotNo n = ledgerTipSlot snapshot in pure (fromIntegral n :: Double)
            advances seen limit
                | limit <= (0 :: Int) = pure seen
                | otherwise = do
                    now' <- tipSlot
                    case seen of
                        (latest : _) | now' <= latest -> threadDelay 2_000_000 >> advances seen (limit - 1)
                        _ -> advances (now' : seen) (limit - 1) <* threadDelay 2_000_000
        startedMs <- nowMs
        first <- tipSlot
        seen <- advances [first] 150
        endedMs <- nowMs
        let seconds = fromIntegral (endedMs - startedMs) / 1_000 :: Double
        unless (length seen >= 3) $
            fail ("the chain forged " <> show (length seen - 1) <> " blocks of a later slot in " <> show seconds <> " seconds: it does not forge at slot length " <> show slotLength <> " and coefficient " <> show coefficient)
        unless (maximum seen * slotLength <= seconds + 30) $
            fail ("the chain's tip slot " <> show (maximum seen) <> " is later than " <> show seconds <> " seconds allow at a slot length of " <> show slotLength)

-- | The instant the chain started, in POSIX milliseconds, as the genesis the launcher gave the node states it.
chainStartMs :: FilePath -> IO Integer
chainStartMs directory = do
    genesis <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
    text <- case genesis of
        Object o | Just (String s) <- KeyMap.lookup "systemStart" o -> pure (Text.unpack s)
        _ -> fail "the chain's genesis states no systemStart"
    start <- iso8601ParseM text
    pure (floor (utcTimeToPOSIXSeconds start * 1_000))

{- | The provider flags of a command of a journey on that chain: its URL, its network, and the directory of its network time, as the chain
printed them. The socket is the one the journey was given.
-}
providerArgsFor :: FilePath -> IO [String]
providerArgsFor sock = do
    settings <- eitherDecodeFileStrict (takeDirectory sock </> "facade-settings.json") >>= either fail pure :: IO Value
    case settings of
        Object o
            | Just (String url) <- KeyMap.lookup "providerUrl" o
            , Just (String time) <- KeyMap.lookup "networkTimeDirectory" o ->
                pure ["--koios-url", Text.unpack url, "--network-magic", "42", "--network-time", Text.unpack time]
        _ -> fail "the facade devnet's settings name no provider"

-- | The access to Singular's development chain's provider, for a runtime a journey opens itself (the builder's deployment of a historical registry, which the command no longer deploys).
facadeKoiosAccess :: FilePath -> String -> Signer -> IO KoiosAccess
facadeKoiosAccess sock address signer = do
    settings <- eitherDecodeFileStrict (takeDirectory sock <> "/facade-settings.json") >>= either fail pure :: IO Value
    case settings of
        Object o
            | Just (String url) <- KeyMap.lookup "providerUrl" o
            , Just (String time) <- KeyMap.lookup "networkTimeDirectory" o ->
                pure
                    KoiosAccess
                        { koiosUrl = url
                        , koiosTokenFile = Nothing
                        , koiosNetworkMagic = 42
                        , koiosFundingAddress = Text.pack address
                        , koiosSigningKey = signer
                        , koiosNetworkTime = Just (Text.unpack time)
                        }
        _ -> fail "the facade devnet's settings name no provider"

-- | Every path under a directory, relative to it.
directoryTree :: FilePath -> IO [FilePath]
directoryTree root = do
    entries <- sort <$> Dir.listDirectory root
    concat
        <$> mapM
            ( \entry -> do
                isDirectory <- Dir.doesDirectoryExist (root </> entry)
                below <- if isDirectory then map (entry </>) <$> directoryTree (root </> entry) else pure []
                pure (entry : below)
            )
            entries

-- | The output a reference of the record names, as an input.
txInOfReference :: OutputReference -> TxIn
txInOfReference (OutputReference transaction index) =
    TxIn
        (TxId (unsafeMakeSafeHash (fromMaybe (error "txInOfReference: not a hash") (hashFromBytes transaction))))
        (TxIx (fromInteger index))

-- | The signing-key envelope of a devnet key.
signingKeyEnvelope :: SignKeyDSIGN Ed25519DSIGN -> String
signingKeyEnvelope key =
    "{\"type\":\"PaymentSigningKeyShelley_ed25519\",\"description\":\"devnet payment key\",\"cborHex\":\"5820"
        <> B8.unpack (convertToBase Base16 (rawSerialiseSignKey key))
        <> "\"}"
  where
    rawSerialiseSignKey = rawSerialiseSignKeyDSIGN

-- | The bech32 text of a test network address.
testAddressText :: Addr -> Either String String
testAddressText address = do
    hrp <- either (Left . show) Right (Bech32.humanReadablePartFromText "addr_test")
    encoded <- either (Left . show) Right (Bech32.encode hrp (Bech32.dataPartFromBytes (serialiseAddr address)))
    pure (Text.unpack encoded)

-- | A directory of its own under the temporary directory.
freshScratch :: String -> IO FilePath
freshScratch name = do
    base <- Dir.getTemporaryDirectory
    stamp <- getPOSIXTime
    let path = base </> (name <> "-" <> show (floor (stamp * 1_000_000) :: Integer))
    Dir.createDirectory path
    pure path

-- | The lovelace a wallet's plain address holds, and what sits at its seed address.
walletLovelace :: Provider IO -> Addr -> IO Integer
walletLovelace provider address = do
    plain <- withinSecs 30 "query wallet total" (queryUTxOs provider address)
    hidden <- withinSecs 30 "query seed-address total" (queryUTxOs provider (seedAddress address))
    pure (sum [unCoin (out ^. coinTxOutL) | (_, out) <- plain <> hidden])

nowMs :: IO Integer
nowMs = (\t -> floor (t * 1_000)) <$> getPOSIXTime

{- | The installed @ckeri registry deploy@ on the devnet with the blueprint of the attested generation: the fact policy, the
change policy and the checkpoint validator are published as reference outputs that the node settles. Each output is read
back from the node by the output reference the record names, and must hold the script the library derives for that
policy from the seed the identity names, under the hash the record states. The journey prints each reference, hash and
size, and the command's own report.
-}
attestedDeployJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
attestedDeployJourney _startedAt socket lsq ltxs = do
    blueprintPath <-
        lookupEnv "KERI_ATTESTED_BLUEPRINT" >>= maybe (fail "KERI_ATTESTED_BLUEPRINT not set") pure
    -- the chain of this journey forecasts at least as far as the checkpoint journeys' (offchain/flake.nix, wideWindowGenesis), so its registry has their booking width and every body of it is planned with their window
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    let provider = mkN2CProvider lsq
        terms = checkpointJourneyTerms{registryMaxEquivocators = Just 1}
        params' = registryParameters terms
    scratch <- freshScratch "attested-deploy"
    let workDir = scratch </> "work"
        keyFile = scratch </> "payment.skey"
    Dir.createDirectory workDir
    writeFile keyFile (signingKeyEnvelope genesisSignKey)
    -- the provider of the chain the journey was given, and the terms the command still takes: the deposit, the bond, the premium and the carrier are the release's
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let term name value = [name, show (value :: Integer)]
        args =
            ["registry", "deploy", "--blueprint", blueprintPath, "--wallet-skey", keyFile]
                <> providerFlags
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> term "--minimum-ada" (registryMinimumAda terms)
    (code, out, err) <-
        withinSecs 3_000 "ckeri registry deploy (attested)" $
            Proc.readCreateProcessWithExitCode
                (Proc.proc "ckeri" args)
                    { Proc.cwd = Just workDir
                    , Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)
                    }
                ""
    dbg ("ckeri registry deploy (attested) stdout:\n" <> out)
    dbg ("ckeri registry deploy (attested) stderr:\n" <> err)
    unless (code == ExitSuccess) $
        fail ("ckeri registry deploy of the attested generation failed: " <> show code)
    (identity, record) <-
        Files.readDeploymentFiles (workDir </> "release-identity.json") (workDir </> "reference-outputs.json")
            >>= either (fail . show) pure
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    -- a role that deployed nothing and holds none of the deployment's files names the registry by the state token the deploy printed and by the
    -- pinned blueprint, and reads the rest from the chain: the identity and the ten references must be those the files hold
    token <- stateTokenOfReceipt out
    access <- derivationKoiosAccess socket
    opened <- openKoios (\_ -> pure ()) access >>= either (fail . renderKoiosStartFailure) pure
    (derivedIdentity, derivedRecord) <- deriveDeployment (koiosDerivationAccess opened) blueprint token >>= either (fail . renderDerivationRefusal) pure
    unless (derivedIdentity == identity) $
        fail ("the derived release identity is not the deployed one:\n" <> show derivedIdentity <> "\n" <> show identity)
    unless (derivedRecord == record) $
        fail ("the derived reference record is not the deployed one:\n" <> show derivedRecord <> "\n" <> show record)
    dbg ("derived from the state token alone: the release identity and all ten references, equal to the deployment's: " <> show (Files.recordTemplate derivedRecord))
    attested <-
        either fail pure (deriveAttestedRegistryScripts stateTemplate terms (Rel.riSeed identity) blueprint)
    let policies = attestedPolicies attested
        scripts = attestedScripts attested
    factRef <- maybe (fail "the record names no fact policy") pure (Files.recordFactPolicy record)
    changeRef <- maybe (fail "the record names no change policy") pure (Files.recordChangePolicy record)
    let held label reference artifact = do
            let ix = txInOfReference (Files.scriptOutput reference)
            found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
            out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
            unless (out' ^. referenceScriptTxOutL == SJust (mkCageScript (artifactProgram artifact))) $
                fail (label <> ": the output the record names does not hold the script the library derives")
            unless (Files.scriptHash reference == scriptHashBytes (artifactScriptHash artifact)) $
                fail (label <> ": the hash the record states is not the hash of the derived script")
            let line =
                    label
                        <> ": output "
                        <> show ix
                        <> " policy "
                        <> hexOf (Files.scriptHash reference)
                        <> " program bytes "
                        <> show (SBS.length (artifactProgram artifact))
            dbg ("attested devnet: " <> line)
            pure (line, (ix, out'))
    (factLine, factOut) <- held "fact policy" factRef (attestationFact policies)
    (changeLine, changeOut) <- held "change policy" changeRef (attestationChange policies)
    (checkpointLine, checkpointRefOut) <- held "checkpoint validator" (Files.recordCheckpoint record) (scriptsCheckpoint scripts)
    unless (Rel.riCheckpointValidator identity == scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts))) $
        fail "the release identity does not name the attested checkpoint validator"
    -- the use: book and fold a registration into this registry, then settle the advance of its checkpoint with the fact and
    -- change references of the deployment
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    let resolveRef label reference = do
            let ix = txInOfReference (Files.scriptOutput reference)
            found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
            out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
            pure (ix, out')
        resolveOutput label reference = do
            let ix = txInOfReference reference
            found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
            out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
            pure (ix, out')
    templateOut <- resolveOutput "template" (Files.recordTemplate record)
    applicationRef <- resolveRef "application" (Files.recordApplication record)
    stateRef <- resolveRef "state" (Files.recordState record)
    attestationRef <- resolveRef "booking attestation" (Files.recordAttestation record)
    hashProofRef <- resolveRef "hash proof" (Files.recordHashProof record)
    configurationOut <- resolveOutput "configuration" (Files.recordConfiguration record)
    let env =
            env0
                { envWideValiditySlots = checkpointValiditySlots
                , envTemplateOutput = Just templateOut
                , envApplicationReference = Just applicationRef
                , envStateReference = Just stateRef
                , envAttestationReference = Just attestationRef
                , envHashProofReference = Just hashProofRef
                , envConfiguration = Just configurationOut
                }
    fixture <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    bytes <- BS.readFile fixture
    opening <- either fail pure (parseInceptionExport bytes)
    unless (Rel.riMaxEquivocators identity == Just 1 && Tx.matchesJointConfiguration (deploymentOf env) (snd configurationOut)) $
        fail "the release identity and the deployed genesis must both bind F=1"
    booking <- bookRegistration env opening
    (foldTxId, _) <- foldRegistration env folderParty booking
    delivered <-
        pollOutput (envProvider env) foldTxId [0] (holdsCheckpointToken env (inceptionDatum opening))
            >>= requireJust "the delivered checkpoint did not settle"
    (move, rotation) <-
        either (fail . show) pure $
            planAdvanceFor (Rel.riMaxEquivocators identity) bytes [reEventBytes (inceptionEvidence opening)] (envOwner env) delivered
    let created = rotationDatum rotation
    successorFacts <- requireJust "cannot rotate the folded inception" (rotatedLive (registeredFacts env opening (bookingValidity booking)) created)
    dbg ("protected registry F=1; genesis configuration " <> show (fst configurationOut) <> "; booking " <> show (fst (bookingOutput booking)) <> "; fold " <> show foldTxId)
    params <- withinSecs 30 "query the advance's protocol parameters" (queryProtocolParams provider)
    wallet <- withinSecs 30 "query the advance's wallet" (queryUTxOs provider (envOwner env))
    let deployment = Tx.RegistryDeployment Testnet terms scripts (Just policies)
        references =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRefOut
                , Tx.attestedFactScript = factOut
                , Tx.attestedConfiguration = Just configurationOut
                , Tx.attestedChangeScript = changeOut
                }
        payer = Tx.Payer (envOwner env) wallet singularFundingRules
    lastBuilt <- newIORef Nothing
    submission <-
        submitTwoPassReported (ownerParty env) env "attested advance" $ \budgets -> do
            built <- either (fail . show) pure (Tx.advanceAttested params deployment references payer move Keep budgets)
            writeIORef lastBuilt (Just (fst built))
            pure built
    finalTx <- readIORef lastBuilt >>= requireJust "no advance was built"
    successor <-
        pollOutput (envProvider env) (submissionId submission) [0] (holdsCheckpointToken env created)
            >>= requireJust "the attested advance did not settle"
    unless (extractDatum (snd successor) == Just (V2 successorFacts)) $
        fail "the settled successor does not carry the datum the rotation writes"
    let MultiAsset minted = finalTx ^. bodyTxL . mintTxBodyL
        factPolicyId = PolicyID (artifactScriptHash (attestationFact policies))
        changePolicyId = PolicyID (artifactScriptHash (attestationChange policies))
        mintedUnder policy = maybe 0 (sum . Map.elems) (Map.lookup policy minted)
        referenceInputs = finalTx ^. bodyTxL . referenceInputsTxBodyL
    unless (mintedUnder factPolicyId == 1 && mintedUnder changePolicyId == 1) $
        fail ("the advance does not mint one attestation under each policy: " <> show (mintedUnder factPolicyId, mintedUnder changePolicyId))
    unless (all (`Set.member` referenceInputs) [fst checkpointRefOut, fst factOut, fst changeOut, fst configurationOut]) $
        fail "the advance does not read the published checkpoint, fact and change references"
    let useReport =
            [ "attested advance: transaction " <> show (submissionId submission) <> " signed bytes " <> show (submissionBytes submission)
            , "  spent checkpoint " <> show (fst delivered) <> ", successor " <> show (fst successor)
            , "  reference inputs " <> show (Set.toList referenceInputs)
            , "  fact policy " <> hexOf (scriptHashBytes (artifactScriptHash (attestationFact policies))) <> " minted " <> show (mintedUnder factPolicyId)
            , "  change policy " <> hexOf (scriptHashBytes (artifactScriptHash (attestationChange policies))) <> " minted " <> show (mintedUnder changePolicyId)
            , "  units " <> show (Map.toList (submissionUnits submission))
            ]
    mapM_ (dbg . ("attested devnet: " <>)) useReport
    lookupEnv "KERI_ATTESTED_REPORT_OUT" >>= \case
        Just path -> writeFile path (unlines ([factLine, changeLine, checkpointLine] <> useReport) <> "\nckeri stdout:\n" <> out)
        Nothing -> pure ()
    Dir.removeDirectoryRecursive scratch

{- | Run the installed @ckeri registry deploy@ on the devnet from an empty directory, then
read only the two files it wrote: the registry it created is booked into by the
library's builders with one wallet and folded by another, and the checkpoint is delivered.
-}
registryDeployJourney :: DeployTiming -> Maybe Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryDeployJourney timing startedAt socket lsq ltxs = do
    blueprintPath <- resolveAttestedBlueprintPath
    -- the hosted run is on the chain whose forecast admits the wide window (offchain/flake.nix, wideWindowGenesis); the measurement at preprod's timing has its own chain and window
    when (timing == HostedTiming) $ assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    let provider = mkN2CProvider lsq
        terms = (deployJourneyTerms timing){registryMaxEquivocators = Just 1}
        params' = registryParameters terms
        slots = deploySlots timing
        timeoutSeconds = if timing == PreprodTiming then 1_200 else 300 :: Int
    scratch <- freshScratch "registry-deploy"
    let workDir = scratch </> "work"
        keyFile = scratch </> "payment.skey"
        identityFile = workDir </> "release-identity.json"
        recordFile = workDir </> "reference-outputs.json"
    Dir.createDirectory workDir
    -- where the first deployment keeps its manifests: here they cannot be read
    let decoys = [workDir </> "deploy" </> "preprod" </> name | name <- ["m1-manifest.json", "board-manifest.json"]]
    mapM_ (Dir.createDirectoryIfMissing True) decoys
    decoysBefore <- directoryTree (workDir </> "deploy")
    writeFile keyFile (signingKeyEnvelope genesisSignKey)
    deployerBefore <- walletLovelace provider genesisAddr
    folderBefore <- walletLovelace provider folderAddress
    -- the provider of the chain the journey was given; the deposit, the bond, the premium and the carrier are the release's and no longer flags
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let term name value = [name, show (value :: Integer)]
        args =
            ["registry", "deploy", "--blueprint", blueprintPath, "--wallet-skey", keyFile]
                <> providerFlags
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> term "--minimum-ada" (registryMinimumAda terms)
        runCkeri dir =
            withinSecs (timeoutSeconds * 10) "ckeri registry deploy" $
                Proc.readCreateProcessWithExitCode
                    (Proc.proc "ckeri" args){Proc.cwd = Just dir, Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)}
                    ""
    validityControls
    deployStarted <- nowMs
    (code, out, err) <- runCkeri workDir
    deployFinished <- nowMs
    dbg ("ckeri registry deploy stdout:\n" <> out)
    dbg ("ckeri registry deploy stderr:\n" <> err)
    unless (code == ExitSuccess) $
        fail ("ckeri registry deploy failed: " <> show code)
    -- every transaction the command made carries a finite end: the nine identities of Singular's receipt, the bodies Singular saved under them, and
    -- the validity upper bound each body states (the check refuses a missing, mismatched or unbounded one: see 'validityControls')
    ends <- deploymentValidityEnds (scratch </> "state") out
    dbg ("the nine validity ends: " <> show ends)
    listing <- sort <$> Dir.listDirectory workDir
    decoysAfter <- directoryTree (workDir </> "deploy")
    unless (decoysAfter == decoysBefore) $
        fail "the command touched where the first deployment keeps its manifests"
    unless (listing == ["deploy", "reference-outputs.json", "release-identity.json"]) $
        fail ("the command left more or less than its two files: " <> show listing)
    (identity, record) <-
        Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
    deployerAfter <- walletLovelace provider genesisAddr
    -- the terms the identity carries are the terms the command was given
    let identityTerms =
            RegistryTerms
                { registryCheckpointTerms =
                    CheckpointTerms
                        { termsNetwork = Rel.riNetwork identity
                        , termsDeposit = Rel.riDeposit identity
                        , termsFreezeBond = Rel.riFreezeBond identity
                        , termsPremium = Rel.riPremium identity
                        }
                , registryParameters = Rel.riApplicationParameters identity
                , registryMinimumAda = Rel.riMinimumAda identity
                , registryMaxEquivocators = Rel.riMaxEquivocators identity
                , registryTerminationCarrier = Rel.riTerminationCarrier identity
                }
    unless (identityTerms == terms) $
        fail ("the identity's terms are not the terms given: " <> show identityTerms)
    -- the library derives the registry again from the seed the identity names
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    let scripts = envRegistry env0
        release = Rel.riRelease identity
    unless
        ( Consumer.rlApplicationPolicy release == scriptHashBytes (envApplicationHash env0)
            && Consumer.rlStatePolicy release == scriptHashBytes (envStateHash env0)
            && Rel.riCheckpointValidator identity == scriptHashBytes (envCheckpointHash env0)
            && Consumer.rlStatePolicy release == scriptsStateHash scripts
        )
        $ fail "the release identity does not name the scripts the library derives from its seed"
    let resolve label ref = do
            let ix = txInOfReference ref
            found <-
                withinSecs 30 (label <> ": query") $
                    queryUTxOByTxIn provider (Set.singleton ix)
            out' <- requireJust (label <> ": the output the record names is not on the chain") (Map.lookup ix found)
            pure (ix, out')
        scriptReference label sref = resolve label (Files.scriptOutput sref)
    templateOut <- resolve "template" (Files.recordTemplate record)
    applicationRef <- scriptReference "application" (Files.recordApplication record)
    stateRef <- scriptReference "state" (Files.recordState record)
    attestationRef <- scriptReference "booking attestation" (Files.recordAttestation record)
    hashProofRef <- scriptReference "hash proof" (Files.recordHashProof record)
    checkpointRef <- scriptReference "checkpoint validator" (Files.recordCheckpoint record)
    configurationOut <- resolve "configuration" (Files.recordConfiguration record)
    stateOut <- resolve "registry state" (Files.recordRegistryState record)
    unless (snd templateOut ^. datumTxOutL == mkInlineDatum (B (scriptsTemplate scripts))) $
        fail "the template output does not hold the state template"
    forM_
        [ ("application", applicationRef, envApplicationScript env0)
        , ("state", stateRef, envStateScript env0)
        , ("booking attestation", attestationRef, envAttestationScript env0)
        , ("hash proof", hashProofRef, envHashProofScript env0)
        , ("checkpoint validator", checkpointRef, envCheckpointScript env0)
        ]
        $ \(label, (_, out'), script) ->
            unless (out' ^. referenceScriptTxOutL == SJust script) $
                fail (label <> ": the output the record names does not hold the script")
    unless (holdsRegistryToken env0 (stateTokenName (registrySeed env0)) (snd stateOut)) $
        fail "the registry state output does not hold the state token"
    unless (hasAsset (applicationPolicy env0) (configurationTokenName (registryIdentity env0)) (snd configurationOut)) $
        fail "the configuration record does not hold the configuration token"
    let env =
            env0
                { envWideValiditySlots = if timing == HostedTiming then checkpointValiditySlots else envWideValiditySlots env0
                , envTemplateOutput = Just templateOut
                , envApplicationReference = Just applicationRef
                , envStateReference = Just stateRef
                , envAttestationReference = Just attestationRef
                , envHashProofReference = Just hashProofRef
                , envConfiguration = Just configurationOut
                }
    -- a second registry on the same chain: no credential is registered by either deployment
    let secondDir = scratch </> "second"
    Dir.createDirectory secondDir
    (secondCode, secondOut, secondErr) <- runCkeri secondDir
    dbg ("second deployment stdout:\n" <> secondOut)
    dbg ("second deployment stderr:\n" <> secondErr)
    unless (secondCode == ExitSuccess) $
        fail ("the second ckeri registry deploy failed: " <> show secondCode)
    when (any ("reward credential" `isInfixOf`) [out, secondOut]) $
        fail "a deployment speaks of a reward credential: the attestation policy has none to register"
    (secondIdentity, _secondRecord) <-
        Files.readDeploymentFiles (secondDir </> "release-identity.json") (secondDir </> "reference-outputs.json")
            >>= either (fail . show) pure
    unless (Rel.riSeed secondIdentity /= Rel.riSeed identity) $
        fail "the second registry was created from the first one's seed"
    -- the payer wallet books, a distinct wallet folds
    fixture <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr" >>= BS.readFile >>= either fail pure . parseInceptionExport
    -- the premint of the hash proof comes first: the booking spends it
    proofStarted <- nowMs
    proofTx <- withinSecs 90 "build hash-proof mint" (buildHashProofMintTx env (ownerParty env) fixture)
    proofId <- submitSettlingBy env (ownerParty env) "hash-proof mint" proofTx
    proofSubmitted <- nowMs
    proof <-
        pollOutput (envProvider env) proofId [0, 1] (hasAsset (envHashProofPolicy env) (Tx.inceptionProofName fixture))
            >>= requireJust "the hash-proof output did not settle"
    proofSettled <- nowMs
    -- this journey runs on Singular's chain with its own configured slot count (not the checkpoint genesis): it keeps that count
    (bookValidity, bookPlannedAt) <- tipValidityPlanned slots Nothing env "booking"
    let bookRecord = registrationRecord env fixture bookValidity
        approval' = Tx.approval bookRecord
    -- the same transaction, evaluated by the node and by the local evaluation the Koios commands use: the
    -- units are the same for every purpose (the hosted timing only: the genesis is the devnet's own)
    forM_ startedAt $ \startMs -> when (timing == HostedTiming) $ do
        (discovery, expected) <- bookingTx env fixture proof bookRecord bookValidity 0 Map.empty
        gDir <- genesisDir
        (nodeSays, localSays) <- evaluationsOf provider gDir startMs (addKeyWitness (partyKey (ownerParty env)) discovery)
        nodeUnits <- requireExactAllRight "evaluation parity: node" expected nodeSays
        localUnits <- requireExactAllRight "evaluation parity: local" expected localSays
        unless (nodeUnits == localUnits) $
            fail ("evaluation parity: the node gives " <> show nodeUnits <> " and the local evaluation " <> show localUnits)
        dbg ("evaluation parity: " <> show (Map.size nodeUnits) <> " purposes, the same units from both: " <> show nodeUnits)
    bookStarted <- nowMs
    bookId <-
        submissionId <$> submitTwoPassPlanned (Just bookPlannedAt) (ownerParty env) env "registration booking" (bookingTx env fixture proof bookRecord bookValidity 0)
    bookSubmitted <- nowMs
    bookedOut <-
        pollOutput (envProvider env) bookId [0] (hasAsset (applicationPolicy env) approval')
            >>= requireJust "the booking did not settle"
    bookSettled <- nowMs
    let booking = Booking{bookingOutput = bookedOut, bookingRecord = bookRecord, bookingValidity = bookValidity}
    deployerBooked <- walletLovelace provider genesisAddr
    (foldValidity', foldPlannedAt) <- tipValidityPlanned slots (Just (requestProcessDeadline bookRecord)) env "registration fold"
    let key = checkpointKey env fixture
        plan =
            FoldRequest
                { foldBooking = booking
                , foldRegistered = []
                , foldTerminated = []
                , foldState = Nothing
                , foldValidity = foldValidity'
                , foldParty = folderParty
                }
    foldStarted <- nowMs
    foldId <- submissionId <$> submitTwoPassPlanned (Just foldPlannedAt) folderParty env "registration fold" (buildFoldTx env plan)
    foldSubmitted <- nowMs
    (checkpointIn, checkpointOut) <-
        pollOutput (envProvider env) foldId [0] (holdsRegistrationToken env fixture)
            >>= requireJust "the fold did not settle"
    foldSettled <- nowMs
    snapshot <- withinSecs 30 "tip after the fold" (queryLedgerSnapshot (envProvider env))
    foldChainMs <- slotStartPosixMs env (ledgerTipSlot snapshot)
    unless (checkpointOut ^. addrTxOutL == roleAddress env Active) $
        fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (checkpointOut ^. coinTxOutL) == requestDeposit' env) $
        fail "the delivered checkpoint does not hold the committed deposit"
    unless (extractDatum checkpointOut == Just (V2 (registeredFacts env fixture bookValidity))) $
        fail "the delivered checkpoint does not carry the initial datum of the request"
    unless (holdsRegistrationToken env fixture checkpointOut) $
        fail "the delivered checkpoint does not hold the active token of its AID"
    (_, stateAfter) <- currentState env
    unless (rawInlineData stateAfter == Just (stateDatumData (snd (registryProof [] [] key)))) $
        fail "the registry's root is not the root of the one registered key"
    deployerFolded <- walletLovelace provider genesisAddr
    folderAfter <- walletLovelace provider folderAddress
    -- a second booking of the same identity: the price of a duplicate
    duplicateProof <- mintHashProof env (ownerParty env) fixture
    (duplicateValidity, duplicatePlannedAt) <- tipValidityPlanned slots Nothing env "duplicate booking"
    let duplicateRecord = registrationRecord env fixture duplicateValidity
    duplicateId <-
        submissionId <$> submitTwoPassPlanned (Just duplicatePlannedAt) (ownerParty env) env "duplicate booking" (bookingTx env fixture duplicateProof duplicateRecord duplicateValidity 0)
    _ <-
        pollOutput (envProvider env) duplicateId [0] (hasAsset (applicationPolicy env) (Tx.approval duplicateRecord))
            >>= requireJust "the duplicate booking did not settle"
    deployerDuplicated <- walletLovelace provider genesisAddr
    let deadline = requestProcessDeadline bookRecord
        report =
            unlines
                [ "timing=" <> show timing
                , "deploy: started=" <> show deployStarted <> " finished=" <> show deployFinished <> " ms=" <> show (deployFinished - deployStarted)
                , "booking: started=" <> show bookStarted <> " submitted=" <> show bookSubmitted <> " settled=" <> show bookSettled
                , "premint: started=" <> show proofStarted <> " submitted=" <> show proofSubmitted <> " settled=" <> show proofSettled
                , "fold: started=" <> show foldStarted <> " submitted=" <> show foldSubmitted <> " settled=" <> show foldSettled
                , "booking validity ms: " <> show (lowerPosixMs bookValidity) <> ".." <> show (upperPosixMs bookValidity) <> " width=" <> show (upperPosixMs bookValidity - lowerPosixMs bookValidity) <> " bookingWidth=" <> show (bookingWidth params')
                , "fold validity ms: " <> show (lowerPosixMs foldValidity') <> ".." <> show (upperPosixMs foldValidity')
                , "process deadline ms: " <> show deadline <> " fold settled at chain ms: " <> show foldChainMs <> " inside=" <> show (foldChainMs <= deadline && upperPosixMs foldValidity' <= deadline)
                , "wallet deployer: before=" <> show deployerBefore <> " after-deploy=" <> show deployerAfter <> " after-booking=" <> show deployerBooked <> " after-fold=" <> show deployerFolded <> " after-duplicate=" <> show deployerDuplicated
                , "wallet folder: before=" <> show folderBefore <> " after-fold=" <> show folderAfter
                , "checkpoint: " <> show checkpointIn
                ]
    dbg report
    lookupEnv "KERI_DEPLOY_REPORT_OUT" >>= \case
        Just path -> writeFile path (report <> "\nckeri stdout:\n" <> out)
        Nothing -> pure ()
    Dir.removeDirectoryRecursive scratch

-- ---------------------------------------------------------------------
-- The installed commands book and fold
-- ---------------------------------------------------------------------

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
                }
        , registryParameters =
            ApplicationParameters
                { registrationCost = 1_000_000
                , minimumTip = 500_000
                , processTime = 180_000
                , bookingWidth = 100_000
                }
        , registryMinimumAda = 2_000_000
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = 1_500_000
        }

{- | The finite validity ends of the nine transactions of a deployment, from the receipt the command printed (one JSON document, the identities
of its transactions) and the bodies Singular saved under those identities in the journal below the state root: each body must decode, be
the transaction its identity names, and state a validity upper bound.
-}
deploymentValidityEnds :: FilePath -> String -> IO [Integer]
deploymentValidityEnds stateRoot out = do
    ids <- either fail pure (receiptTransactionIds out)
    files <- directoryTree stateRoot
    bodies <- forM ids $ \identity -> do
        path <- case [file | file <- files, ("submissions" </> identity <> ".cbor.hex") `isSuffixOf` file] of
            [one] -> pure (stateRoot </> one)
            found -> fail ("the saved body of " <> identity <> ": found in " <> show (length found) <> " files")
        saved <- B8.unpack . B8.strip <$> BS.readFile path
        tx <- either fail pure (decodeSavedBody identity saved)
        pure (identity, tx)
    either fail pure (validityEnds bodies)

-- | The nine distinct identities the receipt of a successful deployment names.
receiptTransactionIds :: String -> Either String [String]
receiptTransactionIds out = do
    value <- Bifunctor.first ("the deployment's output is not one JSON document: " <>) (eitherDecodeStrict' (B8.pack out))
    receipt <- case value of
        Object o -> Right o
        _ -> Left "the deployment's output is not a receipt object"
    unless (KeyMap.lookup "outcome" receipt == Just (String "success")) $
        Left "the receipt does not name a success"
    ids <- case KeyMap.lookup "transactions" receipt of
        Just (Array xs) -> traverse (\case String s -> Right (Text.unpack s); _ -> Left "a transaction identity is not text") (toList xs)
        _ -> Left "the receipt names no transactions"
    unless (length ids == 9 && nub ids == ids && all (\i -> length i == 64 && all (`elem` ("0123456789abcdef" :: String)) i) ids) $
        Left ("the receipt does not name nine distinct 64-hex identities: " <> show ids)
    Right ids

-- | A saved body: hexadecimal text of a complete transaction.
decodeSavedBody :: String -> String -> Either String ConwayTx
decodeSavedBody identity saved = do
    bytes <- Bifunctor.first (\failure -> "the saved body of " <> identity <> " is not hexadecimal: " <> failure) (convertFromBase Base16 (B8.pack saved) :: Either String BS.ByteString)
    Bifunctor.first (\failure -> "the saved body of " <> identity <> " does not decode: " <> show failure) (decodeFullAnnotator (eraProtVerHigh @ConwayEra) "Tx" decCBOR (BSL.fromStrict bytes))

{- | Each body is the transaction its identity names and states a validity upper bound: the slot, which must be positive. The ends in the order
of the identities.
-}
validityEnds :: [(String, ConwayTx)] -> Either String [Integer]
validityEnds = traverse one
  where
    one (identity, tx)
        | identityOf tx /= identity = Left ("the body saved under " <> identity <> " is the transaction " <> identityOf tx)
        | otherwise = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
            SJust (SlotNo slot) | slot > 0 -> Right (toInteger slot)
            bound -> Left ("the body of " <> identity <> " states no finite validity upper bound: " <> show bound)
    identityOf tx = takeWhile (/= '#') (requestText (TxIn (txIdTx tx) (TxIx 0)))

{- | The check of the validity ends, shown to refuse what it must: with the bodies of the real deployment it accepts them and refuses a receipt
of eight identities or of repeated ones, a body under another identity, a body without an upper bound, a bound of slot zero, an undecodable body
and a body that is not hexadecimal. Run before the deployment, on a transaction built here.
-}
validityControls :: IO ()
validityControls = do
    let identityOf tx = takeWhile (/= '#') (requestText (TxIn (txIdTx tx) (TxIx 0)))
        bounded slot = (mkBasicTx mkBasicTxBody :: ConwayTx) & bodyTxL . vldtTxBodyL .~ ValidityInterval SNothing (SJust (SlotNo slot))
        good = [bounded n | n <- [1 .. 9]]
        named = [(identityOf tx, tx) | tx <- good]
        refuses label = either (const (pure ())) (\_ -> fail ("the validity check accepted " <> label))
        receiptOf ids = "{\"outcome\":\"success\",\"transactions\":" <> show ids <> "}"
        sameIds = map fst named
    unless (validityEnds named == Right [1 .. 9]) $ fail "the validity check refused nine bounded bodies"
    unless (receiptTransactionIds (receiptOf sameIds) == Right sameIds) $ fail "the receipt check refused nine distinct identities"
    refuses "a receipt of eight identities" (receiptTransactionIds (receiptOf (take 8 sameIds)))
    refuses "a receipt of repeated identities" (receiptTransactionIds (receiptOf (take 8 sameIds <> [sameIds !! 7])))
    refuses "a receipt of a failure" (receiptTransactionIds ("{\"outcome\":\"partial\",\"transactions\":" <> show sameIds <> "}"))
    refuses "two JSON documents" (receiptTransactionIds (receiptOf sameIds <> receiptOf sameIds))
    refuses "a body under another identity" (validityEnds ((fst (named !! 1), bounded 1) : drop 1 named))
    let unbounded = (mkBasicTx mkBasicTxBody :: ConwayTx) & bodyTxL . vldtTxBodyL .~ ValidityInterval SNothing SNothing
    refuses "a body without a validity upper bound" (validityEnds ((identityOf unbounded, unbounded) : drop 1 named))
    let atZero = bounded 0
    refuses "a bound of slot zero" (validityEnds ((identityOf atZero, atZero) : drop 1 named))
    refuses "a body that is not hexadecimal" (decodeSavedBody "x" "not hex")
    refuses "an undecodable body" (decodeSavedBody "x" "00ff")
    case decodeSavedBody (identityOf (bounded 1)) (B8.unpack (convertToBase Base16 (BSL.toStrict (serialize (eraProtVerHigh @ConwayEra) (bounded 1))))) of
        Right tx | identityOf tx == identityOf (bounded 1) -> pure ()
        other -> fail ("a saved body does not decode back to its transaction: " <> fromLeft "another transaction" other)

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

-- | The access to the chain of a role that holds no file of a deployment: the provider's URL and network time as the chain printed them.
derivationKoiosAccess :: FilePath -> IO KoiosAccess
derivationKoiosAccess sock = do
    settings <- eitherDecodeFileStrict (takeDirectory sock </> "facade-settings.json") >>= either fail pure :: IO Value
    address <- either fail pure (testAddressText genesisAddr)
    case settings of
        Object o
            | Just (String url) <- KeyMap.lookup "providerUrl" o
            , Just (String time) <- KeyMap.lookup "networkTimeDirectory" o ->
                pure
                    KoiosAccess
                        { koiosUrl = url
                        , koiosTokenFile = Nothing
                        , koiosNetworkMagic = 42
                        , koiosFundingAddress = Text.pack address
                        , koiosSigningKey = SignerExternal (Text.pack address) "unused"
                        , koiosNetworkTime = Just (Text.unpack time)
                        }
        _ -> fail "the facade devnet's settings name no provider"

-- | The state token a deploy's receipt prints, in the spelling the commands take.
stateTokenSpellingOfReceipt :: String -> IO String
stateTokenSpellingOfReceipt out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (String spelling) <- KeyMap.lookup "stateToken" receipt -> pure (Text.unpack spelling)
    _ -> fail ("the deploy's receipt prints no state token: " <> take 300 out)

-- | How the four commands that act on a registry name it.
tokenFlags :: String -> [String]
tokenFlags token = ["--state-token", token]

-- | The state token a deploy's receipt prints, as the public selector of its registry.
stateTokenOfReceipt :: String -> IO Asset
stateTokenOfReceipt out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (String spelling) <- KeyMap.lookup "stateToken" receipt -> either (fail . Text.unpack) pure (parseStateToken spelling)
    _ -> fail ("the deploy's receipt prints no state token: " <> take 300 out)

{- | A command that ends as Singular's write ends keeps, in its success receipt, the reconciliation of the earlier run that the write reports (the
value is an object; its content is Singular's).
-}
requireReconciled :: String -> String -> IO ()
requireReconciled label out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (Object _) <- KeyMap.lookup "reconciled" receipt -> pure ()
    _ -> fail (label <> ": the success receipt does not keep the reconciliation of the earlier run: " <> take 300 out)

{- | What a command says of a refusal: its standard error, and the reason of the receipt it printed when it ended as Singular's write ends. The
needles of the journeys are looked for in both.
-}
withReceiptReason :: String -> String -> String
withReceiptReason out err =
    err <> case eitherDecodeStrict' (B8.pack out) of
        Right (Object receipt) | Just (String reason) <- KeyMap.lookup "reason" receipt -> "\n" <> Text.unpack reason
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
    -- the commands plan their own bodies under the chain's forecast: the chain must forecast the wide window (wideWindowGenesis), not the stock 30 slots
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
                <> ["--wallet-skey", payerKeyFile]
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> term "--minimum-ada" (registryMinimumAda terms)
        registerArgsForTok tok export_ = ["registry", "register"] <> node <> ["--wallet-skey", payerKeyFile] <> tokenFlags tok <> ["--kli-export", export_]
        returnArgsTok tok request =
            ["registry", "return"]
                <> node
                <> ["--wallet-skey", returnerKeyFile]
                <> tokenFlags tok
                <> ["--request", requestText request]
        foldKeyArguments = case foldKey of
            FoldWithKeyFile -> ["--wallet-skey", folderKeyFile]
            FoldWithVault -> ["--vault", folderVaultFile, "--passphrase-fd", "0"]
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
            forM_ ["cannot see a terminal key or another pending booking", "the fold is where a duplicate is stopped"] $ \needle ->
                unless (needle `isInfixOf` out) $ fail (label <> ": the output does not say " <> show needle)
            ref <- lineValue "booking-output" out & requireJust (label <> ": no booking output printed") >>= outputReferenceText
            output <- read' ref
            booking <- requireJust (label <> ": the output is not a booked request") (registrationOfOutput output)
            unless (requestKey booking == key && requestBookedAt booking == upper && requestProcessDeadline booking == read deadline) $
                fail (label <> ": the booked request is not the one the export and the interval name")
            unless (requestDeposit booking == 59_000_000) $
                fail (label <> ": the deposit is not the registry's initial floor")
            pure (ref, booking)
    (firstRef, firstBooking) <- booked "first booking"
    (secondRef, _) <- booked "second booking of the same identity"
    unless (firstRef /= secondRef) $ fail "the two bookings are one output"
    -- the first booking is folded by the other wallet, from the registry's public history
    foldOut <- succeeds "fold of the first booking" (foldArgs (requestText firstRef))
    unless (isJust (lineValue "fold-transaction" foldOut)) $ fail "the fold does not report its transaction"
    when ("snapshot" `isInfixOf` foldOut) $ fail "the fold speaks of a snapshot, which it no longer takes"
    holding <- checkpointOutputOf env0 provider foldOut
    delivered <- read' holding
    -- a direct node read of what the fold delivered
    unless (delivered ^. addrTxOutL == roleAddress env0 Active) $ fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (delivered ^. coinTxOutL) == requestDeposit firstBooking) $ fail "the delivered checkpoint does not hold the committed deposit"
    unless (rawInlineData delivered == Just (requestInitialDatum firstBooking)) $ fail "the delivered checkpoint does not carry the committed datum"
    unless (holdsRegistrationToken env0 export delivered) $ fail "the delivered checkpoint does not hold the active token"
    stateOutputs <- withinSecs 30 "query the registry state" (queryUTxOs provider (Tx.stateAddress (deploymentOf env0)))
    unless (any (\(_, out) -> rawInlineData out == Just (stateDatumData (registryRoot [key]))) stateOutputs) $
        fail "the registry's root is not the root of the one registered key"
    -- a vault the passphrase on descriptor 0 does not open: Singular's own refusal, before any transaction
    when (foldKey == FoldWithVault) $
        refused
            "fold with a vault that the given passphrase does not open"
            (map (\argument -> if argument == folderVaultFile then otherVaultFile else argument) (foldArgs (requestText secondRef)))
            [renderVaultRefusal VaultNotOpened, "refused by the command, before any transaction", "nothing was submitted; nothing was spent"]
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
        ["deadline-not-reached", "can be returned from", "refused by the command, before any transaction", "nothing was submitted; nothing was spent"]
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
    Dir.removeDirectoryRecursive scratch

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
    , worldInspector :: FilePath
    -- ^ the test helper that inspects an unsigned bundle against the chain before it is signed
    , worldSubmissions :: IO Int
    -- ^ how many submissions the provider has forwarded to the node so far, from the provider's own record
    , worldTipSlot :: IO Integer
    -- ^ the slot the chain has reached, as the node reports it
    , worldEvidence :: Maybe FilePath
    -- ^ where the public evidence of each step is kept before the journey cleans up: receipts, bundles, inspection reports and counts, never a key or a vault
    }

{- | The window of a staged body, and what the journeys that sign outside the run do about the chain's.

The validity upper bound of a staged body is Singular's, chosen when the body is built (pinned Singular e460fb4d):

* @lib\/Singular\/State\/Assemble.hs:239-245@, @windowFromTip@: the bound wanted is the slot at the tip's start plus the width, and every caller passes @usualSpan@
  (@Assemble.hs:250-251@: one hour);
* @local-services\/Singular\/Registry\/NetworkTime.hs:386-412@, @capValidityUpper@: the bound is @min wanted (horizon - 1)@;
* @local-services\/Singular\/Registry\/NetworkTime.hs:352-383@, @ledgerHorizon@: the horizon is the first slot of the epoch AFTER the one that holds @tip + ceil (3k\/f)@.

There is no option for the width. On PREPROD (slot 1 s, k 2160, f 0.05, epoch 432000) the horizon is 36 hours away and the bound is the hour: an offline signer has an
HOUR. On the facade chain of Singular's development chain the epoch is short (Singular @offchain\/e2e-test\/genesis-protocol-11\/shelley-genesis.json@: 100 slots of 0.1 s with
k 10 and f 1, selected by @E2E_GENESIS_DIR_PROTOCOL_11@, @devnet\/Main.hs:357-363@; the devnet wrapper only defaults it, @offchain\/flake.nix:316-321@), so a body built at the phase
@p@ of its epoch of @epochLength@ slots, with @h = ceil (3k\/f)@, lives

> epochLength - 1 - p          for p <= epochLength - h
> 2 * epochLength - 1 - p      for p >  epochLength - h

slots. At 100 slots the best a body gets is 129 and staging nine bodies takes 128 (runs 7 and 8 of the independent-register journey, evidence-621\/note399: the staging
duration is not the age of a body: the first body is the oldest when the receipt is complete); no phase leaves room for an offline signer, and a retry only moves the phase. The journeys that
sign outside the run therefore run on that genesis with its epochs lengthened to 500 slots and nothing else changed (@pv11LongEpochGenesis@ of @offchain\/flake.nix@, cmp-checked
against the pinned one), and they do not retry and do not tune a sleep: 'awaitStagingPhase' waits, on a condition read from the chain (the facade's published genesis and the
tip), until a body built now gets the long life (phase > epochLength - h, STRICTLY: when the projected slot tip + h is exactly the next epoch's first slot the horizon is that slot itself, NetworkTime.hs:368-372, so phase 470 of 500 with h = 30 still gets the short bound of 29 slots and 471 is the first with the long one, 528 slots; the rule is Singular's, computed by stagesLongBound of the bundle-inspection library and tested at the boundary there), and 'assertWindow' asserts from the receipt, before anything is signed,
that every body's bound covers the inspection, the signing, the submit start and a margin, naming each number (slots; measured: the vault signs in 11, a submit that began four
slots after the signing already found its bound passed, the inspection of a bundle: at most 31 slots over 21 observations of the three revisions, twice that rounded up to the next ten is 'windowInspectionSlots', 70), and fails loudly with the bound, the tip and the times.
-}
windowSigningSlots, windowSubmitStartSlots, windowInspectionSlots, windowMarginSlots :: Integer
windowSigningSlots = 11
windowSubmitStartSlots = 5
windowInspectionSlots = 70
windowMarginSlots = 20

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

{- | Wait, on a condition read from the chain, until a body built now gets the long life of the next epoch's end: Singular's horizon of the tip is beyond the end of the tip's epoch ('stagesLongBound': the phase is
@epochLength - ceil (3k\/f) + 1@ or more, strictly past the equality case, and at most ten slots past that). Single wait, no retry: it fails when the phase does not come within two epochs of the chain's time.
The wait is kept in the step's public evidence.
-}
awaitStagingPhase :: ExternalWorld -> String -> IO ()
awaitStagingPhase world label = do
    timing <- chainTimingOf world
    -- the first phase whose body gets the long bound: the strict result of Singular's horizon rule (stagesLongBound), one past epochLength - ceil (3k/f)
    let want = timingEpoch timing - timingHorizon timing + 1
        limit = 2 * fromIntegral (timingEpoch timing) * timingSlotSeconds timing + 30 :: Double
    when (want <= 0) $ fail (label <> ": the epoch (" <> show (timingEpoch timing) <> " slots) is not longer than the horizon (" <> show (timingHorizon timing) <> "): no phase of it widens the window")
    started <- getPOSIXTime
    let loop = do
            tip <- worldTipSlot world
            let phase = tip `mod` timingEpoch timing
            if stagesLongBound (timingEpoch timing) (timingHorizon timing) tip && phase <= want + 10
                then pure (tip, phase)
                else do
                    now <- getPOSIXTime
                    when (realToFrac (now - started) > limit) $
                        fail (label <> ": the tip never reached the staging phase " <> show want <> " of " <> show (timingEpoch timing) <> " within " <> show limit <> " s (tip " <> show tip <> ")")
                    threadDelay 100_000
                    loop
    (tip, phase) <- loop
    finished <- getPOSIXTime
    let waited = realToFrac (finished - started) :: Double
        line = label <> ": staging begins at tip slot " <> show tip <> ", phase " <> show phase <> " of " <> show (timingEpoch timing) <> " (a body built here has the horizon beyond the next epoch: tip + " <> show (timingHorizon timing) <> " is past its first slot); waited " <> show waited <> " s"
    dbg line
    forM_ (worldEvidence world) $ \directory -> do
        Dir.createDirectoryIfMissing True directory
        appendFile (directory <> "/phase-waits.txt") (line <> "\n")

{- | Assert, from the receipt and before anything is signed, that one integral upper bound is bound to each staged body (the identities and deadlines of the bundle file, which
Singular proves against the bodies) and that the nearest lies at least the slots the rest of the step needs after the tip as it is now; fail loudly, with every refusal, the
tip, the times and the numbers, when not. The bounds are not reduced to a minimum before each is bound: a missing, non-numeric, fractional or unmatched one refuses.
-}
assertWindow :: ExternalWorld -> String -> String -> Value -> Bundle -> [(String, Integer)] -> IO ()
assertWindow world label moment receipt bundle needs = do
    tip <- worldTipSlot world
    now <- getPOSIXTime
    let stated = receiptStatedBodies receipt
        bodies = [(Text.pack (hexOf (bundleTxIdentity entry)), bundleTxDeadline entry) | entry <- toList (bundleTransactions bundle)]
        needed = sum (map snd needs)
        named = intercalate " + " [name <> " " <> show n | (name, n) <- needs]
        refusals = windowRefusals bodies stated tip needed
        said = label <> " (" <> moment <> "): tip slot " <> show tip <> ", validity upper bounds " <> show (map snd stated) <> ", the nearest leaves " <> (case [b | (_, Just b) <- stated] of [] -> "no slot (no bound)"; bounds -> show (minimum bounds - tip) <> " slots") <> "; needed " <> show needed <> " (" <> named <> ")"
    dbg said
    unless (null refusals) $
        fail (said <> "; at " <> show (round now :: Integer) <> " (epoch seconds): " <> Text.unpack (Text.intercalate "; " refusals) <> "; nothing is signed")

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
time, not a poll of the command: the command is then called once, and when it still refuses the caller fails loudly with the deadline, the tip's time and the refusal.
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

{- | One write command through the external route, as a wallet owner takes it: the command stages its transactions in a bundle for a signer's address and
sends none (exit 19, the waiting-for-signatures receipt), the bundle is inspected against the live chain (the helper must pass it, and refuse a
violated copy), the signer's vault witnesses it offline, and Singular's own submit sends it. The transactions of the bundle are returned, in order.
-}
externalStep ::
    (String -> [String] -> IO (ExitCode, String, String)) ->
    ExternalWorld ->
    (Addr -> IO Integer) ->
    String ->
    [String] ->
    OfflineSigner ->
    IO [ConwayTx]
externalStep run world lovelaceOf label args signer = do
    let stem = map (\c -> if c `elem` (" /:" :: String) then '-' else c) label
        bundlePath = worldWork world </> (stem <> ".bundle")
        witnessDir = worldWork world </> (stem <> ".witnesses")
        koios = case worldProvider world of
            "--koios-url" : url : _ -> url
            _ -> ""
    addressText <- either fail pure (testAddressText (offlineAddress signer))
    before <- lovelaceOf (offlineAddress signer)
    sentBefore <- worldSubmissions world
    awaitStagingPhase world label
    (code, out, err) <- run (label <> ", staged for " <> addressText) (args <> ["--wallet-address", addressText, "--bundle", bundlePath])
    unless (code == ExitFailure 19) $ fail (label <> ": the staged command did not exit 19: " <> show code <> "\n" <> err <> take 400 out)
    receiptValue <- case eitherDecodeStrict' (B8.pack out) of
        Right v@(Object receipt) | KeyMap.lookup "outcome" receipt == Just (String "waiting-for-signatures") -> pure v
        _ -> fail (label <> ": the staged command printed no waiting-for-signatures receipt: " <> take 400 out)
    bytes <- BS.readFile bundlePath
    bundle <- either (fail . (label <>) . (": the bundle is refused: " <>) . show) pure (decodeBundle bytes)
    -- the identities and deadlines the bundle records are proved against the bodies themselves (Singular's offline check): every identity is the hash of its body, every recorded deadline the body's upper bound
    either (fail . (label <>) . (": the bundle's recorded identities and deadlines are not those of its bodies: " <>) . show) pure (checkBundle bundle)
    -- the window of every body, before the inspection, the signing and the submit: the numbers are named in the failure
    assertWindow world label "after staging" receiptValue bundle [("inspection", windowInspectionSlots), ("signing", windowSigningSlots), ("submit start", windowSubmitStartSlots), ("margin", windowMarginSlots)]
    transactions <-
        either (fail . (label <>) . (": a body does not decode: " <>)) pure $
            traverse (decodeTransactionEnvelope . bundleTxEnvelope) (toList (bundleTransactions bundle))
    after <- lovelaceOf (offlineAddress signer)
    unless (before == after) $ fail (label <> ": the wallet moved before anything was signed")
    -- the staged bodies are unsigned: not one of them carries a key witness, ordinary or bootstrap
    forM_ (zip [1 :: Int ..] transactions) $ \(position, tx) ->
        unless (null (tx ^. witsTxL . addrTxWitsL) && null (tx ^. witsTxL . bootAddrTxWitsL)) $
            fail (label <> ": the staged body " <> show position <> " carries a signing witness before anything was signed")
    -- the owner's check, before signing: every body against the live parameters, the tip and the outputs it names
    (inspected, report, inspectionErr) <- Proc.readProcessWithExitCode (worldInspector world) ["--bundle", bundlePath, "--koios-url", koios] ""
    unless (inspected == ExitSuccess) $ fail (label <> ": the pre-signing inspection refused the bundle: " <> take 30_000 report <> inspectionErr)
    -- nothing has left for the provider's node: the submissions it forwarded are as many as before the command ran, after the staging and the inspection
    sentStaged <- worldSubmissions world
    -- the inspection can fail: violated copies are refused at the check they name, for the reason they name
    forM_ ["fee-zero", "validity-expired", "outputs-unproved", "payer-unknown"] $ \control -> do
        (refusedCode, refusedOut, _) <- Proc.readProcessWithExitCode (worldInspector world) ["--bundle", bundlePath, "--koios-url", koios, "--control", control] ""
        unless (refusedCode == ExitSuccess) $ fail (label <> ": the control " <> control <> " was not refused as named: " <> take 600 refusedOut)
    -- and again immediately before signing, now that the inspection and its controls are done: the signing, the submit start and the margin are still covered
    assertWindow world label "before signing" receiptValue bundle [("signing", windowSigningSlots), ("submit start", windowSubmitStartSlots), ("margin", windowMarginSlots)]
    -- the count again, after every probe and immediately before signing: still the count before the command ran
    sentSigning <- worldSubmissions world
    unless (null (preSigningCountRefusals sentBefore sentStaged sentSigning)) $
        fail (label <> ": " <> Text.unpack (Text.intercalate "; " (preSigningCountRefusals sentBefore sentStaged sentSigning)) <> " (counts " <> show (sentBefore, sentStaged, sentSigning) <> ")")
    (signed, _, signErr) <-
        Proc.readProcessWithExitCode
            (worldSingular world)
            ["wallet", "sign", "--vault", offlineVault signer, "--passphrase-fd", "0", "--out", witnessDir, bundlePath]
            (externalPassphrase <> "\n")
    unless (signed == ExitSuccess) $ fail (label <> ": Singular's offline signing failed: " <> signErr)
    (submitted, submitOut, submitErr) <- Proc.readProcessWithExitCode (worldSingular world) (["submit", "--witnesses", witnessDir] <> worldProvider world <> [bundlePath]) ""
    unless (submitted == ExitSuccess) $ do
        tipNow <- worldTipSlot world
        timeNow <- getPOSIXTime
        fail (label <> ": Singular's submit failed at tip slot " <> show tipNow <> " (epoch seconds " <> show (round timeNow :: Integer) <> "), the validity upper bounds of the bundle " <> show (map snd (receiptStatedBodies receiptValue)) <> ": " <> take 600 submitErr <> take 600 submitOut)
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
    dbg (label <> ": signed offline and submitted by Singular; " <> show (length transactions) <> " transaction(s); provider submissions " <> show sentBefore <> " -> " <> show sentStaged <> " -> " <> show sentSigning <> " -> " <> show sentAfter)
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
    , setupStep :: String -> [String] -> OfflineSigner -> IO [ConwayTx]
    , setupWorld :: ExternalWorld
    , setupPayer :: OfflineSigner
    , setupFolder :: OfflineSigner
    , setupReturner :: OfflineSigner
    }

-- | Deploy the registry in run by key file and make the parties that will sign offline.
externalSetup :: FilePath -> LSQChannel -> LTxSChannel -> IO ExternalSetup
externalSetup socket lsq ltxs = do
    -- the bundles are staged under the chain's forecast: the chain must be the wide-window one (wideWindowGenesis: epochs of 500 slots as the block above states, with the security parameter 70, which pv11LongEpochGenesis does not have)
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    blueprintPath <- resolveAttestedBlueprintPath
    singularBinary <- requiredEnvironment "KERI_SINGULAR"
    inspectorBinary <- requiredEnvironment "KERI_INSPECT_BUNDLE"
    keptEvidence <- lookupEnv "KERI_EXTERNAL_EVIDENCE"
    let provider = mkN2CProvider lsq
        terms = bookingJourneyTerms{registryMaxEquivocators = Just 1}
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
    let world = ExternalWorld workDir providerFlags singularBinary inspectorBinary (submissionCount socket) (withinSecs 30 "chain tip" (queryLedgerSnapshot provider) >>= \snapshot -> let SlotNo n = ledgerTipSlot snapshot in pure (fromIntegral n)) keptEvidence
        node = providerFlags <> ["--blueprint", blueprintPath]
        term name value = [name, show (value :: Integer)]
        deployArgs =
            ["registry", "deploy"]
                <> node
                <> ["--wallet-skey", payerKeyFile]
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> term "--minimum-ada" (registryMinimumAda terms)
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
    (identity, _) <- Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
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
            , setupStep = externalStep runCkeri world (walletLovelace provider)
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
            unless (requestDeposit booking == 59_000_000) $ fail (label <> ": the deposit is not the registry's initial floor")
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
    unless (rawInlineData delivered == Just (requestInitialDatum firstBooking)) $ fail "the delivered checkpoint does not carry the committed datum"
    stateOutputs <- withinSecs 30 "query the registry state" (queryUTxOs provider (Tx.stateAddress (deploymentOf env0)))
    unless (any (\(_, out) -> rawInlineData out == Just (stateDatumData (registryRoot [key]))) stateOutputs) $
        fail "the registry's root is not the root of the one registered key"
    -- after the deadline of the second booking a third wallet returns it, signed offline: the refund address receives everything but the tip
    secondOutput <- read' secondRef
    secondBooking <- requireJust "the second booking is not a request" (registrationOfOutput secondOutput)
    let secondDeadline = requestProcessDeadline secondBooking
        refundExpected = unCoin (secondOutput ^. coinTxOutL) - minimumTip params'
        -- the return is called once, after the condition its refusal names has held on the chain: the tip's slot starts at or after the request's process deadline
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
    unless (rawInlineData delivered == Just (requestInitialDatum booking)) $ fail "the delivered checkpoint does not carry the committed datum"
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
    bytes <- sealVault vaultWorkFactor pass key >>= either (fail . renderVaultRefusal) pure
    createVaultFile path bytes >>= either (fail . renderVaultRefusal) pure

-- | An output reference as the commands print and take it: @<transaction id>#<index>@.
requestText :: TxIn -> String
requestText (TxIn (TxId safeHash) (TxIx index)) =
    B8.unpack (convertToBase Base16 (hashToBytes (extractHash safeHash))) <> "#" <> show index

{- | The index of the application's minting purpose in a booking of a request: the
application, the attestation and the hash-proof policies all mint, in the order of
their policy identifiers.
-}
bookingApplicationIx :: CheckpointEnv -> InceptionExport -> RegistrationData -> Word32
bookingApplicationIx env fixture record =
    mintingIndex (applicationPolicy env) (bookingMinted env [(fixture, record)])

{- | What the booking of requests mints, the requests in the order of their output positions: each
approval and attestation once, and each proof burned.
-}
bookingMinted :: CheckpointEnv -> [(InceptionExport, RegistrationData)] -> MultiAsset
bookingMinted env requests =
    mconcat
        [ tokenValue (applicationPolicy env) (Tx.approval record) 1
            <> tokenValue (Tx.attestationPolicyId (deploymentOf env)) (Tx.attestationName (deploymentOf env) position record) 1
            <> tokenValue (envHashProofPolicy env) (Tx.inceptionProofName fixture) (-1)
        | (position, (fixture, record)) <- zip [0 ..] requests
        ]

{- | The output of a party's wallet that holds the attestation of a request booked alone: the
attestation named for its first output.
-}
heldAttestation :: CheckpointEnv -> Party -> Booking -> IO (TxIn, TxOut ConwayEra)
heldAttestation env party booking = do
    outputs <-
        withinSecs 30 "query the wallet for the attestation" $
            queryUTxOs (envProvider env) (partyAddr party)
    requireJust
        "no output of the wallet holds the attestation of the booking"
        ( find
            ( hasAsset
                (Tx.attestationPolicyId (deploymentOf env))
                (Tx.attestationName (deploymentOf env) 0 (bookingRecord booking))
                . snd
            )
            outputs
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
    blueprint <- lookupEnv "KERI_CHECKPOINT_BLUEPRINT"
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
    blueprintPath <- lookupEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT" >>= maybe (fail "historical attested blueprint missing") pure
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
        registerArgsForTok tok export_ = ["registry", "register"] <> node <> ["--wallet-skey", payerKeyFile] <> tokenFlags tok <> ["--kli-export", export_]
        -- the fold replays the registry's public history and is told the booked request
        foldArgsTok tok request =
            ["registry", "fold"]
                <> node
                <> ["--wallet-skey", folderKeyFile]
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
    payerText <- either fail pure (testAddressText genesisAddr)
    access <- facadeKoiosAccess socket payerText (SignerKeyFile payerKeyFile)
    opened <- openKoios (\_ -> pure ()) access >>= either (fail . renderKoiosStartFailure) pure
    deployed <- Deploy.deployRegistry (openedRuntime opened) (const (pure ())) (Deploy.DeployRequest terms historicalBlueprint genesisAddr Nothing) >>= either (fail . show) pure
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
            unless (rawInlineData delivered == Just (requestInitialDatum booking)) $ fail (name <> ": the delivered checkpoint does not carry the committed datum")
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
    -- the booking refused after the premint: the threshold spells a denominator of 700 digits, the booking declares more memory than a
    -- transaction may hold, the premint has settled and its fee is spent, the proof output is retained, the booking was not submitted
    longPath <- getDataFileName "deployment-test/fixtures/long-denominator-inception.cesr"
    (longCode, longOut, longErr) <- attempt "ckeri registry register of the long denominator" (registerArgsFor longPath)
    unless (longCode /= ExitSuccess) $ fail "the booking of a denominator of 700 digits was not refused"
    premintText <- requireJust "no premint transaction printed" (lineValue "premint-transaction" longOut)
    proofText <- requireJust "no proof output printed" (lineValue "proof-output" longOut)
    _ <- requireJust "no premint fee printed" (lineValue "premint-fee" longOut)
    unless (null (lineValue "booking-output" longOut)) $ fail "a booking output was printed for a refused booking"
    let said needle = unless (needle `isInfixOf` longErr) $ fail ("the refusal does not say " <> show needle <> ": " <> longErr)
    said "budget-exceeded: the declared units are"
    said "over in memory"
    when ("over in memory and steps" `isInfixOf` longErr) $ fail "the refusal names steps, which are within the limit"
    said "700 decimal digits as an integer"
    said "702 bytes"
    said "above 673 denominator digits is stated as not fitting"
    said "the booking was not submitted"
    said ("the premint of the hash proof settled: " <> premintText)
    said "its fee is spent"
    said ("the proof output " <> proofText <> " stays with the controller")
    when ("nothing was spent" `isInfixOf` longErr) $ fail "the refusal after the premint says nothing was spent"
    proofRef <- outputReferenceText proofText
    _ <- read' proofRef
    Dir.removeDirectoryRecursive scratch

-- ---------------------------------------------------------------------
-- The largest denominators the 1,024-byte event cap admits, in whole transactions
-- ---------------------------------------------------------------------

-- | The two current signers and the two next signers of the synthetic identity.
syntheticSigners :: Word8 -> ([SignKeyDSIGN Ed25519DSIGN], [SignKeyDSIGN Ed25519DSIGN])
syntheticSigners identity =
    ( [mkSignKey (BS.replicate 32 (0x71 + 4 * identity)), mkSignKey (BS.replicate 32 (0x72 + 4 * identity))]
    , [mkSignKey (BS.replicate 32 (0x73 + 4 * identity)), mkSignKey (BS.replicate 32 (0x74 + 4 * identity))]
    )

publicKeyOf :: SignKeyDSIGN Ed25519DSIGN -> ByteString
publicKeyOf = rawSerialiseVerKeyDSIGN . deriveVerKeyDSIGN

-- | The threshold text of the shape the bound is argued for: the weight 1 and the zero weight over a denominator of this many nines.
syntheticThresholdText :: Int -> ByteString
syntheticThresholdText digits = "[\"1\",\"0/" <> B8.replicate digits '9' <> "\"]"

syntheticThreshold :: Int -> Threshold
syntheticThreshold digits = Weighted [[Weight 1 1, Weight 0 (10 ^ digits - 1)]]

{- | A signed inception of the synthetic identity: two current keys under the threshold of this many digits, and either
two next keys under a count of two or none (the shape of the largest event). The said is the digest of the event with its
two digests blank, as a controller's software computes it.
-}
syntheticInception :: Word8 -> Int -> Bool -> InceptionExport
syntheticInception identity digits withNext =
    either (error . ("the synthetic inception is refused by the importer: " <>)) id (inceptionFromEvent raw (indexedSignaturesOver raw current) [])
  where
    (current, next) = syntheticSigners identity
    nextDigests = [blake3Hash (qb64Verkey (publicKeyOf signer)) | withNext, signer <- next]
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"icp\",\"d\":\""
            , said
            , "\",\"i\":\""
            , said
            , "\",\"s\":\"0\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) current)
            , ",\"nt\":\""
            , if withNext then "2" else "0"
            , "\",\"n\":"
            , listJson (map qb64Aid nextDigests)
            , ",\"bt\":\"0\",\"b\":[],\"c\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    aidRaw = blake3Hash (body blankSaid size)
    aidText = qb64Aid aidRaw
    raw = body aidText size

{- | The signed rotation of the synthetic identity: it reveals the two next keys under a threshold of this many digits, declares
no next keys, signed by both (the count of two the inception declared). Its successor key state, and the signatures.
-}
syntheticRotation :: Word8 -> Int -> InceptionExport -> (AdvanceEvidence, KeyStateView)
syntheticRotation identity digits inception =
    ( AdvanceEvidence raw [] [] (indexedSignaturesOver raw next) []
    , (inceptionDatum inception)
        { cdCurKeys = map publicKeyOf next
        , cdCurThreshold = syntheticThreshold digits
        , cdNextKeys = []
        , cdNextThreshold = Unweighted 0
        , cdSeq = 1
        , cdNativeSn = 1
        }
    )
  where
    (_, next) = syntheticSigners identity
    aidText = Text.encodeUtf8 (inceptionAid inception)
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"rot\",\"d\":\""
            , said
            , "\",\"i\":\""
            , aidText
            , "\",\"s\":\"1\",\"p\":\""
            , aidText
            , "\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) next)
            , ",\"nt\":\"0\",\"n\":[],\"bt\":\"0\",\"br\":[],\"ba\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

-- | The most digits a synthetic event of this shape holds at the 1,024-byte event cap, from the event with one digit (each digit is a byte).
largestSyntheticDigits :: ByteString -> Int
largestSyntheticDigits eventOfOneDigit = 1_024 - BS.length eventOfOneDigit + 1

{- | The largest denominators in whole transactions on the local chain (A-013, A-015): the booking and the fold of the largest
inception, and the attested advance of rotations of growing denominators, each evaluated as a whole transaction against the
transaction limits, the largest one that fits submitted and its successor read back. Every line is a measurement of a whole
transaction (its units by script, the sum of them with the margin the submission declares, the limits); none is an estimate.
-}
largeDenominatorJourney :: CheckpointEnv -> IO ()
largeDenominatorJourney env = do
    params <- withinSecs 30 "query the transaction limits" (queryProtocolParams (envProvider env))
    rotationIdentity <- maybe 0 read <$> lookupEnv "KERI_SYNTH_IDENTITY"
    let ExUnits limitMemory limitSteps = params ^. ppMaxTxExUnitsL
        provider = envProvider env
        bookingDigits = largestSyntheticDigits (reEventBytes (inceptionEvidence (syntheticInception 1 1 False)))
        rotationBase = syntheticInception rotationIdentity 1 True
        rotationDigits = largestSyntheticDigits (aeEventBytes (fst (syntheticRotation rotationIdentity 1 rotationBase)))
    dbg ("large denominators: limits " <> show (limitMemory, limitSteps) <> "; largest inception " <> show bookingDigits <> " digits, largest rotation " <> show rotationDigits <> " digits")
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env rotationBase
    references <- requireMoveReferences env
    let evaluateAt = evaluateOn rotationIdentity rotationBase checkpointRef registered
        evaluateOn identity base ref booked digits = do
            let (evidence, successor) = syntheticRotation identity digits base
            (tx, expected) <- buildRotationTxWith (advanceOp evidence) Map.empty env ref references booked successor
            let txBytes = BSL.length (serialize (eraProtVerLow @ConwayEra) (addKeyWitness genesisSignKey tx))
            observed <- withinSecs 120 ("evaluate the rotation of " <> show digits <> " digits") (evaluateTx provider (addKeyWitness genesisSignKey tx))
            let units = rights (Map.elems observed)
                failures = [purposeName p | (p, Left _) <- Map.toList observed]
                total@(ExUnits totalMemory totalSteps) = foldr addExUnits (ExUnits 0 0) units
                ExUnits marginMemory marginSteps = foldr (addExUnits . deterministicMargin) (ExUnits 0 0) units
                complete = null failures && Map.keysSet observed == expected
                fitsObserved = complete && totalMemory <= limitMemory && totalSteps <= limitSteps
                fitsMargin = complete && marginMemory <= limitMemory && marginSteps <= limitSteps
            dbg
                ( "large denominators: rotation of "
                    <> show digits
                    <> " digits (identity "
                    <> show identity
                    <> ", unsigned-evaluated transaction "
                    <> show txBytes
                    <> " bytes, fee "
                    <> show (tx ^. bodyTxL . feeTxBodyL)
                    <> "): units "
                    <> show [(purposeName p, u) | (p, Right u) <- Map.toList observed]
                    <> "; total "
                    <> show total
                    <> "; with the submission's margin "
                    <> show (marginMemory, marginSteps)
                    <> "; limits "
                    <> show (limitMemory, limitSteps)
                    <> (if null failures then "" else "; failed " <> show failures)
                    <> "; at the observed units: "
                    <> (if fitsObserved then "fits" else "does not fit")
                    <> "; at the submission's margin: "
                    <> (if fitsMargin then "fits" else "does not fit")
                )
            pure (fitsObserved, fitsMargin)
        -- the largest digit count of a monotone predicate, between one that holds and one that does not
        largestWhere holds low high
            | high - low <= 1 = pure low
            | otherwise = do
                let middle = (low + high) `div` 2
                ok <- holds middle
                if ok then largestWhere holds middle high else largestWhere holds low middle
        scan = filter (<= rotationDigits) [100, 300, 500, 550, 600, 650, rotationDigits]
    scanned <- traverse (\d -> (,) d <$> evaluateAt d) scan
    unless (all (fst . snd) (take 1 scanned)) $ fail "the smallest rotation of the scan does not fit a transaction"
    let lastWith pick = maximum [d | (d, r) <- scanned, pick r]
        firstWithout pick = minimum ([d | (d, r) <- scanned, not (pick r)] <> [rotationDigits + 1])
        cutoffOf pick = if firstWithout pick > rotationDigits then pure rotationDigits else largestWhere (fmap pick . evaluateAt) (lastWith pick) (firstWithout pick)
    cutoffObserved <- cutoffOf fst
    cutoffMargin <- cutoffOf snd
    dbg ("large denominators: the largest rotation that fits at its observed units has " <> show cutoffObserved <> " digits; at the submission's margin, " <> show cutoffMargin <> " digits; the largest admitted rotation has " <> show rotationDigits)
    -- every digit count from 540 up, evaluated one by one: the cost depends on the digits of the event as well as on their count,
    -- so no monotonicity is assumed; the verdicts at the observed units and at the margin are all reported
    let exhaustive = filter (<= rotationDigits) [540 .. 664]
    swept <- traverse (\d -> (,) d <$> evaluateAt d) exhaustive
    dbg ("large denominators: at the observed units, fits " <> show [d | (d, (True, _)) <- swept] <> "; does not fit " <> show [d | (d, (False, _)) <- swept])
    dbg ("large denominators: at the submission's margin, fits " <> show [d | (d, (_, True)) <- swept] <> "; does not fit " <> show [d | (d, (_, False)) <- swept])
    -- the largest that fits with the margin the submission declares, submitted
    let (evidence, successor) = syntheticRotation rotationIdentity cutoffMargin rotationBase
    txId <- submitTwoPassRotation (advanceOp evidence) env ("attested advance of " <> show cutoffMargin <> " digits") checkpointRef references registered successor
    settled <-
        pollOutput provider txId [0, 1] (holdsCheckpointToken env successor)
            >>= requireJust "the largest rotation that fits did not settle"
    successorFacts <- requireJust "the rotation is not an advance of the live checkpoint" (rotatedLive (checkpointFacts registered) successor)
    unless (extractDatum (snd settled) == Just (V2 successorFacts)) $ fail "the successor the node holds is not the datum the largest rotation writes"
    dbg ("large denominators: the rotation of " <> show cutoffMargin <> " digits settled, tx " <> show txId)
    -- the bookings: each of a growing denominator is a whole transaction (the library's booking, two-pass, submitted, with the margin);
    -- the first that does not fit is the whole transaction over the limit
    let bookAt digits = do
            let inception = syntheticInception (fromIntegral (digits `mod` 40) + 2) digits False
            outcome <- try @IOException (bookRegistration env inception)
            case outcome of
                Right _ -> dbg ("large denominators: booking of " <> show digits <> " digits: submitted and settled") >> pure True
                Left failure -> dbg ("large denominators: booking of " <> show digits <> " digits: " <> show failure) >> pure False
    bookingFits <- traverse (\d -> (,) d <$> bookAt d) (filter (<= bookingDigits) [500, 600, 650, 680, 700, bookingDigits])
    let bookedOk = [d | (d, True) <- bookingFits]
        bookedOver = [d | (d, False) <- bookingFits]
    cutoffBooking <-
        if null bookedOver
            then pure bookingDigits
            else largestWhere bookAt (if null bookedOk then 1 else maximum bookedOk) (minimum bookedOver)
    dbg ("large denominators: the largest booking that fits at the submission's margin has " <> show cutoffBooking <> " digits; the largest admitted inception has " <> show bookingDigits)
    -- the limits the builder states (A-016) are measurements: the journey holds the measurement to them
    when (cutoffBooking < bookingDigits) $
        dbg ("large denominators: BLOCKED (reported, not a failure of the journey): the booking of the largest admitted inception (" <> show bookingDigits <> " digits) does not fit a transaction at the submission's margin; the largest that fits has " <> show cutoffBooking <> " digits")
    unless (cutoffBooking >= bookingDenominatorLimit) $
        fail ("the largest booking that fits (" <> show cutoffBooking <> " digits) is below the limit the builder states (" <> show bookingDenominatorLimit <> ")")
    unless (cutoffMargin >= rotationDenominatorLimit) $
        fail ("the largest rotation that fits (" <> show cutoffMargin <> " digits) is below the limit the builder states (" <> show rotationDenominatorLimit <> ")")

-- ---------------------------------------------------------------------------------------------------------------------
-- #699: the margins of a rotation and a freeze with one more reference input
-- ---------------------------------------------------------------------------------------------------------------------

-- | The execution units of each redeemer of a transaction, by purpose.
type MarginUnits = Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits

-- | The registry record the measurement places on the devnet: an output holding one marker token and an inline datum.
data RegistryRecord = RegistryRecord
    { rrOutput :: !(TxIn, TxOut ConwayEra)
    , rrMarkerPolicy :: !PolicyID
    , rrDatum :: !PLC.Data
    }

{- | The first transaction of a family (one for each number of extra lovelace) whose id is the wanted one. A transaction's id is part of the script
context its scripts read, and the ids of a run depend on its clock: the order of ids that matters to a measurement is fixed by construction, not left
to the run.
-}
groundTx :: String -> (Integer -> Either String ConwayTx) -> (TxId -> Bool) -> IO ConwayTx
groundTx label family wanted = go 0
  where
    go extra
        | extra > 20_000 = fail (label <> ": no transaction of the family has the wanted id")
        | otherwise = case family extra of
            Left failure -> fail failure
            Right tx
                | wanted (txIdTx tx) -> dbg ("[#699] GROUND " <> label <> ": the id wanted after " <> show extra <> " extra lovelace") >> pure tx
                | otherwise -> go (extra + 1)

-- | The party that pays the measured transactions: a key of its own, whose wallet is one output of lovelace alone.
measurementParty :: Word8 -> Party
measurementParty tag = Party (Addr Testnet (KeyHashObj (keyHashFromSignKey key)) StakeRefNull) key
  where
    key = mkSignKey (BS.replicate 32 tag)

{- | Fund a measurement payer with one output whose id sorts on the wanted side of the checkpoint the move spends: the transaction's inputs are
sorted by id and the scripts' cost depends on that order, so the order is fixed by construction. Returns once the output is on the chain.
-}
fundMeasurementPayer :: CheckpointEnv -> String -> Party -> TxIn -> Ordering -> IO ()
fundMeasurementPayer env label payer spent wanted = do
    params <- withinSecs 30 (label <> ": query parameters") (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 (label <> ": query wallet") (queryUTxOs (envProvider env) (envOwner env))
    funding <- requireJust (label <> ": no plain wallet output funds the payer") (largestFirst (filter (plainFunding . snd) wallet))
    let family extra =
            Bifunctor.bimap
                (((label <> ": balance failed: ") <>) . show)
                balancedTx
                (balanceTx params [funding] [] (envOwner env) (mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (partyAddr payer) (inject (Coin (100_000_000 + extra)))))))
    tx <- groundTx label family (\txId -> compare (TxIn txId (TxIx 0)) spent == wanted)
    txId <- submitSettling env label tx
    _ <- pollOutput (envProvider env) txId [0] (const True) >>= requireJust (label <> ": the payer's output did not settle")
    dbg ("[#699] PAYER " <> label <> ": " <> show (TxIn txId (TxIx 0)) <> " sorts " <> show wanted <> " the checkpoint " <> show spent)

-- | The name of the marker token of the registry record.
recordMarkerName :: ByteString
recordMarkerName = "registry-record"

{- | The datum of the record: the registry identity (the state policy and the registry's name), the state script hash, the
application policy, the registry's seed reference and the checkpoint policy. The singular#855 record names the first
three at least.
-}
registryRecordDatum :: CheckpointEnv -> PLC.Data
registryRecordDatum env =
    PLC.Constr
        0
        [ PLC.Constr 0 [PLC.B (registryStatePolicy (registryIdentity env)), PLC.B (registryName (registryIdentity env))]
        , PLC.B (scriptHashBytes (envStateHash env))
        , PLC.B (policyBytes (applicationPolicy env))
        , PLC.Constr 0 [PLC.B (outputTransactionId (registrySeed env)), PLC.I (outputIndex (registrySeed env))]
        , PLC.B (policyBytes (envCheckpointPolicy env))
        ]

-- | An output that may fund a transaction: lovelace alone, no datum, no reference script.
plainFunding :: TxOut ConwayEra -> Bool
plainFunding out =
    out ^. referenceScriptTxOutL == SNothing
        && out ^. datumTxOutL == Ledger.NoDatum
        && (let MaryValue _ assets = out ^. valueTxOutL in assets == mempty)

-- | Place the registry record on the devnet: one transaction mints the marker token under a native script of the owner's key and pays it, with the datum, to the owner's address.
placeRegistryRecord :: CheckpointEnv -> [TxIn] -> IO RegistryRecord
placeRegistryRecord env others = do
    params <- withinSecs 30 "record: query parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "record: query wallet" (queryUTxOs (envProvider env) (envOwner env))
    funding <- requireJust "record: no plain wallet output funds the record" (largestFirst (filter (plainFunding . snd) wallet))
    let script = fromNativeScript (RequireSignature (asWitness (keyHashFromSignKey genesisSignKey))) :: Script ConwayEra
        policy = PolicyID (hashScript @ConwayEra script)
        datum = registryRecordDatum env
        marker = tokenValue policy recordMarkerName 1
        withCoin coin =
            mkBasicTxOut (envOwner env) (MaryValue (Coin coin) marker)
                & datumTxOutL .~ mkInlineDatum datum
        settle coin = max coin (unCoin (getMinCoinTxOut params (withCoin coin)))
        minimumCoin = settle (settle (settle 0))
        family extra =
            let body =
                    mkBasicTxBody
                        & outputsTxBodyL .~ StrictSeq.singleton (withCoin (minimumCoin + extra))
                        & mintTxBodyL .~ marker
                tx = mkBasicTx body & witsTxL . scriptTxWitsL .~ Map.singleton (hashScript script) script
             in Bifunctor.bimap (("record: balance failed: " <>) . show) balancedTx (balanceTx params [funding] [] (envOwner env) tx)
    -- the order of the ids of the reference inputs is part of what the scripts read: the record's id is ground to sort ahead of every other
    -- reference input, the place at which the change policy pays most for it
    balanced <- groundTx "the registry record" family (\txId -> all (TxIn txId (TxIx 0) <) others)
    txId <- submitSettling env "registry record placement" balanced
    utxo <- pollOutput (envProvider env) txId [0] (const True) >>= requireJust "the registry record did not settle"
    let datumBytes = BSL.length (serialize (eraProtVerLow @ConwayEra) (ledgerData datum))
    dbg
        ( "[#699] RECORD tx="
            <> show txId
            <> " lovelace="
            <> show (unCoin (snd utxo ^. coinTxOutL))
            <> " datum-cbor-bytes="
            <> show datumBytes
            <> " fields=(registry identity {state policy 28 B, name "
            <> show (BS.length (registryName (registryIdentity env)))
            <> " B}, state script hash 28 B, application policy 28 B, seed reference {tx id 32 B, index}, checkpoint policy 28 B)"
            <> " marker="
            <> show policy
            <> "."
            <> show recordMarkerName
            <> " output-cbor-bytes="
            <> show (BSL.length (serialize (eraProtVerLow @ConwayEra) (snd utxo)))
        )
    pure RegistryRecord{rrOutput = utxo, rrMarkerPolicy = policy, rrDatum = datum}

-- | The lookup spike: the script of the Aiken project of the spike, as a script the ledger runs.
data LookupSpike = LookupSpike
    { lsScript :: !(Script ConwayEra)
    , lsHash :: !ScriptHash
    , lsProgramBytes :: !Int
    }

-- | Load the spike from the blueprint the variable names, and register its credential (its publish handler accepts the registration).
loadLookupSpike :: CheckpointEnv -> IO LookupSpike
loadLookupSpike env = do
    path <- lookupEnv "KERI_RECORD_LOOKUP_BLUEPRINT" >>= maybe (fail "KERI_RECORD_LOOKUP_BLUEPRINT not set") pure
    blueprint <- loadBlueprint path >>= either fail pure
    program <- requireJust "the spike's blueprint has no record_lookup withdraw validator" (extractCompiledCodeExact "record_lookup.record_lookup.withdraw" blueprint)
    let spike = LookupSpike (mkCageScript program) (computeScriptHash program) (SBS.length program)
    _ <- registerObserverStakeCredential env (lsHash spike) (lsScript spike) Nothing "record_lookup"
    dbg ("[#699] SPIKE script-hash=" <> show (lsHash spike) <> " program-bytes=" <> show (lsProgramBytes spike))
    pure spike

-- | What the lookup adds to a transaction: a zero withdrawal of the spike's credential, asking for the record by its marker.
data LookupAddition = LookupAddition
    { laSpike :: !LookupSpike
    , laRecord :: !RegistryRecord
    , laScanAll :: !Bool
    }

lookupPurpose :: ConwayPlutusPurpose AsIx ConwayEra
lookupPurpose = ConwayRewarding (AsIx 0)

lookupRedeemer :: CheckpointEnv -> LookupAddition -> PLC.Data
lookupRedeemer env addition =
    PLC.Constr
        0
        [ PLC.B (policyBytes (rrMarkerPolicy (laRecord addition)))
        , PLC.B recordMarkerName
        , PLC.B (scriptHashBytes (envStateHash env))
        , PLC.B (policyBytes (applicationPolicy env))
        , PLC.Constr (if laScanAll addition then 1 else 0) []
        ]

{- | The library's transaction with one more reference input and, optionally, the lookup, balanced again: the change output
and the fee are removed and priced anew by the same balancer the library uses. Nothing else of the transaction changes.
-}
rebalanceWith ::
    CheckpointEnv ->
    Party ->
    MarginUnits ->
    [(TxIn, TxOut ConwayEra)] ->
    Maybe LookupAddition ->
    ConwayTx ->
    IO ConwayTx
rebalanceWith env party budgets extra addition built = do
    params <- withinSecs 30 "rebalance: query parameters" (queryProtocolParams (envProvider env))
    let body = built ^. bodyTxL
        outs = toList (body ^. outputsTxBodyL)
    spent <- Map.toList <$> withinSecs 30 "rebalance: query the inputs" (queryUTxOByTxIn (envProvider env) (body ^. inputsTxBodyL))
    references <- Map.toList <$> withinSecs 30 "rebalance: query the reference inputs" (queryUTxOByTxIn (envProvider env) (body ^. referenceInputsTxBodyL))
    unless (length spent == Set.size (body ^. inputsTxBodyL)) $ fail "rebalance: an input of the transaction is unknown to the node"
    let Redeemers original = built ^. witsTxL . rdmrsTxWitsL
        redeemers =
            Redeemers $
                maybe
                    original
                    (\a -> Map.insert lookupPurpose (ledgerData (lookupRedeemer env a), Map.findWithDefault scriptExUnits lookupPurpose budgets) original)
                    addition
        account spike = AccountAddress Testnet (AccountId (ScriptHashObj (lsHash spike)))
        template =
            built
                & bodyTxL . inputsTxBodyL .~ Set.empty
                & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList (take (length outs - 1) outs)
                & bodyTxL . feeTxBodyL .~ Coin 0
                & bodyTxL . referenceInputsTxBodyL .~ (body ^. referenceInputsTxBodyL <> Set.fromList (map fst extra))
                & bodyTxL . collateralReturnTxBodyL .~ SNothing
                & bodyTxL . totalCollateralTxBodyL .~ SNothing
                & bodyTxL . scriptIntegrityHashTxBodyL .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
                & bodyTxL . withdrawalsTxBodyL
                    .~ maybe (body ^. withdrawalsTxBodyL) (\a -> Withdrawals (Map.singleton (account (laSpike a)) (Coin 0))) addition
                & witsTxL . rdmrsTxWitsL .~ redeemers
                & witsTxL . scriptTxWitsL %~ maybe id (\a -> Map.insert (lsHash (laSpike a)) (lsScript (laSpike a))) addition
    result <-
        either
            (fail . ("rebalance: the balancer refused: " <>) . show)
            pure
            (balanceTxWith params spent (CollateralUtxos []) (references <> extra) (partyAddr party) Nothing template)
    pure (balancedTx result)

-- | One measured transaction: the signed final body of a two-pass build, the units the node's evaluation gave it and the units it declares.
data Measured = Measured
    { mdSize :: !Int
    , mdFee :: !Integer
    , mdObserved :: !MarginUnits
    , mdDeclared :: !MarginUnits
    , mdReferenceBytes :: !Int
    , mdReferences :: ![TxIn]
    , mdLabels :: !(Map.Map (ConwayPlutusPurpose AsIx ConwayEra) String)
    }

-- | The script a redeemer runs, by its purpose in the transaction.
purposeScriptName :: CheckpointEnv -> ConwayTx -> ConwayPlutusPurpose AsIx ConwayEra -> String
purposeScriptName env tx purpose = case purpose of
    ConwaySpending _ -> "checkpoint validator (spend)"
    ConwayMinting (AsIx index) ->
        let MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
            policy = Map.keys minted !! fromIntegral index
         in if policy == PolicyID (artifactScriptHash (attestationChange (envPolicies env)))
                then "change policy (mint)"
                else
                    if policy == PolicyID (artifactScriptHash (attestationFact (envPolicies env)))
                        then "fact policy (mint)"
                        else "mint of " <> show policy
    ConwayRewarding _ -> "record lookup (zero withdrawal)"
    other -> purposeName other

addUnits :: MarginUnits -> ExUnits
addUnits = foldr addExUnits (ExUnits 0 0) . Map.elems

{- | Build a transaction as a submission does, without submitting: a discovery pass at the default budgets, the units the node
evaluates, the final pass declaring them with the repository's margin, and the final body signed and evaluated again.
-}
measureTwoPass ::
    CheckpointEnv ->
    Party ->
    String ->
    (MarginUnits -> IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))) ->
    IO (Either String Measured)
measureTwoPass env party label build = do
    outcome <- try @SomeException $ do
        (discovery, expected) <- withinSecs 90 (label <> ": build discovery binding") (build Map.empty)
        discoveryObserved <- withinSecs 120 (label <> ": evaluate discovery binding") (evaluateTx (envProvider env) (addKeyWitness (partyKey party) discovery))
        discoveryUnits <- requireExactAllRight (label <> ": discovery") expected discoveryObserved
        let finalBudgets = Map.map deterministicMargin discoveryUnits
        (final, finalExpected) <- withinSecs 90 (label <> ": rebuild final binding") (build finalBudgets)
        unless (finalExpected == expected) $ fail (label <> ": final purpose set changed after budget binding")
        let signed = addKeyWitness (partyKey party) final
            bytes = serialize (eraProtVerLow @ConwayEra) signed
        finalObserved <- withinSecs 120 (label <> ": evaluate final binding") (evaluateTx (envProvider env) signed)
        finalUnits <- requireExactAllRight (label <> ": final") expected finalObserved
        references <-
            Map.toList <$> withinSecs 30 (label <> ": query the reference inputs") (queryUTxOByTxIn (envProvider env) (final ^. bodyTxL . referenceInputsTxBodyL))
        pure
            Measured
                { mdSize = fromIntegral (BSL.length bytes)
                , mdFee = unCoin (final ^. bodyTxL . feeTxBodyL)
                , mdObserved = finalUnits
                , mdDeclared = finalBudgets
                , mdReferenceBytes = refScriptsSize (final ^. bodyTxL . referenceInputsTxBodyL) references
                , mdReferences = Set.toAscList (final ^. bodyTxL . referenceInputsTxBodyL)
                , mdLabels = Map.fromSet (purposeScriptName env final) expected
                }
    pure (Bifunctor.first (\failure -> label <> ": " <> show failure) outcome)

-- | The limits a margin is taken against, as the node states them.
data MarginLimits = MarginLimits
    { mlSize :: !Integer
    , mlMemory :: !Integer
    , mlSteps :: !Integer
    , mlReferenceBytes :: !Integer
    }

readMarginLimits :: CheckpointEnv -> IO MarginLimits
readMarginLimits env = do
    params <- withinSecs 30 "limits: query parameters" (queryProtocolParams (envProvider env))
    let ExUnits memory steps = params ^. ppMaxTxExUnitsL
        limits =
            MarginLimits
                { mlSize = fromIntegral (params ^. ppMaxTxSizeL)
                , mlMemory = toInteger memory
                , mlSteps = toInteger steps
                , mlReferenceBytes = fromIntegral (params ^. ppMaxRefScriptSizePerTxG)
                }
    dbg
        ( "[#699] LIMITS devnet (read from the node): max-tx-size="
            <> show (mlSize limits)
            <> " max-tx-ex-units=("
            <> show (mlMemory limits)
            <> ","
            <> show (mlSteps limits)
            <> ") max-reference-script-bytes-per-tx="
            <> show (mlReferenceBytes limits)
        )
    pure limits

-- | A row of the margins table: what a variant of a transaction uses and what is left of each limit.
reportMargin :: MarginLimits -> String -> String -> Int -> Int -> ExUnits -> ExUnits -> IO ()
reportMargin limits name variant size referenceBytes observed declared =
    dbg
        ( "[#699] TABLE | "
            <> name
            <> " | "
            <> variant
            <> " | size "
            <> show size
            <> " (left "
            <> show (mlSize limits - toInteger size)
            <> ") | evaluated memory "
            <> show (exMemory observed)
            <> " (left "
            <> show (mlMemory limits - exMemory observed)
            <> ") steps "
            <> show (exSteps observed)
            <> " (left "
            <> show (mlSteps limits - exSteps observed)
            <> ") | declared memory "
            <> show (exMemory declared)
            <> " (left "
            <> show (mlMemory limits - exMemory declared)
            <> ") steps "
            <> show (exSteps declared)
            <> " (left "
            <> show (mlSteps limits - exSteps declared)
            <> ") | reference script bytes "
            <> show referenceBytes
            <> " (left "
            <> show (mlReferenceBytes limits - toInteger referenceBytes)
            <> ")"
        )

exMemory, exSteps :: ExUnits -> Integer
exMemory (ExUnits memory _) = toInteger memory
exSteps (ExUnits _ steps) = toInteger steps

-- | The redeemers of a measured transaction, one line each.
reportRedeemers :: String -> String -> Measured -> IO ()
reportRedeemers name variant measured =
    forM_ (Map.toList (mdObserved measured)) $ \(purpose, observed) ->
        dbg
            ( "[#699] REDEEMER | "
                <> name
                <> " | "
                <> variant
                <> " | "
                <> Map.findWithDefault (show purpose) purpose (mdLabels measured)
                <> " | evaluated "
                <> showUnits observed
                <> " | declared "
                <> maybe "none" showUnits (Map.lookup purpose (mdDeclared measured))
            )

showUnits :: ExUnits -> String
showUnits (ExUnits memory steps) = "memory " <> show memory <> " steps " <> show steps

{- | The measurement of one move (a rotation or a freeze) of the attested generation: today, with the record as one more reference input,
with the record and the lookup (early exit, and scanning the whole list), and the estimate of the generic shape: today and the record, with
the lookup once for each of the checkpoint validator and the change policy.
-}
measureMargins ::
    CheckpointEnv ->
    Party ->
    Party ->
    String ->
    RegistryRecord ->
    LookupSpike ->
    (Party -> MarginBuild) ->
    IO (Maybe ([(String, MarginBuild, Measured)], ExUnits))
measureMargins env payer otherSide name record spike buildFor = do
    limits <- readMarginLimits env
    let build = buildFor payer
    -- the control of the re-balancing: with nothing added it gives back the very bytes the library built
    (library, _) <- withinSecs 90 (name <> ": build the control") (build Map.empty)
    again <- rebalanceWith env payer Map.empty [] Nothing library
    let bytesOf = serialize (eraProtVerLow @ConwayEra)
    unless (bytesOf again == bytesOf library) $
        fail (name <> ": CONTROL FAILED: re-balancing the library's transaction without the record does not reproduce it (" <> show (BSL.length (bytesOf library), BSL.length (bytesOf again)) <> " bytes)")
    dbg ("[#699] CONTROL " <> name <> ": re-balancing the library's transaction with nothing added reproduces it byte for byte (" <> show (BSL.length (bytesOf library)) <> " bytes unsigned)")
    let withRecord party budgets = do
            (tx, expected) <- buildFor party budgets
            tx' <- rebalanceWith env party budgets [rrOutput record] Nothing tx
            pure (tx', expected)
        withLookup scanAll party budgets = do
            (tx, expected) <- buildFor party budgets
            tx' <- rebalanceWith env party budgets [rrOutput record] (Just (LookupAddition spike record scanAll)) tx
            pure (tx', Set.insert lookupPurpose expected)
        -- the variants of the table, and the one that stops at the record, whose cost depends on the place of the record and is a note beside it
        variants =
            [ ("today", True, buildFor payer)
            , ("record input", True, withRecord payer)
            , ("record input and lookup, whole list", True, withLookup True payer)
            , ("record input and lookup, early exit", False, withLookup False payer)
            ]
    measured <- forM variants $ \(variant, inTable, builder) -> do
        result <- measureTwoPass env payer (name <> " / " <> variant) builder
        case result of
            Left failure -> dbg ("[#699] FAILED " <> name <> " | " <> variant <> " | " <> failure) >> pure Nothing
            Right m -> do
                dbg
                    ( "[#699] MEASURED | "
                        <> name
                        <> " | "
                        <> variant
                        <> " | size "
                        <> show (mdSize m)
                        <> " | fee "
                        <> show (mdFee m)
                        <> " | reference inputs "
                        <> show (length (mdReferences m))
                        <> " "
                        <> show (mdReferences m)
                        <> " | purposes "
                        <> show (Map.elems (mdLabels m))
                    )
                if inTable
                    then do
                        reportRedeemers name variant m
                        reportMargin limits name variant (mdSize m) (mdReferenceBytes m) (addUnits (mdObserved m)) (addUnits (mdDeclared m))
                    else dbg ("[#699] NOTE " <> name <> " | " <> variant <> " (outside the table: the cost depends on the place of the record in the list) | lookup " <> showUnits (Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved m)))
                pure (Just m)
    case measured of
        [Just today, Just withInput, Just whole, Just early] -> do
            -- the generic shape: the record input as measured, and the lookup once for each script that would read the record
            let lookupUnits m = Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved m)
                (estimated, declaredEstimate) = genericEstimate withInput whole
            reportMargin limits name "generic shape estimate (record input and two lookups, each scanning the whole list)" (mdSize withInput) (mdReferenceBytes withInput + 2 * lsProgramBytes spike) (addUnits estimated) (addUnits declaredEstimate)
            dbg ("[#699] LOOKUP " <> name <> " | whole list " <> showUnits (lookupUnits whole) <> " | early exit, run-dependent and outside the table " <> showUnits (lookupUnits early))
            let generic = addUnits declaredEstimate
                base = addUnits (mdDeclared today)
                delta = ExUnits (fromInteger (exMemory generic - exMemory base)) (fromInteger (exSteps generic - exSteps base))
            dbg ("[#699] GENERIC-DELTA " <> name <> " | the declared units the generic shape adds to today, lookup scanning the whole list: " <> showUnits delta)
            -- the other order of the inputs, a note beside the table: the payer's output sorting on the other side of the checkpoint
            forM_ [("today", buildFor otherSide), ("record input", withRecord otherSide)] $ \(variant, builder) -> do
                other <- measureTwoPass env otherSide (name <> " / " <> variant <> " / the payer's output sorts the other side") builder
                dbg
                    ( "[#699] ORDER-NOTE "
                        <> name
                        <> " | "
                        <> variant
                        <> " | the payer's output sorts on the other side of the checkpoint: "
                        <> either id (\m -> "size " <> show (mdSize m) <> ", evaluated " <> showUnits (addUnits (mdObserved m)) <> ", declared " <> showUnits (addUnits (mdDeclared m))) other
                    )
            pure (Just ([("today", build, today), ("record input", withRecord payer, withInput), ("record input and lookup, early exit", withLookup False payer, early), ("record input and lookup, whole list", withLookup True payer, whole)], delta))
        _ -> pure Nothing

type MarginBuild = MarginUnits -> IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))

{- | The units of the generic shape for one run of the lookup: the units of the transaction with the record input, and the lookup's units
added once to each script that would read the record (the checkpoint validator and the change policy), the observed units and the units
declared with the submission's margin.
-}
genericEstimate :: Measured -> Measured -> (MarginUnits, MarginUnits)
genericEstimate withInput lookupRun = (observed, Map.map deterministicMargin observed)
  where
    lookupUnits = Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved lookupRun)
    readsRecord purpose = Map.findWithDefault "" purpose (mdLabels withInput) `elem` ["checkpoint validator (spend)", "change policy (mint)"]
    observed =
        Map.mapWithKey
            (\purpose units -> if readsRecord purpose then addExUnits units lookupUnits else units)
            (mdObserved withInput)

{- | The joint-witness story the product's route reads: a keripy export of an inception with five witnesses and two later rotations.
Its bytes are what the advance command is given.
-}
loadProtectedStory :: IO (ByteString, InceptionExport)
loadProtectedStory = do
    path <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    bytes <- BS.readFile path
    opening <- either fail pure (parseInceptionExport bytes)
    pure (bytes, opening)

{- | The move of the product's route over a live checkpoint of a protected registry: the writer events the chain carries for it, the
export, and the registry's bound of equivocating witnesses give the rotation and the joint witness receipts of the move.
-}
planProtectedMove ::
    CheckpointEnv -> ByteString -> [ByteString] -> CheckpointInput -> IO (Tx.CheckpointMove, RotationExport)
planProtectedMove env export writer input =
    either (fail . ("the product's plan of the move refuses: " <>) . show) pure $
        planAdvanceFor (registryMaxEquivocators (envTerms env)) export writer (envOwner env) (checkpointUtxo input)

-- | The two moves of a protected registry's checkpoint: a rotation and a freeze.
data ProtectedKind = ProtectedAdvance | ProtectedFreeze

{- | The transaction of a move of a protected registry, built as the product builds it: the checkpoint, fact and change scripts and the
authenticated configuration of the registry by reference, and the joint change redeemer carrying the outgoing receipts.
-}
buildProtectedMoveTx ::
    CheckpointEnv ->
    Party ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    ProtectedKind ->
    Tx.CheckpointMove ->
    MarginUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildProtectedMoveTx env party checkpointRef references kind move budgets = do
    params <- withinSecs 30 "query the move's protocol parameters" (queryProtocolParams (envProvider env))
    payer <- payerOf env party
    configuration <- requireJust "the registry holds no configuration record" (envConfiguration env)
    let attested =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRef
                , Tx.attestedFactScript = mrFact references
                , Tx.attestedConfiguration = Just configuration
                , Tx.attestedChangeScript = mrChange references
                }
    either (fail . show) pure $ case kind of
        ProtectedAdvance -> Tx.advanceAttested params (deploymentOf env) attested payer move Keep budgets
        ProtectedFreeze -> Tx.freezeAttested params (deploymentOf env) attested payer move budgets

-- | The five witnesses of the synthetic protected identity.
syntheticWitnessSigners :: Word8 -> [SignKeyDSIGN Ed25519DSIGN]
syntheticWitnessSigners identity = [mkSignKey (BS.replicate 32 (0x10 + 8 * identity + k)) | k <- [0 .. 4]]

-- | A witness as KERI writes it: the basic prefix, the same 44 characters as a controller key under another code.
witnessText :: SignKeyDSIGN Ed25519DSIGN -> ByteString
witnessText signer = "B" <> BS.drop 1 (qb64Verkey (publicKeyOf signer))

{- | The synthetic inception of 'syntheticInception' under five witnesses that all receipt it (a tally of five), the shape of the joint
witness story.
-}
protectedSyntheticInception :: Word8 -> Int -> InceptionExport
protectedSyntheticInception identity digits =
    either (error . ("the synthetic protected inception is refused by the importer: " <>)) id (inceptionFromEvent raw (indexedSignaturesOver raw current) (indexedSignaturesOver raw witnesses))
  where
    (current, next) = syntheticSigners identity
    witnesses = syntheticWitnessSigners identity
    nextDigests = [blake3Hash (qb64Verkey (publicKeyOf signer)) | signer <- next]
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"icp\",\"d\":\""
            , said
            , "\",\"i\":\""
            , said
            , "\",\"s\":\"0\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) current)
            , ",\"nt\":\"2\",\"n\":"
            , listJson (map qb64Aid nextDigests)
            , ",\"bt\":\"5\",\"b\":"
            , listJson (map witnessText witnesses)
            , ",\"c\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

{- | The synthetic rotation of 'syntheticRotation' over the witnessed inception: the five witnesses receipt it, as new witnesses of
the successor and as the outgoing witnesses of the joint evidence. Its evidence, its successor key state and its outgoing receipts.
-}
protectedSyntheticRotation :: Word8 -> Int -> InceptionExport -> (AdvanceEvidence, KeyStateView, [(Int, ByteString)])
protectedSyntheticRotation identity digits inception =
    ( AdvanceEvidence raw [] [] (indexedSignaturesOver raw next) receipts
    , (inceptionDatum inception)
        { cdCurKeys = map publicKeyOf next
        , cdCurThreshold = syntheticThreshold digits
        , cdNextKeys = []
        , cdNextThreshold = Unweighted 0
        , cdSeq = 1
        , cdNativeSn = 1
        }
    , receipts
    )
  where
    (_, next) = syntheticSigners identity
    receipts = indexedSignaturesOver raw (syntheticWitnessSigners identity)
    aidText = Text.encodeUtf8 (inceptionAid inception)
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"rot\",\"d\":\""
            , said
            , "\",\"i\":\""
            , aidText
            , "\",\"s\":\"1\",\"p\":\""
            , aidText
            , "\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) next)
            , ",\"nt\":\"0\",\"n\":[],\"bt\":\"5\",\"br\":[],\"ba\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

-- | The reference inputs a move reads today: the three published scripts and the registry's configuration record.
moveReferenceIds :: CheckpointEnv -> (TxIn, TxOut ConwayEra) -> MoveReferences -> [TxIn]
moveReferenceIds env checkpointRef references =
    [fst checkpointRef, fst (mrFact references), fst (mrChange references)] <> map fst (maybe [] pure (envConfiguration env))

{- | What a measurement of a move places on the devnet before the move is built, so that the transactions' ids, which the scripts read, are in an
order fixed by construction: the registry record, whose id sorts ahead of every reference input of the move, and two payers whose single output
sorts before (the order in which the scripts cost most, which the table is measured with) and after (a note beside it) the checkpoint the move spends.
-}
prepareMeasurement :: CheckpointEnv -> [TxIn] -> TxIn -> IO (RegistryRecord, LookupSpike, Party, Party)
prepareMeasurement env referenceIds spent = do
    record <- placeRegistryRecord env referenceIds
    spike <- loadLookupSpike env
    let before = measurementParty 0xA1
        after = measurementParty 0xA2
    fundMeasurementPayer env "payer before the checkpoint" before spent LT
    fundMeasurementPayer env "payer after the checkpoint" after spent GT
    pure (record, spike, before, after)

-- | The rotation of the joint witness story, measured on its own devnet with a protected registry.
referenceInputMarginsRotationFixture :: CheckpointEnv -> IO ()
referenceInputMarginsRotationFixture env = do
    (bytes, opening) <- loadProtectedStory
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env opening
    references <- requireMoveReferences env
    (move, rotation) <- planProtectedMove env bytes [reEventBytes (inceptionEvidence opening)] registered
    let builder party = buildProtectedMoveTx env party checkpointRef references ProtectedAdvance move
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo registered))
    measured <- measureMargins env payer otherSide "rotation (story fixture)" record spike builder
    submitMeasuredShape env payer "rotation (story fixture)" measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env (rotationDatum rotation))

{- | The freeze of the joint witness story, measured on its own devnet with a protected registry: the first rotation is advanced (the
premium leaves the pool, which drops below it), then the second rotation of the export is presented as a freeze.
-}
referenceInputMarginsFreeze :: CheckpointEnv -> IO ()
referenceInputMarginsFreeze env = do
    (bytes, opening) <- loadProtectedStory
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env opening
    references <- requireMoveReferences env
    let opened = [reEventBytes (inceptionEvidence opening)]
    (firstMove, firstRotation) <- planProtectedMove env bytes opened registered
    firstTxId <- submitTwoPassWith env "Freeze setup Advance" (buildProtectedMoveTx env (ownerParty env) checkpointRef references ProtectedAdvance firstMove)
    firstUtxo <-
        pollOutput (envProvider env) firstTxId [0, 1] (holdsCheckpointToken env (rotationDatum firstRotation))
            >>= requireJust "Freeze setup Advance did not settle"
    advanced <- settledAdvance env "Freeze setup Advance" registered (rotationDatum firstRotation) firstTxId firstUtxo
    (_, secondRotation) <- planProtectedMove env bytes (opened <> [aeEventBytes (rotationEvidence firstRotation)]) advanced
    frozen <- requireJust "the advanced checkpoint cannot be frozen" (frozenLive (checkpointFacts advanced))
    let rotated = rotationDatum secondRotation
        evidence = (rotationEvidence secondRotation){aeCtrlSigs = rotationEventSignatures secondRotation}
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = checkpointUtxo advanced
                , Tx.moveSuccessor = asPlcData (V2 frozen)
                , Tx.movePayload =
                    freezeEvidenceData
                        FreezeEvidence{feRotatedKeys = keyMaterialOf rotated, feRotatedSn = cdNativeSn rotated, feRotation = evidence}
                , Tx.moveOutgoingReceipts = rotationOutgoingReceipts secondRotation
                , Tx.movePayee = envOwner env
                }
        builder party = buildProtectedMoveTx env party checkpointRef references ProtectedFreeze move
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo advanced))
    measured <- measureMargins env payer otherSide "freeze (story fixture)" record spike builder
    submitMeasuredShape env payer "freeze (story fixture)" measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env rotated)

-- | The denominator digits of the rotation the table is measured at: it fits today, with the margin a submission declares, in every run of this measurement seen.
largestRotationDigits :: Int
largestRotationDigits = 487

{- | The rotation of 'largestRotationDigits' denominator digits over an inception under five witnesses that all receipt it, the shape of the
joint witness story, measured in every variant. The digits are fixed by the command. The sweep that follows is a note: the largest rotation that
fits at the submission's margin depends on the order of the transaction ids of the run, so the boundary it finds is labelled run-dependent.
-}
referenceInputMarginsRotationLargest :: CheckpointEnv -> IO ()
referenceInputMarginsRotationLargest env = do
    params <- withinSecs 30 "query the transaction limits" (queryProtocolParams (envProvider env))
    rotationIdentity <- maybe 0 read <$> lookupEnv "KERI_SYNTH_IDENTITY"
    let ExUnits limitMemory limitSteps = params ^. ppMaxTxExUnitsL
        rotationBase = protectedSyntheticInception rotationIdentity 1
        rotationDigits = largestSyntheticDigits (aeEventBytes (let (e, _, _) = protectedSyntheticRotation rotationIdentity 1 rotationBase in e))
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env rotationBase
    references <- requireMoveReferences env
    let moveAt digits = do
            let (evidence, successor, receipts) = protectedSyntheticRotation rotationIdentity digits rotationBase
            successorFacts <- requireJust "the synthetic rotation is not an advance of the live checkpoint" (rotatedLive (checkpointFacts registered) successor)
            pure
                ( successor
                , Tx.CheckpointMove
                    { Tx.moveSpent = checkpointUtxo registered
                    , Tx.moveSuccessor = asPlcData (V2 successorFacts)
                    , Tx.movePayload = advanceEvidenceData evidence
                    , Tx.moveOutgoingReceipts = receipts
                    , Tx.movePayee = envOwner env
                    }
                )
        buildAt digits party budgets = do
            (_, move) <- moveAt digits
            buildProtectedMoveTx env party checkpointRef references ProtectedAdvance move budgets
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo registered))
    unless (largestRotationDigits <= rotationDigits) $ fail "the fixed digit count is above the largest the event cap admits"
    -- the note: where the boundary of this run lies, at the submission's margin, judged on the final body of a submission
    let finalBody digits = do
            outcome <- measureTwoPass env payer ("the rotation of " <> show digits <> " digits as a submission builds it") (buildAt digits payer)
            let ExUnits declaredMemory declaredSteps = either (const (ExUnits (limitMemory + 1) (limitSteps + 1))) (addUnits . mdDeclared) outcome
            pure (declaredMemory <= limitMemory && declaredSteps <= limitSteps, ExUnits declaredMemory declaredSteps)
    swept <- traverse (\d -> (,) d <$> finalBody d) [455 .. min 495 rotationDigits]
    dbg
        ( "[#699] SWEEP-NOTE (run-dependent, outside the table) the largest rotation that fits at the submission's margin in this run: "
            <> show (maximum (0 : [d | (d, (True, _)) <- swept]))
            <> " digits; the rotation the table is measured at has "
            <> show largestRotationDigits
            <> "; the product states a limit of "
            <> show rotationDenominatorLimit
        )
    (successor, _) <- moveAt largestRotationDigits
    let name = "rotation (" <> show largestRotationDigits <> " digits)"
    measured <- measureMargins env payer otherSide name record spike (buildAt largestRotationDigits)
    -- the generic shape's boundary of this run, derived from the sweep and the units the generic shape was measured to add; not an evaluated transaction
    forM_ measured $ \(_, ExUnits addMemory addSteps) ->
        dbg
            ( "[#699] SWEEP-NOTE (run-dependent, outside the table, derived and not evaluated) the largest rotation of the sweep that fits once the generic shape's addition is counted: "
                <> show (maximum (0 : [d | (d, (_, ExUnits m s)) <- swept, toInteger m + toInteger addMemory <= toInteger limitMemory, toInteger s + toInteger addSteps <= toInteger limitSteps]))
                <> " digits"
            )
    submitMeasuredShape env payer name measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env successor)

{- | Submit the most loaded variant whose size and declared units fit the node's limits (the record input and the lookup scanning the whole
list when they fit), so that the transaction is one the node accepts, and read its successor back.
-}
submitMeasuredShape ::
    CheckpointEnv ->
    Party ->
    String ->
    Maybe ([(String, MarginBuild, Measured)], ExUnits) ->
    (TxId -> IO (Maybe (TxIn, TxOut ConwayEra))) ->
    IO ()
submitMeasuredShape env payer name measured settled = case measured of
    Just (variants, _) -> do
        limits <- readMarginLimits env
        let fits (_, _, m) =
                let declared = addUnits (mdDeclared m)
                 in toInteger (mdSize m) <= mlSize limits && exMemory declared <= mlMemory limits && exSteps declared <= mlSteps limits
        case reverse (filter fits variants) of
            [] -> dbg ("[#699] SUBMIT " <> name <> ": nothing submitted, no variant fits the limits")
            (label, builder, _) : _ -> do
                dbg ("[#699] SUBMIT " <> name <> ": submitting the most loaded variant that fits the limits: " <> label)
                txId <- submitTwoPassBy payer env (name <> " / " <> label) builder
                _ <- settled txId >>= requireJust (name <> ": the successor did not settle")
                dbg ("[#699] SUBMIT " <> name <> ": the node accepted the transaction (" <> label <> "), tx " <> show txId)
    Nothing -> dbg ("[#699] SUBMIT " <> name <> ": nothing submitted, a variant was not measured")
