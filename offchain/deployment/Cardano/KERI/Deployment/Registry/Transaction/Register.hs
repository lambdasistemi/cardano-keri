{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Register
Description : The transactions that book a registration

Book a registration and premint the hash proof the fold burns.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Register (
    bookRegistrations,
    mintHashProof,
) where

import Cardano.KERI.AID.Application (Action (..), HeldDatum (..), actionData, heldDatumData)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..))
import Cardano.KERI.AID.Checkpoint.EventDecoder (decodeSaidPreimage)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Wire (bookingAttestationIssueData, hashProofMintData)
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum)
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    assetsOf,
    balanced,
    firstFunded,
    fundings,
    hashProofBurnExUnits,
    hashProofBurnRedeemer,
    hashProofExUnits,
    mintingIndex,
    purposeSet,
    redeemerMap,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Registration (
    BookedRequest (..),
    approval,
    eligibleOpening,
    hashProofLovelace,
    inceptionProofName,
    requestLovelace,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment (..),
    RegistryReferences (..),
    RegistryTransactionError (..),
    ValidityPlan (..),
    applicationAddress,
    applicationHash,
    applicationPolicyId,
    attestationName,
    attestationPolicyId,
    hashProofArtifact,
    parametersOf,
    validityOf,
 )
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), mkCageScript, scriptHashBytes)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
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
import Cardano.Ledger.Api.Tx.Out (datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
    filterMultiAsset,
 )
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Tx.Balance (
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTxWith,
    computeScriptIntegrity,
 )
import Control.Monad (forM_, unless, when)
import Data.Bifunctor (first)
import Data.ByteString.Short qualified as SBS
import Data.List (tails)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((&), (.~))
import PlutusCore.Data (Data (..))

{- | The booking transaction of requests over a validity interval: it spends and burns the
hash proof each request's earlier premint left, mints each approval and the attestation
of each request (named for the real position of its output), and returns the attestations
in the ordinary change. Each request holds the lovelace the registry requires, moved by
the given difference: zero is the booking the application accepts.
-}
bookRegistrations ::
    PParams ConwayEra ->
    RegistryDeployment ->
    RegistryReferences ->
    Payer ->
    [BookedRequest] ->
    ValidityPlan ->
    -- | the lovelace each request holds beyond 'requestLovelace'
    Integer ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
bookRegistrations parameters deployment references payer requests validity difference budgets = do
    forM_ requests $ first InceptionCannotBeBooked . eligibleOpening deployment . bookedInception
    when (null requests) $ Left NothingToBook
    case [ref | (ref : later) <- tails (map (fst . bookedProof) requests), ref `elem` later] of
        reused : _ -> Left (ProofOutputReused reused)
        [] -> pure ()
    forM_ requests $ \request ->
        unless (holdsProof request) $
            Left (ProofIsNotTheInceptions (fst (bookedProof request)))
    firstFunded budgets (fundings (payerRules payer) (map (fst . bookedProof) requests) (payerFunds payer)) attempt
  where
    indexed = zip [0 ..] requests
    hashProofPolicy = PolicyID (artifactScriptHash (hashProofArtifact deployment))
    holdsProof request =
        assetsOf (snd (bookedProof request))
            == tokenValue hashProofPolicy (inceptionProofName (bookedInception request)) 1
                <> remainder (bookedProof request)
    -- what else the proof output holds is not the booking's concern
    remainder (_, out) =
        filterMultiAsset (\policy _ _ -> policy /= hashProofPolicy) (assetsOf out)
    minted =
        foldMap
            ( \(position, BookedRequest{bookedRecord = record, bookedInception = export}) ->
                tokenValue (applicationPolicyId deployment) (approval record) 1
                    <> tokenValue (attestationPolicyId deployment) (attestationName deployment position record) 1
                    <> tokenValue hashProofPolicy (inceptionProofName export) (-1)
            )
            indexed
    requestOut BookedRequest{bookedRecord = record} =
        mkBasicTxOut
            (applicationAddress deployment)
            ( MaryValue
                (Coin (requestLovelace (parametersOf deployment) record + difference))
                (tokenValue (applicationPolicyId deployment) (approval record) 1)
            )
            & datumTxOutL .~ mkInlineDatum (heldDatumData (Registration record))
    resolved =
        [ referenceConfiguration references
        , referenceApplication references
        , referenceAttestation references
        , referenceHashProof references
        ]
    attempt chosen funding = do
        let mintIx policy = fromIntegral (mintingIndex policy minted)
            purposes =
                [
                    ( ConwayMinting (AsIx (mintIx (applicationPolicyId deployment)))
                    , List [actionData (BookRegistration position) | (position, _) <- indexed]
                    , scriptExUnits
                    )
                ,
                    ( ConwayMinting (AsIx (mintIx (attestationPolicyId deployment)))
                    , bookingAttestationIssueData
                        (scriptHashBytes (applicationHash deployment))
                        [ (position, inceptionEvidence (bookedInception request))
                        | (position, request) <- indexed
                        ]
                    , scriptExUnits
                    )
                ,
                    ( ConwayMinting (AsIx (mintIx hashProofPolicy))
                    , hashProofBurnRedeemer
                    , hashProofBurnExUnits
                    )
                ]
            redeemers = redeemerMap chosen purposes
        built <-
            balanced
                parameters
                resolved
                (map bookedProof requests <> fundingInputs funding)
                (map requestOut requests)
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

{- | The hash-proof mint of an inception, paid to a party: the evidence the fold
burns, valid over the given interval. The signed bytes must hash, with the SAID
value dressed as keripy dresses it for the prefix kind, to the event's own SAID.
The redeemer is the exact bytes and the raw identifier; no position is supplied.
-}
mintHashProof ::
    PParams ConwayEra ->
    RegistryDeployment ->
    Payer ->
    InceptionExport ->
    ValidityPlan ->
    Either RegistryTransactionError ConwayTx
mintHashProof parameters deployment payer export validity = do
    if either (const False) ((== inceptionDigest export) . blake3Hash) (decodeSaidPreimage raw)
        then Right ()
        else Left InceptionDoesNotBindItsDigest
    firstFunded Map.empty (fundings (payerRules payer) [] (payerFunds payer)) (const attempt)
  where
    artifact = hashProofArtifact deployment
    policy = PolicyID (artifactScriptHash artifact)
    minted = MultiAsset (Map.singleton policy (Map.singleton proofName 1))
    proofOut = mkBasicTxOut (payerAddress payer) (MaryValue (Coin hashProofLovelace) minted)
    redeemers =
        Redeemers $
            Map.singleton
                (ConwayMinting (AsIx 0))
                (Ledger.Data hashProofRedeemer, hashProofExUnits)
    evidence = inceptionEvidence export
    raw = reEventBytes evidence
    aid = cdCesrAid (inceptionDatum export)
    proofName = AssetName (SBS.toShort (inceptionProofName export))
    hashProofRedeemer = hashProofMintData raw aid
    attempt funding =
        balancedTx
            <$> first
                (BalanceRefused . show)
                ( balanceTxWith
                    parameters
                    (fundingInputs funding)
                    (CollateralUtxos [fundingCollateral funding])
                    []
                    (payerAddress payer)
                    Nothing
                    ( mkBasicTx
                        ( mkBasicTxBody
                            & inputsTxBodyL .~ Set.fromList (map fst (fundingInputs funding))
                            & outputsTxBodyL .~ StrictSeq.singleton proofOut
                            & mintTxBodyL .~ minted
                            & collateralInputsTxBodyL .~ Set.singleton (fst (fundingCollateral funding))
                            & vldtTxBodyL .~ validityOf validity
                            & scriptIntegrityHashTxBodyL
                                .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                        )
                        & witsTxL . scriptTxWitsL
                            .~ Map.singleton
                                (artifactScriptHash artifact)
                                (mkCageScript (artifactProgram artifact))
                        & witsTxL . rdmrsTxWitsL .~ redeemers
                    )
                )
