{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimValueTraceSpec
Description : the lovelace of a checkpoint is conserved at every step of a generated history of claims, through the builders

A history starts at an ordinary checkpoint with a pool of any size, from nothing to several premiums, and takes steps the
checkpoint's phase allows: a claim is opened, an ordinary rotation advances, a claim is refuted by its own rotation or by an
earlier one, a claim is settled, a suspension is lifted, a checkpoint is topped up. Every step is written by the builder of
that move, and the checkpoint the next step spends is the successor the builder wrote, so what one step leaves is what the
next one holds.

At every step what the checkpoint held, plus what the move is declared to fund (the stake of an opening, the bond posted
again at a lift, the premium of a top-up), is what the successor retains plus what is paid to the payee plus what is donated
to the treasury. A claim that ends pays the whole stake: a refutation donates the treasury amount and pays the refuter the rest
of the stake, with the premium when the pool pays it, and a settlement pays the claimant the bond and the stake. The pool is
below the premium at some refutations by an earlier rotation, which then pay the rest of the stake and no premium.

The history is generated from a fixed seed; the run reports the seed, the number of histories and of discards, and how many steps
of each kind it reached.
-}
module Cardano.KERI.Deployment.RegistryClaimValueTraceSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (SuspensionClaim (..))
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.AdvanceVectors (Vector (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.RegistryAdvanceEvaluationSpec (
    World (..),
    checkpointOutput,
    checkpointTerms,
    floorOf,
    payeeAddress,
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
    claimed,
    settleSlot,
    suspended,
 )
import Cardano.KERI.Deployment.RegistryTransactionsSpec (txIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)
import Control.Monad (foldM)
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Lens.Micro ((&), (.~), (^.))
import Test.Hspec (Spec, describe, expectationFailure, it, shouldSatisfy)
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
data Phase = Ordinary | Claimed | Suspended
    deriving stock (Eq, Show)

-- | A step of a history.
data Kind = Open | Rotate | RefuteOwn | RefuteEarlier | Settle | Lift | TopUp
    deriving stock (Eq, Ord, Show)

-- | The steps the phase allows.
allowed :: Phase -> [Kind]
allowed = \case
    Ordinary -> [Open, Rotate, TopUp]
    Claimed -> [RefuteOwn, RefuteEarlier, Settle, TopUp]
    Suspended -> [Lift, TopUp]

-- | The phase a step leaves.
after :: Phase -> Kind -> Phase
after phase = \case
    Open -> Claimed
    Rotate -> Ordinary
    RefuteOwn -> Ordinary
    RefuteEarlier -> Ordinary
    Settle -> Suspended
    Lift -> Ordinary
    TopUp -> phase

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

-- | The history: the pool it starts from and the choices of its steps, each a position among the steps the phase allows.
history :: Gen (Integer, [Int])
history = (,) <$> startingPool <*> listOf1 (elements [0 .. 5])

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
    Lift -> bond
    TopUp -> premium
    _ -> 0

-- | The checkpoint output of a phase holding a given amount: the datum of the phase, the amount in place of the floor and the pool.
spentOf :: World -> Phase -> Kind -> TxIn -> Integer -> (TxIn, TxOut ConwayEra)
spentOf w phase kind ref held = (ref, out & coinTxOutL .~ Coin held)
  where
    (_, out) = checkpointOutput w ref (phase == Suspended) 0 datum
    datum = case phase of
        Ordinary -> vectorOld (worldVector w)
        Claimed -> claimed w (if kind == RefuteEarlier then later else claimOf w)
        Suspended -> suspended w
    later = (claimOf w){scSn = scSn (claimOf w) + 3}

-- | The step, written by its builder, and what its transaction holds.
step :: World -> Phase -> Kind -> TxIn -> Integer -> IO (Observed, TxOut ConwayEra)
step w phase kind ref held = do
    let spent = spentOf w phase kind ref held
        move = (rotationMove w){moveSpent = spent, movePayee = payeeAddress}
        stakeHeld = if phase == Claimed then stake else 0
        pool = held - floorOf (phase == Suspended) - stakeHeld
    tx <- case kind of
        Open -> buildSuspend w move{moveSuccessor = claimed w (claimOf w)}
        Rotate -> buildAdvanceOn w move Keep
        RefuteOwn -> buildAdvanceOn w move Keep
        RefuteEarlier -> buildRefuteEarlier w move
        Settle -> buildSettle w move{moveSuccessor = suspended w} settleSlot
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
                , successor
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

-- | Run a history and say what each step observed, in order.
run :: World -> Integer -> [Int] -> IO [Observed]
run w pool0 choices = do
    let start = floorOf False + pool0
    (_, observed) <- foldM go ((Ordinary, start, 0 :: Int), []) choices
    pure (reverse observed)
  where
    go ((phase, held, n), seen) choice = do
        let kinds = allowed phase
            kind = kinds !! (choice `mod` length kinds)
        (observed, successor) <- step w phase kind (txIn (fromIntegral (0x80 + n))) held
        let Coin retained = successor ^. coinTxOutL
        pure ((after phase kind, retained, n + 1), observed : seen)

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
    it "holds what it held and what the step funds as what it keeps, pays and donates, and a claim that ends pays the whole stake" $ do
        w <- world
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
