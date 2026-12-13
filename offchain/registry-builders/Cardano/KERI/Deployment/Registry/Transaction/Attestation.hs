{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Attestation
Description : The transactions of the freshness attestation: mint, claim, burn (#731)

The skeleton of the builders of the attestation minting policy (slice 3a). Every builder refuses: the behaviour is absent.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Attestation (
    AttestationContext (..),
    AttestationPolicy (..),
    AttestationError (..),
    contextOfDeployment,
    deriveFreshnessPolicy,
    mintRedeemerData,
    observedOutputOf,
    mintRequest,
    OutputReader,
    findCheckpoint,
    mintAttestation,
    claimAttestation,
    burnAttestation,
    attestationHeld,
) where

import Cardano.KERI.AID.Application (Credential (..), OutputReference)
import Cardano.KERI.AID.Consumer (ObservedOutput (..), OutputDatum (..))
import Cardano.KERI.AID.Freshness.Mint (MintRedeemer, MintRefusal)
import Cardano.KERI.AID.Freshness.Reply (AssembleError, CodecError)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer,
    RegistryDeployment,
    RegistryTransactionError (..),
    ValidityPlan,
 )
import Cardano.KERI.Deployment.Script (Blueprint, ScriptArtifact)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.TxIn (TxIn)
import Data.ByteString (ByteString)
import PlutusCore.Data (Data (..))
import Singular.Registry.LedgerProvider (OutputQuery, Outputs, ReadFailure)

-- | The two release constants the policy is applied to: the state policy and the application policy of the registries a release creates.
data AttestationContext = AttestationContext
    { acStatePolicy :: !ByteString
    , acApplicationPolicy :: !ByteString
    }
    deriving stock (Eq, Show)

-- | The policy applied to the context, and the output that publishes it as a reference script when it is published.
data AttestationPolicy = AttestationPolicy
    { policyArtifact :: !ScriptArtifact
    , policyReference :: !(Maybe (TxIn, TxOut ConwayEra))
    }

-- | Why no transaction is built.
data AttestationError
    = ReplyStreamRefused !CodecError
    | RepliesRefused !AssembleError
    | RepliesAreOfAnotherIdentifier
    | CheckpointNotRead !ReadFailure
    | NoCheckpointHolder
    | SeveralCheckpointHolders !Int
    | CheckpointIsNotLive
    | MintRefused !MintRefusal
    | NothingHeldToBurn !ByteString
    | BuildRefused !RegistryTransactionError
    deriving stock (Eq, Show)

refuses :: Either AttestationError a
refuses = Left (BuildRefused (BalanceRefused "absent"))

contextOfDeployment :: RegistryDeployment -> AttestationContext
contextOfDeployment _ = AttestationContext "" ""

deriveFreshnessPolicy :: Blueprint -> AttestationContext -> Either String ScriptArtifact
deriveFreshnessPolicy _ _ = Left "absent"

mintRedeemerData :: MintRedeemer -> Data
mintRedeemerData _ = I 0

observedOutputOf :: TxOut ConwayEra -> ObservedOutput
observedOutputOf _ = ObservedOutput (KeyCredential "") [] DatumAbsent

mintRequest :: OutputReference -> ByteString -> TxOut ConwayEra -> ByteString -> Either AttestationError MintRedeemer
mintRequest _ _ _ _ = refuses

-- | A read of the ledger provider's outputs, as Singular's session gives it.
type OutputReader m = OutputQuery -> m (Either ReadFailure Outputs)

findCheckpoint :: (Monad m) => OutputReader m -> AttestationContext -> OutputReference -> ByteString -> m (Either AttestationError (TxIn, TxOut ConwayEra))
findCheckpoint _ _ _ _ = pure (Left (BuildRefused (BalanceRefused "absent")))

mintAttestation ::
    PParams ConwayEra ->
    AttestationContext ->
    AttestationPolicy ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    MintRedeemer ->
    ValidityPlan ->
    Budgets ->
    Either AttestationError BuiltTransaction
mintAttestation _ _ _ _ _ _ _ _ = refuses

claimAttestation ::
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    MintRedeemer ->
    ByteString ->
    Data ->
    ValidityPlan ->
    Budgets ->
    Either AttestationError BuiltTransaction
claimAttestation _ _ _ _ _ _ _ _ _ = refuses

burnAttestation ::
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    [(TxIn, TxOut ConwayEra)] ->
    [ByteString] ->
    Budgets ->
    Either AttestationError BuiltTransaction
burnAttestation _ _ _ _ _ _ = refuses

attestationHeld :: AttestationPolicy -> TxOut ConwayEra -> [ByteString]
attestationHeld _ _ = []
