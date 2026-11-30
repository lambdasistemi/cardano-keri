module Cardano.KERI.AID.Checkpoint.ThresholdSpec (
    spec,
) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..), keyStateInceptionWellFormed, keyStateWellFormed)
import Cardano.KERI.AID.Checkpoint.Registration (EventType (..), respellThreshold, validateInceptionDatum)
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    ThresholdError (..),
    Weight (..),
    evaluate,
    fitsNextKeys,
    futureWellFormed,
    nextDeclarationWellFormed,
    parseThresholdSpelling,
    satisfied,
    wellFormed,
 )
import Cardano.KERI.AID.Checkpoint.Threshold qualified as Th
import Data.ByteString (
    ByteString,
 )
import Data.ByteString qualified as BS
import Data.IntSet qualified as IntSet
import Data.Word (
    Word8,
 )
import PlutusCore.Data (
    Data (..),
 )
import PlutusTx.Builtins (
    serialiseData,
 )
import PlutusTx.Builtins.Internal (
    BuiltinByteString (..),
    BuiltinData (..),
 )
import PlutusTx.IsData.Class (
    ToData (..),
    fromBuiltinData,
    toBuiltinData,
 )
import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
    shouldContain,
    shouldSatisfy,
 )

-- ---------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------

-- | Underlying canonical Plutus 'Data' tree of a value.
dataOf :: (ToData a) => a -> Data
dataOf x = let BuiltinData d = toBuiltinData x in d

{- | Canonical Plutus 'Data' CBOR bytes of a value (the cross-language,
byte-for-byte contract; the same bytes Aiken @cbor.serialise@ emits).
-}
cborOf :: (ToData a) => a -> BuiltinByteString
cborOf = serialiseData . toBuiltinData

-- | A 'BuiltinByteString' literal from raw bytes.
bbs :: [Word8] -> BuiltinByteString
bbs = BuiltinByteString . BS.pack

-- | A distinct, correctly-sized 32-byte 'KeyDigest'.
k1, k2, k3, k4, k5 :: ByteString
k1 = BS.replicate 32 0x01
k2 = BS.replicate 32 0x02
k3 = BS.replicate 32 0x03
k4 = BS.replicate 32 0x04
k5 = BS.replicate 32 0x05

isLeft :: Either a b -> Bool
isLeft = either (const True) (const False)

spec :: Spec
spec = do
    -- ------------------------------------------------------
    -- Golden wire shape: frozen constructor indices
    -- ------------------------------------------------------
    describe "Threshold wire shape (frozen constructor indices)" $ do
        it "Unweighted m -> Constr 0 [I m]" $
            dataOf (Unweighted 3)
                `shouldBe` Constr 0 [I 3]
        it "single-clause Weighted -> Constr 1 [List [List [Constr 0 [I,I]]]]" $
            dataOf (Weighted [[Weight 1 2, Weight 1 2]])
                `shouldBe` Constr
                    1
                    [List [List [Constr 0 [I 1, I 2], Constr 0 [I 1, I 2]]]]
        it "multi-clause Weighted preserves clause order and split" $
            dataOf (Weighted [[Weight 1 1], [Weight 1 1]])
                `shouldBe` Constr
                    1
                    [ List
                        [ List [Constr 0 [I 1, I 1]]
                        , List [Constr 0 [I 1, I 1]]
                        ]
                    ]
        it "1-of-1 as Unweighted 1 -> Constr 0 [I 1]" $
            dataOf (Unweighted 1) `shouldBe` Constr 0 [I 1]
        it "1-of-1 as Weighted [[1/1]] -> Constr 1 [List [List [Constr 0]]]" $
            dataOf (Weighted [[Weight 1 1]])
                `shouldBe` Constr 1 [List [List [Constr 0 [I 1, I 1]]]]

    -- ------------------------------------------------------
    -- Golden canonical CBOR bytes (the cross-language contract).
    -- Pinned literals; the same bytes Aiken cbor.serialise emits in
    -- Slice 5. Constr 0 -> tag 0xd879; Constr 1 -> tag 0xd87a; fields and
    -- lists are indefinite CBOR arrays (0x9f .. 0xff).
    -- ------------------------------------------------------
    describe "Threshold canonical CBOR goldens" $ do
        it "integer m-of-n: Unweighted 3" $
            cborOf (Unweighted 3)
                `shouldBe` bbs [0xd8, 0x79, 0x9f, 0x03, 0xff]
        it "single-clause weighted [[1/2, 1/2]]" $
            cborOf (Weighted [[Weight 1 2, Weight 1 2]])
                `shouldBe` bbs
                    [ 0xd8
                    , 0x7a
                    , 0x9f
                    , 0x9f
                    , 0x9f
                    , 0xd8
                    , 0x79
                    , 0x9f
                    , 0x01
                    , 0x02
                    , 0xff
                    , 0xd8
                    , 0x79
                    , 0x9f
                    , 0x01
                    , 0x02
                    , 0xff
                    , 0xff
                    , 0xff
                    , 0xff
                    ]
        it "multi-clause weighted [[1/1], [1/1]]" $
            cborOf (Weighted [[Weight 1 1], [Weight 1 1]])
                `shouldBe` bbs
                    [ 0xd8
                    , 0x7a
                    , 0x9f
                    , 0x9f
                    , 0x9f
                    , 0xd8
                    , 0x79
                    , 0x9f
                    , 0x01
                    , 0x01
                    , 0xff
                    , 0xff
                    , 0x9f
                    , 0xd8
                    , 0x79
                    , 0x9f
                    , 0x01
                    , 0x01
                    , 0xff
                    , 0xff
                    , 0xff
                    , 0xff
                    ]
        it "1-of-1 as Unweighted 1" $
            cborOf (Unweighted 1)
                `shouldBe` bbs [0xd8, 0x79, 0x9f, 0x01, 0xff]
        it "1-of-1 as Weighted [[1/1]]" $
            cborOf (Weighted [[Weight 1 1]])
                `shouldBe` bbs
                    [ 0xd8
                    , 0x7a
                    , 0x9f
                    , 0x9f
                    , 0x9f
                    , 0xd8
                    , 0x79
                    , 0x9f
                    , 0x01
                    , 0x01
                    , 0xff
                    , 0xff
                    , 0xff
                    , 0xff
                    ]

    -- ------------------------------------------------------
    -- Groups (A-008): a group takes one key position per member and counts its outer weight once
    -- ------------------------------------------------------
    describe "grouped weights" $ do
        let keys3 = [k1, k2, k3]
            groupThenKey = Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]]
        it "is well formed over the keys its members and weights take" $
            wellFormed keys3 groupThenKey `shouldBe` Right ()
        it "is refused over fewer keys than its width" $
            wellFormed [k1, k2] groupThenKey `shouldBe` Left PartitionMismatch
        it "is refused as a declaration when its members do not reach one" $
            nextDeclarationWellFormed keys3 (Weighted [[GroupWeight (1, 2) [(1, 4), (1, 4)], Weight 1 2]])
                `shouldBe` Left UnsatisfiableGroup
        it "is refused when it has no members" $
            wellFormed [k1] (Weighted [[GroupWeight (1, 1) [], Weight 1 1]]) `shouldBe` Left EmptyGroup
        it "counts the outer weight once when the signed members reach one" $ do
            evaluate groupThenKey 3 (IntSet.fromList [0, 1, 2]) `shouldBe` True
            evaluate groupThenKey 3 (IntSet.fromList [0, 2]) `shouldBe` False
            evaluate groupThenKey 3 (IntSet.fromList [2]) `shouldBe` False
        it "is written and read back as the Aiken group, constructor one" $ do
            let encoded = toBuiltinData groupThenKey
            fromBuiltinData encoded `shouldBe` Just groupThenKey
        it "is written as constructor one of the outer fraction and the member list" $
            toBuiltinData (GroupWeight (1, 2) [(1, 2), (3, 4)])
                `shouldBe` BuiltinData (Constr 1 [Constr 0 [I 1, I 2], List [Constr 0 [I 1, I 2], Constr 0 [I 3, I 4]]])

    -- ------------------------------------------------------
    -- toData / fromData roundtrip
    -- ------------------------------------------------------
    describe "toData/fromData roundtrip" $ do
        let roundtrips t =
                fromBuiltinData (toBuiltinData t) `shouldBe` Just t
        it "integer m-of-n" $ roundtrips (Unweighted 2)
        it "single-clause weighted" $
            roundtrips (Weighted [[Weight 1 2, Weight 1 2, Weight 1 2]])
        it "multi-clause weighted" $
            roundtrips (Weighted [[Weight 1 3, Weight 2 3], [Weight 1 1]])
        it "1-of-1 Unweighted" $ roundtrips (Unweighted 1)
        it "1-of-1 Weighted" $ roundtrips (Weighted [[Weight 1 1]])

    -- ------------------------------------------------------
    -- fromData rejects an ill-formed Weight and keeps an unreduced one as declared
    -- ------------------------------------------------------
    describe "fromData canonicality" $ do
        let decode :: Data -> Maybe Threshold
            decode = fromBuiltinData . BuiltinData
        it "accepts a reduced weight 1/2" $
            decode (Constr 1 [List [List [Constr 0 [I 1, I 2]]]])
                `shouldBe` Just (Weighted [[Weight 1 2]])
        it "keeps an unreduced weight 2/4 as declared" $
            decode (Constr 1 [List [List [Constr 0 [I 2, I 4]]]])
                `shouldBe` Just (Weighted [[Weight 2 4]])
        it "rejects an over-unity weight 3/2" $
            decode (Constr 1 [List [List [Constr 0 [I 3, I 2]]]])
                `shouldBe` Nothing
        it "accepts the canonical zero weight 0/1" $
            decode
                ( Constr
                    1
                    [List [List [Constr 0 [I 0, I 1], Constr 0 [I 1, I 1]]]]
                )
                `shouldBe` Just (Weighted [[Weight 0 1, Weight 1 1]])
        it "keeps a zero weight 0/2 as declared" $
            decode (Constr 1 [List [List [Constr 0 [I 0, I 2]]]])
                `shouldBe` Just (Weighted [[Weight 0 2]])

    -- ------------------------------------------------------
    -- Positional order sensitivity (security-significant)
    -- ------------------------------------------------------
    describe "positional order sensitivity" $ do
        it "reordering weights within a clause changes the bytes" $
            dataOf (Weighted [[Weight 1 3, Weight 2 3]])
                `shouldSatisfy` (/= dataOf (Weighted [[Weight 2 3, Weight 1 3]]))
        it "reordering clauses changes the bytes" $
            dataOf (Weighted [[Weight 1 3], [Weight 2 3]])
                `shouldSatisfy` (/= dataOf (Weighted [[Weight 2 3], [Weight 1 3]]))

    -- ------------------------------------------------------
    -- F18 well-formedness (rules 1-13)
    -- ------------------------------------------------------
    describe "wellFormed positives" $ do
        it "integer m-of-n well-formed" $
            wellFormed [k1, k2, k3] (Unweighted 2) `shouldBe` Right ()
        it "single-clause weighted well-formed" $
            wellFormed
                [k1, k2]
                (Weighted [[Weight 1 2, Weight 1 2]])
                `shouldBe` Right ()
        it "multi-clause weighted well-formed" $
            wellFormed
                [k1, k2]
                (Weighted [[Weight 1 1], [Weight 1 1]])
                `shouldBe` Right ()
        it "1-of-1 Unweighted well-formed" $
            wellFormed [k1] (Unweighted 1) `shouldBe` Right ()
        it "1-of-1 Weighted well-formed" $
            wellFormed [k1] (Weighted [[Weight 1 1]]) `shouldBe` Right ()
        it "zero weight in a satisfiable clause well-formed (KERI reserve)" $
            wellFormed [k1, k2] (Weighted [[Weight 0 1, Weight 1 1]])
                `shouldBe` Right ()
        it "keripy multi-clause vector [[1/2,1/2,1/2],[1,1]] well-formed" $
            -- WebOfTrust/keripy tests/core/test_weighted_threshold.py
            wellFormed
                [k1, k2, k3, k4, k5]
                ( Weighted
                    [ [Weight 1 2, Weight 1 2, Weight 1 2]
                    , [Weight 1 1, Weight 1 1]
                    ]
                )
                `shouldBe` Right ()

    describe "wellFormed F18 rejections" $ do
        it "rule 1: empty key set" $
            wellFormed [] (Unweighted 1) `shouldBe` Left EmptyKeys
        it "rule 2: duplicate key" $
            wellFormed [k1, k1] (Unweighted 1)
                `shouldBe` Left DuplicateKey
        it "rule 3: key not 32 bytes" $
            wellFormed [BS.replicate 31 0x01] (Unweighted 1)
                `shouldBe` Left KeyWidth
        it "rule 4: m > n" $
            wellFormed [k1, k2] (Unweighted 3)
                `shouldBe` Left UnweightedRange
        it "rule 4: m < 1" $
            wellFormed [k1] (Unweighted 0)
                `shouldBe` Left UnweightedRange
        it "rule 5: empty clause set" $
            wellFormed [k1] (Weighted [])
                `shouldBe` Left EmptyClause
        it "rule 5: empty clause" $
            wellFormed [k1] (Weighted [[]])
                `shouldBe` Left EmptyClause
        it "rule 6: partition does not cover keys" $
            wellFormed [k1, k2] (Weighted [[Weight 1 1]])
                `shouldBe` Left PartitionMismatch
        it "rule 7: non-positive denominator" $
            wellFormed [k1] (Weighted [[Weight 1 0]])
                `shouldBe` Left NonPositiveDen
        it "rule 8: negative numerator" $
            wellFormed [k1] (Weighted [[Weight (-1) 2]])
                `shouldBe` Left NegativeNum
        it "an all-zero clause is unsatisfiable (rule 12, not rule 8)" $
            wellFormed [k1] (Weighted [[Weight 0 1]])
                `shouldBe` Left UnsatisfiableClause
        it "rule 9: over-unity weight" $
            wellFormed [k1] (Weighted [[Weight 3 2]])
                `shouldBe` Left OverUnityWeight
        it "an unreduced rational is admitted" $
            wellFormed [k1, k2] (Weighted [[Weight 2 4, Weight 2 4]])
                `shouldBe` Right ()
        it "a denominator of 4294967296 is admitted" $
            wellFormed
                [k1, k2]
                ( Weighted
                    [
                        [ Weight 1 4294967296
                        , Weight 4294967295 4294967296
                        ]
                    ]
                )
                `shouldBe` Right ()
        it "a denominator above 4294967296 is admitted" $
            wellFormed
                [k1, k2]
                ( Weighted
                    [
                        [ Weight 1 4294967297
                        , Weight 4294967296 4294967297
                        ]
                    ]
                )
                `shouldBe` Right ()
        it "rule 12: unsatisfiable clause (sum < 1)" $
            wellFormed [k1] (Weighted [[Weight 1 2]])
                `shouldBe` Left UnsatisfiableClause
        it "rule 13: a nested weighted-list weight shape is rejected" $
            let nested =
                    Constr
                        1
                        [ List
                            [ List
                                [ Constr
                                    0
                                    [ -- a nested weighted list where an
                                      -- exact rational numerator is required
                                      Constr
                                        1
                                        [List [List [Constr 0 [I 1, I 2]]]]
                                    , I 2
                                    ]
                                ]
                            ]
                        ]
             in ( fromBuiltinData (BuiltinData nested) ::
                    Maybe Threshold
                )
                    `shouldBe` Nothing

    -- Rule 13 (no nested weighted list) is enforced structurally by the
    -- typed API ('Weight' holds two 'Integer's, so a nested weighted
    -- threshold is unrepresentable) AND at the decode boundary: a nested
    -- weighted-list 'Data' shape fails 'fromData' (asserted above).

    -- ------------------------------------------------------
    -- evaluate
    -- ------------------------------------------------------
    describe "evaluate Unweighted" $ do
        it "2-of-3 satisfied by two signers" $
            evaluate (Unweighted 2) 3 (IntSet.fromList [0, 1])
                `shouldBe` True
        it "2-of-3 unsatisfied by one signer" $
            evaluate (Unweighted 2) 3 (IntSet.fromList [0])
                `shouldBe` False
        it "ignores out-of-range signer positions" $
            evaluate (Unweighted 2) 3 (IntSet.fromList [0, 7])
                `shouldBe` False

    describe "evaluate Weighted" $ do
        let half3 = Weighted [[Weight 1 2, Weight 1 2, Weight 1 2]]
        it "single clause: two halves reach 1" $
            evaluate half3 3 (IntSet.fromList [0, 1]) `shouldBe` True
        it "single clause: one half is short of 1" $
            evaluate half3 3 (IntSet.fromList [0]) `shouldBe` False
        let andClauses = Weighted [[Weight 1 1], [Weight 1 1]]
        it "multi-clause is ANDed: both clauses satisfied" $
            evaluate andClauses 2 (IntSet.fromList [0, 1])
                `shouldBe` True
        it "multi-clause is ANDed: one clause unsatisfied fails" $
            evaluate andClauses 2 (IntSet.fromList [0]) `shouldBe` False
        it "order-independent within a clause (sum is commutative)" $
            evaluate half3 3 (IntSet.fromList [2, 0])
                `shouldBe` evaluate half3 3 (IntSet.fromList [0, 2])
        let reserve = Weighted [[Weight 0 1, Weight 1 1]]
        it "a zero-weight signer contributes nothing" $
            evaluate reserve 2 (IntSet.fromList [0]) `shouldBe` False
        it "a full-weight signer satisfies despite a zero-weight peer" $
            evaluate reserve 2 (IntSet.fromList [1]) `shouldBe` True
        let keripyMc =
                Weighted
                    [ [Weight 1 2, Weight 1 2, Weight 1 2]
                    , [Weight 1 1, Weight 1 1]
                    ]
        it "keripy multi-clause vector: both clauses reached" $
            -- clause 0 needs two of three halves; clause 1 needs both ones
            evaluate keripyMc 5 (IntSet.fromList [0, 2, 3, 4])
                `shouldBe` True
        it "keripy multi-clause vector: unsigned second clause fails" $
            evaluate keripyMc 5 (IntSet.fromList [0, 1, 2])
                `shouldBe` False

    -- ------------------------------------------------------
    -- 1-of-1 degenerate equivalence
    -- ------------------------------------------------------
    describe "1-of-1 degenerate equivalence" $ do
        it "Unweighted 1 and Weighted [[1/1]] evaluate identically" $
            evaluate (Unweighted 1) 1 (IntSet.fromList [0])
                `shouldBe` evaluate
                    (Weighted [[Weight 1 1]])
                    1
                    (IntSet.fromList [0])
        it "both are well-formed over a single key" $
            ( wellFormed [k1] (Unweighted 1) == Right ()
                && wellFormed [k1] (Weighted [[Weight 1 1]]) == Right ()
            )
                `shouldSatisfy` id
        it "an unsatisfiable Unweighted 2-of-1 is rejected (not id)" $
            wellFormed [k1] (Unweighted 2) `shouldSatisfy` isLeft

    -- ------------------------------------------------------
    -- Nested weights: a group of keys; the flat encoding is unchanged
    -- ------------------------------------------------------
    describe "nested weights" $ do
        let half = Constr 0 [I 1, I 2]
            -- the first two keys share a group of outer weight 1/2 and two members of 1/2; the third key weighs 1/2
            nested = Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]]
            flat = Weighted [[Weight 1 2, Weight 1 2]]
            keys3 = [k1, k2, k3]
            signedBy = IntSet.fromList
        describe "the wire" $ do
            it "keeps the flat encoding: Constr 1 [List [List [Constr 0 [I 1, I 2], Constr 0 [I 1, I 2]]]]" $
                dataOf flat `shouldBe` Constr 1 [List [List [half, half]]]
            it "encodes the group as Constr 1 [outer fraction, List member fractions]" $
                dataOf nested
                    `shouldBe` Constr 1 [List [List [Constr 1 [half, List [half, half]], half]]]
            it "decodes the interface's nested example back to the same threshold" $
                fromBuiltinData (toBuiltinData nested) `shouldBe` Just nested
            it "admits a member fraction that is not reduced (A-013: the weight is kept as signed)" $
                fromBuiltinData (BuiltinData (Constr 1 [List [List [Constr 1 [half, List [Constr 0 [I 2, I 4], half]]]]]))
                    `shouldBe` Just (Weighted [[GroupWeight (1, 2) [(2, 4), (1, 2)]]])
            it "refuses a group nested inside a group: nesting ends at the members' fractions" $
                fromBuiltinData (BuiltinData (Constr 1 [List [List [Constr 1 [half, List [Constr 1 [half, List [half]], half]]]]]))
                    `shouldBe` (Nothing :: Maybe Threshold)
        describe "the three-key example" $ do
            it "is satisfied by the signers {0,1,2}" $
                evaluate nested 3 (signedBy [0, 1, 2]) `shouldBe` True
            it "is not satisfied by the signers {0,2}: the group's members reach one half and the clause one half" $
                evaluate nested 3 (signedBy [0, 2]) `shouldBe` False
            it "is not satisfied by {0,1}: the group counts its outer half once" $
                evaluate nested 3 (signedBy [0, 1]) `shouldBe` False
            it "is not satisfied by {1,2}" $
                evaluate nested 3 (signedBy [1, 2]) `shouldBe` False
            it "is not satisfied by the third key alone" $
                evaluate nested 3 (signedBy [2]) `shouldBe` False
            it "spans three key positions, one for each member and one for the key" $ do
                wellFormed keys3 nested `shouldBe` Right ()
                wellFormed [k1, k2] nested `shouldBe` Left PartitionMismatch
            it "the flat rule of the same weights is satisfied by {0,1} where the group is not: the outer weight is earned by the group" $ do
                evaluate flat 2 (signedBy [0, 1]) `shouldBe` True
                evaluate nested 3 (signedBy [0, 1]) `shouldBe` False
        describe "the key positions of a group" $ do
            let groupSecond = Weighted [[Weight 1 2, GroupWeight (1, 2) [(1, 2), (1, 2)]]]
            it "the key before a group takes its own position and the members the two after" $ do
                evaluate groupSecond 3 (signedBy [0, 1, 2]) `shouldBe` True
                evaluate groupSecond 3 (signedBy [1, 2]) `shouldBe` False
                evaluate groupSecond 3 (signedBy [0, 1]) `shouldBe` False
                evaluate groupSecond 3 (signedBy [0, 2]) `shouldBe` False
        describe "the signed spelling" $ do
            let spelled = "[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/2\"]" :: ByteString
            it "reads the group object as the interface's nested threshold" $
                parseThresholdSpelling spelled `shouldBe` Right nested
            it "re-spells the nested threshold with the bytes it was read from" $
                respellThreshold nested `shouldBe` spelled
            it "reads keripy's own nested case, the group second, and re-spells it" $ do
                let keripy = "[\"1/2\",{\"1/2\":[\"1/2\",\"1/2\"]}]" :: ByteString
                parseThresholdSpelling keripy `shouldBe` Right (Weighted [[Weight 1 2, GroupWeight (1, 2) [(1, 2), (1, 2)]]])
                respellThreshold <$> parseThresholdSpelling keripy `shouldBe` Right keripy
            it "reads the members of a group in key order, whatever their weights" $ do
                let ordered = "[{\"1/2\":[\"1/3\",\"2/3\"]},\"1/2\"]" :: ByteString
                parseThresholdSpelling ordered `shouldBe` Right (Weighted [[GroupWeight (1, 2) [(1, 3), (2, 3)], Weight 1 2]])
                respellThreshold <$> parseThresholdSpelling ordered `shouldBe` Right ordered
            it "reads a group within several clauses" $ do
                let several = "[[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/2\"],[\"1\"]]" :: ByteString
                parseThresholdSpelling several `shouldBe` Right (Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2], [Weight 1 1]])
                respellThreshold <$> parseThresholdSpelling several `shouldBe` Right several
            it "keeps the flat spellings byte for byte" $
                mapM_
                    (\flatBytes -> respellThreshold <$> parseThresholdSpelling flatBytes `shouldBe` Right flatBytes)
                    ["[\"1/2\",\"1/4\",\"1/4\"]", "[[\"1/2\",\"1/2\"],[\"1\"]]", "[\"1\"]"]
            it "refuses a group with two outer fractions" $
                parseThresholdSpelling "[{\"1/2\":[\"1/2\"],\"1/3\":[\"1/2\"]}]" `shouldSatisfy` isLeft
            it "refuses a group whose members are not an array" $
                parseThresholdSpelling "[{\"1/2\":\"1/2\"}]" `shouldSatisfy` isLeft
            it "refuses a group inside a group" $
                parseThresholdSpelling "[{\"1/2\":[{\"1/2\":[\"1/2\"]}]}]" `shouldSatisfy` isLeft
            it "refuses a group left open" $
                parseThresholdSpelling "[{\"1/2\":[\"1/2\",\"1/2\"]]" `shouldSatisfy` isLeft

    -- ------------------------------------------------------
    -- Declaring a rule with a group: every group must be able to earn its outer weight (the model's fitsNextKeys)
    -- ------------------------------------------------------
    describe "declaring a group" $ do
        let three = [k1, k2, k3]
            two = [k1, k2]
            -- keripy's control "D next inner below one": ["1",{"1/2":["1/3","1/3"]}], refused although the flat weight is one
            innerBelowOne = Weighted [[Weight 1 1, GroupWeight (1, 2) [(1, 3), (1, 3)]]]
            -- the model's control "underweight nested members"
            underweight = Weighted [[Weight 1 1, GroupWeight (1, 1) [(1, 2)]]]
            -- an empty group, whose outer weight no member can earn, though the flat weight reaches one
            emptyGroup = Weighted [[Weight 1 1, GroupWeight (1, 2) []]]
            -- the adjacent valid declarations: keripy's admitted ["1/2",{"1/2":["1/2","1/2"]}] and the model's control
            admitted = Weighted [[Weight 1 2, GroupWeight (1, 2) [(1, 2), (1, 2)]]]
            modelValid = Weighted [[GroupWeight (1, 1) [(1, 2), (1, 2)]]]
            -- the reasons are read from their rendering, so that the receipt of a run before the repair is a behavioral failure
            refusedBecause result why = either show (const "accepted") result `shouldContain` why
            keyStateOf nextKeys nextRule =
                KeyStateView
                    { cdCesrAid = BS.replicate 32 0xaa
                    , cdCurKeys = [k1]
                    , cdCurThreshold = Unweighted 1
                    , cdNextKeys = nextKeys
                    , cdNextThreshold = nextRule
                    , cdWitnesses = []
                    , cdToad = 0
                    , cdSeq = 0
                    , cdNativeSn = 0
                    }
        describe "the predicate" $ do
            it "refuses a group whose members total below one when a flat weight already reaches the clause" $
                fitsNextKeys 3 innerBelowOne `refusedBecause` "UnsatisfiableGroup"
            it "refuses the model's control: underweight nested members" $
                fitsNextKeys 2 underweight `refusedBecause` "UnsatisfiableGroup"
            it "refuses an empty group, which can never earn its outer weight" $
                fitsNextKeys 2 emptyGroup `refusedBecause` "EmptyGroup"
            it "accepts keripy's admitted nested declaration and the model's valid one" $ do
                fitsNextKeys 3 admitted `shouldBe` Right ()
                fitsNextKeys 2 modelValid `shouldBe` Right ()
            it "refuses the same through the future declaration and the next declaration of an inception" $ do
                futureWellFormed three innerBelowOne `refusedBecause` "UnsatisfiableGroup"
                nextDeclarationWellFormed three innerBelowOne `refusedBecause` "UnsatisfiableGroup"
                nextDeclarationWellFormed two emptyGroup `refusedBecause` "EmptyGroup"
                futureWellFormed three admitted `shouldBe` Right ()
                nextDeclarationWellFormed three admitted `shouldBe` Right ()
        describe "the key state a rotation writes, and the declaration an inception makes" $ do
            it "refuses the rotation's successor whose next rule has a group below one" $
                keyStateWellFormed (keyStateOf three innerBelowOne) `refusedBecause` "UnsatisfiableGroup"
            it "refuses the rotation's successor whose next rule has an empty group" $
                keyStateWellFormed (keyStateOf [k1] emptyGroup) `refusedBecause` "EmptyGroup"
            it "accepts the rotation's successor under the adjacent valid next rules" $ do
                keyStateWellFormed (keyStateOf three admitted) `shouldBe` Right ()
                keyStateWellFormed (keyStateOf two modelValid) `shouldBe` Right ()
            it "refuses an inception whose next rule has a group below one or empty" $ do
                keyStateInceptionWellFormed (keyStateOf three innerBelowOne) `refusedBecause` "UnsatisfiableGroup"
                keyStateInceptionWellFormed (keyStateOf two emptyGroup) `refusedBecause` "EmptyGroup"
                validateInceptionDatum Icp (keyStateOf three innerBelowOne) `refusedBecause` "UnsatisfiableGroup"
            it "accepts an inception under the adjacent valid next rules" $ do
                keyStateInceptionWellFormed (keyStateOf three admitted) `shouldBe` Right ()
                validateInceptionDatum Icp (keyStateOf two modelValid) `shouldBe` Right ()
        describe "what stays as it was" $ do
            it "a current rule with a group below one, met by a flat weight, is refused as the declared next rule is (A-017: keripy asks both)" $ do
                wellFormed three innerBelowOne `refusedBecause` "UnsatisfiableGroup"
                nextDeclarationWellFormed three innerBelowOne `refusedBecause` "UnsatisfiableGroup"
            it "no signing set satisfies a rule whose group cannot earn its outer weight, beside an independently sufficient key" $ do
                let unearnable = Weighted [[GroupWeight (1, 1) [(1, 2)], Weight 1 1]]
                satisfied unearnable 2 (IntSet.fromList [1]) `shouldBe` False
                satisfied (Weighted [[GroupWeight (1, 1) [(1, 2), (1, 2)], Weight 1 1]]) 3 (IntSet.fromList [2]) `shouldBe` True
            it "admission is asked without signers, and authorization is a separate step over an admitted rule" $ do
                let unearnable = Weighted [[GroupWeight (1, 1) [(1, 2)], Weight 1 1]]
                    outerUnderOne = Weighted [[GroupWeight (1, 4) [(1, 1)]]]
                    admittedRule = Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]]
                Th.admitted unearnable `shouldBe` False
                Th.admitted outerUnderOne `shouldBe` False
                satisfied outerUnderOne 1 (IntSet.fromList [0]) `shouldBe` False
                Th.admitted admittedRule `shouldBe` True
                satisfied admittedRule 3 (IntSet.fromList [2]) `shouldBe` False
                satisfied admittedRule 3 (IntSet.fromList [0, 1, 2]) `shouldBe` True
            it "the members of every group are totalled before the clause: a clause under one beside a group under one names the group" $ do
                let both = Weighted [[GroupWeight (1, 4) [(1, 4)], Weight 1 4]]
                fitsNextKeys 2 both `shouldBe` Left UnsatisfiableGroup
                wellFormed [k1, k2] both `shouldBe` Left UnsatisfiableGroup
            it "a current rule with an empty group has no position to sign and is refused" $
                wellFormed [k1] (Weighted [[Weight 1 1, GroupWeight (1, 2) []]]) `refusedBecause` "EmptyGroup"
            it "the flat declarations keep their verdicts" $ do
                fitsNextKeys 2 (Weighted [[Weight 1 2, Weight 1 2]]) `shouldBe` Right ()
                fitsNextKeys 2 (Weighted [[Weight 1 4, Weight 1 2]]) `shouldBe` Left UnsatisfiableClause

    -- ------------------------------------------------------
    -- The signing rule of the model (Duplicity.Threshold.satisfied): a declared rule may be admissible and never authorise
    -- ------------------------------------------------------
    describe "satisfied is the signing rule of the model" $ do
        let signed = IntSet.fromList
        it "a numeric zero authorises nothing, though the evaluation alone meets it" $ do
            evaluate (Unweighted 0) 3 (signed [0, 1, 2]) `shouldBe` True
            satisfied (Unweighted 0) 3 (signed [0, 1, 2]) `shouldBe` False
        it "a count above the commitments authorises nothing" $
            satisfied (Unweighted 4) 3 (signed [0, 1, 2]) `shouldBe` False
        it "a positive count met by the signers authorises, one short does not" $ do
            satisfied (Unweighted 2) 3 (signed [0, 2]) `shouldBe` True
            satisfied (Unweighted 2) 3 (signed [1]) `shouldBe` False
        it "a weighted rule that spans fewer positions than there are commitments authorises nothing, though the evaluation meets it" $ do
            evaluate (Weighted [[Weight 1 2, Weight 1 2]]) 3 (signed [0, 1]) `shouldBe` True
            satisfied (Weighted [[Weight 1 2, Weight 1 2]]) 3 (signed [0, 1]) `shouldBe` False
            satisfied (Weighted [[Weight 1 1]]) 3 (signed [0, 1, 2]) `shouldBe` False
        it "a weighted rule that spans the commitments authorises exactly when its clauses are met" $ do
            satisfied (Weighted [[Weight 1 2, Weight 1 2, Weight 1 2]]) 3 (signed [0, 2]) `shouldBe` True
            satisfied (Weighted [[Weight 1 2, Weight 1 2, Weight 1 2]]) 3 (signed [1]) `shouldBe` False
            satisfied (Weighted [[Weight 1 1], [Weight 1 2, Weight 1 2]]) 3 (signed [0, 1, 2]) `shouldBe` True
            satisfied (Weighted [[Weight 1 1], [Weight 1 2, Weight 1 2]]) 3 (signed [0, 1]) `shouldBe` False
        it "keeps the nested example: {0,1,2} authorise, {0,2} do not" $ do
            let nested = Weighted [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]]
            satisfied nested 3 (signed [0, 1, 2]) `shouldBe` True
            satisfied nested 3 (signed [0, 2]) `shouldBe` False
        it "refuses a rule with no clause, an empty clause, an empty group or a weight with no denominator" $ do
            satisfied (Weighted []) 0 (signed []) `shouldBe` False
            satisfied (Weighted [[]]) 0 (signed []) `shouldBe` False
            satisfied (Weighted [[Weight 1 1, GroupWeight (1, 1) []]]) 1 (signed [0]) `shouldBe` False
            satisfied (Weighted [[Weight 1 0]]) 1 (signed [0]) `shouldBe` False
