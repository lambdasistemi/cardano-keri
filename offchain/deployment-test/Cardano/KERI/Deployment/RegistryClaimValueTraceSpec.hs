{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimValueTraceSpec
Description : the lovelace of a checkpoint is conserved at every step of a generated history of claims, through the builders

The histories run once over the programs and the builders of release 0.15.0, and once over those of these sources: the
rule of refutation is the one each deployment carries. By the rule of release 0.15.0 a refutation by an earlier rotation
has an action of its own; by the rule of these sources it is the ordinary advance.

A history starts at a checkpoint with nothing recorded with a pool of any size, from nothing to several premiums, and takes steps the
checkpoint's phase allows: a claim is opened, an ordinary rotation advances, a claim is refuted by its own rotation or by an
earlier one, a claim is settled, a suspension is lifted, a checkpoint is topped up. Every step is written by the builder of
that move, and the checkpoint the next step spends is the successor the builder wrote, so what one step leaves is what the
next one holds. The steps a checkpoint allows are read from the datum the
previous step wrote: a claim is opened on the rotation itself or on a later one, a refutation by the claimed rotation needs a claim on
it and one by an earlier rotation needs a claim on a later one, and a top-up needs the top-up mark unset, which a rotation clears.

At every step what the checkpoint held, plus what the move is declared to fund (the stake of an opening, the bond posted
again at a lift, the premium of a top-up), is what the successor retains plus what is paid to the payee plus what is donated
to the treasury. A claim that ends pays the whole stake: a refutation donates the treasury amount and pays the refuter the rest
of the stake, with the premium when the pool pays it, and a settlement pays the claimant the bond and the stake. The pool is
below the premium at some refutations by an earlier rotation, which then pay the rest of the stake and no premium.

The history is generated from a fixed seed; the run reports the seed, the number of histories and of discards, and how many steps
of each kind it reached.
-}
module Cardano.KERI.Deployment.RegistryClaimValueTraceSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
    recordedLive,
 )
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.AdvanceVectors (Vector (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..))
import Cardano.KERI.Deployment.RegistryAdvanceEvaluationSpec (
    World (..),
    checkpointOutput,
    checkpointTerms,
    floorOf,
    payeeAddress,
    releasedWorld,
    rotationMove,
    world,
 )
import Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec (
    buildAdvanceOn,
    buildRefuteEarlier,
    buildSettle,
    buildSuspend,
    buildTopUp,
    claimOf,
    claimTerms',
    settleSlot,
 )
import Cardano.KERI.Deployment.RegistryTransactionsSpec (txIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), RefutationRule (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn (..))
import Control.Monad (foldM, forM_)
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)
import Test.QuickCheck (
    Args (..),
    Gen,
    Result (..),
    counterexample,
    elements,
    forAll,
    frequency,
    ioProperty,
    listOf1,
    quickCheckWithResult,
    stdArgs,
    (.&&.),
    (===),
 )
import Test.QuickCheck.Random (mkQCGen)

-- | The phase of the checkpoint: an ordinary one, one that records a claim, one that records a settled claim.
data Phase = Base | Claimed | Suspended
    deriving stock (Eq, Show)

{- | A step of a history. A claim is opened on the rotation itself or on a later one, which a rotation at a lower sequence
number then refutes.
-}
data Kind = Open | OpenLater | Rotate | RefuteOwn | RefuteEarlier | Settle | Lift | TopUp
    deriving stock (Eq, Ord, Show)

-- | The pools a history starts from: none, just short of the premium, the premium, and more than it.
startingPool :: Gen Integer
startingPool =
    frequency
        [ (2, pure 0)
        , (3, pure (premium - 1))
        , (2, pure premium)
        , (2, pure (premium + 1))
        , (3, elements [2 * premium, 3 * premium, 5 * premium])
        ]

premium, stake, bond, treasuryAmount :: Integer
premium = termsPremium checkpointTerms
stake = claimStake claimTerms'
bond = termsFreezeBond checkpointTerms
treasuryAmount = claimRefutedTreasuryAmount claimTerms'

-- | The history: the pool it starts from and the choices of its steps, each a position among the steps the checkpoint allows.
history :: Gen (Integer, [Int])
history = (,) <$> startingPool <*> listOf1 (elements [0 .. 7])

-- | What one step read from its transaction.
data Observed = Observed
    { observedKind :: !Kind
    , observedPhase :: !Phase
    , observedPool :: !Integer
    , observedHeld :: !Integer
    , observedRetained :: !Integer
    , observedPaid :: !Integer
    , observedDonated :: !Integer
    }
    deriving stock (Show)

-- | What a step funds beyond what the checkpoint holds, as the model declares it.
funded :: Kind -> Integer
funded = \case
    Open -> stake
    OpenLater -> stake
    Lift -> bond
    TopUp -> premium
    _ -> 0

{- | The checkpoint a step spends: the output the step before it wrote, with its datum and its value as written, at the
reference its transaction gave it.
-}
type Spent = (TxIn, TxOut ConwayEra)

-- | The datum a checkpoint output records.
recordedOf :: TxOut ConwayEra -> RecordedDatum
recordedOf out =
    fromMaybe (error "a checkpoint output of the history holds no checkpoint datum") $
        inlineDatumOf out >>= recordedDatumFromData

-- | The phase the datum records.
phaseOf :: RecordedDatum -> Phase
phaseOf = \case
    NoRecordDatum _ -> Base
    CheckpointClaimedDatum _ _ -> Claimed
    CheckpointSuspendedDatum _ _ -> Suspended

-- | The steps the checkpoint allows, read from its datum: a top-up only while the top-up mark is not set, a refutation by the claimed rotation itself only for a claim on it, one by an earlier rotation only for a claim on a later one.
allowed :: World -> TxOut ConwayEra -> [Kind]
allowed w out = case recorded of
    NoRecordDatum facts -> [Open, OpenLater, Rotate] <> topUp facts
    CheckpointClaimedDatum facts claim ->
        [Settle]
            <> [RefuteOwn | scSn claim == rotatedSn]
            <> [RefuteEarlier | scSn claim > rotatedSn]
            <> topUp facts
    CheckpointSuspendedDatum facts _ -> Lift : topUp facts
  where
    recorded = recordedOf out
    rotatedSn = lvSn (live' (vectorNew (worldVector w)))
    topUp facts = [TopUp | not (lvToppedUp facts)]

-- | The facts the vector's datum carries.
live' :: PLC.Data -> CheckpointDatumV2
live' datum = case recordedDatumFromData datum of
    Just (NoRecordDatum facts) -> facts
    other -> error ("the vector's datum is not an ordinary live checkpoint: " <> show other)

{- | The step, written by its builder over the checkpoint it spends, and what its transaction holds. The successor the
builder wrote is the checkpoint of the next step.
-}
step :: World -> Kind -> Spent -> IO (Observed, Spent)
step w kind spent@(_, spentOut) = do
    let recorded = recordedOf spentOut
        phase = phaseOf recorded
        facts = recordedLive recorded
        held = let Coin c = spentOut ^. coinTxOutL in c
        move = (rotationMove w){moveSpent = spent, movePayee = payeeAddress}
        stakeHeld = if phase == Claimed then stake else 0
        pool = held - floorOf (phase == Suspended) - stakeHeld
        claim = case recorded of
            CheckpointClaimedDatum _ c -> c
            _ -> claimOf w
        opened later =
            recordedDatumToData
                (CheckpointClaimedDatum facts (if later then (claimOf w){scSn = scSn (claimOf w) + 3} else claimOf w))
    tx <- case kind of
        Open -> buildSuspend w move{moveSuccessor = opened False}
        OpenLater -> buildSuspend w move{moveSuccessor = opened True}
        Rotate -> buildAdvanceOn w move Keep
        RefuteOwn -> buildAdvanceOn w move Keep
        RefuteEarlier -> case deploymentRefutation (worldDeployment w) of
            ClaimedRotationOrEarlier -> buildRefuteEarlier w move
            AnyAcceptedRotation -> buildAdvanceOn w move Keep
        Settle ->
            buildSettle
                w
                move{moveSuccessor = recordedDatumToData (CheckpointSuspendedDatum facts (RecordedRotation (scSn claim) (scDigest claim)))}
                settleSlot
        Lift -> buildAdvanceOn w move Keep
        TopUp -> buildTopUp w move
    let outs = toList (tx ^. bodyTxL . outputsTxBodyL)
        coinOf out = let Coin c = out ^. coinTxOutL in c
    case outs of
        successor : paidOut ->
            pure
                ( Observed
                    { observedKind = kind
                    , observedPhase = phase
                    , observedPool = pool
                    , observedHeld = held
                    , observedRetained = coinOf successor
                    , observedPaid = case (kind, paidOut) of
                        -- a settlement pays the claimant, who is not the move's payee: the output after the successor
                        (Settle, claimant : _) -> coinOf claimant
                        _ -> sum [coinOf out | out <- paidOut, out ^. addrTxOutL == payeeAddress]
                    , observedDonated = let Coin donated = tx ^. bodyTxL . treasuryDonationTxBodyL in donated
                    }
                , (TxIn (txIdTx tx) (TxIx 0), successor)
                )
        [] -> fail "a move was written with no successor"

-- | What a step must satisfy: the lovelace is conserved, and a claim that ends pays the whole stake.
lawful :: Observed -> Bool
lawful Observed{observedKind, observedPool, observedHeld, observedRetained, observedPaid, observedDonated} =
    conserved && exits
  where
    conserved = observedHeld + funded observedKind == observedRetained + observedPaid + observedDonated
    premiumPaid = if observedPool >= premium then premium else 0
    exits = case observedKind of
        RefuteOwn -> refuted
        RefuteEarlier -> refuted
        Settle -> observedPaid == bond + stake && observedDonated == 0
        _ -> True
    refuted =
        observedDonated == treasuryAmount
            && observedPaid == stake - treasuryAmount + premiumPaid

-- | Run a history from a checkpoint with nothing recorded with the pool, and say what each step observed, in order.
run :: World -> Integer -> [Int] -> IO [Observed]
run w pool0 choices = do
    let start = checkpointOutput w (txIn 0x80) False pool0 (vectorOld (worldVector w))
    (_, observed) <- foldM go (start, []) choices
    pure (reverse observed)
  where
    go (spent, seen) choice = do
        let kinds = allowed w (snd spent)
            kind = kinds !! (choice `mod` length kinds)
        (observed, successor) <- step w kind spent
        pure (successor, observed : seen)

-- | How many steps of each shape a run reached.
type Reached = IORef (Map String Int)

reach :: Reached -> Observed -> IO ()
reach reached Observed{observedKind, observedPool} =
    modifyIORef' reached (Map.insertWith (+) label 1)
  where
    label = show observedKind <> (if belowPremium then ", pool below the premium" else ", pool pays the premium")
    belowPremium = observedPool < premium

seed :: Int
seed = 734

count :: Int
count = 300

spec :: Spec
spec = describe "the lovelace of a checkpoint across generated histories of claims, written by the builders" $
    forM_ deployments $ \(name, deployed, rule) ->
        it ("by the rule of " <> name <> ", holds what it held and what the step funds as what it keeps, pays and donates, and a claim that ends pays the whole stake") $ do
            w <- deployed
            deploymentRefutation (worldDeployment w) `shouldBe` rule
            reached <- newIORef Map.empty
            let property =
                    forAll history $ \(pool0, choices) -> ioProperty $ do
                        observed <- run w pool0 choices
                        mapM_ (reach reached) observed
                        pure (foldr (\o rest -> counterexample (show o) (lawful o === True) .&&. rest) (True === True) observed)
            result <- quickCheckWithResult stdArgs{replay = Just (mkQCGen seed, 0), maxSuccess = count, maxDiscardRatio = 1, chatty = False} property
            summary <- readIORef reached
            case result of
                Success{numTests, numDiscarded} -> do
                    putStrLn ("seed=" <> show seed <> " histories=" <> show numTests <> " discarded=" <> show numDiscarded)
                    mapM_ (\(label, n) -> putStrLn ("  " <> label <> ": " <> show n)) (Map.toList summary)
                    numTests `shouldSatisfy` (== count)
                    numDiscarded `shouldSatisfy` (== 0)
                    -- the histories reached every shape the property is about
                    Map.member "RefuteEarlier, pool below the premium" summary `shouldSatisfy` id
                    Map.member "RefuteEarlier, pool pays the premium" summary `shouldSatisfy` id
                    Map.member "RefuteOwn, pool below the premium" summary `shouldSatisfy` id
                    Map.member "RefuteOwn, pool pays the premium" summary `shouldSatisfy` id
                    Map.member "Settle, pool below the premium" summary `shouldSatisfy` id
                    Map.member "Lift, pool pays the premium" summary `shouldSatisfy` id
                Failure{output} -> expectationFailure ("seed=" <> show seed <> ": " <> output)
                other -> expectationFailure ("seed=" <> show seed <> ": " <> show other)
  where
    deployments =
        [ ("release 0.15.0", releasedWorld, ClaimedRotationOrEarlier)
        , ("these sources", world, AnyAcceptedRotation)
        ]
