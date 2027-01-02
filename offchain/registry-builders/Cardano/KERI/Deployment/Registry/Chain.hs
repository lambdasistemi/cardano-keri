{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Chain
Description : What booking and folding read of the chain, and how they refuse

A registry is deployed by @ckeri registry deploy@, a registration is booked by
@ckeri registry register@ and later folded by @ckeri registry fold@. All three
reach the chain only through a 'RegistryRuntime': the outputs at an address, the
outputs under some references, whether a reward credential is registered, the
tip and the time of a slot, and the means to evaluate, sign, submit and observe
a transaction. Nothing here opens a follower store or a manifest of the first
deployment.

Every refusal says where it was made: by the command before any transaction, by
the node's evaluation of a transaction, or by the ledger.
-}
module Cardano.KERI.Deployment.Registry.Chain (
    -- * The chain
    RegistryRuntime (..),
    WriteStopped (..),
    ValidityEnd (..),
    BodyWindow (..),
    TimeReached (..),
    Rebuilt (..),

    -- * The registry
    Loaded (..),
    deriveDeployment,
    deriveRecordedDeployment,
    loadDeployment,
    generationBlueprint,
    termsOfIdentity,
    feeOf,
    exportKey,
    txInOfReference,
    renderTxIn,

    -- * Time
    Observation (..),
    bookingWindow,
    returnWindow,

    -- * Refusals
    Boundary (..),
    renderBoundary,
    Refusal (..),
    SubmitError (..),
    BudgetOver (..),
    DenominatorNote (..),
    budgetDimensions,
    renderBudgetOver,
    submitBoundary,
    bookingDenominatorLimit,
    rotationDenominatorLimit,
    explainBudget,
    Attempt (..),
    AttemptStatus (..),
    failureOfAttempt,
    nodeFailure,

    -- * Reading the node
    tryNode,
    NodeConnectionEnded (..),
    whileConnected,

    -- * Transactions
    transactBudgeted,
    transactMeasured,
    transactPlain,
    transactBuilt,

    -- * Declared units
    withMargin,
    declareUnits,
    UnderDeclared (..),
    underDeclared,
    underDeclaredIn,
    declaredUnitsOf,
    renderUnderDeclared,
    describePurposesDiffer,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.Datum (QualifiedIdentity (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..), releaseClaimTerms)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.RefusalAt (purposeName, renderEvaluationFailure)
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    DepositFloor (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (matchesJointConfiguration)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Budgets, BuiltTransaction, FundingRules, Payer (..), RegistryDeployment (..), RegistryReferences (..), RegistryTransactionError, ValidityPlan (..), scriptOfProgram)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..), blueprintIsAttested, refutationRule)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, referenceScriptTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose)
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Concurrent.Async (race)
import Control.Exception (Exception (..), SomeAsyncException, SomeException, fromException, throwIO, try)
import Control.Monad (forM_, unless, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.Functor ((<&>))
import Data.List (find, intercalate)
import Data.List.NonEmpty (NonEmpty, nonEmpty)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import Data.Maybe.Strict (StrictMaybe (SJust))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import GHC.Conc (STM, atomically, retry)
import Lens.Micro ((^.))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)

-- | How booking and folding reach the chain.
data RegistryRuntime = RegistryRuntime
    { rtNetwork :: !Network
    , rtUtxosAt :: Addr -> IO [(TxIn, TxOut ConwayEra)]
    -- ^ the outputs the node holds at an address now
    , rtOutputs :: Set TxIn -> IO (Map TxIn (TxOut ConwayEra))
    -- ^ the outputs the node holds unspent under these references
    , rtTransactions :: !(TransactionRuntime IO)
    , rtObserve :: IO Observation
    -- ^ the tip, the clock and the forecast horizon, each read once, for one decision
    , rtNowMs :: IO Integer
    -- ^ the machine's clock now, in POSIX milliseconds (time left, as a transaction is about to leave)
    , rtValidityEnd :: IO ValidityEnd
    -- ^ the upper slot a transaction built now carries, read once for each build
    , rtBodyLife :: IO (Maybe Integer)
    -- ^ how long, in milliseconds, a body built now can still be put on the chain; absent when bodies carry no end or no window is usable
    , rtFunding :: !FundingRules
    -- ^ how the seed, the funding and the collateral are chosen: Singular's, handed in by the caller that depends on it
    , rtProviderOutage :: SomeException -> Maybe String
    {- ^ whether the failure of a call of this runtime is the provider being unreachable, or failing at its backend, and the words that say it: the cause that is told apart from the
    rest, because it is the provider that cannot be used and not the command that is refused
    -}
    , rtStaged :: !Bool
    -- ^ whether the run builds every transaction before any is sent, as a run that signs from a vault or writes a bundle does, so none has settled
    , rtSettle :: !(Text -> ConwayTx -> IO ConwayTx)
    {- ^ the way a built transaction leaves a deployment: the journal step it is named for and the transaction, answered with the transaction as it
    left (signed, or unsigned when a staged run keeps it for an external signer). Singular's write path: it signs, journals, hands over and confirms (or stages),
    and a failure it names is its own, not a step's.
    -}
    , rtRebuilt :: !(Rebuilt -> IO ())
    -- ^ told of each rebuild of a body whose validity window closed, as the rebuilt body is about to be handed over (see "Cardano.KERI.Deployment.Registry.Rebuild"); a runtime that reports nothing ignores it
    , rtWindowWithin :: Integer -> IO (Maybe BodyWindow)
    -- ^ the window of a transaction built now that is at most this many milliseconds wide
    , rtReached :: Integer -> IO TimeReached
    -- ^ whether the tip has reached this POSIX time in milliseconds, and the first slot at or after it
    }

-- | One rebuild: a body whose validity window closed with nothing of it on the chain, and the body built again from the tip that replaces it.
data Rebuilt = Rebuilt
    { rebuiltStep :: !Text
    -- ^ the step of the command the body belongs to
    , rebuiltCount :: !Int
    -- ^ how many times this body was rebuilt, this one included (one or two)
    , rebuiltExpired :: !TxId
    -- ^ the body whose window closed
    , rebuiltSent :: !TxId
    -- ^ the body handed in its place
    , rebuiltClosedAtMs :: !(Maybe Integer)
    -- ^ the time the window was seen to close, in POSIX milliseconds
    , rebuiltExpiredBefore :: !(Maybe Integer)
    -- ^ the slot the expired body was valid before (the exclusive upper bound of its window)
    , rebuiltSentBefore :: !(Maybe Integer)
    -- ^ the slot the rebuilt body is valid before
    , rebuiltFailed :: !Bool
    -- ^ whether the body handed in its place then failed; the runtime is told of the rebuild once more when it does
    }
    deriving stock (Eq, Show)

{- | The validity end of a transaction about to be built.

@EndNotSet@: the runtime asks for none (the node settles by what it observes). @EndAt@: the finite, exclusive
upper slot. @NoUsableWindow@: the interval from the tip is too short, so nothing is built.
-}
data ValidityEnd = EndNotSet | EndAt !SlotNo | NoUsableWindow
    deriving stock (Eq, Show)

-- | The validity of a transaction whose datum says when it ends.
data BodyWindow = BodyWindow
    { windowFirst :: !SlotNo
    , windowEnd :: !SlotNo
    -- ^ the exclusive upper slot
    , windowEndMs :: !Integer
    -- ^ the POSIX time of that slot, in milliseconds
    }
    deriving stock (Eq, Show)

-- | Whether the tip has reached a time.
data TimeReached
    = -- | it has: the first slot at or after the time
      ReachedFrom !SlotNo
    | -- | it has not: the time of the tip, POSIX milliseconds
      NotReached {tipMs :: !Integer}
    deriving stock (Eq, Show)

-- | A registry the files name, with what its transactions read by reference.
data Loaded = Loaded
    { loadedDeployment :: !RegistryDeployment
    , loadedReferences :: !RegistryReferences
    , loadedFoldReferences :: ![(TxIn, TxOut ConwayEra)]
    -- ^ what a fold reads by reference besides the registry's own scripts: the hash-proof policy
    , loadedPolicyReferences :: !(Maybe ((TxIn, TxOut ConwayEra), (TxIn, TxOut ConwayEra)))
    -- ^ the fact policy and the change policy, published, of a registry of the attested generation
    , loadedClaimReference :: !(Maybe (TxIn, TxOut ConwayEra))
    -- ^ the claim policy, published, which a claim reads by reference
    }

-- | Where a refusal was made.
data Boundary
    = -- | by the command, before any transaction
      Command
    | -- | by the node's evaluation of a transaction, before it is submitted
      NodeEvaluation
    | -- | not a refusal: the transaction may or may not have landed
      Unsettled
    deriving stock (Eq, Show)

renderBoundary :: Boundary -> String
renderBoundary = \case
    Command -> "the command, before any transaction"
    NodeEvaluation -> "the node's evaluation of the transaction"
    Unsettled -> "no one: the transaction may or may not have landed"

-- | What the command refuses, by name, before any transaction.
data Refusal
    = DeploymentDisagrees !String
    | ReferenceOutputsMissing ![TxIn]
    | IneligibleInception !String
    | AlreadyRegistered !ByteString
    | -- | the deposit asked is below the registry's floor: the deposit and the parts of the floor
      BookingDepositBelowFloor !Integer !DepositFloor
    | BookingWidthBelowSlotLength !Integer !Integer
    | -- | the node's forecast shows no slot to book in: the clock read
      NoBookingIntervalYet !Integer
    | -- | the clock reads the deadline as passed and the chain's tip does not: the clock, the deadline and the instant the tip's slot starts
      TimeEvidenceConflicts !Integer !Integer !Integer
    | -- | neither the chain nor the clock has reached the deadline: the deadline, the instant the tip's slot starts and the clock read
      DeadlineNotReached !Integer !Integer !Integer
    | -- | the deadline is reached and the node's forecast shows no slot after the tip to return in: the instant the tip's slot starts
      NoReturnSlotYet !Integer
    | -- | the request's refund address is not an address of this network
      RequestRefundUnreadable !TxIn
    | RequestUnavailable !TxIn
    | RequestIsNotARegistration !TxIn
    | RequestHasNoApproval !TxIn
    | RequestIsForAnotherRegistry !TxIn
    deriving stock (Eq, Show)

-- | Why a transaction did not land.
data SubmitError
    = BuildRefused !RegistryTransactionError
    | EvaluationFailed !String
    | PurposesDiffer !String
    | {- | the units the transaction would declare are over a limit of the transaction, in which dimension, and when its threshold spells a
      denominator longer than the limit stated for its operation, what the threshold spells
      -}
      BudgetExceeded !BudgetOver !(Maybe DenominatorNote)
    | {- | the transaction at the units it declares was evaluated before it was signed for submission, and a purpose needs more than it
      declares for it: each such purpose, what it needs and what it declares
      -}
      UnitsUnderDeclared !(NonEmpty (UnderDeclared String))
    | SigningRefused !String
    | -- | signed, and the command knows it was never handed to the node
      NotHandedOver !TxId !String
    | -- | the node accepted it and this command saw it settle; the command was cut short after that
      SettledReportInterrupted !ConwayTx !String
    | NodeFailed !String
    | -- | the provider could not be reached, or failed at its backend, on a call that read it
      NodeDown !String
    deriving stock (Eq, Show)

-- | What the command knows of a transaction it signed, as it happens: its id, and how far it got.
data Attempt = Attempt
    { attemptId :: !TxId
    , attemptStatus :: !AttemptStatus
    }
    deriving stock (Eq, Show)

data AttemptStatus
    = -- | signed, about to be handed to the node: the handoff did not begin
      NotHandedToNode
    | {- | the node accepted it and this command saw it settle: the transaction itself, from which its
      receipt (id, outputs, fee) is read
      -}
      SettledOnChain !ConwayTx
    deriving stock (Eq, Show)

{- | A failure that reached the command anywhere after a transaction was signed, said in the terms
of how far that transaction got. Without a signed transaction it is a failed read.
-}
failureOfAttempt :: RegistryRuntime -> Maybe Attempt -> SomeException -> SubmitError
failureOfAttempt rt attempt failure = case attempt of
    Nothing -> nodeFailure rt failure
    Just (Attempt txId status) -> case status of
        NotHandedToNode -> NotHandedOver txId (displayException failure)
        SettledOnChain settled -> SettledReportInterrupted settled (displayException failure)

submitBoundary :: SubmitError -> Boundary
submitBoundary = \case
    BuildRefused _ -> Command
    SigningRefused _ -> Command
    EvaluationFailed _ -> NodeEvaluation
    PurposesDiffer _ -> NodeEvaluation
    BudgetExceeded _ _ -> NodeEvaluation
    UnitsUnderDeclared _ -> NodeEvaluation
    NotHandedOver _ _ -> Unsettled
    SettledReportInterrupted _ _ -> Unsettled
    NodeFailed _ -> Unsettled
    NodeDown _ -> Unsettled

-- | The terms the identity carries.
termsOfIdentity :: ReleaseIdentity -> RegistryTerms
termsOfIdentity identity =
    RegistryTerms
        { registryCheckpointTerms =
            CheckpointTerms
                { termsNetwork = riNetwork identity
                , termsDeposit = riDeposit identity
                , termsFreezeBond = riFreezeBond identity
                , termsPremium = riPremium identity
                , -- an identity without claim terms names a checkpoint this release does not derive, and is refused for it
                  termsClaim = fromMaybe releaseClaimTerms (riClaimTerms identity)
                }
        , registryParameters = riApplicationParameters identity
        , registryMinimumAda = riMinimumAda identity
        , registryMaxEquivocators = riMaxEquivocators identity
        , registryTerminationCarrier = riTerminationCarrier identity
        }

{- | The deployment an identity names, derived from the blueprint that carries the change policy. The
checkpoint validator the identity names is the check that the blueprint is the identity's.
-}
deriveDeployment :: Blueprint -> ReleaseIdentity -> Either Refusal RegistryDeployment
deriveDeployment blueprint identity = do
    (scripts, policies) <-
        first (DeploymentDisagrees . ("the scripts cannot be derived from the identity: " <>)) $
            (\attested -> (attestedScripts attested, Just (attestedPolicies attested))) <$> deriveAttestedRegistryScripts terms (riSeed identity) blueprint
    let release = riRelease identity
        application = scriptHashBytes (artifactScriptHash (scriptsApplication scripts))
        disagreements =
            [ name
            | (name, derived, named) <-
                [ ("application-policy", application, rlApplicationPolicy release)
                , ("application-credential", application, rlApplicationCredential release)
                , ("state-program", scriptsStateHash scripts, rlStateProgram release)
                , ("state-policy", scriptsStateHash scripts, rlStatePolicy release)
                , ("checkpoint-validator", scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts)), riCheckpointValidator identity)
                ]
            , derived /= named
            ]
    unless (null disagreements) $
        Left
            ( DeploymentDisagrees
                ( "the blueprint derives other scripts than the identity names: "
                    <> unwords disagreements
                    <> [c | "checkpoint-validator" `elem` disagreements, c <- "; the identity may be of the other generation: select the blueprint of its generation with --blueprint"]
                )
            )
    either (Left . DeploymentDisagrees) (Right . RegistryDeployment (if riNetwork identity == 0 then Testnet else Mainnet) terms scripts policies) (refutationRule blueprint)
  where
    terms = termsOfIdentity identity

{- | The blueprint of the generation a reference record names, among the blueprints given: the record names the
attestation policies of the attested generation, and none for the deployed one, and the blueprint is of the same
generation when it carries or lacks the change policy accordingly. The record decides; nothing is tried. Nothing
when none of the blueprints is of the record's generation: the deployment is then loaded over the first one and
refused there, naming the generation.
-}
generationBlueprint :: ReferenceRecord -> [Blueprint] -> Maybe Blueprint
generationBlueprint record = find (\blueprint -> blueprintIsAttested blueprint == recordIsAttested)
  where
    recordIsAttested = isJust (recordFactPolicy record) || isJust (recordChangePolicy record)

{- | The deployment an identity names, derived from the blueprint, and agreed with the reference record: the record
names the attestation policies the blueprint derives, or none, as the blueprint is of the attested generation or not.
-}
deriveRecordedDeployment :: Blueprint -> ReleaseIdentity -> ReferenceRecord -> Either Refusal RegistryDeployment
deriveRecordedDeployment blueprint identity record =
    deriveDeployment blueprint identity >>= \deployment -> deployment <$ checkRecordGeneration deployment record

loadDeployment ::
    RegistryRuntime ->
    Blueprint ->
    ReleaseIdentity ->
    ReferenceRecord ->
    IO (Either Refusal Loaded)
loadDeployment rt blueprint identity record =
    case deriveRecordedDeployment blueprint identity record of
        Left refusal -> pure (Left refusal)
        Right deployment -> do
            let policies = [txInOfReference (scriptOutput reference) | Just reference <- [recordFactPolicy record, recordChangePolicy record]]
                claimed = [txInOfReference (scriptOutput reference) | Just reference <- [recordClaimPolicy record]]
                named =
                    [ txInOfReference (scriptOutput (recordApplication record))
                    , txInOfReference (scriptOutput (recordState record))
                    , txInOfReference (recordConfiguration record)
                    , txInOfReference (scriptOutput (recordAttestation record))
                    , txInOfReference (scriptOutput (recordHashProof record))
                    ]
                        <> policies
                        <> claimed
            found <- rtOutputs rt (Set.fromList named)
            let missing = [ref | ref <- named, not (Map.member ref found)]
                pick ref = (,) ref <$> Map.lookup ref found
            pure $ case traverse pick named of
                Just (application : state : configuration : attestation : hashProof : fetched)
                    | Just _ <- riMaxEquivocators identity
                    , not (matchesJointConfiguration deployment (snd configuration)) ->
                        Left (DeploymentDisagrees "the authenticated genesis configuration differs from the joint-witness release identity")
                    | null missing
                    , Just reason <- unusablePolicyReference deployment (take (length policies) fetched) (drop (length policies) fetched) ->
                        Left (DeploymentDisagrees reason)
                    | null missing ->
                        Right
                            Loaded
                                { loadedDeployment = deployment
                                , loadedReferences =
                                    RegistryReferences
                                        { referenceApplication = application
                                        , referenceState = state
                                        , referenceConfiguration = configuration
                                        , referenceAttestation = attestation
                                        , referenceHashProof = hashProof
                                        }
                                , loadedFoldReferences = [hashProof]
                                , loadedPolicyReferences = case take (length policies) fetched of
                                    [fact, change] -> Just (fact, change)
                                    _ -> Nothing
                                , loadedClaimReference = case drop (length policies) fetched of
                                    [claim] -> Just claim
                                    _ -> Nothing
                                }
                _ -> Left (ReferenceOutputsMissing missing)

{- | Why a fetched policy output is not the one the record claims, if it is not: the output at the fact
reference carries the fact policy's reference script, and the output at the change reference the change
policy's, as the derivation gives them. The hashes written in the record are not enough: they can sit beside
a reference to an output without that script, or with the other policy's.
-}
unusablePolicyReference :: RegistryDeployment -> [(TxIn, TxOut ConwayEra)] -> [(TxIn, TxOut ConwayEra)] -> Maybe String
unusablePolicyReference deployment published claimed =
    listToMaybe $
        case (deploymentPolicies deployment, published) of
            (Just policies, [(_, fact), (_, change)]) ->
                [ "the output at the " <> name <> " policy reference does not carry the " <> name <> " policy's reference script"
                | (name, artifact, out) <- [("fact", attestationFact policies, fact), ("change", attestationChange policies, change)]
                , (out ^. referenceScriptTxOutL) /= SJust (scriptOfProgram (artifactProgram artifact))
                ]
            _ -> []
            <> [ "the output at the claim policy reference does not carry the claim policy's reference script"
               | [(_, out)] <- [claimed]
               , (out ^. referenceScriptTxOutL) /= SJust (scriptOfProgram (artifactProgram (scriptsClaim (deploymentScripts deployment))))
               ]

{- | The record names the attestation policies of a registry of the attested generation, and
those of the blueprint's derivation, and none for the deployed generation: a record of the one is
not a record of the other.
-}
checkRecordGeneration :: RegistryDeployment -> ReferenceRecord -> Either Refusal ()
checkRecordGeneration deployment record =
    checkCertificate >> checkClaimPolicy >> case (deploymentPolicies deployment, recordFactPolicy record, recordChangePolicy record) of
        (Nothing, Nothing, Nothing) -> Right ()
        (Just policies, Just fact, Just change)
            | scriptHash fact == hashOf (attestationFact policies) && scriptHash change == hashOf (attestationChange policies) -> Right ()
            | otherwise -> Left (DeploymentDisagrees "the record names other attestation policies than the blueprint derives")
        (Nothing, _, _) -> Left (DeploymentDisagrees "the record names attestation policies, and the blueprint is of the deployed generation")
        (Just _, _, _) -> Left (DeploymentDisagrees "the blueprint is of the attested generation, and the record names no attestation policies")
  where
    hashOf = scriptHashBytes . artifactScriptHash
    -- the record names the claim policy the checkpoint validator is applied to
    checkClaimPolicy = case recordClaimPolicy record of
        Just reference
            | scriptHash reference == hashOf (scriptsClaim (deploymentScripts deployment)) -> Right ()
            | otherwise -> Left (DeploymentDisagrees "the record names another claim policy than the blueprint derives")
        Nothing -> Left (DeploymentDisagrees "the record names no claim policy")
    -- the record names the chunk-certificate policy the blueprint derives, or none when it derives none
    checkCertificate = case (observerChunkCertificate (scriptsObservers (deploymentScripts deployment)), recordChunkCertificate record) of
        (Nothing, Nothing) -> Right ()
        (Just artifact, Just reference)
            | scriptHash reference == hashOf artifact -> Right ()
            | otherwise -> Left (DeploymentDisagrees "the record names another chunk-certificate policy than the blueprint derives")
        (Just _, Nothing) -> Left (DeploymentDisagrees "the blueprint derives a chunk-certificate policy, and the record names none")
        (Nothing, Just _) -> Left (DeploymentDisagrees "the record names a chunk-certificate policy, and the blueprint derives none")

-- | An output as a person writes it: the transaction and the index.
renderTxIn :: TxIn -> String
renderTxIn (TxIn txId (TxIx index)) = T.unpack (renderTransactionId txId) <> "#" <> show index

-- | The input an output reference of a record names.
txInOfReference :: OutputReference -> TxIn
txInOfReference (OutputReference transaction index) =
    TxIn
        (TxId (unsafeMakeSafeHash (fromMaybe (error "txInOfReference: not a transaction id") (hashFromBytes transaction))))
        (TxIx (fromInteger index))

-- ---------------------------------------------------------------------
-- Time
-- ---------------------------------------------------------------------

{- | What one decision is made from: the tip's slot and when it starts, how long a slot
lasts, one reading of the machine's clock and the last slot the node can convert now. A
decision reads the tip, the clock and the horizon once, here; every instant it needs is
worked out from these.
-}
data Observation = Observation
    { obsTipSlot :: !SlotNo
    , obsTipStartMs :: !Integer
    , obsSlotLengthMs :: !Integer
    , obsClockMs :: !Integer
    , obsHorizonSlot :: !SlotNo
    }
    deriving stock (Eq, Show)

{- | The interval of a booking: from the tip's slot, as many whole slots as fit in the
width and in the node's horizon. Nothing when not one slot does.
-}
bookingWindow :: Observation -> Integer -> Maybe ValidityPlan
bookingWindow obs width
    | slotLength <= 0 || slots < 1 = Nothing
    | otherwise =
        Just
            ValidityPlan
                { lowerSlot = tip
                , upperSlot = tip + fromInteger slots
                , lowerPosixMs = obsTipStartMs obs
                , upperPosixMs = obsTipStartMs obs + slots * slotLength
                }
  where
    tip = obsTipSlot obs
    slotLength = obsSlotLengthMs obs
    slots = min (width `div` slotLength) (toInteger (unSlotNo (obsHorizonSlot obs)) - toInteger (unSlotNo tip))

{- | The interval of a return, decided from one observation, or the row that refuses it.
The interval starts at the slot the tip is in, and only the chain can say the deadline is
reached (that slot starts at or after it); the clock alone cannot, and where it reads the
deadline as passed and the tip does not, that is a conflict, named and not decided.
-}
returnWindow :: Observation -> Integer -> Integer -> Either Refusal ValidityPlan
returnWindow obs width deadline
    | tipStart < deadline =
        Left
            ( if clock >= deadline
                then TimeEvidenceConflicts clock deadline tipStart
                else DeadlineNotReached deadline tipStart clock
            )
    | slotLength <= 0 || width < slotLength = Left (BookingWidthBelowSlotLength width slotLength)
    | slots < 1 = Left (NoReturnSlotYet tipStart)
    | otherwise =
        Right
            ValidityPlan
                { lowerSlot = tip
                , upperSlot = tip + fromInteger slots
                , lowerPosixMs = tipStart
                , upperPosixMs = tipStart + slots * slotLength
                }
  where
    tip = obsTipSlot obs
    tipStart = obsTipStartMs obs
    clock = obsClockMs obs
    slotLength = obsSlotLengthMs obs
    slots = min (width `div` slotLength) (toInteger (unSlotNo (obsHorizonSlot obs)) - toInteger (unSlotNo tip))

-- ---------------------------------------------------------------------
-- Transactions
-- ---------------------------------------------------------------------

type Step a = ExceptT SubmitError IO a

node :: RegistryRuntime -> IO a -> Step a
node rt action = ExceptT (tryNode action <&> first (nodeFailure rt))

-- | A failed call of the node, as the failure of a step: the provider that could not be used is told apart from every other failure of the call.
nodeFailure :: RegistryRuntime -> SomeException -> SubmitError
nodeFailure rt failure = maybe (NodeFailed (displayException failure)) NodeDown (rtProviderOutage rt failure)

{- | Run a call of the node and give its failure as a value: a connection that ended, a query
that timed out, a refusal. A cancellation (the process being interrupted, a thread killed) is
not a failed call and passes through.
-}
tryNode :: IO a -> IO (Either SomeException a)
tryNode action =
    try action >>= \case
        Left failure
            | Just (cancellation :: SomeAsyncException) <- fromException failure -> throwIO cancellation
            | Just (WriteStopped stopped) <- fromException failure -> throwIO stopped
        outcome -> pure outcome

{- | A stop that belongs to the write path of the command and not to a call of the node: whatever ends the run there, with its own outcome
class and its own report, passes every handler here untouched and surfaces as itself.
-}
newtype WriteStopped = WriteStopped SomeException

instance Show WriteStopped where
    show (WriteStopped stopped) = show stopped

instance Exception WriteStopped

-- | A call of the node over a connection that ended.
newtype NodeConnectionEnded = NodeConnectionEnded
    { endedBecause :: String
    }

instance Show NodeConnectionEnded where
    show ended = "the node connection ended: " <> endedBecause ended

instance Exception NodeConnectionEnded

-- | Leave a transaction through the write path of the command.
settle :: RegistryRuntime -> (Attempt -> IO ()) -> ConwayTx -> Step ConwayTx
settle rt onAttempt tx = do
    -- the write path of the command signs, journals, hands over and confirms, or stages; its own stops are not this run's
    liftIO (onAttempt (Attempt (transactionId tx) NotHandedToNode))
    signed <- liftIO (try (rtSettle rt "" tx) >>= either (throwIO . WriteStopped) pure)
    liftIO (onAttempt (Attempt (transactionId signed) (SettledOnChain signed)))
    pure signed

transactBudgeted ::
    RegistryRuntime ->
    Addr ->
    (Attempt -> IO ()) ->
    (PParams ConwayEra -> Payer -> Budgets -> Either RegistryTransactionError BuiltTransaction) ->
    IO (Either SubmitError ConwayTx)
transactBudgeted rt payerAddress onAttempt build = fmap fst <$> transactMeasured rt payerAddress onAttempt build

{- | A transaction built, evaluated by the node, rebuilt at the units that evaluation measured with the margin, and settled: it and the units
the evaluation measured, as the node gave them, for each purpose.
-}
transactMeasured ::
    RegistryRuntime ->
    Addr ->
    (Attempt -> IO ()) ->
    (PParams ConwayEra -> Payer -> Budgets -> Either RegistryTransactionError BuiltTransaction) ->
    IO (Either SubmitError (ConwayTx, ExUnits))
transactMeasured rt payerAddress onAttempt build = runExceptT $ do
    let transactions = rtTransactions rt
    params <- node rt (trQueryProtocolParams transactions)
    funds <- node rt (rtUtxosAt rt payerAddress)
    let built budgets = either (throwE . BuildRefused) pure (build params (Payer payerAddress funds (rtFunding rt)) budgets)
    -- the units the node measures for a transaction, for exactly the purposes it is expected to run
    let measure atDeclared tx expectedPurposes = do
            signedTx <- node rt (trSign transactions tx) >>= either (throwE . SigningRefused . show) pure
            evaluated <- node rt (trEvaluate transactions signedTx)
            unless (Map.keysSet evaluated == expectedPurposes) $
                throwE (PurposesDiffer (describePurposesDiffer atDeclared tx expectedPurposes evaluated))
            Map.traverseWithKey
                (\purpose outcome -> either (throwE . EvaluationFailed . renderEvaluationFailure purpose) pure outcome)
                evaluated
    (discovery, expected) <- built Map.empty
    measured <- measure False discovery expected
    budgets <-
        either
            (throwE . (`BudgetExceeded` Nothing))
            pure
            (declareUnits (params ^. ppMaxTxExUnitsL) measured)
    (final, finalExpected) <- built budgets
    when (finalExpected /= expected) $
        throwE (PurposesDiffer "the purposes changed under the measured budgets")
    -- the transaction as it will be submitted is evaluated at the units it declares before it is signed for submission
    needed <- measure True final finalExpected
    forM_ (nonEmpty (underDeclaredIn final needed)) (throwE . UnitsUnderDeclared)
    signed <- settle rt onAttempt final
    pure (signed, foldr addUnits (ExUnits 0 0) (Map.elems measured))

transactPlain ::
    RegistryRuntime ->
    Addr ->
    (Attempt -> IO ()) ->
    (PParams ConwayEra -> Payer -> Either RegistryTransactionError ConwayTx) ->
    IO (Either SubmitError ConwayTx)
transactPlain rt payerAddress onAttempt build = runExceptT $ do
    params <- node rt (trQueryProtocolParams (rtTransactions rt))
    funds <- node rt (rtUtxosAt rt payerAddress)
    tx <- either (throwE . BuildRefused) pure (build params (Payer payerAddress funds (rtFunding rt)))
    settle rt onAttempt tx

{- | The denominator digits stated as the limit of a booking and of a rotation. They are the lowest digit counts measured to settle with the
margin a transaction declares, on the local chain: conservative, not rules and not the greatest that ever settled (a booking of 674 digits
and a rotation of 564 digits settled in some runs). The cost depends on the bytes of the event and not only on their count, and the chain
refuses nothing for the size of a denominator.
-}
bookingDenominatorLimit, rotationDenominatorLimit :: Int
bookingDenominatorLimit = 673
rotationDenominatorLimit = 556

-- | The units a transaction would declare against the limit of a transaction.
data BudgetOver = BudgetOver
    { budgetDeclared :: !ExUnits
    , budgetLimit :: !ExUnits
    }
    deriving stock (Eq, Show)

{- | What the threshold of a transaction spells, against the limit stated for its operation: the decimal digits of its longest
denominator as the integer reads, the bytes of its longest threshold text as signed (a leading zero lengthens the text and not the
integer), and the digits stated as the limit.
-}
data DenominatorNote = DenominatorNote
    { noteDigits :: !Int
    , noteSignedBytes :: !Int
    , noteStatedLimit :: !Int
    }
    deriving stock (Eq, Show)

-- | The dimensions in which the declared units are over the limit: memory, steps, or both.
budgetDimensions :: BudgetOver -> [String]
budgetDimensions (BudgetOver (ExUnits memory steps) (ExUnits limitMemory limitSteps)) =
    ["memory" | memory > limitMemory] <> ["steps" | steps > limitSteps]

-- | The declared units and the limits, in words, with the dimensions that are over.
renderBudgetOver :: BudgetOver -> String
renderBudgetOver over@(BudgetOver (ExUnits memory steps) (ExUnits limitMemory limitSteps)) =
    "the declared units are "
        <> show memory
        <> " memory and "
        <> show steps
        <> " steps against limits of "
        <> show limitMemory
        <> " and "
        <> show limitSteps
        <> "; over in "
        <> intercalate " and " (budgetDimensions over)

{- | A budget refusal of a transaction whose threshold spells a denominator longer than the limit stated for its operation carries what
the threshold spells, when the memory dimension is over: the measured limits rest on memory. A refusal only in steps, any other refusal
and a threshold within the limit are left as they were: no cause is claimed for them.
-}
explainBudget :: Int -> Int -> Int -> SubmitError -> SubmitError
explainBudget stated digits signedBytes = \case
    BudgetExceeded over Nothing
        | digits > stated && "memory" `elem` budgetDimensions over ->
            BudgetExceeded over (Just (DenominatorNote digits signedBytes stated))
    other -> other

{- | The units a transaction declares for each purpose: the units measured for it and a tenth more, brought down, in the dimension in
which the whole margin would cross it, so that the total stays within the limits of a transaction. The margin that is left is shared
among the purposes in proportion to the margins they would have had; no purpose declares less than it was measured at. Units that
do not fit the limits are refused with the units they would declare with the whole margin and the limits.
-}
declareUnits :: ExUnits -> Map purpose ExUnits -> Either BudgetOver (Map purpose ExUnits)
declareUnits limit measured
    | withinUnits total limit = Right (Map.map reduced measured)
    | otherwise = Left (BudgetOver (foldr (addUnits . withMargin) (ExUnits 0 0) (Map.elems measured)) limit)
  where
    total = foldr addUnits (ExUnits 0 0) (Map.elems measured)
    ExUnits limitMemory limitSteps = limit
    ExUnits memory steps = total
    ExUnits marginMemory marginSteps = foldr (addUnits . marginOf) (ExUnits 0 0) (Map.elems measured)
    marginOf units = let ExUnits a b = withMargin units; ExUnits c d = units in ExUnits (a - c) (b - d)
    -- what the limit leaves of one dimension is shared in proportion to the margins when they do not all fit
    allowed left whole mine
        | whole <= left = mine
        | otherwise = mine * left `div` whole
    reduced units =
        let ExUnits mineMemory mineSteps = marginOf units
         in addUnits
                units
                ( ExUnits
                    (allowed (limitMemory - memory) marginMemory mineMemory)
                    (allowed (limitSteps - steps) marginSteps mineSteps)
                )

-- | A measured budget with the margin a transaction declares above it.
withMargin :: ExUnits -> ExUnits
withMargin (ExUnits memory steps) = ExUnits (bump memory) (bump steps)
  where
    bump value = value + max 1 ((value + 9) `div` 10)

-- | A purpose that needs more than the transaction declares for it.
data UnderDeclared purpose = UnderDeclared
    { underPurpose :: !purpose
    , underNeeds :: !ExUnits
    , underDeclares :: !ExUnits
    }
    deriving stock (Eq, Show)

-- | The purposes that need more than they declare, in the order of the purposes: what each declares, then what each needs.
underDeclared :: (Ord purpose) => Map purpose ExUnits -> Map purpose ExUnits -> [UnderDeclared purpose]
underDeclared declared needed =
    [ UnderDeclared purpose need have
    | (purpose, need@(ExUnits needMemory needSteps)) <- Map.toAscList needed
    , let have@(ExUnits haveMemory haveSteps) = Map.findWithDefault (ExUnits 0 0) purpose declared
    , needMemory > haveMemory || needSteps > haveSteps
    ]

-- | The units a transaction declares for each of its purposes, as its redeemers carry them.
declaredUnitsOf :: ConwayTx -> Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits
declaredUnitsOf tx = let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL in Map.map snd redeemers

-- | The purposes of a transaction that need more than the transaction declares for them, named as a refusal names them.
underDeclaredIn :: ConwayTx -> Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits -> [UnderDeclared String]
underDeclaredIn tx = map (\under -> under{underPurpose = purposeName (underPurpose under)}) . underDeclared (declaredUnitsOf tx)

-- | What a purpose needs and what it declares, in words.
renderUnderDeclared :: UnderDeclared String -> String
renderUnderDeclared (UnderDeclared purpose needs declares) =
    purpose <> " needs " <> renderUnits needs <> ", and the transaction declares " <> renderUnits declares <> " for it"

renderUnits :: ExUnits -> String
renderUnits (ExUnits memory steps) = show memory <> " memory and " <> show steps <> " steps"

{- | How the purposes the node answered for differ from the purposes a transaction was to run, in words: each purpose that was not
answered, with the units the transaction declares for it, and each purpose answered that was not to run. For the transaction at its
declared units, each purpose answered that needs more than the transaction declares for it follows.
-}
describePurposesDiffer ::
    Bool ->
    ConwayTx ->
    Set (ConwayPlutusPurpose AsIx ConwayEra) ->
    Map (ConwayPlutusPurpose AsIx ConwayEra) (Either failure ExUnits) ->
    String
describePurposesDiffer atDeclared tx expected evaluated =
    intercalate "; " (unanswered <> unasked <> shortfalls)
  where
    answered = Map.keysSet evaluated
    unanswered =
        [ purposeName purpose <> " declares " <> renderUnits (Map.findWithDefault (ExUnits 0 0) purpose (declaredUnitsOf tx)) <> " and was not answered"
        | purpose <- Set.toAscList (expected `Set.difference` answered)
        ]
    unasked = [purposeName purpose <> " was answered and is not declared" | purpose <- Set.toAscList (answered `Set.difference` expected)]
    shortfalls
        | atDeclared = map renderUnderDeclared (underDeclaredIn tx (Map.restrictKeys (Map.mapMaybe (either (const Nothing) Just) evaluated) expected))
        | otherwise = []

addUnits :: ExUnits -> ExUnits -> ExUnits
addUnits (ExUnits a b) (ExUnits c d) = ExUnits (a + c) (b + d)

withinUnits :: ExUnits -> ExUnits -> Bool
withinUnits (ExUnits memory steps) (ExUnits limitMemory limitSteps) =
    memory <= limitMemory && steps <= limitSteps

-- | The fee a transaction pays, in lovelace.
feeOf :: ConwayTx -> Integer
feeOf tx = let Coin fee = tx ^. bodyTxL . feeTxBodyL in fee

{- | The key an export registers under: the signed qualified identifier, exactly as
spelled in @i@, as the registry's key set and the active token name spell it.
-}
exportKey :: InceptionExport -> ByteString
exportKey = qiAid . inceptionQualified

{- | The runtime, every call of which returns once the node's connection has ended. The status
says whether the node client's thread is still running ('Nothing') or has ended, and why.
A call begun after the end fails at once without being made; a call under way when the end
comes fails then, whatever the node was to answer. Nothing is delivered to the thread that
makes the calls: the end is the failure of the call that needed the connection.

The time a call takes to return after the end is not one figure; it is named for its path.

* A call begun after the end, and a query that has not acquired ledger state or a submission
  under way when it comes: they return when this function sees the end, measured in tens of
  microseconds; nothing in the pinned node client bounds them, the wait in this function does.
* A query that has acquired ledger state before the end: the call is cancelled, and the node
  client then runs its best-effort release of that state, which gives up after its own release
  timeout, one second in the pinned client. The call returns within that second plus the time
  to schedule the threads; the tests allow half a second for it (1.5 s in all). Where the
  client's own liveness signal reaches the call first, it returns at once.
-}
whileConnected :: STM (Maybe SomeException) -> RegistryRuntime -> RegistryRuntime
whileConnected status runtime =
    runtime
        { rtUtxosAt = bounded . rtUtxosAt runtime
        , rtOutputs = bounded . rtOutputs runtime
        , rtObserve = bounded (rtObserve runtime)
        , rtTransactions =
            transactions
                { trQueryProtocolParams = bounded (trQueryProtocolParams transactions)
                , trEvaluate = bounded . trEvaluate transactions
                , trSubmit = bounded . trSubmit transactions
                , trObserve = bounded . trObserve transactions
                }
        }
  where
    transactions = rtTransactions runtime
    bounded call = do
        gone <- atomically status
        forM_ gone (throwIO . NodeConnectionEnded . show)
        race (atomically (status >>= maybe retry pure)) call
            >>= either (throwIO . NodeConnectionEnded . show) pure

{- | Sign, hand over and observe a transaction that was built elsewhere, balanced and evaluated: the
steps after the build of 'transactBudgeted', with the same attempt reports and the same stops.
-}
transactBuilt :: RegistryRuntime -> (Attempt -> IO ()) -> ConwayTx -> IO (Either SubmitError ConwayTx)
transactBuilt rt onAttempt = runExceptT . settle rt onAttempt
