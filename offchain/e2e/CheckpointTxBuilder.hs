{-# LANGUAGE DataKinds #-}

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
    walletMountGuardControl,
    walletMountJourney,
    registryGroupJourney,
    registryPlainRefundJourney,
    registryStakeRefundJourney,
    attestationCommandsJourney,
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

import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.ReferenceInputMargins
import E2E.Checkpoint.Scenarios
import E2E.Checkpoint.TopUp
import E2E.Registry.Denominators
import E2E.Registry.InstalledBookFold
import E2E.Registry.InstalledDeploy
import E2E.Registry.Library
import E2E.Registry.Termination
