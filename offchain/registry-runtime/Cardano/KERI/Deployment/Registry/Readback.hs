{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Readback
Description : The checkpoint of a booked identifier, read back through the ledger provider

A checkpoint is looked up by the identifier exactly as it was signed and booked
(a basic prefix of code B or D, or a self-addressing one of code E). The answer
is the stored identifier and the stored current keys, as spelled, with the
references that tie them to the inception that was booked: the checkpoint
output, the fold transaction that created it, the pending request output that
fold consumed, the booking transaction that created that request and the index
of the output in it. The signed bytes are read from the evidence of the Issue
redeemer at that index; the identifier in them is compared with the stored one
and the inception digest is recomputed from them. A digest is never inferred:
when a link cannot be followed through the provider the stored state is
returned marked not linked, naming the link that failed.
-}
module Cardano.KERI.Deployment.Registry.Readback (
    Readback (..),
    Link (..),
    Linked (..),
    LinkFailure (..),
    Transition (..),
    TransitionKind (..),
    TransitionEvidence (..),
    readCheckpoint,
    checkpointAt,
    writerOf,
    verifyInstalledWriter,
    signedDigest,
    renderLink,
) where

import Cardano.Crypto.Hash.Class (hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..), RegistrationData (..))
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyMaterial (..),
    KeyStateView,
    datumKeyState,
 )
import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
    decodeEstablishmentEvent,
 )
import Cardano.KERI.AID.Checkpoint.Registration (proofTokenName, qb64WitnessVerkey)
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedLive,
 )
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (registryMaxEquivocators))
import Cardano.KERI.Deployment.Registry.Advance (WriterMissing (..), renderWriterMissing)
import Cardano.KERI.Deployment.Registry.Request (registrationOfOutput)
import Cardano.KERI.Deployment.Registry.SessionReads (historyWords, providerOutage, readWords, spelledOutput)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (matchesJointConfiguration)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), activeTokenName, attestationPolicyId, checkpointAddress, deploymentScripts, outputReferenceOf, statePolicyId)
import Cardano.KERI.Deployment.Script (Observers (..), RefutationRule (..), ScriptArtifact (..))
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (txIxToInt)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo)
import Control.Exception (toException)
import Control.Monad (unless)
import Control.Monad.Trans.Class (lift)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Either (lefts, rights)
import Data.List (find, nub)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, mapMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import KERI.CESR (Primitive (..), aidDigest, parsePrimitive)
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.Evidence (Evidenced (..))
import Singular.Registry.LedgerProvider (
    ArchivedTransaction (..),
    ChainPoint (..),
    HistoricalTransaction (..),
    HistoryFailure,
    InclusionStatus (..),
    OutputQuery (..),
    Outputs,
    ReadFailure (..),
    Session (..),
    TokenPath (..),
    TransactionLookup (..),
    createdOutputsOf,
    spentInputsOf,
 )
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)

-- | The links of the chain of evidence, in the order they are followed.
data Link
    = AtFoldTransaction
    | AtPendingOutput
    | AtBookingTransaction
    | AtBookingEvidence
    | AtSignedIdentifier
    | AtCheckpointToken
    deriving stock (Eq, Show)

-- | Why a link could not be followed.
data LinkFailure
    = -- | the provider does not show the transaction or output the link names
      NotShown !Link
    | -- | the provider refused the read
      ProviderRefused !Link !String
    | -- | the provider could not be reached, or failed at its backend, on the read
      ProviderUnreachable !Link !String
    | -- | the evidence of the booking is not one complete inception
      EvidenceUndecodable
    | -- | the signed identifier differs from the stored one
      IdentifierDiffers
    | -- | the signed bytes do not bind their own digest
      DigestDoesNotBind
    | -- | the checkpoint output does not hold exactly the identifier's registry-bound token: the names of the tokens of the state policy it holds, and the identifier's own
      TokenDiffers ![ByteString] !ByteString
    deriving stock (Eq, Show)

-- | A complete chain of evidence.
data Linked = Linked
    { linkedFold :: !TxId
    , linkedTransitions :: ![Transition]
    -- ^ the transactions after the fold that moved the checkpoint, oldest first, each classified by what its own evidence shows: none when the checkpoint is the fold's own
    , linkedPending :: !TxIn
    , linkedBooking :: !TxId
    , linkedIndex :: !Integer
    , linkedDigest :: !ByteString
    -- ^ the inception's own digest, 32 raw bytes, recomputed from the signed bytes
    }
    deriving stock (Eq, Show)

-- | What a transaction between the fold and the live checkpoint did to the checkpoint, from its own evidence.
data TransitionKind
    = -- | the spend redeemer is an Advance and the successor datum is of a later sequence
      AdvanceMove
    | -- | the spend redeemer is a Freeze and the successor keeps the sequence, frozen
      FreezeMove
    | -- | the spend redeemer is a TopUp
      TopUpMove
    | -- | the spend redeemer is a Suspend and the successor is the same facts under the claim
      SuspendMove
    | -- | the spend redeemer is a Settle and the successor is the same facts, suspended on the claimed rotation
      SettleMove
    | -- | the spend redeemer is a RefuteEarlier and the successor is a rotation earlier than the claimed one: only a registry whose rule has that action carries it
      RefuteEarlierMove
    | -- | a spend redeemer of another constructor
      OtherMove !Integer
    | -- | the evidence the provider shows does not say, or its parts disagree: why
      UnclassifiedMove !String
    deriving stock (Eq, Show)

-- | Which evidence the classification rests on.
data TransitionEvidence
    = -- | the spend redeemer and the datums on both sides agree
      RedeemerAndDatums
    | -- | the spend redeemer alone: a datum of the transition is not shown or not a live datum
      RedeemerOnly
    | -- | no spend redeemer was shown
      NoRedeemer
    | -- | evidence was supplied and is invalid: a malformed action, an unreadable datum, a successor that is not the one reached
      InvalidEvidence
    deriving stock (Eq, Show)

data Transition = Transition
    { transitionTransaction :: !TxId
    , transitionKind :: !TransitionKind
    , transitionEvidence :: !TransitionEvidence
    }
    deriving stock (Eq, Show)

data Readback = Readback
    { readbackIdentifier :: !ByteString
    -- ^ the identifier as stored
    , readbackKeys :: ![ByteString]
    -- ^ the current keys as stored, in order
    , readbackSequence :: !Integer
    -- ^ the sequence number of the KEL event the checkpoint stands for (not the checkpoint counter)
    , readbackWitnesses :: ![ByteString]
    -- ^ the witnesses as the KEL spells them (code B), in stored order
    , readbackWitnessThreshold :: !Integer
    -- ^ how many of them must receipt an event
    , readbackCheckpoint :: !TxIn
    , readbackLinks :: !(Either (Link, LinkFailure) Linked)
    , readbackToken :: !(Either String (ByteString, ByteString))
    -- ^ the policy and the name of the token the checkpoint output holds, read from the output itself, when it is the identifier's registry-bound token; why not otherwise
    , readbackFoldPoint :: !(Either String (SlotNo, ByteString))
    -- ^ the slot and the block hash the provider places the fold in, or why the provider does not give them
    }
    deriving stock (Eq, Show)

{- | The checkpoint holding the active token of the identifier, with the evidence
chain. 'Nothing' when the provider shows no holder.
-}
readCheckpoint ::
    RegistryDeployment ->
    Session w IO ->
    -- | the identifier exactly as signed and booked
    ByteString ->
    IO (Either ReadFailure (Maybe Readback))
readCheckpoint deployment session identifier =
    outputs session (HoldingAsset activeAsset) >>= \case
        Left failure -> pure (Left failure)
        Right Evidenced{value = held} -> case held of
            [] -> pure (Right Nothing)
            [holder] -> fmap Just <$> checkpointAt deployment session identifier holder
            _ -> pure (Left (BackendReadFailure "more than one output holds the active token"))
  where
    activeAsset = activeAssetOf deployment identifier

{- | The checkpoint one output, which the provider shows holding the active
token of the identifier, records, with the evidence chain.
-}
checkpointAt ::
    RegistryDeployment ->
    Session w IO ->
    -- | the identifier exactly as signed and booked
    ByteString ->
    (TxIn, TxOut ConwayEra) ->
    IO (Either ReadFailure Readback)
checkpointAt deployment session identifier (out, txOut) =
    case recordedLive <$> (inlineDatumOf txOut >>= recordedDatumFromData) of
        Just CheckpointLive{lvAid, lvSn, lvKeys}
            | lvAid == identifier ->
                let stored = Readback lvAid (kmCurKeys lvKeys) lvSn (map qb64WitnessVerkey (kmWitnesses lvKeys)) (kmToad lvKeys) out
                 in case checkedToken (statePolicyId deployment) (snd activeAsset) txOut of
                        Left failure ->
                            pure (Right (stored (Left (AtCheckpointToken, failure)) (Left "the output does not hold the identifier's registry-bound token") (Left "the checkpoint is not linked")))
                        Right token -> do
                            links <- follow deployment session identifier out activeAsset
                            point <- foldPoint session links
                            pure (Right (stored links (Right token) point))
        _ -> pure (Left (BackendReadFailure "the holder of the active token does not carry the live datum of the identifier"))
  where
    activeAsset = activeAssetOf deployment identifier

-- | The asset an identifier's checkpoint holds: the registry's state policy and the name derived from the identifier.
activeAssetOf :: RegistryDeployment -> ByteString -> (PolicyID, AssetName)
activeAssetOf deployment identifier =
    ( statePolicyId deployment
    , AssetName (SBS.toShort (activeTokenName (scriptsRegistry (deploymentScripts deployment)) identifier))
    )

{- | The policy and the name of the token of the registry's state policy that the output's own value holds, as it holds it, when that is exactly the identifier's
registry-bound asset (the derived name, once): what the output shows is what is printed, and it is checked against what the identifier's registry-bound asset is.
Anything else, another name, none, or more than one, is failed evidence that names what the output holds and the asset it should.
-}
checkedToken :: PolicyID -> AssetName -> TxOut ConwayEra -> Either LinkFailure (ByteString, ByteString)
checkedToken policy@(PolicyID (ScriptHash policyHash)) derived@(AssetName derivedBytes) out = case out ^. valueTxOutL of
    MaryValue _ (MultiAsset assets) -> case Map.toList (Map.findWithDefault Map.empty policy assets) of
        [(AssetName nameBytes, 1)] | AssetName nameBytes == derived -> Right (hashToBytes policyHash, SBS.fromShort nameBytes)
        held -> Left (TokenDiffers [SBS.fromShort held' | (AssetName held', _) <- held] (SBS.fromShort derivedBytes))

-- | Where the provider places the fold the links ended at: the slot and block hash of its block, read from the provider, never inferred; or why it does not say.
foldPoint :: Session w IO -> Either (Link, LinkFailure) Linked -> IO (Either String (SlotNo, ByteString))
foldPoint _ (Left _) = pure (Left "the fold is not linked")
foldPoint session (Right linked) =
    inclusion session [linkedFold linked] >>= \case
        Left failure@(BackendReadFailure _) -> pure (Left ("the read of the fold's place failed; " <> readWords failure))
        Left failure -> pure (Left ("the provider refused the read of the fold's place: " <> readWords failure))
        Right Evidenced{value = [IncludedAt (At slot hash) _]} -> pure (Right (slot, hash))
        Right Evidenced{value = [IncludedAt Genesis _]} -> pure (Left "the provider places the fold at the genesis point")
        Right Evidenced{value = [NotOnChain]} -> pure (Left "the provider does not know the fold transaction")
        Right _ -> pure (Left "the provider answered for another number of transactions than the one asked")

follow ::
    RegistryDeployment ->
    Session w IO ->
    ByteString ->
    TxIn ->
    (PolicyID, AssetName) ->
    IO (Either (Link, LinkFailure) Linked)
follow deployment session identifier checkpoint@(TxIn creating _) activeAsset =
    transactionsOf session AtFoldTransaction activeAsset >>= \case
        Left failure -> pure (Left failure)
        Right history -> walk history creating checkpoint []
  where
    -- the transaction that made the checkpoint is a fold, or an advance: an advance spends the checkpoint it
    -- succeeds, which the walk follows back, oldest first in what it keeps, until the fold that spent the request
    walk history txId successor advances = case find ((== txId) . historicalId) history of
        Nothing -> pure (Left (AtFoldTransaction, NotShown AtFoldTransaction))
        Just foldTx -> case find (isRequestOf identifier) (spentOutputs foldTx) of
            Nothing -> case find (holdsActive . snd) (spentOutputs foldTx) of
                Just moved@(movedIn@(TxIn previous _), _) | previous `notElem` (txId : map transitionTransaction advances) -> walk history previous movedIn (transitionOf (generationOf deployment) holdsActive foldTx moved successor : advances)
                _ -> pure (Left (AtPendingOutput, NotShown AtPendingOutput))
            Just (pendingIn, pendingOut) -> case registrationOfOutput pendingOut of
                Nothing -> pure (Left (AtPendingOutput, NotShown AtPendingOutput))
                Just _ -> linkBooking txId advances pendingIn
    linkBooking foldId advances pendingIn = do
        let TxIn bookingId ix = pendingIn
            index = txIxToInt ix
        bookingTransaction session bookingId >>= \case
            Left failure -> pure (Left failure)
            Right bookingTx -> pure $ do
                event <-
                    maybe
                        (Left (AtBookingEvidence, NotShown AtBookingEvidence))
                        Right
                        (issueEvidence deployment (historicalTx bookingTx) (fromIntegral index))
                digest <- first atLink (signedDigest identifier event)
                Right
                    Linked
                        { linkedFold = foldId
                        , linkedTransitions = advances
                        , linkedPending = pendingIn
                        , linkedBooking = bookingId
                        , linkedIndex = fromIntegral index
                        , linkedDigest = digest
                        }
    isRequestOf aid (_, out) = maybe False ((== aid) . requestKey) (registrationOfOutput out)
    holdsActive out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) -> (Map.lookup (fst activeAsset) assets >>= Map.lookup (snd activeAsset)) == Just 1
    -- the failure belongs to the link it is about: bytes that are not an inception are a failure of the evidence
    atLink = \case
        EvidenceUndecodable -> (AtBookingEvidence, EvidenceUndecodable)
        failure -> (AtSignedIdentifier, failure)

{- | The booking transaction, read by the id the request output names. The archive of the provider holds what the chain holds; an id it does not hold is the archive not holding it, never the absence of the
transaction, so that answer is a refusal that names the transaction, and nothing else stands in for the read. The inputs it spends are not resolved here: see 'withSpentOutputs'.
-}
bookingTransaction :: Session w IO -> TxId -> IO (Either (Link, LinkFailure) HistoricalTransaction)
bookingTransaction session bookingId =
    transactions session (bookingId :| []) >>= \case
        Left failure -> pure (Left (refused failure))
        Right (HeldByArchive archived :| []) -> pure (Right (historical archived []))
        Right (NotHeldByArchive missing :| []) -> pure (Left (AtBookingTransaction, ProviderRefused AtBookingTransaction (notHeld missing)))
        Right _ -> pure (Left (AtBookingTransaction, ProviderRefused AtBookingTransaction "the provider answered for another number of transactions than the one asked"))
  where
    refused = historyTrouble AtBookingTransaction

{- | The booking transaction with the outputs it spends: each is read from the transaction that made it, by that transaction's id, as the archive of the provider holds it. An id the archive does not hold
refuses the read and names the transaction.
-}
withSpentOutputs :: Session w IO -> HistoricalTransaction -> IO (Either (Link, LinkFailure) HistoricalTransaction)
withSpentOutputs session tx = case NE.nonEmpty (nub [made | TxIn made _ <- spentInputsOf (historicalTx tx)]) of
    Nothing -> pure (Right tx)
    Just makers ->
        transactions session makers >>= \case
            Left failure -> pure (Left (refused failure))
            Right found
                | length found /= length makers -> pure (Left (AtBookingEvidence, ProviderRefused AtBookingEvidence "the provider answered for another number of transactions than the ones asked"))
                | otherwise -> case traverse (uncurry held) (NE.zip makers found) of
                    Left missing -> pure (Left (AtBookingEvidence, ProviderRefused AtBookingEvidence (notHeld missing)))
                    Right archived -> pure $ case traverse (spentAt archived) (spentInputsOf (historicalTx tx)) of
                        Nothing -> Left (AtBookingEvidence, NotShown AtBookingEvidence)
                        Just spent -> Right tx{spentOutputs = spent}
  where
    refused = historyTrouble AtBookingEvidence
    held made = \case
        HeldByArchive archived -> Right archived
        NotHeldByArchive _ -> Left made
    spentAt archived ref@(TxIn made index) = do
        maker <- find ((== made) . archivedId) archived
        out <- lookup index [(at, created) | (TxIn _ at, created) <- createdOutputsOf (archivedTx maker)]
        pure (ref, out)

-- | The transaction as a historical one, with the outputs it spends as given.
historical :: ArchivedTransaction -> Outputs -> HistoricalTransaction
historical archived spent =
    HistoricalTransaction
        { historicalId = archivedId archived
        , historicalCbor = archivedCbor archived
        , historicalTx = archivedTx archived
        , spentOutputs = spent
        , referenceOutputs = []
        , createdOutputs = createdOutputsOf (archivedTx archived)
        , scriptValid = archivedScriptValid archived
        }

-- | The words of an id the archive does not hold.
notHeld :: TxId -> String
notHeld missing = "the archive of the provider does not hold the transaction " <> T.unpack (renderTransactionId missing) <> "; that does not show it does not exist"

-- | Every transaction on the path of a token that exists once, from its mint to the output holding it now, oldest first.
transactionsOf ::
    Session w IO ->
    Link ->
    (PolicyID, AssetName) ->
    IO (Either (Link, LinkFailure) [HistoricalTransaction])
transactionsOf session link asset =
    tokenPath session asset [] >>= \case
        Left failure -> pure (Left (historyTrouble link failure))
        Right path -> pure (Right (pathSteps path))

-- | A failed read of a history at a link: the provider could not be read when the failure is one of those 'providerOutage' names, and refused the read otherwise. It is said in the history's words.
historyTrouble :: Link -> HistoryFailure -> (Link, LinkFailure)
historyTrouble link failure
    | isJust (providerOutage (toException failure)) = (link, ProviderUnreachable link said)
    | otherwise = (link, ProviderRefused link said)
  where
    said = historyWords failure

-- | The name a readback and a failure give a link.
renderLink :: Link -> String
renderLink = \case
    AtFoldTransaction -> "fold-transaction"
    AtPendingOutput -> "pending-output"
    AtBookingTransaction -> "booking-transaction"
    AtBookingEvidence -> "booking-evidence"
    AtSignedIdentifier -> "signed-identifier"
    AtCheckpointToken -> "checkpoint-token"

{- | The signed bytes of the Issue evidence at an output index of a booking
transaction: the redeemer of its attestation policy.
-}
issueEvidence :: RegistryDeployment -> ConwayTx -> Integer -> Maybe ByteString
issueEvidence deployment tx index = do
    let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
        MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
    position <- Map.lookupIndex (attestationPolicyId deployment) minted
    (Data (PLC.Constr 0 [PLC.B _, PLC.List entries]), _) <- Map.lookup (ConwayMinting (AsIx (fromIntegral position))) redeemers
    evidence <- lookup index [(i, e) | PLC.Constr 0 [PLC.I i, e] <- entries]
    case evidence of
        PLC.Constr 0 (PLC.B event : _) -> Just event
        _ -> Nothing

{- | The own digest of a signed inception, recomputed from its bytes, when the
identifier in them is the stored one and the digest they carry is the one they
bind. Never inferred: any other case is a failure.
-}
signedDigest :: ByteString -> ByteString -> Either LinkFailure ByteString
signedDigest identifier raw = do
    event <- either (const (Left EvidenceUndecodable)) Right (decodeEstablishmentEvent raw)
    if deeAid event == identifier then Right () else Left IdentifierDiffers
    let recomputed = blake3Hash (deeSaidPreimage event)
    case parsePrimitive (deeSaid event) of
        Right (SelfAddressing carried, rest)
            | BS.null rest && carried == recomputed -> Right recomputed
        _ -> Left DigestDoesNotBind

-- | The transition a transaction made of the checkpoint output it spent, the output it left being the successor given.
transitionOf :: Generation -> ActiveHolds -> HistoricalTransaction -> (TxIn, TxOut ConwayEra) -> TxIn -> Transition
transitionOf generation holds tx spent successor =
    let (kind, evidence) = classify generation holds tx spent successor in Transition (historicalId tx) kind evidence

-- | How an output is told to hold the active token.
type ActiveHolds = TxOut ConwayEra -> Bool

{- | The deployment generation whose spend actions a checkpoint is read under: the attested one names the successor
output in an Advance and a Freeze, the deployed one does not. An attested registry also keeps the rule of refutation
of the scripts it was deployed with.
-}
data Generation = AttestedGeneration !RefutationRule | DeployedGeneration

-- | The generation of a deployment: attested, with its rule of refutation, when it has the fact and change policies.
generationOf :: RegistryDeployment -> Generation
generationOf deployment = maybe DeployedGeneration (const (AttestedGeneration (deploymentRefutation deployment))) (deploymentPolicies deployment)

-- | The complete spend action of the checkpoint validator, as its redeemer carries it.
data SpendAction
    = -- | @Advance { payee_output_index, bond, successor_index }@: the deployed generation's form has no successor index
      ActionAdvance !BondOp !(Maybe Integer)
    | -- | @Freeze { hunter_output_index, successor_index }@: the deployed generation's form has no successor index
      ActionFreeze !(Maybe Integer)
    | -- | @TopUp { amount }@
      ActionTopUp !Integer
    | -- | @Suspend { successor_index }@, of the attested generation
      ActionSuspend !Integer
    | -- | @Settle { suspender_output_index, successor_index }@, of the attested generation
      ActionSettle !Integer
    | -- | @RefuteEarlier { payee_output_index, successor_index }@, of the attested generation
      ActionRefuteEarlier !Integer
    | -- | an action of another constructor, which this reader names and does not read
      ActionOther !Integer

data BondOp = BondKeep | BondDeposit

{- | The action of a spend redeemer, read field by field: the constructor, each field's type and the bond option. A
payload that does not have the shape of its constructor is malformed, whatever its tag.
-}
decodeAction :: Generation -> PLC.Data -> Either String SpendAction
decodeAction generation = \case
    PLC.Constr 0 fields -> case (generation, fields) of
        (AttestedGeneration _, [PLC.I _, bond, PLC.I successor]) -> (\b -> ActionAdvance b (Just successor)) <$> decodeBond bond
        (DeployedGeneration, [PLC.I _, bond]) -> (`ActionAdvance` Nothing) <$> decodeBond bond
        (_, [PLC.I _, _, PLC.I _]) -> Left otherGeneration
        (_, [PLC.I _, _]) -> Left otherGeneration
        _ -> Left "the spend action of constructor 0 does not have the fields of that action"
    PLC.Constr 3 fields -> case (generation, fields) of
        (AttestedGeneration _, [PLC.I _, PLC.I successor]) -> Right (ActionFreeze (Just successor))
        (DeployedGeneration, [PLC.I _]) -> Right (ActionFreeze Nothing)
        (_, [PLC.I _, PLC.I _]) -> Left otherGeneration
        (_, [PLC.I _]) -> Left otherGeneration
        _ -> Left "the spend action of constructor 3 does not have the fields of that action"
    PLC.Constr 4 [PLC.I amount] | amount > 0 -> Right (ActionTopUp amount)
    PLC.Constr 4 _ -> Left "the spend action of constructor 4 does not have the fields of that action"
    PLC.Constr 6 fields | AttestedGeneration _ <- generation -> case fields of
        [PLC.I successor] -> Right (ActionSuspend successor)
        _ -> Left "the spend action of constructor 6 does not have the fields of that action"
    PLC.Constr 7 fields | AttestedGeneration _ <- generation -> case fields of
        [PLC.I _, PLC.I successor] -> Right (ActionSettle successor)
        _ -> Left "the spend action of constructor 7 does not have the fields of that action"
    PLC.Constr 8 fields | AttestedGeneration rule <- generation -> case (rule, fields) of
        (AnyAcceptedRotation, _) -> Left "the checkpoint of this registry has no action of constructor 8, for an earlier rotation: no transaction of the chain can carry it"
        (ClaimedRotationOrEarlier, [PLC.I _, PLC.I successor]) -> Right (ActionRefuteEarlier successor)
        (ClaimedRotationOrEarlier, _) -> Left "the spend action of constructor 8 does not have the fields of that action"
    PLC.Constr tag _ -> Right (ActionOther (toInteger tag))
    _ -> Left "the spend redeemer is not a constructor"
  where
    otherGeneration = "the action has the fields of the other deployment generation: this checkpoint's validator does not read it"
    -- the whole bond option: Keep, or Deposit with every signature a (position, bytes) pair
    decodeBond = \case
        PLC.Constr 0 [] -> Right BondKeep
        PLC.Constr 1 [PLC.List signatures] | all isSignature signatures -> Right BondDeposit
        PLC.Constr 1 _ -> Left "the Deposit payload is not a list of (position, signature) pairs"
        _ -> Left "the bond option of the Advance is neither Keep nor Deposit"
    isSignature = \case
        PLC.List [PLC.I _, PLC.B _] -> True
        _ -> False

-- | What a datum of the move shows: not at all, a live datum, or something that is not one.
data Shown = Unavailable | Shown !RecordedDatum | Unreadable !String

shownOf :: TxOut ConwayEra -> Shown
shownOf out = case inlineDatumOf out of
    Nothing -> Unavailable
    Just datum -> case recordedDatumFromData datum of
        Just recorded -> case recordedLive recorded of
            CheckpointLive{} -> Shown recorded
            CheckpointConvicted{} -> Unreadable "the datum of a convicted checkpoint is no live checkpoint"
        Nothing -> Unreadable "the inline datum is not a checkpoint datum"

{- | What the transaction did to the checkpoint, from the complete spend action of the checkpoint input (found in the
transaction's ordered inputs) and the datums on both sides, against the model: an Advance rotates (a later native
sequence, one more epoch, no poison, no top-up mark; the frozen flag kept under @Keep@, cleared under @Deposit@), a
Freeze sets the frozen flag and changes nothing else, and a TopUp sets the top-up mark of an unmarked checkpoint
and changes nothing else. The successor is the output the walk reached, which must be created by this transaction
and hold the active token, and the index the action names, where the wire carries one, must be its index.

A redeemer that is absent or malformed, a datum that is supplied and unreadable or contradicts the model, or a
successor that is not the one named, leaves the move unclassified, with the reason. A datum that is not shown at
all leaves the action to stand alone, and says so: only then, and only for a valid action.
-}
classify :: Generation -> ActiveHolds -> HistoricalTransaction -> (TxIn, TxOut ConwayEra) -> TxIn -> (TransitionKind, TransitionEvidence)
classify generation holds tx (spentIn, spentOut) successorRef = case spendRedeemer of
    Nothing -> (UnclassifiedMove "the spend redeemer of the checkpoint is not shown by the provider", NoRedeemer)
    Just redeemer -> case decodeAction generation redeemer of
        Left malformed -> (UnclassifiedMove malformed, InvalidEvidence)
        Right action -> case successorOut of
            Nothing -> (UnclassifiedMove "the transaction does not create the successor output the history reached, holding the active token", InvalidEvidence)
            Just out -> case namedSuccessor action of
                Just named
                    | named /= toInteger (txIxToInt successorIx) ->
                        (UnclassifiedMove ("the action names output " <> show named <> " as the successor; the checkpoint continues at output " <> show (txIxToInt successorIx)), InvalidEvidence)
                _ -> judge action (shownOf spentOut) (shownOf out)
  where
    TxIn _ successorIx = successorRef
    spendRedeemer = do
        position <- Set.lookupIndex spentIn (historicalTx tx ^. bodyTxL . inputsTxBodyL)
        let Redeemers redeemers = historicalTx tx ^. witsTxL . rdmrsTxWitsL
        (Data redeemer, _) <- Map.lookup (ConwaySpending (AsIx (fromIntegral position))) redeemers
        pure redeemer
    successorOut = snd <$> find (\(ref, out) -> ref == successorRef && holds out) (createdOutputs tx)
    namedSuccessor = \case
        ActionAdvance _ named -> named
        ActionFreeze named -> named
        ActionSuspend named -> Just named
        ActionSettle named -> Just named
        ActionRefuteEarlier named -> Just named
        _ -> Nothing
    kindOf = \case
        ActionAdvance{} -> AdvanceMove
        ActionFreeze{} -> FreezeMove
        ActionTopUp{} -> TopUpMove
        ActionSuspend{} -> SuspendMove
        ActionSettle{} -> SettleMove
        ActionRefuteEarlier{} -> RefuteEarlierMove
        ActionOther constructor -> OtherMove constructor
    judge action before after = case (action, before, after) of
        (ActionOther _, _, _) -> (kindOf action, RedeemerOnly)
        (_, Unreadable why, _) -> (UnclassifiedMove ("the datum before the move: " <> why), InvalidEvidence)
        (_, _, Unreadable why) -> (UnclassifiedMove ("the datum after the move: " <> why), InvalidEvidence)
        (_, Shown old, Shown new) -> case contradiction action old new of
            Just why -> (UnclassifiedMove why, RedeemerAndDatums)
            Nothing -> (kindOf action, RedeemerAndDatums)
        -- the supplied predecessor alone contradicts a Freeze, whether or not the successor datum is available
        (ActionFreeze _, Shown old, _) | lvPoisoned (recordedLive old) -> (UnclassifiedMove "the Freeze is of a poisoned checkpoint: a Freeze needs a clean predecessor", InvalidEvidence)
        _ -> (kindOf action, RedeemerOnly)
    contradiction action oldRecord newRecord = case action of
        ActionAdvance bond _
            | lvSn new <= lvSn old -> Just "the Advance does not move to a later native sequence"
            | lvEpoch new /= lvEpoch old + 1 -> Just "the Advance does not move to the next epoch"
            | lvPoisoned new || lvToppedUp new -> Just "the Advance leaves the poison or the top-up mark set"
            | lvAid new /= lvAid old || lvBornAt new /= lvBornAt old || lvRefundTo new /= lvRefundTo old ->
                Just "the Advance changes the identifier, the birth time or the refund address"
            | not (ordinary newRecord) -> Just "the Advance leaves the checkpoint under a claim or suspended"
            | otherwise -> case (bond, oldRecord) of
                (BondDeposit, CheckpointSuspendedDatum{}) -> Just "the Advance that lifts a suspension deposits a bond: the bond option is Keep"
                (_, CheckpointClaimedDatum _ claim) | claimedNumberOnly, lvSn new /= scSn claim -> Just "the Advance of a claimed checkpoint does not reach the claimed sequence"
                (_, CheckpointSuspendedDatum _ rotation) | lvSn new /= rrSn rotation -> Just "the Advance of a suspended checkpoint does not reach the settled sequence"
                (BondKeep, _) | lvFrozen new /= lvFrozen old -> Just "the Advance under Keep changes the frozen flag"
                (BondDeposit, _) | lvFrozen new -> Just "the Advance under Deposit leaves the checkpoint frozen"
                _ -> Nothing
        ActionFreeze _
            | lvPoisoned old -> Just "the Freeze is of a poisoned checkpoint: a Freeze needs a clean predecessor"
            | lvFrozen old -> Just "the Freeze is of a checkpoint already frozen"
            | not (ordinary oldRecord && ordinary newRecord) -> Just "the Freeze is of a checkpoint under a claim or suspended"
            | new /= frozenOf old -> Just "the Freeze changes more than the frozen flag"
            | otherwise -> Nothing
        ActionTopUp _
            | lvToppedUp old -> Just "the top-up is of a checkpoint already marked"
            | newRecord /= withLive (markedOf old) oldRecord -> Just "the top-up changes more than the top-up mark"
            | otherwise -> Nothing
        ActionSuspend _ -> case (oldRecord, newRecord) of
            (NoRecordDatum _, CheckpointClaimedDatum _ claim)
                | lvFrozen old || lvPoisoned old -> Just "the Suspend is of a frozen or poisoned checkpoint"
                | new /= old -> Just "the Suspend changes the facts of the checkpoint"
                | scSn claim <= lvSn old -> Just "the Suspend claims a sequence that is not later than the checkpoint's"
                | otherwise -> Nothing
            _ -> Just "the Suspend does not leave a claimed checkpoint of an ordinary one"
        ActionSettle _ -> case (oldRecord, newRecord) of
            (CheckpointClaimedDatum _ claim, CheckpointSuspendedDatum _ rotation)
                | new /= old -> Just "the Settle changes the facts of the checkpoint"
                | rotation /= RecordedRotation (scSn claim) (scDigest claim) -> Just "the Settle records another rotation than the claimed one"
                | otherwise -> Nothing
            _ -> Just "the Settle does not leave a suspended checkpoint of a claimed one"
        ActionRefuteEarlier _ -> case oldRecord of
            CheckpointClaimedDatum _ claim
                | lvSn new >= scSn claim -> Just "the refutation by an earlier rotation does not move to a sequence earlier than the claimed one"
                | lvSn new <= lvSn old -> Just "the refutation by an earlier rotation does not move to a later native sequence"
                | lvEpoch new /= lvEpoch old + 1 -> Just "the refutation by an earlier rotation does not move to the next epoch"
                | lvPoisoned new || lvToppedUp new -> Just "the refutation by an earlier rotation leaves the poison or the top-up mark set"
                | lvAid new /= lvAid old || lvBornAt new /= lvBornAt old || lvRefundTo new /= lvRefundTo old ->
                    Just "the refutation by an earlier rotation changes the identifier, the birth time or the refund address"
                | lvFrozen new /= lvFrozen old -> Just "the refutation by an earlier rotation changes the frozen flag"
                | not (ordinary newRecord) -> Just "the refutation by an earlier rotation leaves the checkpoint under a claim or suspended"
                | otherwise -> Nothing
            _ -> Just "the refutation by an earlier rotation is of a checkpoint that records no claim"
        ActionOther _ -> Nothing
      where
        old = recordedLive oldRecord
        new = recordedLive newRecord
        -- where every accepted rotation refutes a claim, the Advance of a claimed checkpoint is held to no number
        claimedNumberOnly = case generation of
            AttestedGeneration AnyAcceptedRotation -> False
            _ -> True
        ordinary = \case
            NoRecordDatum _ -> True
            _ -> False

-- | The record with other live facts: the claim or the settled rotation kept.
withLive :: CheckpointDatumV2 -> RecordedDatum -> RecordedDatum
withLive facts = \case
    NoRecordDatum _ -> NoRecordDatum facts
    CheckpointClaimedDatum _ claim -> CheckpointClaimedDatum facts claim
    CheckpointSuspendedDatum _ rotation -> CheckpointSuspendedDatum facts rotation

-- | Bind replay evidence to the live genesis configuration, checkpoint datum and the transactions that wrote it.
verifyInstalledWriter :: RegistryDeployment -> Session w IO -> TxIn -> Readback -> [ByteString] -> KeyStateView -> IO (Either String ())
verifyInstalledWriter deployment session configuration readback claimed tip = runExceptT $ do
    let ref = readbackCheckpoint readback
        at input = do
            found <- ExceptT (fmap (first unshown) (outputs session (AtTxIn input)))
            case value found of
                [(actual, out)] | actual == input -> pure out
                _ -> throwE "the provider did not return the named live output"
    configured <- at configuration
    unless (matchesJointConfiguration deployment configured) $
        throwE "the on-chain configuration does not bind the supplied protected identity"
    checkpoint <- at ref
    unless (either (const False) (const True) (checkedToken (statePolicyId deployment) (AssetName (SBS.toShort (activeTokenName (scriptsRegistry (deploymentScripts deployment)) (readbackIdentifier readback)))) checkpoint)) $
        throwE "the live checkpoint output does not hold the identifier's registry-bound token"
    unless (checkpoint ^. addrTxOutL == checkpointAddress deployment && (inlineDatumOf checkpoint >>= recordedDatumFromData >>= datumKeyState . V2 . recordedLive) == Just tip) $
        throwE "the replayed writer differs from the installed checkpoint datum"
    installed <- lift (writerOf deployment session (readbackIdentifier readback) ref) >>= either (throwE . renderWriterMissing) pure
    unless (installed == claimed) (throwE "the claimed event bytes differ from the installed writer")
  where
    unshown = \case
        failure@(BackendReadFailure _) -> "the read of the live output failed; " <> readWords failure
        failure -> readWords failure

{- | The signed events that wrote a checkpoint output, oldest first, as the chain carries them: the walk of the
readback, back from the producing transaction to the fold, the successor output carried at every step. The
inception is the evidence of the Issue entry at the output index of the booking the fold consumed, and each rotation
is the evidence of the claim of the advance that made the output: the claim must be an Advance of the checkpoint
validator, naming the output the advance spent, and continue at the output the walk reached; two claims of
different bytes for it are contradictory and refused. Evidence that is not inline, the bytes empty because the event
did not fit, is the opening of the earlier hash proof the transaction spends, which is found through the provider's
history of the proof's own token and must bind its name. A Freeze or a TopUp keeps the key state, so its output is
walked through; a move that is not classified stops the walk, since it cannot be said to carry no event. When the
provider shows no producing transaction, or a transaction does not carry the bytes, the answer names which.
-}
writerOf :: RegistryDeployment -> Session w IO -> ByteString -> TxIn -> IO (Either WriterMissing [ByteString])
writerOf deployment session identifier checkpoint@(TxIn creating _) =
    transactionsOf session AtFoldTransaction activeAsset >>= \case
        Left (link, failure) -> pure (Left (missingFor link failure))
        Right history -> walk history creating checkpoint []
  where
    activeAsset =
        ( statePolicyId deployment
        , AssetName (SBS.toShort (activeTokenName (scriptsRegistry (deploymentScripts deployment)) identifier))
        )
    holdsActive out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) -> (Map.lookup (fst activeAsset) assets >>= Map.lookup (snd activeAsset)) == Just 1
    rawIdentifier = fromMaybe BS.empty (aidDigest identifier)
    isRequestOf (_, out) = maybe False ((== identifier) . requestKey) (registrationOfOutput out)
    walk history txId successor events =
        case find ((== txId) . historicalId) history of
            Nothing -> pure (Left (NoProducingTransaction "the provider shows no transaction of the active token that produced the output"))
            Just tx -> case find isRequestOf (spentOutputs tx) of
                Just (pendingIn, pendingOut) -> case registrationOfOutput pendingOut of
                    Nothing -> pure (Left (WriterHistoryUnfollowed "the request the fold consumed is not a registration"))
                    Just _
                        | not (any (\(ref, out) -> ref == successor && holdsActive out) (createdOutputs tx)) ->
                            pure (Left (WriterHistoryUnfollowed "the fold that consumed the request does not create the checkpoint output the walk reached"))
                    Just _ -> fmap (: events) <$> bookingEvent pendingIn
                Nothing -> case find (holdsActive . snd) (spentOutputs tx) of
                    Just moved@(movedIn@(TxIn previous _), _) ->
                        let moving = T.unpack (renderTransactionId (historicalId tx))
                         in case classify (generationOf deployment) holdsActive tx moved successor of
                                (AdvanceMove, _) -> installing history tx moved successor previous movedIn events
                                -- the earlier rotation that refutes a claim installs its own event: the claimed one was never installed
                                (RefuteEarlierMove, _) -> installing history tx moved successor previous movedIn events
                                (FreezeMove, _) -> walk history previous movedIn events
                                (TopUpMove, _) -> walk history previous movedIn events
                                -- opening a claim and settling it keep the tip: no event is installed or removed
                                (SuspendMove, _) -> walk history previous movedIn events
                                (SettleMove, _) -> walk history previous movedIn events
                                (OtherMove constructor, _) -> pure (Left (WriterHistoryUnfollowed ("transaction " <> moving <> " spends the checkpoint with a redeemer this version does not know (number " <> show constructor <> "), so the move is not classified")))
                                (UnclassifiedMove why, _) -> pure (Left (WriterHistoryUnfollowed ("the move of the checkpoint by transaction " <> moving <> " is not classified: " <> why)))
                    Nothing -> pure (Left (NoProducingTransaction "the transaction spends neither the request nor a checkpoint of the identifier"))
    installing history tx moved successor previous movedIn events =
        rotationBytes tx moved successor >>= \case
            Right bytes -> walk history previous movedIn (bytes : events)
            Left missing -> pure (Left missing)
    bookingEvent pendingIn = do
        let TxIn bookingId ix = pendingIn
        bookingTransaction session bookingId >>= \case
            Left (link, failure) -> pure (Left (missingFor link failure))
            Right bookingTx -> case issueEvidence deployment (historicalTx bookingTx) (fromIntegral (txIxToInt ix)) of
                Just bytes | not (BS.null bytes) -> pure (Right bytes)
                -- an Issue entry that names no bytes relies on an earlier proof; no entry at the index claims nothing
                Just _ -> withSpentOutputs session bookingTx >>= either (\(link, failure) -> pure (Left (missingFor link failure))) openingOf
                Nothing -> pure (Left (WriterEvidenceAbsent "the booking carries no Issue entry at the output index of the request: nothing is claimed, so no earlier proof is relied on"))
    -- the signed bytes of the rotation an advance carries: the evidence of the change attestation's claim that is the Advance
    -- of the checkpoint validator, names the output spent and continues at the output the walk reached
    rotationBytes tx (spentIn, _) (TxIn _ successorIx) = case claimsOf tx of
        Nothing -> pure (Left (WriterEvidenceAbsent "the advance does not carry a change attestation of this registry"))
        Just claims -> do
            let OutputReference spentId spentIndex = outputReferenceOf spentIn
                checkpointPolicy = scriptHashBytes (artifactScriptHash (scriptsCheckpoint (deploymentScripts deployment)))
                named =
                    [ evidence
                    | PLC.Constr 0 [PLC.Constr 0 [PLC.Constr 0 [PLC.I action, PLC.B policy, PLC.Constr 0 [PLC.Constr 0 [PLC.B txid, PLC.I index]]], PLC.Constr 0 (PLC.B raw : _)], PLC.I continues] <- mapMaybe entryOf claims
                    , action == 1
                    , policy == checkpointPolicy
                    , txid == spentId
                    , index == spentIndex
                    , continues == toInteger (txIxToInt successorIx)
                    , let evidence = raw
                    ]
            case nubBytes named of
                [] -> pure (Left (WriterEvidenceAbsent "no claim of the advance is an Advance of the checkpoint validator that names the output spent and continues at the checkpoint's output"))
                [bytes] | not (BS.null bytes) -> pure (Right bytes)
                [_] -> either (Left . stopMissing) Right <$> proofOpeningOf tx
                _ -> pure (Left (WriterHistoryUnfollowed "the advance carries contradictory claims for the checkpoint's output"))
    -- The protected issuance wraps each continued claim with its outgoing
    -- receipts. Only the format of this authenticated deployment is eligible.
    entryOf raw = case (registryMaxEquivocators (deploymentTerms deployment), raw) of
        (Nothing, entry@(PLC.Constr 0 [_, PLC.I _])) -> Just entry
        (Just _, PLC.Constr 0 [entry@(PLC.Constr 0 [_, PLC.I _]), PLC.List receipts])
            | all indexedSignature receipts -> Just entry
        _ -> Nothing
    indexedSignature (PLC.List [PLC.I index, PLC.B sig]) = index >= 0 && BS.length sig == 64
    indexedSignature _ = False
    claimsOf tx = do
        policies <- deploymentPolicies deployment
        let Redeemers redeemers = historicalTx tx ^. witsTxL . rdmrsTxWitsL
            MultiAsset minted = historicalTx tx ^. bodyTxL . mintTxBodyL
        position <- Map.lookupIndex (PolicyID (artifactScriptHash (attestationChange policies))) minted
        (Data (PLC.Constr 0 [PLC.List claims]), _) <- Map.lookup (ConwayMinting (AsIx (fromIntegral position))) redeemers
        pure claims
    nubBytes = foldr (\x seen -> if x `elem` seen then seen else x : seen) []
    openingOf tx = either (Left . stopMissing) Right <$> proofOpeningOf tx
    stopMissing = \case
        ProofDown why -> WriterProviderDown (WriterEvidenceAbsent why)
        ProofAbsent why -> WriterEvidenceAbsent why
    hashProofPolicy = PolicyID (artifactScriptHash (observerHashProof (scriptsObservers (deploymentScripts deployment))))
    -- the opening of the hash proof a transaction explicitly relies on: of the proof outputs it spends, the one whose own
    -- history shows the transaction that made that exact output, issuing the token positively, under an opening that
    -- binds the token's name and the checkpoint's identifier. A name that matches elsewhere in the history is no evidence.
    proofOpeningOf tx = case [(ref, name) | (ref, out) <- spentOutputs tx, name <- proofNames out] of
        [] -> pure (Left (ProofAbsent "the evidence is not inline and the transaction spends no hash proof"))
        spentProofs -> do
            found <- mapM (uncurry consumed) spentProofs
            pure $ case rights found of
                [bytes] -> Right bytes
                -- no history opened the event: when a history that could hold the opening could not be read the provider is what is said to be down, whatever the histories that were read
                -- showed; an answered history that cannot serve this identifier does not turn an outage into an absence
                [] | stops <- lefts found, any isDown stops -> Left (ProofDown (unwords (nubBytesText (map stopText stops))))
                [] -> Left (ProofAbsent (unwords (nubBytesText (map stopText (lefts found)))))
                _ -> Left (ProofAbsent "more than one hash proof the transaction spends opens an event of this identifier")
    -- the lineage of the consumed proof output: through every transfer, each of which spends the output that held the
    -- token and creates the next, back to the transaction that issued the token, +1 under the hash-proof policy. There
    -- is no limit on the transfers: the walk ends in the issuance, in a refusal of a repeated output reference as a
    -- cycle, or in a refusal of a history that does not show the transaction that made the output reached.
    consumed proofIn name =
        transactionsOf session AtBookingEvidence (hashProofPolicy, name) >>= \case
            Left (link, failure) ->
                let why = lineageRefusal proofIn ("the hash proof's history is not shown, so the lineage is incomplete: " <> renderLinkTrouble link failure)
                 in pure . Left $ case failure of
                        ProviderUnreachable{} -> ProofDown why
                        _ -> ProofAbsent why
            Right history -> pure (first ProofAbsent (lineage history name [] proofIn))
    -- every refusal of the lineage names the live checkpoint the walk serves and the last output reference it reached
    lineageRefusal reached why = "the proof lineage of checkpoint " <> spelledOutput checkpoint <> " stops at the output " <> spelledOutput reached <> ": " <> why
    lineage history name visited proofIn@(TxIn proofTx _)
        | proofIn `elem` visited = Left (lineageRefusal proofIn "the lineage meets this output reference a second time, a cycle.")
        | otherwise = case find ((== proofTx) . historicalId) history of
            Nothing -> Left (lineageRefusal proofIn "the history of the proof's token does not show the transaction that made this output, so the history is incomplete.")
            Just maker
                | not (any ((== proofIn) . fst) (createdOutputs maker)) ->
                    Left (lineageRefusal proofIn "the transaction in the history of the proof's token does not create this output.")
                | issuesToken maker name -> first (lineageRefusal proofIn) (openingIn maker name)
                | otherwise -> case [ref | (ref, out) <- spentOutputs maker, name `elem` proofNames out] of
                    [previous] -> lineage history name (proofIn : visited) previous
                    [] -> Left (lineageRefusal proofIn "the proof token reached this output without a valid issuance: the transaction that made it neither issues the token nor spends an output that holds it.")
                    _ -> Left (lineageRefusal proofIn "the transaction that made this output spends more than one output that holds the token: its lineage is ambiguous.")
    issuesToken tx name =
        let MultiAsset minted = historicalTx tx ^. bodyTxL . mintTxBodyL
         in isJust (Map.lookup hashProofPolicy minted >>= Map.lookup name)
    proofNames out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) ->
            [ name
            | (policy, tokens) <- Map.toList assets
            , policy == hashProofPolicy
            , name <- Map.keys tokens
            ]
    -- the opening of a transaction that issues the proof's token positively: the bytes bind the token's name and the identifier
    openingIn tx name@(AssetName shortName) =
        let Redeemers redeemers = historicalTx tx ^. witsTxL . rdmrsTxWitsL
            MultiAsset minted = historicalTx tx ^. bodyTxL . mintTxBodyL
         in case Map.lookupIndex hashProofPolicy minted of
                Nothing -> Left "the transaction that made the proof output mints no hash proof."
                Just position
                    | (Map.lookup hashProofPolicy minted >>= Map.lookup name) /= Just 1 -> Left "the transaction that made the proof output does not issue its token: the quantity is not +1."
                    | otherwise -> case Map.lookup (ConwayMinting (AsIx (fromIntegral position))) redeemers of
                        Just (Data (PLC.Constr 0 (PLC.B bytes : PLC.B openedFor : claimed)), _)
                            | not (premintShape claimed) -> Left "the opening of the proof has fields beyond the claimed chunk values."
                            | openedFor /= rawIdentifier -> Left "the opening of the proof is of another identifier."
                            | proofTokenName bytes openedFor /= SBS.fromShort shortName -> Left "the opening of the proof does not bind the proof's name."
                            | otherwise -> Right bytes
                        _ -> Left "the transaction that made the proof output carries no opening of the event and the identifier."
    -- the third field of the premint redeemer holds the claimed chunk values, empty for an event of one chunk; a premint of an earlier generation has two fields
    premintShape = \case
        [] -> True
        [PLC.List _] -> True
        _ -> False
    nubBytesText = foldr (\x seen -> if x `elem` seen then seen else x : seen) []

-- | Why no opening was found in the history of a proof the booking spends: the provider could not give the history, or the history does not show an opening.
data ProofStop = ProofDown String | ProofAbsent String

isDown :: ProofStop -> Bool
isDown = \case
    ProofDown _ -> True
    ProofAbsent _ -> False

stopText :: ProofStop -> String
stopText = \case
    ProofDown why -> why
    ProofAbsent why -> why

-- | The answer of the writer for a link that could not be followed: an outage of the provider is said as such; every other trouble is a transaction the provider does not show.
missingFor :: Link -> LinkFailure -> WriterMissing
missingFor link failure = case failure of
    ProviderUnreachable{} -> WriterProviderDown (NoProducingTransaction (renderLinkTrouble link failure))
    _ -> NoProducingTransaction (renderLinkTrouble link failure)

renderLinkTrouble :: Link -> LinkFailure -> String
renderLinkTrouble link = \case
    NotShown at -> "the provider does not show the " <> renderLink at
    ProviderRefused at why -> "the provider refused the read of the " <> renderLink at <> ": " <> why
    ProviderUnreachable at why -> "the read of the " <> renderLink at <> " failed: " <> why
    other -> "the read of the " <> renderLink link <> " failed: " <> show other

-- | The datum with the frozen flag set, and with the top-up mark set: what a Freeze and a TopUp leave of a live datum.
frozenOf, markedOf :: CheckpointDatumV2 -> CheckpointDatumV2
frozenOf = \case
    live@CheckpointLive{} -> live{lvFrozen = True}
    other -> other
markedOf = \case
    live@CheckpointLive{} -> live{lvToppedUp = True}
    other -> other
