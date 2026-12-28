{- |
Module      : Cardano.KERI.Deployment.Registry.Paid
Description : What an earlier run of a registration paid for and the paying address still holds

A registration that stopped part way leaves chunk certificates, and perhaps the hash proof of its event, at the paying
address. They are judged from the values of the outputs alone: the policy and the name computed from the event. A
certificate counts at quantity one or more, as the premint reads it; a hash proof at exactly one, alone under its policy,
as a booking burns it. Neither a position, nor an amount of lovelace, nor anything noted on disk says what an output holds.
-}
module Cardano.KERI.Deployment.Registry.Paid (
    Paid (..),
    nothingPaid,
    paidAmong,
    paidOutputs,
) where

import Cardano.KERI.Deployment.KEL (InceptionExport)
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (ChunkCertificate (..), certificateName, certificatePolicyId, chunkCertificatesOf)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (inceptionProofName)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment, hashProofArtifact)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (SNothing))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.Data qualified as Ledger
import Cardano.Ledger.TxIn (TxIn)
import Data.ByteString.Short qualified as SBS
import Data.Either (fromRight)
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Word (Word64)
import Lens.Micro ((^.))

-- | What is already paid for: the hash proof of the event, or else the certificate of each chunk that has one.
data Paid = Paid
    { paidProof :: !(Maybe (TxIn, TxOut ConwayEra))
    , paidCertificates :: !(Map Word64 (TxIn, TxOut ConwayEra))
    -- ^ by the index of the chunk; empty when there is a proof, which needs none
    }

nothingPaid :: Paid
nothingPaid = Paid Nothing Map.empty

-- | The outputs a registration would use of what is paid for.
paidOutputs :: Paid -> [TxIn]
paidOutputs paid = map fst (maybe [] pure (paidProof paid) <> Map.elems (paidCertificates paid))

{- | What the outputs of the paying address hold of the registration of this event. Of two outputs that would do, the one
with the lower reference is taken.
-}
paidAmong :: RegistryDeployment -> InceptionExport -> [(TxIn, TxOut ConwayEra)] -> Paid
paidAmong deployment export outputs = case lowest proves of
    Just proof -> Paid (Just proof) Map.empty
    Nothing ->
        Paid
            Nothing
            (Map.fromList [(certificateIndex certificate, found) | certificate <- needed, Just found <- [lowest (certifies certificate)]])
  where
    needed = fromRight [] (chunkCertificatesOf export)
    lowest wanted = listToMaybe (sortOn fst (filter (wanted . snd) outputs))
    -- what a booking burns: this event's proof and no other token of the proof policy, in an output that is money otherwise
    proves out =
        under (PolicyID (artifactScriptHash (hashProofArtifact deployment))) out == Just (Map.singleton (assetName (inceptionProofName export)) 1)
            && out ^. referenceScriptTxOutL == SNothing
            && out ^. datumTxOutL == Ledger.NoDatum
    -- at quantity one or more: an output may hold two copies of a certificate that a retried run minted again
    certifies certificate out =
        maybe False (>= 1) (certificatePolicyId deployment >>= \policy -> under policy out >>= Map.lookup (assetName (certificateName certificate)))
    under policy out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) -> Map.lookup policy assets
    assetName = AssetName . SBS.toShort
