{- |
Module      : Cardano.KERI.AID.Checkpoint.AdvanceSpec
Description : #115 S4 / #219 pure advance predicate over keripy fixtures

Fixture-driven hspec for "Cardano.KERI.AID.Checkpoint.Advance": the pure
advance predicate (direct @spent@-vs-@new@ equalities, eq2\/eq5\/W1-W3,
AE1-AE10 event binding, the incoming-set witness receipt gate).

Every honest artifact comes from the committed @advance.json@ keripy
bundle (#115 S1): the witnessed\/keep\/downgrade rotation family,
per-field offsets, and signer seeds. Controller signatures are the
bundle's own @rot_sigs@ (@signing_target: "event_raw"@) — genuine KERI
controller signatures over the raw @rot@ event bytes, consumed directly
(#219: mirrors registration's R7, no reconstructed Cardano-domain
message preimage; a stranger holding only the public event + these
signatures can produce accepted evidence). Incoming-set witness receipts
likewise sign @event_raw@ (O1) — the bundle's own @rot_witness_receipts@
are used directly, already indexed into the W3-derived incoming set.

Adversarial vectors are deterministic constructions over the honest
artifacts (offset misdirection, delta malformations, stolen\/
substituted controller evidence, receipt-index games), per the A-001
condition-1 offset-misdirection family and the epic's incoming-set
witness ruling.
-}
module Cardano.KERI.AID.Checkpoint.AdvanceSpec (spec, AdvCase (..), advCase) where

import Cardano.Crypto.DSIGN (
    SignKeyDSIGN,
    genKeyDSIGN,
    rawSerialiseSigDSIGN,
    signDSIGN,
 )
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.KERI.AID.Checkpoint.Advance (
    AdvanceEventError (..),
    AdvanceEvidence (..),
    AdvancePredicateError (..),
    advancePredicate,
    eventBinding,
    reconstructAdvanceMessage,
 )
import Cardano.KERI.AID.Checkpoint.AdvanceAttestation (signedFactForAdvance, signedFactName)
import Cardano.KERI.AID.Checkpoint.Datum (
    DatumError (..),
    KeyStateView (..),
    QualifiedSpelling (..),
    canonicalCbor,
    spellingOfView,
 )
import Cardano.KERI.AID.Checkpoint.FixtureLoader (
    arrayField,
    decodeHex,
    digestRaw,
    intField,
    loadFixture,
    lookupKey,
    note,
    textArrayField,
    textField,
    verkeyRaw,
 )
import Cardano.KERI.AID.Checkpoint.Message (
    AdvanceError (..),
    SpentCheckpoint (..),
    deriveAidAssetName,
 )
import Cardano.KERI.AID.Checkpoint.PaddedEvent (padAnchor)
import Cardano.KERI.AID.Checkpoint.Threshold (
    Threshold (..),
    Weight (..),
 )
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData)
import Data.Aeson (Value (..))
import Data.Bifunctor (second)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Char (isDigit)
import Data.Foldable (toList)
import Data.Text (Text)
import Data.Text qualified as T
import KERI.CESR.Qualified (codeD, qualify)
import PlutusCore.Data qualified as PLC
import Test.Hspec (
    Expectation,
    Spec,
    SpecWith,
    beforeAll,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )

-- ---------------------------------------------------------------
-- Test spent-checkpoint plumbing (eq1-eq5 irrelevant to this slice)
-- ---------------------------------------------------------------

testNetwork :: Integer
testNetwork = 1

testPolicy :: ByteString
testPolicy = BS.replicate 28 0xCC

testSpentTxid :: ByteString
testSpentTxid = BS.replicate 32 0xD1

-- ---------------------------------------------------------------
-- Numeral / threshold JSON parsing (advance.json ked shapes)
-- ---------------------------------------------------------------

parseHexInt :: Text -> Either String Integer
parseHexInt = parseDigits 16 hexDigit
  where
    hexDigit c
        | isDigit c = Just (toInteger (fromEnum c - 48))
        | c >= 'a' && c <= 'f' = Just (toInteger (fromEnum c - 87))
        | otherwise = Nothing

parseDecInt :: Text -> Either String Integer
parseDecInt = parseDigits 10 decDigit
  where
    decDigit c
        | isDigit c = Just (toInteger (fromEnum c - 48))
        | otherwise = Nothing

parseDigits ::
    Integer -> (Char -> Maybe Integer) -> Text -> Either String Integer
parseDigits base digit t
    | T.null t = Left "empty numeral"
    | otherwise = T.foldl' step (Right 0) t
  where
    step acc c = do
        n <- acc
        case digit c of
            Just d -> Right (n * base + d)
            Nothing -> Left (T.unpack t <> ": not a numeral")

parseFraction :: Text -> Either String Weight
parseFraction t = case T.splitOn "/" t of
    [n] -> (`Weight` 1) <$> parseDecInt n
    [n, d] -> Weight <$> parseDecInt n <*> parseDecInt d
    _ -> Left (T.unpack t <> ": not a fraction string")

-- | ked threshold: hex string, or fraction-string weighted array.
thresholdOf :: Value -> Text -> Either String Threshold
thresholdOf ked f = do
    v <- note (f <> " missing") (lookupKey f ked)
    case v of
        String t -> Unweighted <$> parseHexInt t
        Array xs ->
            Weighted . pure <$> traverse asWeight (toList xs)
        _ -> Left (T.unpack f <> ": not a threshold value")
  where
    asWeight (String t) = parseFraction t
    asWeight _ = Left (T.unpack f <> ": weight is not a string")

-- ---------------------------------------------------------------
-- Fixture case: spent context + created datum + honest evidence
-- ---------------------------------------------------------------

-- | One advance sub-fixture, lifted into predicate inputs.
data AdvCase = AdvCase
    { acRaw :: ByteString
    -- ^ @rot.raw_hex@ decoded — the KERI serialization.
    , acSpent :: SpentCheckpoint
    -- ^ The @OLD@ spent context implied by the icp event.
    , acCreated :: KeyStateView
    -- ^ The @NEW@ successor datum implied by the rot event.
    , acEvidence :: AdvanceEvidence
    -- ^ The fixture's own event_raw ctrl sigs + receipts.
    , acNewSet :: [ByteString]
    -- ^ The W3-derived incoming witness set.
    , acOldWitnesses :: [ByteString]
    -- ^ @icp.ked.b@ — the outgoing witness set.
    , acSurvivors :: [ByteString]
    -- ^ The uncut outgoing witnesses, in spent order.
    , acRotSigners :: [SignKeyDSIGN Ed25519DSIGN]
    -- ^ @NEW.cur_keys@ signing keys (@rotation_current@ seeds).
    , acIcpSigners :: [SignKeyDSIGN Ed25519DSIGN]
    -- ^ @OLD@'s own current-key signing keys (@inception_current@).
    , acIcpKeys :: [ByteString]
    -- ^ The raw @OLD@ current verkeys (uncommitted as a successor board).
    , acEventRawCtrlSigs :: [(Int, ByteString)]
    -- ^ The bundle's own KERI signatures over @event_raw@ (@rot_sigs@).
    , acOldWitnessSigners :: [(ByteString, SignKeyDSIGN Ed25519DSIGN)]
    {- ^ @(raw verkey, signer)@ for every outgoing witness, in old order.
    ^ Offset of the unchecked @p@ (prior-event SAID) region.
    ^ Offset of the unchecked @d@ (this event's own SAID) region.
    ^ Offset of the unchecked @a@ (anchored seals) region.
    -}
    }

-- | Build the 'AdvCase' of a sub-fixture.
advCase :: Value -> Text -> Either String AdvCase
advCase doc key = do
    sub <- field doc key
    icp <- field sub "icp"
    rot <- field sub "rot"
    icpKed <- field icp "ked"
    rotKed <- field rot "ked"
    raw <- decodeHex =<< textField rot "raw_hex"
    aid <- digestRaw =<< textField icpKed "i"
    icpKeys <- traverse verkeyRaw =<< textArrayField icpKed "k"
    oldWitnesses <- traverse verkeyRaw =<< textArrayField icpKed "b"
    icpNext <- traverse digestRaw =<< textArrayField icpKed "n"
    icpNextThr <- thresholdOf icpKed "nt"
    cuts <- traverse verkeyRaw =<< textArrayField rotKed "br"
    adds <- traverse verkeyRaw =<< textArrayField rotKed "ba"
    rotKeys <- traverse verkeyRaw =<< textArrayField rotKed "k"
    rotThr <- thresholdOf rotKed "kt"
    rotNext <- traverse digestRaw =<< textArrayField rotKed "n"
    rotNextThr <- thresholdOf rotKed "nt"
    toad <- parseHexInt =<< textField rotKed "bt"
    seeds <- field sub "signer_seeds"
    rotSigners <- map mkSigner <$> seedList seeds "rotation_current"
    icpSigners <- map mkSigner <$> seedList seeds "inception_current"
    oldWitSigners <- map mkSigner <$> seedList seeds "witness_outgoing"
    eventRawCtrlSigs <- indexedSigs sub "rot_sigs"
    honestReceipts <- indexedSigs sub "rot_witness_receipts"
    let survivors = filter (`notElem` cuts) oldWitnesses
        newSet = survivors <> adds
        asset = deriveAidAssetName aid
        sc =
            SpentCheckpoint
                { scNetworkId = testNetwork
                , scPolicyId = testPolicy
                , scAidAssetName = asset
                , scTxid = testSpentTxid
                , scIndex = 0
                , scCesrAid = aid
                , scWitnesses = oldWitnesses
                , scNextKeys = icpNext
                , scNextThreshold = icpNextThr
                , scSeq = 0
                , scNativeSn = 0
                }
        created =
            KeyStateView
                { cdCesrAid = aid
                , cdCurKeys = rotKeys
                , cdCurThreshold = rotThr
                , cdNextKeys = rotNext
                , cdNextThreshold = rotNextThr
                , cdWitnesses = newSet
                , cdToad = toad
                , cdSeq = 1
                , cdNativeSn = 1
                }
        evidence =
            AdvanceEvidence
                { aeEventBytes = raw
                , aeWitCut = cuts
                , aeWitAdd = adds
                , aeCtrlSigs = eventRawCtrlSigs
                , aeWitReceipts = honestReceipts
                }
    pure
        AdvCase
            { acRaw = raw
            , acSpent = sc
            , acCreated = created
            , acEvidence = evidence
            , acNewSet = newSet
            , acOldWitnesses = oldWitnesses
            , acSurvivors = survivors
            , acRotSigners = rotSigners
            , acIcpSigners = icpSigners
            , acIcpKeys = icpKeys
            , acEventRawCtrlSigs = eventRawCtrlSigs
            , acOldWitnessSigners = zip oldWitnesses oldWitSigners
            }
  where
    field v k = note (k <> " missing") (lookupKey k v)

-- | Run a check against a built fixture case, failing on load error.
withCase :: Value -> Text -> (AdvCase -> Expectation) -> Expectation
withCase fx key k = case advCase fx key of
    Left err -> expectationFailure err
    Right c -> k c

-- | Shorthand: run the predicate on a case's own honest evidence.
runAdv :: AdvCase -> Either AdvancePredicateError ()
runAdv c = advancePredicate (acSpent c) (acCreated c) (spellingOfView (acCreated c)) (acEvidence c)

-- | Shorthand: run the predicate on a case's datum with substitute evidence.
runAdvWith :: AdvCase -> AdvanceEvidence -> Either AdvancePredicateError ()
runAdvWith c = advancePredicate (acSpent c) (acCreated c) (spellingOfView (acCreated c))

-- ---------------------------------------------------------------
-- Harness helpers
-- ---------------------------------------------------------------

-- | The exported seed hexes of @signer_seeds.<branch>@.
seedList :: Value -> Text -> Either String [ByteString]
seedList seeds branch = do
    entries <- arrayField seeds branch
    traverse (\e -> decodeHex =<< textField e "seed_hex") entries

-- | @(index, raw sig)@ pairs of a bundle's own signature array.
indexedSigs :: Value -> Text -> Either String [(Int, ByteString)]
indexedSigs sub fieldKey = do
    entries <- arrayField sub fieldKey
    traverse entrySig entries
  where
    entrySig e = do
        idx <- intField e "index"
        sig <- decodeHex =<< textField e "sig_hex"
        pure (fromIntegral idx, sig)

-- | An Ed25519 signing key from a 32-byte exported seed.
mkSigner :: ByteString -> SignKeyDSIGN Ed25519DSIGN
mkSigner seed = genKeyDSIGN (mkSeedFromBytes seed)

-- | Raw 64-byte Ed25519 signature over a message.
signOver :: SignKeyDSIGN Ed25519DSIGN -> ByteString -> ByteString
signOver sk msg = rawSerialiseSigDSIGN (signDSIGN () msg sk)

-- | Indexed signatures of all given signers over a raw message.
signAll :: ByteString -> [SignKeyDSIGN Ed25519DSIGN] -> [(Int, ByteString)]
signAll preimage signers =
    [(j, signOver sk preimage) | (j, sk) <- zip [0 ..] signers]

-- | The signer of a known raw verkey in an @(verkey, signer)@ association.
signerFor ::
    [(ByteString, SignKeyDSIGN Ed25519DSIGN)] ->
    ByteString ->
    SignKeyDSIGN Ed25519DSIGN
signerFor assocs key = case lookup key assocs of
    Just sk -> sk
    Nothing -> error "signerFor: key not found in fixture seed export"

-- | Flip the first byte of a signature (a corrupted-but-shaped mutation).
flipByte :: ByteString -> ByteString
flipByte bs = case BS.uncons bs of
    Just (b, rest) -> BS.cons (255 - b) rest
    Nothing -> bs

-- | Total head for fixture lists the bundle guarantees non-empty.
first1 :: [a] -> a
first1 (x : _) = x
first1 [] = error "fixture list unexpectedly empty"

-- ---------------------------------------------------------------
-- The spec
-- ---------------------------------------------------------------

spec :: Spec
spec =
    describe "Advance - #115 S4 pure predicate (keripy oracle)" $
        beforeAll (loadFixture "advance.json") $ do
            positives
            eventBindingNegatives
            controllerEvidenceNegatives
            permissionlessHoldsAndAntiReplay
            deltaMalformations
            receiptQuorumNegatives
            priorSigning
            signedFactEvidence

-- ---------------------------------------------------------------
-- Positives
-- ---------------------------------------------------------------

positives :: SpecWith Value
positives =
    describe "positives: honest full-evidence packages" $ do
        it "adv_wit_2key: witnessed cut+add accepted" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                runAdv c `shouldBe` Right ()
        it "adv_wit_7key: GLEIF-scale witnessed cut+add accepted" $ \fx ->
            withCase fx "adv_wit_7key" $ \c ->
                runAdv c `shouldBe` Right ()
        it "adv_keep: no-delta rotation accepted; witnesses unchanged" $
            \fx -> withCase fx "adv_keep" $ \c -> do
                runAdv c `shouldBe` Right ()
                cdWitnesses (acCreated c) `shouldBe` acOldWitnesses c
        it "adv_downgrade: cuts every witness; toad=0, zero receipts" $
            \fx -> withCase fx "adv_downgrade" $ \c -> do
                runAdv c `shouldBe` Right ()
                cdWitnesses (acCreated c) `shouldBe` []
                cdToad (acCreated c) `shouldBe` 0
                aeWitReceipts (acEvidence c) `shouldSatisfy` null

-- ---------------------------------------------------------------
-- V6: AE1-AE10 event-binding negatives (one per axis)
-- ---------------------------------------------------------------

eventBindingNegatives :: SpecWith Value
eventBindingNegatives =
    describe "V6: the rebuilt event binding, one refusal per field of the rotation" $ do
        let honest c = eventBinding (acCreated c) (spellingOfView (acCreated c)) (acEvidence c)
            refuses _ d q ev = eventBinding d q ev `shouldBe` Left AEEventNotCanonical
        it "the honest rotation is bound" $ \fx ->
            withCase fx "adv_wit_2key" $ \c -> honest c `shouldBe` Right ()
        it "binds the honest rotation stretched to every size up to the 2,048-byte bound" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                mapM_
                    ( \size ->
                        eventBinding (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeEventBytes = padAnchor size (acRaw c)}
                            `shouldBe` Right ()
                    )
                    [1025, 1500, 2048]
        it "refuses the honest rotation stretched to 2,049 bytes" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                eventBinding (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeEventBytes = padAnchor 2049 (acRaw c)}
                    `shouldBe` Left AEEventNotCanonical
        it "undecodable bytes are not the canonical rotation" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                refuses c (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeEventBytes = "rot"}
        it "an inception is not the canonical rotation" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                refuses c (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeEventBytes = acRaw c <> "!"}
        it "another identifier" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = acCreated c
                 in refuses c d (spellingOfView d){qsAid = BS.map (\b -> if b == 69 then 70 else b) (qsAid (spellingOfView d))} (acEvidence c)
        it "another sequence number" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = (acCreated c){cdNativeSn = cdNativeSn (acCreated c) + 1}
                 in refuses c d (spellingOfView d) (acEvidence c)
        it "other current keys" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = acCreated c
                 in refuses c d (spellingOfView d){qsCurKeys = reverse (qsCurKeys (spellingOfView d))} (acEvidence c)
        it "another current threshold" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = (acCreated c){cdCurThreshold = Unweighted 1}
                 in refuses c d (spellingOfView d) (acEvidence c)
        it "other next keys" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = (acCreated c){cdNextKeys = reverse (cdNextKeys (acCreated c))}
                 in refuses c d (spellingOfView d) (acEvidence c)
        it "another next threshold" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = (acCreated c){cdNextThreshold = Unweighted 1}
                 in refuses c d (spellingOfView d) (acEvidence c)
        it "another witness cut" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                refuses c (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeWitCut = []}
        it "another witness add" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                refuses c (acCreated c) (spellingOfView (acCreated c)) (acEvidence c){aeWitAdd = []}
        it "another toad" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let d = (acCreated c){cdToad = cdToad (acCreated c) + 1}
                 in refuses c d (spellingOfView d) (acEvidence c)

-- ---------------------------------------------------------------
-- V5: controller-evidence negatives (folded into eq6 by advanceEqualities)
-- ---------------------------------------------------------------

controllerEvidenceNegatives :: SpecWith Value
controllerEvidenceNegatives =
    describe "V5: controller-evidence negatives (eq6)" $ do
        it
            "bad index: ctrl_sigs index out of range -> Eq6CurrentQuorumUnsatisfied"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                let (_, sig) = first1 (aeCtrlSigs (acEvidence c))
                 in runAdvWith c (acEvidence c){aeCtrlSigs = [(99, sig)]}
                        `shouldBe` Left
                            (AdvMessageInvalid Eq6CurrentQuorumUnsatisfied)
        it
            "#219: a signature over the old AdvanceMessage CBOR preimage no longer verifies against event_bytes -> Eq6CurrentQuorumUnsatisfied"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                let msg =
                        reconstructAdvanceMessage
                            (acSpent c)
                            (acCreated c)
                            (aeWitCut (acEvidence c))
                            (aeWitAdd (acEvidence c))
                    oldPreimageSigs = signAll (canonicalCbor msg) (acRotSigners c)
                 in runAdvWith
                        c
                        (acEvidence c){aeCtrlSigs = oldPreimageSigs}
                        `shouldBe` Left
                            (AdvMessageInvalid Eq6CurrentQuorumUnsatisfied)
        it "below threshold: 1 of kt=2 -> Eq6CurrentQuorumUnsatisfied" $
            \fx -> withCase fx "adv_wit_2key" $ \c ->
                runAdvWith
                    c
                    (acEvidence c)
                        { aeCtrlSigs = take 1 (aeCtrlSigs (acEvidence c))
                        }
                    `shouldBe` Left
                        (AdvMessageInvalid Eq6CurrentQuorumUnsatisfied)
        it
            "stolen full spent-current quorum (icp keys) cannot rotate -> Eq6CurrentQuorumUnsatisfied"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                let stolen = signAll (acRaw c) (acIcpSigners c)
                 in runAdvWith c (acEvidence c){aeCtrlSigs = stolen}
                        `shouldBe` Left
                            (AdvMessageInvalid Eq6CurrentQuorumUnsatisfied)
        it
            "substituted successor evidence (uncommitted board) -> Eq6PriorNextQuorumUnsatisfied"
            $ \fx -> withCase fx "adv_wit_2key" $ \c -> do
                let substituted = (acCreated c){cdCurKeys = acIcpKeys c}
                    sigs = signAll (acRaw c) (acIcpSigners c)
                advancePredicate
                    (acSpent c)
                    substituted
                    (spellingOfView substituted)
                    (acEvidence c){aeCtrlSigs = sigs}
                    `shouldBe` Left
                        (AdvMessageInvalid Eq6PriorNextQuorumUnsatisfied)

-- ---------------------------------------------------------------
-- #219 permissionless-holds + anti-replay falsifiability (spec.md
-- "Anti-replay analysis"). RED on the current (unmodified) validator.
-- ---------------------------------------------------------------

permissionlessHoldsAndAntiReplay :: SpecWith Value
permissionlessHoldsAndAntiReplay =
    describe "#219 permissionless-holds + anti-replay (eq5)" $ do
        it
            "adv_wit_2key: stranger evidence (event_bytes + rot_sigs only) accepted"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                runAdvWith c (acEvidence c) `shouldBe` Right ()
        it
            "adv_keep: stranger evidence (event_bytes + rot_sigs only) accepted"
            $ \fx -> withCase fx "adv_keep" $ \c ->
                runAdvWith c (acEvidence c) `shouldBe` Right ()
        it
            "seq skips ahead of spent.seq+1 (native_sn otherwise legitimate) -> Eq5SequenceMismatch"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                -- #219: ctrl_sigs verify against event_bytes directly,
                -- independent of any created-datum field, so the honest
                -- (already event_raw-signed) evidence needs no re-signing
                -- for this datum-only mutation.
                let skippedCreated =
                        (acCreated c){cdSeq = cdSeq (acCreated c) + 1}
                 in advancePredicate
                        (acSpent c)
                        skippedCreated
                        (spellingOfView skippedCreated)
                        (acEvidence c)
                        `shouldBe` Left (AdvMessageInvalid Eq5SequenceMismatch)

-- ---------------------------------------------------------------
-- V4 delta malformations (W1/W2/eq7/eq8)
-- ---------------------------------------------------------------

deltaMalformations :: SpecWith Value
deltaMalformations =
    describe "V4 delta malformations (W1/W2/eq7/eq8)" $ do
        it "duplicate cut -> EqW1CutInvalid" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let cut = first1 (aeWitCut (acEvidence c))
                 in runAdvWith c (acEvidence c){aeWitCut = [cut, cut]}
                        `shouldBe` Left (AdvMessageInvalid EqW1CutInvalid)
        it "cut of a non-member witness -> EqW1CutInvalid" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                runAdvWith
                    c
                    (acEvidence c){aeWitCut = aeWitAdd (acEvidence c)}
                    `shouldBe` Left (AdvMessageInvalid EqW1CutInvalid)
        it "duplicate add -> EqW2AddInvalid" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let add = first1 (aeWitAdd (acEvidence c))
                 in runAdvWith c (acEvidence c){aeWitAdd = [add, add]}
                        `shouldBe` Left (AdvMessageInvalid EqW2AddInvalid)
        it "add already present among survivors -> EqW2AddInvalid" $
            \fx -> withCase fx "adv_wit_2key" $ \c ->
                let survivor = first1 (acSurvivors c)
                 in runAdvWith c (acEvidence c){aeWitAdd = [survivor]}
                        `shouldBe` Left (AdvMessageInvalid EqW2AddInvalid)
        it "cut/add overlap -> EqW2AddInvalid" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                runAdvWith
                    c
                    (acEvidence c){aeWitAdd = aeWitCut (acEvidence c)}
                    `shouldBe` Left (AdvMessageInvalid EqW2AddInvalid)
        it
            "derived-set mismatch (datum keeps outgoing set) -> Eq7CreatedStateMismatch"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                advancePredicate
                    (acSpent c)
                    (acCreated c){cdWitnesses = acOldWitnesses c}
                    (spellingOfView (acCreated c))
                    (acEvidence c)
                    `shouldBe` Left
                        (AdvMessageInvalid Eq7CreatedStateMismatch)
        it
            "wrong survivor order (adds before survivors) -> Eq7CreatedStateMismatch"
            $ \fx -> withCase fx "adv_wit_2key" $ \c ->
                let wrongOrder =
                        aeWitAdd (acEvidence c) <> acSurvivors c
                 in advancePredicate
                        (acSpent c)
                        (acCreated c){cdWitnesses = wrongOrder}
                        (spellingOfView (acCreated c))
                        (acEvidence c)
                        `shouldBe` Left
                            (AdvMessageInvalid Eq7CreatedStateMismatch)
        it "toad out of bounds -> Eq8CreatedIllFormed ToadRange" $ \fx ->
            withCase fx "adv_wit_2key" $ \c -> do
                let badToad = toInteger (length (acNewSet c)) + 5
                    created = (acCreated c){cdToad = badToad}
                advancePredicate
                    (acSpent c)
                    created
                    (spellingOfView created)
                    (acEvidence c)
                    `shouldBe` Left
                        (AdvMessageInvalid (Eq8CreatedIllFormed ToadRange))

-- ---------------------------------------------------------------
-- V7: incoming-set witness receipt-quorum negatives
-- ---------------------------------------------------------------

receiptQuorumNegatives :: SpecWith Value
receiptQuorumNegatives =
    describe "V7: incoming-set witness receipt-quorum negatives" $ do
        it "receipt-free advance rejected (toad=2, no receipts)" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                runAdvWith c (acEvidence c){aeWitReceipts = []}
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "below-toad receipts: 1 of 2 rejected" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                runAdvWith
                    c
                    (acEvidence c)
                        { aeWitReceipts =
                            take 1 (aeWitReceipts (acEvidence c))
                        }
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "bad/out-of-range receipt index does not count" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let r0 = first1 (aeWitReceipts (acEvidence c))
                 in runAdvWith
                        c
                        (acEvidence c){aeWitReceipts = [r0, (99, snd r0)]}
                        `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "bad receipt signature does not count" $ \fx ->
            withCase fx "adv_wit_2key" $ \c -> do
                let receipts = aeWitReceipts (acEvidence c)
                    r0 = first1 receipts
                    r1 = receipts !! 1
                    corrupted = second flipByte r1
                runAdvWith
                    c
                    (acEvidence c){aeWitReceipts = [r0, corrupted]}
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "duplicate receipt index counts once" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                let r0 = first1 (aeWitReceipts (acEvidence c))
                 in runAdvWith c (acEvidence c){aeWitReceipts = [r0, r0]}
                        `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it
            "wrong-member index: a valid sig at a different in-range index does not count"
            $ \fx -> withCase fx "adv_wit_2key" $ \c -> do
                let receipts = aeWitReceipts (acEvidence c)
                    r0 = first1 receipts
                    r1 = receipts !! 1
                    relabeled = (1, snd r0)
                runAdvWith
                    c
                    (acEvidence c){aeWitReceipts = [relabeled, r1]}
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "receipt by a cut witness never counts at any index" $
            \fx -> withCase fx "adv_wit_2key" $ \c -> do
                let cutKey = first1 (aeWitCut (acEvidence c))
                    cutSigner = signerFor (acOldWitnessSigners c) cutKey
                    cutSig = signOver cutSigner (acRaw c)
                    attempts =
                        [ (idx, cutSig)
                        | idx <- [0 .. length (acNewSet c) - 1]
                        ]
                runAdvWith c (acEvidence c){aeWitReceipts = attempts}
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it "outgoing-only quorum at old board positions rejected" $
            \fx -> withCase fx "adv_wit_2key" $ \c -> do
                let attempts =
                        [ (idx, signOver sk (acRaw c))
                        | (idx, (_, sk)) <-
                            zip [0 ..] (acOldWitnessSigners c)
                        ]
                runAdvWith c (acEvidence c){aeWitReceipts = attempts}
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied
        it
            "adv_downgrade: any supplied receipt entry rejects (toad=0 requires none)"
            $ \fx -> withCase fx "adv_downgrade" $ \c ->
                runAdvWith
                    c
                    (acEvidence c)
                        { aeWitReceipts = [(0, BS.replicate 64 0)]
                        }
                    `shouldBe` Left AdvReceiptQuorumUnsatisfied

-- ---------------------------------------------------------------
-- The prior next rule authorises signing as the model's Threshold.satisfied does (a declared rule may be admissible and
-- still authorise nothing)
-- ---------------------------------------------------------------

priorSigning :: SpecWith Value
priorSigning =
    describe "the prior next rule authorises signing as the model does" $ do
        let against c spent =
                advancePredicate
                    spent
                    (acCreated c)
                    (spellingOfView (acCreated c))
                    (acEvidence c)
        it "adv_wit_2key: the committed rule accepts the honest evidence (the control)" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                against c (acSpent c) `shouldBe` Right ()
        it "adv_wit_2key: a prior numeric zero over two commitments authorises nothing -> Eq6PriorNextQuorumUnsatisfied" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                against c (acSpent c){scNextThreshold = Unweighted 0}
                    `shouldBe` Left (AdvMessageInvalid Eq6PriorNextQuorumUnsatisfied)
        it "adv_wit_2key: a prior weighted rule over fewer positions than commitments authorises nothing" $ \fx ->
            withCase fx "adv_wit_2key" $ \c ->
                against c (acSpent c){scNextThreshold = Weighted [[Weight 1 1]]}
                    `shouldBe` Left (AdvMessageInvalid Eq6PriorNextQuorumUnsatisfied)

-- ---------------------------------------------------------------
-- The signed fact of an advance, read from the evidence the attested generation writes: the five field AdvanceEvidence
-- ---------------------------------------------------------------

signedFactEvidence :: SpecWith Value
signedFactEvidence =
    describe "the signed fact of an advance reads the five field evidence of the attested generation" $ do
        let curKeys = PLC.List [PLC.B (BS.replicate 32 0x01), PLC.B (BS.replicate 32 0x02)]
            nextKeys = PLC.List [PLC.B (BS.replicate 32 0x03), PLC.B (BS.replicate 32 0x04)]
            threshold n = PLC.Constr 0 [PLC.I n]
            live keys nextCommitments =
                PLC.Constr
                    1
                    [ PLC.Constr
                        0
                        [ PLC.B (BS.replicate 32 0xaa)
                        , PLC.I 0
                        , PLC.I 0
                        , PLC.I 0
                        , PLC.Constr 0 []
                        , PLC.I 0
                        , PLC.I 0
                        , PLC.I 0
                        , PLC.Constr 0 [keys, threshold 2, nextCommitments, threshold 2, PLC.List [], PLC.I 0]
                        ]
                    ]
            spent = live curKeys nextKeys
            -- the datum keeps the current keys as the qualified text they were signed in; the fact names their raw payloads
            qualifiedKey byte = PLC.B (qualify codeD (BS.replicate 32 byte))
            successor = live (PLC.List [qualifiedKey 0x05, qualifiedKey 0x06]) (PLC.List [PLC.B (BS.replicate 32 0x07)])
            unqualified = live (PLC.List [PLC.B (BS.replicate 32 0x05)]) (PLC.List [PLC.B (BS.replicate 32 0x07)])
            evidence = advanceEvidenceData (AdvanceEvidence "the signed event" [] [] [(0, BS.replicate 64 1), (1, BS.replicate 64 2)] [])
            fieldsOf = \case
                PLC.Constr 0 fields -> fields
                other -> error ("not a record: " <> show other)
        it "builds the fact the fact policy decodes: the event, the successor's key material, the spent next rule, the signatures and the receipts" $ \_ -> do
            let fact = signedFactForAdvance spent successor evidence
            fmap (take 1 . fieldsOf) fact `shouldBe` Just [PLC.B "the signed event"]
            fmap (length . fieldsOf) fact `shouldBe` Just 9
            (fact >>= signedFactName) `shouldSatisfy` (/= Nothing)
        it "names the successor's current keys by their raw payloads, not by the qualified text the datum keeps" $ \_ -> do
            let fact = signedFactForAdvance spent successor evidence
            fmap (take 1 . drop 1 . fieldsOf) fact `shouldBe` Just [PLC.List [PLC.B (BS.replicate 32 0x05), PLC.B (BS.replicate 32 0x06)]]
        it "refuses a successor whose current keys are not qualified keys" $ \_ ->
            signedFactForAdvance spent unqualified evidence `shouldBe` Nothing
        it "reads the spent next commitments and threshold, not the successor's" $ \_ -> do
            let fact = signedFactForAdvance spent successor evidence
            fmap (take 2 . drop 5 . fieldsOf) fact `shouldBe` Just [nextKeys, threshold 2]
        it "refuses evidence of another field count: the fifteen fields of the older wire are not read" $ \_ -> do
            let fifteen = PLC.Constr 0 (replicate 15 (PLC.B ""))
                four = PLC.Constr 0 (take 4 (fieldsOf evidence))
            signedFactForAdvance spent successor fifteen `shouldBe` Nothing
            signedFactForAdvance spent successor four `shouldBe` Nothing
        it "refuses a datum that is no live checkpoint" $ \_ ->
            signedFactForAdvance (PLC.Constr 0 []) successor evidence `shouldBe` Nothing
        describe "a threshold with a group of keys: constructor one, the outer fraction and the list of member fractions" $ do
            let fraction n d = PLC.Constr 0 [PLC.I n, PLC.I d]
                flat = fraction
                group outer members = PLC.Constr 1 [outer, PLC.List members]
                weighted clauses = PLC.Constr 1 [PLC.List [PLC.List clause | clause <- clauses]]
                grouped = weighted [[group (fraction 1 2) [fraction 1 2, fraction 1 2], flat 1 2]]
                liveWith curThreshold nextThreshold =
                    PLC.Constr
                        1
                        [ PLC.Constr
                            0
                            [ PLC.B (BS.replicate 32 0xaa)
                            , PLC.I 0
                            , PLC.I 0
                            , PLC.I 0
                            , PLC.Constr 0 []
                            , PLC.I 0
                            , PLC.I 0
                            , PLC.I 0
                            , PLC.Constr 0 [PLC.List [qualifiedKey 0x05, qualifiedKey 0x06], curThreshold, PLC.List [PLC.B (BS.replicate 32 0x07), PLC.B (BS.replicate 32 0x08), PLC.B (BS.replicate 32 0x09)], nextThreshold, PLC.List [], PLC.I 0]
                            ]
                        ]
                factOf spentRule successorRule = signedFactForAdvance (liveWith (threshold 2) spentRule) (liveWith successorRule (threshold 1)) evidence
            it "builds the fact of a rotation whose spent next rule has a group, and names it" $ \_ -> do
                let fact = factOf grouped (threshold 1)
                fmap (take 1 . drop 6 . fieldsOf) fact `shouldBe` Just [grouped]
                (fact >>= signedFactName) `shouldSatisfy` (/= Nothing)
            it "builds the fact of a rotation whose successor's current rule has a group, and names it" $ \_ -> do
                let fact = factOf (threshold 1) grouped
                fmap (take 1 . drop 2 . fieldsOf) fact `shouldBe` Just [grouped]
                (fact >>= signedFactName) `shouldSatisfy` (/= Nothing)
            it "names the grouped and the flat spelling of the same weights differently" $ \_ -> do
                let flatRule = weighted [[flat 1 2, flat 1 2, flat 1 2]]
                (factOf grouped (threshold 1) >>= signedFactName) `shouldNotBe` (factOf flatRule (threshold 1) >>= signedFactName)
            it "refuses a group whose outer weight is not a fraction, whose member is not a fraction, or that holds a group" $ \_ -> do
                (factOf (weighted [[PLC.Constr 1 [PLC.I 1, PLC.List []]]]) (threshold 1) >>= signedFactName) `shouldBe` Nothing
                (factOf (weighted [[group (fraction 1 2) [PLC.B "x"]]]) (threshold 1) >>= signedFactName) `shouldBe` Nothing
                (factOf (weighted [[group (fraction 1 2) [group (fraction 1 2) []]]]) (threshold 1) >>= signedFactName) `shouldBe` Nothing
            it "refuses a weight of another constructor, and a group of the wrong arity" $ \_ -> do
                (factOf (weighted [[PLC.Constr 2 [PLC.I 1, PLC.I 2]]]) (threshold 1) >>= signedFactName) `shouldBe` Nothing
                (factOf (weighted [[PLC.Constr 1 [fraction 1 2]]]) (threshold 1) >>= signedFactName) `shouldBe` Nothing
