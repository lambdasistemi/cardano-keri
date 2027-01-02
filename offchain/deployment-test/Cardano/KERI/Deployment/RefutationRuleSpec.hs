{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RefutationRuleSpec
Description : which rotation refutes a claim, read from a blueprint and held against its compiled programs

'refutationRule' reads the rule from the actions a blueprint lists for its checkpoint. The list is not the program, so
this specification ties the two: for the blueprint of these sources and for the one of release 0.15.0, each as it is
packaged (merged with the state validator), the compiled checkpoint of a registry deployed from it is evaluated by the
ledger with a rotation below, at and above the claimed number and with the action of an earlier rotation, and accepts
exactly what the rule read from that blueprint says. At the claimed number another event than the claimed one is
offered too, which only the change policy tells apart.

The reader itself is judged on altered copies of the blueprint of these sources, whose checkpoint lists its actions (that
of release 0.15.0 publishes plain data): a redeemer it cannot read is an error that names the validator, never a rule.
-}
module Cardano.KERI.Deployment.RefutationRuleSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2, blake2b_256)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.BlueprintAlteration
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures qualified as Kel
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), acceptedAt, accepts, refusedAt)
import Cardano.KERI.Deployment.Registry.Chain (Refusal (..), deriveDeployment)
import Cardano.KERI.Deployment.Registry.Deploy (releaseIdentityOf)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryProtectedRefutationSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (txIn)
import Cardano.KERI.Deployment.Script (RefutationRule (..), loadBlueprint, refutationRule)
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, datumTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)
import Control.Monad (forM, forM_, unless, when)
import Data.Aeson qualified as Aeson
import Data.ByteString (ByteString)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((%~), (&), (.~))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import System.Environment (getEnv)
import Test.Hspec

-- | The environment variables that name the two packaged blueprints, and the rule each is known to have.
blueprints :: [(String, String, RefutationRule)]
blueprints =
    [ ("release 0.15.0", releasedBlueprint, ClaimedRotationOrEarlier)
    , ("these sources", currentBlueprint, AnyAcceptedRotation)
    ]

-- | Where the rotation offered stands against the claim.
data Offered
    = -- | at a number below the claimed one
      Below
    | -- | the claimed event itself
      TheClaimedEvent
    | -- | another event at the claimed number
      AnotherEvent
    | -- | at a number above the claimed one
      Above
    deriving stock (Eq, Show, Enum, Bounded)

-- | What the scripts of a checkpoint answer for a claim and the rotation offered against it.
data Answer = Answer
    { advanceSpend :: Bool
    -- ^ the checkpoint's spend accepts the Advance
    , advanceChange :: Bool
    -- ^ the change policy accepts the attestation of that Advance
    , earlierSpend :: Bool
    -- ^ the checkpoint's spend accepts the action of an earlier rotation
    }
    deriving stock (Eq, Show)

-- | What the rule says the scripts answer.
said :: RefutationRule -> Offered -> Answer
said rule offered = case rule of
    ClaimedRotationOrEarlier ->
        Answer
            { advanceSpend = offered `elem` [TheClaimedEvent, AnotherEvent]
            , advanceChange = offered /= AnotherEvent
            , earlierSpend = offered == Below
            }
    AnyAcceptedRotation -> Answer{advanceSpend = True, advanceChange = True, earlierSpend = False}

spec :: Spec
spec = describe "which rotation refutes a claim, read from the blueprint a registry is deployed from" $ do
    forM_ blueprints $ \(name, variable, rule) ->
        describe ("the blueprint of " <> name) $ do
            it "lists the actions of its rule" $
                (refutationRule <$> (getEnv variable >>= loadBlueprint >>= either fail pure))
                    `shouldReturn` Right rule
            it "has compiled programs that accept exactly what that rule says, below, at and above the claimed number and under the action of an earlier rotation" $ do
                s <- sceneOver variable
                refutationRule (Chain.worldBlueprint (sceneRegistry s)) `shouldBe` Right rule
                answered <- judged s
                answered `shouldBe` [(offered, said rule offered) | offered <- [minBound .. maxBound]]
            it "is the rule of the deployment the command line derives for a registry deployed from it" $ do
                registry <- sceneRegistry <$> sceneOver variable
                deployed <- Chain.worldDeployment registry
                let identity = releaseIdentityOf (deploymentTerms deployed) (deploymentScripts deployed)
                either (Left . show) (Right . deploymentRefutation) (deriveDeployment (Chain.worldBlueprint registry) identity)
                    `shouldBe` Right rule
    readerSpec

{- | One identifier, its rotation at sequence number 2, offered against a claimed checkpoint that claims sequence
number 3, 2 or 1. Every answer is the ledger's own: a purpose that is not accepted must have run and failed.
-}
judged :: Scene -> IO [(Offered, Answer)]
judged s = do
    let key = 8
        icp = inceptionOfKey key
        interaction' = interactionOfKey key icp 1
        r2 = rotationOfKey key interaction' 2 [] [] witnesses
        stream = Kel.stream [icp, interaction', r2]
    opening <- either fail pure (parseInceptionExport stream)
    let facts = liveOf opening
        icpBytes = reEventBytes (inceptionEvidence opening)
        tip = planted s facts (txIn 0xd8)
    rx2 <- over (inceptionDatum opening) [icpBytes] r2
    -- the move is planned over the checkpoint with no claim, then spends the claimed one
    unclaimed <- planned s stream [icpBytes] tip
    let claimedDigest = blake2b_256 (aeEventBytes (rotationEvidence rx2))
        claimOf = \case
            Below -> (3, claimedDigest)
            TheClaimedEvent -> (2, claimedDigest)
            AnotherEvent -> (2, blake2b_256 "another event")
            Above -> (1, claimedDigest)
    forM [minBound .. maxBound] $ \offered -> do
        let (sn, digest) = claimOf offered
            held = claimedOn s facts sn digest tip
            move = unclaimed{moveSpent = held}
            known = Map.fromList [held]
            verdict tx purpose = do
                let answers = answersOf s known tx
                    accepted = acceptedAt tx answers purpose
                unless (accepted || refusedAt tx answers purpose) $
                    expectationFailure (show offered <> ": the ledger did not run the script")
                pure accepted
        asAdvance <- advance s move
        asEarlier <- refuteEarlier s move
        answer <-
            Answer
                <$> verdict asAdvance (SpendingOf (fst held))
                <*> verdict asAdvance (Minting (sceneChange s))
                <*> verdict asEarlier (SpendingOf (fst held))
        when (advanceSpend answer && advanceChange answer) $
            accepts (answersOf s known asAdvance) `shouldBe` True
        pure (offered, answer)

-- | The planted checkpoint under a claim of the sequence number and digest, holding the claim's stake beside what it held.
claimedOn :: Scene -> CheckpointDatumV2 -> Integer -> ByteString -> (TxIn, TxOut ConwayEra) -> (TxIn, TxOut ConwayEra)
claimedOn s facts sn digest (ref, out) =
    ( ref
    , out
        & coinTxOutL %~ (<> Coin stake)
        & datumTxOutL .~ mkInlineDatum (recordedDatumToData (CheckpointClaimedDatum facts claim))
    )
  where
    stake = claimStake (claimTermsOf s)
    claim =
        SuspensionClaim
            { scSuspender = serialiseAddr (payerAddress (scenePayer s))
            , scSn = sn
            , scDigest = digest
            , scOpenedAt = openedAt
            , scStake = stake
            }

readerSpec :: Spec
readerSpec = describe "the actions the checkpoint's spend lists" $ do
    it "are read by the command line too: it derives no deployment over a list it cannot read, and says which program" $ do
        registry <- sceneRegistry <$> sceneOver currentBlueprint
        deployed <- Chain.worldDeployment registry
        unreadable' <- alteredBlueprint danglingReference
        case deriveDeployment unreadable' (releaseIdentityOf (deploymentTerms deployed) (deploymentScripts deployed)) of
            Left (DeploymentDisagrees why) -> do
                why `shouldContain` T.unpack checkpointSpend
                why `shouldContain` "does not define"
            Left other -> expectationFailure ("refused for another reason: " <> show other)
            Right _ -> expectationFailure "derived a deployment"
    it "read as the rule of release 0.15.0 once the list holds the action of an earlier rotation" $
        altered (actions (<> [constructor "RefuteEarlier"])) `shouldReturn` Right ClaimedRotationOrEarlier
    forM_ unreadable $ \(what, alteration, reason) ->
        it ("is refused for " <> what <> ", naming the validator, and no rule is read") $
            altered alteration >>= \case
                Right rule -> expectationFailure ("read " <> show rule)
                Left why -> do
                    why `shouldContain` T.unpack checkpointSpend
                    why `shouldContain` reason
  where
    unreadable :: [(String, Aeson.Value -> Aeson.Value, String)]
    unreadable =
        [ ("a reference that leads nowhere", danglingReference, "does not define")
        , ("an empty list of actions", actions (const []), "lists no action")
        , ("a list without Advance", actions (filter ((/= Just "Advance") . titleOf)), "lists no Advance")
        , ("a schema of another form", redeemerSchema (Aeson.object [("dataType", "integer")]), "neither plain Data")
        , ("an action without a name", actions (const [Aeson.object [("dataType", "constructor")]]), "not a named constructor")
        , ("a checkpoint that publishes no redeemer", onCheckpointSpend (withoutKey "redeemer"), "publishes no redeemer schema")
        , ("a blueprint without the checkpoint's spend", atKey "validators" (onList (filter ((/= Just checkpointSpend) . titleOf))), "no such validator")
        ]
    altered :: (Aeson.Value -> Aeson.Value) -> IO (Either String RefutationRule)
    altered = fmap refutationRule . alteredBlueprint
    actions f = atKey "definitions" (atKey "checkpoint_register/SpendRedeemer" (atKey "anyOf" (onList f)))
    constructor :: Text -> Aeson.Value
    constructor name = Aeson.object [("title", Aeson.String name), ("dataType", "constructor")]
