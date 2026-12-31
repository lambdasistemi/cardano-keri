{- |
Module      : Cardano.KERI.AID.Freshness.StoriesSpec
Description : Theorem stories and clause tables of the freshness consumer check (#731)

Each story names the Lean theorem of @lean\/CardanoKeri\/Freshness\/Goals.lean@ it exhibits and is written Given \/
When \/ Then. The verdicts of the oracle itself are in "Cardano.KERI.AID.Freshness.VectorsSpec"; the tables here are
the theorems' own statements. The Aiken suite @cardano_keri\/freshness_tests@ holds the same stories.
-}
module Cardano.KERI.AID.Freshness.StoriesSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyMaterial (..),
    checkpointDatumToData,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..))
import Cardano.KERI.AID.Consumer (ObservedOutput (..))
import Cardano.KERI.AID.Freshness (
    Attestation (..),
    Comparison (..),
    Keys (..),
    PresentedAttestation (..),
    Refusal (..),
    Requirement (..),
    attestationName,
    fresh,
    serialiseAttestation,
    walletFresh,
    walletRequirement,
 )
import Cardano.KERI.AID.Freshness.VectorsSpec (consumer, tokenOutput)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Either (isLeft)
import Data.List (nub)
import PlutusCore.Data (Data (..))
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)
import Test.QuickCheck (choose, elements, forAll, property, (===), (==>))

-- ---------------------------------------------------------------------
-- The world of the stories
-- ---------------------------------------------------------------------

aid :: ByteString
aid = BC.pack ('E' : replicate 43 'A')

-- | One key digest standing for the Lean @Key@ n.
key :: Integer -> ByteString
key n = BS.pack (replicate 24 0 <> [fromInteger (n `div` 256 ^ i `mod` 256) | i <- [7, 6 .. 0 :: Int]])

unweighted1 :: Data
unweighted1 = Constr 0 [I 1]

keys :: Integer -> Keys
keys n = Keys [key n] unweighted1

-- | The version 2 live-checkpoint datum of a checkpoint at @sn@, holding @cur@ and @next@.
checkpoint :: Integer -> Integer -> Integer -> Data
checkpoint sn cur next =
    checkpointDatumToData . V2 $
        CheckpointLive
            { lvAid = aid
            , lvSn = sn
            , lvEpoch = 0
            , lvPoisoned = False
            , lvFrozen = False
            , lvBornAt = 0
            , lvRefundTo = BS.singleton 0
            , lvToppedUp = False
            , lvKeys =
                KeyMaterial
                    { kmCurKeys = [key cur]
                    , kmCurThreshold = Unweighted 1
                    , kmNextKeys = [key next]
                    , kmNextThreshold = Unweighted 1
                    , kmWitnesses = []
                    , kmToad = 0
                    }
            }

-- | A convicted datum: a checkpoint that decodes as no live-checkpoint checkpoint (Lean @checkpointState = none@).
convictedCheckpoint :: Data
convictedCheckpoint = checkpointDatumToData . V2 $ CheckpointConvicted{tpAid = aid, tpSn = 3, tpEpoch = 0}

{- | The attestation of the stories: latest event 4, establishment event @ee@, keys 11 and 12, oldest reply at
1_000_000, three witnesses.
-}
facts :: Integer -> PresentedAttestation
facts ee =
    PresentedAttestation
        { paRegistry = BS.replicate 32 0xb8
        , paAid = aid
        , paAttestation =
            Attestation
                { atS = 4
                , atD = key 404
                , atEe = ee
                , atK = keys 11
                , atN = keys 12
                , atAttestedAt = 1_000_000
                , atCount = 3
                }
        }

heldToken :: PresentedAttestation -> Integer -> Bool -> ObservedOutput
heldToken p holder withDatum = tokenOutput holder withDatum (attestationName p)

require :: Integer -> Integer -> Maybe Requirement
require n a = Just (Requirement n a)

judge ::
    Maybe Requirement ->
    Comparison ->
    Integer ->
    Maybe PresentedAttestation ->
    Data ->
    [ObservedOutput] ->
    Either Refusal ()
judge = fresh consumer

-- ---------------------------------------------------------------------
-- fresh_ok_iff and fresh_refusals: the clause table
-- ---------------------------------------------------------------------

{- | The eight flags of Lean @fresh@: requirement present (otherwise accepted outright), attestation presented,
minted, checkpoint decodes as CheckpointLive, names the checkpoint, is the latest event, count suffices, not too old.
-}
data Clauses = Clauses
    { required, presented, minted, decodes, names, latest, enough, young :: Bool
    }
    deriving stock (Eq, Show)

-- | Every one of the 2^8 flag combinations.
allClauses :: [Clauses]
allClauses =
    [ Clauses a b c d e f g h
    | a <- bools
    , b <- bools
    , c <- bools
    , d <- bools
    , e <- bools
    , f <- bools
    , g <- bools
    , h <- bools
    ]
  where
    bools = [True, False]

{- | The inputs realising a flag combination. Establishment 3, keys 11/12; the oldest reply is at 1_000_000 and the
window is 60_000 ms, so an upper bound of 1_060_000 is young and 1_060_001 is too old. For the latest-event
comparison the log entry at view 4 has said 404; an unnamed latest event is a different said.
-}
realise :: Clauses -> Either Refusal ()
realise c =
    judge
        (if required c then require (if enough c then 3 else 4) 60_000 else Nothing)
        (LatestEvent 4 (Just (key (if latest c then 404 else 405))))
        (if young c then 1_060_000 else 1_060_001)
        (if presented c then Just p else Nothing)
        (if decodes c then checkpoint (if names c then 3 else 2) 11 12 else convictedCheckpoint)
        [heldToken p 0 False | minted c]
  where
    p = facts 3

-- | Lean @fresh_ok_iff@: the right-hand side of the equivalence, as stated.
okIff :: Clauses -> Bool
okIff c =
    not (required c)
        || ( presented c
                && minted c
                && decodes c
                && names c
                && latest c
                && enough c
                && young c
           )

{- | Lean @fresh_refusals@ read as a chain: the clause that fails is the refusal when every clause before it
holds; the order is the Lean's.
-}
expectedRefusal :: Clauses -> Either Refusal ()
expectedRefusal c
    | not (required c) = Right ()
    | not (presented c) = Left NoAttestation
    | not (minted c) = Left NotMinted
    | not (decodes c) = Left NotCheckpointState
    | not (names c) = Left NotCheckpointState
    | not (latest c) = Left NotLatestEvent
    | not (enough c) = Left TooFewWitnesses
    | not (young c) = Left TooOld
    | otherwise = Right ()

spec :: Spec
spec = describe "Freshness theorem stories (Lean CardanoKeri.Freshness.Goals)" $ do
    describe "fresh_ok_iff and fresh_refusals" $ do
        it "Given any of the 256 combinations of the clauses, When judged, Then accepted exactly when the Lean equivalence says" $ do
            length allClauses `shouldBe` 256
            [c | c <- allClauses, (realise c == Right ()) /= okIff c] `shouldBe` []
        it "Given any combination, When several clauses fail, Then the refusal is the first failing clause in the Lean order" $
            [c | c <- allClauses, realise c /= expectedRefusal c] `shouldBe` []
        it "Given the 256 combinations, Then each of the six refusals and the accepted verdict is realised" $ do
            let verdicts = nub (map realise allClauses)
            mapM_ (\v -> verdicts `shouldSatisfy` elem v) (Right () : map Left [minBound .. maxBound])
    describe "no requirement accepts" $
        it "Given no requirement, When presented nothing, a garbage checkpoint and no token, Then accepted" $ do
            judge Nothing Establishment 0 Nothing (I 7) [] `shouldBe` Right ()
            judge Nothing (LatestEvent 9 Nothing) 999_999_999 (Just (facts 0)) convictedCheckpoint [] `shouldBe` Right ()
    describe "one_attestation_two_maximum_ages" $
        it "Given one held attestation, When two consumers with different maximum ages judge it at one upper bound, Then the larger accepts and the smaller refuses as too old" $ do
            let p = facts 3
                held = [heldToken p 0 False]
                cp = checkpoint 3 11 12
            judge (require 2 600_000) Establishment 1_300_000 (Just p) cp held `shouldBe` Right ()
            judge (require 2 60_000) Establishment 1_300_000 (Just p) cp held `shouldBe` Left TooOld
    describe "attestation_stops_matching_after_advance" $
        it "Given an accepted attestation, When the checkpoint advances to the next establishment event, Then the same held attestation is refused as not naming the checkpoint state" $ do
            let p = facts 3
                held = [heldToken p 0 False]
            judge (require 2 600_000) Establishment 1_200_000 (Just p) (checkpoint 3 11 12) held `shouldBe` Right ()
            judge (require 2 600_000) Establishment 1_200_000 (Just p) (checkpoint 5 12 13) held `shouldBe` Left NotCheckpointState
    describe "mismatched_attestation_refused_by_spend and _by_consume" $
        it "Given a requirement and an attestation of another establishment event, When it spends or consumes, token held or not, Then refused" $
            property $
                forAll (choose (0, 1_000)) $ \ee ->
                    ee /= 3 ==>
                        forAll (elements [Establishment, LatestEvent 4 (Just (key 404))]) $ \comparison ->
                            forAll (elements [False, True]) $ \isHeld ->
                                let p = facts ee
                                 in isLeft (judge (require 0 1_000_000_000) comparison 1_000_000 (Just p) (checkpoint 3 11 12) [heldToken p 0 False | isHeld])
    describe "fresh_acceptance_needs_a_token" $
        it "Given an attestation that otherwise satisfies every clause, When no output holds its token, Then refused as not minted; when one does, in any position, accepted" $ do
            let p = facts 3
                other = p{paAttestation = (paAttestation p){atCount = 4}}
                zero = (heldToken p 0 False){ooAssets = [(BS.replicate 28 0xa7, attestationName p, 0)]}
                elsewhere = (heldToken p 0 False){ooAssets = [(BS.replicate 28 0xa8, attestationName p, 1)]}
                cp = checkpoint 3 11 12
                run = judge (require 2 600_000) Establishment 1_200_000 (Just p) cp
            run [] `shouldBe` Left NotMinted
            run [heldToken other 0 False] `shouldBe` Left NotMinted
            run [zero] `shouldBe` Left NotMinted
            run [elsewhere] `shouldBe` Left NotMinted
            run [heldToken p 0 False] `shouldBe` Right ()
            run [heldToken other 0 False, heldToken p 1 True] `shouldBe` Right ()
            run [heldToken p 2 False, heldToken other 0 False] `shouldBe` Right ()
    describe "spend_keeps_tokens and spend_ignores_holder" $
        it "Given an accepted check, When the token is held by any party, with or without a datum, once or twice, Then the verdict is the same and the outputs are what they were" $
            property $
                forAll (choose (0, 200)) $ \holder ->
                    forAll (elements [False, True]) $ \withDatum ->
                        let p = facts 3
                            token = heldToken p holder withDatum
                            before = [token]
                            run = judge (require 2 600_000) Establishment 1_200_000 (Just p) (checkpoint 3 11 12)
                         in (run before, before, run [token, token], run [heldToken p 9 False, token])
                                === (Right (), [token], Right (), Right ())
    describe "wallet consumer" $
        it "Given a window in minutes, When the wallet entry point judges, Then it is fresh with no minimum count, the window in milliseconds and the establishment comparison" $ do
            let p = facts 3
                held = [heldToken p 0 False]
                cp = checkpoint 3 11 12
            walletRequirement 5 `shouldBe` Requirement 0 300_000
            [ (w, upper)
              | w <- [0, 1, 5, 60, 1_440]
              , upper <- [999_999, 1_000_000, 1_000_000 + w * 60_000, 1_000_001 + w * 60_000]
              , walletFresh consumer w upper (Just p) cp held /= judge (require 0 (w * 60_000)) Establishment upper (Just p) cp held
              ]
                `shouldBe` []
            walletFresh consumer 5 1_300_000 (Just p) cp held `shouldBe` Right ()
            walletFresh consumer 5 1_300_001 (Just p) cp held `shouldBe` Left TooOld
            walletFresh consumer 5 0 Nothing cp held `shouldBe` Left NoAttestation
    describe "wallet consumer needs the token and no minimum count" $
        it "Given facts that name the checkpoint and are young, When no output holds their token, Then refused as not minted; When the attestation has one witness, Then accepted by the wallet and refused as too few by a consumer requiring two" $ do
            let p = facts 3
                single = p{paAttestation = (paAttestation p){atCount = 1}}
                cp = checkpoint 3 11 12
            walletFresh consumer 5 1_200_000 (Just p) cp [] `shouldBe` Left NotMinted
            walletFresh consumer 5 1_200_000 (Just p) cp [heldToken single 0 False] `shouldBe` Left NotMinted
            walletFresh consumer 5 1_200_000 (Just single) cp [heldToken single 0 False] `shouldBe` Right ()
            judge (require 2 600_000) Establishment 1_200_000 (Just single) cp [heldToken single 0 False] `shouldBe` Left TooFewWitnesses
    describe "the checkpoint is read as a live-checkpoint datum, totally" $ do
        let p = facts 3
            held = [heldToken p 0 False]
            live = checkpoint 3 11 12
            liveFields = case live of
                Constr 1 [Constr 0 fs] -> fs
                _ -> error "not a live-checkpoint datum"
            replaceKeys k = case live of
                Constr 1 [Constr 0 fs] -> Constr 1 [Constr 0 (take 8 fs <> [k])]
                _ -> error "not a live-checkpoint datum"
            garbage =
                [ I 7
                , B (BS.pack [0xab, 0xcd])
                , List [live]
                , Constr 2 [live]
                , Constr 1 []
                , Constr 1 [live, live]
                , replaceKeys (I 99)
                , Constr 0 [Constr 0 liveFields]
                , convictedCheckpoint
                ]
        it "Given a datum that is no version 2 live-checkpoint datum or is malformed anywhere, When judged, Then no checkpoint state, never an abort" $ do
            [g | g <- garbage, judge (require 0 1_000_000_000) Establishment 1_000_000 (Just p) g held /= Left NotCheckpointState] `shouldBe` []
            judge (require 0 1_000_000_000) Establishment 1_000_000 (Just p) live held `shouldBe` Right ()
        it "Given a convicted checkpoint at the attestation's own position and facts naming empty key sets, however the threshold is written, When judged with the token held, Then refused as not naming the checkpoint state" $ do
            let a = paAttestation p
                degenerate threshold = p{paAttestation = a{atK = Keys [] threshold, atN = Keys [] threshold}}
                thresholds = [I 0, I 1, Constr 0 [I 0], Constr 0 [I 1], List [], B BS.empty]
            [ threshold
              | threshold <- thresholds
              , judge (require 0 1_000_000_000) Establishment 1_000_000 (Just (degenerate threshold)) convictedCheckpoint [heldToken (degenerate threshold) 0 False]
                    /= Left NotCheckpointState
              ]
                `shouldBe` []
        it "Given an attestation otherwise accepted, When its position, keys, next-key digests, a threshold, its identifier or its registry differs from the checkpoint's one at a time, Then each is refused as not naming the checkpoint state" $ do
            let a = paAttestation p
                variants =
                    [ p{paAttestation = a{atEe = 2}}
                    , p{paAttestation = a{atK = keys 13}}
                    , p{paAttestation = a{atN = keys 14}}
                    , p{paAttestation = a{atK = Keys [key 11] (Constr 0 [I 2])}}
                    , p{paAttestation = a{atN = Keys [key 12] (Constr 0 [I 2])}}
                    , p{paAttestation = a{atK = (atK a){keyDigests = [key 11, key 11]}}}
                    , p{paAid = BC.pack ('E' : replicate 43 'B')}
                    , p{paRegistry = key 1}
                    ]
                run q = judge (require 0 1_000_000_000) Establishment 1_000_000 (Just q) live [heldToken q 0 False]
            run p `shouldBe` Right ()
            [v | v <- variants, run v /= Left NotCheckpointState] `shouldBe` []
        it "Given an attestation that otherwise satisfies every clause, When the view is not its s, the log's said is not its d, or no event is there, Then refused as not the latest event" $ do
            let run c = judge (require 0 1_000_000_000) c 1_000_000 (Just p) live held
            run (LatestEvent 4 (Just (key 404))) `shouldBe` Right ()
            run Establishment `shouldBe` Right ()
            [c | c <- [LatestEvent 5 (Just (key 404)), LatestEvent 3 (Just (key 404)), LatestEvent 4 (Just (key 405)), LatestEvent 4 Nothing], run c /= Left NotLatestEvent] `shouldBe` []
        it "Given an attestation for another registry or another identifier, When judged, Then it does not name the checkpoint state" $ do
            let otherRegistry = p{paRegistry = key 1}
                otherAid = p{paAid = BC.pack ('E' : replicate 43 'B')}
                run q = judge (require 0 1_000_000_000) Establishment 1_000_000 (Just q) live [heldToken q 0 False]
            run otherRegistry `shouldBe` Left NotCheckpointState
            run otherAid `shouldBe` Left NotCheckpointState
    describe "token name" $ do
        it "Given the facts, When the record is serialised, Then it opens with the constructor and the version tag" $
            BS.take 42 (serialiseAttestation (facts 3))
                `shouldBe` BS.pack ([0xd8, 0x79, 0x9f, 0x58, 0x25] <> BS.unpack (BC.pack "cardano-keri/freshness-attestation/v1"))
        it "Given the facts, When the name is computed, Then it is a function of the facts alone and every field matters" $ do
            attestationName (facts 3) `shouldBe` attestationName (facts 3)
            attestationName (facts 3) `shouldSatisfy` (/= attestationName (facts 2))
