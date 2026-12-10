{- |
Module      : Cardano.KERI.AID.Checkpoint.Enforcement
Description : Convict divergence-enforcement predicate, #106

Validator-free schema-support layer: the 'EnforcementEvidence' wire binder
checks EE0-EE9 before constructing decoded 'EventEvidence', then the pure
predicates consume that decoded evidence plus the tip 'KeyStateView'. O1
is resolved — all controller and witness signatures verify over
'eeEventBytes' (the full event serialization, @serder.raw@), never the SAID.

The conviction predicate gates on the establishment event (@rot@, same AID, the
tip's own sequence number) and proves a __double-sign__ (same reveal at the
same sn, diverging forward commitment).
-}
module Cardano.KERI.AID.Checkpoint.Enforcement (
    -- * Signed wire evidence and EE0-EE9 binding
    EnforcementEvidence (..),
    EnforcementBindingError (..),
    bindEnforcementEvidence,

    -- * Decoded event evidence
    EventEvidence (..),

    -- * Convict (fork -> conviction)
    ConvictError (..),
    convictPredicate,
) where

import Cardano.KERI.AID.Checkpoint.Datum (
    CesrAid,
    KeyDigest,
    KeyStateView (..),
    Verkey,
 )
import Cardano.KERI.AID.Checkpoint.EventDecoder (maxEventSize)
import Cardano.KERI.AID.Checkpoint.EventScan (anchorAfter)
import Cardano.KERI.AID.Checkpoint.Registration (
    hex6,
    listJson,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    evaluate,
 )
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (
    hasAt,
    spelled,
    tokenOffset,
 )
import Cardano.KERI.AID.Ed25519 (
    verifyEd25519,
 )
import Control.Monad (
    unless,
    when,
 )
import Data.ByteString (
    ByteString,
 )
import Data.ByteString qualified as BS
import Data.IntSet qualified as IntSet
import Data.Maybe (fromMaybe, isJust)
import KERI.CESR (
    qb64Aid,
    qb64Verkey,
 )
import KERI.CESR.Qualified (digestPayload)
import PlutusCore.Data (
    Data (..),
 )
import PlutusTx.Builtins.Internal (
    BuiltinData (..),
 )
import PlutusTx.IsData.Class (
    ToData (..),
 )

-- ---------------------------------------------------------
-- Signed wire evidence and EE0-EE9 binding
-- ---------------------------------------------------------

{- | The ratified V1 enforcement wire surface. Offsets locate exact KERI @rot@
field spellings inside 'eneEventBytes'; all content is independently carried
in decoded form and must bind before an 'EventEvidence' is created. There is
deliberately no @said_blank@ and no SAID recomputation.
-}
data EnforcementEvidence = EnforcementEvidence
    { eneEventBytes :: !ByteString
    , eneOffT :: !Int
    , eneOffI :: !Int
    , eneOffS :: !Int
    , eneOffD :: !Int
    , eneOffK :: ![Int]
    , eneOffKt :: !Int
    , eneOffN :: ![Int]
    , eneOffNt :: !Int
    , eneOffBt :: !Int
    , eneNativeSn :: !Integer
    , eneSaid :: !ByteString
    , eneRevealedKeys :: ![Verkey]
    , eneNextKeys :: ![KeyDigest]
    , eneCurThreshold :: !Threshold
    , eneNextThreshold :: !Threshold
    , eneToad :: !Integer
    , eneCtrlSigs :: ![(Int, ByteString)]
    , eneWitSigs :: ![(Int, ByteString)]
    }
    deriving stock (Show, Eq)

{- | The Aiken @EnforcementEvidence@ record: @Constr 0@ of 19 fields.

The encoder lives here, beside the type whose wire shape it is, because the
entitlement layer made it load-bearing beyond transaction building: the canonical
enforcement evidence digest is @blake2b_256@ over exactly these bytes, and a
second copy of the field order would be a second thing to keep in step.
"Cardano.KERI.AID.Checkpoint.Wire" still exposes it as
@enforcementEvidenceData@ for the observer envelopes.
-}
instance ToData EnforcementEvidence where
    toBuiltinData EnforcementEvidence{..} =
        BuiltinData $
            Constr
                0
                [ B eneEventBytes
                , I (fromIntegral eneOffT)
                , I (fromIntegral eneOffI)
                , I (fromIntegral eneOffS)
                , I (fromIntegral eneOffD)
                , evidenceIntList eneOffK
                , I (fromIntegral eneOffKt)
                , evidenceIntList eneOffN
                , I (fromIntegral eneOffNt)
                , I (fromIntegral eneOffBt)
                , I eneNativeSn
                , B eneSaid
                , List (map B eneRevealedKeys)
                , List (map B eneNextKeys)
                , evidenceData eneCurThreshold
                , evidenceData eneNextThreshold
                , I eneToad
                , evidenceSignatureList eneCtrlSigs
                , evidenceSignatureList eneWitSigs
                ]

evidenceData :: (ToData a) => a -> Data
evidenceData value = let BuiltinData dat = toBuiltinData value in dat

evidenceIntList :: (Integral a) => [a] -> Data
evidenceIntList = List . map (I . fromIntegral)

-- | Aiken tuples are Data lists, not record-shaped constructors.
evidenceSignatureList :: [(Int, ByteString)] -> Data
evidenceSignatureList =
    List
        . map
            (\(index, signature) -> List [I (fromIntegral index), B signature])

-- | Structured rejection from the ordered EE0-EE9 wire binder.
data EnforcementBindingError
    = EE0EventBytesLength
    | EE1EventTypeMismatch
    | EE2AidMismatch
    | EE3SequenceMismatch
    | EE4SaidMismatch
    | EE5RevealedKeysMismatch
    | EE6CurThresholdMismatch
    | EE7NextKeysMismatch
    | EE8NextThresholdMismatch
    | EE9ToadMismatch
    | -- | The rest of the event after the witness threshold is not the two witness lists and the anchor, then the closing brace.
      EE10EventNotComplete
    deriving stock (Show, Eq)

{- | Bind a wire event to the tip/evidence AID, then construct decoded rotation evidence. The rotation is read in the order of
the event: each literal segment, each qb64 string and each count or threshold, in the spelling it was signed in, where the
previous one ends. The evidence's offsets must be the positions this derives, the decoded values must be the evidence's,
and the witness lists and the anchor must be complete arrays followed by the closing brace at the end of the bytes. The
first field that fails, in the order of the event, is the verdict. The raw event bytes and signature pairs are carried
through byte-for-byte; rotations have no V1 witness-restatement field, so decoded @b@ remains empty.
-}
bindEnforcementEvidence ::
    CesrAid ->
    EnforcementEvidence ->
    Either EnforcementBindingError EventEvidence
bindEnforcementEvidence aid e = do
    unless (n >= 1 && n <= maxEventSize) (Left EE0EventBytesLength)
    unless tOk (Left EE1EventTypeMismatch)
    unless dOk (Left EE4SaidMismatch)
    unless iOk (Left EE2AidMismatch)
    unless sOk (Left EE3SequenceMismatch)
    unless pOk (Left EE10EventNotComplete)
    unless ktOk (Left EE6CurThresholdMismatch)
    unless kOk (Left EE5RevealedKeysMismatch)
    unless ntOk (Left EE8NextThresholdMismatch)
    unless nOk (Left EE7NextKeysMismatch)
    unless btOk (Left EE9ToadMismatch)
    unless (completeAfterToad afterBt) (Left EE10EventNotComplete)
    pure
        EventEvidence
            { eeEventBytes = raw
            , eeType = "rot"
            , eeNativeSn = eneNativeSn e
            , eeCesrAid = aid
            , eeSaid = eneSaid e
            , eeRevealedKeys = eneRevealedKeys e
            , eeNextKeys = eneNextKeys e
            , eeCurThreshold = eneCurThreshold e
            , eeNextThreshold = eneNextThreshold e
            , eeWitnesses = []
            , eeToad = eneToad e
            , eeCtrlSigs = eneCtrlSigs e
            , eeWitSigs = eneWitSigs e
            }
  where
    raw = eneEventBytes e
    n = BS.length raw
    -- where a literal segment stands at a position, and where it ends: -1 when it does not, or when the position is -1
    litEnd pos segment
        | pos >= 0 && hasAt raw pos segment = pos + BS.length segment
        | otherwise = -1
    spelledEnd pos expected
        | pos < 0 = -1
        | otherwise = fromMaybe (-1) (spelled raw pos expected)
    ifOk ok pos = if ok then pos else -1
    atT = litEnd 0 (BS.concat ["{\"v\":\"KERI10JSON", hex6 n, "_\",\"t\":\""])
    tOk = atT >= 0 && eneOffT e == atT && hasAt raw atT "rot"
    atD = litEnd (ifOk tOk (atT + 3)) "\",\"d\":\""
    dOk = atD >= 0 && BS.length (eneSaid e) == 32 && eneOffD e == atD && hasAt raw atD (qb64Aid (eneSaid e))
    atI = litEnd (ifOk (atD >= 0) (atD + 44)) "\",\"i\":\""
    iOk = atI >= 0 && eneOffI e == atI && hasAt raw atI (qb64Aid aid)
    atS = litEnd (ifOk (atI >= 0) (atI + 44)) "\",\"s\":"
    afterS = spelledEnd atS (Unweighted (eneNativeSn e))
    sOk = afterS >= 0 && eneOffS e == tokenOffset raw atS
    atP = litEnd afterS ",\"p\":\""
    pOk = atP >= 0 && isJust (digestPayload (BS.take 44 (BS.drop atP raw)))
    atKt = litEnd (ifOk pOk (atP + 44)) "\",\"kt\":"
    afterKt = spelledEnd atKt (eneCurThreshold e)
    ktOk = afterKt >= 0 && eneOffKt e == tokenOffset raw atKt
    keysJson = listJson (map qb64Verkey (eneRevealedKeys e))
    atK = litEnd afterKt ",\"k\":"
    kOk = atK >= 0 && hasAt raw atK keysJson && eneOffK e == itemOffsets atK (length (eneRevealedKeys e))
    atNt = litEnd (ifOk kOk (atK + BS.length keysJson)) ",\"nt\":"
    afterNt = spelledEnd atNt (eneNextThreshold e)
    ntOk = afterNt >= 0 && eneOffNt e == tokenOffset raw atNt
    nextJson = listJson (map qb64Aid (eneNextKeys e))
    atN = litEnd afterNt ",\"n\":"
    nOk = atN >= 0 && hasAt raw atN nextJson && eneOffN e == itemOffsets atN (length (eneNextKeys e))
    atBt = litEnd (ifOk nOk (atN + BS.length nextJson)) ",\"bt\":"
    afterBt = spelledEnd atBt (Unweighted (eneToad e))
    btOk = afterBt >= 0 && eneOffBt e == tokenOffset raw atBt
    -- the start of the content of each qb64 string of a list that stands at a position (a quote and a comma between two items)
    itemOffsets pos count = [pos + 2 + i * 47 | i <- [0 .. count - 1]]
    -- after the witness threshold: the lists of witnesses to cut and to add, the anchor, and the closing brace that ends the bytes
    completeAfterToad pos = case arrayAfter ",\"br\":" pos of
        Nothing -> False
        Just afterBr -> case arrayAfter ",\"ba\":" afterBr of
            Nothing -> False
            Just afterBa -> case arrayAfter ",\"a\":" afterBa of
                Just end -> end + 1 == n && BS.index raw end == 125
                Nothing -> False
    arrayAfter segment pos
        | litEnd pos segment < 0 = Nothing
        | otherwise = snd <$> anchorAfter raw (litEnd pos segment)

-- ---------------------------------------------------------
-- Decoded event evidence
-- ---------------------------------------------------------

{- | A decoded KERI establishment event, with the fields the predicates need
lifted out and the raw serialization retained as the signature target (O1:
every signature verifies over 'eeEventBytes'). Signatures are carried as
@(index, raw signature)@ pairs — controller signatures index into
'eeRevealedKeys' (the event's own @k@), witness receipts index into the tip
datum's stored witness set.
-}
data EventEvidence = EventEvidence
    { eeEventBytes :: !ByteString
    -- ^ @serder.raw@ — the full serialization, the signature target (O1)
    , eeType :: !ByteString
    -- ^ KERI @t@ (e.g. @"rot"@)
    , eeNativeSn :: !Integer
    -- ^ KERI native sequence number @s@
    , eeCesrAid :: !CesrAid
    -- ^ KERI @i@, raw (E-code stripped)
    , eeSaid :: !ByteString
    -- ^ KERI @d@ (the event SAID), raw (E-code stripped)
    , eeRevealedKeys :: ![Verkey]
    -- ^ KERI @k@, raw verkeys
    , eeNextKeys :: ![KeyDigest]
    -- ^ KERI @n@, raw pre-rotation digests
    , eeCurThreshold :: !Threshold
    -- ^ KERI @kt@
    , eeNextThreshold :: !Threshold
    -- ^ KERI @nt@
    , eeWitnesses :: ![Verkey]
    -- ^ KERI @b@, raw
    , eeToad :: !Integer
    -- ^ KERI @bt@
    , eeCtrlSigs :: ![(Int, ByteString)]
    -- ^ @(index into 'eeRevealedKeys', raw signature)@
    , eeWitSigs :: ![(Int, ByteString)]
    -- ^ @(index into the tip datum's witnesses, raw signature)@
    }
    deriving stock (Show, Eq)

-- ---------------------------------------------------------
-- Convict (fork -> tombstone)
-- ---------------------------------------------------------

-- | A conviction rejection reason (one constructor per ordered check).
data ConvictError
    = -- | The evidence is not a rotation (@t /= "rot"@).
      CvNotRotation
    | -- | The evidence is for a different AID than the tip.
      CvAidMismatch
    | -- | The evidence sn is not the tip's @native_sn@ (not the same event slot).
      CvSeqMismatch
    | -- | The evidence does not reveal exactly the tip's @cur_keys@.
      CvRevealMismatch
    | -- | The verifying controller signatures do not satisfy @cur_threshold@.
      CvQuorumUnsatisfied
    | {- | The conflicting event's witness receipts number fewer than the tip's
      @toad@ (an unwitnessed event cannot frame a witnessed identity).
      -}
      CvInsufficientReceipts
    | {- | The evidence agrees with the tip on @kt@\/@n@\/@nt@\/@bt@ (the whole
      conflict commitment) — not a conflict.
      -}
      CvNoConflict
    deriving stock (Show, Eq)

{- | The conviction predicate: a rotation at the tip's own sn revealing the tip's
own @cur_keys@ (a double-sign of one commitment), attributed to the current
quorum, that diverges from the tip on any forward field. Checks in order (spec
"The @Convict@ predicate"):

  1. establishment gate — @rot@, same AID, @native_sn@ equal to the tip's;
  2. same reveal — @k@ equals the tip's @cur_keys@ positionally;
  3. controller attribution — the positions whose signature verifies over
     'eeEventBytes' satisfy the tip's @cur_threshold@;
  4. witnessed anti-fork gate — at least @toad@ distinct witness indices have
     receipts verifying over 'eeEventBytes' (vacuous when @toad == 0@);
  5. conflict — the event diverges from the tip on at least one of
     @(cur_threshold, next_keys, next_threshold, toad)@
     (@kt@\/@n@\/@nt@\/@bt@; the witness set is NOT a conflict axis) —
     agreement everywhere is not a conflict and is rejected.
-}
convictPredicate ::
    KeyStateView -> EventEvidence -> Either ConvictError ()
convictPredicate d e = do
    -- 1. establishment gate.
    unless (eeType e == "rot") (Left CvNotRotation)
    unless (eeCesrAid e == cdCesrAid d) (Left CvAidMismatch)
    unless (eeNativeSn e == cdNativeSn d) (Left CvSeqMismatch)
    -- 2. same reveal at the same sn (this is what makes it a double-sign).
    unless (eeRevealedKeys e == cdCurKeys d) (Left CvRevealMismatch)
    -- 3. controller attribution over the tip's current keys.
    let signed =
            IntSet.fromList
                [ idx
                | (idx, sig) <- eeCtrlSigs e
                , Just k <- [cdCurKeys d `atMay` idx]
                , verifyEd25519 k (eeEventBytes e) sig
                ]
    unless
        (evaluate (cdCurThreshold d) (length (cdCurKeys d)) signed)
        (Left CvQuorumUnsatisfied)
    -- 4. witnessed anti-fork gate: the conflicting event must carry at least
    --    @toad@ verifying witness receipts (only a real published duplicity can
    --    convict). @toad == 0@ is the vacuous witnessless tier.
    let receiptIndices =
            IntSet.fromList
                [ idx
                | (idx, sig) <- eeWitSigs e
                , Just w <- [cdWitnesses d `atMay` idx]
                , verifyEd25519 w (eeEventBytes e) sig
                ]
    unless
        (fromIntegral (IntSet.size receiptIndices) >= cdToad d)
        (Left CvInsufficientReceipts)
    -- 5. conflict: any single forward mismatch on @kt@\/@n@\/@nt@\/@bt@; agreement
    --    everywhere = reject. The witness set is NOT a conflict axis — a KERI
    --    rotation restates no @b@ (only the @br@\/@ba@ delta), so @eeWitnesses@
    --    is always @[]@ and comparing it to a witnessed tip would phantom-convict
    --    the AID's own honest rotation.
    let agrees =
            eeCurThreshold e == cdCurThreshold d
                && eeNextKeys e == cdNextKeys d
                && eeNextThreshold e == cdNextThreshold d
                && eeToad e == cdToad d
    when agrees (Left CvNoConflict)

-- ---------------------------------------------------------
-- Helper
-- ---------------------------------------------------------

-- | Total safe list indexing.
atMay :: [a] -> Int -> Maybe a
atMay xs i
    | i < 0 = Nothing
    | otherwise = case drop i xs of
        (x : _) -> Just x
        [] -> Nothing
