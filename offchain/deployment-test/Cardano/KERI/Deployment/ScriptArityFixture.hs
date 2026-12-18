{-# LANGUAGE GADTs #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.ScriptArityFixture
Description : The blueprint fixture and the helpers the arity control and the source census share
-}
module Cardano.KERI.Deployment.ScriptArityFixture (
    Fixture (..),
    registerTitle,
    withFixture,
    appliedArguments,
    applyArgumentList,
    validatorTitles,
    declaredParameters,
    compiledPrograms,
    textField,
    decodeHex,
    declaredFor,
    programOf,
    blueprintValidator,
    registerArtifact,
    registerArguments,
    expectedRegisterArguments,
    Boundary (..),
    groupBoundaries,
    projectedInventory,
    inventoryOf,
    appliedByNames,
    groupCensus,
    validatorOf,
    isVersionShaped,
    deployedBoardPolicyId,
    isLeft,
    isRight,
) where

import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..), deriveAdvanceAttestation, deriveSuspensionClaim)
import Cardano.KERI.Deployment.RegistryFixture (fixtureApplicationPolicy, fixtureRegistry, releaseScripts)
import Cardano.KERI.Deployment.Script (Blueprint (..), RegistryIdentity (..), ScriptArtifact (..), Validator (..), applyCommitmentParams, applyParams, deriveBoardScript, loadBlueprint, scriptHashBytes, scriptHashText, v1CheckpointVersion, v1CommitmentParameters, v1FreezeBond, v1NetworkDiscriminator, v1Premium, v1RegistrationBond)
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (nub)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import PlutusCore qualified as PLC
import PlutusCore.Data (Data (..))
import PlutusLedgerApi.V3 (serialiseUPLC, uncheckedDeserialiseUPLC)
import System.Environment (getEnv)
import UntypedPlutusCore (Program (..), applyProgram)
import UntypedPlutusCore qualified as UPLC

-- | The production blueprint plus everything derived from it once.
data Fixture = Fixture
    { fixtureValue :: Aeson.Value
    -- ^ the live blueprint, parsed here rather than by the module under test
    , fixtureTitles :: [Text]
    {- ^ every validator title the blueprint carries, in order and NOT
    deduplicated: a census that asks about duplicates has to be given a
    list that could still contain one
    -}
    , fixtureDeclared :: Map Text [Text]
    -- ^ blueprint title to its declared parameter titles, in order
    , fixturePrograms :: Map Text SBS.ShortByteString
    -- ^ blueprint title to its unapplied compiled program
    , fixtureValidators :: Map Text Validator
    -- ^ blueprint title to the production module's own parse of the entry
    , fixtureArtifacts :: [ScriptArtifact]
    -- ^ every artifact @releaseScripts@ publishes
    , fixtureBoard :: ScriptArtifact
    -- ^ the parameter-free endpoint board, from its own derivation
    , fixtureChangePolicy :: ByteString
    -- ^ the hash of the change policy the checkpoint validator is applied to in the place of an observer
    , fixtureClaimPolicy :: ByteString
    -- ^ the hash of the claim policy, the last argument of the checkpoint validator
    }

-- | The blueprint entry the whole slice is about.
registerTitle :: Text
registerTitle = "checkpoint_register.checkpoint_register.spend"

-- | Load the live blueprint and derive everything the deployment publishes.
withFixture :: IO Fixture
withFixture = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    bytes <- BS.readFile path
    value <- either fail pure (Aeson.eitherDecodeStrict' bytes)
    titles <- either fail pure (validatorTitles value)
    declared <- either fail pure (declaredParameters value)
    programs <- either fail pure (compiledPrograms value)
    blueprint <- loadBlueprint path >>= either fail pure
    artifacts <- either fail pure (releaseScripts fixtureRegistry fixtureApplicationPolicy blueprint)
    policies <- either fail pure (deriveAdvanceAttestation blueprint)
    claimPolicy <- either fail pure (deriveSuspensionClaim policies blueprint)
    predecessor <- either fail pure (decodeHex deployedBoardPolicyId)
    board <-
        either
            fail
            pure
            (deriveBoardScript predecessor blueprint)
    pure
        Fixture
            { fixtureValue = value
            , fixtureTitles = titles
            , fixtureDeclared = declared
            , fixturePrograms = programs
            , fixtureValidators =
                Map.fromList
                    [ (vTitle validator, validator)
                    | validator <- validators blueprint
                    ]
            , fixtureArtifacts = artifacts
            , fixtureBoard = board
            , fixtureChangePolicy = scriptHashBytes (artifactScriptHash (attestationChange policies))
            , fixtureClaimPolicy = scriptHashBytes (artifactScriptHash claimPolicy)
            }

{- | The exact argument list an artifact carries, recovered from its bytes.

The recovered list is verified by re-application: it must reproduce the
artifact byte for byte from the raw blueprint program.  This is what makes a
count from this function evidence rather than an assumption about how many
@Apply@ nodes a compiled program happens to have.
-}
appliedArguments ::
    SBS.ShortByteString ->
    SBS.ShortByteString ->
    Either String [Data]
appliedArguments raw applied
    | depth < 0 =
        Left "artifact applies fewer arguments than the blueprint program"
    | otherwise = do
        arguments <- collect depth appliedTerm []
        if applyArgumentList arguments raw == applied
            then Right arguments
            else Left "recovered arguments do not reproduce the artifact"
  where
    Program _ _ rawTerm = uncheckedDeserialiseUPLC raw
    Program _ _ appliedTerm = uncheckedDeserialiseUPLC applied
    depth = spine appliedTerm - spine rawTerm
    spine (UPLC.Apply _ function _) = 1 + spine function :: Int
    spine _ = 0
    collect 0 _ accumulated = Right accumulated
    collect count (UPLC.Apply _ function argument) accumulated =
        case constantData argument of
            Just value -> collect (count - 1) function (value : accumulated)
            Nothing -> Left "an applied argument is not a Data constant"
    collect _ _ _ = Left "the artifact is not an application spine"

{- | The @Data@ payload of a constant term, when it carries one.

Kept separate so the universe refinement happens under an explicit signature;
inside an inferred local binding the refined type escapes its scope.
-}
constantData :: UPLC.Term name PLC.DefaultUni fun ann -> Maybe Data
constantData (UPLC.Constant _ (PLC.Some (PLC.ValueOf universe value))) =
    case universe of
        PLC.DefaultUniData -> Just value
        _ -> Nothing
constantData _ = Nothing

{- | Apply a @Data@ argument list to a compiled program.

Deliberately a separate implementation from the production applier: the oracle
must not inherit the behaviour it is judging.
-}
applyArgumentList :: [Data] -> SBS.ShortByteString -> SBS.ShortByteString
applyArgumentList arguments code =
    serialiseUPLC (foldl apply (uncheckedDeserialiseUPLC code) arguments)
  where
    apply program value =
        let Program _ versionTag _ = program
            argument =
                Program
                    ()
                    versionTag
                    ( UPLC.Constant
                        ()
                        (PLC.Some (PLC.ValueOf PLC.DefaultUniData value))
                    )
         in either (error . ("ScriptAritySpec: " <>) . show) id $
                applyProgram program argument

-- ---------------------------------------------------------------------------
-- Blueprint reading, independent of the production parser
-- ---------------------------------------------------------------------------

{- | Every validator title, in blueprint order, with nothing collapsed.

'declaredParameters' builds a 'Map' and would silently keep one of a duplicate
pair; asking that map about duplicates could only ever answer no.
-}
validatorTitles :: Aeson.Value -> Either String [Text]
validatorTitles value = do
    entries <- validatorEntries value
    traverse (textField "title") entries

declaredParameters :: Aeson.Value -> Either String (Map Text [Text])
declaredParameters value = do
    entries <- validatorEntries value
    Map.fromList <$> traverse entry entries
  where
    entry object = do
        title <- textField "title" object
        pure (title, parameterTitles object)

compiledPrograms ::
    Aeson.Value ->
    Either String (Map Text SBS.ShortByteString)
compiledPrograms value = do
    entries <- validatorEntries value
    Map.fromList . concat <$> traverse entry entries
  where
    entry object = do
        title <- textField "title" object
        case KeyMap.lookup "compiledCode" object of
            Just (Aeson.String hex) -> do
                bytes <- decodeHex hex
                pure [(title, SBS.toShort bytes)]
            _ -> pure []

validatorEntries :: Aeson.Value -> Either String [Aeson.Object]
validatorEntries (Aeson.Object object) =
    case KeyMap.lookup "validators" object of
        Just (Aeson.Array items) -> traverse expectObject (toList items)
        _ -> Left "blueprint carries no validators array"
  where
    expectObject (Aeson.Object entry) = Right entry
    expectObject _ = Left "a blueprint validator is not an object"
validatorEntries _ = Left "blueprint is not a JSON object"

parameterTitles :: Aeson.Object -> [Text]
parameterTitles object =
    case KeyMap.lookup "parameters" object of
        Just (Aeson.Array parameters) -> map titleOf (toList parameters)
        _ -> []
  where
    titleOf (Aeson.Object parameter) =
        case KeyMap.lookup "title" parameter of
            Just (Aeson.String title) -> title
            _ -> ""
    titleOf _ = ""

textField :: Key.Key -> Aeson.Object -> Either String Text
textField key object =
    case KeyMap.lookup key object of
        Just (Aeson.String value) -> Right value
        _ -> Left ("blueprint entry has no " <> Key.toString key)

decodeHex :: Text -> Either String ByteString
decodeHex = convertFromBase Base16 . TE.encodeUtf8

-- ---------------------------------------------------------------------------
-- Fixture accessors
-- ---------------------------------------------------------------------------

declaredFor :: Fixture -> Text -> [Text]
declaredFor fixture title =
    Map.findWithDefault [] title (fixtureDeclared fixture)

programOf :: Fixture -> Text -> IO SBS.ShortByteString
programOf fixture title =
    maybe
        (fail (T.unpack title <> " has no compiled code in the blueprint"))
        pure
        (Map.lookup title (fixturePrograms fixture))

-- | The production module's own parse of one live blueprint entry.
blueprintValidator :: Fixture -> Text -> IO Validator
blueprintValidator fixture title =
    maybe
        (fail (T.unpack title <> " is absent from the blueprint"))
        pure
        (Map.lookup title (fixtureValidators fixture))

-- | The published register artifact.
registerArtifact :: Fixture -> IO ScriptArtifact
registerArtifact fixture =
    maybe
        (fail "the register artifact was not published")
        pure
        ( lookup
            registerTitle
            [ (artifactBlueprintTitle candidate, candidate)
            | candidate <- fixtureArtifacts fixture
            ]
        )

registerArguments :: Fixture -> IO [Data]
registerArguments fixture = do
    raw <- programOf fixture registerTitle
    artifact <- registerArtifact fixture
    either fail pure (appliedArguments raw (artifactProgram artifact))

{- | What the checkpoint validator must be applied to: the registry's state
policy and name, the three sibling policy hashes this same derivation
produced, then the four deployment integers.  Only the registry is written
down, once, in the fixture both sides read.
-}
expectedRegisterArguments :: Fixture -> IO [Data]
expectedRegisterArguments fixture = do
    enforcement <- policyOf "observer-enforcement"
    entitlement <- policyOf "observer-entitlement"
    pure
        [ B (registryStatePolicy fixtureRegistry)
        , B (registryName fixtureRegistry)
        , B (fixtureChangePolicy fixture)
        , B enforcement
        , B entitlement
        , I v1NetworkDiscriminator
        , I v1RegistrationBond
        , I v1FreezeBond
        , I v1Premium
        , B fixtureApplicationPolicy
        , I 604_800_000
        , I 22_000_000
        , I 13_200_000
        , B (fixtureClaimPolicy fixture)
        ]
  where
    policyOf name =
        case filter ((== name) . artifactName) (fixtureArtifacts fixture) of
            [artifact] ->
                either
                    fail
                    pure
                    (decodeHex (scriptHashText (artifactScriptHash artifact)))
            _ -> fail (T.unpack name <> " was not published exactly once")

-- ---------------------------------------------------------------------------
-- The blueprint-group boundary census
-- ---------------------------------------------------------------------------

{- | How this repository applies arguments to one blueprint validator group.

Every group in the live blueprint carries exactly one of these. There is no
default and no fallthrough: an unrecognised group fails the census rather than
being assumed harmless, because the failure mode being closed here is precisely
a validator whose program acquires an applied identity somewhere nobody
enumerated.
-}
data Boundary
    = -- | published by the deployment derivation under this artifact name
      PublishedBy Text
    | -- | applied by a named production applier the census drives directly
      AppliedBy Text (SBS.ShortByteString -> SBS.ShortByteString)
    | -- | no application boundary in this repository, with the reason
      Unapplied Text

{- | The complete classification of live blueprint groups at this candidate.

Cage is bound, not excused: `applyParams` is a real production application
boundary that does not run through 'mkAppliedArtifact' — its consumer,
@offchain/e2e/CageTxBuilder.hs@, is outside this slice's fence — so the census
drives that exact applier and recovers what it applied instead of taking its
arity on trust.

S254-E's entitlement group will appear here after rebase, and will have to enter
this same census.
-}
groupBoundaries :: [(Text, Boundary)]
groupBoundaries =
    [ ("hash_proof.hash_proof", PublishedBy "hash-proof")
    ,
        ( "bounty_commitment.bounty_commitment"
        , AppliedBy
            "applyCommitmentParams"
            (applyCommitmentParams v1CommitmentParameters)
        )
    ,
        ( "checkpoint_observer.observer_lifecycle"
        , PublishedBy "observer-lifecycle"
        )
    ,
        ( "checkpoint_observer.observer_advance"
        , PublishedBy "observer-advance"
        )
    ,
        ( "checkpoint_observer.observer_enforcement"
        , PublishedBy "observer-enforcement"
        )
    ,
        ( "checkpoint_observer.observer_entitlement"
        , PublishedBy "observer-entitlement"
        )
    ,
        ( "checkpoint_register.checkpoint_register"
        , PublishedBy "checkpoint-register"
        )
    , ("endpoint_board.endpoint_board", PublishedBy "endpoint-board")
    ,
        ( "cage.mpfCage"
        , AppliedBy
            "applyParams"
            (applyParams v1CheckpointVersion cagePredecessorPolicy)
        )
    , ("s0_append.s0_append", Unapplied s0MeasurementBoundary)
    , ("s0_consumer_predicates.s0_consumer_predicates", Unapplied s0MeasurementBoundary)
    , ("s0_cursor.s0_cursor", Unapplied s0MeasurementBoundary)
    , ("s0_lineage.s0_lineage", Unapplied s0MeasurementBoundary)
    , ("s0_maintenance_escrow.s0_maintenance_escrow", Unapplied s0MeasurementBoundary)
    , ("s0_reference_cursor_consumer.s0_reference_cursor_consumer", Unapplied s0MeasurementBoundary)
    , ("s0_staging_proof_token.s0_staging_proof_token", Unapplied s0MeasurementBoundary)
    ,
        ( "consumer_identity_example.consumer_identity_example"
        , Unapplied
            "example consumer on the concrete identity bytes, for tests: \
            \applied by the local-chain specification only, no published \
            \deployment identity"
        )
    ,
        ( "consumer_seed_policy.consumer_seed_policy"
        , Unapplied
            "test-only seeding policy (seeded holding, not a registration \
            \journey): no published deployment identity"
        )
    ,
        ( "booking_attestation.booking_attestation"
        , Unapplied
            "booking attestation policy: applied by the registry derivation \
            \of the release that books through it, to the hash-proof policy \
            \and the registration deposit; no part of the historical V1 \
            \artifact inventory"
        )
    ,
        ( "keri_application.keri_application"
        , Unapplied
            "KERI application: its seven parameters (the hash of the singular_state \
            \script of the Singular release, the booking attestation policy, \
            \the booking floor, the fold floor, the network, the minimum ADA \
            \and the termination carrier) are applied by the registry \
            \derivation"
        )
    ,
        ( "booking_attestation.witnessed_booking"
        , Unapplied
            "the booking attestation policy of a protected registry: applied by the \
            \registry derivation, no deployment identity of its own"
        )
    ,
        ( "advance_attestation.advance_attestation"
        , Unapplied
            "the change policy: applied by the registry derivation, which also \
            \binds the checkpoint validator to its hash"
        )
    ,
        ( "advance_attestation.joint_advance"
        , Unapplied
            "the change policy of a protected registry: applied by the registry \
            \derivation"
        )
    ,
        ( "event_attestation.event_attestation"
        , Unapplied "the fact policy: applied by the registry derivation"
        )
    ,
        ( "suspension_claim.suspension_claim"
        , Unapplied "the claim policy: applied by the registry derivation"
        )
    ,
        ( "chunk_certificate.chunk_certificate"
        , Unapplied
            "the chunk-certificate policy: it takes no parameter, its hash is the argument the hash-proof policy is applied to by the registry derivation"
        )
    ,
        ( "freshness_attestation.freshness_attestation"
        , Unapplied
            "the freshness attestation policy: applied to the Singular state \
            \policy and the application policy of the release, the same for \
            \every registry, by the transaction builder of the attestation \
            \(one site, in the registry builders); no published deployment \
            \identity yet (the deployment is a later slice)"
        )
    ,
        ( "singular_state.singular_state"
        , Unapplied
            "the state validator of the Singular release: it takes no parameter, \
            \its hash is the registry's state policy and the one the application \
            \is applied to"
        )
    ]

{- | The two inventories of validator groups a blueprint may hold, each fixed here and none derived from the artifact under
test: the groups of the projection of the full blueprint (the modules a registry publishes or applies, the state validator of the release, the commitment
program, the endpoint board and the example consumer), and the groups of the full blueprint (every classified group). A blueprint passes the census when its
groups are exactly one of the two: a group lost from either, or a group of the other restored to the projection, is a
disagreement in both directions of 'groupCensus'.
-}
projectedInventory :: [Text]
projectedInventory =
    [ "hash_proof.hash_proof"
    , "bounty_commitment.bounty_commitment"
    , "checkpoint_observer.observer_lifecycle"
    , "checkpoint_observer.observer_advance"
    , "checkpoint_observer.observer_enforcement"
    , "checkpoint_observer.observer_entitlement"
    , "checkpoint_register.checkpoint_register"
    , "endpoint_board.endpoint_board"
    , "booking_attestation.booking_attestation"
    , "booking_attestation.witnessed_booking"
    , "keri_application.keri_application"
    , "advance_attestation.advance_attestation"
    , "advance_attestation.joint_advance"
    , "event_attestation.event_attestation"
    , "suspension_claim.suspension_claim"
    , "chunk_certificate.chunk_certificate"
    , "singular_state.singular_state"
    , "consumer_identity_example.consumer_identity_example"
    ]

-- | The inventory the blueprint's groups are exactly, or why neither.
inventoryOf :: [Text] -> Either String [Text]
inventoryOf titles =
    case groupCensus titles projectedInventory of
        Right () -> Right projectedInventory
        Left projectedWhy -> case groupCensus titles (map fst groupBoundaries) of
            Right () -> Right (map fst groupBoundaries)
            Left fullWhy ->
                Left
                    ( "the blueprint holds neither the projected inventory ("
                        <> projectedWhy
                        <> ") nor the full inventory ("
                        <> fullWhy
                        <> ")"
                    )

-- | S0 groups are measured raw skeletons, not published deployment identities.
s0MeasurementBoundary :: Text
s0MeasurementBoundary =
    "M1.2 S0 measurement-only skeleton: no production application site or \
    \published deployment identity"

{- | Every name an 'AppliedBy' row declares.

The scanner's recognized-applier set is derived from this list.  A newly
named applier therefore cannot enter an unscanned parallel hand-list.
-}
appliedByNames :: [String]
appliedByNames =
    nub
        [ T.unpack name
        | (_, AppliedBy name _) <- groupBoundaries
        ]

{- | A placeholder predecessor policy for the Cage boundary, at the exact
28-byte width a policy id has. The census is about how many arguments
'applyParams' applies, not which policy it names.
-}
cagePredecessorPolicy :: ByteString
cagePredecessorPolicy = BS.replicate 28 0

{- | The group census, as a value rather than as an expectation.

Returning 'Either' is what lets the census be shown rejecting a new group, a
missing group and a duplicate title, instead of only ever being observed
passing. It is given the raw title list precisely so the duplicate check has
something to find.
-}
groupCensus :: [Text] -> [Text] -> Either String ()
groupCensus rawTitles classified
    | nub rawTitles /= rawTitles =
        Left "the blueprint carries a duplicate validator title"
    | nub classified /= classified =
        Left "the classification carries a duplicate group"
    | not (null unclassified) =
        Left ("unclassified blueprint groups: " <> show unclassified)
    | not (null vanished) =
        Left ("classified groups absent from the blueprint: " <> show vanished)
    | otherwise = Right ()
  where
    present = nub (map validatorOf rawTitles)
    unclassified = filter (`notElem` classified) present
    vanished = filter (`notElem` present) classified

-- | The @module.validator@ prefix shared by every handler of one validator.
validatorOf :: Text -> Text
validatorOf = T.intercalate "." . take 2 . T.splitOn "."

-- ---------------------------------------------------------------------------
-- Blueprint mutation
-- ---------------------------------------------------------------------------

{- | A version-shaped parameter title.  Aiken renders an unused parameter with a
leading underscore, so both spellings count.
-}
isVersionShaped :: Text -> Bool
isVersionShaped title = "version" `T.isInfixOf` T.toLower title

isLeft :: Either a b -> Bool
isLeft = either (const True) (const False)

isRight :: Either a b -> Bool
isRight = not . isLeft

-- ---------------------------------------------------------------------------
-- The S254-R derived deployment control
-- ---------------------------------------------------------------------------

{- | The policy id of the deployed (frozen) predecessor board, the argument the
target board program is applied to. A test constant: the module that used to
own it is gone.
-}
deployedBoardPolicyId :: Text
deployedBoardPolicyId =
    "54494f8a1b2930241b7b9fa010f61f2cf6307daabfab69efbf91210c"
