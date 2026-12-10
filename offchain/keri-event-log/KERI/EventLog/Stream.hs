{- |
Module      : KERI.EventLog.Stream
Description : The messages of a KERI event stream, their attachments and their headers

A @kli export@ stream is a run of framed KERI 1.0 JSON messages, each followed by a CESR attachment group. This module
splits the stream into the exact event bytes and their indexed signatures, witness receipts and receipt couples, and reads
the header every event names. It judges no event: signatures are not verified and no field is checked beyond its grammar.
-}
module KERI.EventLog.Stream (
    StreamEvent (..),
    EventHeader (..),
    streamEvents,
    splitMessage,
    parseAttachments,
    isAsciiWhitespace,
) where

import Control.Monad (unless, when)
import Data.Aeson (
    FromJSON (..),
    eitherDecodeStrict',
    withObject,
    (.:),
 )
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
