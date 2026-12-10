{- |
Module      : Cardano.KERI.Deployment.KEL.Threshold
Description : The threshold readers of the KERI event log parser

The spellings of a signing or next threshold, a count and a weight as an event writes them, read into the 'Threshold'
the checkpoint datum carries. Reading into 'Threshold' is what keeps these readers out of the Cardano-free event log
package: the type carries the chain's data instances.
-}
module Cardano.KERI.Deployment.KEL.Threshold (
    thresholdFromSpelling,
    thresholdOfField,
    countOfText',
    isNumber,
    countOfEventField,
    parseThreshold,
    parseWeight,
) where

import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
 )
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    Weight (..),
 )
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (countOfSpelling, fractionOfText)
import Data.Aeson (
    Value (..),
    eitherDecodeStrict',
 )
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.EventLog.Fields (
    asciiOnly,
    parseCount,
    parseHexText,
 )

{- | A threshold from its signed spelling: a count (a JSON string holding a base 16 integer as Python reads one, or a JSON number)
or a weighted array. The text of a threshold holds no character outside ASCII (the fourth named refusal, with its own code).
-}
thresholdFromSpelling :: ByteString -> Either String Threshold
thresholdFromSpelling spelling
    | "[" `BS.isPrefixOf` spelling =
        eitherDecodeStrict' spelling >>= parseEither parseThreshold
    | otherwise = Unweighted <$> countOfText' False spelling

-- | The threshold an event spells in a field, which it may write as a JSON number.
thresholdOfField :: DecodedEstablishmentEvent -> ByteString -> ByteString -> Either String Threshold
thresholdOfField event name spelling
    | isNumber event name = Unweighted <$> countOfText' True spelling
    | otherwise = thresholdFromSpelling spelling

-- | The value of a count written as the event writes it (see 'countOfSpelling').
countOfText' :: Bool -> ByteString -> Either String Integer
countOfText' = countOfSpelling

-- | Whether the decoder read a field as a JSON number.
isNumber :: DecodedEstablishmentEvent -> ByteString -> Bool
isNumber event name = name `elem` deeNumbers event

-- | A count of the event: its sequence number or witness threshold, as the event spells it.
countOfEventField :: DecodedEstablishmentEvent -> ByteString -> ByteString -> Either String Integer
countOfEventField event name spelling =
    either (Left . ((T.unpack (TE.decodeUtf8 name) <> ": ") <>)) Right (countOfText' (isNumber event name) spelling)

parseThreshold :: Value -> Parser Threshold
parseThreshold = \case
    String value -> do
        asciiOnly value
        either fail (pure . Unweighted) $
            parseHexText "threshold" value
    number@(Number _) -> Unweighted <$> parseCount number
    Array values ->
        Weighted <$> parseClauses (toList values)
    _ -> fail "KERI threshold must be a hex string, a number or a weighted array"
  where
    parseClauses values =
        case values of
            String{} : _ -> (: []) <$> traverse parseWeightValue values
            Object{} : _ -> (: []) <$> traverse parseWeightValue values
            Array{} : _ -> traverse parseClause values
            [] -> fail "KERI weighted threshold is empty"
            _ -> fail "KERI weighted threshold mixes array shapes"
    parseClause = \case
        Array weights -> traverse parseWeightValue (toList weights)
        _ -> fail "KERI weighted threshold clause is not an array"
    parseWeightValue = \case
        String weight -> do
            asciiOnly weight
            either fail pure (parseWeight $ T.unpack weight)
        -- a group of keys (keripy's nested weight): an object naming its outer fraction and holding its members' fractions
        Object group -> case KeyMap.toList group of
            [(outer, Array members)] -> do
                let text = Key.toText outer
                asciiOnly text
                outerFraction <- either fail pure (fractionOfTextE text)
                memberFractions <- traverse member (toList members)
                pure (GroupWeight outerFraction memberFractions)
            _ -> fail "KERI threshold group is not one outer fraction naming an array of member fractions"
        _ -> fail "KERI threshold weight is not a string or a group"
    member = \case
        String weight -> do
            asciiOnly weight
            either fail pure (fractionOfTextE weight)
        _ -> fail "KERI threshold group member is not a fraction string"
    fractionOfTextE text =
        maybe (Left "weight is not a fraction of decimal integers") Right (fractionOfText (T.unpack text))

parseWeight :: String -> Either String Weight
parseWeight spelling =
    maybe
        (Left "weight is not a fraction of decimal integers")
        (pure . uncurry Weight)
        (fractionOfText spelling)
