{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Deploy
Description : The transactions that publish and create a registry

Publish the state template and the reference scripts, and create the registry's configuration and state.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Deploy (
    publishTemplate,
    publishReferenceScript,
    publishTemplateAndSeed,
    matchesJointConfiguration,
    createConfiguration,
) where

import Cardano.KERI.AID.Application (
    Action (..),
    ApplicationParameters (..),
    Credential (..),
    HeldDatum (..),
    StateMint (..),
    actionData,
    configurationTokenName,
    heldDatumData,
    stateDatumData,
    stateMintData,
    stateTokenName,
 )
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum, rawInlineData)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    balanced,
    firstFunded,
    firstSuccess,
    fundings,
    mintingIndex,
    purposeSet,
    redeemerMap,
    scriptExUnits,
    spendingSets,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Fold (emptyRoot)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (recordLovelace)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment (..),
    RegistryTransactionError (..),
    applicationAddress,
    applicationHash,
    applicationPolicyId,
    checkpointHash,
    endOnly,
    outputReferenceOf,
    parametersOf,
    registryOf,
    seedOf,
    stateAddress,
    statePolicyId,
 )
import Cardano.KERI.Deployment.Script (scriptHashBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    referenceInputsTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    addrTxOutL,
    datumTxOutL,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), StrictMaybe (SJust))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams, Script)
import Cardano.Ledger.Credential (Credential (..))
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo)
import Cardano.Tx.Balance (BalanceResult (..), balanceTx, computeScriptIntegrity)
import Control.Monad (when)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))
import PlutusCore.Data qualified as PLC

{- | Publish the template of the state script: an output holding the given
lovelace whose inline datum is the template bytes, referenced by the genesis.
-}
publishTemplate ::
    -- | the exclusive upper slot of the transaction
    Maybe SlotNo ->
    PParams ConwayEra ->
    Payer ->
    -- | the lovelace of the published output
    Coin ->
    ByteString ->
    Either RegistryTransactionError ConwayTx
publishTemplate end parameters payer lovelace template =
    publishOutput
        end
        parameters
        payer
        ( mkBasicTxOut (payerAddress payer) (inject lovelace)
            & datumTxOutL .~ mkInlineDatum (B template)
        )

-- | Publish a script as a reference script of an output holding the given lovelace.
publishReferenceScript ::
    -- | the exclusive upper slot of the transaction
    Maybe SlotNo ->
    PParams ConwayEra ->
    Payer ->
    -- | the lovelace of the published output
    Coin ->
    Script ConwayEra ->
    Either RegistryTransactionError ConwayTx
publishReferenceScript end parameters payer lovelace script =
    publishOutput
        end
        parameters
        payer
        ( mkBasicTxOut (payerAddress payer) (inject lovelace)
            & referenceScriptTxOutL .~ SJust script
        )

publishOutput ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    Payer ->
    TxOut ConwayEra ->
    Either RegistryTransactionError ConwayTx
publishOutput end parameters payer output = publishOutputs end parameters payer [output]

{- | The publication of the template that also creates the output the registry will be created
from, for a wallet that holds one output of lovelace alone: it is the output after the
template's, so the wallet keeps the change to pay for the rest, as public Singular's chained
seed does. The seed holds the given lovelace.
-}
publishTemplateAndSeed ::
    -- | the exclusive upper slot of the transaction
    Maybe SlotNo ->
    PParams ConwayEra ->
    Payer ->
    -- | the lovelace of the published output
    Coin ->
    -- | the lovelace of the seed
    Coin ->
    ByteString ->
    Either RegistryTransactionError ConwayTx
publishTemplateAndSeed end parameters payer lovelace seedLovelace template =
    publishOutputs
        end
        parameters
        payer
        [ mkBasicTxOut (payerAddress payer) (inject lovelace)
            & datumTxOutL .~ mkInlineDatum (B template)
        , mkBasicTxOut (payerAddress payer) (inject seedLovelace)
        ]

publishOutputs ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    Payer ->
    [TxOut ConwayEra] ->
    Either RegistryTransactionError ConwayTx
publishOutputs end parameters payer outputs =
    firstSuccess
        [ balancedTx
            <$> first
                (BalanceRefused . show)
                (balanceTx parameters inputs [] (payerAddress payer) skeleton)
        | inputs <- spendingSets 1 (payerFunds payer)
        ]
  where
    skeleton =
        mkBasicTx
            ( mkBasicTxBody
                & outputsTxBodyL .~ StrictSeq.fromList outputs
                & vldtTxBodyL .~ endOnly end
            )

configurationDatum :: RegistryDeployment -> ApplicationParameters -> PLC.Data
configurationDatum deployment parameters =
    let checkpoint = ScriptCredential (scriptHashBytes (checkpointHash deployment))
     in heldDatumData $ case registryMaxEquivocators (deploymentTerms deployment) of
            Nothing -> Configuration parameters checkpoint
            Just bound -> JointConfiguration parameters checkpoint bound

-- | Resolve the profile against the unique, permanently held genesis record.
matchesJointConfiguration :: RegistryDeployment -> TxOut ConwayEra -> Bool
matchesJointConfiguration deployment output =
    case output ^. addrTxOutL of
        Addr network (ScriptHashObj application) _ ->
            network == deploymentNetwork deployment
                && application == applicationHash deployment
                && assets == tokenValue (applicationPolicyId deployment) (configurationTokenName (registryOf deployment)) 1
                && rawInlineData output == Just (configurationDatum deployment (parametersOf deployment))
        _ -> False
  where
    MaryValue _ assets = output ^. valueTxOutL

{- | The genesis of the registry: spend the seed, mint the state token into an
empty state and the configuration token into the configuration record, with the
template and the two scripts by reference. The seed is the output the
registry's identity is derived from: any other is refused. The payer's outputs
fund what the seed does not cover and one of them is the collateral.
-}
createConfiguration ::
    -- | the exclusive upper slot of the transaction
    Maybe SlotNo ->
    PParams ConwayEra ->
    RegistryDeployment ->
    -- | the template and the two reference scripts the genesis reads
    [(TxIn, TxOut ConwayEra)] ->
    Payer ->
    -- | the seed output
    (TxIn, TxOut ConwayEra) ->
    -- | the parameters the configuration record holds
    ApplicationParameters ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
createConfiguration end parameters deployment references payer seedUtxo configured budgets = do
    when (outputReferenceOf (fst seedUtxo) /= seedOf deployment) $
        Left SeedIsNotTheRegistrys
    firstFunded budgets (fundings (payerRules payer) [fst seedUtxo] (payerFunds payer)) attempt
  where
    stateName = stateTokenName (seedOf deployment)
    configName = configurationTokenName (registryOf deployment)
    stateMinted = tokenValue (statePolicyId deployment) stateName 1
    configMinted = tokenValue (applicationPolicyId deployment) configName 1
    minted = stateMinted <> configMinted
    stateOut =
        mkBasicTxOut
            (stateAddress deployment)
            (MaryValue (Coin recordLovelace) stateMinted)
            & datumTxOutL .~ mkInlineDatum (stateDatumData emptyRoot)
    configOut =
        mkBasicTxOut
            (applicationAddress deployment)
            (MaryValue (Coin recordLovelace) configMinted)
            & datumTxOutL
                .~ mkInlineDatum
                    (configurationDatum deployment configured)
    stateIx = fromIntegral (mintingIndex (statePolicyId deployment) minted)
    appIx = fromIntegral (mintingIndex (applicationPolicyId deployment) minted)
    purposes =
        [ (ConwayMinting (AsIx stateIx), stateMintData (Genesis (seedOf deployment)), scriptExUnits)
        ,
            ( ConwayMinting (AsIx appIx)
            , List [actionData (CreateConfiguration (registryOf deployment) (seedOf deployment) 1)]
            , scriptExUnits
            )
        ]
    attempt chosen funding = do
        let redeemers = redeemerMap chosen purposes
            spent = seedUtxo : fundingInputs funding
        built <-
            balanced
                parameters
                references
                spent
                [stateOut, configOut]
                (payerAddress payer)
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & vldtTxBodyL .~ endOnly end
                        & referenceInputsTxBodyL .~ Set.fromList (map fst references)
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)
