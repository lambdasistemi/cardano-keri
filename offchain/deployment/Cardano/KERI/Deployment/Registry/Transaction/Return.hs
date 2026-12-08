{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Return
Description : The transactions that return an unfolded request

Return an unfolded request after its deadline, burning the attestations the payer holds.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Return (
    burnAttestations,
    returnRequests,
    returnRequestsBurning,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), SpendAction (..), spendActionData)
import Cardano.KERI.AID.Checkpoint.Wire (bookingAttestationBurnData)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    assetsOf,
    balanced,
    firstFunded,
    fundings,
    mintingIndex,
    purposeSet,
    redeemerMap,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..), approval)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment (..),
    RegistryReferences (..),
    RegistryTransactionError (..),
    ValidityPlan (..),
    applicationPolicyId,
    attestationPolicyId,
    parametersOf,
    validityOf,
 )
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL, mkBasicTxBody, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Mary.Value (AssetName (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Tx.Balance (computeScriptIntegrity, spendingIndex)
import Control.Monad (when)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))

{- | The burn of attestations the payer holds: nothing is minted, no evidence is shown and
the attestation policy's Burn redeemer is the only redeemer.
-}
burnAttestations ::
    PParams ConwayEra ->
    RegistryDeployment ->
    RegistryReferences ->
    Payer ->
    -- | the outputs that hold the attestations to burn
    [(TxIn, TxOut ConwayEra)] ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
burnAttestations parameters deployment references payer held budgets = do
    when (Map.null burning) $ Left NothingToBurn
    firstFunded budgets (fundings (payerRules payer) (map fst held) (payerFunds payer)) attempt
  where
    policy = attestationPolicyId deployment
    burning = attestationsHeld deployment held
    minted =
        MultiAsset . Map.singleton policy $
            Map.map negate burning
    resolved = [referenceAttestation references]
    purposes = [(ConwayMinting (AsIx 0), bookingAttestationBurnData, scriptExUnits)]
    attempt chosen funding = do
        let redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                (held <> fundingInputs funding)
                []
                (payerAddress payer)
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)

{- | The return of a booked request after its deadline: the refund address is
paid everything but the tip, and the returner keeps the tip.
-}
returnRequests ::
    PParams ConwayEra ->
    RegistryDeployment ->
    RegistryReferences ->
    Payer ->
    Booking ->
    ValidityPlan ->
    -- | where the refund goes
    Addr ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
returnRequests parameters deployment references payer booking validity refundTo =
    returnRequestsBurning parameters deployment references payer booking validity refundTo []

{- | The return of a booked request, composed with the controller's burn of the attestations
the payer holds: the return as it is, and the attestation policy's Burn redeemer beside the
application's, each at its own place among the minting purposes. With nothing held the
return is 'returnRequests'; held outputs that carry no attestation are no burn.
-}
returnRequestsBurning ::
    PParams ConwayEra ->
    RegistryDeployment ->
    RegistryReferences ->
    Payer ->
    Booking ->
    ValidityPlan ->
    -- | where the refund goes
    Addr ->
    -- | the outputs that hold the attestations to burn
    [(TxIn, TxOut ConwayEra)] ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
returnRequestsBurning parameters deployment references payer booking validity refundTo held budgets = do
    when (not (null held) && Map.null burning) $ Left NothingToBurn
    firstFunded budgets (fundings (payerRules payer) (map fst held) (payerFunds payer)) attempt
  where
    Booking{bookingOutput = (requestIn, requestOut), bookingRecord = record} = booking
    tip = minimumTip (parametersOf deployment)
    burning = attestationsHeld deployment held
    minted =
        tokenValue (applicationPolicyId deployment) (approval record) (-1)
            <> if Map.null burning then mempty else MultiAsset (Map.singleton (attestationPolicyId deployment) (Map.map negate burning))
    mintPurpose policy = ConwayMinting (AsIx (mintingIndex policy minted))
    refundOut = mkBasicTxOut refundTo (inject (Coin (unCoin (requestOut ^. coinTxOutL) - tip)))
    resolved =
        [referenceConfiguration references, referenceApplication references]
            <> [referenceAttestation references | not (null held)]
    attempt chosen funding = do
        let spent = bookingOutput booking : held <> fundingInputs funding
            inputs = Set.fromList (map fst spent)
            purposes =
                [
                    ( ConwaySpending (AsIx (spendingIndex requestIn inputs))
                    , spendActionData ReturnRegistration
                    , scriptExUnits
                    )
                , (mintPurpose (applicationPolicyId deployment), List [], scriptExUnits)
                ]
                    <> [(mintPurpose (attestationPolicyId deployment), bookingAttestationBurnData, scriptExUnits) | not (null held)]
            redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                spent
                [refundOut]
                (payerAddress payer)
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                        & vldtTxBodyL .~ validityOf validity
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)

-- | The attestations the outputs hold, by name: what a burn of them burns.
attestationsHeld :: RegistryDeployment -> [(TxIn, TxOut ConwayEra)] -> Map.Map AssetName Integer
attestationsHeld deployment held =
    Map.unionsWith
        (+)
        [ names
        | (_, out) <- held
        , let MultiAsset assets = assetsOf out
        , Just names <- [Map.lookup (attestationPolicyId deployment) assets]
        ]
