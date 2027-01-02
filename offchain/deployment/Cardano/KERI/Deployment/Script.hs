{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.Script
Description : Reproducible application of the M1 V1 Plutus scripts

This module is the single off-chain source of truth for applying the production
checkpoint parameters.  Both the E2E transaction builder and @ckeri@ consume
the resulting 'ScriptArtifact's.
-}
module Cardano.KERI.Deployment.Script (
    Blueprint (..),
    RegistryIdentity (..),
    registryAwareDeploymentRefusal,
    Validator (..),
    ListedActions (..),
    RefutationRule (..),
    refutationRule,
    ScriptArtifact (..),
    loadBlueprint,
    extractCompiledCode,
    extractCompiledCodeExact,
    mkAppliedArtifact,
    validatorParameterCount,
    applyParams,
    applyCheckpointParams,
    applyPredecessorParam,
    applyLifecycleParams,
    applyAttestationParams,
    applyAdvanceParams,
    applyCommitmentParams,
    applyDataArgs,
    applyEnforcementParams,
    v1CommitmentParameters,
    v1CommitmentLifetime,
    v1CommitDeposit,
    deriveCommitmentFamily,
    mkCageScript,
    computeScriptHash,
    cagePolicyId,
    cageScriptAddr,
    deriveBoardScript,
    deriveBoardV0Script,
    deriveBoardTargetScript,
    CheckpointTerms (..),
    deployedCheckpointTerms,
    Observers (..),
    deriveObserverScripts,
    deriveAttestationScript,
    deriveBookingAttestation,
    blueprintIsAttested,
    observerArtifacts,
    requireValidator,
    boardAddress,
    checkpointAddress,
    scriptHashBytes,
    scriptHashText,
    v1CheckpointVersion,
    v1NetworkDiscriminator,
    v1RegistrationBond,
    v1FreezeBond,
    v1Premium,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.BountyCommitment (
    CommitmentFamily (..),
    CommitmentParameters (..),
    commitMinAge,
 )
import Cardano.KERI.AID.Release (ClaimTerms (..), releaseClaimTerms)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Alonzo.Scripts (fromPlutusScript, mkPlutusScript)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script, hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.Plutus.Language (
    Language (PlutusV3),
    Plutus (..),
    PlutusBinary (..),
 )
import Codec.Binary.Bech32 qualified as Bech32
import Data.Aeson (FromJSON (..), withObject, (.!=), (.:), (.:?))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types (Parser)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Char (isDigit)
import Data.Foldable (toList)
import Data.List (find)
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import PlutusCore qualified as PLC
import PlutusCore.Data (Data (..))
import PlutusLedgerApi.V3 (serialiseUPLC, uncheckedDeserialiseUPLC)
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))
import UntypedPlutusCore (Program (..), applyProgram)
import UntypedPlutusCore qualified as UPLC

data Validator = Validator
    { vTitle :: Text
    , vHash :: Text
    , vCompiledCode :: Maybe Text
    , vParameters :: [Text]
    {- ^ the titles of the applied parameters this validator declares, in
    order.  The blueprint is the only place a declared arity comes from.
    -}
    , vActions :: ListedActions
    -- ^ what the schema of its redeemer lists
    }
    deriving stock (Show, Eq)

-- | The actions the schema of a validator's redeemer publishes, read with the definitions of its blueprint.
data ListedActions
    = -- | the schema is plain @Data@, which lists nothing
      ActionsNotListed
    | -- | the titles of the constructors, in the order the schema gives them
      ActionsListed [Text]
    | -- | why the schema cannot be read
      ActionsUnreadable String
    deriving stock (Show, Eq)

{- | Which rotation refutes a claim on a checkpoint. A registry keeps the scripts it was deployed with, so the rule
is a fact of the blueprint it was deployed from.
-}
data RefutationRule
    = -- | the claimed rotation itself, or one strictly earlier, which has an action of its own
      ClaimedRotationOrEarlier
    | -- | every rotation the checkpoint would accept without the claim
      AnyAcceptedRotation
    deriving stock (Show, Eq)

{- | The rule of the checkpoint of a blueprint, read from the actions its @spend@ publishes. A checkpoint that takes
its redeemer as plain @Data@ lists none and has the earlier rule, as one that lists the action of an earlier
rotation does. A schema that cannot be read is an error, never a rule.

The limit of this: the list comes from the blueprint file and the script hash does not cover it. A file edited to carry
the programs of one release beside the list of the other passes every comparison of hashes and gives the wrong rule: a
history is then misread, or a move that the chain would accept is refused. The programs on chain still decide what the
chain accepts.
-}
refutationRule :: Blueprint -> Either String RefutationRule
refutationRule blueprint = do
    checkpoint <-
        maybe (Left (refusal "the blueprint has no such validator")) Right $
            find ((== title) . vTitle) (validators blueprint)
    case vActions checkpoint of
        ActionsNotListed -> Right ClaimedRotationOrEarlier
        ActionsUnreadable why -> Left (refusal why)
        ActionsListed actions
            | "Advance" `notElem` actions -> Left (refusal ("it lists no Advance, only " <> T.unpack (T.unwords actions)))
            | "RefuteEarlier" `elem` actions -> Right ClaimedRotationOrEarlier
            | otherwise -> Right AnyAcceptedRotation
  where
    title = "checkpoint_register.checkpoint_register.spend"
    refusal why = "the rule of refutation cannot be read from " <> T.unpack title <> ": " <> why

{- | What the schema of a redeemer lists: a reference to a definition of the blueprint, followed once, then plain
@Data@ (a definition that says nothing but its name) or a list of named constructors.
-}
listedActions :: Aeson.Object -> Maybe Aeson.Value -> ListedActions
listedActions definitions = maybe (ActionsUnreadable "it publishes no redeemer schema") (either ActionsUnreadable id . schema)
  where
    schema value = do
        fields <- object "its redeemer schema" value
        case KeyMap.lookup "$ref" fields of
            Nothing -> listed fields
            Just (Aeson.String reference) -> do
                name <-
                    maybe (Left ("its redeemer refers to " <> T.unpack reference <> ", which is no definition of the blueprint")) Right $
                        T.stripPrefix "#/definitions/" reference
                definition <-
                    maybe (Left ("its redeemer refers to " <> T.unpack reference <> ", which the blueprint does not define")) Right $
                        KeyMap.lookup (Key.fromText (unescaped name)) definitions
                object ("the definition " <> T.unpack name) definition >>= listed
            Just _ -> Left "the reference of its redeemer schema is not text"
    listed fields
        | all (`elem` ["title", "description"]) (KeyMap.keys fields) = Right ActionsNotListed
        | Just (Aeson.Array constructors) <- KeyMap.lookup "anyOf" fields =
            case toList constructors of
                [] -> Left "its redeemer schema lists no action at all"
                alternatives -> ActionsListed <$> traverse constructorTitle alternatives
        | otherwise = Left "its redeemer schema is neither plain Data nor a list of constructors"
    constructorTitle value = do
        fields <- object "an action of its redeemer schema" value
        case (KeyMap.lookup "dataType" fields, KeyMap.lookup "title" fields) of
            (Just (Aeson.String "constructor"), Just (Aeson.String name)) -> Right name
            _ -> Left "an action of its redeemer schema is not a named constructor"
    object what = \case
        Aeson.Object fields -> Right fields
        _ -> Left (what <> " is not an object")
    -- a definition's name as a JSON pointer spells it
    unescaped = T.replace "~0" "~" . T.replace "~1" "/"

newtype Blueprint = Blueprint
    { validators :: [Validator]
    }
    deriving stock (Show, Eq)

data ScriptArtifact = ScriptArtifact
    { artifactName :: Text
    , artifactBlueprintTitle :: Text
    , artifactRole :: Text
    , artifactProgram :: SBS.ShortByteString
    , artifactScriptHash :: ScriptHash
    }
    deriving stock (Show, Eq)

-- | A validator of a blueprint, its redeemer schema read with the blueprint's definitions.
validatorWith :: Aeson.Object -> Aeson.Value -> Parser Validator
validatorWith definitions = withObject "Validator" $ \o -> do
    redeemer <- o .:? "redeemer"
    schema <- maybe (pure Nothing) (.:? "schema") redeemer
    Validator
        <$> o .: "title"
        <*> o .: "hash"
        <*> o .:? "compiledCode"
        <*> (map parameterTitle <$> (o .:? "parameters" .!= []))
        <*> pure (listedActions definitions schema)

newtype Parameter = Parameter {parameterTitle :: Text}
    deriving stock (Show, Eq)

instance FromJSON Parameter where
    parseJSON = withObject "Parameter" $ \o ->
        Parameter <$> (o .:? "title" .!= "")

instance FromJSON Blueprint where
    parseJSON = withObject "Blueprint" $ \o -> do
        definitions <- o .:? "definitions" .!= mempty
        Blueprint <$> (o .: "validators" >>= traverse (validatorWith definitions))

loadBlueprint :: FilePath -> IO (Either String Blueprint)
loadBlueprint path = Aeson.eitherDecodeStrict' <$> BS.readFile path

extractCompiledCode :: Text -> Blueprint -> Maybe SBS.ShortByteString
extractCompiledCode prefix blueprint =
    snd <$> extractValidator prefix blueprint

extractValidator ::
    Text -> Blueprint -> Maybe (Validator, SBS.ShortByteString)
extractValidator prefix blueprint = do
    validator <-
        find (T.isPrefixOf prefix . vTitle) (validators blueprint)
    validatorProgram validator

{- | The compiled program of one exactly-named blueprint validator.  Unlike
'extractCompiledCode' this refuses a prefix match, so a proof about one
handler can never read another's bytes.
-}
extractCompiledCodeExact :: Text -> Blueprint -> Maybe SBS.ShortByteString
extractCompiledCodeExact title blueprint =
    snd <$> extractValidatorExact title blueprint

{- | How many arguments a named compiled validator still expects.

The tests assert these counts as deployment facts: the split checkpoint
takes a sixth @CommitmentFamily@ argument and the enforcement observer takes
a second, so an implementation that quietly dropped either would change this
number and be caught here rather than at settlement time.  The count is the
length of the blueprint parameter list — the only source of declared arity.
-}
validatorParameterCount :: Text -> Blueprint -> Maybe Int
validatorParameterCount title blueprint =
    length . vParameters
        <$> find ((== title) . vTitle) (validators blueprint)

extractValidatorExact ::
    Text -> Blueprint -> Maybe (Validator, SBS.ShortByteString)
extractValidatorExact title blueprint = do
    validator <-
        find ((== title) . vTitle) (validators blueprint)
    validatorProgram validator

validatorProgram :: Validator -> Maybe (Validator, SBS.ShortByteString)
validatorProgram validator = do
    hex <- vCompiledCode validator
    bytes <- decodeHex hex
    pure (validator, SBS.toShort bytes)

decodeHex :: Text -> Maybe BS.ByteString
decodeHex text
    | odd (T.length text) = Nothing
    | otherwise = BS.pack <$> go (T.unpack text)
  where
    go [] = Just []
    go (a : b : rest) = do
        high <- hexDigit a
        low <- hexDigit b
        (high * 16 + low :) <$> go rest
    go _ = Nothing

    hexDigit character
        | isDigit character =
            Just $ fromIntegral (fromEnum character - fromEnum '0')
        | character >= 'a' && character <= 'f' =
            Just $ fromIntegral (fromEnum character - fromEnum 'a' + 10)
        | character >= 'A' && character <= 'F' =
            Just $ fromIntegral (fromEnum character - fromEnum 'A' + 10)
        | otherwise = Nothing

applyParams :: Integer -> ByteString -> SBS.ShortByteString -> SBS.ShortByteString
applyParams version predecessorPolicy =
    applyDataArgs [I version, B predecessorPolicy]

{- | Build one published deployment artifact from a blueprint validator and the
exact argument plan applied to it.

Every V1 artifact is constructed here, so a caller cannot publish an
application this constructor has not accepted, and the plan a validator is
applied to is always visible beside the declaration it has to match.

The two counts are structural and neither is written down: the declared count
is the length of the parameter list the blueprint carries for this validator,
and the applied count is the length of the argument list actually applied.  A
mismatch fails closed, before any program, hash, address or manifest entry
exists to be published — a register hash, policy id and
address were once derived from a nine-argument application of an eight-parameter program, and
those identities could not have settled a transaction.
-}
mkAppliedArtifact ::
    Text ->
    Text ->
    Validator ->
    [Data] ->
    SBS.ShortByteString ->
    Either String ScriptArtifact
mkAppliedArtifact name role validator plan program
    | declared /= supplied =
        Left $
            T.unpack (vTitle validator)
                <> " declares "
                <> show declared
                <> " applied parameters but the deployment supplies "
                <> show supplied
                <> "; no artifact is derived from an arity mismatch"
    | otherwise =
        let applied = applyDataArgs plan program
         in Right
                ScriptArtifact
                    { artifactName = name
                    , artifactBlueprintTitle = vTitle validator
                    , artifactRole = role
                    , artifactProgram = applied
                    , artifactScriptHash = computeScriptHash applied
                    }
  where
    declared = length (vParameters validator)
    supplied = length plan

{- | What a command says when it would need the checkpoint validator's artifact
and has no registry to apply it to.
-}
registryAwareDeploymentRefusal :: String
registryAwareDeploymentRefusal =
    "the checkpoint validator is applied to a registry; registry-aware deployment is #356"

{- | The one lineage input a #254 successor board program takes: the single
predecessor minting policy it accepts.  Release identity is the resulting
hash, so no generation integer is applied.
-}
applyPredecessorParam :: ByteString -> [Data]
applyPredecessorParam predecessorPolicy =
    [B predecessorPolicy]

{- | The exact argument plan the checkpoint validator is applied to: the registry's
state policy and name, the three observer hashes it asks (advance, enforcement,
entitlement), the four deployment integers (network, registration bond, freeze
bond, premium), then the policy of the application whose termination approvals
release a convicted output, then the terms of a suspension claim (window, stake,
treasury amount) and the claim policy. The constructor still fails closed on
declared-vs-supplied arity.
-}
applyCheckpointParams ::
    RegistryIdentity ->
    ByteString ->
    ByteString ->
    ByteString ->
    Integer ->
    Integer ->
    Integer ->
    Integer ->
    ByteString ->
    ClaimTerms ->
    ByteString ->
    [Data]
applyCheckpointParams registry advanceHash enforcementHash entitlementHash network registrationBond freezeBond premium applicationPolicy claim claimPolicy =
    [ B (registryStatePolicy registry)
    , B (registryName registry)
    , B advanceHash
    , B enforcementHash
    , B entitlementHash
    , I network
    , I registrationBond
    , I freezeBond
    , I premium
    , B applicationPolicy
    , I (claimWindowMilliseconds claim)
    , I (claimStake claim)
    , I (claimRefutedTreasuryAmount claim)
    , B claimPolicy
    ]

applyLifecycleParams :: Integer -> ByteString -> Integer -> [Data]
applyLifecycleParams version proofPolicy registrationBond =
    [I version, B proofPolicy, I registrationBond]

{- | The parameters of the booking attestation policy: the hash-proof policy
and the registration bond its registration predicate asks of a deposit.
-}
applyAttestationParams :: ByteString -> Integer -> [Data]
applyAttestationParams proofPolicy registrationBond =
    [B proofPolicy, I registrationBond]

{- | Apply the argument of the registration proof policy: the policy id of the chunk certificates it accepts, when the blueprint has them.
A blueprint compiled before the certificates existed has a parameter-free proof policy.
-}
applyHashProofParams :: Maybe ByteString -> [Data]
applyHashProofParams = maybe [] (\certificatePolicy -> [B certificatePolicy])

applyAdvanceParams :: Integer -> [Data]
applyAdvanceParams version =
    [I version]

{- | Apply the single argument of the #271 commitment program: its explicit
release magnitudes.  The program learns its own policy from the ledger
context, so there is no self-hash to apply and no circularity to resolve.
-}
applyCommitmentParams ::
    CommitmentParameters ->
    SBS.ShortByteString ->
    SBS.ShortByteString
applyCommitmentParams parameters =
    applyDataArgs [asData parameters]

{- | The enforcement observer now takes TWO applied arguments.

The second is the deployed commitment family it reconciles entitlement
against.  Applying it is not decoration: the observer's own program hash — and
therefore the applied checkpoint register that pins that hash — changes with
the commitment policy, so a release cannot silently point its entitlement rule
at a different reservation program.
-}
applyEnforcementParams ::
    Integer ->
    CommitmentFamily ->
    [Data]
applyEnforcementParams version family =
    [I version, asData family]

-- | Strip the 'BuiltinData' wrapper from a value's 'Data' tree.
asData :: (ToData a) => a -> Data
asData x = let BuiltinData d = toBuiltinData x in d

{- | Apply a list of Plutus 'Data' arguments to a compiled program.

This is the single UPLC application primitive.  Named production
appliers call it directly.
-}
applyDataArgs :: [Data] -> SBS.ShortByteString -> SBS.ShortByteString
applyDataArgs arguments code =
    serialiseUPLC $
        foldl applyDataArg (uncheckedDeserialiseUPLC code) arguments
  where
    applyDataArg program dat =
        let Program _ versionTag _ = program
            argument =
                Program
                    ()
                    versionTag
                    (UPLC.Constant () (PLC.Some (PLC.ValueOf PLC.DefaultUniData dat)))
         in either
                (error . ("applyDataArgs: " <>) . show)
                id
                (applyProgram program argument)

mkCageScript :: SBS.ShortByteString -> Script ConwayEra
mkCageScript bytes =
    case mkPlutusScript (Plutus @PlutusV3 (PlutusBinary bytes)) of
        Just script -> fromPlutusScript script
        Nothing -> error "mkCageScript: invalid PlutusV3 script"

computeScriptHash :: SBS.ShortByteString -> ScriptHash
computeScriptHash = hashScript @ConwayEra . mkCageScript

cagePolicyId :: SBS.ShortByteString -> PolicyID
cagePolicyId = PolicyID . computeScriptHash

cageScriptAddr :: SBS.ShortByteString -> Network -> Addr
cageScriptAddr bytes network =
    Addr network (ScriptHashObj (computeScriptHash bytes)) StakeRefNull

{- | The deployed M1 checkpoint family generation.  The @v1@ in the name refers
to the M1 manifest schema, not the family generation, and this value is
released history: it stays @0@ and is never relabelled as the #254 family.
-}
v1CheckpointVersion :: Integer
v1CheckpointVersion = 0

v1NetworkDiscriminator :: Integer
v1NetworkDiscriminator = 0

v1RegistrationBond :: Integer
v1RegistrationBond = 1_000_000_000

v1FreezeBond :: Integer
v1FreezeBond = 5_000_000

-- | The premium (Lean @P@) a landed rotation pays from the pool, in lovelace.
v1Premium :: Integer
v1Premium = 2_000_000

{- | The release's explicit commitment lifetime, in slots.

There is no protocol default for this magnitude and the component publishes
none — a reservation's lifetime is a deployment choice, so it is named here,
once, as an applied argument.  Two hours of preprod slots is long enough for a
hunter to open, mature, gather evidence and reveal, and short enough that a
grinder's concurrent capital is tied up rather than parked indefinitely.
-}
v1CommitmentLifetime :: Integer
v1CommitmentLifetime = 7_200

{- | The release's applied commitment deposit, in lovelace.

Held at the component's demonstrated floor.  Be exact about what it buys: it
raises the concurrent capital an open-many\/reveal-one grinder must lock, and
it does not defeat that grind — the grinder may self-sweep its own expired
losers and recycle the deposit.
-}
v1CommitDeposit :: Integer
v1CommitDeposit = 5_000_000

{- | The release's applied commitment magnitudes.  Every value is explicit;
nothing here is read from an ambient manifest.
-}
v1CommitmentParameters :: CommitmentParameters
v1CommitmentParameters =
    CommitmentParameters
        { cpNetwork = v1NetworkDiscriminator
        , cpCommitMinAge = commitMinAge
        , cpCommitmentLifetime = v1CommitmentLifetime
        , cpCommitDeposit = v1CommitDeposit
        }

{- | Derive the deployed commitment family from the production blueprint.

The policy is the hash of the commitment program applied to
'v1CommitmentParameters' — read from the compiled blueprint, never asserted —
so the family the enforcement observer is applied to is the family that
actually exists.
-}
deriveCommitmentFamily :: Blueprint -> Either String CommitmentFamily
deriveCommitmentFamily blueprint = do
    (_, program) <-
        maybe
            (Left "bounty-commitment compiled code not found in production blueprint")
            Right
            (extractValidatorExact "bounty_commitment.bounty_commitment.spend" blueprint)
    let applied = applyCommitmentParams v1CommitmentParameters program
    pure
        CommitmentFamily
            { cfPolicy = scriptHashBytes (computeScriptHash applied)
            , cfParameters = v1CommitmentParameters
            }

{- | The four deployment integers the checkpoint validator and the registration
observer are applied with: the network, the deposit (the registration bond), the
freeze bond and the premium.
-}
data CheckpointTerms = CheckpointTerms
    { termsNetwork :: !Integer
    , termsDeposit :: !Integer
    , termsFreezeBond :: !Integer
    , termsPremium :: !Integer
    , termsClaim :: !ClaimTerms
    -- ^ the terms of a suspension claim
    }
    deriving stock (Eq, Show)

-- | The terms of the deployed M1 generation.
deployedCheckpointTerms :: CheckpointTerms
deployedCheckpointTerms =
    CheckpointTerms
        { termsNetwork = v1NetworkDiscriminator
        , termsDeposit = v1RegistrationBond
        , termsFreezeBond = v1FreezeBond
        , termsPremium = v1Premium
        , termsClaim = releaseClaimTerms
        }

{- | The scripts a checkpoint validator is applied to: the registration proof
policy and the four observers. None of them depends on a registry.
-}
data Observers = Observers
    { observerHashProof :: !ScriptArtifact
    , observerChunkCertificate :: !(Maybe ScriptArtifact)
    -- ^ The chunk-certificate policy the registration proof policy is applied to; absent from a blueprint compiled before it existed.
    , observerLifecycle :: !ScriptArtifact
    , observerAdvance :: !ScriptArtifact
    , observerEnforcement :: !ScriptArtifact
    , observerEntitlement :: !ScriptArtifact
    }
    deriving stock (Eq, Show)

-- | The artifacts of the observers, in the order a manifest lists them.
observerArtifacts :: Observers -> [ScriptArtifact]
observerArtifacts Observers{..} =
    [ observerHashProof
    , observerLifecycle
    , observerAdvance
    , observerEnforcement
    , observerEntitlement
    ]

-- | A validator of the blueprint with its compiled program, by exact title.
requireValidator ::
    Blueprint -> Text -> Text -> Either String (Validator, SBS.ShortByteString)
requireValidator blueprint title name =
    maybe
        (Left $ T.unpack name <> " compiled code not found in production blueprint")
        Right
        (extractValidatorExact title blueprint)

{- | The booking attestation policy of a release that books through it: applied
to the hash-proof policy and the registration deposit of the terms. It is no part
of the observers ('deriveObserverScripts'), which a
blueprint compiled before the policy existed still derives.
-}
deriveAttestationScript ::
    CheckpointTerms -> Observers -> Blueprint -> Either String ScriptArtifact
deriveAttestationScript = deriveBookingAttestation False

-- | The booking validator selected by the deployment profile.
deriveBookingAttestation :: Bool -> CheckpointTerms -> Observers -> Blueprint -> Either String ScriptArtifact
deriveBookingAttestation protected terms observers blueprint = do
    (attestationValidator, attestationProgram) <-
        requireValidator
            blueprint
            (if protected then "booking_attestation.witnessed_booking.mint" else "booking_attestation.booking_attestation.mint")
            "booking-attestation"
    mkAppliedArtifact
        "booking-attestation"
        "minting-policy"
        attestationValidator
        ( applyAttestationParams
            (scriptHashBytes (artifactScriptHash (observerHashProof observers)))
            (termsDeposit terms)
        )
        attestationProgram

-- | Apply the registration proof policy and the observers to the terms.
deriveObserverScripts ::
    CheckpointTerms -> Blueprint -> Either String Observers
deriveObserverScripts terms blueprint = do
    (hashProofValidator, hashProofProgram) <-
        require "hash_proof.hash_proof.mint" "hash-proof"
    chunkCertificate <-
        case extractValidatorExact "chunk_certificate.chunk_certificate.mint" blueprint of
            Nothing -> pure Nothing
            Just (certificateValidator, certificateProgram) ->
                Just
                    <$> mkAppliedArtifact
                        "chunk-certificate"
                        "minting-policy"
                        certificateValidator
                        []
                        certificateProgram
    hashProof <-
        mkAppliedArtifact
            "hash-proof"
            "minting-policy"
            hashProofValidator
            ( applyHashProofParams
                (scriptHashBytes . artifactScriptHash <$> chunkCertificate)
            )
            hashProofProgram
    let hashProofHash = artifactScriptHash hashProof
    (lifecycleValidator, lifecycleProgram) <-
        require
            "checkpoint_observer.observer_lifecycle.withdraw"
            "observer-lifecycle"
    lifecycle <-
        mkAppliedArtifact
            "observer-lifecycle"
            "withdrawal-observer"
            lifecycleValidator
            ( applyLifecycleParams
                v1CheckpointVersion
                (scriptHashBytes hashProofHash)
                (termsDeposit terms)
            )
            lifecycleProgram
    (advanceValidator, advanceProgram) <-
        require
            "checkpoint_observer.observer_advance.withdraw"
            "observer-advance"
    advance <-
        mkAppliedArtifact
            "observer-advance"
            "withdrawal-observer"
            advanceValidator
            (applyAdvanceParams v1CheckpointVersion)
            advanceProgram
    (enforcementValidator, enforcementProgram) <-
        require
            "checkpoint_observer.observer_enforcement.withdraw"
            "observer-enforcement"
    (entitlementValidator, entitlementProgram) <-
        require
            "checkpoint_observer.observer_entitlement.withdraw"
            "observer-entitlement"
    -- Both split observers take the same two applied
    -- arguments and go through the same constructor, each as its own
    -- published artifact.  The application-site census follows this shape;
    -- it is not a number to preserve.
    commitmentFamily <- deriveCommitmentFamily blueprint
    let familyPlan =
            applyEnforcementParams v1CheckpointVersion commitmentFamily
    enforcement <-
        mkAppliedArtifact
            "observer-enforcement"
            "withdrawal-observer"
            enforcementValidator
            familyPlan
            enforcementProgram
    entitlement <-
        mkAppliedArtifact
            "observer-entitlement"
            "withdrawal-observer"
            entitlementValidator
            familyPlan
            entitlementProgram
    pure
        Observers
            { observerHashProof = hashProof
            , observerChunkCertificate = chunkCertificate
            , observerLifecycle = lifecycle
            , observerAdvance = advance
            , observerEnforcement = enforcement
            , observerEntitlement = entitlement
            }
  where
    require = requireValidator blueprint

{- | Whether a blueprint carries the change policy the checkpoint reads the attestation of from the
transaction's mint field.
-}
blueprintIsAttested :: Blueprint -> Bool
blueprintIsAttested blueprint =
    isJust (extractValidatorExact "advance_attestation.advance_attestation.mint" blueprint)

{- | Derive the endpoint-board successor applied to its accepted predecessor.

The mint handler is the canonical blueprint entry because every handler of a
combined Aiken validator carries the same compiled program.

The applied predecessor policy is the #253 coupling to the frozen v0 release.
-}
deriveBoardScript :: ByteString -> Blueprint -> Either String ScriptArtifact
deriveBoardScript acceptedPredecessorPolicy blueprint = do
    (validator, program) <-
        maybe
            (Left "endpoint-board compiled code not found in production blueprint")
            Right
            (extractValidatorExact "endpoint_board.endpoint_board.mint" blueprint)
    mkAppliedArtifact
        "endpoint-board"
        "validator-and-minting-policy"
        validator
        (applyPredecessorParam acceptedPredecessorPolicy)
        program

{- | Reproduce the frozen parameter-free v0 endpoint-board artifact exactly.

This historical derivation remains separate from 'deriveBoardScript', whose
successor identity includes its lineage pin.
-}
deriveBoardV0Script :: Blueprint -> Either String ScriptArtifact
deriveBoardV0Script blueprint = do
    (validator, program) <-
        maybe
            (Left "endpoint-board v0 compiled code not found in recovered blueprint")
            Right
            (extractValidatorExact "endpoint_board.endpoint_board.mint" blueprint)
    mkAppliedArtifact
        "endpoint-board"
        "validator-and-minting-policy"
        validator
        []
        program

-- | Backwards-compatible name for the authorized endpoint-board target.
deriveBoardTargetScript :: ByteString -> Blueprint -> Either String ScriptArtifact
deriveBoardTargetScript = deriveBoardScript

scriptHashBytes :: ScriptHash -> ByteString
scriptHashBytes (ScriptHash hash) = hashToBytes hash

scriptHashText :: ScriptHash -> Text
scriptHashText =
    TE.decodeUtf8 . convertToBase Base16 . scriptHashBytes

checkpointAddress :: [ScriptArtifact] -> Either String Text
checkpointAddress artifacts = do
    checkpoint <-
        case filter ((== "checkpoint-register") . artifactName) artifacts of
            [match] -> Right match
            _ -> Left "checkpoint-register artifact not found uniquely"
    artifactAddress checkpoint

{- | Render the endpoint-board enterprise address on preprod/testnet.

The address and policy ID reproduce the exact applied program carried by the
artifact. A target derived by 'deriveBoardScript' therefore includes its
accepted predecessor policy, while 'deriveBoardV0Script' remains
parameter-free for the historical v0 artifact.
-}
boardAddress :: ScriptArtifact -> Either String Text
boardAddress artifact
    | artifactName artifact == "endpoint-board" = artifactAddress artifact
    | otherwise = Left "endpoint-board artifact required"

artifactAddress :: ScriptArtifact -> Either String Text
artifactAddress artifact = do
    let address =
            Addr
                Testnet
                (ScriptHashObj (artifactScriptHash artifact))
                StakeRefNull
    hrp <-
        either
            (Left . show)
            Right
            (Bech32.humanReadablePartFromText "addr_test")
    pure $
        Bech32.encodeLenient
            hrp
            (Bech32.dataPartFromBytes (serialiseAddr address))
