{- |
Module      : Cardano.KERI.AID.Freshness.Reply
Description : The keripy reply codec of the attestation mint (#731)

A witness-signed key-state reply (keripy @rpy@, route @\/ksn\/\<witness\>@) is compact JSON in a fixed field order, signed
as the exact bytes by the witness's non-transferable key, and follows its body in a CESR stream as one non-transferable
receipt couple (@-CAB@, the witness's qualified key, the Ed25519 signature @0B...@).

The mint carries what the replies of one transaction share once ('Carried') and what differs per reply ('ReplyParts'); the
policy rebuilds each reply's exact bytes from them. This module reads a stream into signed replies ('parseStream'), splits
a reply into the shared and the per-reply parts and rebuilds the signed bytes ('splitReply', 'rebuildBody'), and assembles
the replies of one transaction against the checkpoint's witness list ('assemble'). The layout it accepts is exactly the
one the Aiken policy rebuilds ("cardano_keri\/freshness_mint"): a body that does not rebuild byte for byte from its parts is
refused, never read leniently.
-}
module Cardano.KERI.AID.Freshness.Reply (
    -- * The parts
    Carried (..),
    ReplyParts (..),
    SignedReply (..),

    -- * Reading
    CodecError (..),
    parseStream,
    splitReply,
    rebuildBody,

    -- * Assembling a transaction's replies
    AssembleError (..),
    assemble,
) where

import Cardano.KERI.AID.Checkpoint.Registration (hex6, qb64WitnessVerkey)
import Control.Monad (unless, when)
import Data.Bifunctor (first)
import Data.ByteArray.Encoding (Base (Base64URLUnpadded), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.List (elemIndex, nub, sortOn)
import Numeric (readHex)

-- | What every reply of one transaction states, carried once, as the texts keripy writes (@kt@ and @nt@ as their JSON value: a quoted count or an array).
data Carried = Carried
    { cdS :: !ByteString
    , cdP :: !ByteString
    , cdD :: !ByteString
    , cdEt :: !ByteString
    , cdKt :: !ByteString
    , cdK :: ![ByteString]
    , cdNt :: !ByteString
    , cdN :: ![ByteString]
    , cdBt :: !ByteString
    , cdB :: ![ByteString]
    , cdC :: !ByteString
    , cdEeS :: !ByteString
    , cdEeD :: !ByteString
    , cdBr :: !ByteString
    , cdBa :: !ByteString
    , cdDi :: !ByteString
    }
    deriving stock (Eq, Show)

{- | What differs per reply: the position of the signing witness in the checkpoint's list, the witness's text in the
route, the reply's own digest and date, the first-seen ordinal and date of the state, and the signature.
-}
data ReplyParts = ReplyParts
    { rpPosition :: !Integer
    , rpWitness :: !ByteString
    , rpSaid :: !ByteString
    , rpDt :: !ByteString
    , rpF :: !ByteString
    , rpAdt :: !ByteString
    , rpSignature :: !ByteString
    }
    deriving stock (Eq, Show)

-- | A reply as the witness produced it: the signed body, the witness's qualified text and the raw signature.
data SignedReply = SignedReply
    { srBody :: !ByteString
    , srWitness :: !ByteString
    , srSignature :: !ByteString
    }
    deriving stock (Eq, Show)

-- | Why a stream or a body is not read.
data CodecError
    = -- | the stream does not start with a keripy JSON version string
      BadVersionString
    | -- | the body is longer than what is left of the stream
      TruncatedBody
    | -- | the receipt couple is cut short
      TruncatedReceipt
    | -- | what follows a body is not one non-transferable receipt couple
      BadReceiptCounter
    | -- | the witness text is not a qualified non-transferable Ed25519 key
      BadVerfer
    | -- | the signature text is not a qualified Ed25519 signature
      BadSignature
    | -- | the body is not the layout keripy writes for a key-state reply
      NotKeripyLayout
    deriving stock (Eq, Show)

-- ---------------------------------------------------------
-- Reading a stream
-- ---------------------------------------------------------

versionPrefix :: ByteString
versionPrefix = "{\"v\":\"KERI10JSON"

-- | The size a version string states: the six hexadecimal digits after @KERI10JSON@, then @_"@.
versionSize :: ByteString -> Either CodecError Int
versionSize bytes
    | BS.take 16 bytes == versionPrefix
    , size <- BC.unpack (BS.take 6 (BS.drop 16 bytes))
    , length size == 6
    , [(n, "")] <- readHex size
    , BS.take 2 (BS.drop 22 bytes) == "_\"" =
        Right n
    | otherwise = Left BadVersionString

-- | The signed replies of a CESR stream of key-state replies, each followed by one @-CAB@ receipt couple.
parseStream :: ByteString -> Either CodecError [SignedReply]
parseStream bytes
    | BS.null bytes = Right []
    | otherwise = do
        size <- versionSize bytes
        when (BS.length bytes < size) (Left TruncatedBody)
        let (body, afterBody) = BS.splitAt size bytes
        when (BS.length afterBody < 4) (Left TruncatedReceipt)
        unless (BS.take 4 afterBody == "-CAB") (Left BadReceiptCounter)
        let couple = BS.drop 4 afterBody
        when (BS.length couple < 44 + 88) (Left TruncatedReceipt)
        let (verfer, afterVerfer) = BS.splitAt 44 couple
            (cigar, rest) = BS.splitAt 88 afterVerfer
        unless (nonTransferableKey verfer) (Left BadVerfer)
        signature <- signatureOf cigar
        (SignedReply body verfer signature :) <$> parseStream rest

-- | A 44-character @B@ text whose payload decodes behind a zero padding byte.
nonTransferableKey :: ByteString -> Bool
nonTransferableKey text =
    BS.length text == 44
        && BS.take 1 text == "B"
        && case convertFromBase Base64URLUnpadded (BC.cons 'A' (BS.drop 1 text)) :: Either String ByteString of
            Right raw -> BS.length raw == 33 && BS.take 1 raw == BS.singleton 0
            Left _ -> False

-- | The 64 raw bytes of an @0B@ signature text.
signatureOf :: ByteString -> Either CodecError ByteString
signatureOf cigar
    | BS.length cigar == 88
    , BS.take 2 cigar == "0B"
    , Right raw <- convertFromBase Base64URLUnpadded cigar :: Either String ByteString
    , BS.length raw == 66
    , BS.take 2 raw == BS.pack [0xd0, 0x10] =
        Right (BS.drop 2 raw)
    | otherwise = Left BadSignature

-- ---------------------------------------------------------
-- Splitting and rebuilding a body
-- ---------------------------------------------------------

-- | The separators between the values of a reply body, in order; the value before the first is the reply's own digest.
separators :: [ByteString]
separators =
    [ "\",\"dt\":\""
    , "\",\"r\":\"/ksn/"
    , "\",\"a\":{\"vn\":[1,0],\"i\":\""
    , "\",\"s\":\""
    , "\",\"p\":\""
    , "\",\"d\":\""
    , "\",\"f\":\""
    , "\",\"dt\":\""
    , "\",\"et\":\""
    , "\",\"kt\":"
    , ",\"k\":["
    , "],\"nt\":"
    , ",\"n\":["
    , "],\"bt\":\""
    , "\",\"b\":["
    , "],\"c\":["
    , "],\"ee\":{\"s\":\""
    , "\",\"d\":\""
    , "\",\"br\":["
    , "],\"ba\":["
    , "]},\"di\":\""
    , "\"}}"
    ]

-- | The text between the version string and the first value.
opening :: ByteString
opening = "_\",\"t\":\"rpy\",\"d\":\""

-- | The values between the separators of a body, or nothing when a separator is missing or text trails the end.
valuesOf :: ByteString -> Maybe [ByteString]
valuesOf = go separators
  where
    go [] rest = if BS.null rest then Just [] else Nothing
    go (sep : seps) rest =
        let (value, found) = BS.breakSubstring sep rest
         in if BS.null found then Nothing else (value :) <$> go seps (BS.drop (BS.length sep) found)

-- | A list of quoted texts, without the brackets: @"a","b"@.
unquotedList :: ByteString -> Maybe [ByteString]
unquotedList inner
    | BS.null inner = Just []
    | Just quoted <- BS.stripPrefix "\"" inner >>= BS.stripSuffix "\"" = Just (splitOnSeparator quoted)
    | otherwise = Nothing
  where
    splitOnSeparator t =
        let (before, found) = BS.breakSubstring "\",\"" t
         in if BS.null found then [before] else before : splitOnSeparator (BS.drop 3 found)

-- | The identifier, the shared facts and the per-reply parts of a signed reply (position 0).
splitReply :: SignedReply -> Either CodecError (ByteString, Carried, ReplyParts)
splitReply SignedReply{srBody, srSignature} = do
    afterVersion <- maybe (Left BadVersionString) (Right . BS.drop 6) (BS.stripPrefix versionPrefix srBody)
    rest <- maybe (Left NotKeripyLayout) Right (BS.stripPrefix opening afterVersion)
    values <- maybe (Left NotKeripyLayout) Right (valuesOf rest)
    case values of
        [said, dt, witness, aid, s, p, d, f, adt, et, kt, ks, nt, ns, bt, bs, c, eeS, eeD, br, ba, di] -> do
            k <- maybe (Left NotKeripyLayout) Right (unquotedList ks)
            n <- maybe (Left NotKeripyLayout) Right (unquotedList ns)
            b <- maybe (Left NotKeripyLayout) Right (unquotedList bs)
            let carried = Carried s p d et kt k nt n bt b c eeS eeD br ba di
                parts = ReplyParts 0 witness said dt f adt srSignature
            unless (rebuildBody aid carried parts == srBody) (Left NotKeripyLayout)
            pure (aid, carried, parts)
        _ -> Left NotKeripyLayout

quotedList :: [ByteString] -> ByteString
quotedList = BS.intercalate "," . map (\t -> "\"" <> t <> "\"")

-- | The exact signed bytes from the identifier, the shared facts and the per-reply parts.
rebuildBody :: ByteString -> Carried -> ReplyParts -> ByteString
rebuildBody aid Carried{..} ReplyParts{..} = versionPrefix <> hex6 (BS.length rest + 22) <> rest
  where
    rest =
        BS.concat
            [ opening
            , rpSaid
            , "\",\"dt\":\""
            , rpDt
            , "\",\"r\":\"/ksn/"
            , rpWitness
            , "\",\"a\":{\"vn\":[1,0],\"i\":\""
            , aid
            , "\",\"s\":\""
            , cdS
            , "\",\"p\":\""
            , cdP
            , "\",\"d\":\""
            , cdD
            , "\",\"f\":\""
            , rpF
            , "\",\"dt\":\""
            , rpAdt
            , "\",\"et\":\""
            , cdEt
            , "\",\"kt\":"
            , cdKt
            , ",\"k\":["
            , quotedList cdK
            , "],\"nt\":"
            , cdNt
            , ",\"n\":["
            , quotedList cdN
            , "],\"bt\":\""
            , cdBt
            , "\",\"b\":["
            , quotedList cdB
            , "],\"c\":["
            , cdC
            , "],\"ee\":{\"s\":\""
            , cdEeS
            , "\",\"d\":\""
            , cdEeD
            , "\",\"br\":["
            , cdBr
            , "],\"ba\":["
            , cdBa
            , "]},\"di\":\""
            , cdDi
            , "\"}}"
            ]

-- ---------------------------------------------------------
-- Assembling
-- ---------------------------------------------------------

{- | Why replies cannot be put in one transaction, with the Lean's clause where the Lean has one: @noReplies@,
@duplicateWitness@, @unlistedWitness@, @disagreeingReplies@.
-}
data AssembleError
    = NoRepliesToAssemble
    | SameWitnessTwice
    | WitnessNotListed
    | RepliesDisagree
    | UnreadableReply !CodecError
    deriving stock (Eq, Show)

{- | The replies of one transaction against the raw keys of the checkpoint's witness list: the identifier, the facts they
share and each reply's parts at its witness's position, in position order. The clauses are checked in the Lean's order:
none, a witness twice, a witness the checkpoint does not list, then the facts.
-}
assemble :: [ByteString] -> [SignedReply] -> Either AssembleError (ByteString, Carried, [ReplyParts])
assemble _ [] = Left NoRepliesToAssemble
assemble listed replies = do
    let witnesses = map srWitness replies
        texts = map qb64WitnessVerkey listed
    when (length (nub witnesses) /= length witnesses) (Left SameWitnessTwice)
    when (any (`notElem` texts) witnesses) (Left WitnessNotListed)
    split <- traverse (first UnreadableReply . splitReply) replies
    let positioned =
            [ (aid, carried, parts{rpPosition = position})
            | (reply, (aid, carried, parts)) <- zip replies split
            , Just index <- [elemIndex (srWitness reply) texts]
            , let position = fromIntegral index
            ]
    case positioned of
        [] -> Left NoRepliesToAssemble
        ((aid, carried, _) : _) -> do
            when (any (\(a, c, _) -> a /= aid || c /= carried) positioned) (Left RepliesDisagree)
            when (any (\(_, _, p) -> rpWitness p `notElem` texts) positioned) (Left (UnreadableReply NotKeripyLayout))
            pure (aid, carried, sortOn rpPosition [p | (_, _, p) <- positioned])
