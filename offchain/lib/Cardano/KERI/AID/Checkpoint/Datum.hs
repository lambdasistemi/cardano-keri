{-# LANGUAGE NamedFieldPuns #-}

{- |
Module      : Cardano.KERI.AID.Checkpoint.Datum
Description : The checkpoint datum wire codec: the version 2 datum (#339) and the key state the event predicates run over

The checkpoint datum as a validator-free schema-support layer: the version 2
'CheckpointDatum' and the canonical Plutus 'Data' / CBOR serialization the Aiken
encoder mirrors byte-for-byte. The outer constructor is index 1; every other
index is refused when reading.

@
CheckpointDatum = V2 CheckpointDatumV2  -- Constr 1, wrapping the datum
@

The datum carries the facts of a checkpoint state:

@
CheckpointDatumV2
  = CheckpointLive      -- Constr 0, 9 fields:
      { aid, sn, epoch, poisoned, frozen, born_at, refund_to, topped_up, keys }
  | CheckpointConvicted  -- Constr 1, 3 fields, no key material:
      { aid, sn, epoch }
KeyMaterial             -- Constr 0, 6 fields:
  { cur_keys, cur_threshold, next_keys, next_threshold, witnesses, toad }
@

@aid@ is the 44-character CESR text of the identifier, @refund_to@ the ledger
bytes of the address paid on conviction, booleans are Plutus's (@False@ is
constructor 0, @True@ constructor 1). The premium pool and the bond amounts
are held in the output's value, not in the datum.

Constructor indices and field order are protocol surface (spec #68); they
change only by minting a new version tag. The pre-rotation commitment is the
explicit @(next_keys, next_threshold)@ pair — the KERI @n@ digest list plus
@nt@ — so a rotation may reveal any satisfiable subset of the committed
digests (KERI partial\/reserve rotation) and restate its own current
threshold, exactly as the KERI dual-threshold rule allows. The contract is
E-native: @cesr_aid@ and the @next_keys@ entries are Blake3-256 values equal
byte-for-byte to production KERI KEL material, while @cur_keys@ hold raw
verkeys so the authorization hot path never hashes.
-}
module Cardano.KERI.AID.Checkpoint.Datum (
    -- * Fixed-width field aliases
    KeyDigest,
    Verkey,
    Digest32,
    CesrAid,

    -- * The versioned datum
    CheckpointDatum (..),
    KeyStateView (..),
    CheckpointDatumV2 (..),
    KeyMaterial (..),

    -- * Canonical serialization
    canonicalCbor,
    checkpointDatumFromData,
    checkpointDatumToData,
    blake2b_256,

    -- * Datum-level well-formedness (rule 14)
    DatumError (..),
    keyStateWellFormed,
    inceptionKeyStateWellFormed,
    keyStateInceptionWellFormed,
    datumV2WellFormed,
    datumV2InceptionWellFormed,

    -- * The key-state view of a version 2 checkpoint
    keyStateView,
    QualifiedSpelling (..),
    qualifiedSpellingOf,
    qualifiedOfView,
    identitySpelling,
    spellingOfView,
    datumKeyState,
    datumFacts,
    isCheckpointConvicted,
    keyMaterialOf,
    rotatedLive,
    convictedOf,
    liveOfKeyState,
    QualifiedIdentity (..),
    liveOfInception,
) where

import Cardano.Crypto.Hash.Blake2b (
    Blake2b_256,
 )
import Cardano.Crypto.Hash.Class (
    digest,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    ThresholdError,
    futureThresholdFromData,
    futureWellFormed,
    nextDeclarationWellFormed,
    wellFormed,
 )
import Control.Monad (
    unless,
    when,
 )
import Data.Bifunctor (
    first,
 )
import Data.ByteString (
    ByteString,
 )
import Data.ByteString qualified as BS
import Data.List (
    nub,
 )
import Data.Proxy (
    Proxy (..),
 )
import KERI.CESR (
    aidDigest,
    qb64Aid,
    qb64Verkey,
 )
import KERI.CESR.Qualified (codeD, keyPayloads, qualify)
import PlutusCore.Data (
    Data (..),
 )
import PlutusTx.Builtins (
    serialiseData,
 )
import PlutusTx.Builtins.Internal (
    BuiltinByteString (..),
    BuiltinData (..),
 )
import PlutusTx.IsData.Class (
    FromData (..),
    ToData (..),
 )

-- ---------------------------------------------------------
-- Fixed-width field aliases (spec "Primitive widths and domains")
-- ---------------------------------------------------------

{- | A pre-rotation next-key digest: @blake3_256(qb64(verkey))@ — the KERI
KEL @n@ entry byte-for-byte (E-code, the production KERI default).
-}
type KeyDigest = ByteString

-- | A raw 32-byte Ed25519 verkey (current keys and witnesses).
type Verkey = ByteString

-- | A 32-byte hash output.
type Digest32 = ByteString

-- | The external E-code-stripped 32-byte Blake3-256 AID digest.
type CesrAid = ByteString

-- ---------------------------------------------------------
-- Types
-- ---------------------------------------------------------

{- | The checkpoint datum: the version 2 datum under outer constructor index 1.
Every other constructor index is refused when reading.
-}
newtype CheckpointDatum
    = -- | Constr 1, wrapping the version 2 datum.
      V2 CheckpointDatumV2
    deriving stock (Show, Eq)

-- | The key material of a version 2 checkpoint: the key fields of 'KeyStateView'.
data KeyMaterial = KeyMaterial
    { kmCurKeys :: ![Verkey]
    -- ^ current establishment raw verkeys (KERI @k@)
    , kmCurThreshold :: !Threshold
    -- ^ current signing threshold (KERI @kt@)
    , kmNextKeys :: ![KeyDigest]
    -- ^ pre-rotation next-key digests (KERI @n@)
    , kmNextThreshold :: !Threshold
    -- ^ pre-rotation next threshold (KERI @nt@)
    , kmWitnesses :: ![Verkey]
    -- ^ current witness verkeys (KERI @b@)
    , kmToad :: !Integer
    -- ^ witness threshold (KERI @bt@)
    }
    deriving stock (Show, Eq)

-- | The version 2 checkpoint datum.
data CheckpointDatumV2
    = -- | A checkpoint that is alive (Constr 0, nine fields).
      CheckpointLive
        { lvAid :: !ByteString
        -- ^ the qualified CESR text of the identifier
        , lvSn :: !Integer
        -- ^ KERI sequence number of the reflected establishment event
        , lvEpoch :: !Integer
        -- ^ rotations since registration
        , lvPoisoned :: !Bool
        , lvFrozen :: !Bool
        , lvBornAt :: !Integer
        -- ^ upper validity bound of the registration, POSIX milliseconds
        , lvRefundTo :: !ByteString
        -- ^ ledger bytes of the address a conviction refunds
        , lvToppedUp :: !Bool
        {- ^ the top-up mark: set by a top-up, cleared by every rotation, kept by
        poison and freeze (Lean @Live.toppedUp@)
        -}
        , lvKeys :: !KeyMaterial
        }
    | {- | A convicted checkpoint awaiting completion (Constr 1, three fields,
      no key material: no step reads the keys of a convicted checkpoint).
      -}
      CheckpointConvicted
        { tpAid :: !ByteString
        , tpSn :: !Integer
        , tpEpoch :: !Integer
        }
    deriving stock (Show, Eq)

{- | The key state of a checkpoint as the event predicates read it: the AID
digest, the key material and the two counters. It is built from a live version 2
datum (@cdSeq@ is its epoch, @cdNativeSn@ its sequence number) and has no wire
form.
-}
data KeyStateView = KeyStateView
    { cdCesrAid :: !CesrAid
    -- ^ external AID binding (KERI @i@, E-code)
    , cdCurKeys :: ![Verkey]
    {- ^ current establishment __raw__ verkeys (KERI @k@, decoded), positional —
    raw so authorization signature checks never hash
    -}
    , cdCurThreshold :: !Threshold
    -- ^ current signing threshold (KERI @kt@)
    , cdNextKeys :: ![KeyDigest]
    -- ^ pre-rotation next-key digests (KERI @n@), positional
    , cdNextThreshold :: !Threshold
    -- ^ pre-rotation next threshold (KERI @nt@)
    , cdWitnesses :: ![Verkey]
    -- ^ current witness verkeys (KERI @b@), positional
    , cdToad :: !Integer
    -- ^ witness threshold (KERI @bt@); 0 iff no witnesses, else in [1, len]
    , cdSeq :: !Integer
    -- ^ Cardano checkpoint projection counter; starts 0, +1 per advance
    , cdNativeSn :: !Integer
    -- ^ KERI native sequence number @s@ of the reflected est. event
    }
    deriving stock (Show, Eq)

-- ---------------------------------------------------------
-- PlutusData codec
-- ---------------------------------------------------------

-- | Strip the 'BuiltinData' wrapper of a value's 'Data' tree.
asData :: (ToData a) => a -> Data
asData x = let BuiltinData d = toBuiltinData x in d

-- | @Just@ the bytes of a @B@ node, else @Nothing@.
unB :: Data -> Maybe ByteString
unB (B b) = Just b
unB _ = Nothing

-- | @V2 v@ -> @Constr 1 [<datum>]@.
instance ToData CheckpointDatum where
    toBuiltinData (V2 v) = BuiltinData (Constr 1 [asData v])

instance FromData CheckpointDatum where
    fromBuiltinData (BuiltinData (Constr 1 [d])) =
        V2 <$> fromBuiltinData (BuiltinData d)
    fromBuiltinData _ = Nothing

-- | A plutus boolean: @False@ is constructor 0, @True@ constructor 1.
boolData :: Bool -> Data
boolData b = Constr (if b then 1 else 0) []

unBool :: Data -> Maybe Bool
unBool (Constr 0 []) = Just False
unBool (Constr 1 []) = Just True
unBool _ = Nothing

-- | @KeyMaterial@ -> @Constr 0 [6 fields in frozen order]@.
instance ToData KeyMaterial where
    toBuiltinData KeyMaterial{..} =
        BuiltinData $
            Constr
                0
                [ List (map B kmCurKeys)
                , asData kmCurThreshold
                , List (map B kmNextKeys)
                , asData kmNextThreshold
                , List (map B kmWitnesses)
                , I kmToad
                ]

instance FromData KeyMaterial where
    fromBuiltinData
        ( BuiltinData
                (Constr 0 [List keys, thr, List nkeys, nthr, List wits, I toad])
            ) = do
            kmCurKeys <- traverse unB keys
            kmNextKeys <- traverse unB nkeys
            kmWitnesses <- traverse unB wits
            kmCurThreshold <- fromBuiltinData (BuiltinData thr)
            kmNextThreshold <- futureThresholdFromData (BuiltinData nthr)
            pure KeyMaterial{kmToad = toad, ..}
    fromBuiltinData _ = Nothing

instance ToData CheckpointDatumV2 where
    toBuiltinData CheckpointLive{..} =
        BuiltinData $
            Constr
                0
                [ B lvAid
                , I lvSn
                , I lvEpoch
                , boolData lvPoisoned
                , boolData lvFrozen
                , I lvBornAt
                , B lvRefundTo
                , boolData lvToppedUp
                , asData lvKeys
                ]
    toBuiltinData CheckpointConvicted{..} =
        BuiltinData $
            Constr 1 [B tpAid, I tpSn, I tpEpoch]

instance FromData CheckpointDatumV2 where
    fromBuiltinData
        ( BuiltinData
                ( Constr
                        0
                        [B aid, I sn, I epoch, poisoned, frozen, I bornAt, B refund, toppedUp, keys]
                    )
            ) = do
            lvPoisoned <- unBool poisoned
            lvFrozen <- unBool frozen
            lvToppedUp <- unBool toppedUp
            lvKeys <- fromBuiltinData (BuiltinData keys)
            pure
                CheckpointLive
                    { lvAid = aid
                    , lvSn = sn
                    , lvEpoch = epoch
                    , lvBornAt = bornAt
                    , lvRefundTo = refund
                    , ..
                    }
    fromBuiltinData (BuiltinData (Constr 1 [B aid, I sn, I epoch])) =
        Just CheckpointConvicted{tpAid = aid, tpSn = sn, tpEpoch = epoch}
    fromBuiltinData _ = Nothing

-- | The public Plutus 'Data' tree of a checkpoint datum.
checkpointDatumToData :: CheckpointDatum -> Data
checkpointDatumToData = asData

-- | Decode the public Plutus 'Data' tree through the datum wire codec.
checkpointDatumFromData :: Data -> Maybe CheckpointDatum
checkpointDatumFromData = fromBuiltinData . BuiltinData

-- ---------------------------------------------------------
-- Canonical serialization
-- ---------------------------------------------------------

{- | Canonical Plutus 'Data' CBOR bytes of a value — the cross-language,
byte-for-byte contract (the same bytes Aiken @cbor.serialise@ emits).
-}
canonicalCbor :: (ToData a) => a -> ByteString
canonicalCbor x =
    let BuiltinByteString bs = serialiseData (toBuiltinData x) in bs

-- | Blake2b-256, the native Plutus builtin hash (32-byte output).
blake2b_256 :: ByteString -> Digest32
blake2b_256 = digest (Proxy @Blake2b_256)

-- ---------------------------------------------------------
-- Datum-level well-formedness (spec rule 14)
-- ---------------------------------------------------------

-- | A datum-level well-formedness rejection reason.
data DatumError
    = -- | @cesr_aid@ is not exactly 32 bytes.
      CesrAidWidth
    | {- | The current key set\/threshold failed Slice-2 F18 'wellFormed'
      (empty\/duplicate keys, key width, threshold F18 rules 1–13).
      -}
      ThresholdIllFormed ThresholdError
    | {- | The pre-rotation @(next_keys, next_threshold)@ pair failed the
      same F18 'wellFormed' predicate.
      -}
      NextIllFormed ThresholdError
    | -- | A current key is not a qualified verification key (44 characters, code @B@ or @D@).
      KeyNotQualified
    | -- | A witness verkey is not exactly 32 bytes.
      WitnessWidth
    | -- | The witness set has a duplicate 'Verkey'.
      DuplicateWitness
    | {- | @toad@ violates the KERI @bt@ rule: @toad == 0@ iff @witnesses@
      is empty, else @1 <= toad <= len(witnesses)@ (rule 14).
      -}
      ToadRange
    | -- | A version 2 @sn@ is negative.
      NegativeSn
    | -- | A version 2 @epoch@ is negative.
      NegativeEpoch
    | -- | A version 2 @born_at@ is negative.
      NegativeBornAt
    deriving stock (Show, Eq)

{- | Full datum well-formedness. The current key set and threshold are Slice-2 'wellFormed' (empty\/duplicate keys, key
width, threshold rules 1–13: a signing rule spans its keys exactly). The next pair is the model's declaration
('futureWellFormed', Duplicity.Threshold.fitsNextKeys), the rule every inception and rotation obeys: distinct 32 byte
commitments and a rule that covers at most as many positions as there are commitments, so that a declaration of fewer
weights than commitments is written (keripy 1.3.5 admits it) and signs nothing later. Also pins the fixed-width
primitive domains (@cesr_aid@, witness verkeys all exactly 32 bytes) and the rule-14 witness\/@toad@ constraints.
Nothing malformed can serialize past it.
-}
keyStateWellFormed :: KeyStateView -> Either DatumError ()
keyStateWellFormed = keyStateWith futureWellFormed

keyStateWith ::
    ([Verkey] -> Threshold -> Either ThresholdError ()) ->
    KeyStateView ->
    Either DatumError ()
keyStateWith nextRule KeyStateView{..} = do
    unless (BS.length cdCesrAid == 32) (Left CesrAidWidth)
    -- Delegate cur_keys + cur_threshold to the reused Slice-2 F18 predicate.
    first ThresholdIllFormed (wellFormed cdCurKeys cdCurThreshold)
    -- The committed next pair obeys the rule given (KERI n + nt).
    first NextIllFormed (nextRule cdNextKeys cdNextThreshold)
    unless (all ((== 32) . BS.length) cdWitnesses) (Left WitnessWidth)
    when (length (nub cdWitnesses) /= length cdWitnesses) (Left DuplicateWitness)
    unless toadOk (Left ToadRange)
  where
    -- KERI bt rule: 0 iff the witness list is empty, else in [1, len].
    toadOk
        | null cdWitnesses = cdToad == 0
        | otherwise = 1 <= cdToad && cdToad <= fromIntegral (length cdWitnesses)

{- | The key-state rules of an inception: the current pair obeys F18 (a positive
signing quorum); the future pair obeys the inception rule, under which a
numeric zero threshold with no commitments, or with commitments, is valid.
-}
inceptionKeyStateWellFormed :: KeyStateView -> Either DatumError ()
inceptionKeyStateWellFormed = keyStateWith futureWellFormed

{- | Well-formedness of the key state an inception declares: the same rules, and a next declaration that is either a
non-empty set with a well-formed threshold ('nextDeclarationWellFormed') or the empty set with threshold zero.
-}
keyStateInceptionWellFormed :: KeyStateView -> Either DatumError ()
keyStateInceptionWellFormed KeyStateView{..} = do
    unless (BS.length cdCesrAid == 32) (Left CesrAidWidth)
    keyMaterialDeclaration cdCurKeys cdCurThreshold cdNextKeys cdNextThreshold cdWitnesses cdToad

keyMaterialDeclaration ::
    [ByteString] -> Threshold -> [ByteString] -> Threshold -> [ByteString] -> Integer -> Either DatumError ()
keyMaterialDeclaration cur curT next nextT wits toad = do
    first ThresholdIllFormed (wellFormed cur curT)
    -- a numeric zero is a valid declared future with or without commitments (draft #600, draft model's inception rule)
    unless (nextT == Unweighted 0) $
        first NextIllFormed (nextDeclarationWellFormed next nextT)
    unless (all ((== 32) . BS.length) wits) (Left WitnessWidth)
    when (length (nub wits) /= length wits) (Left DuplicateWitness)
    unless toadOk (Left ToadRange)
  where
    toadOk
        | null wits = toad == 0
        | otherwise = 1 <= toad && toad <= fromIntegral (length wits)

{- | Write-time validity of the version 2 datum an inception writes: 'datumV2WellFormed' with the inception's next
declaration.
-}
datumV2InceptionWellFormed :: CheckpointDatumV2 -> Either DatumError ()
datumV2InceptionWellFormed = \case
    CheckpointLive{lvSn, lvEpoch, lvBornAt, lvKeys = KeyMaterial{..}} -> do
        unless (lvSn >= 0) (Left NegativeSn)
        unless (lvEpoch >= 0) (Left NegativeEpoch)
        unless (lvBornAt >= 0) (Left NegativeBornAt)
        raw <- maybe (Left KeyNotQualified) Right (keyPayloads kmCurKeys)
        keyMaterialDeclaration raw kmCurThreshold kmNextKeys kmNextThreshold kmWitnesses kmToad
    d@CheckpointConvicted{} -> datumV2WellFormed d

{- | Write-time validity of a version 2 datum: the numbers it carries are
non-negative and its key material obeys the key-state rules. No rule on
the identifier text or the refund address.
-}
datumV2WellFormed :: CheckpointDatumV2 -> Either DatumError ()
datumV2WellFormed = \case
    CheckpointLive{lvSn, lvEpoch, lvBornAt, lvKeys} -> do
        unless (lvSn >= 0) (Left NegativeSn)
        unless (lvEpoch >= 0) (Left NegativeEpoch)
        unless (lvBornAt >= 0) (Left NegativeBornAt)
        keysWellFormed lvKeys
    CheckpointConvicted{tpSn, tpEpoch} -> do
        unless (tpSn >= 0) (Left NegativeSn)
        unless (tpEpoch >= 0) (Left NegativeEpoch)

keysWellFormed :: KeyMaterial -> Either DatumError ()
keysWellFormed KeyMaterial{..} = do
    raw <- maybe (Left KeyNotQualified) Right (keyPayloads kmCurKeys)
    first ThresholdIllFormed (wellFormed raw kmCurThreshold)
    first NextIllFormed (wellFormed kmNextKeys kmNextThreshold)
    unless (all ((== 32) . BS.length) kmWitnesses) (Left WitnessWidth)
    when (length (nub kmWitnesses) /= length kmWitnesses) (Left DuplicateWitness)
    unless toadOk (Left ToadRange)
  where
    toadOk
        | null kmWitnesses = kmToad == 0
        | otherwise = 1 <= kmToad && kmToad <= fromIntegral (length kmWitnesses)

{- | The key-state view the shared registration, rotation and enforcement
predicates read, built from the facts of a version 2 checkpoint: the raw
32-byte identifier digest, the key material, the epoch standing for the
checkpoint counter and the sequence number for the native sequence number.
-}
keyStateView ::
    -- | the raw 32-byte identifier payload
    ByteString ->
    -- | the sequence number
    Integer ->
    -- | the epoch
    Integer ->
    KeyMaterial ->
    Maybe KeyStateView
keyStateView rawAid sn epoch KeyMaterial{..} = do
    rawKeys <- keyPayloads kmCurKeys
    pure
        KeyStateView
            { cdCesrAid = rawAid
            , cdCurKeys = rawKeys
            , cdCurThreshold = kmCurThreshold
            , cdNextKeys = kmNextKeys
            , cdNextThreshold = kmNextThreshold
            , cdWitnesses = kmWitnesses
            , cdToad = kmToad
            , cdSeq = epoch
            , cdNativeSn = sn
            }

{- | The key state of a live checkpoint, in the record the shared predicates and
the readers use: a live version 2 datum whose identifier is canonical. A
convicted checkpoint is not a live checkpoint (Lean @CkState.checkpointConvicted@: not
live, not consumable).
-}
datumKeyState :: CheckpointDatum -> Maybe KeyStateView
datumKeyState = \case
    V2 CheckpointLive{lvAid, lvSn, lvEpoch, lvKeys} ->
        aidDigest lvAid >>= \raw -> keyStateView raw lvSn lvEpoch lvKeys
    V2 CheckpointConvicted{} -> Nothing

-- | Whether the datum is a convicted checkpoint awaiting completion.
isCheckpointConvicted :: CheckpointDatum -> Bool
isCheckpointConvicted = \case
    V2 CheckpointConvicted{} -> True
    _ -> False

{- | The version 2 datum of a live checkpoint output with its key state, for a
datum whose identifier is canonical.
-}
datumFacts :: CheckpointDatum -> Maybe (CheckpointDatumV2, KeyStateView)
datumFacts = \case
    datum@(V2 facts) -> (,) facts <$> datumKeyState datum

-- | The key material of a key state: its keys, thresholds, witnesses and toad.
keyMaterialOf :: KeyStateView -> KeyMaterial
keyMaterialOf KeyStateView{..} =
    KeyMaterial
        { kmCurKeys = map (qualify codeD) cdCurKeys
        , kmCurThreshold = cdCurThreshold
        , kmNextKeys = cdNextKeys
        , kmNextThreshold = cdNextThreshold
        , kmWitnesses = cdWitnesses
        , kmToad = cdToad
        }

{- | The live datum a rotation to this key state writes (Lean
@rotateKeepPaid@, @rotateKeepUnpaid@): the sequence number of the new
establishment event, one more epoch, no poison, the top-up mark cleared and
the new keys; the identifier, the frozen flag, the birth time and the refund
address are unchanged. 'Nothing' for a datum that is not live.
-}
rotatedLive :: CheckpointDatumV2 -> KeyStateView -> Maybe CheckpointDatumV2
rotatedLive old view@KeyStateView{..} = case old of
    CheckpointLive{} ->
        Just
            old
                { lvSn = cdNativeSn
                , lvEpoch = lvEpoch old + 1
                , lvPoisoned = False
                , lvToppedUp = False
                , lvKeys = keyMaterialOf view
                }
    CheckpointConvicted{} -> Nothing

{- | The datum a conviction writes (Lean @Step.convict@): the identifier, the
sequence number and the epoch of the live datum, as a convicted
datum without key material. 'Nothing' for a datum that is not live.
-}
convictedOf :: CheckpointDatumV2 -> Maybe CheckpointDatumV2
convictedOf = \case
    CheckpointLive{lvAid, lvSn, lvEpoch} ->
        Just
            CheckpointConvicted
                { tpAid = lvAid
                , tpSn = lvSn
                , tpEpoch = lvEpoch
                }
    CheckpointConvicted{} -> Nothing

{- | The live version 2 datum of a key state: the identifier text of its
digest, the sequence number and epoch from the record, no poison, not frozen,
the top-up mark clear. The birth time and the refund address are the
registration's.
-}
liveOfKeyState ::
    -- | the ledger bytes of the refund address
    ByteString ->
    -- | the birth time, POSIX milliseconds
    Integer ->
    KeyStateView ->
    CheckpointDatumV2
liveOfKeyState refund bornAt view@KeyStateView{..} =
    CheckpointLive
        { lvAid = qb64Aid cdCesrAid
        , lvSn = cdNativeSn
        , lvEpoch = cdSeq
        , lvPoisoned = False
        , lvFrozen = False
        , lvBornAt = bornAt
        , lvRefundTo = refund
        , lvToppedUp = False
        , lvKeys = keyMaterialOf view
        }

{- | The exact qualified spelling of an inception's identifier and current keys, as
signed (@i@ and @k@): the request key, the checkpoint's identity and its stored
current keys, with their derivation codes. The raw bytes stay in the
'KeyStateView' for signatures and the proof name.
-}
data QualifiedIdentity = QualifiedIdentity
    { qiAid :: !ByteString
    , qiCurKeys :: ![ByteString]
    }
    deriving stock (Show, Eq)

{- | The live datum of a registration: the key state of 'liveOfKeyState' with the
signed qualified identifier as its identity and the signed qualified keys, in
signed order, as its current keys.
-}
liveOfInception ::
    ByteString -> Integer -> KeyStateView -> QualifiedIdentity -> CheckpointDatumV2
liveOfInception refund bornAt view QualifiedIdentity{..} =
    case liveOfKeyState refund bornAt view of
        live@CheckpointLive{lvKeys} ->
            live{lvAid = qiAid, lvKeys = lvKeys{kmCurKeys = qiCurKeys}}
        convicted -> convicted

-- | The qualified spellings the datum keeps: the identifier and each current key, exactly as the event signed them.
data QualifiedSpelling = QualifiedSpelling
    { qsAid :: !ByteString
    , qsCurKeys :: ![ByteString]
    }
    deriving stock (Show, Eq)

-- | The qualified spellings of an identifier text and a datum's key material.
qualifiedSpellingOf :: ByteString -> KeyMaterial -> QualifiedSpelling
qualifiedSpellingOf aid KeyMaterial{kmCurKeys} = QualifiedSpelling aid kmCurKeys

{- | The qualified identity of a datum whose identifier carries the E code and whose current keys carry the D code, in
the spelling of 'liveOfInception'.
-}
qualifiedOfView :: KeyStateView -> QualifiedIdentity
qualifiedOfView d =
    QualifiedIdentity
        { qiAid = qb64Aid (cdCesrAid d)
        , qiCurKeys = map qb64Verkey (cdCurKeys d)
        }

-- | The reconstruction's spelling of a qualified identity.
identitySpelling :: QualifiedIdentity -> QualifiedSpelling
identitySpelling QualifiedIdentity{..} = QualifiedSpelling qiAid qiCurKeys

{- | The qualified spellings of a view whose identifier is an @E@ digest and whose current keys are @D@ keys, the way
keripy spells an inception or a rotation.
-}
spellingOfView :: KeyStateView -> QualifiedSpelling
spellingOfView KeyStateView{cdCesrAid, cdCurKeys} =
    QualifiedSpelling (qb64Aid cdCesrAid) (map (qualify codeD) cdCurKeys)
