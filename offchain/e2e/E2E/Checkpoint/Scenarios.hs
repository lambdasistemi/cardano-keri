{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Checkpoint.Scenarios
Description : The register, advance, freeze, convict and deposit scenarios of the end-to-end suite
-}
module E2E.Checkpoint.Scenarios (
    productionRegisterScenario,
    productionRegisterScenarioWithReference,
    deployRegisterReferences,
    productionRegisterAdvanceScenario,
    productionRegisterFreezeScenario,
    advanceOnceForRotationStory,
    settledFreeze,
    productionRegisterConvictScenario,
    prepareConvictActive,
    prepareConvictActiveReading,
    advanceRejection,
    hashProofMintOldCostRejection,
    rejectionIsOldCostPlominBoundary,
    rejectionReachedProductionScript,
    expectProductionScriptRejection,
    prepareLiveEntitlement,
    prepareLiveEntitlementAt,
    settledAdvance,
    Stage (..),
    Observer,
    freezeThenDepositJourney,
    folderParty,
    requestDeposit',
    bookRegistrationWithPool,
    stateAddress,
    holdsRegistrationToken,
    holdsCheckpointToken,
    registryReferences,
    registrationRecord,
    configurationOf,
    applicationReferenceOf,
    stateReferenceOf,
    attestationReferenceOf,
    bookRegistration,
    bookingTx,
    bookingsTx,
    FoldRequest (..),
    buildFoldTx,
    currentState,
    foldRegistration,
    checkpointKey,
    productionRegisterScenarioUsingReferences,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (RegistrationData (..), RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEvidence (..),
    advancePredicate,
 )
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), rotatedLive, spellingOfView)
import Cardano.KERI.AID.Checkpoint.Deposit (DepositFacts (..), DepositInput (..), DepositIntent (..), DepositParams (..), DepositRefusal, depositIntentPreimage, depositVerdict, requiredIntent)
import Cardano.KERI.AID.Checkpoint.Enforcement (EnforcementEvidence (..))
import Cardano.KERI.AID.Checkpoint.Entitlement (EntitledEnforcementPlan (..), prepareEntitledEnforcement)
import Cardano.KERI.AID.Checkpoint.Freeze (FreezeSettlement (..), freezeSettlement, frozenLive)
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Value (RotationSettlement (..), checkpointMinAda, heldValue, rotationSettlement)
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.AID.E2E.RegistrationFold (FoldBuildError (..))
import Cardano.KERI.AID.E2E.RegistrationFold qualified as RegFold
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry (registryInitialFloor)
import Cardano.KERI.Deployment.Registry.Transaction.Register qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..), activeTokenName)
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.PParams (ppCostModelsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), costModelsValid, getCostModelParams)
import Cardano.Ledger.Api.Tx (txIdTx)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..), SlotNo (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Control.Exception (throwIO)
import Control.Monad (unless, when)
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as B8
import Data.List (find, isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set qualified as Set
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import Lens.Micro ((^.))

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
prepareConvictActive = prepareConvictActiveReading (const (pure ())) (pure ())

-- | 'prepareConvictActive', with what a reader of the identity does once its registration is booked, given the request's output, and once it is folded.
prepareConvictActiveReading ::
    (TxIn -> IO ()) ->
    IO () ->
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    String ->
    ConvictStoryFixture ->
    IO CheckpointInput
prepareConvictActiveReading booked folded env references checkpointRef advanceRef row fixture = do
    let firstRotation = fsFirstRotation fixture
        recordedRotation = fsResponseRotation fixture
    (registered, _) <-
        productionRegisterScenarioReading
            booked
            folded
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
prepareLiveEntitlement = prepareLiveEntitlementAt settlementRefundIndex

{- | The same for a settlement whose deposit refund is the output at the given index: a transaction that settles two convictions
places the refund of the second after the outputs of the first.
-}
prepareLiveEntitlementAt ::
    Integer ->
    CheckpointEnv ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO EntitledEnforcementPlan
prepareLiveEntitlementAt refundIndex env checkpointInput evidence payee nonce = do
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
                refundIndex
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
    | -- | the output a conviction left: checkpoint convicted, no key material
      Convicted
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
    CheckpointLive{lvFrozen = False, lvPoisoned = False} -> True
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
            live@CheckpointLive{} -> live{lvFrozen = False}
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

-- | The party that folds.
folderParty :: Party
folderParty = Party folderAddress folderKey

-- | The deposit a request commits: the fold's floor and the pool beyond it.
requestDeposit' :: CheckpointEnv -> Integer
requestDeposit' env = depositForPool env initialPool

-- | The deposit a request commits for a pool the registration funds beyond the checkpoint's floor, which is at least the premium.
depositForPool :: CheckpointEnv -> Integer -> Integer
depositForPool env pool =
    registryInitialFloor (envTerms env) + (pool - premium)

stateAddress :: CheckpointEnv -> Addr
stateAddress = Tx.stateAddress . deploymentOf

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
registrationRecord env = registrationRecordWithPool env initialPool

registrationRecordWithPool ::
    CheckpointEnv -> Integer -> InceptionExport -> ValidityPlan -> RegistrationData
registrationRecordWithPool env pool =
    Tx.registrationRecord (deploymentOf env) (envRefund env) (depositForPool env pool)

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
bookRegistration env = bookRegistrationWithPool env initialPool

-- | The booking of a request whose pool, beyond the checkpoint's floor, is the given one.
bookRegistrationWithPool :: CheckpointEnv -> Integer -> InceptionExport -> IO Booking
bookRegistrationWithPool env pool fixture = do
    let label = "registration booking"
    proof <- mintHashProof env (ownerParty env) fixture
    retryExpired label $ do
        (validity, plannedAt) <- wideValidity env Nothing label
        let record = registrationRecordWithPool env pool fixture validity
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
    unwrapFold
        ( RegFold.foldRegistration
            params
            (deploymentOf env)
            references
            RegFold.FoldPlan
                { RegFold.foldRequest = bookingOutput (foldBooking request)
                , RegFold.foldBooked = bookingRecord (foldBooking request)
                , RegFold.foldRegistered = foldRegistered request
                , RegFold.foldTerminated = foldTerminated request
                , RegFold.foldState = stateUtxo
                , RegFold.foldValidity = foldValidity request
                , RegFold.foldPayer = payer
                }
            budgets
        )

{- | The result of the devnet's registration fold builder, or its failure thrown: a refused fold is
thrown as the refusal the journeys name.
-}
unwrapFold :: Either FoldBuildError a -> IO a
unwrapFold = \case
    Right result -> pure result
    Left (FoldRefusedBy refusal) -> throwIO refusal
    Left (FoldBuildFailed failure) -> fail (show failure)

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
                (registryName (registryIdentity env))
                . snd
            )
            outputs
        )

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

-- | The key a registration fixture registers: the AID's qualified text.
checkpointKey :: CheckpointEnv -> InceptionExport -> ByteString
checkpointKey env fixture =
    case registeredFacts env fixture (ValidityPlan (SlotNo 0) (SlotNo 0) 0 0) of
        CheckpointLive{lvAid} -> lvAid
        CheckpointConvicted{} -> error "checkpointKey: a fixture is live"

-- | Book a registration, mint its proof, and fold it with the other party.
productionRegisterScenarioUsingReferences ::
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    InceptionExport ->
    IO (CheckpointInput, (TxIn, TxOut ConwayEra))
productionRegisterScenarioUsingReferences = productionRegisterScenarioReading (const (pure ())) (pure ())

-- | 'productionRegisterScenarioUsingReferences', stopping for a reader between the booking and the fold, with the request's output, and after the fold.
productionRegisterScenarioReading ::
    (TxIn -> IO ()) ->
    IO () ->
    CheckpointEnv ->
    [(TxIn, TxOut ConwayEra)] ->
    InceptionExport ->
    IO (CheckpointInput, (TxIn, TxOut ConwayEra))
productionRegisterScenarioReading booked folded env references fixture = do
    checkpointRef <- requireJust "checkpoint_register reference is absent" (listToMaybe references)
    booking <- bookRegistration env fixture
    booked (fst (bookingOutput booking))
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
    folded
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
