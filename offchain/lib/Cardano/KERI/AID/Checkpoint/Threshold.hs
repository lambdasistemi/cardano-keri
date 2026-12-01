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
    largestDenominatorDigits,

    -- * F18 well-formedness and evaluation
    wellFormed,
    futureWellFormed,
    fitsNextKeys,
    parseThresholdSpelling,
    futureThresholdFromData,
    nextDeclarationWellFormed,
    groupsCanEarn,
    spans,
    satisfied,
    admitted,
    evaluate,
) where

import Control.Monad (
    forM_,
    unless,
    when,
 )
import Data.ByteString (
    ByteString,
 )
import Data.ByteString qualified as BS
import Data.Either (isRight)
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

{- | An exact rational weight @num\/den@ in reduced canonical form
(@den > 0@, @num >= 0@, @num <= den@, @gcd num den == 1@). Zero weights are
legal KERI (the reserve\/custodial-rotation pattern); the gcd rule makes
@0\/1@ the unique canonical zero spelling.
-}
data Weight
    = -- | A key's weight: one fraction (Constr 0 [I num, I den]).
      Weight !Integer !Integer
    | {- | A group of keys: the outer fraction, which counts once when the signed members' fractions sum to at
      least one, and the members' fractions in key order, one key position each (Constr 1 [outer, List members]).
      A member is a fraction: nesting ends at this level.
      -}
      GroupWeight !(Integer, Integer) ![(Integer, Integer)]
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
    | -- | A group has no members: no position can earn its outer weight.
      EmptyGroup
    | -- | A group's members total less than one: the group can never earn its outer weight (the model's fitsNextKeys).
      UnsatisfiableGroup
    deriving stock (Show, Eq)

-- ---------------------------------------------------------
-- PlutusData codec
-- ---------------------------------------------------------

-- | @Weight num den@ -> @Constr 0 [I num, I den]@; a group -> @Constr 1 [outer, List members]@.
instance ToData Weight where
    toBuiltinData (Weight num den) =
        BuiltinData (Constr 0 [I num, I den])
    toBuiltinData (GroupWeight outer members) =
        BuiltinData (Constr 1 [fraction outer, List (map fraction members)])
      where
        fraction (num, den) = Constr 0 [I num, I den]

-- | Rejects a weight outside @[0, 1]@ or with a non-positive denominator (F18 rules 7-9); an unreduced weight is read as signed.
instance FromData Weight where
    fromBuiltinData (BuiltinData (Constr 0 [I num, I den]))
        | canonicalWeight num den = Just (Weight num den)
    fromBuiltinData (BuiltinData (Constr 1 [outerData, List memberData])) = do
        outer <- fraction outerData
        members <- traverse fraction memberData
        Just (GroupWeight outer members)
      where
        fraction (Constr 0 [I num, I den]) | canonicalWeight num den = Just (num, den)
        fraction _ = Nothing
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

{- | The inception rule for the future (next) pair, as the model states it (draft #600,
@fitsNextKeys@): the declared width is bounded by the signed commitments, every weight is at
most one with a positive denominator, and every clause reaches one by the rational sum of its
weights. Reduced form, the denominator bound and an exact cover of the commitments belong to
F18, the rule of the signing threshold, and are not asked of the future. A numeric zero is valid
with any number of commitments, none included. The commitments are distinct and 32 bytes wide.
The positive current signing quorum is 'wellFormed', which this does not replace.
-}
futureWellFormed :: [ByteString] -> Threshold -> Either ThresholdError ()
futureWellFormed keys th = do
    unless (all ((== 32) . BS.length) keys) (Left KeyWidth)
    when (length (nub keys) /= length keys) (Left DuplicateKey)
    fitsNextKeys (length keys) th

{- | A declaration of the future against the number of signed commitments: the rule of the
model, on rational values.
-}
fitsNextKeys :: Int -> Threshold -> Either ThresholdError ()
fitsNextKeys count = \case
    Unweighted m
        | m < 0 || m > fromIntegral count -> Left UnweightedRange
        | otherwise -> Right ()
    Weighted clauses -> do
        when (null clauses || any null clauses) (Left EmptyClause)
        mapM_ weightInUnit (concat clauses)
        unless (sum (map clauseWidth clauses) <= count) (Left PartitionMismatch)
        mapM_ (\clause -> mapM_ groupCanEarn clause >> clauseTotal clause) clauses
  where
    weightInUnit = weightShape
    clauseTotal clause =
        unless (sum (map weightFullValue clause) >= 1) (Left UnsatisfiableClause)

{- | A future (next) threshold as the datum carries it: the weights keep the numerator and
denominator they were signed with. A weight is a pair with a positive denominator and a numerator
between zero and the denominator; lowest terms are not asked (a signed 2/4 is the pair (2,4)). The
current signing threshold is read with the frozen codec, which asks for lowest terms.
-}
futureThresholdFromData :: BuiltinData -> Maybe Threshold
futureThresholdFromData (BuiltinData d) = case d of
    Constr 0 [I m] -> Just (Unweighted m)
    Constr 1 [List clauses] -> Weighted <$> traverse clause clauses
    _ -> Nothing
  where
    clause (List weights) = traverse weight weights
    clause _ = Nothing
    weight (Constr 0 [I num, I den])
        | den > 0 && num >= 0 && num <= den = Just (Weight num den)
    weight (Constr 1 [outerData, List memberData]) = do
        outer <- fraction outerData
        members <- traverse fraction memberData
        Just (GroupWeight outer members)
    weight _ = Nothing
    fraction (Constr 0 [I num, I den]) | den > 0 && num >= 0 && num <= den = Just (num, den)
    fraction _ = Nothing

{- | The threshold a signed spelling declares: bare hexadecimal digits, or a compact JSON array of
weights (one clause) or of arrays of them (several). A weight is a fraction string or, for a group of keys, an
object naming its outer fraction and holding its members' fraction strings (@{"1\/2":["1\/2","1\/2"]}@, keripy's
nested weight). The weights keep the spelling they were signed with, unreduced if so; nothing is decoded of an
escape.
-}
parseThresholdSpelling :: ByteString -> Either String Threshold
parseThresholdSpelling spelling = case BS.uncons spelling of
    Just (0x5b, _) -> do
        (items, rest) <- array (BS.drop 1 spelling)
        unless (BS.null rest) (Left "trailing bytes after the threshold")
        pure $ case items of
            Left flat -> Weighted [flat]
            Right nested -> Weighted nested
    _ ->
        case BS.unpack spelling of
            [] -> Left "an empty threshold"
            digits
                | all hexDigit digits -> Right (Unweighted (foldl (\acc d -> acc * 16 + toInteger (hexValue d)) 0 digits))
                | otherwise -> Left "a threshold is hexadecimal digits or an array"
  where
    hexDigit d = (d >= 0x30 && d <= 0x39) || (d >= 0x61 && d <= 0x66)
    hexValue d = if d <= 0x39 then d - 0x30 else d - 0x61 + 10
    fraction text = case BS.split 0x2f text of
        [n] -> (,) <$> decimal n <*> pure 1
        [n, d] -> (,) <$> decimal n <*> decimal d
        _ -> Left "a weight is n or n/d"
    decimal t
        | BS.null t || not (BS.all (\c -> c >= 0x30 && c <= 0x39) t) = Left "a weight part is decimal digits"
        | otherwise = Right (BS.foldl' (\acc c -> acc * 10 + toInteger (c - 0x30)) 0 t)
    -- one array: of weights, or of arrays of weights; returns the rest after its closing bracket
    array bytes = case BS.uncons bytes of
        Just (c, _) | c == 0x22 || c == 0x7b -> weights bytes [] >>= \(ws, rest) -> Right (Left ws, rest)
        Just (0x5b, _) -> clauses bytes []
        _ -> Left "an array of weights or of arrays"
    weights bytes acc = do
        (weight, afterWeight) <- element bytes
        case BS.uncons afterWeight of
            Just (0x2c, more) -> weights more (weight : acc)
            Just (0x5d, rest) -> Right (reverse (weight : acc), rest)
            _ -> Left "a weight is followed by a comma or the end of its array"
    -- a weight: a fraction string, or a group object of one outer fraction and an array of member fractions
    element bytes = case BS.uncons bytes of
        Just (0x22, _) -> do
            (text, rest) <- quoted bytes
            (num, den) <- fraction text
            Right (Weight num den, rest)
        Just (0x7b, afterBrace) -> do
            (outerText, afterOuter) <- quoted afterBrace
            outer <- fraction outerText
            afterColon <- case BS.uncons afterOuter of
                Just (0x3a, rest) -> Right rest
                _ -> Left "a group's outer fraction is followed by a colon"
            insideMembers <- case BS.uncons afterColon of
                Just (0x5b, rest) -> Right rest
                _ -> Left "a group's members are an array"
            (memberTexts, afterMembers) <- members insideMembers []
            rest <- case BS.uncons afterMembers of
                Just (0x7d, rest) -> Right rest
                _ -> Left "a group holds its outer fraction and its members only"
            memberFractions <- traverse fraction memberTexts
            Right (GroupWeight outer memberFractions, rest)
        _ -> Left "a weight is a fraction string or a group object"
    members bytes acc = do
        (text, afterString) <- quoted bytes
        case BS.uncons afterString of
            Just (0x2c, more) -> members more (text : acc)
            Just (0x5d, rest) -> Right (reverse (text : acc), rest)
            _ -> Left "a member fraction is followed by a comma or the end of its array"
    clauses bytes acc = case BS.uncons bytes of
        Just (0x5b, inner) -> do
            (ws, afterClause) <- weights inner []
            case BS.uncons afterClause of
                Just (0x2c, more) -> clauses more (ws : acc)
                Just (0x5d, rest) -> Right (Right (reverse (ws : acc)), rest)
                _ -> Left "a clause is followed by a comma or the end of the thresholds"
        _ -> Left "a clause is an array"
    quoted bytes = case BS.uncons bytes of
        Just (0x22, afterQuote) ->
            let (text, afterText) = BS.break (== 0x22) afterQuote
             in if BS.null afterText || BS.elem 0x5c text
                    then Left "a fraction string is closed and has no escape"
                    else Right (text, BS.drop 1 afterText)
        _ -> Left "a fraction string"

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
            -- Rule 6: clause lengths partition the keys exactly once.
            unless
                (sum (map clauseWidth clauses) == length keys)
                (Left PartitionMismatch)
            -- Rules 7-9: each weight has a positive denominator and lies between zero and one.
            mapM_ checkWeight (concat clauses)
            -- Rule 12, in keripy's order (A-017): in each clause every nested group's members total at least one, then
            -- the weights of the clause, a group counted by its outer weight, total at least one.
            mapM_ checkClause clauses
  where
    n = fromIntegral (length keys) :: Integer

    checkClause clause = mapM_ groupCanEarn clause >> checkClauseSumIn clause

-- | A weight's fractions have a positive denominator and lie between zero and one; any spelling and any denominator.
checkWeight :: Weight -> Either ThresholdError ()
checkWeight = weightShape

checkClauseSumIn :: [Weight] -> Either ThresholdError ()
checkClauseSumIn c =
    unless
        (sum (map weightFullValue c) >= 1)
        (Left UnsatisfiableClause)

{- | The declaration of next commitments an inception makes: the commitments are non-empty, 32 bytes each and distinct,
and the threshold is a numeric one within them or weighted clauses that are each non-empty, whose weights number at
most the commitments (the clauses need not partition them), whose individual weights have a positive denominator
within the bound and lie between zero and one, in any spelling, and whose every clause totals at least one. Every
other key state is checked by 'wellFormed'.
-}
nextDeclarationWellFormed :: [ByteString] -> Threshold -> Either ThresholdError ()
nextDeclarationWellFormed keys th = case th of
    Weighted clauses -> do
        wellFormed keys (Unweighted 1)
        when (null clauses || any null clauses) (Left EmptyClause)
        when (sum (map clauseWidth clauses) > length keys) (Left DeclarationWidth)
        mapM_ checkWeight (concat clauses)
        mapM_ (\clause -> mapM_ groupCanEarn clause >> checkClauseSumIn clause) clauses
    _ -> wellFormed keys th

{- | Whether a declared threshold can authorize over @n@ commitments: a numeric threshold always can, a weighted one
only when its weights number exactly @n@ (the model's member width).
-}
spans :: Threshold -> Int -> Bool
spans th n = case th of
    Unweighted _ -> True
    Weighted clauses -> sum (map clauseWidth clauses) == n

{- | The rule by which a threshold authorises signatures (Duplicity.Threshold.satisfied): a numeric threshold needs a
positive count no larger than the number of commitments, and a weighted one needs well-formed clauses that span the
commitments exactly, before the signed positions are evaluated. A rule can be admissible as a declaration
('fitsNextKeys') and authorise nothing: a numeric zero, or a weighted rule over fewer positions than commitments.
-}
satisfied :: Threshold -> Int -> IntSet.IntSet -> Bool
satisfied th n signers = case th of
    Unweighted m -> 0 < m && m <= toInteger n && evaluate th n signers
    Weighted _ ->
        spans th n
            && admitted th
            && evaluate th n signers

{- | The admission of a rule, before any signer (the model's @Threshold.admitted@, A-017): at least one clause, each clause
non-empty, every weight with a positive denominator and every group with a member, then, in keripy's order, the members of
each nested group total at least one and the outer weights of the clause, a group counted by its outer weight, total at
least one. A numeric threshold is admitted here; its range is tested against the keys at satisfaction.
-}
admitted :: Threshold -> Bool
admitted = \case
    Unweighted _ -> True
    Weighted clauses -> not (null clauses) && all clauseAdmitted clauses
  where
    clauseAdmitted clause =
        not (null clause)
            && all weightUsable clause
            && all (isRight . groupCanEarn) clause
            && sum (map weightFullValue clause) >= 1
    weightUsable weight =
        all ((> 0) . snd) (weightFractions weight)
            && (case weight of GroupWeight _ [] -> False; _ -> True)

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
        clauseTotal =
            sum (zipWith (weightContribution signers) (scanl (+) off (map weightWidth c)) c)

-- ---------------------------------------------------------
-- Widths and values of weights
-- ---------------------------------------------------------

-- | The key positions a weight consumes: one for a key, one for each member of a group.
weightWidth :: Weight -> Int
weightWidth = \case
    Weight _ _ -> 1
    GroupWeight _ members -> length members

-- | The positions a clause spans.
clauseWidth :: [Weight] -> Int
clauseWidth = sum . map weightWidth

-- | Every fraction a weight carries, outer and members.
weightFractions :: Weight -> [(Integer, Integer)]
weightFractions = \case
    Weight num den -> [(num, den)]
    GroupWeight outer members -> outer : members

{- | What a weight counts toward its clause once the signed positions are known, starting at a position: a key's
fraction when it signed, a group's outer fraction once when its signed members' fractions sum to at least one.
-}
weightContribution :: IntSet -> Int -> Weight -> Rational
weightContribution signers position = \case
    Weight num den
        | position `IntSet.member` signers -> num % den
        | otherwise -> 0
    GroupWeight (num, den) members
        | sum [m % d | (p, (m, d)) <- zip [position ..] members, p `IntSet.member` signers] >= 1 -> num % den
        | otherwise -> 0

-- | Every fraction of a weight, outer and members, has a positive denominator and lies between zero and one.
weightShape :: Weight -> Either ThresholdError ()
weightShape weight = do
    forM_ (weightFractions weight) $ \(num, den) -> do
        when (den <= 0) (Left NonPositiveDen)
        when (num < 0) (Left NegativeNum)
        when (num > den) (Left OverUnityWeight)
    case weight of
        GroupWeight _ [] -> Left EmptyGroup
        _ -> Right ()

{- | Whether every group of a threshold can earn its outer weight: its members' fractions total at least one, whatever
the other weights of the clause reach. The model asks it of a declared rule (Threshold.fitsNextKeys).
-}
groupsCanEarn :: Threshold -> Either ThresholdError ()
groupsCanEarn = \case
    Unweighted _ -> Right ()
    Weighted clauses -> mapM_ groupCanEarn (concat clauses)

groupCanEarn :: Weight -> Either ThresholdError ()
groupCanEarn = \case
    Weight{} -> Right ()
    GroupWeight _ members -> unless (sum [m % d | (m, d) <- members] >= 1) (Left UnsatisfiableGroup)

-- | What a weight counts toward its clause's total when every key signs.
weightFullValue :: Weight -> Rational
weightFullValue = \case
    Weight num den -> num % den
    GroupWeight (num, den) _ -> num % den

-- | The decimal digits of the longest denominator a threshold spells: a count has none.
largestDenominatorDigits :: Threshold -> Int
largestDenominatorDigits (Unweighted _) = 0
largestDenominatorDigits (Weighted clauses) = maximum (0 : concatMap (map weightDigits) clauses)
  where
    weightDigits = \case
        Weight _ den -> digits den
        GroupWeight outer members -> maximum (map (digits . snd) (outer : members))
    digits = length . show
