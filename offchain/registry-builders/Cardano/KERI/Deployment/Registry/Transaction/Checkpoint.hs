{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Checkpoint
Description : The transactions that advance and freeze a checkpoint

Advance or freeze a checkpoint under an attestation of its change.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    advanceAttested,
    advanceAttestedUntil,
    refuteEarlierAttested,
    refuteEarlierAttestedUntil,
    freezeAttested,
    suspendAttested,
    settleAttested,
    topUpCheckpoint,
    premiumOutputMinimum,
    refutedSplit,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.AdvanceAttestation (
    advanceAttestationName,
    advanceEnvelopeData,
    changeIssueData,
    claimAttestationName,
    claimIssueData,
    claimMaterial,
    claimRequestData,
    datumFrozen,
    factIssueData,
    jointChangeIssueData,
    signedFactForAdvance,
    signedFactForClaim,
    signedFactForFreeze,
    signedFactName,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumFromData, recordedDatumToData)
import Cardano.KERI.AID.Checkpoint.TopUp (markedLive)
import Cardano.KERI.AID.Checkpoint.Wire (
    advanceAttestedSpendRedeemerData,
    freezeAttestedSpendRedeemerData,
    refuteEarlierSpendRedeemerData,
    settleSpendRedeemerData,
    suspendSpendRedeemerData,
    topUpSpendRedeemerData,
 )
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    assetsOf,
    balanced,
    coinOf,
    firstFunded,
    fundings,
    mintingIndex,
    purposeSet,
    redeemerMap,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (matchesJointConfiguration)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment (..),
    RegistryTransactionError (..),
    checkpointAddress,
    endOnly,
    outputReferenceOf,
    repaymentDatumOf,
    repaymentOutput,
 )
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
import Cardano.Ledger.Address (Addr (..), decodeAddr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL, mkBasicTxBody, referenceInputsTxBodyL, treasuryDonationTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, getMinCoinTxOut, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), StrictMaybe (SJust, SNothing))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset, PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits)
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Provider (SlotNo)
import Cardano.Tx.Balance (computeScriptIntegrity, spendingIndex)
import Control.Monad (forM_, unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Lens.Micro ((&), (.~))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum, scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)

-- | The published scripts a move of the attested generation reads by reference.
data AttestedReferences = AttestedReferences
    { attestedCheckpointScript :: !(TxIn, TxOut ConwayEra)
    -- ^ the checkpoint validator, published
    , attestedFactScript :: !(TxIn, TxOut ConwayEra)
    -- ^ the fact policy, published
    , attestedChangeScript :: !(TxIn, TxOut ConwayEra)
    -- ^ the change policy, published
    , attestedConfiguration :: !(Maybe (TxIn, TxOut ConwayEra))
    , attestedClaimScript :: !(Maybe (TxIn, TxOut ConwayEra))
    -- ^ the claim policy, published; only a claim reads it
    }

-- | What a move of a checkpoint is given besides the payer: the output it spends, its successor and its evidence.
data CheckpointMove = CheckpointMove
    { moveSpent :: !(TxIn, TxOut ConwayEra)
    -- ^ the checkpoint output spent, its datum inline
    , moveSuccessor :: !PLC.Data
    -- ^ the datum the successor carries: the rotated state of an advance, the spent datum frozen for a freeze
    , movePayload :: !PLC.Data
    -- ^ the evidence: an @AdvanceEvidence@ for an advance, a @FreezeEvidence@ for a freeze
    , movePayee :: !Addr
    -- ^ who receives what leaves the checkpoint: the premium of an advance, the bond of a freeze
    , moveOutgoingReceipts :: ![(Int, ByteString)]
    }

{- | What a spend of the checkpoint does with the attestations it carries: an advance (a rotation, a depositing
rotation, the refutation of a claim, or the lift of a suspension), a freeze, or the earlier refutation of a claim, which
only the contracts of releases 0.10.0 to 0.15.0 have.
-}
data Move
    = MoveAdvance !BondOption
    | MoveFreeze
    | MoveRefuteEarlier !BondOption

{- | An advance of a checkpoint of the attested generation, a rotation or a depositing rotation: the
checkpoint spent with the successor at the first output and the premium, when the pool covers it, at the
second; the change attestation of the claim and the fact attestation of the signed fact minted, each under its
own policy by reference, with no withdrawal and no certificate. A checkpoint under a claim is refuted by this advance,
with the stake split between the treasury donation and the payee (which rotations the contracts take there is
'Cardano.KERI.Deployment.Script.RefutationRule'); a suspended checkpoint is lifted by the rotation it was settled on,
keeping the bond option.
-}
advanceAttested ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    BondOption ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
advanceAttested parameters deployment references payer move bond =
    checkpointMove Nothing parameters deployment references payer move (MoveAdvance bond)

{- | The same, with the upper slot the transaction carries: a transaction without one cannot be followed to its
settlement by a runtime that needs one.
-}
advanceAttestedUntil ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    BondOption ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
advanceAttestedUntil end parameters deployment references payer move bond =
    checkpointMove end parameters deployment references payer move (MoveAdvance bond)

{- | The refutation of a claim by a confirmed rotation strictly earlier than the claimed one: the same
transaction as an advance, under the spend redeemer that names this arm. Only the contracts of releases 0.10.0 to
0.15.0 have the arm; later ones take the advance.
-}
refuteEarlierAttested ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    BondOption ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
refuteEarlierAttested = refuteEarlierAttestedUntil Nothing

-- | The same, with the upper slot the transaction carries, as 'advanceAttestedUntil'.
refuteEarlierAttestedUntil ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    BondOption ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
refuteEarlierAttestedUntil end parameters deployment references payer move bond =
    checkpointMove end parameters deployment references payer move (MoveRefuteEarlier bond)

{- | A freeze of a checkpoint of the attested generation: the same, with the bond to the hunter at the second
output and the frozen successor at the first.
-}
freezeAttested ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
freezeAttested parameters deployment references payer move =
    checkpointMove Nothing parameters deployment references payer move MoveFreeze

checkpointMove ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    Move ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
checkpointMove end parameters deployment references payer move kind budgets = do
    policies <- maybe (Left NotAnAttestedDeployment) Right (deploymentPolicies deployment)
    (changeRedeemer, configurationInputs) <- case registryMaxEquivocators terms of
        Nothing -> pure (\env -> changeIssueData [(env, 0)], [])
        Just _ -> case attestedConfiguration references of
            Just configured
                | matchesJointConfiguration deployment (snd configured) ->
                    pure (\env -> jointChangeIssueData [(env, 0, moveOutgoingReceipts move)], [configured])
            _ -> Left (CheckpointMoveRefused "the protected advance requires its authenticated configuration input")
    spentDatum <- maybe (Left (CheckpointMoveRefused "the spent output holds no inline datum")) Right (inlineDatumOf spentOut)
    recorded <- maybe (Left (CheckpointMoveRefused "the spent output holds no checkpoint datum")) Right (recordedDatumFromData spentDatum)
    frozenBefore <- maybe (Left (CheckpointMoveRefused "the spent output holds no live checkpoint datum")) Right (datumFrozen spentDatum)
    frozenAfter <- maybe (Left (CheckpointMoveRefused "the successor is no live checkpoint datum")) Right (datumFrozen (moveSuccessor move))
    fact <-
        maybe
            (Left (CheckpointMoveRefused "the evidence does not carry the signed fact of the move"))
            Right
            ( case kind of
                MoveFreeze -> signedFactForFreeze spentDatum (movePayload move)
                _ -> signedFactForAdvance spentDatum (moveSuccessor move) (movePayload move)
            )
    factName <- maybe (Left (CheckpointMoveRefused "the signed fact does not have the shape of the fact policy's record")) Right (signedFactName fact)
    let freezeBond = termsFreezeBond checkpointTerms
        claimTerms = termsClaim checkpointTerms
        -- what the spent output holds beside its floor and its pool: the bond a settlement paid out is not held, and the
        -- stake of an open claim is
        (bondHeld, stakeHeld) = case recorded of
            NoRecordDatum _ -> (freezeBond, 0)
            CheckpointClaimedDatum _ claim -> (freezeBond, scStake claim)
            CheckpointSuspendedDatum _ _ -> (0, 0)
        floorOf frozen bond = registryMinimumAda terms + termsDeposit checkpointTerms + (if frozen then 0 else bond)
        pool = coinOf spentOut - floorOf frozenBefore bondHeld - stakeHeld
        premium = termsPremium checkpointTerms
        paid = pool >= premium
        -- a refuted stake: the treasury amount is donated and the rest goes to the payee with the premium
        refuted = case (recorded, kind) of
            (CheckpointClaimedDatum _ claim, MoveAdvance _) -> Just claim
            (CheckpointClaimedDatum _ claim, MoveRefuteEarlier _) -> Just claim
            _ -> Nothing
        split = refutedSplit claimTerms <$> refuted
        share = maybe 0 snd split
        donation = fst <$> split
        (payeeAmount, successorLovelace) = case kind of
            MoveFreeze -> (Just freezeBond, floorOf frozenAfter freezeBond + pool)
            _
                | paid -> (Just (premium + share), floorOf frozenAfter freezeBond + pool - premium)
                | share > 0 -> (Just share, floorOf frozenAfter freezeBond + pool)
                | otherwise -> (Nothing, floorOf frozenAfter freezeBond + pool)
        action = case kind of
            MoveFreeze -> 2
            _ -> 1
        checkpointPolicy = scriptHashBytes (artifactScriptHash (scriptsCheckpoint (deploymentScripts deployment)))
        change = advanceAttestationName action checkpointPolicy spentReference 0
        envelope = advanceEnvelopeData action checkpointPolicy spentReference (movePayload move)
        changePolicy = PolicyID (artifactScriptHash (attestationChange policies))
        factPolicy = PolicyID (artifactScriptHash (attestationFact policies))
        minted = tokenValue changePolicy change 1 <> tokenValue factPolicy factName 1
        successorOut =
            mkBasicTxOut (checkpointAddress deployment) (MaryValue (Coin successorLovelace) (assetsOf spentOut))
                & datumTxOutL .~ mkInlineDatum (moveSuccessor move)
        -- the recipient is paid exactly what the checkpoint is debited, the premium, the share of a refuted stake or the
        -- freeze bond: nothing of it comes from the payer
        payeeOuts = [repaymentOutput (movePayee move) amount spentIn | Just amount <- [payeeAmount]]
        resolved = [attestedCheckpointScript references, attestedFactScript references, attestedChangeScript references] <> configurationInputs
        spendRedeemer = case kind of
            MoveAdvance bond -> advanceAttestedSpendRedeemerData 1 bond 0
            MoveFreeze -> freezeAttestedSpendRedeemerData 1 0
            MoveRefuteEarlier _ -> refuteEarlierSpendRedeemerData 1 0
    unless (successorLovelace >= 0 && pool >= 0) $
        Left (CheckpointMoveRefused "the spent output holds less than the checkpoint's floor")
    -- a payment the ledger would refuse is no payment: it is never made up from the payer's funds
    forM_ payeeAmount $ \amount ->
        let least = outputMinimum parameters (movePayee move) (repaymentDatumOf spentIn)
         in when (amount < least) $
                Left
                    ( CheckpointMoveRefused
                        ( "the payment of "
                            <> show amount
                            <> " lovelace is below the "
                            <> show least
                            <> " lovelace the ledger asks of the output that pays it"
                        )
                    )
    assemble
        parameters
        (endOnly end)
        donation
        resolved
        payer
        (moveSpent move)
        (successorOut : payeeOuts)
        minted
        ( \inputs ->
            [ (ConwaySpending (AsIx (spendingIndex spentIn inputs)), spendRedeemer, scriptExUnits)
            , (ConwayMinting (AsIx (mintingIndex changePolicy minted)), changeRedeemer envelope, scriptExUnits)
            , (ConwayMinting (AsIx (mintingIndex factPolicy minted)), factIssueData [fact], scriptExUnits)
            ]
        )
        budgets
  where
    (spentIn, spentOut) = moveSpent move
    terms = deploymentTerms deployment
    checkpointTerms = registryCheckpointTerms terms
    spentReference = let OutputReference txid index = outputReferenceOf spentIn in (txid, index)

-- | How a refuted stake is split, in lovelace: what is donated to the treasury, and what the refuter receives.
refutedSplit :: ClaimTerms -> SuspensionClaim -> (Integer, Integer)
refutedSplit terms claim = (donated, scStake claim - donated)
  where
    donated = claimRefutedTreasuryAmount terms

{- | Open a claim that a rotation lacks its outgoing quorum: the checkpoint with nothing recorded spent, the claimed successor at
the first output holding the stake beyond what the spent output held, the claim attested under the claim policy and
the signed rotation under the fact policy, both by reference. The move carries the claimed datum as its successor and
the rotation's evidence as its payload; the rotated live datum, the datum an advance to that rotation would write,
and the first and last slot of the transaction come beside it. The claim records the time the last slot stands for,
which the caller writes into the successor.
-}
suspendAttested ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    -- | the rotated live datum the claim asserts
    PLC.Data ->
    -- | the first and the last slot of the transaction
    (SlotNo, SlotNo) ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
suspendAttested parameters deployment references payer move rotated (from, lastSlot) budgets = do
    policies <- maybe (Left NotAnAttestedDeployment) Right (deploymentPolicies deployment)
    claimOut <- maybe (Left (CheckpointMoveRefused "the claim policy's published output is not given")) Right (attestedClaimScript references)
    spentDatum <- maybe (Left (CheckpointMoveRefused "the spent output holds no inline datum")) Right (inlineDatumOf spentOut)
    stake <- case recordedDatumFromData (moveSuccessor move) of
        Just (CheckpointClaimedDatum _ claim) -> Right (scStake claim)
        _ -> Left (CheckpointMoveRefused "the successor is no claimed checkpoint datum")
    material <- maybe (Left (CheckpointMoveRefused "the evidence and the rotated datum do not carry a claimable rotation")) Right (claimMaterial rotated (movePayload move))
    fact <- maybe (Left (CheckpointMoveRefused "the claimed rotation does not carry the signed fact of the claim")) Right (signedFactForClaim spentDatum material)
    factName <- maybe (Left (CheckpointMoveRefused "the signed fact does not have the shape of the fact policy's record")) Right (signedFactName fact)
    let checkpointPolicy = scriptHashBytes (artifactScriptHash (scriptsCheckpoint (deploymentScripts deployment)))
        claimName = claimAttestationName checkpointPolicy spentReference 0
        request = claimRequestData checkpointPolicy spentReference 0 material
        claimPolicy = PolicyID (artifactScriptHash (scriptsClaim (deploymentScripts deployment)))
        factPolicy = PolicyID (artifactScriptHash (attestationFact policies))
        minted = tokenValue claimPolicy claimName 1 <> tokenValue factPolicy factName 1
        successorOut =
            mkBasicTxOut (checkpointAddress deployment) (MaryValue (Coin (coinOf spentOut + stake)) (assetsOf spentOut))
                & datumTxOutL .~ mkInlineDatum (moveSuccessor move)
        resolved = [attestedCheckpointScript references, attestedFactScript references, claimOut]
    assemble
        parameters
        (ValidityInterval (SJust from) (SJust lastSlot))
        Nothing
        resolved
        payer
        (moveSpent move)
        [successorOut]
        minted
        ( \inputs ->
            [ (ConwaySpending (AsIx (spendingIndex spentIn inputs)), suspendSpendRedeemerData 0, scriptExUnits)
            , (ConwayMinting (AsIx (mintingIndex claimPolicy minted)), claimIssueData request, scriptExUnits)
            , (ConwayMinting (AsIx (mintingIndex factPolicy minted)), factIssueData [fact], scriptExUnits)
            ]
        )
        budgets
  where
    (spentIn, spentOut) = moveSpent move
    spentReference = let OutputReference txid index = outputReferenceOf spentIn in (txid, index)

{- | Settle a claim whose window has passed: the claimed checkpoint spent, the suspended successor at the first output
holding the spent value less the freeze bond and the stake, and the claimant paid both at the second, at the address
the claim records. The transaction carries no attestation; its first slot is the first slot the claim's window has
passed for.
-}
settleAttested ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    -- | the first slot of the transaction
    SlotNo ->
    Maybe SlotNo ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
settleAttested parameters deployment references payer move from end budgets = do
    spentDatum <- maybe (Left (CheckpointMoveRefused "the spent output holds no inline datum")) Right (inlineDatumOf spentOut)
    claim <- case recordedDatumFromData spentDatum of
        Just (CheckpointClaimedDatum _ claim) -> Right claim
        _ -> Left (CheckpointMoveRefused "the spent output holds no claimed checkpoint datum")
    claimant <- maybe (Left (CheckpointMoveRefused "the claim records no address")) Right (decodeAddr (scSuspender claim))
    let payment = termsFreezeBond checkpointTerms + scStake claim
        successorOut =
            mkBasicTxOut (checkpointAddress deployment) (MaryValue (Coin (coinOf spentOut - payment)) (assetsOf spentOut))
                & datumTxOutL .~ mkInlineDatum (moveSuccessor move)
        payeeOut = repaymentOutput claimant payment spentIn
        resolved = [attestedCheckpointScript references]
    unless (coinOf spentOut >= payment) $
        Left (CheckpointMoveRefused "the spent output holds less than the freeze bond and the stake")
    let least = outputMinimum parameters claimant (repaymentDatumOf spentIn)
    when (payment < least) $
        Left (CheckpointMoveRefused ("the payment of " <> show payment <> " lovelace is below the " <> show least <> " lovelace the ledger asks of the output that pays it"))
    assemble
        parameters
        (ValidityInterval (SJust from) (maybe SNothing SJust end))
        Nothing
        resolved
        payer
        (moveSpent move)
        [successorOut, payeeOut]
        mempty
        ( \inputs ->
            [(ConwaySpending (AsIx (spendingIndex spentIn inputs)), settleSpendRedeemerData 1 0, scriptExUnits)]
        )
        budgets
  where
    (spentIn, spentOut) = moveSpent move
    checkpointTerms = registryCheckpointTerms (deploymentTerms deployment)

{- | Add to the pool of a live checkpoint, whatever it records beside its facts: the spent output holds the amount
more and the successor is its datum with the top-up mark set, the claim or the settled rotation unchanged. Nothing is
signed and nothing is minted.
-}
topUpCheckpoint ::
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    -- | the amount added to the pool, in lovelace
    Integer ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
topUpCheckpoint parameters deployment references payer spent@(spentIn, spentOut) amount budgets = do
    spentDatum <- maybe (Left (CheckpointMoveRefused "the spent output holds no inline datum")) Right (inlineDatumOf spentOut)
    recorded <- maybe (Left (CheckpointMoveRefused "the spent output holds no checkpoint datum")) Right (recordedDatumFromData spentDatum)
    marked <- maybe (Left (CheckpointMoveRefused "the checkpoint is not live, or is already topped up")) Right (markedRecorded recorded)
    unless (amount >= termsPremium checkpointTerms) $
        Left (CheckpointMoveRefused "the amount is below one premium")
    let successorOut =
            mkBasicTxOut (checkpointAddress deployment) (MaryValue (Coin (coinOf spentOut + amount)) (assetsOf spentOut))
                & datumTxOutL .~ mkInlineDatum (recordedDatumToData marked)
    assemble
        parameters
        (endOnly Nothing)
        Nothing
        [attestedCheckpointScript references]
        payer
        spent
        [successorOut]
        mempty
        (\inputs -> [(ConwaySpending (AsIx (spendingIndex spentIn inputs)), topUpSpendRedeemerData amount, scriptExUnits)])
        budgets
  where
    checkpointTerms = registryCheckpointTerms (deploymentTerms deployment)
    markedRecorded = \case
        NoRecordDatum facts -> NoRecordDatum <$> markedLive facts
        CheckpointClaimedDatum facts claim -> (`CheckpointClaimedDatum` claim) <$> markedLive facts
        CheckpointSuspendedDatum facts rotation -> (`CheckpointSuspendedDatum` rotation) <$> markedLive facts

{- | The transaction of one spend of a checkpoint: the spent output, the outputs it pays, what it mints, the donation
it makes to the treasury, and the redeemers of its scripts, whose spending index depends on the inputs the payer's
funds add.
-}
assemble ::
    PParams ConwayEra ->
    ValidityInterval ->
    Maybe Integer ->
    [(TxIn, TxOut ConwayEra)] ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    [TxOut ConwayEra] ->
    MultiAsset ->
    (Set.Set TxIn -> [(ConwayPlutusPurpose AsIx ConwayEra, PLC.Data, ExUnits)]) ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
assemble parameters validity donation resolved payer spentPair fixed minted purposesOf budgets =
    firstFunded budgets (fundings (payerRules payer) [fst spentPair] (payerFunds payer)) $ \chosen funding -> do
        let spent = spentPair : fundingInputs funding
            purposes = purposesOf (Set.fromList (map fst spent))
            redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                spent
                fixed
                (payerAddress payer)
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & vldtTxBodyL .~ validity
                        & treasuryDonationTxBodyL .~ maybe (Coin 0) Coin donation
                        & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)

{- | The least lovelace a premium of the registry can be: the ledger's minimum for the output that pays it, as large
as an address of a payee can make it (a base address of two script credentials, holding lovelace alone and the
repayment datum that names the spent checkpoint), and never
less than one lovelace, since a premium of nothing pays nothing also where the ledger asks nothing of an output. A
deployment whose premium is below it cannot pay a premium output from the premium alone, and is refused.
-}
premiumOutputMinimum :: PParams ConwayEra -> Integer
premiumOutputMinimum parameters = max 1 (outputMinimum parameters largestPayee repaymentProbe)
  where
    -- the premium is paid by an output that carries the repayment datum; the datum is longest at the largest output index the
    -- ledger allows (an index of 24 or more takes one more byte of the number than a small one, and 256 or more another)
    repaymentProbe = PLC.Constr 3 [PLC.Constr 0 [PLC.B (BS.replicate 32 0), PLC.I 65535]]
    largestPayee = Addr Testnet (ScriptHashObj payeeScript) (StakeRefBase (ScriptHashObj payeeScript))
    payeeScript = ScriptHash (fromMaybe (error "28 bytes form a script hash") (hashFromBytes (BS.replicate 28 0)))

{- | The lovelace the ledger asks of an output at an address that holds lovelace alone and the given inline datum, found again
for the size the minimum itself makes the output.
-}
outputMinimum :: PParams ConwayEra -> Addr -> PLC.Data -> Integer
outputMinimum parameters address datum = settle (settle (settle 0))
  where
    settle coin =
        max
            coin
            ( unCoin
                ( getMinCoinTxOut
                    parameters
                    (mkBasicTxOut address (inject (Coin coin)) & datumTxOutL .~ mkInlineDatum datum :: TxOut ConwayEra)
                )
            )
