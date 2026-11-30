{- |
Module      : Cardano.KERI.AID.Checkpoint.Threshold
Description : Frozen KERI @kt@\/@nt@ threshold wire codec (F18), #68

The KERI current\/next signing threshold as a frozen wire type with a
canonical Plutus 'Data' encoding, the F18 well-formedness predicate, and a
deterministic 'evaluate'. This is a validator-free schema-support layer: no
transaction context, no datum, no message types (those are later slices).

The constructor indices and field order are protocol surface (spec #68) and
are mirrored byte-for-byte by the Aiken encoder; they change only by minting
a new version tag.

@
Threshold                       -- PlutusData sum:
  = Unweighted Integer          --   Constr 0, fields [I m]
  | Weighted   [[Weight]]       --   Constr 1, fields [List of clauses]
Weight = Weight Integer Integer --   Constr 0, fields [I num, I den]
@

'toData'\/'fromData' use the deterministic Plutus 'Data' encoding (Constr
tags, 'I', definite lists). Order is positional and security-significant:
reordering weights within a clause or reordering clauses changes the bytes,
hence the commitment and the authority. 'fromData' rejects a non-canonical
'Weight' (a negative or over-unity numerator, a non-positive denominator) rather than normalizing it; an unreduced
weight and a denominator of any size are admitted, as the model admits them.
-}
module Cardano.KERI.AID.Checkpoint.Threshold (
    -- * Types
    Threshold (..),
    Weight (..),
    ThresholdError (..),

    -- * Frozen V1 constant

    -- * F18 well-formedness and evaluation
    wellFormed,
    nextDeclarationWellFormed,
    spans,
    largestDenominatorDigits,
    evaluate,
) where

import Control.Monad (
    unless,
    when,
 )
import Data.ByteString (
    ByteString,
 )
import Data.ByteString qualified as BS
import Data.IntSet (
    IntSet,
 )
import Data.IntSet qualified as IntSet
import Data.List (
    nub,
 )
import Data.Ratio (
    (%),
 )
import PlutusCore.Data (
    Data (..),
 )
import PlutusTx.Builtins.Internal (
    BuiltinData (..),
 )
import PlutusTx.IsData.Class (
    FromData (..),
    ToData (..),
 )

-- ---------------------------------------------------------
-- Types
-- ---------------------------------------------------------

{- | A KERI signing threshold (@kt@\/@nt@): either an integer @m@-of-@n@ or a
fractionally weighted multi-clause threshold. Clauses partition the key list
positionally and are logically ANDed.
-}
data Threshold
    = -- | Integer @m@-of-@n@ (Constr 0). All keys carry implicit weight 1.
      Unweighted !Integer
    | -- | Fractionally weighted; clauses partition @cur_keys@ (Constr 1).
      Weighted ![[Weight]]
    deriving stock (Show, Eq)

{- | An exact rational weight @num\/den@ (@den > 0@, @num >= 0@, @num <= den@), as the event declares it: an unreduced
weight and a denominator of any size are admitted. Zero weights are legal KERI (the reserve\/custodial-rotation
pattern).
-}
data Weight
    = Weight !Integer !Integer
    | {- | A group (A-008): the outer weight, and the member fractions in key order. A group occupies one key position per member and
      contributes its outer weight once, when the weights of its signed members total at least one.
      -}
      Group !(Integer, Integer) ![(Integer, Integer)]
    deriving stock (Show, Eq)

-- | A specific F18 well-formedness rejection reason.
data ThresholdError
    = -- | Rule 1: empty key set.
      EmptyKeys
    | -- | Rule 2: duplicate 'KeyDigest'.
      DuplicateKey
    | -- | Rule 3: a key digest is not exactly 32 bytes.
      KeyWidth
    | -- | Rule 4: @Unweighted m@ with @m < 1@ or @m > n@.
      UnweightedRange
    | -- | Rule 5: empty clause set or an empty clause.
      EmptyClause
    | -- | Rule 6: clause lengths do not partition the key list.
      PartitionMismatch
    | -- | Rule 7: a weight has @den <= 0@.
      NonPositiveDen
    | -- | Rule 8: a weight has @num < 0@ (negative weight).
      NegativeNum
    | -- | Rule 9: a weight has @num > den@ (over unity).
      OverUnityWeight
    | -- | Rule 12: a clause's weights sum to @< 1@ (unsatisfiable).
      UnsatisfiableClause
    | -- | A declaration of next commitments has more weights than commitments.
      DeclarationWidth
    deriving stock (Show, Eq)

-- ---------------------------------------------------------
-- PlutusData codec
-- ---------------------------------------------------------

-- | @Weight num den@ -> @Constr 0 [I num, I den]@.
instance ToData Weight where
    toBuiltinData (Weight num den) =
        BuiltinData (Constr 0 [I num, I den])
    toBuiltinData (Group outer members) =
        BuiltinData (Constr 1 [fractionData outer, List (map fractionData members)])
      where
        fractionData (num, den) = Constr 0 [I num, I den]

-- | Rejects an ill-formed weight (F18 rules 7-9).
instance FromData Weight where
    fromBuiltinData (BuiltinData (Constr 0 [I num, I den]))
        | canonicalWeight num den = Just (Weight num den)
    fromBuiltinData (BuiltinData (Constr 1 [Constr 0 [I on, I od], List members]))
        | canonicalWeight on od
        , Just ms <- traverse member members =
            Just (Group (on, od) ms)
      where
        member (Constr 0 [I num, I den]) | canonicalWeight num den = Just (num, den)
        member _ = Nothing
    fromBuiltinData _ = Nothing

-- | @Unweighted m@ -> @Constr 0 [I m]@; @Weighted@ -> @Constr 1 [List ...]@.
instance ToData Threshold where
    toBuiltinData (Unweighted m) =
        BuiltinData (Constr 0 [I m])
    toBuiltinData (Weighted clauses) =
        BuiltinData (Constr 1 [List (map clauseToData clauses)])
      where
        clauseToData c = List (map (unBuiltin . toBuiltinData) c)

instance FromData Threshold where
    fromBuiltinData (BuiltinData d) = case d of
        Constr 0 [I m] -> Just (Unweighted m)
        Constr 1 [List clauses] ->
            Weighted <$> traverse clauseFromData clauses
        _ -> Nothing
      where
        clauseFromData (List ws) =
            traverse (fromBuiltinData . BuiltinData) ws
        clauseFromData _ = Nothing

-- | Is @num\/den@ a weight in @[0, 1]@ (F18 rules 7-9)?
canonicalWeight :: Integer -> Integer -> Bool
canonicalWeight num den =
    den > 0 && num >= 0 && num <= den

unBuiltin :: BuiltinData -> Data
unBuiltin (BuiltinData d) = d

-- ---------------------------------------------------------
-- F18 well-formedness (rules 1-13)
-- ---------------------------------------------------------

{- | The F18 well-formedness predicate over a positional
@(cur_keys, threshold)@ pair. Total and deterministic; each rejection maps to
a specific 'ThresholdError'. Rule 13 (no nested weighted list) is enforced
structurally by the 'Weight' type and needs no runtime check.
-}
wellFormed :: [ByteString] -> Threshold -> Either ThresholdError ()
wellFormed keys th = do
    -- Rule 1: non-empty key set.
    when (null keys) (Left EmptyKeys)
    -- Rule 3: every key digest is exactly 32 bytes.
    unless (all ((== 32) . BS.length) keys) (Left KeyWidth)
    -- Rule 2: no duplicate key.
    when (length (nub keys) /= length keys) (Left DuplicateKey)
    case th of
        Unweighted m ->
            -- Rule 4: 1 <= m <= n.
            unless (1 <= m && m <= n) (Left UnweightedRange)
        Weighted clauses -> do
            -- Rule 5: clauses non-empty; each clause non-empty.
            when (null clauses || any null clauses) (Left EmptyClause)
            -- Rule 6: clause widths partition the keys exactly once (a group is as wide as its members).
            unless
                (sum (map clauseWidth clauses) == length keys)
                (Left PartitionMismatch)
            -- Rules 7-9: each weight lies in [0, 1] with a positive denominator.
            mapM_ checkWeight (concat clauses)
            -- Rule 12: each clause is satisfiable (sum of weights >= 1).
            mapM_ checkClauseSum clauses
  where
    n = fromIntegral (length keys) :: Integer

    checkClauseSum = checkClauseSumIn

checkWeight :: Weight -> Either ThresholdError ()
checkWeight (Weight num den) = checkFraction (num, den)
checkWeight (Group outer members) = do
    when (null members) (Left EmptyClause)
    mapM_ checkFraction (outer : members)

checkFraction :: (Integer, Integer) -> Either ThresholdError ()
checkFraction (num, den) = do
    when (den <= 0) (Left NonPositiveDen)
    when (num < 0) (Left NegativeNum)
    when (num > den) (Left OverUnityWeight)

-- | The key positions a weight takes: one, or one for each member of a group.
weightWidth :: Weight -> Int
weightWidth Weight{} = 1
weightWidth (Group _ members) = length members

clauseWidth :: [Weight] -> Int
clauseWidth = sum . map weightWidth

-- | The weight a clause counts on its own, and for a group the members' total it needs.
outerOf :: Weight -> (Integer, Integer)
outerOf (Weight num den) = (num, den)
outerOf (Group outer _) = outer

totalAtLeastOne :: [(Integer, Integer)] -> Bool
totalAtLeastOne fractions = sum [num % den | (num, den) <- fractions] >= 1

checkClauseSumIn :: [Weight] -> Either ThresholdError ()
checkClauseSumIn c =
    unless
        (totalAtLeastOne (map outerOf c) && and [totalAtLeastOne members | Group _ members <- c])
        (Left UnsatisfiableClause)

{- | The declaration of next commitments an inception makes: the commitments are non-empty, 32 bytes each and distinct,
and the threshold is a numeric one within them or weighted clauses that are each non-empty, whose weights number at
most the commitments (the clauses need not partition them), whose individual weights have a positive denominator
and lie between zero and one, in any spelling, and whose every clause totals at least one. Every
other key state is checked by 'wellFormed'.
-}
nextDeclarationWellFormed :: [ByteString] -> Threshold -> Either ThresholdError ()
nextDeclarationWellFormed keys th = case th of
    Weighted clauses -> do
        wellFormed keys (Unweighted 1)
        when (null clauses || any null clauses) (Left EmptyClause)
        when (sum (map clauseWidth clauses) > length keys) (Left DeclarationWidth)
        mapM_ checkWeight (concat clauses)
        mapM_ checkClauseSumIn clauses
    _ -> wellFormed keys th

-- | The decimal digits of the longest denominator a threshold spells: a count has none.
largestDenominatorDigits :: Threshold -> Int
largestDenominatorDigits (Unweighted _) = 0
largestDenominatorDigits (Weighted clauses) = maximum (0 : concatMap (map weightDigits) clauses)
  where
    weightDigits (Weight _ den) = digits den
    weightDigits (Group outer members) = maximum (map (digits . snd) (outer : members))
    digits = length . show

{- | Whether a declared threshold can authorize over @n@ commitments: a numeric threshold always can, a weighted one
only when its weights number exactly @n@ (the model's member width).
-}
spans :: Threshold -> Int -> Bool
spans th n = case th of
    Unweighted _ -> True
    Weighted clauses -> sum (map clauseWidth clauses) == n

-- ---------------------------------------------------------
-- Evaluation
-- ---------------------------------------------------------

{- | Evaluate a threshold against @n@ (the key count) and the set of
positions whose signature verified. 'Unweighted' is satisfied when at least
@m@ valid positions signed; 'Weighted' is the AND over clauses, each clause
satisfied when the exact rational sum of its signed weights is @>= 1@.
Deterministic and order-independent within a clause.
-}
evaluate :: Threshold -> Int -> IntSet -> Bool
evaluate th n signers0 =
    case th of
        Unweighted m ->
            fromIntegral (IntSet.size signers) >= m
        Weighted clauses ->
            go 0 clauses
  where
    signers = IntSet.filter (\i -> i >= 0 && i < n) signers0

    go _ [] = True
    go off (c : cs) =
        clauseTotal >= 1 && go (off + clauseWidth c) cs
      where
        -- each weight counts at the positions it takes: a group's members decide whether its outer weight counts
        clauseTotal = sum (weightsFrom off c)
        weightsFrom _ [] = []
        weightsFrom p (Weight num den : ws) =
            [num % den | p `IntSet.member` signers] <> weightsFrom (p + 1) ws
        weightsFrom p (Group (on, od) members : ws) =
            [ on % od
            | sum [num % den | (q, (num, den)) <- zip [p ..] members, q `IntSet.member` signers] >= 1
            ]
                <> weightsFrom (p + length members) ws
