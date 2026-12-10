{- |
Module      : KERI.EventLog.Fields
Description : The fields of a KERI event as they are spelled, and the readers of their qualified text

Readers of the spellings an event carries: a count as keripy reads it, the hexadecimal size of a framed message, the
qualified text of a key, an identifier or a digest, and the position of a field in the exact event bytes. Every reader
refuses a spelling it does not recognise; none of them judges what the value means.
-}
module KERI.EventLog.Fields (
    parseCount,
    countOfText,
    trim,
    digitsWithUnderscores,
    asciiOnly,
    asciiRefusal,
    parseHexText,
    parseHexBytes,
    parseHexInteger,
    decodePublicKey,
    decodeIdentifier,
    decodeSelfAddressing,
    scalarOffset,
    findBytes,
    blankDigest,
) where

import Control.Monad (unless)
import Data.Aeson (Value (..))
import Data.Aeson.Types (Parser)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (digitToInt, isAscii, isDigit, isHexDigit)
import Data.Scientific (floatingOrInteger)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.CESR (
    Primitive (..),
    parsePrimitive,
 )

decodePublicKey :: String -> Text -> Either String ByteString
decodePublicKey field text =
    case parsePrimitive (TE.encodeUtf8 text) of
        Right (Ed25519PublicKey raw, rest)
            | BS.null rest -> pure raw
        _ -> Left (field <> " is not one complete Ed25519 qb64 key")

{- | The 32 raw bytes of a qualified identifier: the key of a basic prefix (codes
B and D) or the digest of a self-addressing one (code E).
-}
decodeIdentifier :: String -> Text -> Either String ByteString
decodeIdentifier field text =
    case parsePrimitive (TE.encodeUtf8 text) of
        Right (Ed25519PublicKey raw, rest) | BS.null rest -> pure raw
        Right (SelfAddressing raw, rest) | BS.null rest -> pure raw
        _ -> Left (field <> " is not one complete B, D or E qb64 identifier")

asciiRefusal :: String
asciiRefusal = "numeric-text-not-ascii: the text of a numeric field of the event (a sequence number, a signing or next threshold, a weight, a witness threshold) holds a character outside ASCII, which the chain refuses"

decodeSelfAddressing :: String -> Text -> Either String ByteString
decodeSelfAddressing field text =
    case parsePrimitive (TE.encodeUtf8 text) of
        Right (SelfAddressing raw, rest)
            | BS.null rest -> pure raw
        _ -> Left (field <> " is not one complete E-code qb64 digest")

{- | The fourth named refusal (operator, 29 November): the text of a threshold, a weight included, holds no character outside
ASCII. keripy reads such text only because Python's integer and fraction readers skip Unicode spaces and read the digits of any
script; the KERI specification writes thresholds as hexadecimal and fraction strings.
-}
asciiOnly :: Text -> Parser ()
asciiOnly text = unless (T.all isAscii text) (fail asciiRefusal)

{- | A count as keripy reads it: a JSON string holding a base 16 integer as Python reads one, or a JSON number that is a whole
number. The spelling is not kept: the signed bytes carry it, and the binders read it there.
-}
parseCount :: Value -> Parser Integer
parseCount = \case
    String value -> do
        asciiOnly value
        either fail pure (parseHexText "count" value)
    Number number -> case floatingOrInteger number :: Either Double Integer of
        Right whole | whole >= 0 -> pure whole
        _ -> fail "KERI count is not a whole number"
    _ -> fail "KERI count must be a hex string or a number"

parseHexText :: String -> Text -> Either String Integer
parseHexText label text =
    maybe (Left (label <> " is not hexadecimal")) pure (countOfText (T.unpack text))

parseHexBytes :: String -> ByteString -> Either String Int
parseHexBytes label bytes = do
    value <- parseHexInteger label (B8.unpack bytes)
    if value > fromIntegral (maxBound :: Int)
        then Left (label <> " exceeds Int")
        else pure (fromIntegral value)

parseHexInteger :: String -> String -> Either String Integer
parseHexInteger label spelling
    | null spelling || not (all isHexDigit spelling) =
        Left (label <> " is not hexadecimal")
    | otherwise =
        pure $
            foldl
                (\acc digit -> acc * 16 + fromIntegral (digitToInt digit))
                0
                spelling

scalarOffset :: ByteString -> Text -> Text -> Either String Int
scalarOffset raw field value = do
    let prefix = TE.encodeUtf8 ("\"" <> field <> "\":\"")
        needle = TE.encodeUtf8 value
    start <- findBytes (T.unpack field <> " field") prefix raw
    let offset = start + BS.length prefix
    unless (needle `BS.isPrefixOf` BS.drop offset raw) $
        Left (T.unpack field <> " value does not match event bytes")
    pure offset

findBytes :: String -> ByteString -> ByteString -> Either String Int
findBytes label needle haystack =
    let (before, match) = BS.breakSubstring needle haystack
     in if BS.null match
            then Left (label <> " not found")
            else pure (BS.length before)

blankDigest :: ByteString -> Int -> ByteString
blankDigest raw digestOffset =
    BS.take digestOffset raw
        <> B8.replicate 44 '#'
        <> BS.drop (digestOffset + 44) raw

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
