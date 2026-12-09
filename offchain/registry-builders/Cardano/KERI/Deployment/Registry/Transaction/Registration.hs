{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Registration
Description : What a registration is

The record a request commits for an identity, the approval token of a request, the lovelace a booked
request holds and the holding a fold delivers.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Registration (
    BookedRequest (..),
    Booking (..),
    registrationRecord,
    registeredFacts,
    approval,
    holdsExactlyApproval,
    requestLovelace,
    deliveredHolding,
    eligibleOpening,
    recordLovelace,
    hashProofLovelace,
    inceptionProofName,
) where

import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    Credential (..),
    PlutusAddress (..),
    RegistrationData (..),
    activeTokenName,
    registrationApprovalName,
    unstakedAddress,
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyStateView (..),
    liveOfInception,
 )
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..), proofTokenName)
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData)
import Cardano.KERI.AID.E2E.Datum (mkInlineDatum)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), renderRotationRefusal, witnessedInception)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    RegistryDeployment (..),
    ValidityPlan (..),
    applicationPolicyId,
    checkpointAddress,
    checkpointHash,
    parametersOf,
    plutusAddressOf,
    registryOf,
    statePolicyId,
 )
import Cardano.KERI.Deployment.Script (scriptHashBytes)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Lens.Micro ((&), (.~), (^.))

{- | One request a booking transaction books: the record it commits, the inception it is booked for and the output of the
earlier premint that holds the hash proof of that inception.
-}
data BookedRequest = BookedRequest
    { bookedRecord :: !RegistrationData
    , bookedInception :: !InceptionExport
    , bookedProof :: !(TxIn, TxOut ConwayEra)
    }

-- | A booked request: its output and the record it carries.
data Booking = Booking
    { bookingOutput :: !(TxIn, TxOut ConwayEra)
    , bookingRecord :: !RegistrationData
    , bookingValidity :: !ValidityPlan
    }

{- | The record a request commits for an identity, booked over a validity
interval: the identity's initial live datum born at the interval's upper bound,
the deposit, and the deadline the registry's processing time gives. The refund
address is also the controller of the request.
-}
registrationRecord ::
    RegistryDeployment ->
    -- | the refund address and the controller
    Addr ->
    -- | the deposit the request commits
    Integer ->
    InceptionExport ->
    ValidityPlan ->
    RegistrationData
registrationRecord deployment refund deposit export validity =
    RegistrationData
        { requestRegistry = registryOf deployment
        , requestKey = key
        , requestController = controller
        , requestRefundAddress = plutusAddressOf refund
        , requestHoldingAddress =
            unstakedAddress (ScriptCredential (scriptHashBytes (checkpointHash deployment)))
        , requestInitialDatum = asPlcData (V2 facts)
        , requestDeposit = deposit
        , requestBookedAt = upperPosixMs validity
        , requestProcessDeadline = deadline
        , requestReclaimEnd = deadline
        }
  where
    deadline = upperPosixMs validity + processTime (parametersOf deployment)
    facts = registeredFacts refund export validity
    key = case facts of
        Live{lvAid} -> lvAid
        TerminationPending{} -> error "registrationRecord: an inception is live"
    controller = case plutusAddressOf refund of
        PlutusAddress (KeyCredential hash) _ -> hash
        _ -> error "registrationRecord: the refund address is held by a key"

{- | The datum a registration writes: the inception's key state born at the end
of the validity interval, refunding the given address.
-}
registeredFacts :: Addr -> InceptionExport -> ValidityPlan -> CheckpointDatumV2
registeredFacts refund export validity =
    liveOfInception
        (serialiseAddr refund)
        (upperPosixMs validity)
        (inceptionDatum export)
        (inceptionQualified export)

-- | The approval token name of a request.
approval :: RegistrationData -> ByteString
approval record =
    registrationApprovalName
        (requestRegistry record)
        (requestKey record)
        (requestHoldingAddress record)
        (requestInitialDatum record)
        (requestDeposit record)

-- | Whether an output holds exactly the approval token the booking of a request minted, and nothing else but lovelace.
holdsExactlyApproval :: RegistryDeployment -> RegistrationData -> TxOut ConwayEra -> Bool
holdsExactlyApproval deployment record out = case out ^. valueTxOutL of
    MaryValue _ assets -> assets == tokenValue (applicationPolicyId deployment) (approval record) 1

-- | The lovelace a booked request holds: the deposit, the registration cost and the minimum tip.
requestLovelace :: ApplicationParameters -> RegistrationData -> Integer
requestLovelace parameters record =
    requestDeposit record + registrationCost parameters + minimumTip parameters

{- | The holding a fold delivers: the committed deposit and the active token of
the request's key at the checkpoint validator's address, carrying the
committed initial datum.
-}
deliveredHolding :: RegistryDeployment -> RegistrationData -> TxOut ConwayEra
deliveredHolding deployment record =
    mkBasicTxOut
        (checkpointAddress deployment)
        ( MaryValue
            (Coin (requestDeposit record))
            (tokenValue (statePolicyId deployment) active 1)
        )
        & datumTxOutL .~ mkInlineDatum (requestInitialDatum record)
  where
    active = activeTokenName (requestRegistry record) (requestKey record)

-- | The signed opening the selected registry can enroll.
eligibleOpening :: RegistryDeployment -> InceptionExport -> Either String ()
eligibleOpening deployment opening = case registryMaxEquivocators (deploymentTerms deployment) of
    Nothing -> Right ()
    Just _ -> first renderRotationRefusal (witnessedInception opening)

-- | The lovelace each record of the genesis holds.
recordLovelace :: Integer
recordLovelace = 3_000_000

-- | The lovelace of a hash-proof output.
hashProofLovelace :: Integer
hashProofLovelace = 5_000_000

-- | The name of the hash-proof token of an inception: the hash of its event and its identifier.
inceptionProofName :: InceptionExport -> ByteString
inceptionProofName export =
    proofTokenName
        (reEventBytes (inceptionEvidence export))
        (cdCesrAid (inceptionDatum export))
