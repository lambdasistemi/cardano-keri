{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.AID.E2E.RegistrationFold
Description : The registration fold the checkpoint devnet journeys build themselves

Devnet test support, moved unchanged from the product library: it builds exactly the transaction the
product builder built (same inputs, outputs, redeemers and validity), so the journeys keep their evidence.

It exists because the checkpoint devnet has no Koios front end and Singular has no session over a node
connection yet (https://github.com/lambdasistemi/singular/issues/857): the shipped fold is Singular's, and
the journeys on this devnet cannot reach it. When that lands the journeys move to Singular's fold and this
module goes. Nothing in the product libraries or in the deployment specs imports it.

Fold a booked request into the registry, with the trie root and proof helpers the fold builds on.
-}
module Cardano.KERI.AID.E2E.RegistrationFold (
    FoldPlan (..),
    FoldBuildError (..),
    foldRegistration,
    registryRootOf,
    registryProof,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference, RegistrationData (..), SpendAction (..), activeLeaf, spendActionData, terminalLeaf)
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum, rawInlineData)
import Cardano.KERI.AID.E2E.FoldGuard (FoldRefusal (..), foldRefusal)
import Cardano.KERI.AID.E2E.MpfProof (prove)
import Cardano.KERI.AID.E2E.MpfTrie qualified as Trie
import Cardano.KERI.Deployment.Registry qualified as Registry
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    balanced,
    firstFunded,
    fundings,
    mintingIndex,
    purposeSet,
    redeemerMap,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Registration (approval, deliveredHolding)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Budgets, BuiltTransaction, Payer (..), RegistryDeployment (..), RegistryReferences (..), RegistryTransactionError, ValidityPlan (..), activeTokenName, applicationPolicyId, parametersOf, registryOf, seedOf, singularProofStep, stateAddress, statePolicyId, validityOf)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    mintTxBodyL,
    mkBasicTxBody,
    referenceInputsTxBodyL,
    treasuryDonationTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Tx.Balance (computeScriptIntegrity, spendingIndex)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))
import Singular.Registry.TxBuilder.Internal (emptyRoot)
import Singular.Registry.Types qualified as Singular
import Singular.State.Records (Change (..), foldRedeemer, foldedRedeemer, stateDatum)

{- | The fold of a booked request into the registry by a party: the state script inserts
the key, the application burns the approval and the holding is delivered to the
checkpoint address with the committed datum and exactly the committed deposit. The
fold shows no evidence, spends no hash proof and withdraws nothing: the booking
has already attested the inception.
-}
data FoldPlan = FoldPlan
    { foldRequest :: !(TxIn, TxOut ConwayEra)
    -- ^ the booked request the fold spends
    , foldBooked :: !RegistrationData
    -- ^ the record the request holds
    , foldRegistered :: ![ByteString]
    -- ^ the keys the registry already holds as active
    , foldTerminated :: ![ByteString]
    -- ^ the keys the registry holds as terminal, as the caller recorded them
    , foldState :: !(TxIn, TxOut ConwayEra)
    -- ^ the registry state output the fold spends
    , foldValidity :: !ValidityPlan
    , foldPayer :: !Payer
    }

-- | Why the fold was not built: the guard refused it by name, or the transaction could not be built.
data FoldBuildError
    = FoldRefusedBy !FoldRefusal
    | FoldBuildFailed !RegistryTransactionError

{- | Fold a booked request into the registry. Nothing is computed for a request
whose key the registry holds, or when the keys given are not the registry the
state output holds: the refusal is returned by name.
-}
foldRegistration ::
    PParams ConwayEra ->
    RegistryDeployment ->
    RegistryReferences ->
    FoldPlan ->
    Budgets ->
    Either FoldBuildError BuiltTransaction
foldRegistration parameters deployment references plan budgets = do
    foldGuard (foldRegistered plan) (foldTerminated plan) key (snd (foldState plan))
    first FoldBuildFailed (firstFunded budgets (fundings (payerRules (foldPayer plan)) [] (payerFunds (foldPayer plan))) attempt)
  where
    (requestIn, _) = foldRequest plan
    record = foldBooked plan
    (stateIn, stateOutBefore) = foldState plan
    key = requestKey record
    active = activeTokenName (registryOf deployment) key
    minted =
        tokenValue (applicationPolicyId deployment) (approval record) (-1)
            <> tokenValue (statePolicyId deployment) active 1
    stateOut =
        mkBasicTxOut
            (stateAddress deployment)
            ( MaryValue
                (stateOutBefore ^. coinTxOutL)
                (tokenValue (statePolicyId deployment) (seedName (seedOf deployment)) 1)
            )
            & datumTxOutL .~ mkInlineDatum (stateDatum newRoot)
    cost = registrationCost (parametersOf deployment)
    (proofSteps, newRoot) = registryProof (foldRegistered plan) (foldTerminated plan) key
    resolved =
        [ referenceConfiguration references
        , referenceApplication references
        , referenceState references
        ]

    attempt chosen funding = do
        let spent =
                [foldRequest plan, foldState plan]
                    <> fundingInputs funding
            inputs = Set.fromList (map fst spent)
            mintIx policy = fromIntegral (mintingIndex policy minted)
            purposes =
                [
                    ( ConwaySpending (AsIx (spendingIndex requestIn inputs))
                    , spendActionData (FoldRegistration 0)
                    , scriptExUnits
                    )
                ,
                    ( ConwaySpending (AsIx (spendingIndex stateIn inputs))
                    , foldRedeemer
                        (seedTxIn (seedOf deployment))
                        [ Register
                            { changeRequest = requestIn
                            , changeKey = key
                            , changeHolding = 0
                            , changeDeposit = requestDeposit record
                            , changeProof = proofSteps
                            }
                        ]
                    , scriptExUnits
                    )
                , (ConwayMinting (AsIx (mintIx (applicationPolicyId deployment))), List [], scriptExUnits)
                , (ConwayMinting (AsIx (mintIx (statePolicyId deployment))), foldedRedeemer, scriptExUnits)
                ]
            redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                spent
                [deliveredHolding deployment record, stateOut]
                (payerAddress (foldPayer plan))
                funding
                ( mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ minted
                        & treasuryDonationTxBodyL .~ Coin cost
                        & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                        & vldtTxBodyL .~ validityOf (foldValidity plan)
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
        pure (built, purposeSet purposes)

{- | What the builder checks before it computes anything for a fold: the
request's key is not one the registry holds, and the keys it was given are
the registry the chain holds (their root is the state output's datum).
-}
foldGuard ::
    [ByteString] ->
    [ByteString] ->
    ByteString ->
    TxOut ConwayEra ->
    Either FoldBuildError ()
foldGuard registered terminated key stateOut =
    case foldRefusal registered terminated key of
        Just refusal -> Left (FoldRefusedBy refusal)
        Nothing
            | rawInlineData stateOut /= Just (stateDatum (registryRootOf registered terminated)) ->
                Left (FoldRefusedBy KeysAreNotTheRegistry)
            | otherwise -> Right ()

-- | The root of a registry holding the given active and terminal keys.
registryRootOf :: [ByteString] -> [ByteString] -> ByteString
registryRootOf [] [] = emptyRoot
registryRootOf active terminated =
    Trie.rootOf
        ( Trie.build
            ([(held, activeLeaf) | held <- active] <> [(held, terminalLeaf) | held <- terminated])
        )

{- | The proof that a key is absent from the registry that holds the keys, and
the root after it is inserted: the registry binds every key to the active leaf.
-}
registryProof :: [ByteString] -> [ByteString] -> ByteString -> ([Singular.ProofStep], ByteString)
registryProof registered terminated key =
    ( map singularProofStep (prove tree key)
    , Trie.rootOf tree
    )
  where
    tree =
        Trie.build
            ( [(held, activeLeaf) | held <- registered <> [key]]
                <> [(held, terminalLeaf) | held <- terminated]
            )

-- | The name of the state token of the registry a seed creates, for a seed known to be an output.
seedName :: OutputReference -> ByteString
seedName seed = either (error . ("the seed of the registry: " <>)) id (Registry.stateTokenName seed)

-- | The input a seed names, for a seed known to be an output.
seedTxIn :: OutputReference -> TxIn
seedTxIn seed = either (error . ("the seed of the registry: " <>)) id (Registry.seedInput seed)
