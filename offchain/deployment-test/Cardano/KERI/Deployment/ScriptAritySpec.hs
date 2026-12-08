{-# LANGUAGE GADTs #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.ScriptAritySpec
Description : #254 S254-R permanent deployment arity and version-remnant control

Every artifact the deployment derivation publishes must apply exactly the
arguments its blueprint entry declares.  This module is the permanent control
for that class, written for the defect recorded in A-007: the combined register
declared eight applied parameters while @deriveV1Scripts@ applied nine, so the
ninth argument occupied the slot the ledger fills with the script context and
the derived hash, policy id and address were identities of a program that could
not settle a transaction.

Three design rules make the result mean what it says.

__The two counts come from different places.__  The declared count is read from
the live blueprint JSON by this module's own parser, never from the production
module under test.  The applied count is recovered structurally from the
artifact's own bytes.  A duplicated hand-authored @8@ on both sides would have
passed while the branch was broken, so neither side is ever written down here.

__The recovery proves itself.__  'appliedArguments' does not merely count
@Apply@ nodes: it re-applies the argument list it recovered to the raw
blueprint program and requires the result to be byte-identical to the artifact
it read them from.  A wrong recovery cannot survive that, so a green from this
oracle is not a green from a miscount.

__A retained version argument must be declared.__  @v1CheckpointVersion@ is not
banned outright: the three observers genuinely declare a @_version@ parameter
and the deployed manifest schema genuinely carries a @checkpointVersion@ field.
What is banned is a version argument with no declaration behind it, which is
exactly what the register carried.  The sweep therefore checks positions
against declarations rather than searching for a forbidden word.
-}
module Cardano.KERI.Deployment.ScriptAritySpec (
    spec,
) where

import Cardano.KERI.Deployment.AdvanceAttestationScripts (
    AdvanceAttestation (..),
    deriveAdvanceAttestation,
    deriveAttestedCheckpoint,
 )
import Cardano.KERI.Deployment.EndpointBoardManifest (
    frozenEndpointBoardPolicyId,
 )
import Cardano.KERI.Deployment.Manifest (mkManifest)
import Cardano.KERI.Deployment.RegistryFixture (fixtureApplicationPolicy, fixtureRegistry)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), deployedCheckpointTerms, deriveBoardScript, deriveObserverScripts, deriveV1Scripts, extractCompiledCodeExact, loadBlueprint, mkAppliedArtifact, scriptHashBytes, v1CheckpointVersion)
import Cardano.KERI.Deployment.ScriptArityFixture
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (nub, sort)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import PlutusCore.Data (Data (..))
import System.Environment (getEnv)
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import Test.Hspec (
    Spec,
    beforeAll,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )

spec :: Spec
spec = do
    boardTargetApplicationSpec
    registerAritySpec
    attestedGenerationSpec

{- | The attested generation of the pinned pre-joint-witness build
(@KERI_HISTORICAL_ATTESTED_BLUEPRINT@), beside the deployed generation's historical
inventory above, which is unchanged. The census over the current build holds the
historical classification and the two policies of the two-policy advance, each
bound by the production derivation: what the derivation applied is recovered from
the artifact and compared with the arity the blueprint declares and with the
arguments the derivation is specified to apply. The checkpoint of this generation
is bound the same way, to the change policy's hash.
-}
attestedGenerationSpec :: Spec
attestedGenerationSpec =
    describe "S576 attested generation arity" $ do
        it "s576_every_attested_group_is_classified_and_bound" $ do
            path <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            bytes <- BS.readFile path
            value <- either fail pure (Aeson.eitherDecodeStrict' bytes)
            titles <- either fail pure (validatorTitles value)
            declared <- either fail pure (declaredParameters value)
            programs <- either fail pure (compiledPrograms value)
            blueprint <- loadBlueprint path >>= either fail pure
            let classified = map fst groupBoundaries <> map fst attestedGroups
                declaredFor' group =
                    case [length ps | (title, ps) <- Map.toList declared, validatorOf title == group] of
                        (n : _) -> n
                        [] -> -1
                programOfGroup group =
                    case [program | (title, program) <- Map.toList programs, validatorOf title == group] of
                        (program : _) -> pure program
                        [] -> fail (T.unpack group <> " carries no compiled code")
            -- the census of the attested blueprint: every group classified, none stale
            groupCensus titles classified `shouldBe` Right ()
            -- shown able to fail: a group the classification does not know
            groupCensus (titles <> ["s576_new.s576_new.mint"]) classified `shouldSatisfy` isLeft
            -- the two policies and the checkpoint, bound by the production derivation
            attestation <- either fail pure (deriveAdvanceAttestation blueprint)
            observers <- either fail pure (deriveObserverScripts deployedCheckpointTerms blueprint)
            checkpoint <-
                either
                    fail
                    pure
                    ( deriveAttestedCheckpoint
                        deployedCheckpointTerms
                        fixtureRegistry
                        fixtureApplicationPolicy
                        attestation
                        observers
                        blueprint
                    )
            let factHash = scriptHashBytes (artifactScriptHash (attestationFact attestation))
                changeHash = scriptHashBytes (artifactScriptHash (attestationChange attestation))
                recovered group artifact = do
                    raw <- programOfGroup group
                    either fail pure (appliedArguments raw (artifactProgram artifact))
            factArguments <- recovered "event_attestation.event_attestation" (attestationFact attestation)
            changeArguments <- recovered "advance_attestation.advance_attestation" (attestationChange attestation)
            checkpointArguments <- recovered "checkpoint_register.checkpoint_register" checkpoint
            factArguments `shouldBe` [I v1CheckpointVersion]
            changeArguments `shouldBe` [I v1CheckpointVersion, B factHash]
            length factArguments `shouldBe` declaredFor' "event_attestation.event_attestation"
            length changeArguments `shouldBe` declaredFor' "advance_attestation.advance_attestation"
            length checkpointArguments `shouldBe` declaredFor' "checkpoint_register.checkpoint_register"
            -- the third argument of the checkpoint is the change policy, not the advance observer
            take 1 (drop 2 checkpointArguments) `shouldBe` [B changeHash]
            take 1 (drop 2 checkpointArguments)
                `shouldNotBe` [B (scriptHashBytes (artifactScriptHash (observerAdvance observers)))]

-- | The groups of the attested generation that the historical inventory does not hold.
attestedGroups :: [(Text, ())]
attestedGroups =
    [ ("event_attestation.event_attestation", ())
    , ("advance_attestation.advance_attestation", ())
    ]

registerAritySpec :: Spec
registerAritySpec = beforeAll withFixture $
    describe "S254-R register deployment arity" $ do
        it
            "s254_r_all_derived_validator_arities_match_live_blueprint"
            $ \fixture -> do
                -- Every artifact the deployment publishes, not only the one
                -- A-007 reported: the class is what is under control here.
                publishedArtifacts fixture `shouldSatisfy` ((>= 6) . length)
                sequence_
                    [ case result of
                        Left err ->
                            expectationFailure (T.unpack title <> ": " <> err)
                        Right (declared, applied) ->
                            (title, applied) `shouldBe` (title, declared)
                    | (title, result) <-
                        map (arityOf fixture) (publishedArtifacts fixture)
                    ]
                -- Reading one handler entry only says something about the
                -- deployed program if every handler of that validator declares
                -- the same parameters.
                sequence_
                    [ (validator, length (nub declarations)) `shouldBe` (validator, 1)
                    | (validator, declarations) <- siblingDeclarations fixture
                    ]

        it
            "s254_r_every_blueprint_group_is_bound_or_unapplied"
            $ \fixture -> do
                -- "Every live-blueprint validator", not "every artifact this
                -- derivation happens to publish". The publication list covers
                -- seven groups; the blueprint carries more, and a group whose
                -- program is applied somewhere else would keep an unchecked
                -- deployment identity out of every control above.
                let rawTitles = fixtureTitles fixture
                    classified = projectedInventory
                -- Set equality both ways, over the RAW title list: a new group
                -- in the blueprint is unclassified and fails, a classification
                -- whose group has gone is stale and fails, and a duplicated
                -- validator entry fails rather than being collapsed.
                groupCensus rawTitles classified `shouldBe` Right ()
                -- Shown able to fail, on each of the three ways it can. A
                -- census only ever observed passing is not a census.
                groupCensus (rawTitles <> ["s254r_new.s254r_new.mint"]) classified
                    `shouldSatisfy` isLeft
                groupCensus
                    (filter ((/= "hash_proof.hash_proof") . validatorOf) rawTitles)
                    classified
                    `shouldSatisfy` isLeft
                groupCensus (rawTitles <> take 1 rawTitles) classified
                    `shouldSatisfy` isLeft
                sequence_
                    [ case boundary of
                        PublishedBy name -> do
                            artifact <- artifactNamed fixture name
                            arguments <- recoveredArguments fixture artifact
                            (group, length arguments)
                                `shouldBe` (group, declaredForGroup fixture group)
                        AppliedBy _ apply -> do
                            -- Bound, not exempted: the test drives the
                            -- production applier and recovers what it applied.
                            raw <- groupProgram fixture group
                            arguments <-
                                either fail pure (appliedArguments raw (apply raw))
                            (group, length arguments)
                                `shouldBe` (group, declaredForGroup fixture group)
                        Unapplied _ ->
                            -- Classified raw. It must genuinely not be
                            -- published, or the classification is a lie.
                            [ artifactName artifact
                            | artifact <- publishedArtifacts fixture
                            , validatorOf (artifactBlueprintTitle artifact)
                                == group
                            ]
                                `shouldBe` []
                    | (group, boundary) <- boundariesOf projectedInventory
                    ]

        it "s254_r_declared_arity_mutant_rejects" $ \fixture -> do
            -- Control first: the unmutated live blueprint must derive, or the
            -- rejection below would prove nothing.
            reDerive fixture id >>= (`shouldSatisfy` isRight)
            let extend parameters = parameters <> [syntheticParameter]
            -- The mutation must have landed. A mutant that silently failed to
            -- apply reports "caught" while having tested nothing.
            mutated <- declaredCountAfter fixture extend
            mutated `shouldBe` succ (declaredCount fixture)
            outcome <- reDerive fixture extend
            outcome `shouldSatisfy` isLeft

        it "s254_r_application_arity_mutant_rejects" $ \fixture -> do
            -- Oracle control only, never the production leg: the recovery
            -- must be able to see an over-application at all.  This applies a
            -- extra argument to the raw register program -- the exact stray
            -- version integer A-007 reported -- and requires one more back.
            raw <- programOf fixture registerTitle
            canonical <- registerArguments fixture
            let overApplied =
                    applyArgumentList (I v1CheckpointVersion : canonical) raw
            case appliedArguments raw overApplied of
                Left err -> expectationFailure ("oracle: " <> err)
                Right recovered ->
                    length recovered `shouldBe` succ (length canonical)
            -- The production leg.  The blueprint declaration is left exactly
            -- as the live toolchain produced it; only the application plan is
            -- mutated, and it is routed through the same constructor
            -- `deriveV1Scripts` publishes every artifact through.  A parallel
            -- test-only applier would prove nothing about what ships.
            validator <- blueprintValidator fixture registerTitle
            let publish plan =
                    mkAppliedArtifact
                        "checkpoint-register"
                        "validator-and-minting-policy"
                        validator
                        plan
                        raw
            -- Control: the exact plan the live derivation applies is accepted,
            -- so the rejections below are about arity and nothing else.
            publish canonical `shouldSatisfy` isRight
            -- One argument too many, and one too few: no artifact may be
            -- published from either.
            publish (I v1CheckpointVersion : canonical) `shouldSatisfy` isLeft
            publish (init canonical) `shouldSatisfy` isLeft

        it "s254_r_register_version_argument_absent" $ \fixture -> do
            applied <- registerArguments fixture
            expected <- expectedRegisterArguments fixture
            -- The exact nine-argument list, in order, built from the sibling
            -- artifacts this same derivation produced.
            applied `shouldBe` expected
            -- Stated separately so a failure names the defect rather than
            -- printing two long lists.
            take 1 applied `shouldNotBe` [I v1CheckpointVersion]
            length applied `shouldBe` declaredCount fixture

        it "s254_r_version_remnant_sweep_is_complete" $ \fixture -> do
            -- 0. The census must see every published artifact exactly once,
            --    under a distinct title.  Without this a duplicate or missing
            --    title could leave an artifact unexamined while the example
            --    still passed.
            let censusTitles = map fst (appliedArgumentLists fixture)
            length censusTitles
                `shouldBe` length (publishedArtifacts fixture)
            nub censusTitles `shouldBe` censusTitles
            -- 1. Every retained version argument sits at a position the
            --    blueprint declares as a version parameter.  This is the rule
            --    whose absence produced A-007.  A recovery that failed is a
            --    failure here, never a silently skipped artifact.
            sequence_
                [ case recovered of
                    Left err ->
                        expectationFailure (T.unpack title <> ": " <> err)
                    Right arguments ->
                        sequence_
                            [ (title, position, arguments !! position)
                                `shouldBe` (title, position, I v1CheckpointVersion)
                            | (position, parameter) <-
                                zip [0 ..] (declaredFor fixture title)
                            , isVersionShaped parameter
                            , position < length arguments
                            ]
                | (title, recovered) <- appliedArgumentLists fixture
                ]
            -- 2. The register declares no version parameter and applies
            --    exactly what it declares, so no undeclared version argument
            --    can be hiding in its list.
            filter isVersionShaped (declaredFor fixture registerTitle)
                `shouldBe` []
            applied <- registerArguments fixture
            length applied `shouldBe` declaredCount fixture
            -- 3. The serialized manifest surface carries exactly one
            --    version-shaped key.  It is retained, not cut: the deployed
            --    preprod manifest carries this field and must keep parsing.
            manifest <-
                either
                    fail
                    pure
                    ( mkManifest
                        "https://github.com/lambdasistemi/cardano-keri"
                        (T.replicate 40 "0")
                        "blueprint-digest"
                        "2026-08-13T00:00:00Z"
                        (fixtureArtifacts fixture)
                        (references (fixtureArtifacts fixture))
                    )
            sort (versionShapedKeys (Aeson.toJSON manifest))
                `shouldBe` ["checkpointVersion"]

boardTargetApplicationSpec :: Spec
boardTargetApplicationSpec =
    describe "S254-2 target board application" $
        it "s254_2_board_target_applies_frozen_predecessor_policy" $ do
            path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            blueprint <- loadBlueprint path >>= either fail pure
            raw <-
                maybe
                    (fail "target board compiled code is absent")
                    pure
                    ( extractCompiledCodeExact
                        "endpoint_board.endpoint_board.mint"
                        blueprint
                    )
            predecessor <- either fail pure (decodeHex frozenEndpointBoardPolicyId)
            artifact <-
                either fail pure (deriveBoardScript predecessor blueprint)
            arguments <-
                either fail pure (appliedArguments raw $ artifactProgram artifact)
            arguments `shouldBe` [B predecessor]

            let substituted = BS.replicate 28 0
            substitutedArtifact <-
                either fail pure (deriveBoardScript substituted blueprint)
            substitutedArguments <-
                either
                    fail
                    pure
                    (appliedArguments raw $ artifactProgram substitutedArtifact)
            substitutedArguments `shouldBe` [B substituted]
            substitutedArguments `shouldNotBe` arguments

-- ---------------------------------------------------------------------------
-- The structural oracle
-- ---------------------------------------------------------------------------

publishedArtifacts :: Fixture -> [ScriptArtifact]
publishedArtifacts fixture =
    fixtureArtifacts fixture <> [fixtureBoard fixture]

declaredCount :: Fixture -> Int
declaredCount fixture = length (declaredFor fixture registerTitle)

{- | The declared and applied counts of one artifact, or why they could not be
compared.
-}
arityOf :: Fixture -> ScriptArtifact -> (Text, Either String (Int, Int))
arityOf fixture artifact = (title, result)
  where
    title = artifactBlueprintTitle artifact
    result = do
        raw <-
            maybe
                (Left "no compiled code in the blueprint")
                Right
                (Map.lookup title (fixturePrograms fixture))
        arguments <- appliedArguments raw (artifactProgram artifact)
        pure (length (declaredFor fixture title), length arguments)

{- | Every published artifact's recovered argument list, or the reason it could
not be recovered.

One entry per published artifact, unconditionally: a recovery that fails must
surface as a failure of whatever example is reading it, never as an artifact
quietly missing from a census.
-}
appliedArgumentLists :: Fixture -> [(Text, Either String [Data])]
appliedArgumentLists fixture =
    [ (title, recovery artifact title)
    | artifact <- publishedArtifacts fixture
    , let title = artifactBlueprintTitle artifact
    ]
  where
    recovery artifact title = do
        raw <-
            maybe
                (Left "no compiled code in the blueprint")
                Right
                (Map.lookup title (fixturePrograms fixture))
        appliedArguments raw (artifactProgram artifact)

-- | The classification of the groups of an inventory.
boundariesOf :: [Text] -> [(Text, Boundary)]
boundariesOf inventory = [entry | entry@(group, _) <- groupBoundaries, group `elem` inventory]

-- | The declared parameter count of a group, from any of its handler entries.
declaredForGroup :: Fixture -> Text -> Int
declaredForGroup fixture group =
    case [ parameters
         | (title, parameters) <- Map.toList (fixtureDeclared fixture)
         , validatorOf title == group
         ] of
        (parameters : _) -> length parameters
        [] -> -1

{- | The unapplied compiled program of a group, from any handler entry carrying
one. Every handler of an Aiken validator compiles to the same program.
-}
groupProgram :: Fixture -> Text -> IO SBS.ShortByteString
groupProgram fixture group =
    case [ program
         | (title, program) <- Map.toList (fixturePrograms fixture)
         , validatorOf title == group
         ] of
        (program : _) -> pure program
        [] -> fail (T.unpack group <> " carries no compiled code")

artifactNamed :: Fixture -> Text -> IO ScriptArtifact
artifactNamed fixture name =
    case filter ((== name) . artifactName) (publishedArtifacts fixture) of
        [artifact] -> pure artifact
        _ -> fail (T.unpack name <> " was not published exactly once")

recoveredArguments :: Fixture -> ScriptArtifact -> IO [Data]
recoveredArguments fixture artifact = do
    raw <- programOf fixture (artifactBlueprintTitle artifact)
    either fail pure (appliedArguments raw (artifactProgram artifact))

-- | Declared parameter lists, grouped by the validator that owns them.
siblingDeclarations :: Fixture -> [(Text, [[Text]])]
siblingDeclarations fixture =
    Map.toList $
        Map.fromListWith
            (<>)
            [ (validatorOf title, [parameters])
            | (title, parameters) <- Map.toList (fixtureDeclared fixture)
            ]

syntheticParameter :: Aeson.Value
syntheticParameter =
    Aeson.object
        [ "title" Aeson..= ("s254_r_synthetic" :: Text)
        , "schema" Aeson..= Aeson.object []
        ]

{- | Re-run the production derivation over a blueprint whose register
declaration has been mutated.
-}
reDerive ::
    Fixture ->
    ([Aeson.Value] -> [Aeson.Value]) ->
    IO (Either String [ScriptArtifact])
reDerive fixture mutate =
    withMutatedBlueprint fixture mutate $ \path -> do
        blueprint <- loadBlueprint path
        pure (blueprint >>= deriveV1Scripts fixtureRegistry fixtureApplicationPolicy)

-- | The register's declared parameter count after a mutation.
declaredCountAfter ::
    Fixture ->
    ([Aeson.Value] -> [Aeson.Value]) ->
    IO Int
declaredCountAfter fixture mutate =
    withMutatedBlueprint fixture mutate $ \path -> do
        bytes <- BS.readFile path
        value <- either fail pure (Aeson.eitherDecodeStrict' bytes)
        declared <- either fail pure (declaredParameters value)
        pure (length (Map.findWithDefault [] registerTitle declared))

{- | Write the live blueprint back out with every register handler's declared
parameter list transformed, and hand the result to an action.

All handler entries of the validator are mutated together, because that is the
only shape a real blueprint can have.
-}
withMutatedBlueprint ::
    Fixture ->
    ([Aeson.Value] -> [Aeson.Value]) ->
    (FilePath -> IO r) ->
    IO r
withMutatedBlueprint fixture mutate action =
    withSystemTempFile "s254-r-blueprint.json" $ \path handle -> do
        hClose handle
        BSL.writeFile path (Aeson.encode (mutateValue (fixtureValue fixture)))
        action path
  where
    mutateValue (Aeson.Object object) =
        case KeyMap.lookup "validators" object of
            Just validators ->
                Aeson.Object
                    ( KeyMap.insert
                        "validators"
                        (mutateValidators validators)
                        object
                    )
            Nothing -> Aeson.Object object
    mutateValue value = value
    mutateValidators (Aeson.Array items) = Aeson.Array (fmap mutateEntry items)
    mutateValidators value = value
    mutateEntry (Aeson.Object entry)
        | Right title <- textField "title" entry
        , validatorOf title == validatorOf registerTitle =
            Aeson.Object
                ( KeyMap.insert
                    "parameters"
                    (Aeson.toJSON (mutate (currentParameters entry)))
                    entry
                )
    mutateEntry value = value
    currentParameters entry =
        case KeyMap.lookup "parameters" entry of
            Just (Aeson.Array parameters) -> toList parameters
            _ -> []

-- ---------------------------------------------------------------------------
-- Small shared helpers
-- ---------------------------------------------------------------------------
