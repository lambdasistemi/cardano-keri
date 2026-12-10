{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Register
Description : The transactions that book a registration

Book a registration and premint the hash proof the fold burns.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Register (
    bookRegistrations,
    mintHashProof,
    premintHashProof,
) where

import Cardano.KERI.AID.Application (Action (..), HeldDatum (..), actionData, heldDatumData)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..))
import Cardano.KERI.AID.Checkpoint.EventDecoder (decodeSaidPreimage)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Wire (bookingAttestationIssueData, hashProofMintDataOver)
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
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (ChunkCertificate (..), certificateName, certificatePolicyId, chunkCertificatesOf, mintingTransaction)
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
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), scriptHashBytes)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    mintTxBodyL,
    mkBasicTxBody,
    referenceInputsTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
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
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Tx.Balance (
    computeScriptIntegrity,
 )
import Control.Monad (forM_, unless, when)
import Data.Bifunctor (first)
import Data.ByteString.Short qualified as SBS
import Data.List (tails)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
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

{- | The hash-proof mint of an inception of at most 1,024 bytes, paid to a party, over the units a caller has not measured: the premint
of 'premintHashProof' with no certificate.
-}
mintHashProof ::
    PParams ConwayEra ->
    RegistryDeployment ->
    Payer ->
    InceptionExport ->
    ValidityPlan ->
    Either RegistryTransactionError ConwayTx
mintHashProof parameters deployment payer export validity =
    fst <$> premintHashProof parameters deployment payer export [] validity Map.empty

{- | The premint of an inception: the evidence the fold burns, valid over the given interval, paid to a party. The signed bytes must
hash, with the SAID value dressed as keripy dresses it for the prefix kind, to the event's own SAID. The redeemer is the exact bytes,
the raw identifier and, for an event over 1,024 bytes, the claimed value of each chunk of the digest preimage; no position is supplied.
Each chunk's certificate is read by reference from the output given, which must hold the token the chunk and its value name; the
outputs that hold them do not fund the transaction. The units of the script are those a caller measured, or a placeholder to measure by.
-}
premintHashProof ::
    PParams ConwayEra ->
    RegistryDeployment ->
    Payer ->
    InceptionExport ->
    [(ChunkCertificate, (TxIn, TxOut ConwayEra))] ->
    ValidityPlan ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
premintHashProof parameters deployment payer export certified validity budgets = do
    if either (const False) ((== inceptionDigest export) . blake3Hash) (decodeSaidPreimage raw)
        then Right ()
        else Left InceptionDoesNotBindItsDigest
    needed <- chunkCertificatesOf export
    when (map fst certified /= needed) $
        Left (CertificatesDoNotMatchTheEvent "the certificates given are not one for each chunk of the event's digest preimage, in order")
    forM_ certified $ \(certificate, (ref, out)) ->
        case certificatePolicyId deployment of
            Just certificates | holdsToken certificates (certificateName certificate) out -> Right ()
            Just _ -> Left (CertificatesDoNotMatchTheEvent ("the output " <> show ref <> " does not hold the certificate of chunk " <> show (certificateIndex certificate)))
            Nothing -> Left NoChunkCertificatePolicy
    built <- firstFunded budgets (fundings (payerRules payer) (map (fst . snd) certified) (payerFunds payer)) attempt
    pure (built, Set.singleton purpose)
  where
    artifact = hashProofArtifact deployment
    policy = PolicyID (artifactScriptHash artifact)
    minted = MultiAsset (Map.singleton policy (Map.singleton proofName 1))
    proofOut = mkBasicTxOut (payerAddress payer) (MaryValue (Coin hashProofLovelace) minted)
    purpose = ConwayMinting (AsIx 0)
    evidence = inceptionEvidence export
    raw = reEventBytes evidence
    aid = cdCesrAid (inceptionDatum export)
    proofName = AssetName (SBS.toShort (inceptionProofName export))
    -- present at quantity one or more, as the policy reads it: a wallet may hold two copies of a certificate re-minted by a retried run in one output
    holdsToken certificates name out =
        let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
         in maybe False (>= 1) (Map.lookup certificates assets >>= Map.lookup (AssetName (SBS.toShort name)))
    attempt measured =
        mintingTransaction
            parameters
            payer
            validity
            artifact
            minted
            proofOut
            [reference | (_, reference) <- certified]
            ( Redeemers
                ( Map.singleton
                    purpose
                    ( Ledger.Data (hashProofMintDataOver raw aid [certificateValue certificate | (certificate, _) <- certified])
                    , Map.findWithDefault hashProofExUnits purpose measured
                    )
                )
            )
