{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceEnoughSpec
Description : an advance attaches no more signatures and receipts than the thresholds ask for (#1000)

The contract asks for enough signatures and receipts, never for all of them, and each one it is given costs memory.
So the move the planner makes holds a part of what the export holds: one that still meets the event's own signing
threshold and the committed one together, the witness threshold, and the registry's minimum of the outgoing
witnesses, and from which nothing can be taken away. What the planner keeps is judged here against the model's
@Threshold.satisfied@ over the positions this module verifies itself, and the two shapes that did not fit a
transaction are handed to the ledger's evaluator.
-}
module Cardano.KERI.Deployment.RegistryAdvanceEnoughSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold, satisfied)
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData)
import Cardano.KERI.AID.Ed25519 (verifyEd25519)
import Cardano.KERI.Deployment.KEL (
    RotationExport (..),
    RotationRefusal (..),
    StreamEvent (..),
    streamEvents,
    streamReceipts,
    streamSignatures,
    thresholdFromSpelling,
 )
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.LedgerEvaluation (measuredBudgets)
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRefusal (..), planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (CheckpointMove (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (attestedWorld, liveOfStream, moveTransaction, outputWith, spentRef)
import Cardano.KERI.Deployment.RegistryBookingChain (World, newJointWorld)
import Cardano.KERI.Deployment.RegistryDeploySpec (walletAddress)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Control.Monad (forM_, unless, void)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (isRight)
import Data.IntSet qualified as IntSet
import Data.List (delete, nub, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Word (Word8)
import Numeric.Natural (Natural)
import Test.Hspec
import Test.QuickCheck qualified as QC

-- ---------------------------------------------------------------------------
-- An identifier and its first rotation
-- ---------------------------------------------------------------------------

-- | What an inception states, and the witnesses that receipt the examples' events.
data Born = Born
    { bornKeys :: [Word8]
    , bornRule :: Rule
    , bornNext :: [Word8]
    , bornNextRule :: Rule
    , bornWitnesses :: [Word8]
    , bornToad :: Int
    }

born :: Born -> Made
born b =
    inception
        Inception
            { icpKeys = bornKeys b
            , icpThreshold = bornRule b
            , icpNext = bornNext b
            , icpNextThreshold = bornNextRule b
            , icpWitnesses = bornWitnesses b
            , icpToad = bornToad b
            , icpTraits = []
            }

-- | What the first rotation states: the keys it reveals, their rule, who signs, who receipts and what it anchors.
data Turn = Turn
    { turnKeys :: [Word8]
    , turnRule :: Rule
    , turnSigners :: [Word8]
    , turnReceipts :: Int
    -- ^ how many of the witnesses after the rotation, from the first, receipt it
    , turnSeals :: Int
    -- ^ how many seals the rotation anchors
    }

turned :: Born -> Made -> Turn -> Made
turned b = turnedChanging (Change [] [] [] (bornToad b)) b

-- | What a rotation does to the witnesses: whom it cuts and adds, who of the cut still receipts, and the new threshold.
data Change = Change
    { changeCuts :: [Word8]
    , changeAdds :: [Word8]
    , changeLeaving :: [Word8]
    , changeToad :: Int
    }

-- | The witnesses after a change: those that stay, in their order, then those that come.
changed :: [Word8] -> Change -> [Word8]
changed old change = filter (`notElem` changeCuts change) old <> changeAdds change

turnedChanging :: Change -> Born -> Made -> Turn -> Made
turnedChanging change b identifier t =
    alsoReceiptedBy (changeLeaving change) $
        rotationSealing
            (turnSeals t)
            Rotation
                { rotAid = madeAid identifier
                , rotSn = 1
                , rotPrior = madeDigest identifier
                , rotPriorNext = madeNext identifier
                , rotKeys = turnKeys t
                , rotThreshold = turnRule t
                , rotNext = map (+ 0x10) (bornNext b)
                , rotNextThreshold = bornNextRule b
                , rotCuts = changeCuts change
                , rotAdds = changeAdds change
                , rotToad = changeToad change
                , rotSigners = turnSigners t
                , rotWitnesses = take (turnReceipts t) (changed (bornWitnesses b) change)
                }

-- | What the planner makes of the rotation over the live checkpoint its inception left, under a fault bound.
planned :: World -> Maybe Natural -> Made -> Made -> IO (Either AdvanceRefusal (CheckpointMove, RotationExport))
planned world bound identifier rotated = do
    live <- liveOfStream (stream [identifier])
    pure (planAdvanceFor bound (stream [identifier, rotated]) [madeEvent identifier] walletAddress (spentRef, outputWith world live))

-- | The move of a rotation that is not refused.
moved :: World -> Maybe Natural -> Born -> Turn -> IO (CheckpointMove, RotationExport)
moved world bound b t = do
    let identifier = born b
    planned world bound identifier (turned b identifier t) >>= either (fail . show) pure

{- | The positions of what a move attaches: the controller's signatures and the witnesses' receipts in its evidence, and
the outgoing witnesses' receipts beside it. The move carries exactly the evidence the planner reports.
-}
attached :: (CheckpointMove, RotationExport) -> IO ([Int], [Int], [Int])
attached (move, planned') = do
    let evidence = (rotationEvidence planned'){aeCtrlSigs = rotationEventSignatures planned'}
    movePayload move `shouldBe` advanceEvidenceData evidence
    moveOutgoingReceipts move `shouldBe` rotationOutgoingReceipts planned'
    pure (map fst (aeCtrlSigs evidence), map fst (aeWitReceipts evidence), map fst (moveOutgoingReceipts move))

{- | The memory preprod and mainnet allow a transaction. The parameters the evaluator is given were recorded when it
was higher; the programs' costs are those of the recorded cost models.
-}
memoryAllowed :: Integer
memoryAllowed = 16_500_000

-- | The memory the ledger measures for the whole transaction of a move.
memoryOf :: World -> CheckpointMove -> IO Integer
memoryOf world move = do
    (params, chain, tx) <- moveTransaction world move
    let measured = measuredBudgets params chain tx
    unless (all isRight (Map.elems measured)) $ expectationFailure ("a script of the advance failed: " <> show measured)
    pure (sum [toInteger memory | Right (ExUnits memory _) <- Map.elems measured])

fitting :: World -> CheckpointMove -> IO Bool
fitting world move = do
    memory <- memoryOf world move
    putStrLn ("    advance memory " <> show memory <> " of " <> show memoryAllowed)
    pure (memory <= memoryAllowed)

-- ---------------------------------------------------------------------------
-- Signatures and receipts that do not verify
-- ---------------------------------------------------------------------------

{- | The message with one character of an indexed signature changed, at the offset given in its attachments: the
signature still reads and no longer verifies.
-}
spoiltAt :: Int -> Made -> Made
spoiltAt offset made =
    made{madeMessage = front <> B8.cons other (BS.drop 1 back)}
  where
    (front, back) = BS.splitAt (BS.length (madeEvent made) + offset) (madeMessage made)
    other = if B8.take 1 back == "A" then 'B' else 'A'

-- | Inside the first controller signature: past the two group counters and the signature's own code.
firstSignature :: Int
firstSignature = 4 + 4 + 2 + 20

-- | Inside the first receipt, behind the controller signatures given.
firstReceipt :: Int -> Int
firstReceipt signatures = 4 + 4 + 88 * signatures + 4 + 2 + 20

-- ---------------------------------------------------------------------------
-- The two shapes that did not fit a transaction
-- ---------------------------------------------------------------------------

-- | Seven keys of weight a third, seven commitments of weight a third, five witnesses of which four must receipt.
rootShape :: Born
rootShape = Born [0x10 .. 0x16] thirds [0x20 .. 0x26] thirds [0x70 .. 0x74] 4
  where
    thirds = Weights (replicate 7 "1/3")

-- | Four of the seven committed keys, all signing; all five witnesses receipt; one seal anchored, as the Root's rotations anchor.
rootTurn :: Turn
rootTurn = Turn [0x20 .. 0x23] (Weights (replicate 4 "1/3")) [0x20 .. 0x23] 5 1

thirtyWitnesses :: Born
thirtyWitnesses = Born [0x10] (Count 1) [0x20] (Count 1) [0x80 .. 0x9d] 20

thirtyTurn :: Turn
thirtyTurn = Turn [0x20] (Count 1) [0x20] 30 0

-- ---------------------------------------------------------------------------
-- Generated thresholds
-- ---------------------------------------------------------------------------

-- | A rule over a number of keys, as an event spells it: a count, one or two clauses of weights, groups among them.
genRule :: Int -> QC.Gen ByteString
genRule keys = QC.oneof [counted, weighted `QC.suchThat` admissible]
  where
    counted = do
        m <- QC.choose (1, keys)
        pure (quoted (show m))
    admissible spelling = either (const False) (\rule' -> satisfied rule' keys (IntSet.fromList [0 .. keys - 1])) (thresholdFromSpelling spelling)
    weighted = do
        first' <- QC.choose (1, keys)
        twoClauses <- QC.elements [False, True]
        if twoClauses && first' < keys
            then do
                clauses <- traverse clause [first', keys - first']
                pure (bracketed clauses)
            else clause keys
    clause positions = bracketed <$> members positions
    members 0 = pure []
    members positions = do
        grouped <- QC.frequency [(3, pure False), (1, pure (positions >= 2))]
        if grouped
            then do
                size <- QC.choose (2, min 3 positions)
                outer <- weight
                inner <- QC.vectorOf size weight
                (("{" <> outer <> ":" <> bracketed inner <> "}") :) <$> members (positions - size)
            else (:) <$> weight <*> members (positions - 1)
    weight = quoted <$> QC.elements ["0", "1/4", "1/3", "1/2", "1/2", "1"]
    quoted value = B8.pack ("\"" <> value <> "\"")
    bracketed items = "[" <> BS.intercalate "," items <> "]"

-- | An identifier, its first rotation and the fault bound it is advanced under.
data Case = Case
    { caseNext :: [Word8]
    , caseNextRule :: ByteString
    , caseRevealed :: [Word8]
    , caseRule :: ByteString
    , caseSigners :: [Word8]
    , caseWitnesses :: [Word8]
    , caseCuts :: [Word8]
    , caseAdds :: [Word8]
    , caseLeaving :: [Word8]
    , caseToad :: Int
    , caseReceipts :: Int
    , caseBound :: Maybe Natural
    }
    deriving stock (Show)

genCase :: QC.Gen Case
genCase = do
    committed <- QC.choose (1, 5)
    let next = take committed [0x20 ..]
    revealed <- QC.shuffle next >>= \shuffled -> QC.choose (1, committed) >>= \n -> pure (take n shuffled)
    added <- QC.frequency [(2, pure []), (1, pure [0x55]), (1, pure [0x55, 0x56])]
    keys <- QC.shuffle (revealed <> added)
    nextRule <- genRule committed
    rule' <- genRule (length keys)
    signers <- QC.frequency [(2, pure keys), (1, QC.sublistOf keys `QC.suchThat` (not . null))]
    witnesses <- QC.choose (0, 5) >>= \n -> pure (take n [0x70 ..])
    cuts <- QC.frequency [(2, pure []), (1, QC.sublistOf witnesses)]
    adds <- QC.frequency [(2, pure []), (1, pure [0x90]), (1, pure [0x90, 0x91])]
    leaving <- QC.frequency [(2, pure cuts), (1, QC.sublistOf cuts)]
    let incoming = filter (`notElem` cuts) witnesses <> adds
    toad <- if null incoming then pure 0 else QC.choose (1, length incoming)
    receipts <- QC.frequency [(3, pure (length incoming)), (1, QC.choose (0, length incoming))]
    bound <- if null witnesses then pure Nothing else QC.elements [Nothing, Just 0, Just 1]
    pure (Case next nextRule keys rule' signers witnesses cuts adds leaving toad receipts bound)

{- | Whether what the planner keeps meets all that is asked with nothing to spare, and whether it plans exactly the
rotations whose whole export meets it. The positions and the thresholds are this module's own reading.
-}
keepsEnough :: World -> Case -> QC.Property
keepsEnough world c = QC.ioProperty $ do
    let b = Born [0x10] (Count 1) (caseNext c) (Raw (caseNextRule c)) (caseWitnesses c) (min 1 (length (caseWitnesses c)))
        identifier = born b
        change = Change (caseCuts c) (caseAdds c) (caseLeaving c) (caseToad c)
        incoming = changed (caseWitnesses c) change
        rotated = turnedChanging change b identifier (Turn (caseRevealed c) (Raw (caseRule c)) (caseSigners c) (caseReceipts c) 0)
    own <- thresholdRead (caseRule c)
    committed <- thresholdRead (caseNextRule c)
    event <- either fail (pure . last) (streamEvents (stream [identifier, rotated]))
    let message = streamRaw event
        verifiedAt seeds (i, signature) = i < length seeds && verifyEd25519 (publicRaw (seeds !! i)) message signature
        -- what is asked of the signatures at these positions of the revealed keys: both rules together
        asked positions =
            satisfied own (length (caseRevealed c)) (IntSet.fromList positions)
                && satisfied committed (length (caseNext c)) (IntSet.fromList [at | i <- positions, (at, seed) <- zip [0 ..] (caseNext c), seed == caseRevealed c !! i])
        offered = nub [i | pair@(i, _) <- streamSignatures event, verifiedAt (caseRevealed c) pair]
        -- the receipts of the witnesses after the rotation, by their positions among them
        receipted = nub [i | pair@(i, _) <- streamReceipts event, verifiedAt incoming pair]
        -- the witnesses before the rotation that receipted it, by their positions among those: the ones that stay and the
        -- ones that leave
        rosterBefore = map publicRaw (caseWitnesses c)
        predecessors =
            nub $
                [at | i <- receipted, (at, seed) <- zip [0 :: Int ..] (caseWitnesses c), seed == incoming !! i]
                    <> [at | (key, signature) <- streamReceiptCouples event, verifyEd25519 key message signature, (at, other) <- zip [0 ..] rosterBefore, other == key]
        minimumOutgoing = fmap (\bound -> (length (caseWitnesses c) + fromIntegral bound) `div` 2 + 1) (caseBound c)
        enough = asked offered && length receipted >= caseToad c && maybe True (length predecessors >=) minimumOutgoing
    result <- planned world (caseBound c) identifier rotated
    case result of
        Left refusal -> pure (QC.counterexample ("refused: " <> show refusal) (not enough) `covering` (False, False, False))
        Right move -> do
            (signatures, receipts, outgoing) <- attached move
            let witnessed = aeWitReceipts (rotationEvidence (snd move))
                paid = moveOutgoingReceipts (fst move)
                ofALeaver = any (\at -> caseWitnesses c !! at `elem` caseLeaving c) outgoing
            let dropped = length signatures < length offered
            pure $
                QC.counterexample
                    ("kept signatures " <> show signatures <> " receipts " <> show receipts <> " outgoing " <> show outgoing)
                    ( QC.conjoin
                        [ QC.counterexample "planned although the export does not meet what is asked" enough
                        , QC.counterexample "a signature is kept twice or does not verify" (nub signatures == signatures && all (`elem` offered) signatures)
                        , QC.counterexample "what is kept does not meet the two signing rules" (asked signatures)
                        , QC.counterexample "a signature can be dropped" (all (\i -> not (asked (delete i signatures))) signatures)
                        , QC.counterexample "the receipts are not the witness threshold" (length receipts == caseToad c && nub receipts == receipts)
                        , QC.counterexample "a receipt is not of the witness at its position after the rotation" (all (verifiedAt incoming) witnessed)
                        , QC.counterexample "the outgoing receipts are not the registry's minimum" (length outgoing == fromMaybe 0 minimumOutgoing && nub outgoing == outgoing)
                        , QC.counterexample "an outgoing receipt is not of the witness at its position before the rotation" (all (verifiedAt (caseWitnesses c)) paid)
                        ]
                    )
                    `covering` (True, dropped, ofALeaver)
  where
    covering property (plan, dropped, ofALeaver) =
        QC.cover 20 plan "planned" $
            QC.cover 15 (not plan) "refused" $
                QC.cover 10 dropped "a signature dropped" $
                    QC.cover 2 ofALeaver "an outgoing receipt of a witness that leaves" property
    thresholdRead :: ByteString -> IO Threshold
    thresholdRead spelling = either fail pure (thresholdFromSpelling (if "[" `BS.isPrefixOf` spelling then spelling else B8.filter (/= '"') spelling))

-- ---------------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------------

spec :: Spec
spec = describe "#1000 an advance attaches only as many signatures and receipts as the thresholds ask for" $ do
    describe "the shapes that did not fit a transaction, over a registry with fault bound 0" $ do
        it "attaches three of the four signatures and four of the five receipts of the GLEIF Root's shape, within the limit" $ do
            world <- newJointWorld 0 1_000
            planned'@(move, _) <- moved world (Just 0) rootShape rootTurn
            (signatures, receipts, outgoing) <- attached planned'
            fits <- fitting world move
            (length signatures, length receipts, length outgoing, fits) `shouldBe` (3, 4, 3, True)
        it "attaches one outgoing receipt more for the Root's shape under a fault bound of 1, within the limit" $ do
            world <- newJointWorld 1 1_000
            planned'@(move, _) <- moved world (Just 1) rootShape rootTurn
            (signatures, receipts, outgoing) <- attached planned'
            fits <- fitting world move
            (length signatures, length receipts, length outgoing, fits) `shouldBe` (3, 4, 4, True)
        it "attaches twenty of the thirty receipts of one key with thirty witnesses, within the limit" $ do
            world <- newJointWorld 0 1_000
            planned'@(move, _) <- moved world (Just 0) thirtyWitnesses thirtyTurn
            (signatures, receipts, outgoing) <- attached planned'
            fits <- fitting world move
            (length signatures, length receipts, length outgoing, fits) `shouldBe` (1, 20, 16, True)
    describe "which signatures are kept" $ do
        let four rule' = Born [0x10] (Count 1) [0x20 .. 0x23] rule' [0x70 .. 0x72] 2
        it "keeps the later keys that carry the weight, not the first ones that carry none" $ do
            world <- attestedWorld
            let halves = Weights ["0", "0", "1/2", "1/2"]
            (signatures, _, _) <- moved world Nothing (four halves) (Turn [0x20 .. 0x23] halves [0x20 .. 0x23] 3 0) >>= attached
            signatures `shouldBe` [2, 3]
        it "keeps a signature the committed threshold needs and the event's own does not" $ do
            world <- attestedWorld
            let b = Born [0x10] (Count 1) [0x20, 0x21] (Count 2) [0x70 .. 0x72] 2
            (signatures, _, _) <- moved world Nothing b (Turn [0x55, 0x20, 0x21] (Count 1) [0x55, 0x20, 0x21] 3 0) >>= attached
            signatures `shouldBe` [1, 2]
        it "keeps a signature the event's own threshold needs and the committed one does not" $ do
            world <- attestedWorld
            let b = Born [0x10] (Count 1) [0x20, 0x21] (Count 1) [0x70 .. 0x72] 2
            (signatures, _, _) <- moved world Nothing b (Turn [0x20, 0x21, 0x55] (Weights ["0", "0", "1"]) [0x20, 0x21, 0x55] 3 0) >>= attached
            length signatures `shouldBe` 2
            signatures `shouldSatisfy` (\kept -> 2 `elem` kept && any (`elem` kept) [0, 1])
        it "drops a signature and a receipt that do not verify, and does not count them" $ do
            world <- attestedWorld
            let b = Born [0x10] (Count 1) [0x20 .. 0x22] (Count 2) [0x70 .. 0x72] 2
                identifier = born b
                honest = turned b identifier (Turn [0x20 .. 0x22] (Count 2) [0x20 .. 0x22] 3 0)
                spoilt = spoiltAt (firstReceipt 3) (spoiltAt firstSignature honest)
            event <- either fail (pure . last) (streamEvents (stream [identifier, spoilt]))
            let verifies seed (_, signature) = verifyEd25519 (publicRaw seed) (streamRaw event) signature
            zipWith verifies [0x20, 0x21, 0x22] (streamSignatures event) `shouldBe` [False, True, True]
            zipWith verifies [0x70, 0x71, 0x72] (streamReceipts event) `shouldBe` [False, True, True]
            (signatures, receipts, _) <- planned world Nothing identifier spoilt >>= either (fail . show) pure >>= attached
            (signatures, sort receipts) `shouldBe` ([1, 2], [1, 2])
    describe "a rotation that changes its witnesses" $
        it "takes its receipts from the witnesses after it, and the outgoing ones from those before it" $ do
            world <- newJointWorld 0 1_000
            let b = Born [0x10] (Count 1) [0x20] (Count 1) [0x70, 0x71, 0x72] 2
                identifier = born b
                -- 0x70 leaves, 0x71 and 0x72 move up a place, 0x90 comes; all four receipt
                rotated = turnedChanging (Change [0x70] [0x90] [0x70] 2) b identifier (Turn [0x20] (Count 1) [0x20] 3 0)
            planned'@(move, export) <- planned world (Just 0) identifier rotated >>= either (fail . show) pure
            (_, receipts, outgoing) <- attached planned'
            (receipts, outgoing) `shouldBe` ([0, 1], [0, 1])
            let verifiesAt seeds (i, signature) = verifyEd25519 (publicRaw (seeds !! i)) (madeEvent rotated) signature
            aeWitReceipts (rotationEvidence export) `shouldSatisfy` all (verifiesAt [0x71, 0x72, 0x90])
            moveOutgoingReceipts move `shouldSatisfy` all (verifiesAt [0x70, 0x71, 0x72])
    describe "an export with too few is refused as before" $ do
        let b = Born [0x10] (Count 1) [0x20 .. 0x22] (Count 2) [0x70 .. 0x72] 2
            cases =
                [ ("signatures of the event's own threshold", Turn [0x20, 0x21, 0x55] (Count 3) [0x20, 0x21] 3 0, Nothing, CurrentQuorumUnsatisfied)
                , ("signatures of the committed threshold", Turn [0x20, 0x55] (Count 1) [0x20, 0x55] 3 0, Nothing, PriorQuorumUnsatisfied)
                , ("receipts of the witness threshold", Turn [0x20, 0x21] (Count 2) [0x20, 0x21] 1 0, Nothing, ReceiptQuorumUnsatisfied)
                ,
                    ( "outgoing receipts for the registry's fault bound"
                    , Turn [0x20, 0x21] (Count 2) [0x20, 0x21] 2 0
                    , Just 1
                    , JointWitnessRefused "rotation 1 requires 3 distinct predecessor receipts; verified 2"
                    )
                ]
        forM_ cases $ \(name, turn, bound, refusal) ->
            it ("too few " <> name) $ do
                world <- attestedWorld
                let identifier = born b
                result <- planned world bound identifier (turned b identifier turn)
                case result of
                    Left (RotationRefused _ why) -> why `shouldBe` refusal
                    other -> expectationFailure ("not refused: " <> show (void other))
    describe "over generated counts, weights and groups" $
        beforeAll attestedWorld $
            it "keeps a set that meets all that is asked and from which nothing can be dropped, and plans no more and no fewer rotations" $ \world ->
                QC.checkCoverage (QC.forAll genCase (keepsEnough world))
