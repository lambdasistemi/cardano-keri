{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Registry.Denominators
Description : The largest denominators the 1,024-byte event cap admits
-}
module E2E.Registry.Denominators (
    largeDenominatorJourney,
    syntheticSigners,
    publicKeyOf,
    syntheticThresholdText,
    syntheticThreshold,
    largestSyntheticDigits,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN, deriveVerKeyDSIGN, rawSerialiseVerKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.CESR (qb64Aid, qb64Verkey)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), KeyStateView (..), rotatedLive)
import Cardano.KERI.AID.Checkpoint.Registration (
    RegistrationEvidence (..),
    hex6,
    listJson,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..))
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), inceptionFromEvent)
import Cardano.KERI.Deployment.RefusalAt (purposeName)
import Cardano.KERI.Deployment.RegistryChain (bookingDenominatorLimit, rotationDenominatorLimit)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL)
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (bodyTxL, eraProtVerLow)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisSignKey, mkSignKey)
import Cardano.Node.Client.Provider (Provider (..))
import Control.Exception (IOException, try)
import Control.Monad (unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.Either (rights)
import Data.Map.Strict qualified as Map
import Data.Text.Encoding qualified as Text
import Data.Word (Word8)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import Lens.Micro ((^.))
import System.Environment (lookupEnv)

-- | The two current signers and the two next signers of the synthetic identity.
syntheticSigners :: Word8 -> ([SignKeyDSIGN Ed25519DSIGN], [SignKeyDSIGN Ed25519DSIGN])
syntheticSigners identity =
    ( [mkSignKey (BS.replicate 32 (0x71 + 4 * identity)), mkSignKey (BS.replicate 32 (0x72 + 4 * identity))]
    , [mkSignKey (BS.replicate 32 (0x73 + 4 * identity)), mkSignKey (BS.replicate 32 (0x74 + 4 * identity))]
    )

publicKeyOf :: SignKeyDSIGN Ed25519DSIGN -> ByteString
publicKeyOf = rawSerialiseVerKeyDSIGN . deriveVerKeyDSIGN

-- | The threshold text of the shape the bound is argued for: the weight 1 and the zero weight over a denominator of this many nines.
syntheticThresholdText :: Int -> ByteString
syntheticThresholdText digits = "[\"1\",\"0/" <> B8.replicate digits '9' <> "\"]"

syntheticThreshold :: Int -> Threshold
syntheticThreshold digits = Weighted [[Weight 1 1, Weight 0 (10 ^ digits - 1)]]

{- | A signed inception of the synthetic identity: two current keys under the threshold of this many digits, and either
two next keys under a count of two or none (the shape of the largest event). The said is the digest of the event with its
two digests blank, as a controller's software computes it.
-}
syntheticInception :: Word8 -> Int -> Bool -> InceptionExport
syntheticInception identity digits withNext =
    either (error . ("the synthetic inception is refused by the importer: " <>)) id (inceptionFromEvent raw (indexedSignaturesOver raw current) [])
  where
    (current, next) = syntheticSigners identity
    nextDigests = [blake3Hash (qb64Verkey (publicKeyOf signer)) | withNext, signer <- next]
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"icp\",\"d\":\""
            , said
            , "\",\"i\":\""
            , said
            , "\",\"s\":\"0\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) current)
            , ",\"nt\":\""
            , if withNext then "2" else "0"
            , "\",\"n\":"
            , listJson (map qb64Aid nextDigests)
            , ",\"bt\":\"0\",\"b\":[],\"c\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    aidRaw = blake3Hash (body blankSaid size)
    aidText = qb64Aid aidRaw
    raw = body aidText size

{- | The signed rotation of the synthetic identity: it reveals the two next keys under a threshold of this many digits, declares
no next keys, signed by both (the count of two the inception declared). Its successor key state, and the signatures.
-}
syntheticRotation :: Word8 -> Int -> InceptionExport -> (AdvanceEvidence, KeyStateView)
syntheticRotation identity digits inception =
    ( AdvanceEvidence raw [] [] (indexedSignaturesOver raw next) []
    , (inceptionDatum inception)
        { cdCurKeys = map publicKeyOf next
        , cdCurThreshold = syntheticThreshold digits
        , cdNextKeys = []
        , cdNextThreshold = Unweighted 0
        , cdSeq = 1
        , cdNativeSn = 1
        }
    )
  where
    (_, next) = syntheticSigners identity
    aidText = Text.encodeUtf8 (inceptionAid inception)
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"rot\",\"d\":\""
            , said
            , "\",\"i\":\""
            , aidText
            , "\",\"s\":\"1\",\"p\":\""
            , aidText
            , "\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) next)
            , ",\"nt\":\"0\",\"n\":[],\"bt\":\"0\",\"br\":[],\"ba\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

-- | The most digits a synthetic event of this shape holds at the 1,024-byte event cap, from the event with one digit (each digit is a byte).
largestSyntheticDigits :: ByteString -> Int
largestSyntheticDigits eventOfOneDigit = 1_024 - BS.length eventOfOneDigit + 1

{- | The largest denominators in whole transactions on the local chain (A-013, A-015): the booking and the fold of the largest
inception, and the attested advance of rotations of growing denominators, each evaluated as a whole transaction against the
transaction limits, the largest one that fits submitted and its successor read back. Every line is a measurement of a whole
transaction (its units by script, the sum of them with the margin the submission declares, the limits); none is an estimate.
-}
largeDenominatorJourney :: CheckpointEnv -> IO ()
largeDenominatorJourney env = do
    params <- withinSecs 30 "query the transaction limits" (queryProtocolParams (envProvider env))
    rotationIdentity <- maybe 0 read <$> lookupEnv "KERI_SYNTH_IDENTITY"
    let ExUnits limitMemory limitSteps = params ^. ppMaxTxExUnitsL
        provider = envProvider env
        bookingDigits = largestSyntheticDigits (reEventBytes (inceptionEvidence (syntheticInception 1 1 False)))
        rotationBase = syntheticInception rotationIdentity 1 True
        rotationDigits = largestSyntheticDigits (aeEventBytes (fst (syntheticRotation rotationIdentity 1 rotationBase)))
    dbg ("large denominators: limits " <> show (limitMemory, limitSteps) <> "; largest inception " <> show bookingDigits <> " digits, largest rotation " <> show rotationDigits <> " digits")
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env rotationBase
    references <- requireMoveReferences env
    let evaluateAt = evaluateOn rotationIdentity rotationBase checkpointRef registered
        evaluateOn identity base ref booked digits = do
            let (evidence, successor) = syntheticRotation identity digits base
            (tx, expected) <- buildRotationTxWith (advanceOp evidence) Map.empty env ref references booked successor
            let txBytes = BSL.length (serialize (eraProtVerLow @ConwayEra) (addKeyWitness genesisSignKey tx))
            observed <- withinSecs 120 ("evaluate the rotation of " <> show digits <> " digits") (evaluateTx provider (addKeyWitness genesisSignKey tx))
            let units = rights (Map.elems observed)
                failures = [purposeName p | (p, Left _) <- Map.toList observed]
                total@(ExUnits totalMemory totalSteps) = foldr addExUnits (ExUnits 0 0) units
                ExUnits marginMemory marginSteps = foldr (addExUnits . deterministicMargin) (ExUnits 0 0) units
                complete = null failures && Map.keysSet observed == expected
                fitsObserved = complete && totalMemory <= limitMemory && totalSteps <= limitSteps
                fitsMargin = complete && marginMemory <= limitMemory && marginSteps <= limitSteps
            dbg
                ( "large denominators: rotation of "
                    <> show digits
                    <> " digits (identity "
                    <> show identity
                    <> ", unsigned-evaluated transaction "
                    <> show txBytes
                    <> " bytes, fee "
                    <> show (tx ^. bodyTxL . feeTxBodyL)
                    <> "): units "
                    <> show [(purposeName p, u) | (p, Right u) <- Map.toList observed]
                    <> "; total "
                    <> show total
                    <> "; with the submission's margin "
                    <> show (marginMemory, marginSteps)
                    <> "; limits "
                    <> show (limitMemory, limitSteps)
                    <> (if null failures then "" else "; failed " <> show failures)
                    <> "; at the observed units: "
                    <> (if fitsObserved then "fits" else "does not fit")
                    <> "; at the submission's margin: "
                    <> (if fitsMargin then "fits" else "does not fit")
                )
            pure (fitsObserved, fitsMargin)
        -- the largest digit count of a monotone predicate, between one that holds and one that does not
        largestWhere holds low high
            | high - low <= 1 = pure low
            | otherwise = do
                let middle = (low + high) `div` 2
                ok <- holds middle
                if ok then largestWhere holds middle high else largestWhere holds low middle
        scan = filter (<= rotationDigits) [100, 300, 500, 550, 600, 650, rotationDigits]
    scanned <- traverse (\d -> (,) d <$> evaluateAt d) scan
    unless (all (fst . snd) (take 1 scanned)) $ fail "the smallest rotation of the scan does not fit a transaction"
    let lastWith pick = maximum [d | (d, r) <- scanned, pick r]
        firstWithout pick = minimum ([d | (d, r) <- scanned, not (pick r)] <> [rotationDigits + 1])
        cutoffOf pick = if firstWithout pick > rotationDigits then pure rotationDigits else largestWhere (fmap pick . evaluateAt) (lastWith pick) (firstWithout pick)
    cutoffObserved <- cutoffOf fst
    cutoffMargin <- cutoffOf snd
    dbg ("large denominators: the largest rotation that fits at its observed units has " <> show cutoffObserved <> " digits; at the submission's margin, " <> show cutoffMargin <> " digits; the largest admitted rotation has " <> show rotationDigits)
    -- every digit count from 540 up, evaluated one by one: the cost depends on the digits of the event as well as on their count,
    -- so no monotonicity is assumed; the verdicts at the observed units and at the margin are all reported
    let exhaustive = filter (<= rotationDigits) [540 .. 664]
    swept <- traverse (\d -> (,) d <$> evaluateAt d) exhaustive
    dbg ("large denominators: at the observed units, fits " <> show [d | (d, (True, _)) <- swept] <> "; does not fit " <> show [d | (d, (False, _)) <- swept])
    dbg ("large denominators: at the submission's margin, fits " <> show [d | (d, (_, True)) <- swept] <> "; does not fit " <> show [d | (d, (_, False)) <- swept])
    -- the largest that fits with the margin the submission declares, submitted
    let (evidence, successor) = syntheticRotation rotationIdentity cutoffMargin rotationBase
    txId <- submitTwoPassRotation (advanceOp evidence) env ("attested advance of " <> show cutoffMargin <> " digits") checkpointRef references registered successor
    settled <-
        pollOutput provider txId [0, 1] (holdsCheckpointToken env successor)
            >>= requireJust "the largest rotation that fits did not settle"
    successorFacts <- requireJust "the rotation is not an advance of the live checkpoint" (rotatedLive (checkpointFacts registered) successor)
    unless (extractDatum (snd settled) == Just (V2 successorFacts)) $ fail "the successor the node holds is not the datum the largest rotation writes"
    dbg ("large denominators: the rotation of " <> show cutoffMargin <> " digits settled, tx " <> show txId)
    -- the bookings: each of a growing denominator is a whole transaction (the library's booking, two-pass, submitted, with the margin);
    -- the first that does not fit is the whole transaction over the limit
    let bookAt digits = do
            let inception = syntheticInception (fromIntegral (digits `mod` 40) + 2) digits False
            outcome <- try @IOException (bookRegistration env inception)
            case outcome of
                Right _ -> dbg ("large denominators: booking of " <> show digits <> " digits: submitted and settled") >> pure True
                Left failure -> dbg ("large denominators: booking of " <> show digits <> " digits: " <> show failure) >> pure False
    bookingFits <- traverse (\d -> (,) d <$> bookAt d) (filter (<= bookingDigits) [500, 600, 650, 680, 700, bookingDigits])
    let bookedOk = [d | (d, True) <- bookingFits]
        bookedOver = [d | (d, False) <- bookingFits]
    cutoffBooking <-
        if null bookedOver
            then pure bookingDigits
            else largestWhere bookAt (if null bookedOk then 1 else maximum bookedOk) (minimum bookedOver)
    dbg ("large denominators: the largest booking that fits at the submission's margin has " <> show cutoffBooking <> " digits; the largest admitted inception has " <> show bookingDigits)
    -- the limits the builder states (A-016) are measurements: the journey holds the measurement to them
    when (cutoffBooking < bookingDigits) $
        dbg ("large denominators: BLOCKED (reported, not a failure of the journey): the booking of the largest admitted inception (" <> show bookingDigits <> " digits) does not fit a transaction at the submission's margin; the largest that fits has " <> show cutoffBooking <> " digits")
    unless (cutoffBooking >= bookingDenominatorLimit) $
        fail ("the largest booking that fits (" <> show cutoffBooking <> " digits) is below the limit the builder states (" <> show bookingDenominatorLimit <> ")")
    unless (cutoffMargin >= rotationDenominatorLimit) $
        fail ("the largest rotation that fits (" <> show cutoffMargin <> " digits) is below the limit the builder states (" <> show rotationDenominatorLimit <> ")")
