{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Checkpoint.TopUp
Description : The bounded top-up, for the end-to-end suite
-}
module E2E.Checkpoint.TopUp (
    productionRegisterTopUpScenario,
    productionFrozenTopUpScenario,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), checkpointDatumToData)
import Cardano.KERI.AID.Checkpoint.Freeze (frozenLive)
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.TopUp (
    TopUpParams (..),
    TopUpSettlement (..),
    markedLive,
    topUpSettlement,
 )
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda)
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData, topUpSpendRedeemerData)
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, feeTxBodyL, inputsTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Tx.Balance (computeScriptIntegrity)
import Control.Monad (unless)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC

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
        CheckpointLive{lvFrozen = True, lvToppedUp = False} -> pure ()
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
