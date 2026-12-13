{- |
Module      : Cardano.KERI.AID.Freshness.Reply
Description : The keripy reply codec of the attestation mint (#731)

SKELETON: the types are final, the codec is not written yet.
-}
module Cardano.KERI.AID.Freshness.Reply (
    Carried (..),
    ReplyParts (..),
    SignedReply (..),
    CodecError (..),
    AssembleError (..),
    parseStream,
    splitReply,
    rebuildBody,
    assemble,
) where

import Data.ByteString (ByteString)

-- | What every reply of one transaction states, carried once, as the texts keripy writes.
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

-- | What differs per reply.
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
    = NotImplemented
    | BadVersionString
    | TruncatedBody
    | TruncatedReceipt
    | BadReceiptCounter
    | BadVerfer
    | BadSignature
    | NotKeripyLayout
    deriving stock (Eq, Show)

-- | Why replies cannot be put in one transaction, in the Lean's names where the Lean has one.
data AssembleError
    = NoRepliesToAssemble
    | SameWitnessTwice
    | WitnessNotListed
    | RepliesDisagree
    | UnreadableReply !CodecError
    deriving stock (Eq, Show)

-- | The signed replies of a CESR stream.
parseStream :: ByteString -> Either CodecError [SignedReply]
parseStream _ = Left NotImplemented

-- | The identifier, the carried facts and the per-reply parts (position 0) of a signed reply.
splitReply :: SignedReply -> Either CodecError (ByteString, Carried, ReplyParts)
splitReply _ = Left NotImplemented

-- | The exact signed bytes from the identifier, the carried facts and the per-reply parts.
rebuildBody :: ByteString -> Carried -> ReplyParts -> ByteString
rebuildBody _ _ _ = mempty

-- | Replies to the redeemer parts, against the raw keys of the checkpoint's witness list.
assemble :: [ByteString] -> [SignedReply] -> Either AssembleError (ByteString, Carried, [ReplyParts])
assemble _ _ = Left NoRepliesToAssemble
