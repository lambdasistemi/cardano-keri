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
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (countOfSpelling, fractionOfText)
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
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Foldable (toList)
import Data.IntMap.Strict qualified as IntMap
import Data.IntSet qualified as IntSet
import Data.List (elemIndex, find, nub)
import Data.Maybe (mapMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.CESR (
    qb64Aid,
    qb64Verkey,
 )
import KERI.EventLog.Fields (
    asciiOnly,
    blankDigest,
    decodeIdentifier,
    decodePublicKey,
    decodeSelfAddressing,
    parseCount,
    parseHexText,
    scalarOffset,
 )
import KERI.EventLog.Stream (
    EventHeader (..),
    StreamEvent (..),
    isAsciiWhitespace,
    parseAttachments,
    splitMessage,
    streamEvents,
 )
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

distinct :: (Eq a) => [a] -> Bool
distinct values = nub values == values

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

-- | Whether the decoder read a field as a JSON number.
isNumber :: DecodedEstablishmentEvent -> ByteString -> Bool
isNumber event name = name `elem` deeNumbers event

-- | A count of the event: its sequence number or witness threshold, as the event spells it.
countOfEventField :: DecodedEstablishmentEvent -> ByteString -> ByteString -> Either String Integer
countOfEventField event name spelling =
    either (Left . ((T.unpack (TE.decodeUtf8 name) <> ": ") <>)) Right (countOfText' (isNumber event name) spelling)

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

parseWeight :: String -> Either String Weight
parseWeight spelling =
    maybe
        (Left "weight is not a fraction of decimal integers")
        (pure . uncurry Weight)
        (fractionOfText spelling)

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
