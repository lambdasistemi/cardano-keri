{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.TraitCorpus
Description : One inception's configuration traits, each spelling of them and the verdict of the registration binding

The booking binds the configuration traits of an inception as signed: the list is read from the event bytes, the
datum carries none and no rule interprets one. This corpus is one real inception, the GLEIF Root's, with the list
of its @c@ field replaced by each spelling the binding must admit and each it must refuse. The datum and the
qualified spellings are read from the real event by the reader the registration path uses; the version size is
restated for every spelling. The binding reads neither the digest nor the signatures, so the corpus carries none.

Two consumers read it: the hspec suite asserts every verdict against the Haskell binding, and the vector
generator asserts the same verdicts and emits them, with the datum, for the validator's tests.
-}
module Cardano.KERI.Deployment.TraitCorpus (
    TraitCase (..),
    Sweep (..),
    TraitCorpus (..),
    sweepEvent,
    sweepOf,
    sweepOracle,
    traitCorpus,
    withTraits,
) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView, QualifiedSpelling, identitySpelling)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationError (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), inceptionFromEvent)
import Control.Monad (replicateM)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Word (Word8)
import Numeric (showHex)

-- | One spelling of the list, the signed bytes carrying it and the verdict the binding must give.
data TraitCase = TraitCase
    { tcLabel :: String
    , tcTraits :: ByteString
    -- ^ the value of the @c@ field as signed, or empty when the field is absent
    , tcEvent :: ByteString
    , tcVerdict :: Either RegistrationError ()
    }

-- | The datum and the qualified spellings of the real inception, and every case over it.
data TraitCorpus = TraitCorpus
    { corpusDatum :: KeyStateView
    , corpusSpelling :: QualifiedSpelling
    , corpusCases :: [TraitCase]
    }

{- | The inception with the value of its @c@ field replaced, and its version size restated. 'Nothing' when the
event has no @c@ field to replace.
-}
withTraits :: ByteString -> ByteString -> Maybe ByteString
withTraits raw traits
    | BS.null afterKey || BS.null afterTraits = Nothing
    | otherwise = Just (restateSize (BS.concat [beforeKey, key, traits, afterTraits]))
  where
    key = ",\"c\":"
    (beforeKey, afterKey) = BS.breakSubstring key raw
    (_, afterTraits) = BS.breakSubstring ",\"a\":" afterKey

-- | The version size field (six lowercase hexadecimal digits at byte 16) restated to the event's length.
restateSize :: ByteString -> ByteString
restateSize raw = BS.concat [BS.take 16 raw, size, BS.drop 22 raw]
  where
    text = showHex (BS.length raw) ""
    size = B8.pack (replicate (6 - length text) '0' <> text)

-- | The event without its @c@ field.
withoutTraits :: ByteString -> Maybe ByteString
withoutTraits raw = restateSize <$> remove
  where
    (beforeKey, afterKey) = BS.breakSubstring ",\"c\":" raw
    (_, afterTraits) = BS.breakSubstring ",\"a\":" afterKey
    remove
        | BS.null afterKey || BS.null afterTraits = Nothing
        | otherwise = Just (beforeKey <> afterTraits)

bytes :: [Word8] -> ByteString
bytes = BS.pack

{- | Every case over the real inception whose bytes are given. 'Left' names what the reader of the real event
refused, so a corpus never silently narrows.
-}
traitCorpus :: ByteString -> Either String TraitCorpus
traitCorpus raw = do
    inception <- inceptionFromEvent raw [] []
    let present label traits verdict = case withTraits raw traits of
            Just event -> Right (TraitCase label traits event verdict)
            Nothing -> Left ("the event has no c field to replace in the case: " <> label)
        admitted label traits = present label traits (Right ())
        refused label traits = present label traits (Left R6EventNotCanonical)
    absent <- case withoutTraits raw of
        Just event -> Right (TraitCase "the c field is absent" "" event (Left R6EventNotCanonical))
        Nothing -> Left "the event has no c field to remove"
    cases <-
        sequence
            [ admitted "the list as the Root signed it" "[\"EO\"]"
            , admitted "no trait" "[]"
            , admitted "establishment only and do not delegate" "[\"EO\",\"DND\"]"
            , admitted "do not delegate" "[\"DND\"]"
            , admitted "no backers" "[\"NB\"]"
            , admitted "three traits" "[\"EO\",\"DND\",\"NB\"]"
            , admitted "a trait the registry has never heard of" "[\"ZZ\"]"
            , admitted "the empty string" "[\"\"]"
            , admitted "an escaped quote" "[\"a\\\"b\"]"
            , admitted "a closing bracket and a comma inside the string" "[\"x,y]\"]"
            , admitted "an escaped backslash" "[\"\\\\\"]"
            , admitted "a unicode escape" "[\"\\u00e9\"]"
            , admitted "a lone escaped surrogate" "[\"\\ud800\"]"
            , admitted "a two-byte character" ("[\"" <> bytes [0xc3, 0xa9] <> "\"]")
            , admitted "a string that imitates the anchor field" "[\"x\\\",\\\"a\\\":[\"]"
            , admitted "forty traits" ("[" <> BS.intercalate "," (replicate 40 "\"EO\"") <> "]")
            , refused "a string, not a list" "\"EO\""
            , refused "a bare word" "EO"
            , refused "a list of bare words" "[EO]"
            , refused "a number in the list" "[1]"
            , refused "a number after a string" "[\"EO\",1]"
            , refused "a list in the list" "[[\"EO\"]]"
            , refused "an object in the list" "[{}]"
            , refused "null in the list" "[null]"
            , refused "true in the list" "[true]"
            , refused "null for the list" "null"
            , refused "an object for the list" "{}"
            , refused "a trailing comma" "[\"EO\",]"
            , refused "a leading comma" "[,\"EO\"]"
            , refused "a missing comma" "[\"EO\"\"DND\"]"
            , refused "a space after the bracket" "[ \"EO\"]"
            , refused "a space before the comma" "[\"EO\" ,\"DND\"]"
            , refused "an unterminated list" "[\"EO\""
            , refused "an unterminated string" "[\"EO]"
            , refused "an extra field after the list" "[\"EO\"],\"x\":1"
            , refused "a second list" "[\"EO\"],\"c\":[]"
            , refused "an unknown escape" "[\"a\\qb\"]"
            , refused "a unicode escape short of its digits" "[\"\\u12G4\"]"
            , refused "a control byte in the string" ("[\"" <> bytes [0x01] <> "\"]")
            , refused "a byte that is not UTF-8" ("[\"" <> bytes [0xff] <> "\"]")
            , refused "an overlong UTF-8 sequence" ("[\"" <> bytes [0xc0, 0x80] <> "\"]")
            , refused "an encoded surrogate" ("[\"" <> bytes [0xed, 0xa0, 0x80] <> "\"]")
            , refused "an empty value" ""
            ]
    pure
        TraitCorpus
            { corpusDatum = inceptionDatum inception
            , corpusSpelling = identitySpelling (inceptionQualified inception)
            , corpusCases = cases <> [absent]
            }

-- ---------------------------------------------------------
-- The sweep: every short value of the field, not only the chosen ones
-- ---------------------------------------------------------

{- | Every value of the @c@ field written from up to three tokens of one set and from exactly five tokens of a
smaller one, over the same bytes. The two readers are compared on all of them, not only on the shapes somebody
thought of. The tokens carry no backslash and no control byte, so a plain description of the admitted values
('sweepOracle') is an independent reading of the same input.
-}
data Sweep = Sweep
    { sweepHead :: ByteString
    -- ^ the event up to and including @,"c":@
    , sweepTail :: ByteString
    -- ^ the event from @,"a":@ on
    , sweepValues :: [ByteString]
    }

sweepTokens :: [ByteString]
sweepTokens = ["[", "]", ",", "\"E\"", "\"", "1", "{}", " "]

sweepFewTokens :: [ByteString]
sweepFewTokens = ["[", "]", ",", "\"E\""]

sweepOf :: ByteString -> Maybe Sweep
sweepOf raw
    | BS.null afterKey || BS.null tailBytes = Nothing
    | otherwise = Just (Sweep (beforeKey <> key) tailBytes values)
  where
    key = ",\"c\":"
    (beforeKey, afterKey) = BS.breakSubstring key raw
    (_, tailBytes) = BS.breakSubstring ",\"a\":" afterKey
    values =
        [BS.concat ts | n <- [1 .. 3], ts <- replicateM n sweepTokens]
            <> [BS.concat ts | ts <- replicateM 5 sweepFewTokens]

-- | The event of a sweep value: the pieces joined and the version size restated.
sweepEvent :: Sweep -> ByteString -> ByteString
sweepEvent sweep value = restateSize (BS.concat [sweepHead sweep, value, sweepTail sweep])

{- | The values the binding admits, described from the grammar and not from either reader: a list of strings, where a
string is a quote, bytes that are neither a quote nor a backslash, and a quote.
-}
sweepOracle :: ByteString -> Bool
sweepOracle value = case BS.uncons value of
    Just (91, rest) | Just (inner, 93) <- BS.unsnoc rest -> BS.null inner || strings inner
    _ -> False
  where
    strings t = case string t of
        Nothing -> False
        Just rest -> case BS.uncons rest of
            Nothing -> True
            Just (44, more) -> strings more
            Just _ -> False
    string t = case BS.uncons t of
        Just (34, r) ->
            let (_, closing) = BS.break (== 34) r
             in case BS.uncons closing of
                    Just (34, after) -> Just after
                    _ -> Nothing
        _ -> Nothing
