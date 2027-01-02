{- |
Module      : Cardano.KERI.AID.Checkpoint.Wire
Description : PlutusData wire encoding for the Register observer

The production encoding boundary for #136. Keeping the registration encoder
in the library lets a cheap unit test pin the exact tuple/list nesting that a
live validator decodes.
-}
module Cardano.KERI.AID.Checkpoint.Wire (
    advanceSpendRedeemerData,
    advanceAttestedSpendRedeemerData,
    advanceObserverRedeemerData,
    advanceEvidenceData,
    convictObserverRedeemerData,
    convictSpendRedeemerData,
    enforcementEvidenceData,
    enforcementProofData,
    freezeEvidenceData,
    freezeObserverRedeemerData,
    freezeSpendRedeemerData,
    freezeAttestedSpendRedeemerData,
    topUpSpendRedeemerData,
    releaseSpendRedeemerData,
    suspendSpendRedeemerData,
    settleSpendRedeemerData,
    refuteEarlierSpendRedeemerData,
    bookingAttestationBurnData,
    bookingAttestationClaimData,
    bookingAttestationIssueData,
    bookingAttestationName,
    registerObserverRedeemerData,
    registrationEvidenceData,
    hashProofMintData,
    hashProofMintDataOver,
    hashProofBurnData,
    signatureListData,
    asPlcData,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256, canonicalCbor)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption, bondOptionData)
import Cardano.KERI.AID.Checkpoint.Enforcement (EnforcementEvidence)
import Cardano.KERI.AID.Checkpoint.Entitlement (EnforcementProofV1 (..))
import Cardano.KERI.AID.Checkpoint.Freeze (FreezeEvidence (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Data.ByteString (ByteString)
import PlutusCore.Data (Data (..))
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))

{- | The lifecycle observer's @ObserverEnvelope@ for @Register@: a claim
containing action zero, the checkpoint policy, and no input reference,
followed by the registration evidence.
-}
registerObserverRedeemerData ::
    ByteString -> RegistrationEvidence -> Data
registerObserverRedeemerData checkpointPolicy evidence =
    Constr
        0
        [ Constr 0 [I 0, B checkpointPolicy, Constr 1 []]
        , registrationEvidenceData evidence
        ]

{- | The booking attestation policy's Issue redeemer: the policy of the
application whose requests are attested, and the evidence of every request the
transaction books, each with the index of its output among the transaction's
outputs. The indices are distinct and are exactly the outputs the application's
mint books.
-}
bookingAttestationIssueData ::
    ByteString -> [(Integer, RegistrationEvidence)] -> Data
bookingAttestationIssueData applicationPolicy requests =
    Constr
        0
        [ B applicationPolicy
        , List
            [ Constr 0 [I index, registrationEvidenceData evidence]
            | (index, evidence) <- requests
            ]
        ]

-- | The booking attestation policy's Burn redeemer: nothing is minted.
bookingAttestationBurnData :: Data
bookingAttestationBurnData = Constr 1 []

{- | The claim of a booking: the action, the application policy, the zero-based
output index of the request, the exact initial datum it commits and the deposit
it commits.
-}
bookingAttestationClaimData ::
    ByteString -> Integer -> Data -> Integer -> Data
bookingAttestationClaimData applicationPolicy index initialDatum deposit =
    Constr
        0
        [ B "cardano-keri/book-registration/v1"
        , B applicationPolicy
        , I index
        , initialDatum
        , I deposit
        ]

{- | The name of the attestation of a booking: the BLAKE2b-256 of the serialised
claim.
-}
bookingAttestationName ::
    ByteString -> Integer -> Data -> Integer -> ByteString
bookingAttestationName applicationPolicy index initialDatum deposit =
    blake2b_256
        ( canonicalCbor
            ( BuiltinData
                ( bookingAttestationClaimData
                    applicationPolicy
                    index
                    initialDatum
                    deposit
                )
            )
        )

{- | The checkpoint validator's @Advance@ arm is constructor index zero. It
names the output that receives the premium when the pool covers it, then
carries the bond option: keep the bond state, or deposit the bond.
-}
advanceSpendRedeemerData :: Integer -> BondOption -> Data
advanceSpendRedeemerData payeeOutputIndex bond =
    Constr 0 [I payeeOutputIndex, bondOptionData bond]

{- | The attested generation's @Advance@ arm: the deployed generation's two fields (payee output
index, bond option) followed by the index of the output that is the successor; the change
attestation's claim names the same index. The deployed generation's encoder above is unchanged.
-}
advanceAttestedSpendRedeemerData :: Integer -> BondOption -> Integer -> Data
advanceAttestedSpendRedeemerData payeeOutputIndex bond successorIndex =
    Constr 0 [I payeeOutputIndex, bondOptionData bond, I successorIndex]

{- | The dedicated Advance observer envelope: action one, checkpoint policy,
the named spent output reference, and the unchanged rotation evidence.
-}
advanceObserverRedeemerData ::
    ByteString ->
    ByteString ->
    Integer ->
    AdvanceEvidence ->
    Data
advanceObserverRedeemerData checkpointPolicy spentTxId spentIndex evidence =
    Constr
        0
        [ Constr
            0
            [ I 1
            , B checkpointPolicy
            , Constr 0 [Constr 0 [B spentTxId, I spentIndex]]
            ]
        , advanceEvidenceData evidence
        ]

{- | The Freeze arm is spend constructor three, appended after the retired migration index so
nothing renumbers; it names the output that receives the freeze bond.
-}
freezeSpendRedeemerData :: Integer -> Data
freezeSpendRedeemerData hunterOutputIndex =
    Constr 3 [I hunterOutputIndex]

{- | The attested generation's @Freeze@ arm: the hunter output index and the successor index. The
deployed generation's encoder above is unchanged.
-}
freezeAttestedSpendRedeemerData :: Integer -> Integer -> Data
freezeAttestedSpendRedeemerData hunterOutputIndex successorIndex =
    Constr 3 [I hunterOutputIndex, I successorIndex]

{- | The TopUp arm is spend constructor four, appended after Freeze so nothing
renumbers; it carries the amount added to the pool, in lovelace.
-}
topUpSpendRedeemerData :: Integer -> Data
topUpSpendRedeemerData amount =
    Constr 4 [I amount]

{- | The Release spend: the output of a convicted checkpoint is spent in
the transaction that books its termination. Constructor five, after TopUp, so
nothing renumbers; it carries no field.
-}
releaseSpendRedeemerData :: Data
releaseSpendRedeemerData = Constr 5 []

{- | The Suspend spend: a claim of a missing outgoing quorum on a checkpoint with nothing recorded. Constructor six, after
Release; it carries the index of the output that is the claimed successor, which the claim attestation names too.
-}
suspendSpendRedeemerData :: Integer -> Data
suspendSpendRedeemerData successorIndex = Constr 6 [I successorIndex]

{- | The Settle spend: a claim whose window has passed. Constructor seven; it carries the index of the output
that pays the claimant the freeze bond and the stake, and the index of the suspended successor.
-}
settleSpendRedeemerData :: Integer -> Integer -> Data
settleSpendRedeemerData suspenderOutputIndex successorIndex =
    Constr 7 [I suspenderOutputIndex, I successorIndex]

{- | The RefuteEarlier spend: a claim refuted by a confirmed rotation strictly earlier than the claimed one.
Constructor eight; it carries the payee output index and the successor index, as an advance does. Only the contracts
of releases 0.10.0 to 0.15.0 have it.
-}
refuteEarlierSpendRedeemerData :: Integer -> Integer -> Data
refuteEarlierSpendRedeemerData payeeOutputIndex successorIndex =
    Constr 8 [I payeeOutputIndex, I successorIndex]

{- | The Freeze observer envelope: action two, checkpoint policy, the named
spent output reference, and the freeze evidence.
-}
freezeObserverRedeemerData ::
    ByteString ->
    ByteString ->
    Integer ->
    FreezeEvidence ->
    Data
freezeObserverRedeemerData checkpointPolicy spentTxId spentIndex evidence =
    Constr
        0
        [ Constr
            0
            [ I 2
            , B checkpointPolicy
            , Constr 0 [Constr 0 [B spentTxId, I spentIndex]]
            ]
        , freezeEvidenceData evidence
        ]

{- | The Aiken freeze evidence record: the rotated keys, their sequence
number and the rotation evidence.
-}
freezeEvidenceData :: FreezeEvidence -> Data
freezeEvidenceData FreezeEvidence{..} =
    Constr
        0
        [ asPlcData feRotatedKeys
        , I feRotatedSn
        , advanceEvidenceData feRotation
        ]

{- | Conviction is spend constructor one; evidence remains in the isolated
observer envelope.
-}
convictSpendRedeemerData :: ByteString -> Integer -> Data
convictSpendRedeemerData convictorPkh convictorOutputIndex =
    Constr 1 [B convictorPkh, I convictorOutputIndex]

-- | The witnessed-conflict observer envelope uses isolated action four.
convictObserverRedeemerData ::
    ByteString ->
    ByteString ->
    Integer ->
    EnforcementProofV1 ->
    Data
convictObserverRedeemerData checkpointPolicy spentTxId spentIndex proof =
    Constr
        0
        [ Constr
            0
            [ I 4
            , B checkpointPolicy
            , Constr 0 [Constr 0 [B spentTxId, I spentIndex]]
            ]
        , enforcementProofData proof
        ]

{- | The Aiken @EnforcementProofV1@ record: @Constr 0@ of the complete actual
evidence, the payee this enforcement authorizes, and the reveal that names the
reservation earning it.  Field order is wire surface.
-}
enforcementProofData :: EnforcementProofV1 -> Data
enforcementProofData EnforcementProofV1{..} =
    Constr
        0
        [ enforcementEvidenceData epEvidence
        , B epPayeePkh
        , asPlcData epReveal
        ]

-- | The Aiken @AdvanceEvidence@ record: @Constr 0@ of 5 fields.
advanceEvidenceData :: AdvanceEvidence -> Data
advanceEvidenceData AdvanceEvidence{..} =
    Constr
        0
        [ B aeEventBytes
        , List (map B aeWitCut)
        , List (map B aeWitAdd)
        , signatureListData aeCtrlSigs
        , signatureListData aeWitReceipts
        ]

{- | The Aiken @EnforcementEvidence@ record: @Constr 0@ of 19 fields.

The field order itself lives with the type, in
"Cardano.KERI.AID.Checkpoint.Enforcement", because these
exact bytes the preimage of the canonical enforcement evidence digest.  A
second copy here would be a second thing to keep in step.
-}
enforcementEvidenceData :: EnforcementEvidence -> Data
enforcementEvidenceData = asPlcData

{- | The Aiken @RegistrationEvidence@ record: @Constr 0@ of 3 fields: the exact
event bytes, the indexed controller signatures and the indexed witness receipts.
-}
registrationEvidenceData :: RegistrationEvidence -> Data
registrationEvidenceData RegistrationEvidence{..} =
    Constr
        0
        [ B reEventBytes
        , signatureListData reCtrlSigs
        , signatureListData reWitReceipts
        ]

{- | The hash-proof mint redeemer of an inception of at most 1,024 bytes: @Constr 0
[event bytes, raw @i@, []]@. The raw identifier is the 32 bytes decoded from the
signed @i@ (the digest of a self-addressing prefix, the key of a basic one); the
proof token is named over the first two values and recomputed by the booking.
The third field holds the claimed chunk values of an event over 1,024 bytes and
is empty here: one chunk is hashed in the transaction.
-}
hashProofMintData :: ByteString -> ByteString -> Data
hashProofMintData eventBytes rawIdentifier = hashProofMintDataOver eventBytes rawIdentifier []

{- | The hash-proof mint redeemer with the claimed chunk values of an event over 1,024 bytes, one 32-byte value per chunk of the digest
preimage, in order: @Constr 0 [event bytes, raw @i@, values]@.
-}
hashProofMintDataOver :: ByteString -> ByteString -> [ByteString] -> Data
hashProofMintDataOver eventBytes rawIdentifier values =
    Constr 0 [B eventBytes, B rawIdentifier, List (map B values)]

{- | The hash-proof burn redeemer: the three-field shape with empty fields. The burn
branch reads nothing after the constructor boundary; the booking recomputes
the name from its own evidence.
-}
hashProofBurnData :: Data
hashProofBurnData = Constr 0 [B "", B "", List []]

-- | Aiken tuples are Data lists, not record-shaped constructors.
signatureListData :: [(Int, ByteString)] -> Data
signatureListData =
    List . map (\(index, signature) -> List [I (fromIntegral index), B signature])

asPlcData :: (ToData a) => a -> Data
asPlcData value = let BuiltinData dat = toBuiltinData value in dat
