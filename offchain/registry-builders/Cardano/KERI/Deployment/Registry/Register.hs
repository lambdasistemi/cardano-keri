{- |
Module      : Cardano.KERI.Deployment.Registry.Register
Description : Book a registration in a registry that @ckeri registry deploy@ created

The controller's @kli export@ names the identity; the booking commits the
request's record over a validity interval no wider than the registry's booking
width, starting at the node's tip. Before it pays, it looks at what the chain
alone shows for this registry: an active token of the identity at the
checkpoint validator's address.
-}
module Cardano.KERI.Deployment.Registry.Register (
    RegisterRequest (..),
    RegisterEvent (..),
    RegisterFailure (..),
    RegisterStep (..),
    SettledCertificate (..),
    FundsShort (..),
    Registered (..),
    registerRegistration,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), RegistrationData (..))
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Threshold (largestDenominatorDigits)
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (longestThresholdText)
import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..), depositFloor, depositFloorTotal)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Loaded (..),
    Observation (..),
    Refusal (..),
    RegistryRuntime (..),
    SubmitError (..),
    bookingDenominatorLimit,
    bookingWindow,
    explainBudget,
    exportKey,
    failureOfAttempt,
    feeOf,
    loadDeployment,
    nodeFailure,
    termsOfIdentity,
    transactMeasured,
    tryNode,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingExpired)
import Cardano.KERI.Deployment.Registry.Rehearsal (RehearsalStop (..), Unsendable, rehearsal)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (isFundable)
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (ChunkCertificate (..), chunkCertificatesOf, mintChunkCertificate)
import Cardano.KERI.Deployment.Registry.Transaction.Register (bookRegistrations, premintHashProof)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (BookedRequest (..), eligibleOpening, registrationRecord)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), RegistryTransactionError (..), ValidityPlan, activeTokenName, checkpointAddress, statePolicyId)
import Cardano.KERI.Deployment.Script (Blueprint, Observers (..), ScriptArtifact (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (SNothing), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, getMinCoinTxOut)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (Exception, SomeAsyncException, fromException, throwIO, try)
import Control.Monad (forM, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Either (fromRight)
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (find, isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Text qualified as T
import Data.Word (Word64)
import Lens.Micro ((&), (.~), (^.))

-- | What a booking is given.
data RegisterRequest = RegisterRequest
    { registerBlueprint :: !Blueprint
    , registerIdentity :: !ReleaseIdentity
    , registerRecord :: !ReferenceRecord
    , registerExport :: !InceptionExport
    , registerPayer :: !Addr
    -- ^ pays the booking, and is the refund address and the controller of the request
    , registerDeposit :: !(Maybe Integer)
    -- ^ the deposit the request commits; the registry's initial floor when absent
    }

-- | A transaction of a registration before its booking.
data RegisterStep = CertificateStep !Word64 | PremintStep
    deriving stock (Eq, Show)

-- | A chunk certificate that settled: its transaction, the chunk it certifies, the output that holds it and the fee.
data SettledCertificate = SettledCertificate
    { settledTransaction :: !TxId
    , settledChunk :: !Word64
    , settledOutput :: !TxIn
    , settledFee :: !Integer
    , settledEvaluated :: !ExUnits
    -- ^ the units the node measured for it: the transaction declares them with a margin
    }
    deriving stock (Eq, Show)

-- | What a booking reports, in the order it happens.
data RegisterEvent
    = -- | the certificate of one chunk of an event over 1,024 bytes settled, before the premint
      CertificateSettled !SettledCertificate
    | -- | the hash proof of the inception is preminted and settled: the transaction, the output that holds the proof and the fee
      PremintSettledForBooking
        { eventTransaction :: !TxId
        , eventProof :: !TxIn
        , eventFee :: !Integer
        , eventEvaluated :: !ExUnits
        }
    | -- | before anything is built: the interval and the deadline it gives
      BookingWindow
        { eventPlan :: !ValidityPlan
        , eventDeadline :: !Integer
        }
    | -- | the booking is signed and about to be submitted, with the time left to its deadline then
      BookingSubmitting
        { eventTransaction :: !TxId
        , eventTimeLeftMs :: !Integer
        }
    | -- | the booking settled
      BookingSettled
        { eventTransaction :: !TxId
        , eventOutput :: !TxIn
        , eventFee :: !Integer
        , eventEvaluated :: !ExUnits
        }
    | -- | the evaluation of a step as it was sent differs from the one made before anything was sent: the step (the booking when none) and the units then
      EvaluationDiffers
        { eventStep :: !(Maybe RegisterStep)
        , eventForeseen :: !ExUnits
        }
    deriving stock (Eq, Show)

data RegisterFailure
    = RegisterRefused !Refusal
    | -- | a stop after certificates settled: them, and the stop that followed
      RegisterAfterCertificates ![SettledCertificate] !RegisterFailure
    | -- | the node's evaluation refused the transaction of a step before the booking: which, and what it said
      RegisterStepEvaluationRefused !RegisterStep !String
    | -- | a certificate transaction stopped, other than by the node's evaluation (its units over the limit, a refused submission, ...): which, and the stop
      RegisterStepStopped !RegisterStep !SubmitError
    | -- | a stop before the premint settled, or of the premint itself: nothing of the booking left
      RegisterTransaction !SubmitError
    | -- | a stop after the premint settled: the transaction and the output that holds the proof, and the stop
      RegisterAfterPremint !TxId !TxIn !SubmitError
    | -- | a refusal of the command after the premint settled: the premint and its proof output, and the refusal
      RegisterRefusedAfterPremint !TxId !TxIn !Refusal
    | -- | the command stopped after the premint settled and before the booking was built (its report failed): the premint, its proof output and what failed
      RegisterStoppedAfterPremint !TxId !TxIn !String
    | -- | the booking, built and evaluated before anything was sent or staged, cannot be sent: what stops it
      RegisterBookingForeseen !SubmitError
    | -- | the wallet's spendable outputs do not cover what the whole chain takes: said before anything is sent or staged
      RegisterFundsShort !FundsShort
    | -- | a refusal kept as it stands, followed by what one more output would be enough with, or by why that could not be read
      RegisterWalletAdvice !RegisterFailure !(Either SubmitError FundsShort)
    | -- | the network's parameters changed during the rehearsal, and again during the one made over the new ones
      RegisterLimitsChanged
    | -- | a transaction built before anything was sent or staged is one the node would refuse although its scripts pass: the step it is of (the booking when none) and why
      RegisterUnsendable !(Maybe RegisterStep) !Unsendable
    deriving stock (Eq, Show)

-- | What a wallet too small for a registration is told, in lovelace.
data FundsShort = FundsShort
    { fundsEnough :: !Integer
    -- ^ what one output holding nothing else is enough with for this registration
    , fundsSpendable :: !Integer
    -- ^ what the outputs the command may spend hold
    , fundsBesideTokens :: !Integer
    -- ^ the part of the spendable that sits in outputs holding tokens
    , fundsBesideScripts :: !Integer
    -- ^ what outputs holding a published script hold, which are not spent
    , fundsUnderData :: !Integer
    -- ^ what outputs under a datum that is not a repayment of this application hold, which are not spent
    }
    deriving stock (Eq, Show)

-- | A booking that settled.
data Registered = Registered
    { registeredPremint :: !TxId
    -- ^ the transaction that preminted the hash proof the booking burns
    , registeredTransaction :: !TxId
    , registeredOutput :: !TxIn
    , registeredRecord :: !RegistrationData
    , registeredPlan :: !ValidityPlan
    }
    deriving stock (Eq, Show)

{- | Book a registration: the chunk certificates, the premint and the booking. The whole chain of them is built and evaluated first, each over the outputs the
earlier ones make (see "Cardano.KERI.Deployment.Registry.Rehearsal"), and nothing is sent or staged unless all of them can be; then they are built again and
leave one by one.
-}
registerRegistration ::
    RegistryRuntime ->
    (RegisterEvent -> IO ()) ->
    RegisterRequest ->
    IO (Either RegisterFailure Registered)
registerRegistration rt report request =
    rehearsed rt request >>= \case
        Left failure -> pure (Left failure)
        Right foreseen -> sent rt foreseen report request

-- | The units of each step, by the step (the booking when none).
type StepUnits = [(Maybe RegisterStep, ExUnits)]

{- | The whole chain of a registration built and evaluated with nothing leaving: the units each step was evaluated at, or what stops it. A
stop that another wallet would not have met is said as what this one lacks ('shortOfFunds').

The network's parameters are read before and after. When they changed in between, what was found over the first ones is set aside and the
chain is rehearsed once more over the new ones; when they changed again during that, the registration is refused. What changes after the
rehearsal is not looked for.
-}
rehearsed :: RegistryRuntime -> RegisterRequest -> IO (Either RegisterFailure StepUnits)
rehearsed rt request = readParameters >>= either (pure . Left) (over False)
  where
    readParameters = first unread <$> tryNode (trQueryProtocolParams (rtTransactions rt))
    unread = RegisterTransaction . nodeFailure rt
    over again parameters = do
        outcome <- rehearsal' parameters rt request [] >>= either (fmap Left . advised parameters rt request) (pure . Right)
        readParameters >>= \case
            Left failure -> pure (Left failure)
            Right now
                | now == parameters -> pure outcome
                | again -> pure (Left RegisterLimitsChanged)
                | otherwise -> over True now

{- | A stop of the rehearsal with what another wallet would change about it. A transaction that could not be funded is said as the funds it
lacks; a transaction built and refused for a measure keeps that refusal, followed by what would be enough; a stop that no wallet would
change stands alone. When the figures cannot be read the refusal stands, followed by why.
-}
advised :: PParams ConwayEra -> RegistryRuntime -> RegisterRequest -> RegisterFailure -> IO RegisterFailure
advised parameters rt request failure = case bearingOfTheWallet failure of
    Nothing -> pure failure
    Just bearing ->
        fundsFigures parameters rt request >>= \case
            Left unread -> pure (RegisterWalletAdvice failure (Left unread))
            Right Nothing -> pure failure
            Right (Just short) -> pure $ case bearing of
                Unfunded -> RegisterFundsShort short
                Measured -> RegisterWalletAdvice failure (Right short)

-- | How the wallet bears on a stop: no transaction could be funded from it, or one was built and refused for a measure of it.
data Bearing = Unfunded | Measured

bearingOfTheWallet :: RegisterFailure -> Maybe Bearing
bearingOfTheWallet = \case
    RegisterBookingForeseen (BuildRefused refusal) -> ofBuild refusal
    RegisterTransaction (BuildRefused refusal) -> ofBuild refusal
    RegisterStepStopped _ (BuildRefused refusal) -> ofBuild refusal
    RegisterUnsendable _ _ -> Just Measured
    _ -> Nothing
  where
    ofBuild = \case
        FeeRefused _ -> Just Unfunded
        NotEnoughFunds _ -> Just Unfunded
        BalanceRefused _ -> Just Unfunded
        TransactionTooLarge _ _ -> Just Measured
        _ -> Nothing

{- | What one output holding nothing else would be enough with, and what the wallet holds beside it. The chain is rehearsed from one large
output in place of what the wallet may spend, large enough for twice what the booking locks under the registry's terms and more. The most
any transaction built then takes out of it, with the least a change output holds, is rounded up to a whole ada with at least one ada to
spare: the output a person adds sits at another position than the one rehearsed, and its bytes cost a little. The chain is then rehearsed
once more from one output of exactly that figure. Nothing is said when the chain cannot be built from either output, or when the terms or
the figure ask for more than all the ada there is. A read that fails is the answer.
-}
fundsFigures :: PParams ConwayEra -> RegistryRuntime -> RegisterRequest -> IO (Either SubmitError (Maybe FundsShort))
fundsFigures parameters rt request
    | locked > allAda = pure (Right Nothing)
    | otherwise =
        tryNode (rtUtxosAt rt payer) >>= \case
            Left failure -> pure (Left (nodeFailure rt failure))
            Right wallet ->
                rehearsedFrom ample >>= \case
                    Left failure -> pure (Left failure)
                    Right Nothing -> pure (Right Nothing)
                    Right (Just chains) -> do
                        let enough = wholeAdaAbove (maximum (0 : concatMap taken chains) + leastChange)
                            short =
                                FundsShort
                                    { fundsEnough = enough
                                    , fundsSpendable = lovelaceOf isFundable wallet
                                    , fundsBesideTokens = lovelaceOf (\out -> isFundable out && holdsTokens out) wallet
                                    , fundsBesideScripts = lovelaceOf hasScript wallet
                                    , fundsUnderData = lovelaceOf (\out -> not (isFundable out) && not (hasScript out)) wallet
                                    }
                        if enough > allAda
                            then pure (Right Nothing)
                            else fmap (short <$) <$> rehearsedFrom enough
  where
    payer = registerPayer request
    terms = termsOfIdentity (registerIdentity request)
    locked =
        fromMaybe (depositFloorTotal (depositFloor terms)) (registerDeposit request)
            + registrationCost (registryParameters terms)
            + minimumTip (registryParameters terms)
    ample = 2 * locked + 1_000_000_000
    allAda = 45_000_000_000_000_000
    wholeAdaAbove lovelace = ((lovelace + 1_999_999) `div` 1_000_000) * 1_000_000
    plain lovelace = mkBasicTxOut payer (MaryValue (Coin lovelace) mempty)
    Coin leastChange = getMinCoinTxOut parameters (plain ample)
    -- one rehearsal from one output of this amount in place of what the wallet may spend: the chains it built, when it succeeds
    rehearsedFrom amount = do
        built <- newIORef []
        let transactions = rtTransactions rt
            probe =
                rt
                    { rtUtxosAt = \address ->
                        (if address == payer then filter (not . isFundable . snd) else id) <$> rtUtxosAt rt address
                    , rtTransactions =
                        transactions
                            { trForesee = \held tx -> do
                                modifyIORef' built ((held <> [tx]) :)
                                trForesee transactions held tx
                            }
                    }
            funding = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton (plain amount))
        rehearsal' parameters probe request [funding] >>= \case
            Left (RegisterTransaction failure) | ofNode failure -> pure (Left failure)
            Left (RegisterStepStopped _ failure) | ofNode failure -> pure (Left failure)
            Left _ -> pure (Right Nothing)
            Right _ -> Right . Just <$> readIORef built
    -- what the last transaction of a chain takes of the large output: all of it but the change it gives back, its last output
    taken chain =
        [ ample - change
        | tx <- take 1 (reverse chain)
        , out <- take 1 (reverse (toList (tx ^. bodyTxL . outputsTxBodyL)))
        , let Coin change = out ^. coinTxOutL
        ]
    lovelaceOf :: (TxOut ConwayEra -> Bool) -> [(TxIn, TxOut ConwayEra)] -> Integer
    lovelaceOf counted outputs = sum [lovelace | (_, out) <- outputs, counted out, let Coin lovelace = out ^. coinTxOutL]
    hasScript out = out ^. referenceScriptTxOutL /= SNothing
    holdsTokens out = case out ^. valueTxOutL of MaryValue _ assets -> assets /= mempty

-- | Whether a stop is a read of the node that failed, which says nothing of a transaction.
ofNode :: SubmitError -> Bool
ofNode = \case
    NodeFailed _ -> True
    NodeDown _ -> True
    _ -> False

{- | One rehearsal over the runtime given, as if the transactions given had landed before it: the units each step was evaluated at, or
what stops it. A stop of the booking itself is said as the booking's; a stop of a step before it is the step's, and nothing was sent either
way.
-}
rehearsal' ::
    PParams ConwayEra ->
    RegistryRuntime ->
    RegisterRequest ->
    [ConwayTx] ->
    IO (Either RegisterFailure StepUnits)
rehearsal' parameters rt request landed = do
    attemptRef <- newIORef Nothing
    premintRef <- newIORef Nothing
    certificatesRef <- newIORef []
    kept <- newIORef landed
    units <- newIORef []
    let note event = mapM_ (\step -> modifyIORef' units (<> [step])) (unitsOfStep event)
    ran <- try (tryNode (booking attemptRef premintRef certificatesRef (rehearsal parameters kept rt) note request))
    premint <- readIORef premintRef
    certificates <- readIORef certificatesRef
    case ran of
        Left (StoppedUnsendable refused) -> pure (Left (RegisterUnsendable (stepAt premint certificates) refused))
        Left (StoppedUnread failure) -> pure (Left (ofBooking premint (unread failure)))
        Right (Left failure) -> pure (Left (ofBooking premint (unread failure)))
        Right (Right (Left failure)) -> pure (Left (ofBooking premint (atTheLimit (parameters ^. ppMaxTxExUnitsL) failure)))
        Right (Right (Right _)) -> Right <$> readIORef units
  where
    unread = RegisterTransaction . nodeFailure rt
    -- the step whose transaction was about to leave: the booking after the premint, else the first certificate not yet made, else the premint
    stepAt (Just _) _ = Nothing
    stepAt Nothing certificates =
        let needed = fromRight [] (chunkCertificatesOf (registerExport request))
         in Just (maybe PremintStep (CertificateStep . certificateIndex) (listToMaybe (drop (length certificates) needed)))
    ofBooking (Just _) (RegisterTransaction failure) | not (ofNode failure) = RegisterBookingForeseen failure
    -- a node that failed a read says nothing of the transaction: it is a failure of the run, as it is everywhere else
    ofBooking _ failure = failure

{- | A script the evaluation stopped for want of units ran under the most one transaction may use, whatever its purpose declared: the
stop names the purpose and that limit, in place of the evaluator's dump, which names neither.
-}
atTheLimit :: ExUnits -> RegisterFailure -> RegisterFailure
atTheLimit limit = mapEvaluation (overLimit limit)
  where
    overLimit (ExUnits memory steps) message
        | "overspending the budget" `isInfixOf` message =
            "budget-exceeded: the script of "
                <> takeWhile (/= ':') message
                <> " alone needs more than the "
                <> show memory
                <> " memory and "
                <> show steps
                <> " steps one transaction may use"
        | otherwise = message

-- | A change of what the evaluation said, wherever a stop before anything was sent carries it.
mapEvaluation :: (String -> String) -> RegisterFailure -> RegisterFailure
mapEvaluation change = \case
    RegisterAfterCertificates settled inner -> RegisterAfterCertificates settled (mapEvaluation change inner)
    RegisterStepEvaluationRefused step message -> RegisterStepEvaluationRefused step (change message)
    RegisterStepStopped step (EvaluationFailed message) -> RegisterStepStopped step (EvaluationFailed (change message))
    RegisterTransaction (EvaluationFailed message) -> RegisterTransaction (EvaluationFailed (change message))
    other -> other

-- | The step an event settles and the units it was evaluated at.
unitsOfStep :: RegisterEvent -> Maybe (Maybe RegisterStep, ExUnits)
unitsOfStep = \case
    CertificateSettled settled -> Just (Just (CertificateStep (settledChunk settled)), settledEvaluated settled)
    PremintSettledForBooking{eventEvaluated = units} -> Just (Just PremintStep, units)
    BookingSettled{eventEvaluated = units} -> Just (Nothing, units)
    _ -> Nothing

-- | The step whose transaction the evaluation refused, when a stop is such a refusal.
stepRefused :: RegisterFailure -> Maybe (Maybe RegisterStep)
stepRefused = \case
    RegisterWalletAdvice failure _ -> stepRefused failure
    RegisterAfterCertificates _ inner -> stepRefused inner
    RegisterStepEvaluationRefused step _ -> Just (Just step)
    RegisterStepStopped step failure | evaluating failure -> Just (Just step)
    RegisterTransaction failure | evaluating failure -> Just (Just PremintStep)
    RegisterAfterPremint _ _ failure | evaluating failure -> Just Nothing
    _ -> Nothing
  where
    evaluating = \case
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        UnitsUnderDeclared _ -> True
        _ -> False

-- | The registration as it is sent, after the rehearsal that evaluated its steps at the units given; a step evaluated otherwise now is reported.
sent ::
    RegistryRuntime ->
    StepUnits ->
    (RegisterEvent -> IO ()) ->
    RegisterRequest ->
    IO (Either RegisterFailure Registered)
sent rt foreseen reportAsGiven request = do
    let differs step = mapM_ (reportAsGiven . EvaluationDiffers step) (lookup step foreseen)
        report event = do
            reportAsGiven event
            case unitsOfStep event of
                Just (step, units) | lookup step foreseen /= Just units -> differs step
                _ -> pure ()
    attemptRef <- newIORef Nothing
    premintRef <- newIORef Nothing
    certificatesRef <- newIORef []
    -- a failed call of the node, anywhere in the run, ends the booking as a failure that says how far
    -- the run got
    ran <- tryNode (booking attemptRef premintRef certificatesRef rt (reporting report) request)
    premint <- readIORef premintRef
    certificates <- readIORef certificatesRef
    let finished = if rtStaged rt then unstaged else id
    result <- case ran of
        Right result -> pure (afterCertificates certificates (afterPremint premint result))
        Left failure -> do
            attempt <- readIORef attemptRef
            pure $ afterCertificates certificates $ case (premint, attempt, fromException failure) of
                -- the report failed before any booking was signed: the premint is all that settled
                (Just (premintId, proofIn), Nothing, Just (ReportFailed message)) ->
                    Left (RegisterStoppedAfterPremint premintId proofIn message)
                _ -> afterPremint premint (Left (RegisterTransaction (failureOfAttempt rt attempt failure)))
    -- a step the rehearsal evaluated and the run refuses: what the rehearsal measured is said beside the refusal
    either (mapM_ differs . stepRefused) (const (pure ())) result
    pure (finished result)
  where
    -- once the premint has settled, a stop of the run says so
    afterPremint (Just (premintId, proofIn)) (Left (RegisterTransaction failure)) =
        Left (RegisterAfterPremint premintId proofIn failure)
    afterPremint (Just (premintId, proofIn)) (Left (RegisterRefused refusal)) =
        Left (RegisterRefusedAfterPremint premintId proofIn refusal)
    afterPremint _ result = result
    -- a run that only stages its transactions has settled none: a stop says what it says of the step it stopped at, and that nothing was sent
    unstaged = \case
        Left (RegisterAfterCertificates _ failure) -> unstaged (Left failure)
        Left (RegisterAfterPremint _ _ failure) -> Left (RegisterTransaction failure)
        Left (RegisterRefusedAfterPremint _ _ refusal) -> Left (RegisterRefused refusal)
        Left (RegisterStoppedAfterPremint _ _ message) -> Left (RegisterTransaction (NodeFailed message))
        result -> result
    -- once a certificate has settled, a stop of the run says so too, whatever else it says
    afterCertificates [] result = result
    afterCertificates settled (Left failure) = Left (RegisterAfterCertificates settled failure)
    afterCertificates _ result = result

-- | A report of the run that failed: not a failure of the node, and not of a transaction.
newtype ReportFailed = ReportFailed String

instance Show ReportFailed where
    show (ReportFailed message) = message

instance Exception ReportFailed

-- | The report of the run, whose failure is named as such: a cancellation passes through.
reporting :: (RegisterEvent -> IO ()) -> RegisterEvent -> IO ()
reporting report event =
    try (report event) >>= \case
        Left failure
            | Just (cancellation :: SomeAsyncException) <- fromException failure -> throwIO cancellation
            | otherwise -> throwIO (ReportFailed (show failure))
        Right () -> pure ()

booking ::
    IORef (Maybe Attempt) ->
    IORef (Maybe (TxId, TxIn)) ->
    IORef [SettledCertificate] ->
    RegistryRuntime ->
    (RegisterEvent -> IO ()) ->
    RegisterRequest ->
    IO (Either RegisterFailure Registered)
booking attemptRef premintRef certificatesRef rt report request = runExceptT $ do
    let identity = registerIdentity request
        export = registerExport request
        refund = registerPayer request
        key = exportKey export
    loaded <- reading (loadDeployment rt (registerBlueprint request) identity (registerRecord request)) >>= either (throwE . RegisterRefused) pure
    let deployment = loadedDeployment loaded
        terms = termsOfIdentity identity
        floorParts = depositFloor terms
        deposit = fromMaybe (depositFloorTotal floorParts) (registerDeposit request)
        width = bookingWidth (registryParameters terms)
    -- what the chain alone shows: the key's active token at the checkpoint validator's address
    either (throwE . RegisterRefused . IneligibleInception) pure (eligibleOpening deployment export)
    -- a deposit under the floor the registry's terms imply is refused before anything is built: the application's booking rule would refuse it, after a premint is spent
    when (deposit < depositFloorTotal floorParts) $
        throwE (RegisterRefused (BookingDepositBelowFloor deposit floorParts))
    held <- reading (rtUtxosAt rt (checkpointAddress deployment))
    when (any (holdsActive deployment key . snd) held) $
        throwE (RegisterRefused (AlreadyRegistered key))
    -- an event over 1,024 bytes is hashed in chunks: the certificate of each chunk settles in a transaction of its own, one after the other,
    -- each in its own interval from the tip, before the premint reads them by reference
    needed <- either (throwE . RegisterRefused . IneligibleInception . show) pure (chunkCertificatesOf export)
    certified <- forM needed $ \certificate -> do
        (certificateTx, certificateUnits) <-
            ExceptT . rebuildingExpired rt ("certificate " <> T.pack (show (certificateIndex certificate))) $ \rt' -> runExceptT $ do
                window <- windowFrom width
                withExceptT (stepFailure (CertificateStep (certificateIndex certificate))) . ExceptT $
                    transactMeasured rt' refund (recordAttempt (\_ _ -> pure ())) $ \params payer budgets ->
                        mintChunkCertificate params deployment payer (certificateIndex certificate) (certificateChunk certificate) window budgets
        held' <-
            maybe
                (throwE (RegisterTransaction (NodeFailed "the certificate transaction made no output")))
                pure
                (firstOutputOf certificateTx)
        let settled =
                SettledCertificate
                    { settledTransaction = transactionId certificateTx
                    , settledChunk = certificateIndex certificate
                    , settledOutput = fst held'
                    , settledFee = feeOf certificateTx
                    , settledEvaluated = certificateUnits
                    }
        liftIO (modifyIORef' certificatesRef (<> [settled]))
        liftIO (writeIORef attemptRef Nothing)
        liftIO . report $ CertificateSettled settled
        pure (certificate, held')
    -- the premint of the hash proof the booking spends and burns: its own interval, from the tip
    (premintTx, premintUnits) <-
        ExceptT . rebuildingExpired rt "premint" $ \rt' -> runExceptT $ do
            preminted <- windowFrom width
            withExceptT (stepFailure PremintStep) . ExceptT $
                transactMeasured rt' refund (recordAttempt (\_ _ -> pure ())) $ \params payer budgets ->
                    premintHashProof params deployment payer export certified preminted budgets
    proofIn <-
        maybe
            (throwE (RegisterTransaction (NodeFailed "the premint made no hash-proof output")))
            pure
            (proofOutput deployment premintTx)
    let premintId = transactionId premintTx
    liftIO (writeIORef premintRef (Just (premintId, fst proofIn)))
    -- the booking's own attempts start here: the premint's settled attempt is not one of them
    liftIO (writeIORef attemptRef Nothing)
    liftIO . report $ PremintSettledForBooking premintId (fst proofIn) (feeOf premintTx) premintUnits
    -- the booking's own interval, from the tip as it is after the premint; a booking whose window closed is built again with a new interval and a deadline of its own
    (plan, record, booked, bookingUnits) <-
        ExceptT . rebuildingExpired rt "booking" $ \rt' -> runExceptT $ do
            plan <- windowFrom width
            let record = registrationRecord deployment refund deposit export plan
            let deadline = requestProcessDeadline record
            liftIO . report $ BookingWindow{eventPlan = plan, eventDeadline = deadline}
            (booked, bookingUnits) <-
                withExceptT (RegisterTransaction . explainBudget bookingDenominatorLimit (denominatorDigitsOf export) (signedThresholdBytes export)) . ExceptT $
                    transactMeasured rt' refund (recordAttempt (followed deadline)) $ \params payer budgets ->
                        bookRegistrations params deployment (loadedReferences loaded) payer [BookedRequest record export proofIn] plan 0 budgets
            pure (plan, record, booked, bookingUnits)
    let txId = transactionId booked
        output = TxIn txId (TxIx 0)
    liftIO . report $
        BookingSettled
            { eventTransaction = txId
            , eventOutput = output
            , eventFee = feeOf booked
            , eventEvaluated = bookingUnits
            }
    pure
        Registered
            { registeredPremint = premintId
            , registeredTransaction = txId
            , registeredOutput = output
            , registeredRecord = record
            , registeredPlan = plan
            }
  where
    -- the node's evaluation of a step before the booking names that step
    stepFailure step = \case
        EvaluationFailed message -> RegisterStepEvaluationRefused step message
        other -> case step of
            CertificateStep _ -> RegisterStepStopped step other
            PremintStep -> RegisterTransaction other
    -- the digits of the longest denominator the export's thresholds spell
    denominatorDigitsOf exported =
        max (largestDenominatorDigits (cdCurThreshold (inceptionDatum exported))) (largestDenominatorDigits (cdNextThreshold (inceptionDatum exported)))
    -- the bytes of the longest threshold text of the signed event
    signedThresholdBytes exported = longestThresholdText (reEventBytes (inceptionEvidence exported))
    -- a read of the node that fails is a failure of the run, not an escape; a cancellation passes
    reading action = withExceptT (RegisterTransaction . nodeFailure rt) (ExceptT (tryNode action))
    -- an interval from the tip, no wider than the booking width: the refusals are the command's
    windowFrom width = do
        observed <- reading (rtObserve rt)
        case bookingWindow observed width of
            Just plan -> pure plan
            Nothing
                | width < obsSlotLengthMs observed ->
                    throwE (RegisterRefused (BookingWidthBelowSlotLength width (obsSlotLengthMs observed)))
                | otherwise -> throwE (RegisterRefused (NoBookingIntervalYet (obsClockMs observed)))
    recordAttempt next attempt = do
        prior <- readIORef attemptRef
        writeIORef attemptRef (Just attempt)
        next prior attempt
    -- the clock is read when the transaction is about to leave, after it was built,
    -- evaluated and signed: that is the time the controller has left
    followed deadline prior attempt = case attempt of
        Attempt txId NotHandedToNode | fmap attemptId prior /= Just txId -> do
            now <- rtNowMs rt
            report BookingSubmitting{eventTransaction = txId, eventTimeLeftMs = deadline - now}
        _ -> pure ()
    proofOutput deployment tx =
        find
            (holdsHashProof deployment . snd)
            [ (TxIn (transactionId tx) (TxIx ix), out)
            | (ix, out) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
            ]
    holdsHashProof deployment out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) ->
            Map.member (PolicyID (artifactScriptHash (observerHashProof (scriptsObservers (deploymentScripts deployment))))) assets

-- | Whether an output holds the active token of a key in the registry.
holdsActive :: RegistryDeployment -> ByteString -> TxOut ConwayEra -> Bool
holdsActive deployment key out = case out ^. valueTxOutL of
    MaryValue _ (MultiAsset assets) ->
        (Map.lookup (statePolicyId deployment) assets >>= Map.lookup name) == Just 1
  where
    name = AssetName (SBS.toShort (activeTokenName (scriptsRegistry (deploymentScripts deployment)) key))

-- | The first output of a transaction, with its reference.
firstOutputOf :: ConwayTx -> Maybe (TxIn, TxOut ConwayEra)
firstOutputOf tx = case toList (tx ^. bodyTxL . outputsTxBodyL) of
    out : _ -> Just (TxIn (transactionId tx) (TxIx 0), out)
    [] -> Nothing
