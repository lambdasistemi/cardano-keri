{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Checkpoint.Builders
Description : The checkpoint transaction builders and their submission, for the end-to-end suite
-}
module E2E.Checkpoint.Builders (
    roleAddress,
    RotateStoryFixture (..),
    ConvictStoryFixture (..),
    loadLifecycleFixture,
    loadRotateStoryFixture,
    loadConvictStoryFixture,
    indexedSignaturesOver,
    rotateSpentCheckpoint,
    signedRotateEvidence,
    buildHashProofMintTx,
    registeredFacts,
    RotationOp (..),
    advanceOp,
    freezeOp,
    depositOp,
    freezeParams,
    buildRotationTxWith,
    advanceSpendExUnits,
    rejectConvictEvidence,
    submitTwoPassConvict,
    ConvictBuild,
    ConvictHook,
    submitTwoPassConvictVia,
    evaluateConvictVia,
    buildConvictStoryTxWith,
    buildConvictStoryTxAt,
    BuiltConviction (..),
    ConvictSharing (..),
    mergeConvictions,
    liveReservation,
    beneficiarySignKey,
    rejectRotateEvidence,
    rejectRotation,
    submitTwoPassAdvance,
    submitTwoPassRotation,
    submitTwoPassWith,
    stageCheckpointInput,
    buildAdvanceTx,
    mkStateOutput,
    premiumOutputIndex,
    withLovelace,
    addLovelace,
    assertConvictSettlement,
    slotStartPosixMs,
    spendingIndex,
    Beneficiary (..),
    storyConvictor,
    settlementRefundIndex,
    commitmentNonce,
    outputRefOf,
    declaredSlotRange,
    reservationSpanValidity,
    tipValidity,
    wideValidity,
    tipValidityPlanned,
    awaitTipPast,
    convictionTargetOf,
    openLiveReservation,
    checkpointToken,
    mintHashProof,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN, genKeyDSIGN, rawSerialiseSigDSIGN, signDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.BountyCommitment (
    BountyCommitment (..),
    BountyCommitmentPlan (..),
    BountyMint (..),
    BountyScope (..),
    BountySpend (..),
    CommitmentFamily (..),
    CommitmentParameters (..),
    CommitmentPayout (..),
    ConvictionTarget (..),
    ResolvedCommitment (..),
    SlotRange (..),
    atOrAfter,
    atOrBefore,
    prepareBountyCommitment,
 )
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), convictedOf, keyMaterialOf, liveOfInception, liveOfKeyState, rotatedLive)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Enforcement (EnforcementEvidence (..))
import Cardano.KERI.AID.Checkpoint.Entitlement (EntitledEnforcementPlan (..), enforcementEvidenceDigest)
import Cardano.KERI.AID.Checkpoint.Freeze (
    FreezeEvidence (..),
    FreezeParams (..),
    FreezeSettlement (..),
    freezeSettlement,
    frozenLive,
 )
import Cardano.KERI.AID.Checkpoint.FreezeBond (
    Inclusivity (..),
    RawBound (..),
    Role (..),
 )
import Cardano.KERI.AID.Checkpoint.Message (
    SpentCheckpoint (..),
    deriveAidAssetName,
 )
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumFromData)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..))
import Cardano.KERI.AID.Checkpoint.Value (
    RotationSettlement (..),
    checkpointMinAda,
    heldValue,
    rotationSettlement,
    withValue,
 )
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, advanceSpendRedeemerData, asPlcData, convictObserverRedeemerData, convictSpendRedeemerData, freezeEvidenceData)
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.AID.E2E.Rejection (ledgerRejection, refuseSpentInterval)
import Cardano.KERI.AID.Migration.Types (OutputRef (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), inceptionFromEvent)
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), purposeName, verdictAt)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex, scriptExUnits)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Register qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..), activeTokenName, repaymentDatumOf, repaymentOutput)
import Cardano.Ledger.Address (
    AccountAddress (..),
    AccountId (..),
    Addr (..),
    Withdrawals (..),
    decodeAddr,
    serialiseAddr,
 )
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, feeTxBodyL, inputsTxBodyL, mintTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL, reqSignerHashesTxBodyL, vldtTxBodyL, withdrawalsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), StrictMaybe (SJust), TxIx (..))
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams, bodyTxL, eraProtVerLow)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisSignKey, keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (
    LedgerSnapshot (..),
    Provider (..),
    SlotNo (..),
 )
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Node.Client.Validity (ValidityChoice (AutoLongest))
import Cardano.Tx.Balance (
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTx,
    balanceTxWith,
    computeScriptIntegrity,
 )
import Control.Concurrent (threadDelay)
import Control.Monad (forM_, unless, when)
import Data.Aeson (Value (..), eitherDecodeFileStrict, object, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Functor ((<&>))
import Data.List (elemIndex, find)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Text
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Word (Word32, Word8)
import E2E.Checkpoint.Devnet
import KERI.CESR (Primitive (..), parsePrimitive)
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum, scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)

roleAddress :: CheckpointEnv -> Role -> Addr
roleAddress env Active =
    Addr Testnet (ScriptHashObj (envCheckpointHash env)) StakeRefNull

data RotateStoryFixture = RotateStoryFixture
    { rsRegistration :: !InceptionExport
    , rsCreated :: !KeyStateView
    , rsUnsignedEvidence :: !AdvanceEvidence
    , rsRotationSigners :: ![SignKeyDSIGN Ed25519DSIGN]
    , rsCurrentSigners :: ![SignKeyDSIGN Ed25519DSIGN]
    }

data ConvictStoryFixture = ConvictStoryFixture
    { fsFirstRotation :: !RotateStoryFixture
    , fsConflictEvidence :: !EnforcementEvidence
    , fsRecordedEvidence :: !EnforcementEvidence
    , fsResponseRotation :: !RotateStoryFixture
    , fsClaimedSiblingEvidence :: !EnforcementEvidence
    -- ^ the sibling of the claimed rotation: another event at its sequence number, one above the checkpoint's
    , fsClaimedRotation :: !RotateStoryFixture
    -- ^ the rotation after the recorded one: signed by the keys the recorded one committed to, the rotation a claim on the ACTIVE checkpoint names
    }

{- | Use one committed KEL lineage for both the permissionless inception and
the later signed rotation that Arms it.  That keeps the live test on the real
Register output instead of manufacturing a checkpoint-shaped input.
-}
loadLifecycleFixture :: IO (InceptionExport, EnforcementEvidence)
loadLifecycleFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/honest_2key.json"
    value <- eitherDecodeFileStrict path >>= either fail pure
    inception <- either fail pure (atKey "icp" value)
    inceptionSignatures <- either fail pure (indexedSignaturesAt "icp_sigs" value)
    rotation <- either fail pure (atKey "rot" value)
    rotationSignatures <- either fail pure (indexedSignaturesAt "rot_sigs" value)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    rotationWithOffsets <- either fail pure (withDerivedOffsets rotation)
    registration <- either fail pure (registrationFixtureFrom inceptionWithOffsets inceptionSignatures [])
    armEvidence <- either fail pure (enforcementEvidenceFrom rotationWithOffsets rotationSignatures)
    pure (registration, armEvidence)

loadRotateStoryFixture :: IO RotateStoryFixture
loadRotateStoryFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/advance.json"
    root <- eitherDecodeFileStrict path >>= either fail pure
    family <- either fail pure (atKey "adv_wit_2key" root)
    inception <- either fail pure (atKey "icp" family)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    inceptionSignatures <-
        either fail pure (indexedSignaturesAt "icp_sigs" family)
    seeds <- either fail pure (atKey "signer_seeds" family)
    outgoingWitnessSigners <-
        either fail pure (signersAt "witness_outgoing" seeds)
    inceptionRaw <-
        either fail pure (textAt "raw_hex" inception >>= decodeHex)
    let inceptionReceipts =
            indexedSignaturesOver inceptionRaw outgoingWitnessSigners
    registration <-
        either fail pure $
            registrationFixtureFrom
                inceptionWithOffsets
                inceptionSignatures
                inceptionReceipts
    rotation <- either fail pure (atKey "rot" family)
    rotationKed <- either fail pure (atKey "ked" rotation)
    raw <- either fail pure (textAt "raw_hex" rotation >>= decodeHex)
    currentKeys <-
        either fail pure $
            textArrayAt "k" rotationKed >>= traverse verkeyRaw
    nextKeys <-
        either fail pure $
            textArrayAt "n" rotationKed >>= traverse digestRaw
    oldWitnesses <-
        either fail pure $
            atKey "ked" inception
                >>= textArrayAt "b"
                >>= traverse verkeyRaw
    cuts <-
        either fail pure $
            textArrayAt "br" rotationKed >>= traverse verkeyRaw
    adds <-
        either fail pure $
            textArrayAt "ba" rotationKed >>= traverse verkeyRaw
    currentThreshold <- either fail pure (thresholdAt "kt" rotationKed)
    nextThreshold <- either fail pure (thresholdAt "nt" rotationKed)
    toad <- either fail pure (hexIntegerAt "bt" rotationKed)
    nativeSn <- either fail pure (hexIntegerAt "s" rotationKed)
    rotationSigners <-
        either fail pure (signersAt "rotation_current" seeds)
    currentSigners <-
        either fail pure (signersAt "inception_current" seeds)
    witnessReceipts <-
        either fail pure (indexedSignaturesAt "rot_witness_receipts" family)
    let created =
            KeyStateView
                { cdCesrAid = cdCesrAid (inceptionDatum registration)
                , cdCurKeys = currentKeys
                , cdCurThreshold = currentThreshold
                , cdNextKeys = nextKeys
                , cdNextThreshold = nextThreshold
                , cdWitnesses = filter (`notElem` cuts) oldWitnesses <> adds
                , cdToad = toad
                , cdSeq = cdSeq (inceptionDatum registration) + 1
                , cdNativeSn = nativeSn
                }
        unsignedEvidence =
            AdvanceEvidence
                { aeEventBytes = raw
                , aeWitCut = cuts
                , aeWitAdd = adds
                , aeCtrlSigs = []
                , aeWitReceipts = witnessReceipts
                }
    pure
        RotateStoryFixture
            { rsRegistration = registration
            , rsCreated = created
            , rsUnsignedEvidence = unsignedEvidence
            , rsRotationSigners = rotationSigners
            , rsCurrentSigners = currentSigners
            }
  where
    signersAt key value =
        atKey key value
            >>= arrayValues
            >>= traverse
                ( \entry ->
                    textAt "seed_hex" entry
                        >>= decodeHex
                        <&> genKeyDSIGN . mkSeedFromBytes
                )

loadConvictStoryFixture :: IO ConvictStoryFixture
loadConvictStoryFixture = do
    path <- getDataFileName "test/keri-fixtures/fixtures/freeze_story.json"
    root <- eitherDecodeFileStrict path >>= either fail pure
    inception <- either fail pure (atKey "icp" root)
    inceptionWithOffsets <- either fail pure (withDerivedOffsets inception)
    inceptionSignatures <- either fail pure (indexedSignaturesAt "icp_sigs" root)
    inceptionReceipts <-
        either fail pure (indexedSignaturesAt "icp_witness_receipts" root)
    registration <-
        either fail pure $
            registrationFixtureFrom
                inceptionWithOffsets
                inceptionSignatures
                inceptionReceipts
    seeds <- either fail pure (atKey "signer_seeds" root)
    inceptionSigners <-
        either fail pure (seedSignersAt "inception_current" seeds)
    claimSigners <-
        either fail pure (seedSignersAt "rotation_3_current" seeds)
    firstSigners <-
        either fail pure (seedSignersAt "rotation_1_current" seeds)
    responseSigners <-
        either fail pure (seedSignersAt "rotation_2_current" seeds)
    firstRecord <- either fail pure (atKey "rot_1" root)
    first <-
        either fail pure $
            rotateStoryFrom
                registration
                (inceptionDatum registration)
                firstRecord
                firstSigners
                inceptionSigners
    conflictRecord <- either fail pure (atKey "rot_2_conflict" root)
    conflictEvent <- either fail pure (atKey "event" conflictRecord)
    conflictWithOffsets <- either fail pure (withDerivedOffsets conflictEvent)
    conflictSignatures <-
        either fail pure (indexedSignaturesAt "controller_sigs" conflictRecord)
    conflictReceipts <-
        either fail pure (indexedSignaturesAt "witness_receipts" conflictRecord)
    unsignedConflict <-
        either fail pure $
            enforcementEvidenceFrom conflictWithOffsets conflictSignatures
    let conflictEvidence = unsignedConflict{eneWitSigs = conflictReceipts}
    responseRecord <- either fail pure (atKey "rot_2_recorded" root)
    responseEvent <- either fail pure (atKey "event" responseRecord)
    responseWithOffsets <- either fail pure (withDerivedOffsets responseEvent)
    responseControllerSignatures <-
        either fail pure (indexedSignaturesAt "controller_sigs" responseRecord)
    responseReceipts <-
        either fail pure (indexedSignaturesAt "witness_receipts" responseRecord)
    unsignedRecorded <-
        either fail pure $
            enforcementEvidenceFrom
                responseWithOffsets
                responseControllerSignatures
    let recordedEvidence =
            unsignedRecorded{eneWitSigs = responseReceipts}
    response <-
        either fail pure $
            rotateStoryFrom
                registration
                (rsCreated first)
                responseRecord
                responseSigners
                firstSigners
    claimRecord <- either fail pure (atKey "rot_3_recorded" root)
    claimed <-
        either fail pure $
            rotateStoryFrom
                registration
                (rsCreated response)
                claimRecord
                claimSigners
                responseSigners
    siblingRecord <- either fail pure (atKey "rot_3_conflict" root)
    siblingEvent <- either fail pure (atKey "event" siblingRecord)
    siblingWithOffsets <- either fail pure (withDerivedOffsets siblingEvent)
    siblingSignatures <-
        either fail pure (indexedSignaturesAt "controller_sigs" siblingRecord)
    siblingReceipts <-
        either fail pure (indexedSignaturesAt "witness_receipts" siblingRecord)
    unsignedSibling <-
        either fail pure $
            enforcementEvidenceFrom siblingWithOffsets siblingSignatures
    pure
        ConvictStoryFixture
            { fsClaimedSiblingEvidence = unsignedSibling{eneWitSigs = siblingReceipts}
            , fsFirstRotation = first
            , fsConflictEvidence = conflictEvidence
            , fsRecordedEvidence = recordedEvidence
            , fsResponseRotation = response
            , fsClaimedRotation = claimed
            }

rotateStoryFrom ::
    InceptionExport ->
    KeyStateView ->
    Value ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    Either String RotateStoryFixture
rotateStoryFrom registration prior record rotationSigners currentSigners = do
    event <- atKey "event" record
    ked <- atKey "ked" event
    raw <- textAt "raw_hex" event >>= decodeHex
    currentKeys <- textArrayAt "k" ked >>= traverse verkeyRaw
    nextKeys <- textArrayAt "n" ked >>= traverse digestRaw
    cuts <- textArrayAt "br" ked >>= traverse verkeyRaw
    adds <- textArrayAt "ba" ked >>= traverse verkeyRaw
    currentThreshold <- thresholdAt "kt" ked
    nextThreshold <- thresholdAt "nt" ked
    toad <- hexIntegerAt "bt" ked
    nativeSn <- hexIntegerAt "s" ked
    witnessReceipts <- indexedSignaturesAt "witness_receipts" record
    let created =
            KeyStateView
                { cdCesrAid = cdCesrAid prior
                , cdCurKeys = currentKeys
                , cdCurThreshold = currentThreshold
                , cdNextKeys = nextKeys
                , cdNextThreshold = nextThreshold
                , cdWitnesses =
                    filter (`notElem` cuts) (cdWitnesses prior) <> adds
                , cdToad = toad
                , cdSeq = cdSeq prior + 1
                , cdNativeSn = nativeSn
                }
        unsignedEvidence =
            AdvanceEvidence
                { aeEventBytes = raw
                , aeWitCut = cuts
                , aeWitAdd = adds
                , aeCtrlSigs = []
                , aeWitReceipts = witnessReceipts
                }
    pure
        RotateStoryFixture
            { rsRegistration = registration
            , rsCreated = created
            , rsUnsignedEvidence = unsignedEvidence
            , rsRotationSigners = rotationSigners
            , rsCurrentSigners = currentSigners
            }

seedSignersAt ::
    Text ->
    Value ->
    Either String [SignKeyDSIGN Ed25519DSIGN]
seedSignersAt key value =
    atKey key value
        >>= arrayValues
        >>= traverse
            ( \entry ->
                textAt "seed_hex" entry
                    >>= decodeHex
                    <&> genKeyDSIGN . mkSeedFromBytes
            )

indexedSignaturesOver ::
    ByteString ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [(Int, ByteString)]
indexedSignaturesOver message signers =
    [ (index, rawSerialiseSigDSIGN (signDSIGN () message signer))
    | (index, signer) <- zip [0 ..] signers
    ]

rotateSpentCheckpoint ::
    CheckpointEnv ->
    CheckpointInput ->
    SpentCheckpoint
rotateSpentCheckpoint env input =
    case fst (checkpointUtxo input) of
        TxIn (TxId safeHash) (TxIx outputIndex) ->
            SpentCheckpoint
                { scNetworkId = 0
                , scPolicyId = policyBytes (envCheckpointPolicy env)
                , scAidAssetName =
                    deriveAidAssetName (cdCesrAid (checkpointDatum input))
                , scTxid = hashToBytes (extractHash safeHash)
                , scIndex = fromIntegral outputIndex
                , scCesrAid = cdCesrAid (checkpointDatum input)
                , scWitnesses = cdWitnesses (checkpointDatum input)
                , scNextKeys = cdNextKeys (checkpointDatum input)
                , scNextThreshold = cdNextThreshold (checkpointDatum input)
                , scSeq = cdSeq (checkpointDatum input)
                , scNativeSn = cdNativeSn (checkpointDatum input)
                }

{- | #219: 'aeCtrlSigs' sign the KERI event's own bytes directly, not a
reconstructed Cardano-domain message preimage.
-}
signedRotateEvidence ::
    CheckpointEnv ->
    CheckpointInput ->
    RotateStoryFixture ->
    [SignKeyDSIGN Ed25519DSIGN] ->
    [(Int, ByteString)] ->
    AdvanceEvidence
signedRotateEvidence _env _input fixture signers receipts =
    unsigned
        { aeCtrlSigs = indexedSignaturesOver (aeEventBytes unsigned) signers
        , aeWitReceipts = receipts
        }
  where
    unsigned = rsUnsignedEvidence fixture

registrationFixtureFrom ::
    Value -> [(Int, ByteString)] -> [(Int, ByteString)] -> Either String InceptionExport
registrationFixtureFrom event signatures receipts = do
    raw <- textAt "raw_hex" event >>= decodeHex
    inceptionFromEvent raw signatures receipts

enforcementEvidenceFrom :: Value -> [(Int, ByteString)] -> Either String EnforcementEvidence
enforcementEvidenceFrom event signatures = do
    ked <- atKey "ked" event
    offsets <- atKey "offsets" event
    raw <- textAt "raw_hex" event >>= decodeHex
    said <- textAt "said" event >>= digestRaw
    currentKeys <- textArrayAt "k" ked >>= traverse verkeyRaw
    nextKeys <- textArrayAt "n" ked >>= traverse digestRaw
    currentThreshold <- thresholdAt "kt" ked
    nextThreshold <- thresholdAt "nt" ked
    toad <- hexIntegerAt "bt" ked
    nativeSn <- hexIntegerAt "s" ked
    (EnforcementEvidence raw . fromInteger <$> integerAt "t" offsets)
        <*> (fromInteger <$> integerAt "i" offsets)
        <*> (fromInteger <$> integerAt "s" offsets)
        <*> (fromInteger <$> integerAt "d" offsets)
        <*> (map fromInteger <$> integerArrayAt "k" offsets)
        <*> (fromInteger <$> integerAt "kt" offsets)
        <*> (map fromInteger <$> integerArrayAt "n" offsets)
        <*> (fromInteger <$> integerAt "nt" offsets)
        <*> (fromInteger <$> integerAt "bt" offsets)
        <*> pure nativeSn
        <*> pure said
        <*> pure currentKeys
        <*> pure nextKeys
        <*> pure currentThreshold
        <*> pure nextThreshold
        <*> pure toad
        <*> pure signatures
        <*> pure []

{- | The long-lived #116 enforcement fixtures intentionally preserve their
original raw KERI events without an offsets envelope.  Re-derive the exact
locations from those raw event bytes for this E2E-only wire builder; values are
still checked against the event's KED before they are used as redeemer fields.
-}
withDerivedOffsets :: Value -> Either String Value
withDerivedOffsets event@(Object fields) = do
    ked <- atKey "ked" event
    raw <- textAt "raw_hex" event >>= decodeHex
    aid <- textAt "pre" event
    said <- textAt "said" event
    eventType <- textAt "t" ked
    sequenceNo <- textAt "s" ked
    currentKeys <- textArrayAt "k" ked
    currentThreshold <- textAt "kt" ked
    nextKeys <- textArrayAt "n" ked
    nextThreshold <- textAt "nt" ked
    witnesses <- textArrayAt "b" ked
    toad <- textAt "bt" ked
    let scalar = fieldValueOffset raw
        array field = traverse (arrayValueOffset raw field)
    offsets <-
        object
            <$> sequence
                [ ("t" .=) <$> scalar "t" eventType
                , ("i" .=) <$> scalar "i" aid
                , ("s" .=) <$> scalar "s" sequenceNo
                , ("d" .=) <$> scalar "d" said
                , ("k" .=) <$> array "k" currentKeys
                , ("kt" .=) <$> scalar "kt" currentThreshold
                , ("n" .=) <$> array "n" nextKeys
                , ("nt" .=) <$> scalar "nt" nextThreshold
                , ("b" .=) <$> array "b" witnesses
                , ("bt" .=) <$> scalar "bt" toad
                ]
    pure (Object (KeyMap.insert (Key.fromText "offsets") offsets fields))
withDerivedOffsets _ = Left "event is not an object"

fieldValueOffset :: ByteString -> Text -> Text -> Either String Integer
fieldValueOffset raw field value = do
    let prefix = Text.encodeUtf8 ("\"" <> field <> "\":\"")
        needle = Text.encodeUtf8 value
    start <- maybe (Left (Text.unpack field <> " field not found")) Right (findSubsequence prefix raw)
    let offset = start + BS.length prefix
    if needle `BS.isPrefixOf` BS.drop offset raw
        then Right (fromIntegral offset)
        else Left (Text.unpack field <> " value does not match raw event")

arrayValueOffset :: ByteString -> Text -> Text -> Either String Integer
arrayValueOffset raw field value = do
    let prefix = Text.encodeUtf8 ("\"" <> field <> "\":[")
        needle = Text.encodeUtf8 value
    start <- maybe (Left (Text.unpack field <> " array not found")) Right (findSubsequence prefix raw)
    offset <- maybe (Left (Text.unpack field <> " array value not found")) Right (findSubsequence needle (BS.drop start raw))
    pure (fromIntegral (start + offset))

buildHashProofMintTx ::
    CheckpointEnv -> Party -> InceptionExport -> IO ConwayTx
buildHashProofMintTx env party fixture = do
    params <- withinSecs 30 "query hash-proof protocol parameters" (queryProtocolParams (envProvider env))
    payer <- payerOf env party
    validity <- tipValidity env "hash-proof mint"
    unwrapBuild (Tx.mintHashProof params (deploymentOf env) payer fixture validity)

{- | The datum a registration writes: the fixture's key state born at the end of
the validity interval, refunding the registering wallet.
-}
registeredFacts :: CheckpointEnv -> InceptionExport -> ValidityPlan -> CheckpointDatumV2
registeredFacts env fixture validity =
    liveOfInception
        (serialiseAddr (envRefund env))
        (upperPosixMs validity)
        (inceptionDatum fixture)
        (inceptionQualified fixture)

{- | What differs between the transactions that present a rotation to the
rotation observer: an Advance writes the rotated datum and pays the premium, a
Freeze writes the frozen datum and pays the freeze bond.
-}
data RotationOp = RotationOp
    { roSettle ::
        CheckpointInput ->
        KeyStateView ->
        IO (CheckpointDatumV2, Integer, Integer)
    {- ^ the successor datum, the lovelace it holds, and the lovelace the
    second output receives (none when zero)
    -}
    , roMove :: RotationMove
    -- ^ which move of the attested generation the operation is
    , roPayload :: PLC.Data
    -- ^ the evidence the move carries
    , roOutgoingReceipts :: [(Int, ByteString)]
    {- ^ the receipts of the witnesses the rotation leaves, which the joint change policy of a protected registry reads: the
    stories' rotations change no witness, so these are the receipts the rotation carries. An unprotected registry ignores them.
    -}
    }

-- | The two moves of a key state: an advance with its bond option, or a freeze.
data RotationMove = MoveAdvance BondOption | MoveFreeze

-- | The Advance of a checkpoint on this rotation evidence.
advanceOp :: AdvanceEvidence -> RotationOp
advanceOp evidence =
    RotationOp
        { roSettle = \input successor -> do
            settlement <-
                requireJust
                    "Advance: the checkpoint is not a live output holding its floor"
                    ( rotationSettlement
                        checkpointMinAda
                        registrationBond
                        freezeBond
                        premium
                        (checkpointFacts input)
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            successorFacts <-
                requireJust
                    "Advance: the checkpoint is not live"
                    (rotatedLive (checkpointFacts input) successor)
            pure
                ( successorFacts
                , heldValue
                    checkpointMinAda
                    registrationBond
                    freezeBond
                    successorFacts
                    (settlementPoolAfter settlement)
                , settlementPaid settlement
                )
        , roMove = MoveAdvance Keep
        , roPayload = advanceEvidenceData evidence
        , roOutgoingReceipts = aeWitReceipts evidence
        }

-- | The Freeze of a checkpoint on this rotated key state and its evidence.
freezeOp :: KeyStateView -> AdvanceEvidence -> RotationOp
freezeOp rotated evidence =
    RotationOp
        { roSettle = \input _ -> do
            let facts = checkpointFacts input
            settlement <-
                requireJust
                    "Freeze: the checkpoint cannot be frozen"
                    ( freezeSettlement
                        freezeParams
                        facts
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            successorFacts <-
                requireJust "Freeze: the checkpoint is not live" (frozenLive facts)
            pure
                ( successorFacts
                , fsSuccessorLovelace settlement
                , fsHunterPaid settlement
                )
        , roMove = MoveFreeze
        , roPayload =
            freezeEvidenceData
                FreezeEvidence
                    { feRotatedKeys = keyMaterialOf rotated
                    , feRotatedSn = cdNativeSn rotated
                    , feRotation = evidence
                    }
        , roOutgoingReceipts = aeWitReceipts evidence
        }

{- | The Deposit of a frozen checkpoint on this rotation evidence, with the
signatures of the rotation's new keys over the deposit intent: the rotated
datum unfrozen, holding the minimum ADA, the deposit, the freeze bond and the
pool that is left after the premium.
-}
depositOp :: AdvanceEvidence -> [(Int, ByteString)] -> RotationOp
depositOp evidence signatures =
    RotationOp
        { roSettle = \input successor -> do
            settlement <-
                requireJust
                    "Deposit: the checkpoint is not a live output holding its floor"
                    ( rotationSettlement
                        checkpointMinAda
                        registrationBond
                        freezeBond
                        premium
                        (checkpointFacts input)
                        (unCoin (snd (checkpointUtxo input) ^. coinTxOutL))
                    )
            rotated <-
                requireJust
                    "Deposit: the checkpoint is not live"
                    (rotatedLive (checkpointFacts input) successor)
            let successorFacts = case rotated of
                    live@CheckpointLive{} -> live{lvFrozen = False}
                    other -> other
            pure
                ( successorFacts
                , heldValue
                    checkpointMinAda
                    registrationBond
                    freezeBond
                    successorFacts
                    (settlementPoolAfter settlement)
                , settlementPaid settlement
                )
        , roMove = MoveAdvance (Deposit signatures)
        , roPayload = advanceEvidenceData evidence
        , roOutgoingReceipts = aeWitReceipts evidence
        }

freezeParams :: FreezeParams
freezeParams =
    FreezeParams
        { fpMinAda = checkpointMinAda
        , fpDeposit = registrationBond
        , fpBond = freezeBond
        , fpPremium = premium
        }

{- | A move of the attested generation: the checkpoint spent, its successor written, and the change and fact
attestations minted under the two policies the move reads by reference.
-}
buildRotationTxWith ::
    RotationOp ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildRotationTxWith op budgets env checkpointRef references input successor = do
    params <-
        withinSecs 30 "query the move's protocol parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env (ownerParty env)
    (successorFacts, _, _) <- roSettle op input successor
    let referencesOf =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRef
                , Tx.attestedFactScript = mrFact references
                , Tx.attestedConfiguration = if isJust (registryMaxEquivocators (envTerms env)) then envConfiguration env else Nothing
                , Tx.attestedChangeScript = mrChange references
                , Tx.attestedClaimScript = Nothing
                }
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = checkpointUtxo input
                , Tx.moveSuccessor = asPlcData (V2 successorFacts)
                , Tx.movePayload = roPayload op
                , Tx.moveOutgoingReceipts = roOutgoingReceipts op
                , Tx.movePayee = envOwner env
                }
    either (fail . show) pure $ case roMove op of
        MoveAdvance bond -> Tx.advanceAttested params (deploymentOf env) referencesOf payer move bond budgets
        MoveFreeze -> Tx.freezeAttested params (deploymentOf env) referencesOf payer move budgets

advanceSpendExUnits :: ExUnits
advanceSpendExUnits = ExUnits 2_000_000 1_000_000_000

buildConvictStoryTxWith ::
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    ValidityPlan ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildConvictStoryTxWith = buildConvictStoryTxAt settlementRefundIndex []

{- | The conviction as the output at the given index being its deposit refund: the outputs it owes follow it, and the fee and
collateral inputs are chosen among the wallet outputs the given references leave. A transaction that settles two convictions builds
the second this way, so that its indexes name its own outputs.
-}
buildConvictStoryTxAt ::
    Integer ->
    [TxIn] ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    ValidityPlan ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        )
buildConvictStoryTxAt base avoid budgets env checkpointRef enforcementRef reservation input convictor plan validity = do
    entitlementRef <-
        requireJust
            "observer_entitlement reference was not deployed during setup"
            (envEntitlementReference env)
    commitmentRef <-
        requireJust
            "bounty_commitment reference was not deployed during setup"
            (envCommitmentReference env)
    unless (eepBountyPayee plan == convictor) $
        fail "Convict envelope does not name the convictor this settlement pays"
    unless (cpoIndex (eepRefund plan) == base) $
        fail "Convict reservation refund is not planned at the settlement index"
    params <-
        withinSecs 30 "query Convict protocol parameters" $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 "query Convict wallet" $
            queryUTxOs (envProvider env) (envOwner env)
    (feeUtxo, collateralUtxo) <-
        pickDisjoint
            wallet
            ( [ stateIn
              , reservationIn
              , fst checkpointRef
              , fst enforcementRef
              , fst entitlementRef
              , fst commitmentRef
              ]
                <> avoid
            )
    convictedFacts <-
        requireJust
            "Convict: the checkpoint is not live"
            (convictedOf (checkpointFacts input))
    -- a checkpoint under a claim returns the stake to the claimant, in an output that names the spend; the pool the refund address
    -- receives is what the stake leaves
    claim <- case inlineDatumOf (snd (checkpointUtxo input)) >>= recordedDatumFromData of
        Just (CheckpointClaimedDatum _ held) -> pure (Just held)
        Just _ -> pure Nothing
        Nothing -> fail "Convict: the checkpoint holds no checkpoint datum"
    claimant <- case claim of
        Nothing -> pure Nothing
        Just held -> maybe (fail "Convict: the claim records no address") (pure . Just) (decodeAddr (scSuspender held))
    let stakeHeld = maybe 0 scStake claim
    _ <-
        requireJust
            "Convict: the checkpoint holds less than its floor"
            ( withValue
                checkpointMinAda
                registrationBond
                freezeBond
                (checkpointFacts input)
                (unCoin (snd (checkpointUtxo input) ^. coinTxOutL) - stakeHeld)
            )
    let (feeIn, feeOut) = feeUtxo
        collateralIn = fst collateralUtxo
        allInputs = Set.fromList [stateIn, reservationIn, feeIn]
        stateIndex = spendingIndex stateIn allInputs
        spendPurpose = ConwaySpending (AsIx stateIndex)
        revealPurpose =
            ConwaySpending (AsIx (spendingIndex reservationIn allInputs))
        (withdrawalMap, enforcementPurpose, entitlementPurpose) =
            observerWithdrawals env
        expected =
            Set.fromList
                [ retirePurpose
                , spendPurpose
                , revealPurpose
                , enforcementPurpose
                , entitlementPurpose
                ]
        markerName = AssetName (SBS.toShort (fst (eepBurn plan)))
        minted =
            MultiAsset $
                Map.singleton
                    (envCommitmentPolicy env)
                    (Map.singleton markerName (snd (eepBurn plan)))
        retirePurpose =
            ConwayMinting (AsIx (mintingIndex (envCommitmentPolicy env) minted))
        -- #280: the deposit refund sits at output zero for every settlement
        -- shape, so the payouts the register indexes shift one place along.
        refundOut =
            mkBasicTxOut
                (keyAddress (cpoRecipientPkh (eepRefund plan)))
                (inject (Coin (cpoLovelace (eepRefund plan))))
        convictorOutputIndex = base + 1
        -- What the convicted checkpoint and the convictor do not take: the
        -- bond (unless frozen) and the pool.
        refundLovelace =
            unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
                - checkpointMinAda
                - registrationBond
                - stakeHeld
        -- The convicted checkpoint keeps the token at its address and
        -- holds the minimum ADA; the convictor receives the deposit; the bond
        -- and the pool go to the refund address the datum committed.
        convictedOut =
            mkStateOutput
                env
                Active
                ( MaryValue
                    (Coin checkpointMinAda)
                    (let MaryValue _ assets = snd (checkpointUtxo input) ^. valueTxOutL in assets)
                )
                (asPlcData (V2 convictedFacts))
        -- every payment the conviction owes is made by an output that names the spent checkpoint, one output for each payee
        convictorOut = repaymentOutput (keyAddress convictor) registrationBond stateIn
        refundToOut = repaymentOutput (envRefund env) refundLovelace stateIn
        changeOut =
            mkBasicTxOut
                (envOwner env)
                (addLovelace (-scriptFee) (feeOut ^. valueTxOutL))
        stakeOuts =
            [ repaymentOutput address (scStake held) stateIn
            | Just held <- [claim]
            , Just address <- [claimant]
            ]
        outputs = [refundOut, convictorOut, convictedOut, refundToOut] <> stakeOuts <> [changeOut]
        observerRedeemer =
            ledgerData
                ( convictObserverRedeemerData
                    (policyBytes (envCheckpointPolicy env))
                    spentTxIdBytes
                    spentIndex
                    (eepProof plan)
                )
        redeemers =
            Redeemers $
                Map.fromList
                    [
                        ( retirePurpose
                        ,
                            ( ledgerData (asPlcData Retire)
                            , Map.findWithDefault
                                commitmentExUnits
                                retirePurpose
                                budgets
                            )
                        )
                    ,
                        ( spendPurpose
                        ,
                            ( ledgerData
                                ( convictSpendRedeemerData
                                    convictor
                                    convictorOutputIndex
                                )
                            , Map.findWithDefault
                                (ExUnits 2_000_000 1_200_000_000)
                                spendPurpose
                                budgets
                            )
                        )
                    ,
                        ( revealPurpose
                        ,
                            ( ledgerData (asPlcData (Reveal (eepReveal plan)))
                            , Map.findWithDefault
                                commitmentExUnits
                                revealPurpose
                                budgets
                            )
                        )
                    ,
                        ( enforcementPurpose
                        ,
                            ( observerRedeemer
                            , Map.findWithDefault
                                (ExUnits 13_000_000 8_000_000_000)
                                enforcementPurpose
                                budgets
                            )
                        )
                    ,
                        ( entitlementPurpose
                        ,
                            ( observerRedeemer
                            , Map.findWithDefault
                                (ExUnits 13_000_000 8_000_000_000)
                                entitlementPurpose
                                budgets
                            )
                        )
                    ]
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ allInputs
                & outputsTxBodyL .~ StrictSeq.fromList outputs
                & feeTxBodyL .~ Coin scriptFee
                & mintTxBodyL .~ minted
                & withdrawalsTxBodyL .~ Withdrawals withdrawalMap
                & collateralInputsTxBodyL .~ Set.singleton collateralIn
                & referenceInputsTxBodyL
                    .~ Set.fromList
                        [ fst checkpointRef
                        , fst enforcementRef
                        , fst entitlementRef
                        , fst commitmentRef
                        ]
                & reqSignerHashesTxBodyL
                    .~ Set.fromList
                        (map requiredSignerHash (eepRequiredSigners plan))
                & vldtTxBodyL
                    .~ ValidityInterval
                        (SJust (lowerSlot validity))
                        (SJust (upperSlot validity))
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
    pure
        ( mkBasicTx body
            & witsTxL . rdmrsTxWitsL .~ redeemers
        , expected
        )
  where
    stateIn = fst (checkpointUtxo input)
    reservationIn = fst reservation
    (spentTxIdBytes, spentIndex) =
        case stateIn of
            TxIn (TxId safeHash) (TxIx outputIndex) ->
                ( hashToBytes (extractHash safeHash)
                , fromIntegral outputIndex
                )

rejectConvictEvidence ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    String ->
    EntitledEnforcementPlan ->
    IO ()
rejectConvictEvidence env checkpointRef enforcementRef input convictor label plan = do
    (reservation, resolved) <- liveReservation env label plan
    validity <- reservationSpanValidity env label resolved
    awaitSpanOpen env label validity
    payeeKey <- beneficiarySignKey label (eepBountyPayee plan)
    (candidate, expected) <-
        withinSecs 90 (label <> ": build evaluation-only candidate") $
            buildConvictStoryTxWith
                Map.empty
                env
                checkpointRef
                enforcementRef
                reservation
                input
                convictor
                plan
                validity
    observed <-
        withinSecs 120 (label <> ": evaluate without submission") $
            evaluateTx
                (envProvider env)
                (addKeyWitness payeeKey (addKeyWitness genesisSignKey candidate))
    unless (Map.keysSet observed == expected) $
        fail
            ( label
                <> ": unexpected evaluator purpose set: "
                <> show (Map.keysSet observed)
            )
    assertEnforcementAttribution env label observed
    dbg
        ( label
            <> " rejected by evaluation without submission; tx id="
            <> show (txIdTx candidate)
            <> "; outcomes="
            <> show observed
        )

{- | A negative evidence row must fail where it claims to.

Each such row opens its own reservation over its own evidence digest, so the
entitlement observer has to ACCEPT it and the enforcement observer has to
REJECT it.  Asserting both halves keeps the row attributable: otherwise a
reservation bound to the wrong digest would reject the transaction for a reason
the row never meant to exercise, and the story would still look green.
-}
assertEnforcementAttribution ::
    CheckpointEnv ->
    String ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) (Either a b) ->
    IO ()
assertEnforcementAttribution env label observed = do
    let (_, enforcementPurpose, entitlementPurpose) = observerWithdrawals env
        outcome purpose =
            case Map.lookup purpose observed of
                Just (Right _) -> Just True
                Just (Left _) -> Just False
                Nothing -> Nothing
    unless (outcome entitlementPurpose == Just True) $
        fail
            ( label
                <> ": the entitlement observer did not accept this row's own\
                   \ matured reservation, so its rejection is not attributable\
                   \ to the evidence under test"
            )
    unless (outcome enforcementPurpose == Just False) $
        fail
            ( label
                <> ": the enforcement observer did not reject this evidence"
            )

submitTwoPassConvict ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO TxId
submitTwoPassConvict = submitTwoPassConvictVia (\_ plain -> pure plain)

-- | The build of a conviction: the budgets of the purposes in, the transaction and the purposes it must run out.
type ConvictBuild =
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))

-- | What a journey does to the build of a conviction, given the interval the conviction is planned over.
type ConvictHook = ValidityPlan -> ConvictBuild -> IO ConvictBuild

-- | The conviction with its build changed by a hook, submitted with the two-pass budgets.
submitTwoPassConvictVia ::
    ConvictHook ->
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO TxId
submitTwoPassConvictVia hook env label checkpointRef enforcementRef input convictor plan =
    retryExpired label (submitTwoPassConvictOnce hook env label checkpointRef enforcementRef input convictor plan)

-- | One attempt of the conviction: it reads the reservation, plans its interval, builds and submits.
submitTwoPassConvictOnce ::
    ConvictHook ->
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO TxId
submitTwoPassConvictOnce hook env label checkpointRef enforcementRef input convictor plan = do
    (reservation, resolved) <- liveReservation env label plan
    validity <- reservationSpanValidity env label resolved
    payeeKey <- beneficiarySignKey label (eepBountyPayee plan)
    let sign = addKeyWitness payeeKey . addKeyWitness genesisSignKey
        plain budgets =
            buildConvictStoryTxWith budgets env checkpointRef enforcementRef reservation input convictor plan validity
    build <- hook validity plain
    (discovery, expected) <-
        withinSecs 90 (label <> ": build discovery binding") $
            build Map.empty
    discoveryObserved <-
        withinSecs 120 (label <> ": evaluate discovery binding") $
            evaluateTx (envProvider env) (sign discovery)
    discoveryUnits <-
        requireExactAllRight (label <> ": discovery") expected discoveryObserved
    let finalBudgets = Map.map deterministicMargin discoveryUnits
    (final, finalExpected) <-
        withinSecs 90 (label <> ": rebuild final binding") $
            build finalBudgets
    unless (finalExpected == expected) $
        fail (label <> ": final purpose set changed after budget binding")
    let signedFinal = sign final
        finalBytes = serialize (eraProtVerLow @ConwayEra) signedFinal
    finalObserved <-
        withinSecs 120 (label <> ": evaluate final binding") $
            evaluateTx (envProvider env) signedFinal
    finalUnits <-
        requireExactAllRight (label <> ": final") expected finalObserved
    mapM_
        ( \(purpose, observed) ->
            let declared = Map.findWithDefault (ExUnits 0 0) purpose finalBudgets
             in unless (withinDeclared observed declared) $
                    fail
                        ( label
                            <> ": observed units exceed final declaration for "
                            <> show purpose
                        )
        )
        (Map.toList finalUnits)
    params <-
        withinSecs 30 (label <> ": query final maximum") $
            queryProtocolParams (envProvider env)
    let aggregate = foldr addExUnits (ExUnits 0 0) (Map.elems finalBudgets)
        maximumUnits = params ^. ppMaxTxExUnitsL
    unless (withinDeclared aggregate maximumUnits) $
        fail
            ( label
                <> ": aggregate declared exunits exceed ppMaxTxExUnits: "
                <> show aggregate
                <> "; observed by purpose "
                <> show (Map.toList finalUnits)
                <> ", in total "
                <> show (foldr addExUnits (ExUnits 0 0) (Map.elems finalUnits))
            )
    dbg
        ( label
            <> ": source-input="
            <> show (fst (checkpointUtxo input))
            <> "; two-pass final bytes="
            <> show (BSL.length finalBytes)
            <> "; observed="
            <> show finalUnits
            <> "; declared="
            <> show finalBudgets
        )
    reportCollateral (envProvider env) label signedFinal
    -- the body is complete: what is left of the span after eligibility is for the submission alone
    awaitSpanOpen env label validity
    arrived <-
        withinSecs 30 (label <> ": query the tip at submission") $
            queryLedgerSnapshot (envProvider env)
    -- a tip at or past the interval's end means the ledger would reject this body: it is not sent, and the attempt is run again over the span that is left
    refuseSpentInterval
        label
        (toInteger (unSlotNo (lowerSlot validity)))
        (toInteger (unSlotNo (upperSlot validity)))
        (toInteger (unSlotNo (ledgerTipSlot arrived)))
    dbg
        ( label
            <> ": submitting at tip slot "
            <> show (unSlotNo (ledgerTipSlot arrived))
            <> " into the interval ["
            <> show (unSlotNo (lowerSlot validity))
            <> ","
            <> show (unSlotNo (upperSlot validity))
            <> ")"
        )
    result <-
        withinSecs 60 ("submit unchanged " <> label) $
            submitTx (envSubmitter env) signedFinal
    case result of
        Submitted txId -> pure txId
        Rejected reason -> ledgerRejection label reason

rejectRotateEvidence ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    String ->
    AdvanceEvidence ->
    IO ()
rejectRotateEvidence env checkpointRef advanceRef input successor label evidence =
    rejectRotation (advanceOp evidence) env checkpointRef advanceRef input successor label

rejectRotation ::
    RotationOp ->
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    String ->
    IO ()
rejectRotation op env checkpointRef advanceRef input successor label = do
    (candidate, expected) <-
        withinSecs 90 (label <> ": build applied candidate") $
            buildRotationTxWith
                op
                Map.empty
                env
                checkpointRef
                advanceRef
                input
                successor
    observed <-
        withinSecs 120 (label <> ": evaluate without submission") $
            evaluateTx (envProvider env) (addKeyWitness genesisSignKey candidate)
    unless (Map.keysSet observed == expected) $
        fail (label <> ": unexpected evaluator purpose set: " <> show (Map.keysSet observed))
    -- a script that ran refused the evidence; a purpose the ledger failed without running its script is no refusal
    let verdicts = [(purposeName purpose, verdictAt observed purpose) | purpose <- Set.toList expected]
    unless (any ((== ExecutedFailure) . snd) verdicts) $
        fail (label <> ": no script ran and refused the evidence: " <> show verdicts)
    when (NotExecuted `elem` map snd verdicts) $
        fail (label <> ": a purpose failed without its script running: " <> show verdicts)
    dbg (label <> " refused by evaluation without submission; tx id=" <> show (txIdTx candidate) <> "; verdicts=" <> show verdicts)

submitTwoPassAdvance ::
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    AdvanceEvidence ->
    IO TxId
submitTwoPassAdvance env label checkpointRef advanceRef input successor evidence =
    submitTwoPassRotation
        (advanceOp evidence)
        env
        label
        checkpointRef
        advanceRef
        input
        successor

submitTwoPassRotation ::
    RotationOp ->
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    CheckpointInput ->
    KeyStateView ->
    IO TxId
submitTwoPassRotation op env label checkpointRef advanceRef input successor =
    submitTwoPassWith env label $ \budgets ->
        buildRotationTxWith
            op
            budgets
            env
            checkpointRef
            advanceRef
            input
            successor

{- | Build a transaction twice: once with no execution budget to discover the
units each script needs, once with those units and a margin declared; submit
the second unchanged. The builder is given the budgets by purpose.
-}
submitTwoPassWith ::
    CheckpointEnv ->
    String ->
    ( Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
      IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    ) ->
    IO TxId
submitTwoPassWith env = submitTwoPassBy (ownerParty env) env

{- | The old-cost devnet cannot create the hash-proof input required for a
real Register.  This deliberately tokenless output is therefore used only for
the independent Advance negative staging check below; it is never a
substitute for the blocked positive Register lineage.
-}
stageCheckpointInput ::
    CheckpointEnv -> KeyStateView -> IO CheckpointInput
stageCheckpointInput env datum = do
    let facts = liveOfKeyState (serialiseAddr (envOwner env)) 0 datum
    params <- withinSecs 30 "query staging protocol parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "query staging wallet" (queryUTxOs (envProvider env) (envOwner env))
    feeUtxo <- requireJust "stageCheckpointInput: no wallet UTxO" (largestFirst wallet)
    let stagedOut =
            mkBasicTxOut
                (roleAddress env Active)
                (inject (Coin (checkpointMinAda + registrationBond + freezeBond)))
                & datumTxOutL .~ mkInlineDatum (asPlcData (V2 facts))
        tx = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton stagedOut)
    balanced <-
        either
            (fail . ("stageCheckpointInput: balance failed: " <>) . show)
            (pure . balancedTx)
            (balanceTx params [feeUtxo] [] (envOwner env) tx)
    txId <- submitSettling env "manual checkpoint staging input" balanced
    utxo <-
        pollOutput
            (envProvider env)
            txId
            [0]
            (const True)
            >>= requireJust "manual checkpoint staging input did not settle"
    dbg
        "manual ACTIVE checkpoint input has no production token lineage; only Advance rejection is asserted"
    pure
        CheckpointInput
            { checkpointUtxo = utxo
            , checkpointDatum = datum
            , checkpointFacts = facts
            }

buildAdvanceTx ::
    CheckpointEnv ->
    CheckpointInput ->
    KeyStateView ->
    ValidityPlan ->
    IO ConwayTx
buildAdvanceTx env input successor validity = do
    successorFacts <-
        requireJust
            "Advance: the checkpoint is not live"
            (rotatedLive (checkpointFacts input) successor)
    buildCheckpointSpend
        env
        input
        (advanceSpendRedeemerData premiumOutputIndex Keep)
        validity
        [ mkStateOutput
            env
            Active
            (snd (checkpointUtxo input) ^. valueTxOutL)
            (asPlcData (V2 successorFacts))
        ]
        0

buildCheckpointSpend ::
    CheckpointEnv ->
    CheckpointInput ->
    PLC.Data ->
    ValidityPlan ->
    [TxOut ConwayEra] ->
    Integer ->
    IO ConwayTx
buildCheckpointSpend env input redeemerData validity outputs walletContribution = do
    params <- withinSecs 30 "query checkpoint spend parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "query checkpoint spend wallet" (queryUTxOs (envProvider env) (envOwner env))
    (feeUtxo, collateralUtxo) <- pickDisjoint wallet [stateIn]
    let (feeIn, feeOut) = feeUtxo
        collateralIn = fst collateralUtxo
        allInputs = Set.fromList [stateIn, feeIn]
        stateIndex = spendingIndex stateIn allInputs
        feeChange = unCoin (feeOut ^. coinTxOutL) - scriptFee - walletContribution
        changeOut = mkBasicTxOut (envOwner env) (inject (Coin feeChange))
        redeemers =
            Redeemers $
                Map.singleton
                    (ConwaySpending (AsIx stateIndex))
                    (ledgerData redeemerData, scriptExUnits)
        interval = ValidityInterval (SJust (lowerSlot validity)) (SJust (upperSlot validity))
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ allInputs
                & outputsTxBodyL .~ StrictSeq.fromList (outputs <> [changeOut])
                & feeTxBodyL .~ Coin scriptFee
                & collateralInputsTxBodyL .~ Set.singleton collateralIn
                & vldtTxBodyL .~ interval
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
    pure $
        mkBasicTx body
            & witsTxL . scriptTxWitsL
                .~ Map.singleton (envCheckpointHash env) (envCheckpointScript env)
            & witsTxL . rdmrsTxWitsL .~ redeemers
  where
    stateIn = fst (checkpointUtxo input)

mkStateOutput ::
    CheckpointEnv -> Role -> MaryValue -> PLC.Data -> TxOut ConwayEra
mkStateOutput env role value datum =
    mkBasicTxOut (roleAddress env role) value
        & datumTxOutL .~ mkInlineDatum datum

-- | The index of the output that receives the premium.
premiumOutputIndex :: Integer
premiumOutputIndex = 1

-- | The value with its lovelace replaced.
withLovelace :: Integer -> MaryValue -> MaryValue
withLovelace lovelace (MaryValue _ assets) = MaryValue (Coin lovelace) assets

addLovelace :: Integer -> MaryValue -> MaryValue
addLovelace amount (MaryValue (Coin lovelace) assets) =
    MaryValue (Coin (lovelace + amount)) assets

keyAddress :: ByteString -> Addr
keyAddress bytes =
    Addr
        Testnet
        ( KeyHashObj $
            KeyHash $
                fromMaybe
                    (error "keyAddress: key hash is not 28 bytes")
                    (hashFromBytes bytes)
        )
        StakeRefNull

assertConvictSettlement ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    ByteString ->
    TxId ->
    IO ()
assertConvictSettlement env row input convictor convictTxId = do
    -- a checkpoint under a claim has its stake returned to the claimant, in a fifth output that names the spent output
    claim <- case inlineDatumOf (snd (checkpointUtxo input)) >>= recordedDatumFromData of
        Just (CheckpointClaimedDatum _ held) -> pure (Just held)
        _ -> pure Nothing
    let stakeHeld = maybe 0 scStake claim
        outputIndexes = [0, 1, 2, 3] <> [4 | Just _ <- [claim]]
        outputRefs =
            Set.fromList
                [ TxIn convictTxId (TxIx (fromIntegral outputIndex))
                | outputIndex <- outputIndexes
                ]
        aidName = checkpointToken env (checkpointDatum input)
        sourceCoin = unCoin (snd (checkpointUtxo input) ^. coinTxOutL)
    convicted <-
        requireJust
            ("Convict " <> row <> " source is not live")
            (convictedOf (checkpointFacts input))
    _ <-
        pollOutput
            (envProvider env)
            convictTxId
            outputIndexes
            (isExactKeyPayout convictor registrationBond)
            >>= requireJust ("Convict " <> row <> " payout did not settle")
    outputs <-
        withinSecs 30 ("query Convict " <> row <> " outputs") $
            queryUTxOByTxIn (envProvider env) outputRefs
    unless (Map.keysSet outputs == outputRefs) $
        fail
            ( "Convict "
                <> row
                <> " settlement query did not return every output: "
                <> show (Map.keysSet outputs)
            )
    let outputAt index =
            requireJust
                ("Convict " <> row <> " output index " <> show index <> " is absent")
                (Map.lookup (TxIn convictTxId (TxIx index)) outputs)
    -- #280: output zero is the reservation's deposit refund, so the convictor
    -- payout, the convicted output and the refund sit after it.  Asserting
    -- the refund from settled chain state is what proves the reveal returned
    -- exactly the applied deposit to exactly the committed beneficiary.
    refundOut <- outputAt 0
    unless
        ( isExactKeyPayout
            convictor
            (cpCommitDeposit (cfParameters (envCommitmentFamily env)))
            refundOut
        )
        ( fail
            ( "Convict "
                <> row
                <> " output 0 is not the exact reservation deposit refund"
            )
        )
    convictorOut <- outputAt 1
    unless
        (isExactKeyPayout convictor registrationBond convictorOut && namesRepaid (fst (checkpointUtxo input)) convictorOut)
        (fail ("Convict " <> row <> " output 1 is not the exact convictor payout naming the spent checkpoint"))
    -- The token stays: the convicted checkpoint holds the minimum ADA, the
    -- AID token and the datum the Lean conviction writes.
    convictedOut <- outputAt 2
    unless
        ( convictedOut ^. addrTxOutL == roleAddress env Active
            && hasAsset (statePolicyId env) aidName convictedOut
            && unCoin (convictedOut ^. coinTxOutL) == checkpointMinAda
        )
        (fail ("Convict " <> row <> " output 2 is not the convicted checkpoint holding the token"))
    case extractDatum convictedOut of
        Just (V2 facts)
            | facts == convicted -> pure ()
        _ -> fail ("Convict " <> row <> " convicted output does not carry the convicted datum")
    -- The bond (unless frozen) and the pool go to the committed refund
    -- address, with no token.
    refundToOut <- outputAt 3
    unless
        ( refundToOut ^. addrTxOutL == envRefund env
            && namesRepaid (fst (checkpointUtxo input)) refundToOut
            && not (hasAsset (statePolicyId env) aidName refundToOut)
            && unCoin (refundToOut ^. coinTxOutL)
                == sourceCoin - checkpointMinAda - registrationBond - stakeHeld
        )
        (fail ("Convict " <> row <> " output 3 is not the refund of the bond and the pool"))
    forM_ claim $ \held -> do
        stakeOut <- outputAt 4
        unless
            ( Just (stakeOut ^. addrTxOutL) == decodeAddr (scSuspender held)
                && unCoin (stakeOut ^. coinTxOutL) == scStake held
                && namesRepaid (fst (checkpointUtxo input)) stakeOut
            )
            (fail ("Convict " <> row <> " output 4 does not return the whole stake to the claimant, naming the spent output"))
    remaining <-
        withinSecs 30 ("query Convict " <> row <> " source input") $
            queryUTxOByTxIn
                (envProvider env)
                (Set.singleton (fst (checkpointUtxo input)))
    unless (Map.null remaining) $
        fail ("Convict " <> row <> " left its source input unspent")
    dbg
        ( "Convict "
            <> row
            <> " settled; tx id="
            <> show convictTxId
            <> "; source-input="
            <> show (fst (checkpointUtxo input))
            <> "; convictor-output=1:"
            <> show registrationBond
            <> "; convicted-output=2; refund-output=3:"
            <> show (sourceCoin - checkpointMinAda - registrationBond - stakeHeld)
        )

-- | Whether the output carries exactly the repayment datum that names the spent input.
namesRepaid :: TxIn -> TxOut ConwayEra -> Bool
namesRepaid spent output = inlineDatumOf output == Just (repaymentDatumOf spent)

isExactKeyPayout :: ByteString -> Integer -> TxOut ConwayEra -> Bool
isExactKeyPayout recipient amount output =
    output ^. addrTxOutL == keyAddress recipient
        && case output ^. valueTxOutL of
            MaryValue (Coin lovelace) (MultiAsset assets) ->
                lovelace == amount && Map.null assets

slotStartPosixMs :: CheckpointEnv -> SlotNo -> IO Integer
slotStartPosixMs env target = do
    now <- round . (* 1000) <$> getPOSIXTime
    let lo0 = now - 5_000
        -- The stock genesis declares StandardSafeZone 30 at slotLength 0.1s,
        -- so its node forecasts exactly 3,000 ms past its tip: a +3,000 probe
        -- sat ON that boundary and lost that race by one millisecond. Two
        -- seconds leaves ten slots of margin against the declared safe zone;
        -- the genesis of the checkpoint journeys forecasts 21,000 ms and only
        -- widens that margin.
        hi0 = now + 2_000
        provider = envProvider env
        slotAt ms = withinSecs 10 "node POSIX-to-slot conversion" (posixMsToSlot provider ms)
    loSlot <- slotAt lo0
    hiSlot <- slotAt hi0
    unless (loSlot <= target && target <= hiSlot) $
        fail
            ( "slotStartPosixMs: target "
                <> show target
                <> " outside node-derived bracket "
                <> show (loSlot, hiSlot)
            )
    search slotAt lo0 hi0
  where
    search slotAt lo hi
        | lo + 1 >= hi = pure hi
        | otherwise = do
            let mid = (lo + hi) `div` 2
            slot <- slotAt mid
            if slot < target
                then search slotAt mid hi
                else search slotAt lo mid

spendingIndex :: TxIn -> Set.Set TxIn -> Word32
spendingIndex needle inputs = go 0 (Set.toAscList inputs)
  where
    go _ [] = error "spendingIndex: input missing"
    go index (candidate : rest)
        | candidate == needle = index
        | otherwise = go (index + 1) rest

textAt :: Text -> Value -> Either String Text
textAt key value =
    atKey key value >>= \case
        String textValue -> Right textValue
        _ -> Left (Text.unpack key <> " is not text")

textArrayAt :: Text -> Value -> Either String [Text]
textArrayAt key value = atKey key value >>= arrayValues >>= traverse asText
  where
    asText (String textValue) = Right textValue
    asText _ = Left (Text.unpack key <> " contains a non-text value")

integerArrayAt :: Text -> Value -> Either String [Integer]
integerArrayAt key value = atKey key value >>= arrayValues >>= traverse asInteger
  where
    asInteger (Number number) = Right (truncate number)
    asInteger _ = Left (Text.unpack key <> " contains a non-integer value")

thresholdAt :: Text -> Value -> Either String Threshold
thresholdAt key value =
    textAt key value >>= \textValue ->
        case reads (Text.unpack textValue) of
            [(threshold, "")] -> Right (Unweighted threshold)
            _ -> Left (Text.unpack key <> " is not an unweighted threshold")

hexIntegerAt :: Text -> Value -> Either String Integer
hexIntegerAt key value =
    textAt key value >>= \textValue ->
        case reads ("0x" <> Text.unpack textValue) of
            [(integer, "")] -> Right integer
            _ -> Left (Text.unpack key <> " is not hexadecimal")

decodeHex :: Text -> Either String ByteString
decodeHex = convertFromBase Base16 . Text.encodeUtf8

digestRaw :: Text -> Either String ByteString
digestRaw textValue =
    parseFull textValue >>= \case
        SelfAddressing raw -> Right raw
        _ -> Left (Text.unpack textValue <> ": not a self-addressing digest")

verkeyRaw :: Text -> Either String ByteString
verkeyRaw textValue =
    parseFull textValue >>= \case
        Ed25519PublicKey raw -> Right raw
        _ -> Left (Text.unpack textValue <> ": not an Ed25519 public key")

parseFull :: Text -> Either String Primitive
parseFull textValue =
    case parsePrimitive (Text.encodeUtf8 textValue) of
        Right (primitive, rest)
            | BS.null rest -> Right primitive
            | otherwise -> Left (Text.unpack textValue <> ": trailing CESR bytes")
        Left err -> Left (Text.unpack textValue <> ": " <> err)

indexedSignaturesAt :: Text -> Value -> Either String [(Int, ByteString)]
indexedSignaturesAt key value =
    atKey key value >>= arrayValues >>= traverse indexedSignature

indexedSignature :: Value -> Either String (Int, ByteString)
indexedSignature value = do
    index <- fromInteger <$> integerAt "index" value
    signature <- textAt "sig_hex" value >>= decodeHex
    pure (index, signature)

findSubsequence :: ByteString -> ByteString -> Maybe Int
findSubsequence needle haystack =
    find
        (\offset -> needle `BS.isPrefixOf` BS.drop offset haystack)
        [0 .. BS.length haystack - BS.length needle]

{- | #280: a story beneficiary the harness can actually witness.

Both @validate_commitment_open@ and @validate_commitment_reveal@ require
@list.has(tx.extra_signatories, payee_pkh)@, so a convictor
is a real Ed25519 key pair here rather than a constant byte pattern: without
the signing key no reservation could be opened over it and none could be
revealed.
-}
data Beneficiary = Beneficiary
    { beneficiaryKey :: !(SignKeyDSIGN Ed25519DSIGN)
    , beneficiaryPkh :: !ByteString
    }

beneficiaryFromSeed :: Word8 -> Beneficiary
beneficiaryFromSeed tag =
    Beneficiary
        { beneficiaryKey = key
        , beneficiaryPkh = case keyHashFromSignKey key of
            KeyHash hash -> hashToBytes hash
        }
  where
    key = mkSignKey (BS.replicate 32 tag)

-- | The convictor every live enforcement story pays.
storyConvictor :: Beneficiary
storyConvictor = beneficiaryFromSeed 0x51

beneficiarySignKey :: String -> ByteString -> IO (SignKeyDSIGN Ed25519DSIGN)
beneficiarySignKey label payee =
    case filter ((== payee) . beneficiaryPkh) [storyConvictor] of
        [beneficiary] -> pure (beneficiaryKey beneficiary)
        _ ->
            fail
                ( label
                    <> ": no harness signing key for beneficiary "
                    <> show payee
                )

{- | The exact output index every entitled settlement refunds the deposit at.
Fixing it at zero keeps the refund index from becoming a per-shape argument
of the reveal.
-}
settlementRefundIndex :: Integer
settlementRefundIndex = 0

-- | Declared ex-unit ceiling for the two commitment-program legs.
commitmentExUnits :: ExUnits
commitmentExUnits = ExUnits 2_000_000 1_500_000_000

{- | The two paired observer withdrawal accounts and their reward purposes.

Shared by the Convict builder and by the negative rows, so a row
asserting "the enforcement observer is the leg that rejected this evidence"
names the very purpose the builder declared, rather than a re-derivation that
could drift away from it.
-}
observerWithdrawals ::
    CheckpointEnv ->
    ( Map.Map AccountAddress Coin
    , ConwayPlutusPurpose AsIx ConwayEra
    , ConwayPlutusPurpose AsIx ConwayEra
    )
observerWithdrawals env =
    (withdrawalMap, purposeOf enforcementAccount, purposeOf entitlementAccount)
  where
    enforcementAccount =
        AccountAddress
            Testnet
            (AccountId (ScriptHashObj (envEnforcementHash env)))
    entitlementAccount =
        AccountAddress
            Testnet
            (AccountId (ScriptHashObj (envEntitlementHash env)))
    withdrawalMap =
        Map.fromList
            [(enforcementAccount, Coin 0), (entitlementAccount, Coin 0)]
    purposeOf account =
        ConwayRewarding . AsIx . fromIntegral $
            fromMaybe
                (error "paired observer account missing from withdrawals")
                (elemIndex account (Map.keys withdrawalMap))

-- | The enterprise address the applied commitment program holds reservations at.
commitmentAddress :: CheckpointEnv -> Addr
commitmentAddress env =
    Addr Testnet (ScriptHashObj (envCommitmentHash env)) StakeRefNull

-- | One distinct hidden nonce per reservation, at the mandated 32-byte width.
commitmentNonce :: String -> ByteString
commitmentNonce label =
    blake3Hash (B8.pack ("cardano-keri/#280/reservation/" <> label))

outputRefOf :: TxIn -> OutputRef
outputRefOf (TxIn (TxId safeHash) (TxIx index)) =
    OutputRef
        { orTransactionId = hashToBytes (extractHash safeHash)
        , orOutputIndex = fromIntegral index
        }

requiredSignerHash :: ByteString -> KeyHash r
requiredSignerHash bytes =
    KeyHash $
        fromMaybe
            (error "requiredSignerHash: key hash is not 28 bytes")
            (hashFromBytes bytes)

{- | The Plutus reading of a declared ledger validity interval.

@Cardano.Ledger.Conway.TxInfo.transValidityInterval@ maps
@ValidityInterval (SJust lo) (SJust hi)@ to the POSIX-millisecond interval whose
lower bound is INCLUSIVE at the start of @lo@ and whose upper bound is STRICT at
the start of @hi@.  Every #271 magnitude — @commit_upper@, @eligible_after@ and
@expires_at@ — is therefore in milliseconds.  A wrong inclusivity makes the
opening fail on chain against
@scope.commit_upper == raw_upper(tx.validity_range)@ rather than silently
mis-age the reservation.
-}
declaredSlotRange :: ValidityPlan -> SlotRange
declaredSlotRange validity =
    SlotRange
        { srLowerBound = Finite (lowerPosixMs validity) Inclusive
        , srUpperBound = Finite (upperPosixMs validity) Exclusive
        }

{- | Read one reservation out of chain state, exactly as @own_commitment@ reads
it.  Nothing here is synthesized: a caller can only describe an output the node
returned.
-}
resolveCommitmentOutput ::
    CheckpointEnv -> (TxIn, TxOut ConwayEra) -> IO ResolvedCommitment
resolveCommitmentOutput env (ref, output) = do
    datum <-
        requireJust
            "resolved reservation output carries no inline commitment datum"
            (extractDatum output)
    policy <-
        case output ^. addrTxOutL of
            Addr _ (ScriptHashObj hash) _ -> pure (scriptHashBytes hash)
            _ -> fail "resolved reservation output is not at a script credential"
    let MaryValue (Coin lovelace) (MultiAsset assets) = output ^. valueTxOutL
        marker = AssetName (SBS.toShort (bcMarker datum))
        ownAssets = Map.findWithDefault Map.empty (envCommitmentPolicy env) assets
        countOther entryPolicy names accumulated
            | entryPolicy == envCommitmentPolicy env =
                accumulated + Map.size (Map.delete marker names)
            | otherwise = accumulated + Map.size names
        others = Map.foldrWithKey countOther (0 :: Int) assets
    pure
        ResolvedCommitment
            { rcRef = outputRefOf ref
            , rcPolicy = policy
            , rcDatum = datum
            , rcLovelace = lovelace
            , rcMarkerQuantity = Map.findWithDefault 0 marker ownAssets
            , rcHoldsOtherAssets = others > 0
            }

{- | Re-read the reservation a prepared reveal names, from chain state.

This is the live half of @INV-280-LIVE-OPEN@: a settlement is built only out of
an output the node still returns at the deployed commitment credential, so no
reveal can be paired with an entitlement that only ever existed in memory.
-}
liveReservation ::
    CheckpointEnv ->
    String ->
    EntitledEnforcementPlan ->
    IO ((TxIn, TxOut ConwayEra), ResolvedCommitment)
liveReservation env label plan = do
    utxos <-
        withinSecs 30 (label <> ": query live reservations") $
            queryUTxOs (envProvider env) (commitmentAddress env)
    entry <-
        requireJust
            (label <> ": the opened reservation is no longer on chain")
            (find ((== eepCommitmentRef plan) . outputRefOf . fst) utxos)
    resolved <- resolveCommitmentOutput env entry
    pure (entry, resolved)

{- | Poll the node until the tip reaches the first slot of a settlement interval: the tip is polled against that slot, and the wait follows how far
it is (the opening's window is as wide as the chain's widest), not a fixed polling budget.
-}
awaitSpanOpen :: CheckpointEnv -> String -> ValidityPlan -> IO ()
awaitSpanOpen env label validity =
    awaitTipPast
        env
        (label <> ": the reservation eligibility slot " <> show (unSlotNo (lowerSlot validity)))
        (SlotNo (unSlotNo (lowerSlot validity) - 1))

{- | The interval an entitled settlement declares: the whole span of the reservation, from its first slot at or after the stored eligibility
instant to its last slot at or before the stored expiry, one slot short of the node's horizon at most.

It is read out of the reservation and not planned from the tip, so a body can be built and evaluated against it before the tip reaches
eligibility, and only its submission waits for it ('awaitSpanOpen'): the span after eligibility is at most 7,199 ms under the applied
v1CommitmentParameters (minimum age 1, lifetime 7,200), and work done inside it is work the span has to hold. Slots follow the era's slot length
from the tip, because the node converts only what lies near the tip. The interval is proved, through the component's own raw-range predicates,
wholly at or after eligibility and wholly at or before expiry (@INV-280-MATURE@ enforced at the transaction that actually settles), and a span
the tip has already left is refused: no later attempt can fit inside it.
-}
reservationSpanValidity ::
    CheckpointEnv -> String -> ResolvedCommitment -> IO ValidityPlan
reservationSpanValidity env label resolved = do
    let scope = bcScope (rcDatum resolved)
        provider = envProvider env
    snapshot <-
        withinSecs 30 (label <> ": query settlement tip") $
            queryLedgerSnapshot provider
    horizon <-
        withinSecs 30 (label <> ": query the node horizon") (queryUpperBoundSlot provider AutoLongest)
            >>= either (\failure -> fail (label <> ": the node horizon is not known: " <> show failure)) pure
    let tip = ledgerTipSlot snapshot
        tipSlot = toInteger (unSlotNo tip)
    tipMs <- slotStartPosixMs env tip
    nextMs <- slotStartPosixMs env (SlotNo (unSlotNo tip + 1))
    let slotLengthMs = nextMs - tipMs
    unless (slotLengthMs > 0) $
        fail (label <> ": the node reported a non-positive slot length")
    let first = tipSlot - (tipMs - bsEligibleAfter scope) `div` slotLengthMs
        final = min (tipSlot + (bsExpiresAt scope - tipMs) `div` slotLengthMs) (toInteger (unSlotNo horizon) - 1)
        slotStart slot = tipMs + (slot - tipSlot) * slotLengthMs
        validity =
            ValidityPlan
                { lowerSlot = SlotNo (fromInteger first)
                , upperSlot = SlotNo (fromInteger final)
                , lowerPosixMs = slotStart first
                , upperPosixMs = slotStart final
                }
        range = declaredSlotRange validity
    unless (first < final) $
        fail
            ( label
                <> ": no slot lies between the stored eligibility instant "
                <> show (bsEligibleAfter scope)
                <> " and the earlier of the stored expiry "
                <> show (bsExpiresAt scope)
                <> " and the node horizon "
                <> show (unSlotNo horizon)
            )
    unless (tipSlot < final) $
        fail
            ( label
                <> ": the span of the reservation is spent: the tip is at slot "
                <> show tipSlot
                <> " and its last slot is "
                <> show final
            )
    unless (atOrAfter range (bsEligibleAfter scope)) $
        fail
            ( label
                <> ": the declared settlement interval is not wholly at or\
                   \ after the stored eligibility instant "
                <> show (bsEligibleAfter scope)
            )
    unless (atOrBefore range (bsExpiresAt scope)) $
        fail
            ( label
                <> ": the declared settlement interval is not wholly at or\
                   \ before the stored expiry "
                <> show (bsExpiresAt scope)
            )
    dbg
        ( label
            <> ": settlement interval ["
            <> show first
            <> ","
            <> show final
            <> ") of the reservation span, read at tip slot "
            <> show tipSlot
        )
    pure validity

{- | The default planner: the widest window of the chain ('envWideValiditySlots': 170 slots on the chain of the checkpoint journeys, 25 elsewhere).
A body is narrower only through a process-deadline cap on 'wideValidity' (the term that caps it is written at the call) or, for the settlement of a reservation, through the span of that reservation ('reservationSpanValidity').
-}
tipValidity :: CheckpointEnv -> String -> IO ValidityPlan
tipValidity env label = fst <$> wideValidity env Nothing label

{- | The widest interval a registration booking or fold is planned with ('envWideValiditySlots'), and the instant it was planned at.
A fold passes the process deadline of its booking, and its interval ends there when the window would pass it.
-}
wideValidity :: CheckpointEnv -> Maybe Integer -> String -> IO (ValidityPlan, Integer)
wideValidity env latestUpper = tipValidityPlanned (envWideValiditySlots env) latestUpper env

{- | A validity interval from the tip, of at most the given number of slots and, when a latest upper bound in POSIX milliseconds is given, no later
than it; with the instant, in POSIX milliseconds, at which the tip it starts from was read.
-}
tipValidityPlanned :: Integer -> Maybe Integer -> CheckpointEnv -> String -> IO (ValidityPlan, Integer)
tipValidityPlanned slots latestUpper env label = do
    snapshot <-
        withinSecs 30 (label <> ": query settlement tip") $
            queryLedgerSnapshot (envProvider env)
    plannedAt <- nowMs
    let lower = ledgerTipSlot snapshot
    lowerMs <- slotStartPosixMs env lower
    -- Both conversions sit AT the tip and the endpoint is derived from the
    -- era's own slot length: the window is inside the node's forecast but
    -- outside the reduced search bracket above.
    nextMs <- slotStartPosixMs env (SlotNo (unSlotNo lower + 1))
    let slotLengthMs = nextMs - lowerMs
    unless (slotLengthMs > 0) $
        fail (label <> ": the node reported a non-positive slot length")
    let fitting = maybe slots (\latest -> min slots ((latest - lowerMs) `div` slotLengthMs)) latestUpper
    unless (fitting > 0) $
        fail (label <> ": no slot is left between the tip and the latest upper bound " <> show latestUpper)
    pure
        ( ValidityPlan
            { lowerSlot = lower
            , upperSlot = SlotNo (unSlotNo lower + fromInteger fitting)
            , lowerPosixMs = lowerMs
            , upperPosixMs = lowerMs + fitting * slotLengthMs
            }
        , plannedAt
        )

{- | Wait until the ledger tip is in a slot after the given one: the chain-time precondition of a body whose lower bound must come strictly after
an earlier body's upper bound. The tip is polled against that slot; nothing waits for a fixed time.
-}
awaitTipPast :: CheckpointEnv -> String -> SlotNo -> IO ()
awaitTipPast env label target = do
    now <- tipSlot
    go ((if now >= target then 0 else fromIntegral (unSlotNo target - unSlotNo now)) + 300 :: Int)
  where
    tipSlot =
        ledgerTipSlot
            <$> withinSecs 30 (label <> ": query the tip") (queryLedgerSnapshot (envProvider env))
    go remaining
        | remaining <= 0 = fail (label <> ": the chain did not pass slot " <> show (unSlotNo target))
        | otherwise = do
            now <- tipSlot
            if now > target then pure () else threadDelay 100_000 >> go (remaining - 1)

{- | Where a conviction of this checkpoint is settled: the checkpoint program
and the identifier, epoch and sequence number its datum carries.
-}
convictionTargetOf ::
    CheckpointEnv -> String -> CheckpointInput -> IO ConvictionTarget
convictionTargetOf env label input = case checkpointFacts input of
    CheckpointLive{lvAid, lvEpoch, lvSn} ->
        pure
            ConvictionTarget
                { ctCheckpointPolicy = policyBytes (envCheckpointPolicy env)
                , ctAid = lvAid
                , ctEpoch = lvEpoch
                , ctSn = lvSn
                }
    _ -> fail (label <> ": the checkpoint is not live")

{- | Submit one authentic #271 opening and resolve the output it created.

Everything the transaction carries comes from 'prepareBountyCommitment': the
marker derived from the consumed seed, the inline datum, the exact deposit and
the beneficiary's creation-time consent.  The declared opening window is what
the program stores as @commit_upper@, from which the applied parameters derive
eligibility and expiry — so this harness cannot choose a maturity boundary.
-}
openLiveReservation ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO ResolvedCommitment
openLiveReservation env label checkpointInput evidence payee nonce =
    retryExpired (label <> ": commitment opening") (openLiveReservationOnce env label checkpointInput evidence payee nonce)

openLiveReservationOnce ::
    CheckpointEnv ->
    String ->
    CheckpointInput ->
    EnforcementEvidence ->
    ByteString ->
    ByteString ->
    IO ResolvedCommitment
openLiveReservationOnce env label checkpointInput evidence payee nonce = do
    commitmentRef <-
        requireJust
            "bounty_commitment reference was not deployed during setup"
            (envCommitmentReference env)
    payeeKey <- beneficiarySignKey label payee
    params <-
        withinSecs 30 (label <> ": query opening parameters") $
            queryProtocolParams (envProvider env)
    wallet <-
        withinSecs 30 (label <> ": query opening wallet") $
            queryUTxOs (envProvider env) (envOwner env)
    (seed, collateral) <-
        pickDisjoint
            wallet
            [fst commitmentRef, fst (checkpointUtxo checkpointInput)]
    -- no domain term caps the width of an opening: the application requires a nonempty interval with a finite raw upper bound and stores that bound
    -- (onchain/lib/cardano_keri/bounty_commitment.ak:624-630), and the eligibility and expiry instants both move with it (:311-314), so the span the
    -- settlement must fit is the same whatever the opening's width. The wait for eligibility follows the stored instant (awaitSpanOpen), after the settlement is built.
    opening <- tipValidity env "commitment opening"
    target <- convictionTargetOf env label checkpointInput
    let family = envCommitmentFamily env
    plan <-
        either
            (fail . ((label <> ": opening could not be planned: ") <>) . show)
            pure
            ( prepareBountyCommitment
                (cfParameters family)
                (cfPolicy family)
                (outputRefOf (fst seed))
                (declaredSlotRange opening)
                target
                (enforcementEvidenceDigest evidence)
                payee
                nonce
            )
    let (marker, quantity) = bcplMint plan
        markerName = AssetName (SBS.toShort marker)
        minted =
            MultiAsset $
                Map.singleton
                    (envCommitmentPolicy env)
                    (Map.singleton markerName quantity)
        commitmentOut =
            mkBasicTxOut
                (commitmentAddress env)
                (MaryValue (Coin (bcplScriptOutputLovelace plan)) minted)
                & datumTxOutL .~ mkInlineDatum (asPlcData (bcplDatum plan))
        redeemers =
            Redeemers $
                Map.singleton
                    ( ConwayMinting
                        (AsIx (mintingIndex (envCommitmentPolicy env) minted))
                    )
                    ( ledgerData (asPlcData (bcplMintRedeemer plan))
                    , commitmentExUnits
                    )
        body =
            mkBasicTxBody
                & inputsTxBodyL .~ Set.singleton (fst seed)
                & outputsTxBodyL .~ StrictSeq.singleton commitmentOut
                & mintTxBodyL .~ minted
                & collateralInputsTxBodyL .~ Set.singleton (fst collateral)
                & referenceInputsTxBodyL .~ Set.singleton (fst commitmentRef)
                & reqSignerHashesTxBodyL
                    .~ Set.fromList
                        (map requiredSignerHash (bcplRequiredSigners plan))
                & vldtTxBodyL
                    .~ ValidityInterval
                        (SJust (lowerSlot opening))
                        (SJust (upperSlot opening))
                & scriptIntegrityHashTxBodyL
                    .~ computeScriptIntegrity
                        (Set.singleton PlutusV3)
                        params
                        redeemers
                        (TxDats mempty)
        skeleton = mkBasicTx body & witsTxL . rdmrsTxWitsL .~ redeemers
    balanced <-
        either
            (fail . ((label <> ": opening balance failed: ") <>) . show)
            (pure . balancedTx)
            ( balanceTxWith
                params
                [seed]
                (CollateralUtxos [collateral])
                [commitmentRef]
                (envOwner env)
                Nothing
                skeleton
            )
    txId <- submitSettling env label (addKeyWitness payeeKey balanced)
    settled <-
        pollOutput
            (envProvider env)
            txId
            [0, 1]
            (hasAsset (envCommitmentPolicy env) marker)
            >>= requireJust (label <> ": the opening did not settle")
    resolveCommitmentOutput env settled

-- | The active token of a key state's AID: the representative asset of the checkpoint.
checkpointToken :: CheckpointEnv -> KeyStateView -> ByteString
checkpointToken env view =
    activeTokenName (registryIdentity env) (liveAid (liveOfKeyState "" 0 view))
  where
    liveAid = \case
        CheckpointLive{lvAid} -> lvAid
        CheckpointConvicted{} -> error "checkpointToken: a key state is live"

{- | The hash-proof mint of a registration fixture, paid to a party: the
evidence the fold burns.
-}
mintHashProof :: CheckpointEnv -> Party -> InceptionExport -> IO (TxIn, TxOut ConwayEra)
mintHashProof env party fixture = do
    proofTxId <- retryExpired "hash-proof mint" $ do
        proofTx <-
            withinSecs 90 "build hash-proof mint" (buildHashProofMintTx env party fixture)
        submitSettlingBy env party "hash-proof mint" proofTx
    pollOutput
        (envProvider env)
        proofTxId
        [0, 1]
        (hasAsset (envHashProofPolicy env) (Tx.inceptionProofName fixture))
        >>= requireJust "hash-proof output did not settle"

{- | The conviction with its build changed by a hook, built once with no budgets and evaluated by the node without submission:
the signed candidate, the purposes it must run out and what the node answered for each.
-}
evaluateConvictVia ::
    ConvictHook ->
    CheckpointEnv ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (TxIn, TxOut ConwayEra) ->
    CheckpointInput ->
    ByteString ->
    EntitledEnforcementPlan ->
    IO
        ( ConwayTx
        , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
        , Map.Map (ConwayPlutusPurpose AsIx ConwayEra) (Either String ExUnits)
        )
evaluateConvictVia hook env label checkpointRef enforcementRef input convictor plan = do
    (reservation, resolved) <- liveReservation env label plan
    validity <- reservationSpanValidity env label resolved
    awaitSpanOpen env label validity
    payeeKey <- beneficiarySignKey label (eepBountyPayee plan)
    let plain budgets =
            buildConvictStoryTxWith budgets env checkpointRef enforcementRef reservation input convictor plan validity
    build <- hook validity plain
    (candidate, expected) <-
        withinSecs 90 (label <> ": build evaluation-only candidate") $
            build Map.empty
    let signed = addKeyWitness payeeKey (addKeyWitness genesisSignKey candidate)
    observed <-
        withinSecs 120 (label <> ": evaluate without submission") $
            evaluateTx (envProvider env) signed
    pure (signed, expected, Map.map (either (Left . show) Right) observed)

-- | One conviction built over its own deployment, to be settled in one transaction with another.
data BuiltConviction = BuiltConviction
    { bcEnv :: !CheckpointEnv
    , bcStateIn :: !TxIn
    -- ^ the checkpoint the conviction spends
    , bcReservationIn :: !TxIn
    -- ^ the reservation it reveals
    , bcTx :: !ConwayTx
    , bcExpected :: !(Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
    }

{- | What the second conviction of a transaction shares with the first: nothing (each pays its own convictor output and its own
refund output), the first one's convictor output (the second names it by its index), or the first one's refund output (which pays both
refunds and the second pays none).
-}
data ConvictSharing = ShareNothing | ShareConvictorOutput | ShareRefundOutput
    deriving stock (Eq, Show)

{- | Two convictions of two deployments as one transaction: the union of their inputs, outputs, mints, withdrawals, reference inputs, collateral
and required signers, the fees added, the redeemers renumbered to the places their purposes take in the union. The second conviction is built
with its outputs at the places the union gives them ('buildConvictStoryTxAt' with the first's output count). Returns the transaction, the
purposes it must run out, and a name for each of them.
-}
mergeConvictions ::
    PParams ConwayEra ->
    ByteString ->
    ConvictSharing ->
    BuiltConviction ->
    BuiltConviction ->
    ( ConwayTx
    , Set.Set (ConwayPlutusPurpose AsIx ConwayEra)
    , Map.Map (ConwayPlutusPurpose AsIx ConwayEra) String
    )
mergeConvictions params convictor sharing first second = (merged, expected, roles)
  where
    body one = bcTx one ^. bodyTxL
    inputsOf one = body one ^. inputsTxBodyL
    mintOf one = let MultiAsset assets = body one ^. mintTxBodyL in assets
    withdrawalsOf one = let Withdrawals accounts = body one ^. withdrawalsTxBodyL in accounts
    redeemersOf one = let Redeemers entries = bcTx one ^. witsTxL . rdmrsTxWitsL in entries
    inputs = inputsOf first <> inputsOf second
    mint = body first ^. mintTxBodyL <> body second ^. mintTxBodyL
    MultiAsset mintMap = mint
    withdrawals = Map.union (withdrawalsOf first) (withdrawalsOf second)
    forward one = \case
        ConwaySpending (AsIx i) ->
            ConwaySpending (AsIx (fromIntegral (Set.findIndex (Set.elemAt (fromIntegral i) (inputsOf one)) inputs)))
        ConwayMinting (AsIx i) ->
            ConwayMinting (AsIx (fromIntegral (Map.findIndex (fst (Map.elemAt (fromIntegral i) (mintOf one))) mintMap)))
        ConwayRewarding (AsIx i) ->
            ConwayRewarding (AsIx (fromIntegral (Map.findIndex (fst (Map.elemAt (fromIntegral i) (withdrawalsOf one))) withdrawals)))
        other -> other
    firstOutputs = toList (body first ^. outputsTxBodyL)
    secondOutputs = toList (body second ^. outputsTxBodyL)
    refundIndex = 3
    refundOf outputs = outputs !! refundIndex
    (outputsFirst, outputsSecond) = case sharing of
        ShareRefundOutput ->
            let pooled = refundOf firstOutputs & coinTxOutL .~ Coin (unCoin (refundOf firstOutputs ^. coinTxOutL) + unCoin (refundOf secondOutputs ^. coinTxOutL))
             in ( take refundIndex firstOutputs <> [pooled] <> drop (refundIndex + 1) firstOutputs
                , take refundIndex secondOutputs <> drop (refundIndex + 1) secondOutputs
                )
        _ -> (firstOutputs, secondOutputs)
    spendPurposeOf one = ConwaySpending (AsIx (spendingIndex (bcStateIn one) (inputsOf one)))
    secondSpend = spendPurposeOf second
    reissued purpose (datum, units)
        | sharing == ShareConvictorOutput && purpose == secondSpend =
            (ledgerData (convictSpendRedeemerData convictor 1), units)
        | otherwise = (datum, units)
    redeemers =
        Redeemers $
            Map.union
                (Map.mapKeys (forward first) (redeemersOf first))
                (Map.mapKeys (forward second) (Map.mapWithKey reissued (redeemersOf second)))
    Coin feeFirst = body first ^. feeTxBodyL
    Coin feeSecond = body second ^. feeTxBodyL
    merged =
        bcTx first
            & bodyTxL . inputsTxBodyL .~ inputs
            & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList (outputsFirst <> outputsSecond)
            & bodyTxL . mintTxBodyL .~ mint
            & bodyTxL . withdrawalsTxBodyL .~ Withdrawals withdrawals
            & bodyTxL . referenceInputsTxBodyL .~ Set.difference (body first ^. referenceInputsTxBodyL <> body second ^. referenceInputsTxBodyL) inputs
            & bodyTxL . collateralInputsTxBodyL .~ (body first ^. collateralInputsTxBodyL <> body second ^. collateralInputsTxBodyL)
            & bodyTxL . reqSignerHashesTxBodyL .~ (body first ^. reqSignerHashesTxBodyL <> body second ^. reqSignerHashesTxBodyL)
            & bodyTxL . feeTxBodyL .~ Coin (feeFirst + feeSecond)
            & bodyTxL . scriptIntegrityHashTxBodyL .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
            & witsTxL . rdmrsTxWitsL .~ redeemers
    expected = Set.map (forward first) (bcExpected first) <> Set.map (forward second) (bcExpected second)
    roles =
        Map.fromList . concat $
            [ [ (forward one (spendPurposeOf one), "checkpoint-spend-" <> tag)
              , (forward one (ConwaySpending (AsIx (spendingIndex (bcReservationIn one) (inputsOf one)))), "reservation-spend-" <> tag)
              , (forward one enforcement, "enforcement-observer-" <> tag)
              , (forward one entitlement, "entitlement-observer-" <> tag)
              ]
            | (tag, one) <- [("1", first), ("2", second)]
            , let (_, enforcement, entitlement) = observerWithdrawals (bcEnv one)
            ]
                <> [[(purpose, "commitment-mint") | purpose@(ConwayMinting _) <- Set.toList expected]]
