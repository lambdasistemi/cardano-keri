{- |
Module      : Cardano.KERI.Deployment.Registry
Description : The scripts of one registry, derived from one set of terms

A registry's scripts depend on each other: the application is applied to the
state script's hash (one constant of the Singular release), the registration
observer, the amounts of the deposit, the minimum ADA and the termination
carrier; the checkpoint validator to the state script, the registry's name, the
same amounts and the application's policy. This module derives all of them from one
'RegistryTerms' and one seed, in that order, so the amounts the checkpoint
validator and the application each carry cannot disagree: no entry point takes
them separately.
-}
module Cardano.KERI.Deployment.Registry (
    RegistryTerms (..),
    RegistryScripts (..),
    DepositFloor (..),
    depositFloor,
    depositFloorTotal,
    registryMinimumDeposit,
    registryInitialFloor,
    registryCreationPolicy,
    registryApplicationPolicy,
    AttestedRegistry (..),
    deriveAttestedRegistryScripts,
    seedInput,
    stateTokenName,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
    RegistryIdentity (..),
    stateScriptHash,
 )
import Cardano.KERI.AID.Checkpoint.FreezeBond (freezeBondValid)
import Cardano.KERI.AID.Checkpoint.Registration (validRegistrationDeposit)
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda)
import Cardano.KERI.AID.Release (claimTermsAdmitted)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (
    AdvanceAttestation (..),
    deriveAdvanceAttestation,
    deriveAttestedCheckpoint,
    deriveJointAdvanceAttestation,
    deriveSuspensionClaim,
 )
import Cardano.KERI.Deployment.Script (
    Blueprint,
    CheckpointTerms (..),
    Observers (..),
    ScriptArtifact (..),
    blueprintIsAttested,
    deriveBookingAttestation,
    deriveObserverScripts,
    mkAppliedArtifact,
    requireValidator,
 )
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Monad (unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Maybe (isJust)
import Numeric.Natural (Natural)
import PlutusCore.Data (Data (..))
import Singular.Registry.TxBuilder.Internal (computeScriptHash, scriptHashBytes)
import Singular.State.Preimage qualified as Singular

{- | Everything a registry's deployment is parameterised by. The checkpoint
terms feed the registration observer, the checkpoint validator and the
application; the request parameters feed the application and its
configuration record. The checkpoint validator holds the minimum ADA of
a checkpoint output as a constant ('checkpointMinAda'); the application carries
it as an applied number, because it checks that a convicted checkpoint's pending
output holds exactly that, and the terms must say the same value. The
termination carrier is what a termination request holds besides the tip.
-}
data RegistryTerms = RegistryTerms
    { registryCheckpointTerms :: !CheckpointTerms
    , registryParameters :: !ApplicationParameters
    , registryMinimumAda :: !Integer
    -- ^ the application's minimum ADA of a checkpoint output
    , registryMaxEquivocators :: !(Maybe Natural)
    -- ^ the bound the new registry records at creation
    , registryTerminationCarrier :: !Integer
    -- ^ what a termination request holds besides the registry's minimum tip
    }
    deriving stock (Eq, Show)

-- | The scripts of one registry and the facts they are derived from.
data RegistryScripts = RegistryScripts
    { scriptsObservers :: !Observers
    , scriptsAttestation :: !ScriptArtifact
    -- ^ the booking attestation policy the application is applied to
    , scriptsApplication :: !ScriptArtifact
    , scriptsStateProgram :: !SBS.ShortByteString
    , scriptsStateHash :: !ByteString
    , scriptsSeed :: !OutputReference
    , scriptsRegistry :: !RegistryIdentity
    , scriptsCheckpoint :: !ScriptArtifact
    , scriptsClaim :: !ScriptArtifact
    -- ^ the policy that attests a suspension claim, which the checkpoint is applied to
    }
    deriving stock (Eq, Show)

{- | The parts of the floor of a booking's deposit, as the registry's terms fix them: the minimum ADA of a checkpoint output, the checkpoint deposit, the freeze bond
and one premium (the pool a request's deposit must leave above the other three). The one place the floor is calculated; every total below is a sum of these.
-}
data DepositFloor = DepositFloor
    { floorMinimumAda :: !Integer
    , floorCheckpointDeposit :: !Integer
    , floorFreezeBond :: !Integer
    , floorPremium :: !Integer
    }
    deriving stock (Eq, Show)

-- | The parts of the floor of the registry of these terms.
depositFloor :: RegistryTerms -> DepositFloor
depositFloor terms =
    DepositFloor
        { floorMinimumAda = registryMinimumAda terms
        , floorCheckpointDeposit = termsDeposit (registryCheckpointTerms terms)
        , floorFreezeBond = termsFreezeBond (registryCheckpointTerms terms)
        , floorPremium = termsPremium (registryCheckpointTerms terms)
        }

-- | The floor the parts add up to: what a fold's holding must hold.
depositFloorTotal :: DepositFloor -> Integer
depositFloorTotal parts =
    floorMinimumAda parts + floorCheckpointDeposit parts + floorFreezeBond parts + floorPremium parts

{- | The least deposit a booking commits: the minimum ADA of a checkpoint output,
the checkpoint deposit and the freeze bond.
-}
registryMinimumDeposit :: RegistryTerms -> Integer
registryMinimumDeposit terms =
    let parts = depositFloor terms
     in floorMinimumAda parts + floorCheckpointDeposit parts + floorFreezeBond parts

{- | What a fold's holding must hold: the least deposit and one premium, the
checkpoint's own floor.
-}
registryInitialFloor :: RegistryTerms -> Integer
registryInitialFloor = depositFloorTotal . depositFloor

{- | The state policy of the registry a deployment will create, from the release alone: the terms and the blueprint. It is the
policy under which the creation is journalled before any seed is chosen, the same policy every seed of the release gives. It is derived without any
wallet read and without a seed.
-}
registryCreationPolicy :: RegistryTerms -> Blueprint -> Either String ByteString
registryCreationPolicy terms blueprint = baseStateHash <$> deriveFoundationBase terms blueprint

{- | The registry's scripts, whose checkpoint requires the change attestation in the mint
field, and the two policies that mint it. The observers are the ones of the
blueprint, of which the enforcement and entitlement hashes are the checkpoint's
parameters and the advance observer is unused.
-}
data AttestedRegistry = AttestedRegistry
    { attestedScripts :: !RegistryScripts
    , attestedPolicies :: !AdvanceAttestation
    }
    deriving stock (Eq, Show)

{- | Derive the registry created by spending @seed@ from the terms and a blueprint that
carries the two policies.

Terms the checkpoint validator or the registration observer would refuse for
every transaction are refused here, one refusal for each precondition they hold
on an applied parameter: a deposit or a freeze bond below its floor, a
negative premium, a network that no address header can name. Otherwise a fold
the application accepts would lock its deposit. A blueprint without the change
policy is refused: there is none to apply the checkpoint to.
-}
deriveAttestedRegistryScripts ::
    RegistryTerms ->
    OutputReference ->
    Blueprint ->
    Either String AttestedRegistry
deriveAttestedRegistryScripts terms seed blueprint = do
    unless (blueprintIsAttested blueprint) $
        Left "this blueprint carries no change policy to apply the checkpoint to"
    foundation <- deriveFoundation terms seed blueprint
    policies <- case registryMaxEquivocators terms of
        Nothing -> deriveAdvanceAttestation blueprint
        Just _ -> deriveJointAdvanceAttestation (foundationApplicationPolicy foundation) (foundationRegistry foundation) blueprint
    claim <- deriveSuspensionClaim policies blueprint
    checkpoint <-
        deriveAttestedCheckpoint
            (registryCheckpointTerms terms)
            (foundationRegistry foundation)
            (foundationApplicationPolicy foundation)
            policies
            (foundationObservers foundation)
            blueprint
    pure AttestedRegistry{attestedScripts = withCheckpoint foundation checkpoint claim, attestedPolicies = policies}

-- | The scripts of a registry but its checkpoint validator, which depend on the generation.
data Foundation = Foundation
    { foundationObservers :: !Observers
    , foundationAttestation :: !ScriptArtifact
    , foundationApplication :: !ScriptArtifact
    , foundationStateProgram :: !SBS.ShortByteString
    , foundationStateHash :: !ByteString
    , foundationSeed :: !OutputReference
    , foundationRegistry :: !RegistryIdentity
    }

foundationApplicationPolicy :: Foundation -> ByteString
foundationApplicationPolicy = scriptHashBytes . artifactScriptHash . foundationApplication

-- | The registry's scripts with the checkpoint validator and claim policy of a generation.
withCheckpoint :: Foundation -> ScriptArtifact -> ScriptArtifact -> RegistryScripts
withCheckpoint foundation checkpoint claim =
    RegistryScripts
        { scriptsObservers = foundationObservers foundation
        , scriptsAttestation = foundationAttestation foundation
        , scriptsApplication = foundationApplication foundation
        , scriptsStateProgram = foundationStateProgram foundation
        , scriptsStateHash = foundationStateHash foundation
        , scriptsSeed = foundationSeed foundation
        , scriptsRegistry = foundationRegistry foundation
        , scriptsCheckpoint = checkpoint
        , scriptsClaim = claim
        }

{- | Everything of a registry's scripts but the checkpoint validator: the terms are
checked, then the observers, the booking attestation, the application, the state
script and the registry's name are derived. They are the same programs in both
generations.
-}

-- | What the foundation holds that no seed reaches: the observers, the booking attestation, the application and the state script with its hash.
data FoundationBase = FoundationBase
    { baseObservers :: !Observers
    , baseAttestation :: !ScriptArtifact
    , baseApplication :: !ScriptArtifact
    , baseStateProgram :: !SBS.ShortByteString
    , baseStateHash :: !ByteString
    }

{- | The input a seed names. A ledger input has an output index of 16 bits and a transaction id of 32 bytes, so a seed outside that names no output of any
transaction, and is refused here, by name, instead of being given a registry.
-}
seedInput :: OutputReference -> Either String TxIn
seedInput (OutputReference transaction index)
    | index < 0 || index > 65_535 =
        Left ("seed-index-out-of-range: the seed's output index " <> show index <> " is outside 0..65535: no output of a transaction has it")
    | otherwise = case hashFromBytes transaction of
        Nothing -> Left ("seed-transaction-id-malformed: the seed's transaction id is " <> show (BS.length transaction) <> " bytes, not 32")
        Just hash -> Right (TxIn (TxId (unsafeMakeSafeHash hash)) (TxIx (fromInteger index)))

-- | The name of the state token of the registry created by spending the seed, and opened with the application, as Singular names it; refused for a seed no output can be.
stateTokenName :: OutputReference -> ByteString -> Either String ByteString
stateTokenName seed application = (\input -> let AssetName name = Singular.stateTokenName input application in SBS.fromShort name) <$> seedInput seed

-- | The foundation of a registry created by spending @seed@: the seed names the registry, and nothing else of it.
deriveFoundation ::
    RegistryTerms ->
    OutputReference ->
    Blueprint ->
    Either String Foundation
deriveFoundation terms seed blueprint = do
    base <- deriveFoundationBase terms blueprint
    name <- stateTokenName seed (scriptHashBytes (artifactScriptHash (baseApplication base)))
    let registry =
            RegistryIdentity
                { registryStatePolicy = baseStateHash base
                , registryName = name
                }
    pure
        Foundation
            { foundationObservers = baseObservers base
            , foundationAttestation = baseAttestation base
            , foundationApplication = baseApplication base
            , foundationStateProgram = baseStateProgram base
            , foundationStateHash = baseStateHash base
            , foundationSeed = seed
            , foundationRegistry = registry
            }

{- | The hash of the application policy the terms and the blueprint give. It
is derived from the foundation alone, before any advance attestation: a
blueprint that lacks the joint-witness validators still gives it.
-}
registryApplicationPolicy :: RegistryTerms -> Blueprint -> Either String ByteString
registryApplicationPolicy terms blueprint =
    scriptHashBytes . artifactScriptHash . baseApplication <$> deriveFoundationBase terms blueprint

-- | The part of the foundation derived from the terms and the blueprint alone; the terms are checked here.
deriveFoundationBase ::
    RegistryTerms ->
    Blueprint ->
    Either String FoundationBase
deriveFoundationBase terms blueprint = do
    let checkpointTerms = registryCheckpointTerms terms
    unless (validRegistrationDeposit (termsDeposit checkpointTerms)) $
        Left "the registration deposit is below its floor: the observer refuses every registration"
    unless (freezeBondValid (termsFreezeBond checkpointTerms)) $
        Left "the freeze bond is below its floor: the checkpoint validator refuses every spend"
    unless (termsPremium checkpointTerms >= 0) $
        Left "the premium is negative: the checkpoint validator refuses every spend"
    unless (claimTermsAdmitted (termsClaim checkpointTerms)) $
        Left "the claim terms need a positive window and a treasury amount between one lovelace and the stake: the checkpoint validator refuses every spend otherwise"
    unless (termsNetwork checkpointTerms >= 0 && termsNetwork checkpointTerms <= 15) $
        Left "the network is not a nibble of an address header: no refund address can match"
    unless (registryMinimumAda terms == checkpointMinAda) $
        Left "the application's minimum ADA is not the checkpoint validator's: no pending output could match it"
    unless (registryTerminationCarrier terms >= 0 && registryTerminationCarrier terms + minimumTip (registryParameters terms) <= registryMinimumAda terms) $
        Left "the termination carrier and the tip exceed the minimum ADA: a booking would leave the booker a negative premium"
    (program, stateHash) <- deriveStateScript blueprint
    observers <- deriveObserverScripts checkpointTerms blueprint
    attestation <- deriveBookingAttestation (isJust (registryMaxEquivocators terms)) checkpointTerms observers blueprint
    (applicationValidator, applicationProgram) <-
        requireValidator
            blueprint
            "keri_application.keri_application.mint"
            "keri-application"
    application <-
        mkAppliedArtifact
            "keri-application"
            "validator-and-minting-policy"
            applicationValidator
            [ B stateHash
            , B (scriptHashBytes (artifactScriptHash attestation))
            , I (registryMinimumDeposit terms)
            , I (registryInitialFloor terms)
            , I (termsNetwork checkpointTerms)
            , I (registryMinimumAda terms)
            , I (registryTerminationCarrier terms)
            ]
            applicationProgram
    pure
        FoundationBase
            { baseObservers = observers
            , baseAttestation = attestation
            , baseApplication = application
            , baseStateProgram = program
            , baseStateHash = stateHash
            }

{- | The state script of the Singular release, read from the blueprint: it takes
no parameter, so its hash is the one constant of the release ('stateScriptHash')
and a blueprint whose script hashes to anything else is refused.
-}
deriveStateScript :: Blueprint -> Either String (SBS.ShortByteString, ByteString)
deriveStateScript blueprint = do
    (_, program) <-
        requireValidator
            blueprint
            "singular_state.singular_state.spend"
            "singular-state"
    let hash = scriptHashBytes (computeScriptHash program)
    unless (hash == stateScriptHash) $
        Left "the blueprint's state script is not the one of the Singular release the application is built against"
    pure (program, hash)
