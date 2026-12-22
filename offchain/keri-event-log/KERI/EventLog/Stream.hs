{- |
Module      : KERI.EventLog.Stream
Description : The messages of a KERI event stream, their attachments and their headers

A @kli export@ stream is a run of framed KERI 1.0 JSON messages, each followed by a CESR attachment group. This module
splits the stream into the exact event bytes and their indexed signatures, witness receipts and receipt couples, and reads
the header every event names. It judges no event: signatures are not verified and no field is checked beyond its grammar.

A witness answers with the key event log and then the reply messages (@rpy@) that carry its own endpoints; the replies
are framed like events but are not key events, and the log ends where they begin.

An indexed signature is read as the CESR table spells it: the Ed25519 codes @A@ and @B@ (one index character) and @2A@
and @2B@ (two index characters, then two of the prior-next index). @A@ and @2A@ appear in both key lists (the current
keys and the prior event's next keys), @B@ and @2B@ in the current list only. Every other indexed code is refused by
name with the event that carries it.
-}
module KERI.EventLog.Stream (
    StreamEvent (..),
    EventHeader (..),
    IndexedSignature (..),
    streamEvents,
    streamSignatures,
    streamReceipts,
    indexedPair,
    splitMessage,
    parseAttachments,
    isAsciiWhitespace,
    eventName,
) where

import Control.Monad (unless, when)
import Data.Aeson (
    FromJSON (..),
    Value (Object),
    eitherDecodeStrict',
    withObject,
    (.:),
 )
import Data.Bifunctor (first)
import Data.Bits (shiftL, shiftR, (.&.))
import Data.ByteArray.Encoding (
    Base (Base64URLUnpadded),
    convertFromBase,
 )
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Maybe (fromMaybe, isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word8)
import KERI.CESR (
    Primitive (..),
    parsePrimitive,
 )
import KERI.EventLog.Fields (parseCount, parseHexBytes)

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

{- | The attachments of an event: its controller signatures, its witness receipts and its receipt couples. The event is
named in every refusal by its type and sequence number, so that a signature the reader does not read is found in the log.
-}
parseAttachments ::
    ByteString ->
    ByteString ->
    Either String ([IndexedSignature], [IndexedSignature], [(ByteString, ByteString)])
parseAttachments raw attachments = do
    header <- first ("event: " <>) (eitherDecodeStrict' raw)
    attachmentsOf header attachments

attachmentsOf ::
    EventHeader ->
    ByteString ->
    Either String ([IndexedSignature], [IndexedSignature], [(ByteString, ByteString)])
attachmentsOf header = first ((eventName header <> ": ") <>) . go Nothing Nothing Nothing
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

-- | An event as its log names it: its type, its sequence number and the identifier it belongs to.
eventName :: EventHeader -> String
eventName header =
    T.unpack (headerType header) <> " s " <> show (headerSequence header) <> " of " <> T.unpack (headerAid header)

isAsciiWhitespace :: Word8 -> Bool
isAsciiWhitespace byte =
    byte == 0x09 || byte == 0x0a || byte == 0x0d || byte == 0x20

parseCounter :: ByteString -> ByteString -> Either String (Int, ByteString)
parseCounter code bytes = do
    when (BS.length bytes < 4) $
        Left ("truncated CESR counter " <> B8.unpack code)
    unless (code == BS.take 2 bytes) $
        Left ("expected CESR counter " <> B8.unpack code)
    high <- decodeBase64Digit (BS.index bytes 2)
    low <- decodeBase64Digit (BS.index bytes 3)
    pure (high * 64 + low, BS.drop 4 bytes)

{- | An indexed Ed25519 signature as keripy writes it.

The current index selects the signing key among the keys of the event that carries the signature. The prior-next index
is present for the codes that appear in both lists (@A@, where it is the current index, and @2A@, where it is its own
field) and absent for the codes of the current list alone (@B@, @2B@).
-}
data IndexedSignature = IndexedSignature
    { signatureCode :: !ByteString
    , signatureCurrentIndex :: !Int
    , signaturePriorNextIndex :: !(Maybe Int)
    , signatureRaw :: !ByteString
    -- ^ the 64 signature bytes
    }
    deriving stock (Eq, Show)

-- | The current index and the signature of each controller signature of an event: what the advance carries.
streamSignatures :: StreamEvent -> [(Int, ByteString)]
streamSignatures = map indexedPair . streamControllerSignatures

-- | The index and the signature of each witness receipt of an event.
streamReceipts :: StreamEvent -> [(Int, ByteString)]
streamReceipts = map indexedPair . streamWitnessSignatures

-- | The current index and the signature bytes of an indexed signature.
indexedPair :: IndexedSignature -> (Int, ByteString)
indexedPair signature = (signatureCurrentIndex signature, signatureRaw signature)

parseIndexedSignatures ::
    Int ->
    ByteString ->
    Either String ([IndexedSignature], ByteString)
parseIndexedSignatures count bytes = go count bytes []
  where
    go remaining rest acc
        | remaining == 0 = pure (reverse acc, rest)
        | otherwise = do
            (signature, following) <- indexedSignature rest
            go (remaining - 1) following (signature : acc)

-- | The layout of an indexed signature code: the characters of its index, whether it has a prior-next index, its length.
data Layout = Layout
    { layoutIndexSize :: !Int
    , layoutPriorNext :: !Bool
    , layoutLength :: !Int
    }

-- | The codes of keripy's indexer table: the layout of those read, the name of the others.
indexedCodes :: [(ByteString, Either String Layout)]
indexedCodes =
    [ ("A", Right (Layout 1 True 88))
    , ("B", Right (Layout 1 False 88))
    , ("2A", Right (Layout 2 True 92))
    , ("2B", Right (Layout 2 False 92))
    , ("C", Left "ECDSA secp256k1, both lists")
    , ("D", Left "ECDSA secp256k1, current list only")
    , ("E", Left "ECDSA secp256r1, both lists")
    , ("F", Left "ECDSA secp256r1, current list only")
    , ("0A", Left "Ed448, both lists")
    , ("0B", Left "Ed448, current list only")
    , ("2C", Left "ECDSA secp256k1, both lists")
    , ("2D", Left "ECDSA secp256k1, current list only")
    , ("2E", Left "ECDSA secp256r1, both lists")
    , ("2F", Left "ECDSA secp256r1, current list only")
    , ("3A", Left "Ed448, both lists")
    , ("3B", Left "Ed448, current list only")
    ]

indexedSignature :: ByteString -> Either String (IndexedSignature, ByteString)
indexedSignature rest = do
    when (BS.null rest) $ Left "truncated CESR indexed signature"
    -- a digit starts a two character code, a letter a one character code
    let code = BS.take (if BS.head rest >= 0x30 && BS.head rest <= 0x39 then 2 else 1) rest
    layout <- case lookup code indexedCodes of
        Just (Right known) -> Right known
        Just (Left name) -> Left ("unsupported CESR indexed signature code " <> B8.unpack code <> " (" <> name <> ")")
        Nothing -> Left ("unsupported CESR indexed signature code " <> B8.unpack code)
    when (BS.length rest < layoutLength layout) $
        Left ("truncated CESR indexed Ed25519 signature of code " <> B8.unpack code)
    let (token, following) = BS.splitAt (layoutLength layout) rest
        afterCode = BS.drop (BS.length code) token
        (indexChars, afterIndex) = BS.splitAt (layoutIndexSize layout) afterCode
        -- the code of two characters has an index field of two, then the other index of two: the small code has the one index
        (otherChars, material)
            | BS.length code == 1 = (BS.empty, afterIndex)
            | otherwise = BS.splitAt 2 afterIndex
    current <- indexField code "current index" indexChars
    priorNext <-
        if not (layoutPriorNext layout)
            then do
                other <- indexField code "other index" otherChars
                unless (other == 0) $
                    Left ("CESR indexed signature code " <> B8.unpack code <> " of the current list alone names a prior-next index " <> show other)
                pure Nothing
            else
                Just
                    <$> if BS.length code == 1 then pure current else indexField code "prior-next index" otherChars
    signature <-
        first (\why -> "CESR indexed signature code " <> B8.unpack code <> ": the signature is not base 64 (" <> why <> ")") (decodeIndexedSignature material)
    unless (BS.length signature == 64) $
        Left "CESR indexed Ed25519 signature is not 64 bytes"
    pure (IndexedSignature code current priorNext signature, following)

-- | An index field of a signature of the code given, read as base 64 digits: what it is refused with names the code, the field and its characters.
indexField :: ByteString -> String -> ByteString -> Either String Int
indexField code field chars =
    first
        (const ("CESR indexed signature code " <> B8.unpack code <> ": the " <> field <> " field " <> show (B8.unpack chars) <> " is not base 64"))
        (decodeIndex chars)

-- | The index spelled by base 64 digits, the first the most significant.
decodeIndex :: ByteString -> Either String Int
decodeIndex = fmap (foldl' (\acc digit -> acc * 64 + digit) 0) . traverse decodeBase64Digit . BS.unpack

decodeIndexedSignature :: ByteString -> Either String ByteString
decodeIndexedSignature material = do
    encodedDigits <- traverse decodeBase64Digit (BS.unpack material)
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

-- | A message of a stream: a key event, or a reply (@rpy@), which is framed like one and is not.
data Message = KeyEvent EventHeader | Reply

instance FromJSON Message where
    parseJSON = withObject "KERI message" $ \o -> do
        kind <- o .: "t"
        if (kind :: Text) == "rpy"
            then pure Reply
            else KeyEvent <$> parseJSON (Object o)

-- | One message of an export: its exact bytes and its attachments.
data StreamEvent = StreamEvent
    { streamRaw :: !ByteString
    , streamHeader :: !EventHeader
    , streamControllerSignatures :: ![IndexedSignature]
    , streamWitnessSignatures :: ![IndexedSignature]
    , streamReceiptCouples :: ![(ByteString, ByteString)]
    }

{- | The key events of a stream. The replies a witness appends after them are read to their end and left out; a key event
after a reply is refused, so that nothing of the log is passed over unread.
-}
streamEvents :: ByteString -> Either String [StreamEvent]
streamEvents = events False
  where
    events replied stream
        | BS.all isAsciiWhitespace stream = Right []
        | otherwise = do
            (raw, attachments, rest) <- splitMessage stream
            message <- eitherDecodeStrict' raw
            case message of
                Reply -> events True rest
                KeyEvent header -> do
                    when replied $
                        Left (eventName header <> ": a key event follows a reply message")
                    (signatures, receipts, couples) <- attachmentsOf header attachments
                    (StreamEvent raw header signatures receipts couples :) <$> events False rest
