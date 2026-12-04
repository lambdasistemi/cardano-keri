{- |
Module      : Cardano.KERI.Deployment.KEL
Description : Parse stock kli inception and rotation exports

The parser consumes the framed messages in a keripy 1.3.5 @kli export@ stream.
It preserves the exact event bytes and decodes only the CESR 1.0 attachment
material required by the frozen checkpoint validators.
-}
module Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    inceptionFromEvent,
    parseInceptionExport,
    parseIndexedSignatureLines,
    parseRotationExport,
    RotationRefusal (..),
    renderRotationRefusal,
    rotationOverWriter,
    jointRotationOverWriter,
    replayJointWriter,
    replayJointExport,
    witnessedInception,
    thresholdFromSpelling,
    StreamEvent (..),
    streamEvents,
) where

import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.CESR (
    Primitive (..),
    parsePrimitive,
    qb64Aid,
    qb64Verkey,
 )
import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEvidence (..),
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    KeyStateView (..),
    QualifiedIdentity (..),
    identitySpelling,
    keyStateWellFormed,
 )
import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
    EventVariant (..),
    decodeEstablishmentEvent,
 )
import Cardano.KERI.AID.Checkpoint.InceptionPrefix (
    PrefixKind,
    verifyPrefixBinding,
 )
import Cardano.KERI.AID.Checkpoint.Registration (
    EventType (Icp),
    RegistrationEvidence (..),
    eventBinding,
    validateInceptionDatum,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    Weight (..),
    evaluate,
    satisfied,
 )
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (countOfSpelling, countOfText, fractionOfText)
import Cardano.KERI.AID.Ed25519 (verifyEd25519)
import Control.Monad (foldM, forM, forM_, guard, unless, when)
import Data.Aeson (
    FromJSON (..),
    Value (..),
    eitherDecodeStrict',
    withObject,
    (.:),
 )
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types (Parser, parseEither)
import Data.Bifunctor (first)
import Data.Bits (shiftL, shiftR, (.&.))
import Data.ByteArray.Encoding (
    Base (Base64URLUnpadded),
    convertFromBase,
 )
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (digitToInt, isAscii, isHexDigit)
import Data.Foldable (toList)
import Data.IntMap.Strict qualified as IntMap
import Data.IntSet qualified as IntSet
import Data.List (elemIndex, find, nub)
import Data.Maybe (fromMaybe, isJust, mapMaybe)
import Data.Scientific (floatingOrInteger)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Numeric.Natural (Natural)

{- | Registration material derived from one inception message.

The identifier remains available in qb64 form for CLI output while the datum
stores its decoded 32 bytes: the digest of a self-addressing identifier, the
public key of a key-derived one. The event's own digest ('inceptionDigest') is a
separate value: it is the identifier only for a self-addressing prefix.
-}
data InceptionExport = InceptionExport
    { inceptionAid :: !Text
    , inceptionKind :: !PrefixKind
    , inceptionDigest :: !ByteString
    -- ^ the event's own SAID, 32 raw bytes
    , inceptionDatum :: !KeyStateView
    , inceptionQualified :: !QualifiedIdentity
    -- ^ the signed @i@ and @k@ exactly as spelled, with their derivation codes
    , inceptionEvidence :: !RegistrationEvidence
    }
    deriving stock (Show, Eq)

{- | Rotation material derived from the first @rot@ after an inception.

The KERI event signatures are retained separately because they authenticate
the exact @rot@ bytes but are not the Cardano-specific, outref-bound
@AdvanceMessage@ signatures consumed in 'aeCtrlSigs'.
-}
data RotationExport = RotationExport
    { rotationAid :: !Text
    , rotationDatum :: !KeyStateView
    , rotationEvidence :: !AdvanceEvidence
    , rotationOutgoingReceipts :: ![(Int, ByteString)]
    , rotationEventSignatures :: ![(Int, ByteString)]
    }
    deriving stock (Show, Eq)

data RotationEvent = RotationEvent
    { rotationType :: !Text
    , rotationDigest :: !Text
    , rotationEventAid :: !Text
    , rotationSequence :: !Integer
    , rotationPrior :: !Text
    , rotationCurrentThreshold :: !Threshold
    , rotationCurrentKeys :: ![Text]
    , rotationNextThreshold :: !Threshold
    , rotationNextKeys :: ![Text]
    , rotationToad :: !Integer
    , rotationWitnessCuts :: ![Text]
    , rotationWitnessAdds :: ![Text]
    }

instance FromJSON RotationEvent where
    parseJSON = withObject "KERI rotation event" $ \o -> do
        rotationType <- o .: "t"
        rotationDigest <- o .: "d"
        rotationEventAid <- o .: "i"
        rotationSequence <- o .: "s" >>= parseCount
        rotationPrior <- o .: "p"
        rotationCurrentThreshold <- o .: "kt" >>= parseThreshold
        rotationCurrentKeys <- o .: "k"
        rotationNextThreshold <- o .: "nt" >>= parseThreshold
        rotationNextKeys <- o .: "n"
        rotationToad <- o .: "bt" >>= parseCount
        rotationWitnessCuts <- o .: "br"
        rotationWitnessAdds <- o .: "ba"
        pure RotationEvent{..}

{- | Parse the first complete inception message in a @kli export@ stream.

The event is read from its exact bytes by the structural decoder; no position
is searched for and none is kept. The function rejects non-inception events,
any event the decoder refuses (framing, field order, grammar), an identifier
that is not bound to its prefix kind (a basic prefix is the sole signing key
with numeric threshold one and a non-transferable one carries no next keys,
witnesses or seals; a self-addressing prefix is the digest of the signed body),
unsupported indexed-signature encodings, missing signature groups, invalid qb64
material, and an own SAID that does not bind the exact event bytes.
-}
parseInceptionExport :: ByteString -> Either String InceptionExport
parseInceptionExport stream = do
    (raw, attachments, _) <- splitMessage stream
    (controllerSignatures, witnessReceipts, _) <-
        parseAttachments attachments
    when (null controllerSignatures) $
        Left "KEL inception has no controller indexed signatures"
    inceptionFromEvent raw controllerSignatures witnessReceipts

{- | The registration material of one inception from its exact signed bytes and its
indexed attachments. This is the one construction of an 'InceptionExport': the
stream reader above and every fixture or test that already holds the attachments
come through it, so the decoder, the prefix binding and the own-SAID check apply
to each. The attachments are not judged here; the registration predicate does.
-}
inceptionFromEvent ::
    ByteString ->
    [(Int, ByteString)] ->
    [(Int, ByteString)] ->
    Either String InceptionExport
inceptionFromEvent raw controllerSignatures witnessReceipts = do
    event <-
        first (("KEL inception failed total parse: " <>) . show) $
            decodeEstablishmentEvent raw
    unless (deeVariant event == VariantIcp) $
        Left "KEL first event is not an icp inception"
    kind <-
        first (("KEL inception prefix binding refused: " <>) . show) $
            verifyPrefixBinding event
    let text = TE.decodeUtf8
    sequenceNumber <- countOfEventField event "s" (deeSeq event)
    toad <- countOfEventField event "bt" (deeBt event)
    aid <- decodeIdentifier "i" (text (deeAid event))
    digest <- decodeSelfAddressing "d" (text (deeSaid event))
    unless (blake3Hash (deeSaidPreimage event) == digest) $
        Left "KEL inception SAID does not bind the exact event bytes"
    currentThreshold <- thresholdOfField event "kt" (deeKt event)
    -- the datum carries the weights as signed: a signed 2/4 is the pair (2,4)
    nextThreshold <- thresholdOfField event "nt" (deeNt event)
    currentKeys <- traverse (decodePublicKey "k" . text) (deeK event)
    nextKeys <- traverse (decodeSelfAddressing "n" . text) (deeN event)
    witnesses <- traverse (decodePublicKey "b" . text) (deeB event)
    let evidence =
            RegistrationEvidence
                { reEventBytes = raw
                , reCtrlSigs = controllerSignatures
                , reWitReceipts = witnessReceipts
                }
        datum =
            KeyStateView
                { cdCesrAid = aid
                , cdCurKeys = currentKeys
                , cdCurThreshold = currentThreshold
                , cdNextKeys = nextKeys
                , cdNextThreshold = nextThreshold
                , cdWitnesses = witnesses
                , cdToad = toad
                , cdSeq = 0
                , cdNativeSn = sequenceNumber
                }
    pure
        InceptionExport
            { inceptionAid = text (deeAid event)
            , inceptionKind = kind
            , inceptionDigest = digest
            , inceptionDatum = datum
            , inceptionQualified =
                QualifiedIdentity
                    { qiAid = deeAid event
                    , qiCurKeys = deeK event
                    }
            , inceptionEvidence = evidence
            }

{- | Parse the first rotation in a complete inception-to-rotation export.

The native KERI event signatures and witness receipts must authenticate the
exact @rot.raw@ bytes. The native signatures are deliberately not copied into
the Cardano-specific controller-signature field.
-}
parseRotationExport :: ByteString -> Either String RotationExport
parseRotationExport stream = do
    inception <- parseInceptionExport stream
    let old = inceptionDatum inception
    (_, _, afterInception) <- splitMessage stream
    when (BS.null afterInception) $
        Left "KEL export has no rotation after inception"
    (raw, attachments, trailing) <- splitMessage afterInception
    unless (BS.all isAsciiWhitespace trailing) $
        Left "KEL export has unsupported messages after the first rotation"
    event <- eitherDecodeStrict' raw
    unless (rotationType event == "rot") $
        Left "KEL second event is not a rot rotation"
    unless (rotationEventAid event == inceptionAid inception) $
        Left "rotation AID does not match inception"
    unless (rotationPrior event == inceptionAid inception) $
        Left "rotation prior digest does not match inception"
    let sequenceNumber = rotationSequence event
    unless (sequenceNumber == cdNativeSn old + 1) $
        Left "rotation native sequence does not immediately follow inception"
    let toad = rotationToad event
    aid <- decodeSelfAddressing "i" (rotationEventAid event)
    digest <- decodeSelfAddressing "d" (rotationDigest event)
    currentKeys <-
        traverse (decodePublicKey "k") (rotationCurrentKeys event)
    nextKeys <-
        traverse (decodeSelfAddressing "n") (rotationNextKeys event)
    witnessCuts <-
        traverse (decodePublicKey "br") (rotationWitnessCuts event)
    witnessAdds <-
        traverse (decodePublicKey "ba") (rotationWitnessAdds event)
    unless
        (map (blake3Hash . qb64Verkey) currentKeys == cdNextKeys old)
        (Left "rotation current keys do not match inception next-key commitments")
    unless
        ( distinct witnessCuts
            && all (`elem` cdWitnesses old) witnessCuts
        )
        (Left "rotation witness cuts are not a distinct subset")
    let survivingWitnesses =
            filter (`notElem` witnessCuts) (cdWitnesses old)
    unless
        ( distinct witnessAdds
            && all (`notElem` witnessCuts) witnessAdds
            && all (`notElem` survivingWitnesses) witnessAdds
        )
        (Left "rotation witness additions are not a valid delta")
    let incomingWitnesses = survivingWitnesses <> witnessAdds
        datum =
            KeyStateView
                { cdCesrAid = aid
                , cdCurKeys = currentKeys
                , cdCurThreshold = rotationCurrentThreshold event
                , cdNextKeys = nextKeys
                , cdNextThreshold = rotationNextThreshold event
                , cdWitnesses = incomingWitnesses
                , cdToad = toad
                , cdSeq = cdSeq old + 1
                , cdNativeSn = sequenceNumber
                }
    either
        (Left . ("rotation successor datum is malformed: " <>) . show)
        Right
        (keyStateWellFormed datum)
    (eventSignatures, witnessReceipts, _) <- parseAttachments attachments
    when (null eventSignatures) $
        Left "KEL rotation has no controller indexed signatures"
    let controllerPositions =
            verifiedPositions currentKeys raw eventSignatures
    unless
        ( evaluate
            (rotationCurrentThreshold event)
            (length currentKeys)
            controllerPositions
        )
        (Left "KEL rotation controller signatures are below threshold")
    -- the prior next rule authorises as the model's Threshold.satisfied does: a declared rule may be admissible and sign nothing
    unless
        ( signingSatisfied
            (cdNextThreshold old)
            (length $ cdNextKeys old)
            controllerPositions
        )
        (Left "KEL rotation signatures do not satisfy the prior next threshold")
    if toad == 0
        then
            unless (null witnessReceipts) $
                Left "KEL witnessless rotation carries unexpected receipts"
        else
            unless
                ( fromIntegral
                    ( IntSet.size $
                        verifiedPositions incomingWitnesses raw witnessReceipts
                    )
                    >= toad
                )
                (Left "KEL rotation witness receipts are below toad")
    digestOffset <- scalarOffset raw "d" (rotationDigest event)
    unless (blake3Hash (blankDigest raw digestOffset) == digest) $
        Left "KEL rotation SAID does not bind the exact event bytes"
    let evidence = AdvanceEvidence raw witnessCuts witnessAdds [] witnessReceipts
    pure
        RotationExport
            { rotationAid = rotationEventAid event
            , rotationDatum = datum
            , rotationEvidence = evidence
            , rotationOutgoingReceipts = []
            , rotationEventSignatures = eventSignatures
            }

splitMessage ::
    ByteString ->
    Either String (ByteString, ByteString, ByteString)
splitMessage stream = do
    let prefix = "{\"v\":\"KERI10JSON"
    unless (prefix `BS.isPrefixOf` stream) $
        Left "KEL does not start with a KERI 1.0 JSON message"
    let encodedSize = BS.take 6 (BS.drop (BS.length prefix) stream)
    size <- parseHexBytes "KERI message size" encodedSize
    when (size <= 0 || size > BS.length stream) $
        Left "KEL embedded event size is out of bounds"
    let (raw, afterEvent) = BS.splitAt size stream
    unless ("_\"" `BS.isInfixOf` BS.take 26 raw) $
        Left "KEL version string is malformed"
    (attachmentQuadlets, afterCounter) <-
        parseCounter "-V" afterEvent
    let attachmentBytes = attachmentQuadlets * 4
    when (BS.length afterCounter < attachmentBytes) $
        Left "KEL attachment group is truncated"
    let (attachments, remaining) =
            BS.splitAt attachmentBytes afterCounter
    pure (raw, attachments, BS.dropWhile isAsciiWhitespace remaining)

parseAttachments ::
    ByteString ->
    Either String ([(Int, ByteString)], [(Int, ByteString)], [(ByteString, ByteString)])
parseAttachments = go Nothing Nothing Nothing
  where
    go controller witness couples rest
        | BS.null rest || "-E" `BS.isPrefixOf` rest =
            Right (fromMaybe [] controller, fromMaybe [] witness, fromMaybe [] couples)
        | "-A" `BS.isPrefixOf` rest = do
            when (isJust controller) $ Left "duplicate controller signature group"
            (count, material) <- parseCounter "-A" rest
            (signatures, remaining) <- parseIndexedSignatures count material
            go (Just signatures) witness couples remaining
        | "-B" `BS.isPrefixOf` rest = do
            when (isJust witness) $ Left "duplicate witness signature group"
            (count, material) <- parseCounter "-B" rest
            (signatures, remaining) <- parseIndexedSignatures count material
            go controller (Just signatures) couples remaining
        | "-C" `BS.isPrefixOf` rest = do
            when (isJust couples) $ Left "duplicate non-transferable receipt group"
            (count, material) <- parseCounter "-C" rest
            (receipts, remaining) <- receiptCouples count material
            go controller witness (Just receipts) remaining
        | otherwise = Left ("unsupported CESR inception attachment: " <> B8.unpack (BS.take 4 rest))

    receiptCouples 0 rest = Right ([], rest)
    receiptCouples n rest = do
        unless ("B" `BS.isPrefixOf` rest) $ Left "receipt couple requires a non-transferable Ed25519 signer"
        (key, material) <- parsePrimitive rest
        (signature, remaining) <- parsePrimitive material
        case (key, signature) of
            (Ed25519PublicKey signer, Ed25519Signature raw) -> do
                (more, trailing) <- receiptCouples (n - 1) remaining
                Right ((signer, raw) : more, trailing)
            _ -> Left "receipt couple requires an Ed25519 signature"

verifiedPositions ::
    [ByteString] ->
    ByteString ->
    [(Int, ByteString)] ->
    IntSet.IntSet
verifiedPositions verkeys message signatures =
    IntSet.fromList
        [ index
        | (index, signature) <- signatures
        , Just verkey <- [atMay verkeys index]
        , verifyEd25519 verkey message signature
        ]

atMay :: [a] -> Int -> Maybe a
atMay values index
    | index < 0 = Nothing
    | otherwise =
        case drop index values of
            value : _ -> Just value
            [] -> Nothing

isAsciiWhitespace :: Word8 -> Bool
isAsciiWhitespace byte =
    byte == 0x09 || byte == 0x0a || byte == 0x0d || byte == 0x20

distinct :: (Eq a) => [a] -> Bool
distinct values = nub values == values

parseCounter :: ByteString -> ByteString -> Either String (Int, ByteString)
parseCounter code bytes = do
    when (BS.length bytes < 4) $
        Left ("truncated CESR counter " <> B8.unpack code)
    unless (code == BS.take 2 bytes) $
        Left ("expected CESR counter " <> B8.unpack code)
    high <- decodeBase64Digit (BS.index bytes 2)
    low <- decodeBase64Digit (BS.index bytes 3)
    pure (high * 64 + low, BS.drop 4 bytes)

parseIndexedSignatures ::
    Int ->
    ByteString ->
    Either String ([(Int, ByteString)], ByteString)
parseIndexedSignatures count bytes = go count bytes []
  where
    go remaining rest acc
        | remaining == 0 = pure (reverse acc, rest)
        | BS.length rest < 88 =
            Left "truncated CESR indexed Ed25519 signature"
        | otherwise = do
            let (token, following) = BS.splitAt 88 rest
            unless (BS.head token == 0x41) $
                Left "unsupported CESR indexed signature code"
            index <- decodeBase64Digit (BS.index token 1)
            signature <- decodeSmallIndexedSignature token
            unless (BS.length signature == 64) $
                Left "CESR indexed Ed25519 signature is not 64 bytes"
            go (remaining - 1) following ((index, signature) : acc)

{- | Decode one bare 88-character CESR indexed Ed25519 signature per line.

This is the public controller-signature interchange accepted by
@ckeri advance@. Human labels from @kli sign@ are rejected so that indexes
cannot be silently reinterpreted.
-}
parseIndexedSignatureLines ::
    ByteString ->
    Either String [(Int, ByteString)]
parseIndexedSignatureLines bytes =
    traverse parseLine nonEmptyLines
  where
    nonEmptyLines =
        filter (not . BS.null) $
            map (BS.dropWhile isAsciiWhitespace . dropTrailingWhitespace) $
                B8.lines bytes
    parseLine line = do
        unless (BS.length line == 88) $
            Left "controller signature line is not one 88-character CESR token"
        (signatures, trailing) <- parseIndexedSignatures 1 line
        unless (BS.null trailing) $
            Left "controller signature line has trailing material"
        case signatures of
            [signature] -> Right signature
            _ -> Left "controller signature line did not decode exactly once"
    dropTrailingWhitespace =
        BS.reverse . BS.dropWhile isAsciiWhitespace . BS.reverse

decodeSmallIndexedSignature :: ByteString -> Either String ByteString
decodeSmallIndexedSignature token = do
    encodedDigits <- traverse decodeBase64Digit (BS.unpack $ BS.drop 2 token)
    let shiftedDigits =
            zipWith
                ( \current following ->
                    ((current .&. 0x03) `shiftL` 4)
                        + (following `shiftR` 2)
                )
                encodedDigits
                (drop 1 encodedDigits <> [0])
    normalized <- BS.pack <$> traverse encodeBase64Digit shiftedDigits
    convertFromBase Base64URLUnpadded normalized

decodeBase64Digit :: Word8 -> Either String Int
decodeBase64Digit byte
    | byte >= 0x41 && byte <= 0x5a =
        pure (fromIntegral byte - 0x41)
    | byte >= 0x61 && byte <= 0x7a =
        pure (fromIntegral byte - 0x61 + 26)
    | byte >= 0x30 && byte <= 0x39 =
        pure (fromIntegral byte - 0x30 + 52)
    | byte == 0x2d = pure 62
    | byte == 0x5f = pure 63
    | otherwise = Left "invalid CESR base64 counter/index digit"

encodeBase64Digit :: Int -> Either String Word8
encodeBase64Digit value
    | value >= 0 && value < 26 = pure (fromIntegral value + 0x41)
    | value < 52 = pure (fromIntegral value - 26 + 0x61)
    | value < 62 = pure (fromIntegral value - 52 + 0x30)
    | value == 62 = pure 0x2d
    | value == 63 = pure 0x5f
    | otherwise = Left "invalid normalized base64 signature digit"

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

asciiRefusal :: String
asciiRefusal = "numeric-text-not-ascii: the text of a numeric field of the event (a sequence number, a signing or next threshold, a weight, a witness threshold) holds a character outside ASCII, which the chain refuses"

-- | Whether the decoder read a field as a JSON number.
isNumber :: DecodedEstablishmentEvent -> ByteString -> Bool
isNumber event name = name `elem` deeNumbers event

-- | A count of the event: its sequence number or witness threshold, as the event spells it.
countOfEventField :: DecodedEstablishmentEvent -> ByteString -> ByteString -> Either String Integer
countOfEventField event name spelling =
    either (Left . ((T.unpack (TE.decodeUtf8 name) <> ": ") <>)) Right (countOfText' (isNumber event name) spelling)

decodeSelfAddressing :: String -> Text -> Either String ByteString
decodeSelfAddressing field text =
    case parsePrimitive (TE.encodeUtf8 text) of
        Right (SelfAddressing raw, rest)
            | BS.null rest -> pure raw
        _ -> Left (field <> " is not one complete E-code qb64 digest")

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

{- | The fourth named refusal (operator, 29 November): the text of a threshold, a weight included, holds no character outside
ASCII. keripy reads such text only because Python's integer and fraction readers skip Unicode spaces and read the digits of any
script; the KERI specification writes thresholds as hexadecimal and fraction strings.
-}
asciiOnly :: Text -> Parser ()
asciiOnly text = unless (T.all isAscii text) (fail asciiRefusal)

parseWeight :: String -> Either String Weight
parseWeight spelling =
    maybe
        (Left "weight is not a fraction of decimal integers")
        (pure . uncurry Weight)
        (fractionOfText spelling)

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

-- ---------------------------------------------------------------------
-- The rotation that follows a live checkpoint
-- ---------------------------------------------------------------------

-- | Why the export does not carry the next rotation of a live checkpoint.
data RotationRefusal
    = -- | the export is not a stream of events this reader reads
      ExportUnreadable !String
    | -- | an event of the export is another identifier's
      RotationOfAnotherIdentifier
    | -- | the events that wrote the checkpoint are not events this reader reads
      WriterUnreadable !String
    | -- | a rotation of the events that wrote the checkpoint names another identifier than the checkpoint's
      WriterOfAnotherIdentifier
    | -- | the rotation offered is an event already installed: its own digest, recomputed, is that of the live writer or of an earlier one
      AlreadyInstalled !ByteString !Integer
    | -- | the key state the writer events project to, at this native sequence, is not the live checkpoint's
      WriterDoesNotProject !Integer
    | -- | the export holds no rotation later than the live checkpoint's
      NoLaterRotation !Integer
    | -- | the rotation's native sequence is not later than the live checkpoint's
      RotationNotLater !Integer !Integer
    | -- | the verified signers do not satisfy the live checkpoint's next threshold over its commitments
      PriorQuorumUnsatisfied
    | -- | the verified signers do not satisfy the rotation's own current threshold
      CurrentQuorumUnsatisfied
    | -- | the witnesses' receipts verified are fewer than the rotation's threshold
      ReceiptQuorumUnsatisfied
    | JointWitnessRefused !String
    | -- | the rotation's own fields are not a rotation the model admits
      RotationMalformed !String
    deriving stock (Eq, Show)

renderRotationRefusal :: RotationRefusal -> String
renderRotationRefusal = \case
    ExportUnreadable why -> "export-unreadable: " <> why
    RotationOfAnotherIdentifier -> "rotation-of-other-identity: an event of the export is of another identifier than the live checkpoint's"
    WriterUnreadable why -> "writer-unreadable: the signed bytes that wrote the live checkpoint are not events this reader reads: " <> why
    WriterOfAnotherIdentifier -> "writer-of-other-identity: a rotation of the events that wrote the live checkpoint names another identifier than the checkpoint's"
    AlreadyInstalled digest sn ->
        "already-installed: the rotation offered is the event of native sequence "
            <> show sn
            <> ", digest "
            <> B8.unpack (qb64Aid digest)
            <> ", which the chain already carries as a writer of the checkpoint"
    WriterDoesNotProject sn ->
        "writer-does-not-project: the signed events that wrote the live checkpoint do not project to its epoch, native sequence "
            <> show sn
            <> " and key state"
    NoLaterRotation sn -> "no-later-rotation: the export holds no rotation later than the live checkpoint's native sequence " <> show sn
    RotationNotLater live signed -> "rotation-not-later: the rotation is of native sequence " <> show signed <> ", the live checkpoint's is " <> show live
    PriorQuorumUnsatisfied ->
        "next-key-commitment: the keys that signed do not satisfy the live checkpoint's next-key threshold over its commitments"
    CurrentQuorumUnsatisfied -> "current-threshold: the keys that signed do not satisfy the rotation's own current threshold"
    JointWitnessRefused reason -> "joint-witness: " <> reason
    ReceiptQuorumUnsatisfied -> "receipt-quorum: the witnesses' receipts verified are fewer than the rotation's threshold"
    RotationMalformed why -> "rotation-malformed: " <> why

-- | The fields every event of an export names.
data EventHeader = EventHeader
    { headerType :: !Text
    , headerDigest :: !Text
    , headerAid :: !Text
    , headerSequence :: !Integer
    -- ^ the native sequence number as the event spells it: a base 16 string as Python reads one, or a JSON number
    }

instance FromJSON EventHeader where
    parseJSON = withObject "KERI event" $ \o ->
        EventHeader <$> o .: "t" <*> o .: "d" <*> o .: "i" <*> (o .: "s" >>= parseCount)

-- | One message of an export: its exact bytes and its attachments.
data StreamEvent = StreamEvent
    { streamRaw :: !ByteString
    , streamHeader :: !EventHeader
    , streamSignatures :: ![(Int, ByteString)]
    , streamReceipts :: ![(Int, ByteString)]
    , streamReceiptCouples :: ![(ByteString, ByteString)]
    }

streamEvents :: ByteString -> Either String [StreamEvent]
streamEvents stream
    | BS.all isAsciiWhitespace stream = Right []
    | otherwise = do
        (raw, attachments, rest) <- splitMessage stream
        (signatures, receipts, couples) <- parseAttachments attachments
        header <- eitherDecodeStrict' raw
        (StreamEvent raw header signatures receipts couples :) <$> streamEvents rest

{- | The key state the signed events that wrote a checkpoint project to: the inception, then each rotation in
order, as the chain's own evidence carries them (the inception of the booking, the rotation of each advance). Every
event's own digest must bind its exact bytes. Nothing is asked of the prior-event field of any event: the chain
checks none (the model's "immediate prior link" premise), so none is read here.
-}
writerState :: [ByteString] -> Either RotationRefusal KeyStateView
writerState = \case
    [] -> Left (WriterUnreadable "no event")
    opening : rotations -> do
        inception <- first (WriterUnreadable . ("inception: " <>)) (inceptionFromEvent opening [] [])
        foldM
            ( \state raw -> do
                header <- first (WriterUnreadable . ("rotation: " <>)) (eitherDecodeStrict' raw)
                unless (headerType header == "rot") $ Left (WriterUnreadable "an event after the inception is not a rotation")
                bindsOwnDigest raw header
                writerAid <- first (WriterUnreadable . ("rotation: " <>)) (decodeSelfAddressing "i" (headerAid header))
                unless (writerAid == cdCesrAid state) $ Left WriterOfAnotherIdentifier
                fst <$> rotationState state raw
            )
            (inceptionDatum inception)
            rotations
  where
    bindsOwnDigest raw header = first WriterUnreadable $ do
        carried <- decodeSelfAddressing "d" (headerDigest header)
        offset <- scalarOffset raw "d" (headerDigest header)
        unless (blake3Hash (blankDigest raw offset) == carried) $
            Left "an event's digest does not bind its exact bytes"

{- | The rotation of an export that follows a live checkpoint, checked against the checkpoint and the events that
wrote it, and nothing else.

The writer events are the signed bytes the chain carries for the checkpoint (see "Cardano.KERI.Deployment.RegistryAdvance"):
they must project to the live checkpoint exactly, its epoch included. The rotation selected is the first of the
export of a later native sequence than the checkpoint's, whatever events stand between: no prior-event field is
compared and no intervening event is authenticated, as the chain compares and authenticates none. It is admitted
as the model's @Duplicity.rotationValid@ admits it: the prior next threshold is evaluated over the live checkpoint's
own commitments by the verified signers whose keys those commitments name (a partial reveal is a subset of them),
and the rotation's current threshold over its own keys.
-}
rotationOverWriter :: KeyStateView -> [ByteString] -> ByteString -> Either RotationRefusal RotationExport
rotationOverWriter live writer stream = do
    projected <- writerState writer
    unless (projected == live) $ Left (WriterDoesNotProject (cdNativeSn live))
    installed <- installedDigests writer
    events <- first ExportUnreadable (streamEvents stream)
    forM_ events $ \event -> do
        aid <- first (RotationMalformed . ("i: " <>)) (decodeSelfAddressing "i" (headerAid (streamHeader event)))
        unless (aid == cdCesrAid live) $ Left RotationOfAnotherIdentifier
    let later event =
            headerType (streamHeader event) == "rot"
                && headerSequence (streamHeader event) > cdNativeSn live
    event <- maybe (Left (replayed installed events)) Right (find later events)
    -- every event is identified by the digest of its own signed bytes: an offered event that is one installed is refused as such
    offered <- first (RotationMalformed . ("the offered rotation's own digest does not compute: " <>)) (offeredDigestOf event)
    forM_ (lookup offered installed) $ \sn -> Left (AlreadyInstalled offered sn)
    (next, evidence) <- rotationStepState live event
    pure
        RotationExport
            { rotationAid = headerAid (streamHeader event)
            , rotationDatum = next
            , rotationEvidence = evidence
            , rotationOutgoingReceipts = []
            , rotationEventSignatures = streamSignatures event
            }
  where
    -- no rotation later than the checkpoint: the export may end at an event the chain already carries
    -- the terminal rotation the export offers: if the chain already carries it, it is named, whichever installed event it is
    replayed installed events =
        case [(digest, sn) | Just terminal <- [lastRotation events], Right digest <- [offeredDigestOf terminal], Just sn <- [lookup digest installed]] of
            (digest, sn) : _ -> AlreadyInstalled digest sn
            [] -> NoLaterRotation (cdNativeSn live)
    lastRotation events = case [event | event <- events, headerType (streamHeader event) == "rot"] of
        [] -> Nothing
        rotations -> Just (last rotations)

{- | Replay the authenticated writer from its signed inception. Each supplied
establishment event must open the corresponding stored bytes, in order.
-}
replayJointWriter :: Natural -> [ByteString] -> [StreamEvent] -> Either RotationRefusal KeyStateView
replayJointWriter bound writer stream = do
    projected <- writerState writer
    let establishments = filter (\e -> headerType (streamHeader e) `elem` ["icp", "rot"]) stream
        opening = take (length writer) establishments
    unless (map streamRaw opening == writer) $ Left (JointWitnessRefused "the export does not open the complete installed writer")
    case opening of
        [] -> Left (JointWitnessRefused "the inception is missing")
        firstEvent : rotations -> do
            inception <- first WriterUnreadable (inceptionFromEvent (streamRaw firstEvent) (streamSignatures firstEvent) (streamReceipts firstEvent))
            let initial = inceptionDatum inception
            witnessedInception inception
            replayed <- foldM (\old e -> fst <$> jointStep bound old e) initial rotations
            unless (replayed == projected) $ Left (WriterDoesNotProject (cdNativeSn projected))
            pure replayed

{- | Validate every establishment in the offered ordinary KEL. The returned
writer can be compared byte for byte with the events that produced an output.
-}
replayJointExport :: Natural -> ByteString -> Either String (InceptionExport, [ByteString], KeyStateView)
replayJointExport bound bytes = do
    opening <- parseInceptionExport bytes
    stream <- streamEvents bytes
    case stream of
        [] -> Left "the inception is missing"
        initial : later -> do
            let belongs event = headerAid (streamHeader event) == headerAid (streamHeader initial)
                kind = headerType . streamHeader
            unless (all (\event -> belongs event && kind event `elem` ["rot", "ixn"]) later) $
                Left "the export must contain one ordinary identifier's inception, rotations and interactions"
            let writer = streamRaw initial : map streamRaw (filter ((== "rot") . kind) later)
            tip <- first renderRotationRefusal (replayJointWriter bound writer stream)
            pure (opening, writer, tip)

-- | The signed opening admitted by the protected booking and replay paths.
witnessedInception :: InceptionExport -> Either RotationRefusal ()
witnessedInception inception = do
    let initial = inceptionDatum inception
        evidence = inceptionEvidence inception
        raw = reEventBytes evidence
        roster = cdWitnesses initial
        tally = cdToad initial
        controllers = verifiedPositions (cdCurKeys initial) raw (reCtrlSigs evidence)
        receipts = verifiedPositions roster raw (reWitReceipts evidence)
    first (WriterUnreadable . show) (eventBinding initial (identitySpelling (inceptionQualified inception)) evidence)
    first (WriterUnreadable . show) (validateInceptionDatum Icp initial)
    unless (distinct roster && tally >= 1 && tally <= toInteger (length roster) && toInteger (IntSet.size receipts) >= tally) $
        Left (JointWitnessRefused "inception requires a witnessed tally and enough verified receipts")
    unless (signingSatisfied (cdCurThreshold initial) (length (cdCurKeys initial)) controllers) $
        Left CurrentQuorumUnsatisfied

{- | For a reachable protected checkpoint, the authenticated spent writer supplies
the predecessor. Only the offered successor needs fresh receipt evidence
(JointWitnessRotation.rotation_iff_advance).
-}
jointRotationOverWriter :: Natural -> KeyStateView -> [ByteString] -> ByteString -> Either RotationRefusal RotationExport
jointRotationOverWriter bound live writer bytes = do
    stream <- first ExportUnreadable (streamEvents bytes)
    result <- rotationOverWriter live writer bytes
    event <-
        maybe (Left (NoLaterRotation (cdNativeSn live))) Right $
            find ((== aeEventBytes (rotationEvidence result)) . streamRaw) stream
    (_, receipts) <- jointStep bound live event
    pure result{rotationOutgoingReceipts = receipts}

jointStep :: Natural -> KeyStateView -> StreamEvent -> Either RotationRefusal (KeyStateView, [(Int, ByteString)])
jointStep bound old event = do
    (next, _) <- rotationStepState old event
    let roster = cdWitnesses old
        retained = [(key, signature) | (i, signature) <- streamReceipts event, Just key <- [atMay (cdWitnesses next) i]]
        verified (key, sig) = do
            i <- elemIndex key roster
            guard (verifyEd25519 key (streamRaw event) sig)
            pure (i, sig)
        outgoing = IntMap.fromList (mapMaybe verified (retained <> streamReceiptCouples event))
        minimumOutgoing = (toInteger (length roster) + toInteger bound) `div` 2 + 1
    unless (distinct roster && toInteger (IntMap.size outgoing) >= minimumOutgoing) $
        Left (JointWitnessRefused ("rotation " <> show (cdNativeSn next) <> " requires " <> show minimumOutgoing <> " distinct predecessor receipts; verified " <> show (IntMap.size outgoing)))
    pure (next, IntMap.toAscList outgoing)

-- | The key state a rotation makes of the state before it: its fields, the witnesses it cuts and adds, one more epoch.
rotationState :: KeyStateView -> ByteString -> Either RotationRefusal (KeyStateView, RotationEvent)
rotationState old raw = do
    let malformed = first RotationMalformed
    rotation <- malformed (eitherDecodeStrict' raw)
    let sequenceNumber = rotationSequence rotation
    unless (cdNativeSn old < sequenceNumber) $ Left (RotationNotLater (cdNativeSn old) sequenceNumber)
    let toad = rotationToad rotation
    currentKeys <- malformed (traverse (decodePublicKey "k") (rotationCurrentKeys rotation))
    nextKeys <- malformed (traverse (decodeSelfAddressing "n") (rotationNextKeys rotation))
    cuts <- malformed (traverse (decodePublicKey "br") (rotationWitnessCuts rotation))
    adds <- malformed (traverse (decodePublicKey "ba") (rotationWitnessAdds rotation))
    unless (not (null currentKeys) && distinct currentKeys && not (null (cdNextKeys old)) && distinct (cdNextKeys old)) $
        Left (RotationMalformed "the keys of the rotation or the commitments of the checkpoint are empty or repeat")
    unless (distinct cuts && all (`elem` cdWitnesses old) cuts) $
        Left (RotationMalformed "the witness cuts are not a distinct subset of the checkpoint's witnesses")
    unless (distinct adds && all (`notElem` cdWitnesses old) adds) $
        Left (RotationMalformed "the witness additions are not distinct and new")
    let datum =
            KeyStateView
                { cdCesrAid = cdCesrAid old
                , cdCurKeys = currentKeys
                , cdCurThreshold = rotationCurrentThreshold rotation
                , cdNextKeys = nextKeys
                , cdNextThreshold = rotationNextThreshold rotation
                , cdWitnesses = filter (`notElem` cuts) (cdWitnesses old) <> adds
                , cdToad = toad
                , cdSeq = cdSeq old + 1
                , cdNativeSn = sequenceNumber
                }
    either (Left . RotationMalformed . ("successor datum: " <>) . show) Right (keyStateWellFormed datum)
    pure (datum, rotation)

-- | The key state a signed rotation makes of the state before it, and its evidence, when the model admits it.
rotationStepState :: KeyStateView -> StreamEvent -> Either RotationRefusal (KeyStateView, AdvanceEvidence)
rotationStepState old event = do
    let raw = streamRaw event
    (datum, rotation) <- rotationState old raw
    currentKeys <- first RotationMalformed (traverse (decodePublicKey "k") (rotationCurrentKeys rotation))
    cuts <- first RotationMalformed (traverse (decodePublicKey "br") (rotationWitnessCuts rotation))
    adds <- first RotationMalformed (traverse (decodePublicKey "ba") (rotationWitnessAdds rotation))
    -- the signers: the positions of the rotation's keys whose signatures verify over the exact bytes
    let verified = verifiedPositions currentKeys raw (streamSignatures event)
        signerCommitments = [blake3Hash (qb64Verkey key) | (position, key) <- zip [0 ..] currentKeys, position `IntSet.member` verified]
        committedSigned = IntSet.fromList [position | (position, commitment) <- zip [0 ..] (cdNextKeys old), commitment `elem` signerCommitments]
        incoming = cdWitnesses datum
        toad = cdToad datum
        receipted = verifiedPositions incoming raw (streamReceipts event)
    unless (signingSatisfied (cdNextThreshold old) (length (cdNextKeys old)) committedSigned) $ Left PriorQuorumUnsatisfied
    unless (signingSatisfied (rotationCurrentThreshold rotation) (length currentKeys) verified) $ Left CurrentQuorumUnsatisfied
    unless (null incoming || toad > 0) $ Left (RotationMalformed "a rotation with witnesses names a receipt threshold of zero")
    unless (fromIntegral (length incoming) >= toad) $ Left (RotationMalformed "the receipt threshold exceeds the witnesses")
    unless (fromIntegral (IntSet.size receipted) >= toad) $ Left ReceiptQuorumUnsatisfied
    unless (toad > 0 || null (streamReceipts event)) $ Left (RotationMalformed "a witnessless rotation carries receipts")
    pure (datum, AdvanceEvidence raw cuts adds [] (streamReceipts event))

{- | Whether the verified positions satisfy a signing rule over @n@ keys as the model's @Threshold.satisfied@ does: a
count is positive and no more than the keys, and a weighted rule spans exactly the keys in its clauses (the
evaluation alone would take a zero count, or a rule over only some of the keys, as met).
-}
signingSatisfied :: Threshold -> Int -> IntSet.IntSet -> Bool
signingSatisfied = satisfied

-- | The digest of an event's own signed bytes, recomputed: the event is identified by it.
recomputedDigest :: ByteString -> EventHeader -> Either String ByteString
recomputedDigest raw header = do
    offset <- scalarOffset raw "d" (headerDigest header)
    pure (blake3Hash (blankDigest raw offset))

-- | The digest of an offered event, recomputed from its bytes; none for an inception, which the chain's own opening identifies.
offeredDigestOf :: StreamEvent -> Either String ByteString
offeredDigestOf event = do
    recomputed <- recomputedDigest (streamRaw event) (streamHeader event)
    carried <- decodeSelfAddressing "d" (headerDigest (streamHeader event))
    unless (recomputed == carried) $ Left "the digest the event carries is not the digest of its exact bytes"
    pure recomputed

-- | The events that wrote a checkpoint, each by the digest of its own signed bytes recomputed, with its native sequence.
installedDigests :: [ByteString] -> Either RotationRefusal [(ByteString, Integer)]
installedDigests = \case
    [] -> Right []
    opening : rotations -> do
        inception <- first (WriterUnreadable . ("inception: " <>)) (inceptionFromEvent opening [] [])
        later <- forM rotations $ \raw -> do
            header <- first (WriterUnreadable . ("rotation: " <>)) (eitherDecodeStrict' raw)
            digest <- first WriterUnreadable (recomputedDigest raw header)
            let sn = headerSequence header
            pure (digest, sn)
        pure ((inceptionDigest inception, 0) : later)
