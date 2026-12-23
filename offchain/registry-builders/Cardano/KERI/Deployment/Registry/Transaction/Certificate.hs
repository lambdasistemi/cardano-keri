{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Certificate
Description : The chunk certificates of an event over 1,024 bytes

An inception over 1,024 bytes is hashed in chunks of 1,024 bytes. The certificate of a chunk is a token of the chunk-certificate
policy, minted by a transaction that computes the chunk's value itself; the premint reads the certificates by reference. This module
cuts an event into its chunks, writes the transaction that mints one certificate, and carries the transaction shape both the
certificate and the premint share: one script in the witnesses, one token minted, funded and collateralised by the payer.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Certificate (
    ChunkCertificate (..),
    certificateName,
    chunkCertificatesOf,
    certificatePolicyId,
    mintChunkCertificate,
    mintingTransaction,
) where

import Cardano.KERI.AID.Blake3.Chunks (chunkCertificateName, chunkSize, chunkValue)
import Cardano.KERI.AID.Checkpoint.EventDecoder (decodeSaidPreimage)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    firstFunded,
    fundings,
    hashProofExUnits,
    tokenValue,
    withinOutputRules,
    withinSize,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment (..),
    RegistryTransactionError (..),
    ValidityPlan,
    scriptOfProgram,
    validityOf,
 )
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), observerChunkCertificate)
import Cardano.Ledger.Address (Addr)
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
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, getMinCoinTxOut, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset, PolicyID (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Tx.Balance (BalanceResult (..), CollateralUtxos (..), balanceTxWith, computeScriptIntegrity)
import Control.Monad ((<=<))
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Word (Word64)
import Lens.Micro ((&), (.~))
import PlutusCore.Data (Data (..))

-- | One chunk of the digest preimage of an event over 1,024 bytes, with the chaining value it has.
data ChunkCertificate = ChunkCertificate
    { certificateIndex :: !Word64
    , certificateChunk :: !ByteString
    , certificateValue :: !ByteString
    }
    deriving stock (Eq, Show)

-- | The name of the token that certifies a chunk and its value.
certificateName :: ChunkCertificate -> ByteString
certificateName ChunkCertificate{certificateIndex = index, certificateChunk = chunk, certificateValue = value} =
    chunkCertificateName index chunk value

{- | The certificates an inception needs: none when its digest preimage is one chunk, else one for each 1,024-byte chunk of the
preimage, as the premint cuts it.
-}
chunkCertificatesOf :: InceptionExport -> Either RegistryTransactionError [ChunkCertificate]
chunkCertificatesOf export =
    case decodeSaidPreimage (reEventBytes (inceptionEvidence export)) of
        Left failure -> Left (InceptionCannotBeBooked (show failure))
        Right preimage
            | BS.length preimage <= chunkSize -> Right []
            | otherwise -> Right [ChunkCertificate index chunk (chunkValue index chunk) | (index, chunk) <- zip [0 ..] (pieces preimage)]
  where
    pieces bytes
        | BS.null bytes = []
        | otherwise = BS.take chunkSize bytes : pieces (BS.drop chunkSize bytes)

-- | The policy of the chunk certificates of a deployment, when its blueprint derives one.
certificatePolicyId :: RegistryDeployment -> Maybe PolicyID
certificatePolicyId =
    fmap (PolicyID . artifactScriptHash) . observerChunkCertificate . scriptsObservers . deploymentScripts

{- | The transaction that mints the certificate of one chunk of 1 to 1,024 bytes at an index, and pays it to the payer. The policy
computes the chunk's value itself; the redeemer is the index and the chunk.
-}
mintChunkCertificate ::
    PParams ConwayEra ->
    RegistryDeployment ->
    Payer ->
    Word64 ->
    ByteString ->
    ValidityPlan ->
    Budgets ->
    Either RegistryTransactionError BuiltTransaction
mintChunkCertificate parameters deployment payer index chunk validity budgets = do
    if BS.null chunk || BS.length chunk > chunkSize
        then Left (ChunkOutOfBounds (BS.length chunk))
        else Right ()
    policy <- maybe (Left NoChunkCertificatePolicy) Right (certificatePolicyId deployment)
    artifact <-
        maybe (Left NoChunkCertificatePolicy) Right (observerChunkCertificate (scriptsObservers (deploymentScripts deployment)))
    let minted = tokenValue policy (chunkCertificateName index chunk (chunkValue index chunk)) 1
        purpose = ConwayMinting (AsIx 0)
        redeemer = Constr 0 [I (fromIntegral index), B chunk]
        output = holding parameters (payerAddress payer) minted
    built <-
        firstFunded budgets (fundings (payerRules payer) [] (payerFunds payer)) $ \measured funding ->
            mintingTransaction
                parameters
                payer
                validity
                artifact
                minted
                output
                []
                (Redeemers (Map.singleton purpose (Ledger.Data redeemer, Map.findWithDefault hashProofExUnits purpose measured)))
                funding
    pure (built, Set.singleton purpose)

-- | An output of an address that holds the value at its own minimum lovelace.
holding :: PParams ConwayEra -> Addr -> MultiAsset -> TxOut ConwayEra
holding parameters address minted =
    let probe = mkBasicTxOut address (MaryValue (Coin 0) minted)
        atFirst = getMinCoinTxOut parameters probe
        atSecond = getMinCoinTxOut parameters (probe & coinTxOutL .~ atFirst)
     in probe & coinTxOutL .~ max atFirst atSecond

{- | A transaction of one minting script, carried in its witnesses, that mints the tokens given, makes the one output and reads the
outputs given by reference; the payer's funding pays it and collateralises it.
-}
mintingTransaction ::
    PParams ConwayEra ->
    Payer ->
    ValidityPlan ->
    ScriptArtifact ->
    MultiAsset ->
    TxOut ConwayEra ->
    [(TxIn, TxOut ConwayEra)] ->
    Redeemers ConwayEra ->
    Funding ->
    Either RegistryTransactionError ConwayTx
mintingTransaction parameters payer validity artifact minted output referenced redeemers funding =
    (withinSize parameters <=< withinOutputRules parameters) . balancedTx
        =<< first
            (BalanceRefused . show)
            ( balanceTxWith
                parameters
                (fundingInputs funding)
                (CollateralUtxos [fundingCollateral funding])
                referenced
                (payerAddress payer)
                Nothing
                ( mkBasicTx
                    ( mkBasicTxBody
                        & inputsTxBodyL .~ Set.fromList (map fst (fundingInputs funding))
                        & outputsTxBodyL .~ StrictSeq.singleton output
                        & mintTxBodyL .~ minted
                        & referenceInputsTxBodyL .~ Set.fromList (map fst referenced)
                        & collateralInputsTxBodyL .~ Set.singleton (fst (fundingCollateral funding))
                        & vldtTxBodyL .~ validityOf validity
                        & scriptIntegrityHashTxBodyL
                            .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                    )
                    & witsTxL . scriptTxWitsL
                        .~ Map.singleton
                            (artifactScriptHash artifact)
                            (scriptOfProgram (artifactProgram artifact))
                    & witsTxL . rdmrsTxWitsL .~ redeemers
                )
            )
