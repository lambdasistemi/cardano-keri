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
    freezeAttested,
    premiumOutputMinimum,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.AdvanceAttestation (
    advanceAttestationName,
    advanceEnvelopeData,
    changeIssueData,
    datumFrozen,
    factIssueData,
    jointChangeIssueData,
    signedFactForAdvance,
    signedFactForFreeze,
    signedFactName,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Wire (
    advanceAttestedSpendRedeemerData,
    freezeAttestedSpendRedeemerData,
 )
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
 )
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL, mkBasicTxBody, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, getMinCoinTxOut, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), PolicyID (..))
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

{- | An advance of a checkpoint of the attested generation, a rotation or a depositing rotation: the
checkpoint spent with the successor at the first output and the premium, when the pool covers it, at the
second; the change attestation of the claim and the fact attestation of the signed fact minted, each under its
own policy by reference, with no withdrawal and no certificate.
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
    checkpointMove Nothing parameters deployment references payer move (Left bond)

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
    checkpointMove end parameters deployment references payer move (Left bond)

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
    checkpointMove Nothing parameters deployment references payer move (Right ())

checkpointMove ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    RegistryDeployment ->
    AttestedReferences ->
    Payer ->
    CheckpointMove ->
    Either BondOption () ->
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
    frozenBefore <- maybe (Left (CheckpointMoveRefused "the spent output holds no live checkpoint datum")) Right (datumFrozen spentDatum)
    frozenAfter <- maybe (Left (CheckpointMoveRefused "the successor is no live checkpoint datum")) Right (datumFrozen (moveSuccessor move))
    fact <-
        maybe
            (Left (CheckpointMoveRefused "the evidence does not carry the signed fact of the move"))
            Right
            ( case kind of
                Left _ -> signedFactForAdvance spentDatum (moveSuccessor move) (movePayload move)
                Right () -> signedFactForFreeze spentDatum (movePayload move)
            )
    factName <- maybe (Left (CheckpointMoveRefused "the signed fact does not have the shape of the fact policy's record")) Right (signedFactName fact)
    let floorOf frozen = registryMinimumAda terms + termsDeposit checkpointTerms + (if frozen then 0 else termsFreezeBond checkpointTerms)
        pool = coinOf spentOut - floorOf frozenBefore
        premium = termsPremium checkpointTerms
        (payeeAmount, successorLovelace) = case kind of
            Left _
                | pool >= premium -> (Just premium, floorOf frozenAfter + pool - premium)
                | otherwise -> (Nothing, floorOf frozenAfter + pool)
            Right () -> (Just (termsFreezeBond checkpointTerms), floorOf frozenAfter + pool)
        action = either (const 1) (const 2) kind
        checkpointPolicy = scriptHashBytes (artifactScriptHash (scriptsCheckpoint (deploymentScripts deployment)))
        change = advanceAttestationName action checkpointPolicy spentReference 0
        envelope = advanceEnvelopeData action checkpointPolicy spentReference (movePayload move)
        changePolicy = PolicyID (artifactScriptHash (attestationChange policies))
        factPolicy = PolicyID (artifactScriptHash (attestationFact policies))
        minted = tokenValue changePolicy change 1 <> tokenValue factPolicy factName 1
        successorOut =
            mkBasicTxOut (checkpointAddress deployment) (MaryValue (Coin successorLovelace) (assetsOf spentOut))
                & datumTxOutL .~ mkInlineDatum (moveSuccessor move)
        -- the recipient is paid exactly what the checkpoint is debited, the premium or the freeze bond: nothing of it
        -- comes from the payer
        payeeOuts = [mkBasicTxOut (movePayee move) (inject (Coin amount)) | Just amount <- [payeeAmount]]
        resolved = [attestedCheckpointScript references, attestedFactScript references, attestedChangeScript references] <> configurationInputs
        spendRedeemer = case kind of
            Left bond -> advanceAttestedSpendRedeemerData 1 bond 0
            Right () -> freezeAttestedSpendRedeemerData 1 0
    unless (successorLovelace >= 0 && pool >= 0) $
        Left (CheckpointMoveRefused "the spent output holds less than the checkpoint's floor")
    -- a payment the ledger would refuse is no payment: it is never made up from the payer's funds
    forM_ payeeAmount $ \amount ->
        let least = outputMinimum parameters (movePayee move)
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
    firstFunded budgets (fundings (payerRules payer) [spentIn] (payerFunds payer)) $ \chosen funding -> do
        let spent = moveSpent move : fundingInputs funding
            inputs = Set.fromList (map fst spent)
            mintIx policy = fromIntegral (mintingIndex policy minted)
            purposes =
                [ (ConwaySpending (AsIx (spendingIndex spentIn inputs)), spendRedeemer, scriptExUnits)
                , (ConwayMinting (AsIx (mintIx changePolicy)), changeRedeemer envelope, scriptExUnits)
                , (ConwayMinting (AsIx (mintIx factPolicy)), factIssueData [fact], scriptExUnits)
                ]
            redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                spent
                (successorOut : payeeOuts)
                (payerAddress payer)
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & vldtTxBodyL .~ endOnly end
                        & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)
  where
    (spentIn, spentOut) = moveSpent move
    terms = deploymentTerms deployment
    checkpointTerms = registryCheckpointTerms terms
    spentReference = let OutputReference txid index = outputReferenceOf spentIn in (txid, index)

{- | The least lovelace a premium of the registry can be: the ledger's minimum for the output that pays it, as large
as an address of a payee can make it (a base address of two script credentials, holding lovelace alone), and never
less than one lovelace, since a premium of nothing pays nothing also where the ledger asks nothing of an output. A
deployment whose premium is below it cannot pay a premium output from the premium alone, and is refused.
-}
premiumOutputMinimum :: PParams ConwayEra -> Integer
premiumOutputMinimum parameters = max 1 (outputMinimum parameters largestPayee)
  where
    largestPayee = Addr Testnet (ScriptHashObj payeeScript) (StakeRefBase (ScriptHashObj payeeScript))
    payeeScript = ScriptHash (fromMaybe (error "28 bytes form a script hash") (hashFromBytes (BS.replicate 28 0)))

{- | The lovelace the ledger asks of an output at an address that holds lovelace alone, found again for the size the
minimum itself makes the output.
-}
outputMinimum :: PParams ConwayEra -> Addr -> Integer
outputMinimum parameters address = settle (settle (settle 0))
  where
    settle coin = max coin (unCoin (getMinCoinTxOut parameters (mkBasicTxOut address (inject (Coin coin)) :: TxOut ConwayEra)))
