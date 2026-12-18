{- |
Module      : Cardano.KERI.Deployment.AdvanceAttestationScripts
Description : the applied programs of the two-policy advance

The derivation chain of the attested generation: the fact policy applied to the
version, the change policy applied to the version and the fact policy's hash, and
the checkpoint applied (as the deployed generation's, with the same registry,
application and terms) to the change policy's hash in place of the advance
observer's. The claim policy is applied to the version and the fact policy's
hash. The enforcement and entitlement observers are those of the deployed
generation.
-}
module Cardano.KERI.Deployment.AdvanceAttestationScripts (
    AdvanceAttestation (..),
    deriveAdvanceAttestation,
    deriveJointAdvanceAttestation,
    deriveAttestedCheckpoint,
    deriveSuspensionClaim,
) where

import Cardano.KERI.AID.Application (registryIdentityData)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), RegistryIdentity, ScriptArtifact (..), applyCheckpointParams, mkAppliedArtifact, requireValidator, v1CheckpointVersion)
import Data.ByteString (ByteString)
import Data.Text (Text)
import PlutusCore.Data (Data (..))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)

-- | The two attestation policies, the second applied to the first.
data AdvanceAttestation = AdvanceAttestation
    { attestationFact :: !ScriptArtifact
    , attestationChange :: !ScriptArtifact
    }
    deriving stock (Eq, Show)

-- | The fact policy and the change policy of a blueprint.
deriveAdvanceAttestation :: Blueprint -> Either String AdvanceAttestation
deriveAdvanceAttestation = derivePolicies "advance_attestation.advance_attestation.mint" (\fact -> [I v1CheckpointVersion, B fact])

-- | The protected change policy reads the configuration of this registry at the application.
deriveJointAdvanceAttestation :: ByteString -> RegistryIdentity -> Blueprint -> Either String AdvanceAttestation
deriveJointAdvanceAttestation application registry =
    derivePolicies "advance_attestation.joint_advance.mint" (\fact -> [B application, registryIdentityData registry, B fact])

derivePolicies :: Text -> (ByteString -> [Data]) -> Blueprint -> Either String AdvanceAttestation
derivePolicies changeTitle changeParameters blueprint = do
    (factValidator, factProgram) <-
        requireValidator
            blueprint
            "event_attestation.event_attestation.mint"
            "event-attestation"
    fact <-
        mkAppliedArtifact
            "event-attestation"
            "minting-policy"
            factValidator
            [I v1CheckpointVersion]
            factProgram
    (changeValidator, changeProgram) <-
        requireValidator
            blueprint
            changeTitle
            "advance-attestation"
    change <-
        mkAppliedArtifact
            "advance-attestation"
            "minting-policy"
            changeValidator
            (changeParameters (scriptHashBytes (artifactScriptHash fact)))
            changeProgram
    pure (AdvanceAttestation fact change)

{- | The claim policy of a blueprint, applied to the version and the hash of the
fact policy whose attestation a claim asks for.
-}
deriveSuspensionClaim :: AdvanceAttestation -> Blueprint -> Either String ScriptArtifact
deriveSuspensionClaim attestation blueprint = do
    (validator, program) <-
        requireValidator
            blueprint
            "suspension_claim.suspension_claim.mint"
            "suspension-claim"
    mkAppliedArtifact
        "suspension-claim"
        "minting-policy"
        validator
        [I v1CheckpointVersion, B (scriptHashBytes (artifactScriptHash (attestationFact attestation)))]
        program

{- | The checkpoint validator applied to a registry, the policy of its application,
the change policy (in place of the advance observer), the enforcement and entitlement
observers of the deployed generation, the terms and the claim policy the fact
policy of the same attestation gives.
-}
deriveAttestedCheckpoint ::
    CheckpointTerms ->
    RegistryIdentity ->
    ByteString ->
    AdvanceAttestation ->
    Observers ->
    Blueprint ->
    Either String ScriptArtifact
deriveAttestedCheckpoint terms registry applicationPolicy attestation observers blueprint = do
    claimPolicy <- deriveSuspensionClaim attestation blueprint
    (validator, program) <-
        requireValidator
            blueprint
            "checkpoint_register.checkpoint_register.spend"
            "checkpoint-register"
    mkAppliedArtifact
        "checkpoint-register"
        "validator-and-minting-policy"
        validator
        ( applyCheckpointParams
            registry
            (scriptHashBytes (artifactScriptHash (attestationChange attestation)))
            (scriptHashBytes (artifactScriptHash (observerEnforcement observers)))
            (scriptHashBytes (artifactScriptHash (observerEntitlement observers)))
            (termsNetwork terms)
            (termsDeposit terms)
            (termsFreezeBond terms)
            (termsPremium terms)
            applicationPolicy
            (termsClaim terms)
            (scriptHashBytes (artifactScriptHash claimPolicy))
        )
        program
