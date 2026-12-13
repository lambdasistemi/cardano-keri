{- |
Module      : Cardano.KERI.AID.Freshness
Description : The consumer check library of checkpoint freshness (#731)

The consumer check library of checkpoint freshness (#731). Token name only so far:
every verdict is still a refusal.
-}
module Cardano.KERI.AID.Freshness (
    Keys (..),
    Attestation (..),
    PresentedAttestation (..),
    Requirement (..),
    Comparison (..),
    Refusal (..),
    leanName,
    Consumer (..),
    attestationDomain,
    attestationData,
    serialiseAttestation,
    attestationName,
    fresh,
    walletRequirement,
    walletFresh,
) where

import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Consumer (ObservedOutput)
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Data.ByteString (ByteString)
import PlutusCore.Data (Data (..))

-- | Key digests with their threshold, as the version 2 datum's key material holds them.
data Keys = Keys
    { keyDigests :: ![ByteString]
    , keyThreshold :: !Data
    }
    deriving stock (Eq, Show)

-- | Lean @Attestation@.
data Attestation = Attestation
    { atS :: !Integer
    , atD :: !ByteString
    , atEe :: !Integer
    , atK :: !Keys
    , atN :: !Keys
    , atAttestedAt :: !Integer
    , atCount :: !Integer
    }
    deriving stock (Eq, Show)

-- | The attestation with the registry and the identifier it is for.
data PresentedAttestation = PresentedAttestation
    { paRegistry :: !ByteString
    , paAid :: !ByteString
    , paAttestation :: !Attestation
    }
    deriving stock (Eq, Show)

-- | Lean @Requirement@.
data Requirement = Requirement
    { rqMinCount :: !Integer
    , rqMaxAge :: !Integer
    }
    deriving stock (Eq, Show)

-- | Lean @Comparison@, with the log entry the latest-event comparison reads.
data Comparison
    = Establishment
    | LatestEvent !Integer !(Maybe ByteString)
    deriving stock (Eq, Show)

-- | The refusals of Lean @fresh@.
data Refusal
    = NoAttestation
    | NotMinted
    | NotCheckpointState
    | NotLatestEvent
    | TooFewWitnesses
    | TooOld
    deriving stock (Eq, Show, Enum, Bounded)

-- | The name the Lean gives the refusal.
leanName :: Refusal -> String
leanName = \case
    NoAttestation -> "noAttestation"
    NotMinted -> "notMinted"
    NotCheckpointState -> "notCheckpointState"
    NotLatestEvent -> "notLatestEvent"
    TooFewWitnesses -> "tooFewWitnesses"
    TooOld -> "tooOld"

-- | What the consuming contract fixes: the attestation policy and the registry's name.
data Consumer = Consumer
    { cnPolicy :: !ByteString
    , cnRegistry :: !ByteString
    }
    deriving stock (Eq, Show)

-- | The domain tag of the token name (D1).
attestationDomain :: ByteString
attestationDomain = "cardano-keri/freshness-attestation/v1"

keysData :: Keys -> Data
keysData Keys{..} = Constr 0 [List (map B keyDigests), keyThreshold]

-- | The D1 record of the facts, as Plutus Data.
attestationData :: PresentedAttestation -> Data
attestationData PresentedAttestation{paAttestation = Attestation{..}, ..} =
    Constr
        0
        [ B attestationDomain
        , B paRegistry
        , B paAid
        , I atS
        , B atD
        , I atEe
        , keysData atK
        , keysData atN
        , I atAttestedAt
        , I atCount
        ]

-- | The canonical serialisation the token name hashes.
serialiseAttestation :: PresentedAttestation -> ByteString
serialiseAttestation = canonicalCborData . attestationData

-- | The name of the token that carries the attestation (D1).
attestationName :: PresentedAttestation -> ByteString
attestationName = blake2b_256 . serialiseAttestation

-- | Lean @fresh@.
fresh ::
    Consumer ->
    Maybe Requirement ->
    Comparison ->
    Integer ->
    Maybe PresentedAttestation ->
    Data ->
    [ObservedOutput] ->
    Either Refusal ()
fresh _ _ _ _ _ _ _ = Left NoAttestation

-- | The requirement of a wallet whose window is @w@ minutes.
walletRequirement :: Integer -> Requirement
walletRequirement _ = Requirement (-1) (-1)

-- | The wallet consumer: @fresh@ with the wallet's requirement and the establishment comparison.
walletFresh ::
    Consumer ->
    Integer ->
    Integer ->
    Maybe PresentedAttestation ->
    Data ->
    [ObservedOutput] ->
    Either Refusal ()
walletFresh _ _ _ _ _ _ = Left NoAttestation
