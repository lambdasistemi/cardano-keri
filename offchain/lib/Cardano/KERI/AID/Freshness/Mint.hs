{- |
Module      : Cardano.KERI.AID.Freshness.Mint
Description : The attestation minting policy, in Haskell (#731)

SKELETON: the types are final, the check is not written yet.
-}
module Cardano.KERI.AID.Freshness.Mint (
    MintRedeemer (..),
    MintRefusal (..),
    chainName,
    mintVerdict,
) where

import Cardano.KERI.AID.Consumer (ObservedOutput)
import Cardano.KERI.AID.Freshness (PresentedAttestation)
import Cardano.KERI.AID.Freshness.Reply (Carried, ReplyParts)
import Data.ByteString (ByteString)

-- | The redeemer of a mint: the registry's seed, the identifier, the facts and the replies.
data MintRedeemer = MintRedeemer
    { rdSeed :: !(ByteString, Integer)
    , rdAid :: !ByteString
    , rdCarried :: !Carried
    , rdReplies :: ![ReplyParts]
    }
    deriving stock (Eq, Show)

-- | The refusals of the chain, in the order the policy checks them.
data MintRefusal
    = ExpiredValidity
    | NoReplies
    | ReplyNotHeld
    | DuplicateWitness
    | NotCheckpointState
    | UnlistedWitness
    | FutureDated
    | MalformedReply
    deriving stock (Eq, Show, Enum, Bounded)

-- | The refusal in the Lean's spelling.
chainName :: MintRefusal -> String
chainName = \case
    ExpiredValidity -> "expiredValidity"
    NoReplies -> "noReplies"
    ReplyNotHeld -> "replyNotHeld"
    DuplicateWitness -> "duplicateWitness"
    NotCheckpointState -> "notCheckpointState"
    UnlistedWitness -> "unlistedWitness"
    FutureDated -> "futureDated"
    MalformedReply -> "malformedReply"

{- | Lean @Action.mint@ over a redeemer, the reference inputs and the upper bound of the validity range in POSIX
milliseconds (none: no finite upper bound). The state policy and the application policy are the policy's parameters.
-}
mintVerdict ::
    ByteString ->
    ByteString ->
    MintRedeemer ->
    [ObservedOutput] ->
    Maybe Integer ->
    Either MintRefusal PresentedAttestation
mintVerdict _ _ _ _ _ = Left MalformedReply
