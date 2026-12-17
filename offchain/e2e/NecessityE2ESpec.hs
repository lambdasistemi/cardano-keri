{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : NecessityE2ESpec
Description : The expired-commitment sweep, with what no protocol step asks for

The other protocol steps are reached by the existing journeys run with
@KERI_E2E_SMUGGLE=1@. No journey sweeps an expired commitment, so this one opens
a commitment, waits for its expiry and sweeps it, with the same additions.
-}
module NecessityE2ESpec (spec) where

import Cardano.KERI.AID.Checkpoint.BountyCommitment (
    BountyCommitment (..),
    BountyMint (..),
    BountyScope (..),
    CommitmentFamily (..),
    CommitmentPayout (..),
    ExpiredSweepPlan (..),
    ResolvedCommitment (..),
    prepareExpiredSweep,
 )
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (reqSignerHashesTxBodyL, scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralInputsTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    referenceInputsTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Keys (coerceKeyRole)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, keyHashFromSignKey)
import Cardano.Node.Client.Provider (LedgerSnapshot (..), Provider (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.Tx.Balance (BalanceResult (..), CollateralUtxos (..), balanceTxWith, computeScriptIntegrity)
import Control.Concurrent (threadDelay)
import Control.Monad (unless)
import Data.ByteString.Short qualified as SBS
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Smuggle (smuggleAccepted, smuggleTx)
import Lens.Micro ((&), (.~))
import Test.Hspec

spec :: Spec
spec =
    describe "necessity: the expired-commitment sweep" $
        around stagedCheckpointDevnet $
            it "sweeps an expired commitment" sweepJourney

sweepJourney :: CheckpointEnv -> IO ()
sweepJourney env = do
    let prov = envProvider env
        family = envCommitmentFamily env
        label = "sweep"
    fixture <- loadConvictStoryFixture
    (registered, _) <- productionRegisterScenarioWithReference env (rsRegistration (fsFirstRotation fixture))
    let recipient = beneficiaryPkh storyConvictor
        recipientKey = beneficiaryKey storyConvictor
    resolved <-
        openLiveReservation env label registered (fsConflictEvidence fixture) recipient (commitmentNonce "necessity-sweep")
    let expiresAt = bsExpiresAt (bcScope (rcDatum resolved))
        waitForExpiry = do
            snapshot <- queryLedgerSnapshot prov
            tipMs <- slotStartPosixMs env (ledgerTipSlot snapshot)
            unless (tipMs > expiresAt + 1_000) $ do
                threadDelay 10_000_000
                waitForExpiry
    waitForExpiry
    validity <- tipValidity env "commitment sweep"
    plan <-
        either (fail . show) pure $
            prepareExpiredSweep (cfParameters family) resolved (declaredSlotRange validity) recipient 0
    commitmentRef <- requireJust "no commitment reference" (envCommitmentReference env)
    params <- queryProtocolParams prov
    wallet <- queryUTxOs prov (envOwner env)
    (seed, collateral) <- pickDisjoint wallet [fst commitmentRef]
    let commitmentAt = Addr Testnet (ScriptHashObj (envCommitmentHash env)) StakeRefNull
    held <- queryUTxOs prov commitmentAt
    swept <- case held of
        [one] -> pure one
        other -> fail ("sweep: expected one commitment output, found " <> show (length other))
    let inputs = Set.fromList [fst swept, fst seed]
        (marker, quantity) = espBurn plan
        burned =
            MultiAsset $
                Map.singleton (envCommitmentPolicy env) (Map.singleton (AssetName (SBS.toShort marker)) quantity)
        payout =
            mkBasicTxOut
                (Addr Testnet (KeyHashObj (keyHashFromSignKey recipientKey)) StakeRefNull)
                (MaryValue (Coin (cpoLovelace (espPayout plan))) mempty)
        units = ExUnits 2_000_000 1_500_000_000
        redeemers =
            Redeemers $
                Map.fromList
                    [
                        ( ConwayMinting (AsIx (mintingIndex (envCommitmentPolicy env) burned))
                        , (ledgerData (asPlcData Retire), units)
                        )
                    ,
                        ( ConwaySpending (AsIx (spendingIndex (fst swept) inputs))
                        , (ledgerData (asPlcData (espSpendRedeemer plan)), units)
                        )
                    ]
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ inputs
                & outputsTxBodyL .~ StrictSeq.singleton payout
                & mintTxBodyL .~ burned
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL .~ Set.singleton (fst commitmentRef)
                & reqSignerHashesTxBodyL .~ Set.singleton (coerceKeyRole (keyHashFromSignKey recipientKey))
                & vldtTxBodyL .~ ValidityInterval (SJust (lowerSlot validity)) (SJust (upperSlot validity))
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
        skeleton = mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
    balanced <-
        either (fail . ("sweep: balance failed: " <>) . show) (pure . balancedTx) $
            balanceTxWith params [swept, seed] (CollateralUtxos [collateral]) [commitmentRef] (envOwner env) Nothing skeleton
    edited <- smuggleTx prov (envOwner env) label balanced
    _ <- submitSettling env label (addKeyWitness recipientKey edited)
    smuggleAccepted prov "commitment sweep" edited
