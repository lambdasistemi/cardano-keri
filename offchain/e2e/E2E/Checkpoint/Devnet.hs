{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Checkpoint.Devnet
Description : The devnet bring-up and the checkpoint environment of the end-to-end suite
-}
module E2E.Checkpoint.Devnet (
    CheckpointEnv (..),
    CheckpointInput (..),
    RejectionEvidence (..),
    registrationBond,
    freezeBond,
    premium,
    initialPool,
    scriptFee,
    pollAttempts,
    stagedCheckpointDevnet,
    stagedCheckpointDevnetWith,
    stagedCheckpointDevnetPair,
    stagedProtectedCheckpointDevnet,
    registerObserverStakeCredential,
    resolveAttestedBlueprintPath,
    assertGenesisAdmitsValidityWindow,
    mkCheckpointEnvAttested,
    retryExpired,
    MoveReferences (..),
    requireMoveReferences,
    assertLivePv11Boundary,
    policyBytes,
    deployReferenceScript,
    deployCheckpointEnv,
    prepareWallet,
    Submission (..),
    submitTwoPassBy,
    submitTwoPassReported,
    submitTwoPassPlanned,
    deterministicMargin,
    addExUnits,
    withinDeclared,
    requireExactAllRight,
    ledgerData,
    pickDisjoint,
    largestFirst,
    submitSettling,
    submitSettlingBy,
    reportCollateral,
    pollOutput,
    hasAsset,
    requireJust,
    withinSecs,
    dbg,
    oneLine,
    atKey,
    integerAt,
    arrayValues,
    Party (..),
    ownerParty,
    folderKey,
    folderAddress,
    consumerKey,
    consumerAddress,
    terminationFolderKey,
    terminationFolderAddress,
    seedAddress,
    applicationPolicy,
    statePolicyId,
    registryIdentity,
    registrySeed,
    submitWith,
    holdsRegistryToken,
    hexOf,
    deploymentOf,
    payerOf,
    unwrapBuild,
    refusedAt,
    refusedOnlyAt,
    nowMs,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..), RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.BountyCommitment (CommitmentFamily (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..), KeyStateView (..))
import Cardano.KERI.AID.E2E.DevnetTerms (checkpointForecastSlots, checkpointJourneyTerms, checkpointValiditySlots, devnetTerms)
import Cardano.KERI.AID.E2E.Rejection (ledgerRejection, retryExpiredWith)
import Cardano.KERI.AID.E2E.Script (ScriptArtifact (..), applyCommitmentParams, deriveCommitmentFamily, extractCompiledCodeExact, loadBlueprint, observerArtifacts, v1CommitmentParameters)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), requireRefusedAt, verdictAt)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex, scriptExUnits, tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (configurationTokenName, locatorTokenName, outputReferenceOf, scriptOfProgram)
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), RefutationRule (..))
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppCostModelsL, ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), costModelsValid, getCostModelParams)
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (certsTxBodyL, collateralInputsTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), StrictMaybe (SJust, SNothing), TxIx (..))
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxCert (ConwayDelegCert (..), ConwayTxCert (..))
import Cardano.Ledger.Core (Script, bodyTxL, eraProtVerLow, ppKeyDepositL, ppMaxTxSizeL)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Setup (
    DevnetConfig (devnetTargetPV),
    TargetPV (PV11),
    addKeyWitness,
    assertPV11Enacted,
    defaultDevnetConfig,
    genesisAddr,
    genesisSignKey,
    keyHashFromSignKey,
    mkSignKey,
    withDevnetConfig,
 )
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Provider (mkN2CProvider)
import Cardano.Node.Client.N2C.Submitter (mkN2CSubmitter)
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Cardano.Node.Client.Provider (Provider (..), SlotNo (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Tx.Balance (
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTx,
    balanceTxWith,
    computeScriptIntegrity,
 )
import Control.Concurrent (threadDelay)
import Control.Monad (unless, void, when)
import Data.Aeson (Value (..), eitherDecodeFileStrict)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', newIORef)
import Data.List (find, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Data.Ord (Down (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time.Clock.POSIX (getPOSIXTime)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (computeScriptHash, scriptHashBytes)
import System.Environment (lookupEnv)
import System.FilePath (takeDirectory, (</>))
import System.IO (BufferMode (LineBuffering), hPutStrLn, hSetBuffering, stderr, stdout)
import System.IO.Unsafe (unsafePerformIO)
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
    , envApplicationReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envStateReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envAttestationReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envHashProofReference :: !(Maybe (TxIn, TxOut ConwayEra))
    , envConfiguration :: !(Maybe (TxIn, TxOut ConwayEra))
    -- ^ the registry's configuration record, once its genesis has settled
    , envProvider :: !(Provider IO)
    , envSubmitter :: !(Submitter IO)
    , envOwner :: !Addr
    , envRefund :: !Addr
    -- ^ the refund address a booking names and the checkpoint it registers commits: the owner's own, unless a journey sets another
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
    prepareWalletWith 1 provider (mkN2CSubmitter ltxs) genesisAddr
    deployCheckpointEnv False terms blueprintPath lsq ltxs >>= action

{- | The chain of the checkpoint journeys with two registries deployed on it, each from its own seed: the second journey of the
double-satisfaction regression runs two convictions of two deployments in one transaction.
-}
stagedCheckpointDevnetPair :: ((CheckpointEnv, CheckpointEnv) -> IO ()) -> IO ()
stagedCheckpointDevnetPair action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    blueprintPath <- resolveAttestedBlueprintPath
    assertPinnedPv11Fixture
    withinSecs 900 "checkpoint pair withDevnet"
        $ withDevnetConfig
            defaultDevnetConfig{devnetTargetPV = PV11}
        $ \lsq ltxs -> do
            let provider = mkN2CProvider lsq
            assertPV11Enacted provider
            assertLivePv11Boundary provider
            prepareWalletWith 2 provider (mkN2CSubmitter ltxs) genesisAddr
            first <- deployCheckpointEnv False checkpointJourneyTerms blueprintPath lsq ltxs
            second <- deployCheckpointEnv True checkpointJourneyTerms blueprintPath lsq ltxs
            action (first, second)

{- | One registry of the attested generation deployed on the chain from the first seed output the wallet holds, with every script it reads published.
The observer credentials are those of the blueprint, the same for every deployment of it: the flag says that an earlier deployment on this
chain has registered them already.
-}
deployCheckpointEnv :: Bool -> RegistryTerms -> FilePath -> LSQChannel -> LTxSChannel -> IO CheckpointEnv
deployCheckpointEnv observersRegistered terms blueprintPath lsq ltxs = do
    let provider = mkN2CProvider lsq
    seedUtxos <-
        withinSecs 30 "query the registry seed" $
            queryUTxOs provider (seedAddress genesisAddr)
    seed <- requireJust "the registry seed output is absent" (listToMaybe seedUtxos)
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR"
    attested <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (fst seed)
    let env = attested{envWideValiditySlots = checkpointValiditySlots}
    verifyRegisterScriptSizes env
    unless observersRegistered $ void (registerLifecycleStakeCredential env)
    -- the attested generation moves a key state through the fact policy and the change policy, published here; the
    -- advance and freeze observer of the earlier design is above the reference script budget and is not published (#601)
    factRef <-
        deployReferenceScript
            env
            "fact policy reference deployment"
            (scriptOfProgram (artifactProgram (attestationFact (envPolicies env))))
    changeRef <-
        deployReferenceScript
            env
            "change policy reference deployment"
            (scriptOfProgram (artifactProgram (attestationChange (envPolicies env))))
    enforcementRef <-
        deployReferenceScript
            env
            "observer_enforcement reference deployment"
            (envEnforcementScript env)
    unless observersRegistered $ void (registerEnforcementStakeCredential env enforcementRef)
    entitlementRef <-
        deployReferenceScript
            env
            "observer_entitlement reference deployment"
            (envEntitlementScript env)
    unless observersRegistered $ void (registerEntitlementStakeCredential env entitlementRef)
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

-- | The environment of a registry of the attested generation: the scripts its derivation gives, the checkpoint among them.
mkCheckpointEnvAttested :: RegistryTerms -> FilePath -> LSQChannel -> LTxSChannel -> TxIn -> IO CheckpointEnv
mkCheckpointEnvAttested registryTerms blueprintPath lsq ltxs seed = do
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    attested <-
        either fail pure (deriveAttestedRegistryScripts registryTerms (outputReferenceOf seed) blueprint)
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
        hashProofScript = scriptOfProgram hashProofCode
        hashProofHash = artifactScriptHash hashProof
        hashProofPolicy = PolicyID hashProofHash
        appliedLifecycle = artifactProgram lifecycle
        lifecycleScript = scriptOfProgram appliedLifecycle
        lifecycleHash = artifactScriptHash lifecycle
        appliedAdvance = artifactProgram advance
        advanceScript = scriptOfProgram appliedAdvance
        advanceHash = artifactScriptHash advance
        appliedEnforcement = artifactProgram enforcement
        enforcementScript = scriptOfProgram appliedEnforcement
        enforcementHash = artifactScriptHash enforcement
        appliedEntitlement = artifactProgram entitlement
        entitlementScript = scriptOfProgram appliedEntitlement
        entitlementHash = artifactScriptHash entitlement
        appliedCheckpoint = artifactProgram checkpoint
        checkpointScript = scriptOfProgram appliedCheckpoint
        checkpointHash = artifactScriptHash checkpoint
        checkpointPolicy = PolicyID checkpointHash
        appliedCommitment =
            applyCommitmentParams v1CommitmentParameters commitmentProgram
        commitmentScript = scriptOfProgram appliedCommitment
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
            , envApplicationScript = scriptOfProgram (artifactProgram (scriptsApplication registry))
            , envApplicationHash = artifactScriptHash (scriptsApplication registry)
            , envStateScript = scriptOfProgram (scriptsStateProgram registry)
            , envAttestationScript = scriptOfProgram (artifactProgram (scriptsAttestation registry))
            , envStateHash = computeScriptHash (scriptsStateProgram registry)
            , envApplicationReference = Nothing
            , envStateReference = Nothing
            , envAttestationReference = Nothing
            , envHashProofReference = Nothing
            , envConfiguration = Nothing
            , envProvider = mkN2CProvider lsq
            , envSubmitter = delayedSubmitter (mkN2CSubmitter ltxs)
            , envOwner = genesisAddr
            , envRefund = genesisAddr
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

{- | Split the genesis wallet into the small outputs the transactions pick from,
the registry's seed output, and the funds of the party that folds.
-}
prepareWallet :: Provider IO -> Submitter IO -> Addr -> IO ()
prepareWallet = prepareWalletWith 1

-- | The same with the given number of seed outputs: one for each registry the journey deploys.
prepareWalletWith :: Int -> Provider IO -> Submitter IO -> Addr -> IO ()
prepareWalletWith seeds provider submitter owner = do
    _ <- awaitWalletCount provider owner 1
    splitTx <- withinSecs 60 "build checkpoint wallet split" (buildSplitTx seeds provider owner)
    _ <- submitWith submitter genesisSignKey "checkpoint wallet split" splitTx
    _ <- awaitWalletCount provider owner 5
    pure ()

buildSplitTx :: Int -> Provider IO -> Addr -> IO ConwayTx
buildSplitTx seeds provider owner = do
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
                        ( [small, small, small, small]
                            <> replicate seeds seedOut
                            <> [folderOut, folderOut, folderOut, folderOut, terminationFolderOut, terminationFolderOut, consumerOut]
                        )
    either
        (fail . ("buildSplitTx: balance failed: " <>) . show)
        (pure . balancedTx)
        (balanceTx params [input] [] owner (mkBasicTx body))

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

integerAt :: Text -> Value -> Either String Integer
integerAt key value =
    atKey key value >>= \case
        Number number -> Right (truncate number)
        _ -> Left (Text.unpack key <> " is not an integer")

arrayValues :: Value -> Either String [Value]
arrayValues (Array values) = Right (toList values)
arrayValues _ = Left "expected an array"

-- | The blueprint title of the #271 commitment program.
commitmentValidatorTitle :: Text
commitmentValidatorTitle = "bounty_commitment.bounty_commitment.spend"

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

{- | The relying contract's wallet: it funds, locks and spends the outputs of
the consumer example, and takes no part in any registry transaction.
-}
consumerKey :: SignKeyDSIGN Ed25519DSIGN
consumerKey = mkSignKey (BS.replicate 32 0x68)

consumerAddress :: Addr
consumerAddress =
    Addr Testnet (KeyHashObj (keyHashFromSignKey consumerKey)) StakeRefNull

{- | The party that folds a termination: neither the identity's owner, nor the
convictor, nor the party that books it.
-}
terminationFolderKey :: SignKeyDSIGN Ed25519DSIGN
terminationFolderKey = mkSignKey (BS.replicate 32 0x67)

terminationFolderAddress :: Addr
terminationFolderAddress =
    Addr Testnet (KeyHashObj (keyHashFromSignKey terminationFolderKey)) StakeRefNull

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

applicationPolicy :: CheckpointEnv -> PolicyID
applicationPolicy = Tx.applicationPolicyId . deploymentOf

statePolicyId :: CheckpointEnv -> PolicyID
statePolicyId = Tx.statePolicyId . deploymentOf

registryIdentity :: CheckpointEnv -> RegistryIdentity
registryIdentity = scriptsRegistry . envRegistry

registrySeed :: CheckpointEnv -> OutputReference
registrySeed = scriptsSeed . envRegistry

-- | A token of the registry's state policy held once by the output.
holdsRegistryToken :: CheckpointEnv -> ByteString -> TxOut ConwayEra -> Bool
holdsRegistryToken env = hasAsset (statePolicyId env)

{- | The genesis of the registry: spend the seed, mint the state token into an
empty state, the locator token into the locator and the configuration token into the
configuration record, with the application and the state script by reference.
-}
genesisRegistry :: CheckpointEnv -> IO CheckpointEnv
genesisRegistry env = do
    let label = "registry genesis"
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
    let stateName = registryName (registryIdentity env)
        configName = configurationTokenName (registryIdentity env)
        minted =
            tokenValue (statePolicyId env) stateName 1
                <> tokenValue (statePolicyId env) (locatorTokenName (registryIdentity env)) 1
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
                    [applicationRef, stateRef]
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
        pollOutput (envProvider env) txId [2] (hasAsset (applicationPolicy env) configName)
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
            { envApplicationReference = Just applicationRef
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
deploymentOf env = Tx.RegistryDeployment Testnet (envTerms env) (envRegistry env) (Just (envPolicies env)) AnyAcceptedRotation

-- | A party's wallet, as the outputs a library builder spends.
payerOf :: CheckpointEnv -> Party -> IO Tx.Payer
payerOf env party =
    (\funds -> Tx.Payer (partyAddr party) funds singularFundingRules)
        <$> withinSecs
            30
            "query the payer's wallet"
            (queryUTxOs (envProvider env) (partyAddr party))

-- | The result of a library builder, or its failure thrown.
unwrapBuild :: Either Tx.RegistryTransactionError a -> IO a
unwrapBuild = \case
    Right result -> pure result
    Left failure -> fail (show failure)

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

{- | The evaluation of a transaction refuses it in one script alone: the script of the purpose ran and failed, and every other
purpose of the transaction was accepted, so the refusal is attributable to the guard of that script.
-}
refusedOnlyAt ::
    CheckpointEnv ->
    String ->
    Party ->
    ConwayPlutusPurpose AsIx ConwayEra ->
    ConwayTx ->
    IO ()
refusedOnlyAt env label party purpose tx = do
    observed <-
        withinSecs 120 (label <> ": evaluate") $
            evaluateTx (envProvider env) (addKeyWitness (partyKey party) tx)
    requireRefusedAt label observed purpose
    let others = [(other, verdictAt observed other, either (take 500 . show) (const "") result) | (other, result) <- Map.toList observed, other /= purpose, verdictAt observed other /= Accepted]
    unless (null others) $
        fail (label <> ": the refusal is not the script's alone, these purposes did not accept: " <> show others)
    dbg (label <> ": refused by the script at " <> show purpose <> " alone; accepted at " <> show (Map.size observed - 1) <> " other purposes")

nowMs :: IO Integer
nowMs = (\t -> floor (t * 1_000)) <$> getPOSIXTime

-- | The name of the state token of the registry a seed creates, for a seed known to be an output.
