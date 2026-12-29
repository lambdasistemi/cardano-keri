{- |
Module      : Cardano.KERI.AID.Freshness
Description : The consumer check library of checkpoint freshness (#731)

The Lean @CardanoKeri.Freshness.fresh@ (@lean\/CardanoKeri\/Freshness\/Machine.lean@) over an attestation's facts, the
checkpoint a consumer reads, its own requirement and the transaction's upper validity bound, and the name of the token
that carries an attestation. The Aiken module @cardano_keri\/freshness@ is the same check byte for byte; generated
vectors pin both.

The words are the Lean's: 'Attestation', 'Requirement', 'Comparison', the six refusals of @fresh@ as 'Refusal', and
'fresh' itself. The library is a pure read: a token is only looked for among the outputs it is handed, and neither its
holder, its datum nor whether it is an input or a reference input is read.

The technical choices, declared on the design page (@docs\/design\/checkpoint-freshness.md@, "Technical choices and the
consumer check library") before this code relies on them:

* The token name: BLAKE2b-256 of the canonical serialisation of one Plutus Data record,
  @Constr 0 [domain, registry, aid, s, d, ee, k, n, attestedAt, count]@, where @domain@ is the byte string
  @cardano-keri\/freshness-attestation\/v1@, @k@ and @n@ are @Constr 0 [digests, threshold]@, the digests a list of
  byte strings and the threshold the datum's own Data. Protocol surface.
* Time: @atAttestedAt@ and the upper bound are POSIX milliseconds, 'rqMaxAge' a duration in milliseconds. A
  transaction without a finite upper bound cannot be judged; its consumer refuses it before calling 'fresh'.
* Minted: an output among the given outputs holds a positive quantity of the asset (attestation policy, the token
  name).
* Names the checkpoint state: the attestation's registry is the consumer's, its identifier and its @ee@, @k@ and
  @n@ are the version 2 live-checkpoint datum's @aid@, @sn@ and key material (current keys with their threshold, next-key digests
  with their threshold). A datum that does not decode as a live-checkpoint checkpoint is the Lean's @checkpointState = none@.
* Binding by content: the attestation is bound by its facts, not by an output reference.

The checkpoint passed in is the datum of the output the consumer has already authenticated
("Cardano.KERI.AID.Consumer"); nothing here checks the address or the representative asset.
-}
module Cardano.KERI.AID.Freshness (
    -- * The facts
    Keys (..),
    Attestation (..),
    PresentedAttestation (..),

    -- * The consumer's requirement
    Requirement (..),
    Comparison (..),
    Consumer (..),

    -- * The verdict
    Refusal (..),
    leanName,
    fresh,
    walletRequirement,
    walletFresh,

    -- * The checkpoint a consumer reads
    Position (..),
    livePosition,

    -- * The token name (the token-name encoding)
    attestationDomain,
    attestationData,
    serialiseAttestation,
    attestationName,
) where

import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Consumer (
    ObservedOutput (..),
    boolOf,
    bytesOf,
    keyMaterialShape,
    natOf,
 )
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Data.ByteString (ByteString)
import PlutusCore.Data (Data (..))

{- | Key digests with their threshold, as the version 2 datum's key material holds them. The threshold is the datum's
own Data, compared and hashed as the Data.
-}
data Keys = Keys
    { keyDigests :: ![ByteString]
    , keyThreshold :: !Data
    }
    deriving stock (Eq, Show)

{- | Lean @Attestation@: @s@ and @d@ name the latest event, @ee@ the establishment event, @k@ its current keys, @n@
its next-key digests, @attestedAt@ the oldest reply's date and @count@ the distinct witnesses.
-}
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

-- | An attestation with the registry and the identifier it is for.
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

{- | Lean @Comparison@. The latest-event comparison carries the position the consumer reads and the said of the log's
event there (none: no such event).
-}
data Comparison
    = Establishment
    | LatestEvent !Integer !(Maybe ByteString)
    deriving stock (Eq, Show)

-- | What the consuming contract fixes: the attestation policy and the registry's name.
data Consumer = Consumer
    { cnPolicy :: !ByteString
    , cnRegistry :: !ByteString
    }
    deriving stock (Eq, Show)

-- | The refusals of Lean @fresh@, in the order it checks them.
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

-- | The domain tag of the token name.
attestationDomain :: ByteString
attestationDomain = "cardano-keri/freshness-attestation/v1"

keysData :: Keys -> Data
keysData Keys{..} = Constr 0 [List (map B keyDigests), keyThreshold]

-- | The record of the facts the token name hashes, as Plutus Data.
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

-- | The name of the token that carries the attestation.
attestationName :: PresentedAttestation -> ByteString
attestationName = blake2b_256 . serialiseAttestation

{- | What the library reads of a live-checkpoint checkpoint: its identifier, the establishment event's position, the key material of
that event, and its witness list (raw keys) with the witness threshold.
-}
data Position = Position
    { psAid :: !ByteString
    , psSn :: !Integer
    , psK :: !Keys
    , psN :: !Keys
    , psWitnesses :: ![ByteString]
    , psToad :: !Integer
    }

{- | The checkpoint as a version 2 live-checkpoint datum, total: every shape error anywhere, including inside the key material,
and the convicted form give 'Nothing' (the Lean's @checkpointState = none@).
-}
livePosition :: Data -> Maybe Position
livePosition = \case
    Constr
        1
        [ Constr
                0
                [aid, sn, epoch, poisoned, frozen, bornAt, refundTo, toppedUp, keys@(Constr 0 [List ck, ct, List nk, nt, List wk, toad])]
            ] -> do
            psAid <- bytesOf aid
            psSn <- natOf sn
            _ <- natOf epoch
            _ <- boolOf poisoned
            _ <- boolOf frozen
            _ <- natOf bornAt
            _ <- bytesOf refundTo
            _ <- boolOf toppedUp
            keyMaterialShape keys
            curDigests <- traverse bytesOf ck
            nextDigests <- traverse bytesOf nk
            psWitnesses <- traverse bytesOf wk
            psToad <- natOf toad
            pure
                Position
                    { psK = Keys curDigests ct
                    , psN = Keys nextDigests nt
                    , ..
                    }
    _ -> Nothing

-- | An output holds a positive quantity of the asset.
minted :: Consumer -> ByteString -> [ObservedOutput] -> Bool
minted Consumer{cnPolicy} name held =
    or [q > 0 | out <- held, (p, n, q) <- ooAssets out, p == cnPolicy, n == name]

-- | Lean @Attestation.namesState@, with the registry and the identifier the token name carries.
namesState :: Consumer -> PresentedAttestation -> Position -> Bool
namesState Consumer{cnRegistry} PresentedAttestation{..} Position{..} =
    paRegistry == cnRegistry
        && paAid == psAid
        && atEe paAttestation == psSn
        && atK paAttestation == psK
        && atN paAttestation == psN

-- | Lean @Attestation.namesLatest@ (the establishment comparison is true).
namesLatest :: Comparison -> Attestation -> Bool
namesLatest Establishment _ = True
namesLatest (LatestEvent view said) a = atS a == view && said == Just (atD a)

{- | Lean @fresh@. The consumer fixes the attestation policy and the registry's name; the checkpoint is the inline datum
of its authenticated checkpoint output; the outputs are those among the transaction's inputs and reference inputs. The
clauses are checked in the Lean's order and the first to fail is the refusal.
-}
fresh ::
    Consumer ->
    Maybe Requirement ->
    Comparison ->
    -- | the transaction's finite upper validity bound, in POSIX milliseconds
    Integer ->
    Maybe PresentedAttestation ->
    -- | the Plutus Data of the checkpoint datum
    Data ->
    [ObservedOutput] ->
    Either Refusal ()
fresh _ Nothing _ _ _ _ _ = Right ()
fresh consumer (Just Requirement{..}) comparison upper presented checkpoint held = do
    p <- maybe (Left NoAttestation) Right presented
    check NotMinted (minted consumer (attestationName p) held)
    c <- maybe (Left NotCheckpointState) Right (livePosition checkpoint)
    check NotCheckpointState (namesState consumer p c)
    let a = paAttestation p
    check NotLatestEvent (namesLatest comparison a)
    check TooFewWitnesses (rqMinCount <= atCount a)
    check TooOld (upper <= atAttestedAt a + rqMaxAge)
  where
    check refusal ok = if ok then Right () else Left refusal

-- | The requirement of a wallet whose window is @w@ minutes: no minimum count, the window in milliseconds.
walletRequirement :: Integer -> Requirement
walletRequirement w = Requirement{rqMinCount = 0, rqMaxAge = w * 60_000}

-- | The wallet consumer: 'fresh' with the wallet's requirement and the establishment comparison.
walletFresh ::
    Consumer ->
    -- | the window in minutes
    Integer ->
    Integer ->
    Maybe PresentedAttestation ->
    Data ->
    [ObservedOutput] ->
    Either Refusal ()
walletFresh consumer window =
    fresh consumer (Just (walletRequirement window)) Establishment
