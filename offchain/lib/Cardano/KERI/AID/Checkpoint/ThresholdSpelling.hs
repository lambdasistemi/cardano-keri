{-# LANGUAGE TupleSections #-}

{- |
Module      : Cardano.KERI.AID.Checkpoint.ThresholdSpelling
Description : the spellings of a count and of a threshold keripy admits, read from the signed bytes

Mirrors @threshold_spelling.ak@ verdict for verdict. A count (a sequence number, a threshold, a witness threshold) is a
JSON string holding a base 16 integer as Python reads one (spaces and the JSON escapes of a tab, a line feed, a carriage
return, a form feed and a vertical tab around it, a sign, @0x@ with an optional underscore, digits of either case with
single underscores between two digits, leading zeros) or a JSON number of decimal digits. A weighted threshold is an
array of weights (one clause) or an array of such arrays (clauses), each weight a JSON string holding a fraction as
Python reads one. A weight is kept as declared: @2\/4@ is not @1\/2@, and @+01\/2@ is @1\/2@. Each reader returns the
position after what it read, or nothing when what stands there is no spelling of the value the datum holds.
-}
module Cardano.KERI.AID.Checkpoint.ThresholdSpelling (
    spelled,
    counted,
    spelledFrom,
    hasAt,
    tokenOffset,
    countOfText,
    countOfSpelling,
    fractionOfText,
    longestThresholdText,
) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Char (isDigit)

import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..))

-- | The byte at @i@, or -1 outside the bytes.
at :: ByteString -> Int -> Int
at raw i
    | i >= 0 && i < BS.length raw = fromIntegral (BS.index raw i)
    | otherwise = -1

digit :: Int -> Int -> Int
digit b base
    | b >= 48 && b <= 57 = b - 48
    | base == 16 && b >= 97 && b <= 102 = b - 87
    | base == 16 && b >= 65 && b <= 70 = b - 55
    | otherwise = -1

skipSpaces :: ByteString -> Int -> Int
skipSpaces raw i = case spaceLen raw i of
    0 -> i
    n -> skipSpaces raw (i + n)

-- | The bytes of the space at @i@: a space, or the JSON escape of a tab, a line feed, a carriage return, a form feed or a vertical tab.
spaceLen :: ByteString -> Int -> Int
spaceLen raw i
    | b == 32 = 1
    | b == 92 =
        if c == 116 || c == 110 || c == 114 || c == 102
            then 2
            else if c == 117 && hasAt raw (i + 2) "000b" then 6 else 0
    | otherwise = 0
  where
    b = at raw i
    c = at raw (i + 1)

-- | The digits from @i@ and the position after them; no digit leaves the position at @i@.
uint :: ByteString -> Int -> Int -> (Integer, Int)
uint raw i base
    | d < 0 = (0, i)
    | otherwise = uintRest raw (i + 1) base (fromIntegral d)
  where
    d = digit (at raw i) base

uintRest :: ByteString -> Int -> Int -> Integer -> (Integer, Int)
uintRest raw i base acc
    | d >= 0 = uintRest raw (i + 1) base (acc * fromIntegral base + fromIntegral d)
    | b == 95 && digit (at raw (i + 1)) base >= 0 = uintRest raw (i + 1) base acc
    | otherwise = (acc, i)
  where
    b = at raw i
    d = digit b base

-- | The closing quote of the string that opens at @i@; an escape is skipped with the byte it escapes, and no control character stands unescaped.
closeOf :: ByteString -> Int -> Int
closeOf raw i
    | b == 34 = i
    | b < 32 = -1
    | b == 92 = closeOf raw (i + 2)
    | otherwise = closeOf raw (i + 1)
  where
    b = at raw i

-- | Whether the content of the string from @from@ to @close@ is a count of value @m@.
hexIs :: ByteString -> Int -> Int -> Integer -> Bool
hexIs raw from close m = j > i3 && skipSpaces raw j == close && signed == m
  where
    i1 = skipSpaces raw from
    sign = at raw i1
    i2 = if sign == 43 || sign == 45 then i1 + 1 else i1
    i3
        | at raw i2 == 48 && (at raw (i2 + 1) == 120 || at raw (i2 + 1) == 88) =
            if digit (at raw (i2 + 2)) 16 >= 0
                then i2 + 2
                else if at raw (i2 + 2) == 95 && digit (at raw (i2 + 3)) 16 >= 0 then i2 + 3 else i2
        | otherwise = i2
    (v, j) = uint raw i3 16
    signed = if sign == 45 then negate v else v

-- | Whether the content of the string from @from@ to @close@ is a fraction of numerator @num@ and denominator @den@.
fractionContent :: ByteString -> Int -> Int -> Integer -> Integer -> Bool
fractionContent raw from close num den
    | j == i2 || n /= num = False
    | at raw j == 47 = k > j + 1 && d > 0 && d == den && skipSpaces raw k == close
    | otherwise = den == 1 && skipSpaces raw j == close
  where
    i1 = skipSpaces raw from
    i2 = if at raw i1 == 43 then i1 + 1 else i1
    (n, j) = uint raw i2 10
    (d, k) = uint raw (j + 1) 10

-- | The weight string at @pos@ when it is a fraction of numerator @num@ and denominator @den@: the position after its closing quote.
fractionIs :: ByteString -> Int -> Integer -> Integer -> Maybe Int
fractionIs raw pos num den
    | at raw pos /= 34 = Nothing
    | close >= 0 && fractionContent raw (pos + 1) close num den = Just (close + 1)
    | otherwise = Nothing
  where
    close = closeOf raw (pos + 1)

-- | The member fractions of a group, one by one, from after its @[@: the position after its @]@.
membersAre :: ByteString -> Int -> [(Integer, Integer)] -> Maybe Int
membersAre _ _ [] = Nothing
membersAre raw pos ((num, den) : rest) = do
    next <- fractionIs raw pos num den
    if null rest
        then if at raw next == 93 then Just (next + 1) else Nothing
        else if at raw next == 44 then membersAre raw (next + 1) rest else Nothing

-- | The weight at @pos@: a fraction string, or a group object of its outer fraction to the array of its members.
weightIs :: ByteString -> Int -> Weight -> Maybe Int
weightIs raw pos (Weight num den) = fractionIs raw pos num den
weightIs raw pos (GroupWeight (on, od) members)
    | at raw pos /= 123 = Nothing
    | otherwise = do
        next <- fractionIs raw (pos + 1) on od
        if at raw next == 58 && at raw (next + 1) == 91
            then do
                after <- membersAre raw (next + 2) members
                if at raw after == 125 then Just (after + 1) else Nothing
            else Nothing

-- | The weights of a clause, one by one, from after its @[@: the position after its @]@.
clauseIs :: ByteString -> Int -> [Weight] -> Maybe Int
clauseIs _ _ [] = Nothing
clauseIs raw pos (w : rest) = do
    next <- weightIs raw pos w
    if null rest
        then if at raw next == 93 then Just (next + 1) else Nothing
        else if at raw next == 44 then clauseIs raw (next + 1) rest else Nothing

-- | The clauses of a nested array, from the outer @[@ already read: the position after the outer @]@.
clausesAre :: ByteString -> Int -> [[Weight]] -> Maybe Int
clausesAre _ _ [] = Nothing
clausesAre raw pos (c : rest)
    | at raw pos /= 91 = Nothing
    | otherwise = do
        next <- clauseIs raw (pos + 1) c
        if null rest
            then if at raw next == 93 then Just (next + 1) else Nothing
            else if at raw next == 44 then clausesAre raw (next + 1) rest else Nothing

-- | The decimal digits of a JSON number from @i@ and the position after them.
plainRest :: ByteString -> Int -> Integer -> (Integer, Int)
plainRest raw i acc
    | d >= 0 = plainRest raw (i + 1) (acc * 10 + fromIntegral d)
    | otherwise = (acc, i)
  where
    d = digit (at raw i) 10

{- | The threshold spelled at @pos@ of the signed bytes, when it denotes @expected@: the position after its last byte. A count
is a string or a number; a weighted threshold is one clause or an array of clauses.
-}
spelled :: ByteString -> Int -> Threshold -> Maybe Int
spelled raw pos expected = case expected of
    Unweighted m
        | b == 34 ->
            let close = closeOf raw (pos + 1)
             in if close >= 0 && hexIs raw (pos + 1) close m then Just (close + 1) else Nothing
        | b >= 48 && b <= 57 ->
            let (v, end) = plainRest raw pos 0
             in if v == m && (b /= 48 || end == pos + 1) then Just end else Nothing
        | otherwise -> Nothing
    Weighted clauses
        | b /= 91 -> Nothing
        | at raw (pos + 1) == 91 -> clausesAre raw (pos + 1) clauses
        | otherwise -> case clauses of
            [only] -> clauseIs raw (pos + 1) only
            _ -> Nothing
  where
    b = at raw pos

-- | Whether @segment@ stands at @pos@.
hasAt :: ByteString -> Int -> ByteString -> Bool
hasAt raw pos segment = pos >= 0 && BS.take (BS.length segment) (BS.drop pos raw) == segment

-- | @segment@ at @pos@ and then the count spelled after it, when it denotes @expected@: the position after the count.
counted :: ByteString -> Int -> ByteString -> Integer -> Maybe Int
counted raw pos segment expected
    | hasAt raw pos segment = spelled raw (pos + BS.length segment) (Unweighted expected)
    | otherwise = Nothing

{- | The signed bytes from @pos@ to the end of @tail@: @head@, the current threshold, @middle@, the next threshold, @beforeToad@,
the witness threshold, @tail@. The position after @tail@.
-}
spelledFrom ::
    ByteString -> Int -> ByteString -> Threshold -> ByteString -> Threshold -> ByteString -> Integer -> ByteString -> Maybe Int
spelledFrom raw pos hd current middle next beforeToad toad tl
    | not (hasAt raw pos hd) = Nothing
    | otherwise = do
        afterCurrent <- spelled raw (pos + BS.length hd) current
        if not (hasAt raw afterCurrent middle)
            then Nothing
            else do
                afterNext <- spelled raw (afterCurrent + BS.length middle) next
                afterToad <- counted raw afterNext beforeToad toad
                if hasAt raw afterToad tl then Just (afterToad + BS.length tl) else Nothing

-- | Where the content of the token that starts at @pos@ starts: after the opening quote of a string, @pos@ for a number or an array.
tokenOffset :: ByteString -> Int -> Int
tokenOffset raw pos
    | pos >= 0 && at raw pos == 34 = pos + 1
    | otherwise = pos

-- | A count as the importer reads it once JSON has decoded the string: Python's @int(text, 16)@.
countOfText :: String -> Maybe Integer
countOfText text =
    let s = trim text
        (neg, s1) = case s of
            '-' : r -> (True, r)
            '+' : r -> (False, r)
            _ -> (False, s)
        s2 = case s1 of
            '0' : x : '_' : r@(d : _) | x `elem` ("xX" :: String), hexDigit d -> r
            '0' : x : r@(d : _) | x `elem` ("xX" :: String), hexDigit d -> r
            _ -> s1
     in do
            v <- digitsWithUnderscores 16 s2
            pure (if neg then negate v else v)

-- | A weight as the importer reads it once JSON has decoded the string: a numerator, a slash and a denominator, or a numerator alone.
fractionOfText :: String -> Maybe (Integer, Integer)
fractionOfText text =
    let s = trim text
        s1 = case s of
            '+' : r -> r
            _ -> s
     in case break (== '/') s1 of
            (n, "") -> (,1) <$> digitsWithUnderscores 10 n
            (n, _ : d) -> (,) <$> digitsWithUnderscores 10 n <*> digitsWithUnderscores 10 d

trim :: String -> String
trim = dropWhile pySpace . reverse . dropWhile pySpace . reverse . dropWhile pySpace
  where
    pySpace c = c `elem` (" \t\n\v\f\r" :: String)

hexDigit :: Char -> Bool
hexDigit c = c `elem` ("0123456789abcdefABCDEF" :: String)

digitsWithUnderscores :: Int -> String -> Maybe Integer
digitsWithUnderscores base s
    | null s || take 1 s == "_" || drop (length s - 1) s == "_" || hasDoubleUnderscore s = Nothing
    | otherwise = go 0 s
  where
    go acc [] = Just acc
    go acc ('_' : r) = go acc r
    go acc (c : r) = do
        d <- digitValue c
        go (acc * fromIntegral base + d) r
    digitValue c
        | isDigit c = Just (fromIntegral (fromEnum c - 48))
        | base == 16 && c >= 'a' && c <= 'f' = Just (fromIntegral (fromEnum c - 87))
        | base == 16 && c >= 'A' && c <= 'F' = Just (fromIntegral (fromEnum c - 55))
        | otherwise = Nothing
    hasDoubleUnderscore (x : y : r) = (x == '_' && y == '_') || hasDoubleUnderscore (y : r)
    hasDoubleUnderscore _ = False

{- | The length in bytes of the longest text a signed event spells inside its current and its next threshold (@kt@ and @nt@): a
weight's text, a count's text, a JSON number's digits, as the bytes stand, with every leading zero, space and sign. A threshold
spelled with leading zeros is longer here than the integer it reads as is long in digits.
-}
longestThresholdText :: ByteString -> Int
longestThresholdText raw = maximum (0 : [valueLongest (afterKey key) | key <- ["\"kt\":", "\"nt\":"]])
  where
    afterKey key = BS.drop (BS.length key) (snd (BS.breakSubstring key raw))
    -- the longest text inside the one JSON value that starts the bytes: a string, a number, or an array of values
    valueLongest bytes = go bytes (0 :: Int) 0
    go bytes depth best = case BS.uncons bytes of
        Nothing -> best
        Just (b, rest)
            | b == 34 ->
                let (len, after) = stringLength rest 0
                 in if depth == 0 then max best len else go after depth (max best len)
            | b == 91 -> go rest (depth + 1) best
            | b == 93 -> if depth <= 1 then best else go rest (depth - 1) best
            | (b == 44 || b == 125) && depth == 0 -> best
            | b >= 48 && b <= 57 ->
                let digits = BS.length (BS.takeWhile (\c -> c >= 48 && c <= 57) bytes)
                 in if depth == 0 then max best digits else go (BS.drop digits bytes) depth (max best digits)
            | otherwise -> go rest depth best
    -- the bytes of a string up to its closing quote, an escape counted as written
    stringLength bytes acc = case BS.uncons bytes of
        Nothing -> (acc, BS.empty)
        Just (92, rest) -> stringLength (BS.drop 1 rest) (acc + 2)
        Just (34, rest) -> (acc, rest)
        Just (_, rest) -> stringLength rest (acc + 1)

{- | The value of a count as an event spells it in its signed bytes: a JSON number is a decimal integer of digits, and a JSON string (given
as its raw content, escapes undecoded) is read as Python reads a base 16 integer once its escapes are decoded. The text of a count holds no
character outside ASCII (the fourth named refusal, widened to every numeric field by A-014; code @numeric-text-not-ascii@); an escape the reader does not know is no spelling.
-}
countOfSpelling :: Bool -> ByteString -> Either String Integer
countOfSpelling number spelling
    | number =
        if not (BS.null spelling) && BS.all (\c -> c >= 48 && c <= 57) spelling
            then Right (BS.foldl' (\acc c -> acc * 10 + toInteger (c - 48)) 0 spelling)
            else Left "count is not a whole number"
    | otherwise = do
        text <- unescape (BS.unpack spelling)
        maybe (Left "count is not a base 16 integer") Right (countOfText text)
  where
    unescape [] = Right []
    unescape (92 : e : rest) = case e of
        110 -> ('\n' :) <$> unescape rest
        116 -> ('\t' :) <$> unescape rest
        114 -> ('\r' :) <$> unescape rest
        102 -> ('\f' :) <$> unescape rest
        98 -> ('\b' :) <$> unescape rest
        34 -> ('"' :) <$> unescape rest
        92 -> ('\\' :) <$> unescape rest
        47 -> ('/' :) <$> unescape rest
        117 -> case splitAt 4 rest of
            (hexDigits, rest')
                | length hexDigits == 4
                , Just code <- hexCode hexDigits ->
                    if code < 128 then (toEnum code :) <$> unescape rest' else Left nonAscii
            _ -> Left "count holds a malformed escape"
        _ -> Left "count holds an unknown escape"
    unescape (92 : []) = Left "count ends in a backslash"
    unescape (b : rest)
        | b < 128 = (toEnum (fromIntegral b) :) <$> unescape rest
        | otherwise = Left nonAscii
    hexCode = foldl (\acc d -> (\a v -> a * 16 + v) <$> acc <*> hexValue d) (Just 0)
    hexValue d
        | d >= 48 && d <= 57 = Just (fromIntegral d - 48)
        | d >= 97 && d <= 102 = Just (fromIntegral d - 87)
        | d >= 65 && d <= 70 = Just (fromIntegral d - 55)
        | otherwise = Nothing
    nonAscii = "numeric-text-not-ascii: the text of a numeric field of the event (a sequence number, a signing or next threshold, a weight, a witness threshold) holds a character outside ASCII, which the chain refuses"
