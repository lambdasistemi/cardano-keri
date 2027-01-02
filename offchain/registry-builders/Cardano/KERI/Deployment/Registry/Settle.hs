{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Settle
Description : settle a claim whose window has passed

A claim nobody refuted within the registry's window is settled by anyone: the checkpoint is suspended on the claimed
rotation, and the claimant the claim records is paid the registry's freeze bond and the stake. A settlement is not
built before the chain's time has reached the end of the window.
-}
module Cardano.KERI.Deployment.Registry.Settle (
    SettleRequest (..),
    SettlePlan (..),
    SettleEvent (..),
    SettleRefusal (..),
    SettleFailure (..),
    Settled (..),
    planSettle,
    settleClaim,
    renderSettleRefusal,
) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Reader qualified as Reader
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (AdvanceRefusal (..), holdsActive, renderAdvanceRefusal)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Loaded (..),
    Refusal,
    RegistryRuntime (..),
    SubmitError,
    TimeReached (..),
    ValidityEnd (..),
    failureOfAttempt,
    feeOf,
    loadDeployment,
    nodeFailure,
    transactBudgeted,
    tryNode,
    txInOfReference,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingStep)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (AttestedReferences (..), CheckpointMove (..), settleAttested)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), RegistryReferences (..), checkpointAddress)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..))
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr, decodeAddr)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Control.Monad (unless)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import PlutusCore.Data qualified as PLC
import Singular.State.Assemble (inlineDatumOf)

-- | What a settlement is given.
data SettleRequest = SettleRequest
    { settleBlueprint :: !Blueprint
    , settleIdentity :: !ReleaseIdentity
    , settleRecord :: !ReferenceRecord
    , settleAid :: !Text
    -- ^ the qualified identifier of the claimed checkpoint
    , settlePayer :: !Addr
    -- ^ pays the fee
    }

-- | What a settlement will do, for the question. Nothing is built yet.
data SettlePlan = SettlePlan
    { settleSpent :: !(TxIn, TxOut ConwayEra)
    , settleClaimed :: !SuspensionClaim
    , settleFromMs :: !Integer
    -- ^ the claim can be settled from this time, POSIX milliseconds
    , settlePaid :: !Integer
    -- ^ what the claimant is paid: the freeze bond and the stake, in lovelace
    , settleMove :: !CheckpointMove
    }

-- | What a settlement reports, in the order it happens.
data SettleEvent
    = -- | the question was answered yes: the checkpoint is about to be spent
      SettleSpending
        { eventSpent :: !TxIn
        , eventClaimedSequence :: !Integer
        , eventPaid :: !Integer
        }
    | -- | the settlement is signed and about to be submitted
      SettleSubmitting {eventTransaction :: !TxId}
    | -- | the settlement is on the chain: the successor is the output at index 0
      SettleSettledOnChain
        { eventTransaction :: !TxId
        , eventSuccessor :: !TxIn
        , eventFee :: !Integer
        }
    deriving stock (Eq, Show)

-- | Why a settlement was refused before anything was built.
data SettleRefusal
    = -- | the deployment or its references are not the ones the files name
      SettleDeploymentRefused !Refusal
    | -- | the registry is not of the attested generation
      SettleNotAttested
    | -- | the checkpoint validator's reference output is not on the chain
      SettleReferenceMissing !TxIn
    | -- | the chain holds no live checkpoint of this identifier
      SettleNoCheckpoint !Text
    | -- | the identifier's checkpoint output holds no datum a settlement reads
      SettleNotLive !TxIn
    | -- | the identifier and the status of its checkpoint, which has no open claim
      NoOpenClaim !Text !Text
    | -- | the time the claim can be settled from and the time of the chain's tip, both POSIX milliseconds
      WindowOpen {openUntilMs :: !Integer, openTipMs :: !Integer}
    | -- | the node shows no slot the settlement could be valid until
      SettleNoWindow !TxIn
    deriving stock (Eq, Show)

data SettleFailure
    = SettleNotBuilt !SettleRefusal
    | -- | the question was answered no
      SettleDeclined
    | SettleTransaction !SubmitError
    deriving stock (Eq, Show)

-- | A settlement that is on the chain.
data Settled = Settled
    { settledSpent :: !TxIn
    , settledTransaction :: !TxId
    , settledSuccessor :: !TxIn
    , settledPaid :: !Integer
    }
    deriving stock (Eq, Show)

-- | What the settlement of a checkpoint's open claim would do, or why it has none.
planSettle :: RegistryTerms -> Text -> (TxIn, TxOut ConwayEra) -> Either SettleRefusal SettlePlan
planSettle terms aid spent@(spentIn, spentOut) =
    case inlineDatumOf spentOut >>= recordedDatumFromData of
        Just (CheckpointClaimedDatum live claim) -> do
            claimant <- maybe notLive Right (decodeAddr (scSuspender claim))
            let paid = termsFreezeBond checkpointTerms + scStake claim
                suspended = CheckpointSuspendedDatum live (RecordedRotation (scSn claim) (scDigest claim))
            pure
                SettlePlan
                    { settleSpent = spent
                    , settleClaimed = claim
                    , settleFromMs = scOpenedAt claim + claimWindowMilliseconds (termsClaim checkpointTerms)
                    , settlePaid = paid
                    , settleMove =
                        CheckpointMove
                            { moveSpent = spent
                            , moveSuccessor = recordedDatumToData suspended
                            , -- a settlement carries no evidence
                              movePayload = PLC.List []
                            , moveOutgoingReceipts = []
                            , movePayee = claimant
                            }
                    }
        Just (CheckpointSuspendedDatum _ _) -> open Reader.CheckpointSuspended
        Just (NoRecordDatum CheckpointLive{}) -> open Reader.CheckpointLive
        Just (NoRecordDatum CheckpointConvicted{}) -> open Reader.CheckpointConvicted
        Nothing -> notLive
  where
    checkpointTerms = registryCheckpointTerms terms
    open = Left . NoOpenClaim aid . T.pack . Reader.statusWord
    notLive :: Either SettleRefusal a
    notLive = Left (SettleNotLive spentIn)

-- | Settle the open claim on the checkpoint of the request's identifier, once the question about it is answered yes.
settleClaim :: RegistryRuntime -> (SettlePlan -> IO Bool) -> (SettleEvent -> IO ()) -> SettleRequest -> IO (Either SettleFailure Settled)
settleClaim rt ask report request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (settling attemptRef rt ask report request)
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (SettleTransaction (failureOfAttempt rt attempt failure)))

settling ::
    IORef (Maybe Attempt) ->
    RegistryRuntime ->
    (SettlePlan -> IO Bool) ->
    (SettleEvent -> IO ()) ->
    SettleRequest ->
    IO (Either SettleFailure Settled)
settling attemptRef rt ask report SettleRequest{..} = runExceptT $ do
    loaded <- reading (loadDeployment rt settleBlueprint settleIdentity settleRecord) >>= either (refuse . SettleDeploymentRefused) pure
    let deployment = loadedDeployment loaded
    (fact, change) <- maybe (refuse SettleNotAttested) pure (loadedPolicyReferences loaded)
    let checkpointRef = txInOfReference (scriptOutput (recordCheckpoint settleRecord))
    published <- reading (rtOutputs rt (Set.singleton checkpointRef))
    checkpointScript <- maybe (refuse (SettleReferenceMissing checkpointRef)) (pure . (,) checkpointRef) (Map.lookup checkpointRef published)
    held <- reading (rtUtxosAt rt (checkpointAddress deployment))
    spent <- maybe (refuse (SettleNoCheckpoint settleAid)) pure (find (holdsActive deployment (TE.encodeUtf8 settleAid) . snd) held)
    plan <- either refuse pure (planSettle (deploymentTerms deployment) settleAid spent)
    _ <- reached rt (settleFromMs plan)
    answered <- liftIO (ask plan)
    unless answered $ throwE SettleDeclined
    liftIO . report $
        SettleSpending
            { eventSpent = fst spent
            , eventClaimedSequence = scSn (settleClaimed plan)
            , eventPaid = settlePaid plan
            }
    let references = AttestedReferences checkpointScript fact change (Just (referenceConfiguration (loadedReferences loaded))) (loadedClaimReference loaded)
    -- a settlement whose window closed is built again from the tip, with a window of its own
    settled <-
        ExceptT . rebuildingStep rt "settle" $ \rt' -> runExceptT $ do
            from <- reached rt' (settleFromMs plan)
            end <-
                reading (rtValidityEnd rt') >>= \case
                    EndNotSet -> pure Nothing
                    EndAt slot -> pure (Just slot)
                    NoUsableWindow -> refuse (SettleNoWindow (fst spent))
            withExceptT SettleTransaction . ExceptT $
                transactBudgeted rt' settlePayer (recordAttempt followed) $ \params payer budgets ->
                    settleAttested params deployment references payer (settleMove plan) from end budgets
    let txId = transactionId settled
        successor = TxIn txId (TxIx 0)
    liftIO . report $ SettleSettledOnChain{eventTransaction = txId, eventSuccessor = successor, eventFee = feeOf settled}
    pure Settled{settledSpent = fst spent, settledTransaction = txId, settledSuccessor = successor, settledPaid = settlePaid plan}
  where
    refuse = throwE . SettleNotBuilt
    reading action = withExceptT (SettleTransaction . nodeFailure rt) (ExceptT (tryNode action))
    -- the first slot the claim can be settled in, once the tip has reached that time
    reached runtime time =
        reading (rtReached runtime time) >>= \case
            ReachedFrom slot -> pure slot
            NotReached tip -> refuse (WindowOpen time tip)
    recordAttempt next attempt = writeIORef attemptRef (Just attempt) >> next attempt
    followed = \case
        Attempt txId NotHandedToNode -> report (SettleSubmitting txId)
        _ -> pure ()

{- | The text of a refusal, its durations and times written by the functions given. A refusal an advance also makes
is said in its words.
-}
renderSettleRefusal :: (Integer -> String) -> (Integer -> String) -> SettleRefusal -> String
renderSettleRefusal duration instant = \case
    SettleDeploymentRefused refusal -> renderAdvanceRefusal (DeploymentRefused refusal)
    SettleNotAttested -> renderAdvanceRefusal NotAttestedRegistry
    SettleReferenceMissing ref -> renderAdvanceRefusal (CheckpointReferenceMissing ref)
    SettleNoCheckpoint aid -> renderAdvanceRefusal (NoLiveCheckpoint aid)
    SettleNotLive ref -> renderAdvanceRefusal (CheckpointNotLive ref)
    NoOpenClaim aid status -> "no-open-claim: there is nothing to settle: the status of " <> T.unpack aid <> " is " <> T.unpack status
    WindowOpen opens tip ->
        "window-open: the claim cannot be settled before "
            <> instant opens
            <> ", in "
            <> duration (opens - tip)
            <> "; until a settlement is on the chain it can be refuted; run this again then"
    SettleNoWindow ref -> renderAdvanceRefusal (NoValidityWindow ref)
