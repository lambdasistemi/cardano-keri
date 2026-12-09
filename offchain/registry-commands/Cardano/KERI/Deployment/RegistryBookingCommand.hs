{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBookingCommand
Description : @ckeri registry register@ books a registration, @ckeri registry fold@ folds one

Both commands read chain state only through the one provider the settings choose (a node socket, or Koios) and the two files
@ckeri registry deploy@ wrote. They open no follower store and no manifest of
the first deployment, and keep no list of registered keys of their own: a fold
is given a snapshot of the registry's keys by a named party and checks it
against the registry state the chain holds before it pays anything.

Every refusal says where it was made: by the command before any transaction, by
the node's evaluation of a transaction, or by the ledger. Every transaction id
is printed, flushed, as it settles.
-}
module Cardano.KERI.Deployment.RegistryBookingCommand (
    RegistryRegisterSettings (..),
    RegistryResolver,
    productionResolver,
    resolverOverAccess,
    runRegistryRegister,
    runRegistryRegisterWith,
    RegistryWriter,
    productionWriter,
    runRegistryFoldWith,
    RegistryFoldSettings (..),
    RegistryAdvanceSettings (..),
    runRegistryAdvance,
    runRegistryAdvanceWith,
    runRegistryAdvanceOver,
    renderAdvanceFailure,
    runRegistryFold,
    runRegistryRegisterOver,
    runRegistryFoldOver,
    runRegistryReturnOver,
    RegistryReturnSettings (..),
    runRegistryReturn,
    runRegistryReturnWith,
    registerRefusal,
    advanceRefusal,
    returnRefusal,
    foldRefusal,
    printReturnEvent,
    renderReturnStopped,
    printFoldEvent,
    renderFoldStopped,
    renderNamedStop,
    renderRegisterFailure,
    openRegistryKoios,
    openRegistryKoiosFold,
    shippedOpeners,
    openSignerFor,
    parseRequestReference,
    RegistryReadFlags (..),
    RegistryReadMode (..),
    registryReadFlagsParser,
    registryReadMode,
    KoiosReadOpener,
    openRegistryKoiosRead,
    runRegistryReadbackOver,
    renderReadback,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..))
import Cardano.KERI.AID.CESR (Primitive (..), parsePrimitive, qb64Aid)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport, replayJointExport)
import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosAccess (..), KoiosOpened (..), openKoios, openKoiosRuntime, renderKoiosStartFailure)
import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.Registry (DepositFloor (..), depositFloorTotal)
import Cardano.KERI.Deployment.RegistryAdvance (
    AdvanceEvent (..),
    AdvanceFailure (..),
    AdvanceRequest (..),
    advanceRegistration,
    renderAdvanceRefusal,
 )
import Cardano.KERI.Deployment.RegistryChain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    DenominatorNote (..),
    Refusal (..),
    RegistryRuntime (..),
    SubmitError (..),
    deriveRecordedDeployment,
    feeOf,
    renderBoundary,
    renderBudgetOver,
    submitBoundary,
    txInOfReference,
 )
import Cardano.KERI.Deployment.RegistryDerivation (DerivationAccess, acquireUnavailable, blueprintFilePlaceholder, deriveDeployment, koiosDerivationAccess, renderDerivationRefusal)
import Cardano.KERI.Deployment.RegistryFiles (ReferenceRecord (recordConfiguration))
import Cardano.KERI.Deployment.RegistryFold (
    FoldCause (..),
    FoldEvent (..),
    FoldStopped (..),
 )
import Cardano.KERI.Deployment.RegistryFoldNamed (FoldedRequest (..), NamedFoldDone (..), NamedFoldInput (..), NamedFoldStop (..), foldNamed)
import Cardano.KERI.Deployment.RegistryKeySource (OpenedSigner, openSigner, refuseTakenBundleOf, renderSignerRefusal)
import Cardano.KERI.Deployment.RegistryProvider (
    Counterpart (..),
    KoiosFoldOpener,
    KoiosOpener,
    Openers (..),
    evidence,
    forCounterpart,
    koiosAccessOf,
    nonEmptyDirectory,
    printHandoffReport,
    reasonText,
    transliterateReports,
    withKoios,
 )
import Cardano.KERI.Deployment.RegistryReadback (Acquirer (..), Link (..), LinkFailure (..), Linked (..), Readback (..), Transition (..), TransitionEvidence (..), TransitionKind (..), readCheckpoint, verifyInstalledWriter, writerOf)
import Cardano.KERI.Deployment.RegistryRegister (
    RegisterEvent (..),
    RegisterFailure (..),
    RegisterRequest (..),
    registerRegistration,
 )
import Cardano.KERI.Deployment.RegistryReturn (
    ReturnCause (..),
    ReturnEvent (..),
    ReturnInput (..),
    ReturnStopped (..),
    returnBookedRequest,
 )
import Cardano.KERI.Deployment.RegistryTransactions (ValidityPlan (..))
import Cardano.KERI.Deployment.RegistryWrite (fieldsOfLines, refusedWithPlanned, withCommandTracing, writeRegistry)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr, getNetwork, serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Applicative ((<|>))
import Control.Exception (IOException, handleJust, throwIO, try)
import Control.Monad (forM_, when)
import Data.Aeson (Value, object, toJSON, (.=))
import Data.Bifunctor (first)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (toUpper)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.Maybe (fromMaybe, isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((^.))
import OptEnvConf qualified as Opt
import Singular.CLI.Failure (CommandFailure (..), failWithFields)
import Singular.CLI.Finish (finishNaming)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.RegistryReading (RegistryRefusal (..), completeRegistry)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Exit (exitFailure, exitWith)
import System.IO (Handle, hFlush, hPutStrLn, stderr, stdout)
import System.IO.Error (ioeGetErrorString, isDoesNotExistError, isPermissionError)

-- ---------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------

-- | Everything @ckeri registry register@ is given.
data RegistryRegisterSettings = RegistryRegisterSettings
    { rgBlueprint :: !FilePath
    , rgProvider :: !ProviderSettings
    , rgSigner :: !Signer
    , rgConfirmTimeout :: !(Maybe Int)
    , rgRegistry :: !Asset
    , rgKliExport :: !FilePath
    , rgDeposit :: !(Maybe Integer)
    }
    deriving stock (Show, Eq)

-- | Everything @ckeri registry fold@ is given: the booked requests it folds, named with @--pending@; none named, Singular discovers them on the chain.
data RegistryFoldSettings = RegistryFoldSettings
    { rfBlueprint :: !FilePath
    , rfProvider :: !ProviderSettings
    , rfSigner :: !Signer
    , rfConfirmTimeout :: !(Maybe Int)
    , rfRegistry :: !Asset
    , rfPending :: ![Text]
    }
    deriving stock (Show, Eq)

-- | A setting that names a directory: an empty value is refused by name, by the rule every provider command of ckeri shares.
nonEmptyDirectorySetting :: String -> String -> Opt.Parser FilePath
nonEmptyDirectorySetting name description =
    Opt.setting
        [ Opt.reader (Opt.eitherReader nonEmptyDirectory)
        , Opt.option
        , Opt.long name
        , Opt.env (environmentOf name)
        , Opt.conf name
        , Opt.metavar "VALUE"
        , Opt.help description
        ]

stringSetting :: String -> String -> Opt.Parser String
stringSetting name description =
    Opt.setting
        [ Opt.reader Opt.str
        , Opt.option
        , Opt.long name
        , Opt.env (environmentOf name)
        , Opt.conf name
        , Opt.metavar "VALUE"
        , Opt.help description
        ]

{- | A setting given on the command line only. The packaged @ckeri@ exports @CKERI_BLUEPRINT@, so the
environment must not choose the registry a read command reads: only these flags do.
-}
flagSetting :: String -> String -> Opt.Parser String
flagSetting name description =
    Opt.setting
        [ Opt.reader Opt.str
        , Opt.option
        , Opt.long name
        , Opt.metavar "VALUE"
        , Opt.help description
        ]

intSetting :: String -> Maybe Int -> String -> Opt.Parser Int
intSetting name defaultValue description =
    maybe id Opt.withDefault defaultValue $
        Opt.setting
            [ Opt.reader Opt.auto
            , Opt.option
            , Opt.long name
            , Opt.env (environmentOf name)
            , Opt.conf name
            , Opt.metavar "VALUE"
            , Opt.help description
            ]

environmentOf :: String -> String
environmentOf name = "CKERI_" <> map (\c -> if c == '-' then '_' else toUpper c) name

-- ---------------------------------------------------------------------
-- register
-- ---------------------------------------------------------------------

{- | Book a registration through Singular's write path, whichever way it is signed: the premint and the booking leave through its submit core, a
staged run keeps them for the external signer, and the one output is Singular's receipt, with the fields the booking reports.
-}
runRegistryRegister :: RegistryRegisterSettings -> IO ()
runRegistryRegister = runRegistryRegisterWith productionResolver productionWriter

{- | The write a registry command is run through: the command's name, the signer opened, the provider and the confirmation time, the registry's token and
the body, which builds and sends the transactions over the runtime it is given. The packaged command's is Singular's write; a test hands in one that gives the body
a runtime of its own and prints the receipt and exits as Singular's write does.
-}
type RegistryWriter = Text -> OpenedSigner -> ProviderSettings -> Maybe Int -> Asset -> (KoiosOpened -> RegistryRuntime -> Addr -> IO [(Text, Value)]) -> IO ()

-- | Singular's write of the registry the token names.
productionWriter :: RegistryWriter
productionWriter command opened provider confirmTimeout token body =
    writeRegistry command opened provider confirmTimeout token (\_ koios runtime payer -> body koios runtime payer)

-- | The register command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryRegisterWith :: RegistryResolver -> RegistryWriter -> RegistryRegisterSettings -> IO ()
runRegistryRegisterWith resolver writer settings = do
    refuseTakenBundleOf "registry register" (rgSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "register" (rgProvider settings) (rgSigner settings)
    primary <- loadPrimaryBlueprint (rgBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "register" (rgBlueprint settings) (koiosAccessOf (rgProvider settings) opened) primary (rgRegistry settings)
    let blueprint = primary
    export <- readExport identity (rgKliExport settings)
    writer "registry register" opened (rgProvider settings) (rgConfirmTimeout settings) (rgRegistry settings) $ \_ runtime0 payer -> do
        (runtime, submittedBy) <- countingSettles runtime0
        reported <- newIORef []
        let note = ["note: this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped"]
        outcome <-
            registerRegistration
                runtime
                (\event -> modifyIORef' reported (<> registerEventLines TheProvider (bookingWidth (riApplicationParameters identity)) event))
                RegisterRequest
                    { registerBlueprint = blueprint
                    , registerIdentity = identity
                    , registerRecord = record
                    , registerExport = export
                    , registerPayer = payer
                    , registerDeposit = rgDeposit settings
                    }
        fields <- fieldsOfLines . (note <>) <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left failure -> submittedBy >>= \submitted -> registerRefusal submitted failure fields

{- | Book a registration over the openers given: the Koios one is the one used, and the reports name the
provider. The writer of the final failure report is given: each line of it goes through the writer, which
is how a test reaches the instants inside that report.
-}
runRegistryRegisterOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryRegisterSettings -> IO ()
runRegistryRegisterOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry register" (rgSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    let counterpart = TheProvider
    opened <- openSignerFor "register" (rgProvider settings) (rgSigner settings)
    primary <- loadPrimaryBlueprint (rgBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "register" (rgBlueprint settings) (koiosAccessOf (rgProvider settings) opened) primary (rgRegistry settings)
    let blueprint = primary
    export <- readExport identity (rgKliExport settings)
    putStrLn
        "ckeri: this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped"
    hFlush stdout
    withKoios openers (rgProvider settings) opened $ \(runtime, payer) -> do
        outcome <-
            registerRegistration
                runtime
                (printRegisterEvent counterpart (bookingWidth (riApplicationParameters identity)))
                RegisterRequest
                    { registerBlueprint = blueprint
                    , registerIdentity = identity
                    , registerRecord = record
                    , registerExport = export
                    , registerPayer = payer
                    , registerDeposit = rgDeposit settings
                    }
        case outcome of
            Right _ -> pure ()
            Left failure -> do
                mapM_ errLine (renderRegisterFailureFor counterpart failure)
                exitFailure

printRegisterEvent :: Counterpart -> Integer -> RegisterEvent -> IO ()
printRegisterEvent counterpart intended event = mapM_ putStrLn (registerEventLines counterpart intended event) >> hFlush stdout

-- | What a booking reports as it happens, line by line: the lines of the old report and, as a receipt's fields, the same labels.
registerEventLines :: Counterpart -> Integer -> RegisterEvent -> [String]
registerEventLines counterpart intended = \case
    PremintSettledForBooking{eventTransaction = txId, eventProof = proof, eventFee = fee} ->
        [ "premint-transaction: " <> T.unpack (renderTransactionId txId)
        , "proof-output: " <> renderTxIn proof
        , "premint-fee: " <> show fee
        ]
    BookingWindow{eventPlan = plan, eventDeadline = deadline} ->
        let slots (SlotNo n) = show n
         in [ "validity-interval-slots: " <> slots (lowerSlot plan) <> ".." <> slots (upperSlot plan)
            , "validity-interval-ms: " <> show (lowerPosixMs plan) <> ".." <> show (upperPosixMs plan)
            , "intended-width-ms: " <> show intended
            , "actual-width-ms: " <> show (upperPosixMs plan - lowerPosixMs plan)
            , "deadline-ms: " <> show deadline
            ]
    BookingSubmitting{eventTransaction = txId, eventTimeLeftMs = left} ->
        [ forCounterpart counterpart ("handing booking " <> T.unpack (renderTransactionId txId) <> " to the node")
        , "time-left-ms: " <> show left
        ]
    BookingSettled{eventTransaction = txId, eventOutput = output, eventFee = fee} ->
        [ "booking-transaction: " <> T.unpack (renderTransactionId txId)
        , "booking-output: " <> renderTxIn output
        , "booking-fee: " <> show fee
        ]

renderRegisterFailure :: RegisterFailure -> [String]
renderRegisterFailure = renderRegisterFailureFor TheNode

-- | The report of a failed booking, as it reads for the other end of the chain.
renderRegisterFailureFor :: Counterpart -> RegisterFailure -> [String]
renderRegisterFailureFor counterpart =
    map (forCounterpart counterpart) . \case
        RegisterRefused refusal ->
            ["ckeri: registry register " <> phrase Command <> ": " <> renderRefusal refusal, zeroSpend]
        -- the evaluation of a transaction refused it, at the redeemer purpose the evaluator named: the command did not pre-empt it
        RegisterTransaction (EvaluationFailed message) ->
            [ "ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the booking: " <> evidence message
            , zeroSpend
            ]
        RegisterTransaction failure@(SettledReportInterrupted _ message) ->
            ["ckeri: registry register settled; the command was cut short after that: " <> evidence message]
                <> failureRow "booking" failure
        RegisterTransaction failure ->
            renderSubmitFailure "registry register" "premint" False failure
                <> [zeroSpend | knownNothingSpent failure]
        -- a refusal of the command after the premint settled: the premint landed, the booking was not built
        RegisterRefusedAfterPremint premintId proofIn refusal ->
            premintLanded premintId proofIn StaysWithController
                <> ["ckeri: registry register stopped, refused by the command before building the booking: " <> renderRefusal refusal, "the booking was not built"]
        -- the run stopped between the premint and the booking: the report failed, no booking exists
        RegisterStoppedAfterPremint premintId proofIn message ->
            ["ckeri: registry register stopped after the premint settled, before the booking was built: " <> evidence message]
                <> premintLanded premintId proofIn StaysWithController
                <> ["the booking was not built"]
        -- the premint of the hash proof settled and the booking stopped: what landed, and what did not
        RegisterAfterPremint _ _ failure@(SettledReportInterrupted _ message) ->
            ["ckeri: registry register settled; the command was cut short after that: " <> evidence message]
                <> failureRow "booking" failure
        RegisterAfterPremint premintId proofIn failure ->
            bookingStopped failure
                <> premintLanded premintId proofIn (maybe StaysWithController MayBeSpent (bookingMayHaveLanded failure))
                <> ["the booking was not submitted" | knownNothingSpent failure]
  where
    bookingStopped = \case
        EvaluationFailed message ->
            ["ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the booking: " <> evidence message]
        failure -> renderSubmitFailure "registry register" "booking" True failure
    -- the booking was handed over and not seen to settle: the proof output is spent if it landed, which is not known
    bookingMayHaveLanded = \case
        HandoffUnconfirmed txId _ -> Just txId
        NotObserved txId _ -> Just txId
        _ -> Nothing
    premintLanded premintId proofIn custody =
        [ "the premint of the hash proof settled: "
            <> T.unpack (renderTransactionId premintId)
            <> " (its fee is spent, as the premint-fee line above says); the proof output "
            <> renderTxIn proofIn
            <> case custody of
                StaysWithController -> " stays with the controller"
                MayBeSpent bookingId ->
                    " is spent if the booking " <> T.unpack (renderTransactionId bookingId) <> " landed; whether it landed is not known: reconcile it by that transaction's identifier before using the proof output again"
        ]
    -- nothing of this command reached the node: it was refused, failed before signing or was signed and never handed over
    knownNothingSpent = \case
        BuildRefused _ -> True
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        SigningRefused _ -> True
        NodeFailed _ -> True
        NotHandedOver _ _ -> True
        _ -> False

-- ---------------------------------------------------------------------
-- fold
-- ---------------------------------------------------------------------

{- | Fold the booked requests through Singular's write path, those named with @--pending@ or, when none is named, those Singular's discovery finds on the chain; the registry's state is rebuilt from the public history of
its state token and never supplied. The one output is Singular's receipt: the fold's transaction, its fee, the checkpoint outputs it delivered and
what it left.
-}
runRegistryFold :: RegistryFoldSettings -> IO ()
runRegistryFold = runRegistryFoldWith productionResolver productionWriter

-- | The fold command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryFoldWith :: RegistryResolver -> RegistryWriter -> RegistryFoldSettings -> IO ()
runRegistryFoldWith resolver writer settings = do
    refuseTakenBundleOf "registry fold" (rfSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    pendings <- either dieZero pure (traverse (parseRequestReference . T.unpack) (rfPending settings))
    opened <- openSignerFor "fold" (rfProvider settings) (rfSigner settings)
    primary <- loadPrimaryBlueprint (rfBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "fold" (rfBlueprint settings) (koiosAccessOf (rfProvider settings) opened) primary (rfRegistry settings)
    let blueprint = primary
    writer "registry fold" opened (rfProvider settings) (rfConfirmTimeout settings) (rfRegistry settings) $ \koios runtime payer -> do
        outcome <-
            foldNamed
                koios{openedRuntime = runtime}
                (\_ -> pure ())
                NamedFoldInput
                    { namedBlueprint = blueprint
                    , namedIdentity = identity
                    , namedRecord = record
                    , namedPending = pendings
                    , namedPayer = payer
                    }
        case outcome of
            Left stop -> foldRefusal stop
            Right done -> pure (namedDoneFields done)

-- | What a settled fold says as a receipt's fields: the transaction, what it paid, what it folded (the outputs of the fold are named, the checkpoint among them), what it skipped and what it left.
namedDoneFields :: NamedFoldDone -> [(Text, Value)]
namedDoneFields done =
    [ ("registry-state", toJSON ("rebuilt from the public history of its state token" :: String))
    , ("fold-transaction", toJSON (T.unpack (renderTransactionId (transactionId tx))))
    , ("fold-fee", toJSON (show (feeOf tx)))
    , ("left", toJSON (show (doneLeft done)))
    , ("folded", toJSON [object ["output" .= renderTxIn (foldedRef folded), "kind" .= foldedKind folded, "key" .= hex (foldedKeyBytes folded)] | folded <- doneFolded done])
    , ("skipped", toJSON [object ["output" .= renderTxIn ref, "reason" .= reason] | (ref, reason) <- doneSkipped done])
    ]
        <> [("fold-outputs", toJSON [renderTxIn (TxIn (transactionId tx) (TxIx index)) | (index, _) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))])]
  where
    tx = doneTransaction done

{- | Fold the booked requests, named with @--pending@ or discovered on the chain, over the openers given: the Koios one is the one used. The
registry's state is rebuilt from the public history of its state token and never supplied.
-}
runRegistryFoldOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryFoldSettings -> IO ()
runRegistryFoldOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry fold" (rfSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    runFoldFromHistory errLine resolver openers settings

-- | Print what a fold reports as it happens, to a handle, each line flushed when written.
printFoldEvent :: Handle -> FoldEvent -> IO ()
printFoldEvent out = \case
    SnapshotChecked{eventRoot = root} -> do
        hPutStrLn out ("snapshot-root: " <> hex root)
        hFlush out
    FoldHandingOff{eventTransaction = txId} -> do
        hPutStrLn out ("handing fold " <> T.unpack (renderTransactionId txId) <> " to the node")
        hFlush out
    FoldSettled{eventTransaction = txId, eventHolding = holding, eventFee = fee} -> do
        hPutStrLn out ("fold-transaction: " <> T.unpack (renderTransactionId txId))
        hPutStrLn out ("checkpoint-output: " <> renderTxIn holding)
        hPutStrLn out ("fold-fee: " <> show fee)
        hFlush out

{- | What a fold that stopped tells the person running it: why, how far the transaction it signed
got, the registry state the node last confirmed, and that nothing is retried.
-}
renderFoldStopped :: FoldStopped -> [String]
renderFoldStopped stopped = map (forCounterpart TheNode) (renderFoldBody stopped <> [zeroSpend | null (stoppedFoldAttempt stopped)])

renderFoldBody :: FoldStopped -> [String]
renderFoldBody stopped
    | Just (Attempt _ (SettledOnChain _)) <- stoppedFoldAttempt stopped =
        [ "ckeri: registry fold settled; the command was cut short after that: " <> causeText
        ]
            <> details
    | otherwise =
        case stoppedCause stopped of
            FoldRefused refusal
                | landedNothing
                , isWindowRow refusal ->
                    ["ckeri: registry fold " <> phrase Command <> " at the window check: " <> renderRefusal refusal] <> waitHint refusal
                | landedNothing ->
                    ["ckeri: registry fold " <> phrase Command <> ", before any window check: " <> renderRefusal refusal]
            FoldRefused refusal -> ["ckeri: registry fold stopped, " <> phrase Command <> ": " <> renderRefusal refusal] <> details
            FoldNodeFailed message
                | Just _ <- stoppedFoldAttempt stopped -> [foldHandoffStage message] <> details
                | otherwise ->
                    ["ckeri: registry fold stopped, the node could not be read: " <> message]
            FoldTransaction failure
                | HandoffUnconfirmed _ message <- failure
                , Just _ <- stoppedFoldAttempt stopped ->
                    [foldHandoffStage message] <> details
                | otherwise ->
                    renderSubmitFailure "registry fold" "fold" False failure <> details
  where
    landedNothing = null (stoppedFoldAttempt stopped)
    isWindowRow = \case
        DeadlineReached{} -> True
        TimeEvidenceConflicts{} -> True
        NoFoldSlotRemains{} -> True
        NoIntervalYet{} -> True
        _ -> False
    -- nothing was spent: running the command again after the next block is possible
    waitHint = \case
        NoIntervalYet{} -> ["the command can be run again after the next block"]
        _ -> []
    causeText = case stoppedCause stopped of
        FoldNodeFailed message -> message
        other -> show other
    foldHandoffStage message =
        "ckeri: registry fold stopped at the handoff of the fold to the node: " <> message
    details =
        concat [attemptRows "fold" attempt | Just attempt <- [stoppedFoldAttempt stopped]]
            <> [ "node-confirmed-state: " <> renderTxIn ref <> maybe "" ((" root " <>) . hex) root
               | Just (ref, root) <- [stoppedConfirmed stopped]
               ]
            <> ["not retried: no transaction is sent again by this command"]

-- ---------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------

phrase :: Boundary -> String
phrase = \case
    Unsettled -> "not seen to settle"
    boundary -> "refused by " <> renderBoundary boundary

-- | What a command that sent nothing says: the check it can make, and that it cost nothing.
zeroSpend :: String
zeroSpend = "nothing was submitted; nothing was spent"

{- | What is known of a transaction that was signed, by how far it got. The wording is the
whole of what the evidence supports: a handoff that began and whose outcome is unknown is
never called a submission and never called not submitted.
-}
attemptRow :: String -> Attempt -> String
attemptRow kind (Attempt txId status) = case status of
    NotHandedToNode -> label <> " was not handed to the node"
    HandoffUnknown -> label <> " may or may not have reached the node; check it before spending again"
    RefusedByNode reason -> label <> " was refused by the node: " <> evidence (reasonText reason) <> "; it is not on chain"
    AcceptedByNode -> label <> " was accepted by the node and is not seen on chain; check it before spending again"
    SettledOnChain _ -> label <> " was seen to settle"
  where
    label = kind <> " " <> T.unpack (renderTransactionId txId)

-- | The lines that say how far a transaction got: one row, and for one seen to settle its receipt.
attemptRows :: String -> Attempt -> [String]
attemptRows kind attempt@(Attempt txId status) = case status of
    SettledOnChain settled ->
        [ kind <> "-transaction: " <> T.unpack (renderTransactionId txId)
        , receiptOutput kind <> ": " <> renderTxIn (TxIn txId (TxIx 0))
        , kind <> "-fee: " <> show (feeOf settled)
        ]
    _ -> [attemptRow kind attempt]
  where
    receiptOutput = \case
        "fold" -> "checkpoint-output"
        "return" -> "refund-output"
        "booking" -> "booking-output"
        other -> other <> "-output"

-- | The row of a failure that carries the transaction it is about.
failureRow :: String -> SubmitError -> [String]
failureRow kind = \case
    NotHandedOver txId _ -> [attemptRow kind (Attempt txId NotHandedToNode)]
    HandoffUnconfirmed txId _ -> [attemptRow kind (Attempt txId HandoffUnknown)]
    SubmissionRefused txId reason -> [attemptRow kind (Attempt txId (RefusedByNode reason))]
    NotObserved txId _ -> [attemptRow kind (Attempt txId AcceptedByNode)]
    SettledReportInterrupted settled _ -> attemptRows kind (Attempt (transactionId settled) (SettledOnChain settled))
    _ -> []

renderSubmitFailure :: String -> String -> Bool -> SubmitError -> [String]
renderSubmitFailure command kind premintSettled failure =
    ["ckeri: " <> command <> " stopped, " <> how <> ": " <> cause]
        <> failureRow kind failure
  where
    notSubmitted = "the " <> kind
    -- what is said of where it stopped: after a settled premint nothing is "before any transaction",
    -- and a node that could not be read refused nothing
    how = case (failure, submitBoundary failure) of
        (NodeFailed _, _) -> "the node could not be read"
        (_, Command) | premintSettled -> "refused by the command after the premint settled: " <> notSubmitted <> " was not submitted"
        (_, boundary) -> phrase boundary
    cause = case failure of
        BuildRefused refusal -> "build-refused: " <> evidence (show refusal)
        EvaluationFailed message -> "evaluation-failed: " <> evidence message
        PurposesDiffer message -> "purposes-differ: " <> evidence message
        BudgetExceeded over note ->
            "budget-exceeded: "
                <> renderBudgetOver over
                <> maybe "" (("; " <>) . renderDenominatorNote kind) note
                <> "; the "
                <> kind
                <> " was not submitted"
        SigningRefused message -> "signing-refused: " <> evidence message
        SubmissionRefused _ reason -> "submission-refused: " <> evidence (reasonText reason)
        NotHandedOver _ message -> "not-handed-over: " <> evidence message
        HandoffUnconfirmed _ message -> "handoff-unconfirmed: " <> evidence message
        NotObserved _ message -> "not-observed: " <> evidence message
        SettledReportInterrupted _ message -> "settled-report-interrupted: " <> evidence message
        NodeFailed message -> "node-failed: " <> evidence message

{- | What the threshold spells against the limit stated for the operation. The decimal digits are those of the integer; the signed text is
longer when it is written with leading zeros. The limit is stated conservatively, and no cause beyond the memory dimension being over is
claimed.
-}
renderDenominatorNote :: String -> DenominatorNote -> String
renderDenominatorNote kind (DenominatorNote digits signedBytes stated) =
    "the threshold's longest denominator has "
        <> show digits
        <> " decimal digits as an integer and its longest signed threshold text is "
        <> show signedBytes
        <> " bytes; a "
        <> operation
        <> " above "
        <> show stated
        <> " denominator digits is stated as not fitting at the margin the builder declares (measured on the local chain; larger ones settled in some runs)"
  where
    -- the advance settles a rotation: the limit is stated for the rotation
    operation = if kind == "advance" then "rotation" else kind

renderRefusal :: Refusal -> String
renderRefusal = \case
    DeploymentDisagrees message -> "deployment-disagrees: " <> message
    ReferenceOutputsMissing refs -> "reference-outputs-missing: " <> unwords (map renderTxIn refs)
    IneligibleInception reason -> "ineligible inception: " <> reason
    AlreadyRegistered key -> "already registered in this registry: the active token of " <> hex key <> " stands at the checkpoint validator's address"
    BookingDepositBelowFloor deposit parts ->
        "deposit-below-floor: the requested deposit of "
            <> show deposit
            <> " lovelace is below the registry's initial floor of "
            <> show (depositFloorTotal parts)
            <> " lovelace (minimum ADA "
            <> show (floorMinimumAda parts)
            <> " + checkpoint deposit "
            <> show (floorCheckpointDeposit parts)
            <> " + freeze bond "
            <> show (floorFreezeBond parts)
            <> " + one premium "
            <> show (floorPremium parts)
            <> "); nothing was staged, signed or sent"
    BookingWidthBelowSlotLength width slot ->
        "booking-width-below-slot-length: the registry's booking width " <> show width <> " ms is shorter than a slot of " <> show slot <> " ms"
    StaleOrUnavailableRegistryState (Just root) ->
        "stale or unavailable registry state: the snapshot is not the registry state the node holds (the node holds root " <> hex root <> ")"
    StaleOrUnavailableRegistryState Nothing ->
        "stale or unavailable registry state: the node holds no output with the registry's state token"
    RegistryHoldsKey key -> "the registry already holds this key: " <> hex key
    DeadlineReached deadline ->
        "deadline-reached: the timing condition for a return can be met from " <> show deadline <> " ms [W1]"
    TimeEvidenceConflicts now deadline tipStart ->
        "time-evidence-conflicts [W2]: the chain's tip slot starts at " <> show tipStart <> " ms, the machine reads " <> show now <> " ms and the request's deadline is " <> show deadline <> " ms; these readings leave current return eligibility undetermined"
    NoFoldSlotRemains deadline ->
        "no-fold-slot-remains [W3]: no whole slot is left before the request's deadline, " <> show deadline <> " ms; a return is possible from " <> show deadline <> " ms"
    NoIntervalYet deadline now ->
        "no-interval-yet [W4]: no validity interval can be formed now: the node's forecast ends at or before the slot the machine's clock (" <> show now <> " ms) is in; the deadline is " <> show deadline <> " ms"
    NoBookingIntervalYet now ->
        "no-interval-yet: the node's forecast shows no slot to book in at the machine's clock (" <> show now <> " ms)"
    DeadlineNotReached deadline tipStart now ->
        "deadline-not-reached: the request's deadline is " <> show deadline <> " ms, the chain's tip slot starts at " <> show tipStart <> " ms and the machine reads " <> show now <> " ms; the request can be returned from " <> show deadline <> " ms"
    NoReturnSlotYet tipStart ->
        "no-return-slot-yet: the chain's tip slot starts at " <> show tipStart <> " ms, at or after the deadline, and the node's forecast shows no slot after it to return in"
    RequestRefundUnreadable ref ->
        "request-refund-unreadable: the refund address of " <> renderTxIn ref <> " is not an address of this network; nothing is paid to a guess"
    RequestUnavailable ref -> "request-unavailable: " <> renderTxIn ref <> " is not an output the node holds unspent"
    RequestIsNotARegistration ref -> "request-is-not-a-registration: " <> renderTxIn ref
    RequestHasNoApproval ref -> "request-has-no-approval: " <> renderTxIn ref <> " holds the datum of a request and not the approval the booking minted"
    RequestIsForAnotherRegistry ref -> "request-is-for-another-registry: " <> renderTxIn ref

renderTxIn :: TxIn -> String
renderTxIn (TxIn txId (TxIx index)) = T.unpack (renderTransactionId txId) <> "#" <> show index

hex :: ByteString -> String
hex = B8.unpack . convertToBase Base16

-- | Stop with a named reason before anything was submitted: nothing was spent.
dieZero :: String -> IO a
dieZero message = hPutStrLn stderr ("ckeri: " <> message) >> hPutStrLn stderr zeroSpend >> exitFailure

-- ---------------------------------------------------------------------
-- Inputs
-- ---------------------------------------------------------------------

{- | Read the two files of a registry, of either version, at the entry point of a command. A record of the
earlier development form is read and refused here, by name and in plain words, before a provider is opened:
this version builds no transaction for it.
-}

{- | How a command that acts on a registry gets the deployment its token names: the release identity and the references, from the primary blueprint
and the token alone. The production resolver reads the chain; a test hands in the registry it knows.
-}
type RegistryResolver = KoiosAccess -> Blueprint -> Asset -> IO (Either String (ReleaseIdentity, ReferenceRecord))

{- | A command that a provider failure stopped before the write phase: it ends, as one that failed inside the write does, with the receipt of the failure (the summary at a terminal) and the
exit status of its class.
-}
endUnavailable :: Text -> CommandFailure -> IO a
endUnavailable command failure = do
    code <- withCommandTracing $ \tracer -> finishNaming [] tracer command Nothing (throwIO failure)
    exitWith code

-- | The deployment the token names, or the command stops by name before anything is read or spent.
resolveRegistryFor :: RegistryResolver -> String -> FilePath -> KoiosAccess -> Blueprint -> Asset -> IO (ReleaseIdentity, ReferenceRecord)
resolveRegistryFor resolver operation blueprintPath access blueprint token =
    handleJust unavailable (endUnavailable ("registry " <> T.pack operation)) (resolver access blueprint token)
        >>= either (\why -> dieZero (operation <> ": " <> replaceFile why)) pure
  where
    unavailable failure@(CommandFailure NodeUnavailable _ _) = Just failure
    unavailable _ = Nothing
    replaceFile = T.unpack . T.replace (T.pack blueprintFilePlaceholder) (T.pack blueprintPath) . T.pack

{- | The production resolver: the derivation of the registry's deployment from the chain by its state token, from the provider alone. A token the chain does not
resolve, or a registry of an earlier generation, is refused by name before anything is built or spent.
-}
productionResolver :: RegistryResolver
productionResolver access blueprint token =
    openKoios (\_ -> pure ()) access >>= \case
        Left failure -> pure (Left (renderKoiosStartFailure failure))
        Right opened -> resolverOverAccess (koiosDerivationAccess opened) access blueprint token

-- | The resolver over what the chain answers: the derivation of the deployment from the blueprint and the token, its refusals in the words the commands print.
resolverOverAccess :: DerivationAccess -> RegistryResolver
resolverOverAccess chain _access blueprint token =
    either (Left . renderDerivationRefusal) Right <$> deriveDeployment chain blueprint token

readExport :: ReleaseIdentity -> FilePath -> IO InceptionExport
readExport identity path = do
    bytes <- try @IOException (BS.readFile path)
    case bytes of
        Left failure -> dieZero ("kli-export-invalid: " <> path <> ": " <> show failure)
        Right stream -> either (dieZero . (("kli-export-invalid: " <> path <> ": ") <>)) pure $
            case riMaxEquivocators identity of
                Nothing -> parseInceptionExport stream
                Just bound -> (\(opening, _, _) -> opening) <$> replayJointExport bound stream

-- | A booking output as @<transaction id>#<index>@.
parseRequestReference :: String -> Either String TxIn
parseRequestReference text = case break (== '#') text of
    (transaction, '#' : index)
        | [(n, "")] <- reads index
        , n >= 0 && n <= (65_535 :: Integer)
        , Right bytes <- convertFromBase Base16 (B8.pack transaction)
        , Just hash <- hashFromBytes bytes ->
            Right (TxIn (TxId (unsafeMakeSafeHash hash)) (TxIx (fromInteger n)))
    _ -> Left ("request-reference-invalid: " <> text <> " is not <transaction id>#<index>, an index from 0 to 65535")

{- | The opener the commands ship for Koios: the signing key is checked by name against the paying
address, then the instance is built over the live transport, which reads the token from its file.
Every handoff it makes is reported as it ends. Anything that fails before the operation is handed
the runtime ends in a named outcome with nothing submitted and nothing spent.
-}
openRegistryKoios :: KoiosOpener
openRegistryKoios access use = do
    payer <- either dieZero pure (decodePaymentAddress (koiosFundingAddress access))
    refuseExternalSigner (koiosSigningKey access)
    opened <- openKoiosRuntime printHandoffReport access
    runtime <- either (dieZero . renderKoiosStartFailure) pure opened
    use (runtime, payer)

-- | The openers the five commands ship: Koios only. The node field is part of the type and is never reached.
shippedOpeners :: Openers
shippedOpeners =
    Openers
        { openersNode = \_ _ -> dieZero "node-socket-not-used: the registry commands run on a Koios provider (--koios-url)"
        , openersKoios = openRegistryKoios
        , openersKoiosFold = openRegistryKoiosFold
        }

{- | An external signer signs elsewhere: the run writes an unsigned bundle for it, which is the staged run
and is not built in this version. It is refused by name before anything is read or built.
-}
refuseExternalSigner :: Signer -> IO ()
refuseExternalSigner = \case
    SignerExternal{} -> dieZero "external-signing-not-built: --wallet-address with --bundle needs the staged run that writes the unsigned bundle, which this version does not carry; sign with --vault or --wallet-skey"
    _ -> pure ()

-- ---------------------------------------------------------------------
-- return
-- ---------------------------------------------------------------------

-- | Everything @ckeri registry return@ is given: the files, the provider, the request and who pays.
data RegistryReturnSettings = RegistryReturnSettings
    { rnBlueprint :: !FilePath
    , rnProvider :: !ProviderSettings
    , rnSigner :: !Signer
    , rnConfirmTimeout :: !(Maybe Int)
    , rnRegistry :: !Asset
    , rnRequest :: !Text
    }
    deriving stock (Show, Eq)

{- | Return a booked request through Singular's write path: what the request's own datum and output say is paid to the refund address it names,
whoever runs the command; the one output is Singular's receipt.
-}
runRegistryReturn :: RegistryReturnSettings -> IO ()
runRegistryReturn = runRegistryReturnWith productionResolver

-- | The return command over the resolver it is given: the packaged command is this with the production one.
runRegistryReturnWith :: RegistryResolver -> RegistryReturnSettings -> IO ()
runRegistryReturnWith resolver settings = do
    refuseTakenBundleOf "registry return" (rnSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "return" (rnProvider settings) (rnSigner settings)
    primary <- loadPrimaryBlueprint (rnBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "return" (rnBlueprint settings) (koiosAccessOf (rnProvider settings) opened) primary (rnRegistry settings)
    let blueprint = primary
    request <- either dieZero pure (parseRequestReference (T.unpack (rnRequest settings)))
    writeRegistry "registry return" opened (rnProvider settings) (rnConfirmTimeout settings) (rnRegistry settings) $ \_ _ runtime payer -> do
        reported <- newIORef []
        outcome <-
            returnBookedRequest
                runtime
                (\event -> modifyIORef' reported (<> returnEventLines TheProvider event))
                ReturnInput
                    { returnBlueprint = blueprint
                    , returnIdentity = identity
                    , returnRecord = record
                    , returnRequestOutput = request
                    , returnPayerAddress = payer
                    }
        fields <- fieldsOfLines <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left stopped -> returnRefusal stopped fields

{- | Return a booked request over the openers given: the Koios one is the one used. What the request's own
datum and output say is paid to the refund address it names, whoever runs the command.
-}
runRegistryReturnOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryReturnSettings -> IO ()
runRegistryReturnOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry return" (rnSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    let counterpart = TheProvider
    opened <- openSignerFor "return" (rnProvider settings) (rnSigner settings)
    primary <- loadPrimaryBlueprint (rnBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "return" (rnBlueprint settings) (koiosAccessOf (rnProvider settings) opened) primary (rnRegistry settings)
    let blueprint = primary
    request <- either dieZero pure (parseRequestReference (T.unpack (rnRequest settings)))
    withKoios openers (rnProvider settings) opened $ \(runtime, payer) -> do
        outcome <-
            returnBookedRequest
                runtime
                (printReturnEventFor counterpart stdout)
                ReturnInput
                    { returnBlueprint = blueprint
                    , returnIdentity = identity
                    , returnRecord = record
                    , returnRequestOutput = request
                    , returnPayerAddress = payer
                    }
        case outcome of
            Left stopped -> do
                mapM_ errLine (renderReturnStoppedFor counterpart stopped)
                exitFailure
            Right _ -> pure ()

-- | Print what a return reports as it happens, to a handle, each line flushed when written.
printReturnEvent :: Handle -> ReturnEvent -> IO ()
printReturnEvent = printReturnEventFor TheNode

-- | The same, as it reads for the other end of the chain.
printReturnEventFor :: Counterpart -> Handle -> ReturnEvent -> IO ()
printReturnEventFor counterpart out event = mapM_ (hPutStrLn out) (returnEventLines counterpart event) >> hFlush out

-- | What a return reports as it happens, line by line.
returnEventLines :: Counterpart -> ReturnEvent -> [String]
returnEventLines counterpart = \case
    ReturnPlanned{plannedRequest = request, plannedRefundAddress = refundTo, plannedRefundLovelace = refund, plannedTipLovelace = tip, plannedPlan = plan, plannedDeadline = deadline} ->
        let slots (SlotNo n) = show n
         in [ "return-request: " <> renderTxIn request
            , "refund-address: " <> renderAddress refundTo
            , "refund-lovelace: " <> show refund
            , "tip-lovelace: " <> show tip
            , "validity-interval-slots: " <> slots (lowerSlot plan) <> ".." <> slots (upperSlot plan)
            , "validity-interval-ms: " <> show (lowerPosixMs plan) <> ".." <> show (upperPosixMs plan)
            , "deadline-ms: " <> show deadline
            ]
    ReturnHandingOff{handingOffTransaction = txId} ->
        [forCounterpart counterpart ("handing return " <> T.unpack (renderTransactionId txId) <> " to the node")]
    ReturnSettled{settledTransaction = txId, settledRefundOutput = refundOutput, settledFee = fee} ->
        [ "return-transaction: " <> T.unpack (renderTransactionId txId)
        , "refund-output: " <> renderTxIn refundOutput
        , "return-fee: " <> show fee
        ]

-- | An address as the bech32 text of its bytes, with the human-readable part of its network.
renderAddress :: Addr -> String
renderAddress address = case Bech32.humanReadablePartFromText prefix of
    -- the strict encoder stops at 90 characters, and an address with a stake part is longer: the
    -- lenient one has no such limit, and 'decodePaymentAddress' reads it back
    Right hrp -> T.unpack (Bech32.encodeLenient hrp (Bech32.dataPartFromBytes (serialiseAddr address)))
    Left failure -> error (show failure)
  where
    prefix = case getNetwork address of
        Mainnet -> "addr"
        Testnet -> "addr_test"

{- | What a return that stopped tells the person running it: why, how far its transaction got,
and that nothing is retried.
-}
renderReturnStopped :: ReturnStopped -> [String]
renderReturnStopped = renderReturnStoppedFor TheNode

-- | The same, as it reads for the other end of the chain: on Koios the handoff may have sent the same signed bytes again, so nothing is said of sending nothing again.
renderReturnStoppedFor :: Counterpart -> ReturnStopped -> [String]
renderReturnStoppedFor counterpart stopped = map (forCounterpart counterpart) (body <> [zeroSpend | nothingSpent])
  where
    attempt = returnAttempt stopped
    -- nothing left the command: no transaction was signed, or it was signed and never handed over
    nothingSpent = all (\(Attempt _ status) -> status == NotHandedToNode) attempt
    notRetried = [retried | Just _ <- [attempt]]
    retried = case counterpart of
        TheNode -> "not retried: no transaction is sent again by this command"
        TheProvider -> "not retried: no other transaction is built, signed or sent by this command; the handoff report counts the attempts that sent the same signed bytes again"
    body
        | Just settled@(Attempt _ (SettledOnChain _)) <- attempt =
            ["ckeri: registry return settled; the command was cut short after that: " <> evidence causeText]
                <> attemptRows "return" settled
                <> notRetried
        | otherwise = case returnCause stopped of
            ReturnRefused refusal ->
                ["ckeri: registry return " <> phrase Command <> ": " <> renderRefusal refusal] <> waitHint refusal
            ReturnNodeFailed message ->
                ["ckeri: registry return stopped, the node could not be read: " <> evidence message]
                    <> maybe [] (\held -> [attemptRow "return" held]) attempt
                    <> notRetried
            ReturnReportFailed message ->
                ["ckeri: registry return stopped, the report could not be written: " <> evidence message]
                    <> maybe [] (\held -> [attemptRow "return" held]) attempt
                    <> notRetried
            ReturnTransaction failure ->
                renderSubmitFailure "registry return" "return" False failure <> notRetried
    causeText = case returnCause stopped of
        ReturnNodeFailed message -> message
        ReturnReportFailed message -> message
        ReturnTransaction (SettledReportInterrupted _ message) -> message
        other -> show other
    -- nothing was spent: running the command again after the next block is possible
    waitHint = \case
        NoReturnSlotYet{} -> ["the command can be run again after the next block"]
        _ -> []

{- | The signer the command line named, opened, or the stop before any transaction: the refusal is made by
the command, and nothing was submitted.
-}
openSignerFor :: String -> ProviderSettings -> Signer -> IO OpenedSigner
openSignerFor verb provider signer =
    openSigner (providerMagic provider) signer
        >>= either (\refusal -> dieZero ("registry " <> verb <> " " <> phrase Command <> ": " <> renderSignerRefusal refusal)) pure

-- | What the report may say of the proof output the premint left, once the booking stopped.
data ProofCustody
    = -- | the booking never reached the node, or was refused: the output is unspent
      StaysWithController
    | -- | the booking was handed over and not seen to settle: it spends the proof output if it landed
      MayBeSpent !TxId

-- ---------------------------------------------------------------------
-- fold from public history
-- ---------------------------------------------------------------------

-- | The opener the fold ships for Koios: the key is checked against the paying address, then the runtime and the session.
openRegistryKoiosFold :: KoiosFoldOpener
openRegistryKoiosFold access use = do
    payer <- either dieZero pure (decodePaymentAddress (koiosFundingAddress access))
    refuseExternalSigner (koiosSigningKey access)
    opened <- openKoios printHandoffReport access
    session <- either (dieZero . renderKoiosStartFailure) pure opened
    use session payer

{- | The fold on a provider that serves public history: the registry's state is rebuilt from that
history, never supplied; the booked requests named with @--pending@, or found by Singular's discovery when none is named, are read and authenticated from their
public outputs; the batch, its validity window and its balance are public Singular's. A provider
that cannot give the whole history stops the command before anything is signed.
-}
runFoldFromHistory :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryFoldSettings -> IO ()
runFoldFromHistory errLine resolver openers settings = do
    pendings <- either dieZero pure (traverse (parseRequestReference . T.unpack) (rfPending settings))
    opened <- openSignerFor "fold" (rfProvider settings) (rfSigner settings)
    primary <- loadPrimaryBlueprint (rfBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "fold" (rfBlueprint settings) (koiosAccessOf (rfProvider settings) opened) primary (rfRegistry settings)
    let blueprint = primary
    putStrLn ("registry-state: rebuilt from the public history of its state token; requests " <> (if null pendings then "found by Singular's discovery on the chain" else "named: " <> show (length pendings)))
    hFlush stdout
    announced <- newIORef Nothing
    openersKoiosFold openers (koiosAccessOf (rfProvider settings) opened) $ \session payer -> do
        outcome <-
            foldNamed
                session
                (announceAttempt announced)
                NamedFoldInput
                    { namedBlueprint = blueprint
                    , namedIdentity = identity
                    , namedRecord = record
                    , namedPending = pendings
                    , namedPayer = payer
                    }
        case outcome of
            Left stop -> do
                mapM_ errLine (renderNamedStop stop)
                exitFailure
            Right done -> printNamedDone done
  where
    -- a signed transaction is announced to the person running the command once, before it is handed over
    announceAttempt announced = \case
        Attempt txId NotHandedToNode -> do
            before <- readIORef announced
            when (before /= Just txId) $ do
                writeIORef announced (Just txId)
                putStrLn ("handing fold " <> T.unpack (renderTransactionId txId) <> " to the provider")
                hFlush stdout
        _ -> pure ()

-- | What a settled fold says: the transaction, what it paid, what it folded, and what it left.
printNamedDone :: NamedFoldDone -> IO ()
printNamedDone done = do
    let tx = doneTransaction done
    putStrLn ("fold-transaction: " <> T.unpack (renderTransactionId (transactionId tx)))
    putStrLn ("fold-fee: " <> show (feeOf tx))
    forM_ (doneFolded done) $ \folded ->
        putStrLn ("folded: " <> renderTxIn (foldedRef folded) <> " " <> foldedKind folded <> " key " <> hex (foldedKeyBytes folded))
    forM_ (doneSkipped done) $ \(ref, reason) ->
        putStrLn ("skipped: " <> renderTxIn ref <> " " <> reason)
    putStrLn ("left: " <> show (doneLeft done))
    hFlush stdout

{- | What a fold that stopped tells the person running it: why, how far the transaction it signed
got, and that nothing is retried.
-}
renderNamedStop :: NamedFoldStop -> [String]
renderNamedStop =
    map (forCounterpart TheProvider) . \case
        NamedFilesRefused refusal ->
            ["ckeri: registry fold " <> phrase Command <> ", before anything was read of the registry: " <> renderRefusal refusal, zeroSpend]
        NamedReadFailed message ->
            ["ckeri: registry fold stopped, the node could not be read: " <> message, zeroSpend]
        NamedNotAcquired message ->
            ["ckeri: registry fold stopped, the chain could not be read as one session: " <> message, zeroSpend]
        NamedFoldRefused reason observed ->
            ["ckeri: registry fold refused before anything was submitted: " <> reason]
                <> [ "skipped: " <> renderTxIn ref <> " " <> why
                   | (ref, why) <- maybe [] fst observed
                   ]
                <> ["left: " <> show left | Just (_, left) <- [observed]]
                <> [zeroSpend]
        NamedTransaction failure attempt ->
            renderSubmitFailure "registry fold" "fold" False failure
                <> concat [attemptRows "fold" a | Just a <- [attempt]]
                <> ["not retried: no transaction is sent again by this command"]
                <> [zeroSpend | null attempt]

-- ---------------------------------------------------------------------
-- the readback of a checkpoint by its identifier
-- ---------------------------------------------------------------------

{- | What @ckeri status@ and @ckeri checkpoint@ are given beside their backend settings to read the rebuilt
registry: the registry (its state token, or its address), the blueprint, and the provider settings @registry fold@ takes. With
none of the registry and blueprint settings the command reads the first deployment, as it always did.
-}
data RegistryReadFlags = RegistryReadFlags
    { rrStateToken :: !(Maybe String)
    , rrRegistryAddress :: !(Maybe String)
    , rrBlueprint :: !(Maybe FilePath)
    , rrNetworkMagic :: !(Maybe Int)
    , rrKoiosTokenFile :: !(Maybe FilePath)
    , rrQualifiedExport :: !(Maybe FilePath)
    , rrNetworkTime :: !(Maybe FilePath)
    }
    deriving stock (Show, Eq)

-- | Which design a command reads.
data RegistryReadMode
    = -- | the first deployment, through its manifest, as before
      ReadFirstDeployment
    | -- | the rebuilt registry, through the ledger provider: the token it is named by, the blueprint, the network magic
      ReadRegistry !Asset !FilePath !Int
    deriving stock (Show, Eq)

registryReadFlagsParser :: Opt.Parser RegistryReadFlags
registryReadFlagsParser = do
    rrStateToken <- Opt.optional (flagSetting "state-token" "Read the rebuilt registry: its state token, POLICY.NAME in hex (the release it was made by is derived from the chain)")
    rrRegistryAddress <- Opt.optional (flagSetting "registry" "Read the rebuilt registry: the address of its state, which gives the token and the network")
    rrBlueprint <- Opt.optional (flagSetting "blueprint" "Read the rebuilt registry: the immutable Aiken plutus.json")
    rrNetworkMagic <- Opt.optional (intSetting "network-magic" Nothing "Cardano network magic of the rebuilt registry's provider; given with --registry it must be the address's own (the default, 1, applies when neither gives one)")
    rrKoiosTokenFile <-
        Opt.optional $
            stringSetting "koios-token-file" "File holding the Koios bearer token, read by the transport (rebuilt registry)"
    rrNetworkTime <-
        Opt.optional $
            nonEmptyDirectorySetting "network-time" "Directory of the network time, as public Singular reads it (rebuilt registry)"
    rrQualifiedExport <- Opt.optional (flagSetting "qualified-export" "Verify this signed historical export against the protected registry and its installed writer")
    pure RegistryReadFlags{..}

-- | The design the flags choose: the registry (token or address) and the blueprint, or none and no other registry flag.
registryReadMode :: RegistryReadFlags -> Either String RegistryReadMode
registryReadMode flags = case (named, rrBlueprint flags) of
    (Just _, Just blueprint) -> do
        completed <- first renderRegistryRefusal (completeRegistry [] given)
        token <- case lookup "--state-token" completed of
            Just (Just spelling) -> first T.unpack (parseStateToken (T.pack spelling))
            _ -> Left "registry-incomplete: reading the rebuilt registry needs --state-token or --registry"
        magic <- case lookup "--network-magic" completed of
            Just (Just spelling) | [(n, "")] <- reads spelling -> Right n
            _ -> Right (fromMaybe 1 (rrNetworkMagic flags))
        Right (ReadRegistry token blueprint magic)
    (Nothing, Nothing)
        | isJust (rrQualifiedExport flags) -> Left "qualified verification needs the protected registry (--state-token or --registry) and the blueprint"
        | isJust (rrKoiosTokenFile flags) || isJust (rrNetworkTime flags) ->
            Left "registry-flags-without-registry: --koios-token-file and --network-time are for the rebuilt registry, which is chosen with --state-token (or --registry) and --blueprint"
        | otherwise -> Right ReadFirstDeployment
    _ -> Left "registry-incomplete: reading the rebuilt registry needs --state-token (or --registry) and --blueprint together"
  where
    named = rrStateToken flags <|> rrRegistryAddress flags
    given =
        [(flag, Just value) | (flag, Just value) <- [("--state-token", rrStateToken flags), ("--registry", rrRegistryAddress flags)]]
            <> [("--network-magic", Just (show magic)) | Just magic <- [rrNetworkMagic flags]]

-- | How the readback opens the provider: no key and no payer, since nothing is signed.
type KoiosReadOpener = KoiosAccess -> (Acquirer -> IO ()) -> IO ()

-- | The opener the readback ships: the live Koios transport of the fold, without its key.
openRegistryKoiosRead :: KoiosReadOpener
openRegistryKoiosRead access use = do
    opened <- openKoios printHandoffReport access
    either (dieZero . renderKoiosStartFailure) (use . acquirerOf) opened
  where
    acquirerOf opened = Acquirer (openedAcquire opened)

{- | Read the checkpoint of an identifier, exactly as signed and booked, through the ledger provider, and print
what the registry stores for it with the references that tie it to the booking.
-}
runRegistryReadbackOver :: RegistryResolver -> KoiosReadOpener -> RegistryReadFlags -> Asset -> FilePath -> Text -> Text -> IO ()
runRegistryReadbackOver resolver open flags token blueprintPath url aid = do
    identifier <- case parsePrimitive (TE.encodeUtf8 aid) of
        Right (Ed25519PublicKey _, rest) | B8.null rest -> pure (TE.encodeUtf8 aid)
        Right (SelfAddressing _, rest) | B8.null rest -> pure (TE.encodeUtf8 aid)
        _ -> dieZero "aid-invalid: the identifier must be one complete qualified B, D or E identifier, as it was signed"
    primary <- loadPrimaryBlueprint blueprintPath
    let access =
            KoiosAccess
                { koiosUrl = url
                , koiosTokenFile = rrKoiosTokenFile flags
                , koiosNetworkMagic = fromMaybe 1 (rrNetworkMagic flags)
                , koiosFundingAddress = ""
                , koiosSigningKey = SignerKeyFile ""
                , koiosNetworkTime = rrNetworkTime flags
                }
    (identity, record) <- resolveRegistryFor resolver "status" blueprintPath access primary token
    let blueprint = primary
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment blueprint identity record)
    proof <-
        traverse
            ( \path -> do
                bound <- maybe (dieZero "a historical registry cannot qualify a prefix") pure (riMaxEquivocators identity)
                bytes <- try @IOException (BS.readFile path) >>= either (dieZero . show) pure
                (_, writer, tip) <- either (dieZero . ("qualified-export-invalid: " <>)) pure (replayJointExport bound bytes)
                pure (writer, tip)
            )
            (rrQualifiedExport flags)
    open access $ \(Acquirer acquire) ->
        acquire
            ( \session -> do
                observed <- readCheckpoint deployment session identifier
                case (proof, observed) of
                    (_, Left failure) -> pure (Left (show failure))
                    (Nothing, Right result) -> pure (Right (result, Nothing))
                    (Just _, Right Nothing) -> pure (Left "the registry has no installed checkpoint for this identifier")
                    (Just (writer, tip), Right (Just result))
                        -- a qualified read says the prefix is verified only when every link of the readback holds, the token among them
                        | Left (link, failure) <- readbackLinks result -> pure (Right (Just result, Just ("the link " <> renderLink link <> " failed: " <> renderLinkFailure failure)))
                        | otherwise -> do
                            verified <- verifyInstalledWriter deployment session (txInOfReference (recordConfiguration record)) result writer tip
                            pure ((\() -> (Just result, Nothing)) <$> verified)
            )
            >>= \case
                Left failure -> dieZero ("provider-not-acquired: " <> show failure)
                Right (Left failure) -> dieZero ("provider-read-failed: " <> failure)
                Right (Right (readback, unverified)) -> do
                    mapM_ putStrLn (renderReadback url aid readback)
                    case (proof, unverified) of
                        (Just _, Just why) -> do
                            putStrLn ("qualified-prefix: not verified: " <> why)
                            hFlush stdout
                            hPutStrLn stderr zeroSpend
                            exitFailure
                        (Just _, Nothing) -> do
                            putStrLn "qualified-prefix: verified through the installed checkpoint"
                            putStrLn "off-chain freshness: unresolved"
                            putStrLn "credential spending: separate authorization required"
                        (Nothing, _) -> pure ()
                    hFlush stdout

-- | What the readback prints: the stored state, then the links, or the link that could not be followed.
renderReadback :: Text -> Text -> Maybe Readback -> [String]
renderReadback url aid = \case
    Nothing ->
        [ "source: " <> T.unpack url
        , "identifier: " <> T.unpack aid
        , "checkpoint: none (no output holds the active token of this identifier)"
        ]
    Just readback ->
        ["source: " <> T.unpack url, "identifier: " <> B8.unpack (readbackIdentifier readback)]
            <> ["current-key: " <> B8.unpack key | key <- readbackKeys readback]
            <> ["checkpoint-output: " <> renderTxIn (readbackCheckpoint readback)]
            <> renderToken (readbackToken readback)
            <> case readbackLinks readback of
                Right linked ->
                    ["fold-transaction: " <> T.unpack (renderTransactionId (linkedFold linked))]
                        <> [renderFoldPoint (readbackFoldPoint readback)]
                        <> concatMap renderTransition (linkedTransitions linked)
                        <> [ "pending-output: " <> renderTxIn (linkedPending linked)
                           , "booking-transaction: " <> T.unpack (renderTransactionId (linkedBooking linked))
                           , "booking-output-index: " <> show (linkedIndex linked)
                           , "inception-digest: " <> B8.unpack (qb64Aid (linkedDigest linked))
                           , "links: complete"
                           ]
                Left (link, failure) ->
                    [ "links: not linked"
                    , "failed-link: " <> renderLink link
                    , "reason: " <> renderLinkFailure failure
                    , renderFoldPoint (Left (renderLinkFailure failure))
                    , "inception-digest: not established"
                    ]

-- | The token the checkpoint output holds, when it is the identifier's registry-bound token; that it is not linked, and why, otherwise.
renderToken :: Either String (ByteString, ByteString) -> [String]
renderToken = \case
    Right (policy, name) -> ["checkpoint-token-policy: " <> hex policy, "checkpoint-token-name: " <> hex name]
    Left why -> ["checkpoint-token: not linked (" <> why <> ")"]

-- | The place the provider gives the fold in, or that it is not linked and why.
renderFoldPoint :: Either String (SlotNo, ByteString) -> String
renderFoldPoint = \case
    Right (SlotNo slot, blockHash) -> "fold-chain-point: slot " <> show slot <> " block " <> hex blockHash
    Left why -> "fold-chain-point: not linked (" <> why <> ")"

renderLink :: Link -> String
renderLink = \case
    AtFoldTransaction -> "fold-transaction"
    AtPendingOutput -> "pending-output"
    AtBookingTransaction -> "booking-transaction"
    AtBookingEvidence -> "booking-evidence"
    AtSignedIdentifier -> "signed-identifier"
    AtCheckpointToken -> "checkpoint-token"

renderLinkFailure :: LinkFailure -> String
renderLinkFailure = \case
    NotShown link -> "the provider does not show the " <> renderLink link
    ProviderRefused link message -> "the provider refused the read of the " <> renderLink link <> ": " <> message
    EvidenceUndecodable -> "the evidence of the booking at this output is not one complete inception"
    IdentifierDiffers -> "the identifier in the signed bytes is not the stored one"
    DigestDoesNotBind -> "the signed bytes do not bind the digest they carry"
    TokenDiffers held derived ->
        "the checkpoint output holds "
            <> (if null held then "no token of the registry's state policy" else "the token " <> unwords (map hex held) <> " of the registry's state policy")
            <> " where the identifier's registry-bound token is "
            <> hex derived

-- ---------------------------------------------------------------------
-- advance
-- ---------------------------------------------------------------------

-- | Everything @ckeri registry advance@ is given.
data RegistryAdvanceSettings = RegistryAdvanceSettings
    { raBlueprint :: !FilePath
    , raProvider :: !ProviderSettings
    , raSigner :: !Signer
    , raConfirmTimeout :: !(Maybe Int)
    , raRegistry :: !Asset
    , raAid :: !Text
    , raRotationExport :: !FilePath
    }
    deriving stock (Show, Eq)

{- | Advance a registered key through Singular's write path; the writer of the producing transaction is read from the provider's public history
through the session of the same instance. The one output is Singular's receipt.
-}
runRegistryAdvance :: RegistryAdvanceSettings -> IO ()
runRegistryAdvance = runRegistryAdvanceWith productionResolver

-- | The advance command over the resolver it is given: the packaged command is this with the production one.
runRegistryAdvanceWith :: RegistryResolver -> RegistryAdvanceSettings -> IO ()
runRegistryAdvanceWith resolver settings = do
    refuseTakenBundleOf "registry advance" (raSigner settings)
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "advance" (raProvider settings) (raSigner settings)
    primary <- loadPrimaryBlueprint (raBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "advance" (raBlueprint settings) (koiosAccessOf (raProvider settings) opened) primary (raRegistry settings)
    let blueprint = primary
    export <-
        try @IOException (BS.readFile (raRotationExport settings)) >>= \case
            Left failure -> dieZero ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
            Right stream -> pure stream
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment blueprint identity record)
    let identifier = TE.encodeUtf8 (raAid settings)
    writeRegistry "registry advance" opened (raProvider settings) (raConfirmTimeout settings) (raRegistry settings) $ \_ koios runtime0 payer -> do
        (runtime, submittedBy) <- countingSettles runtime0
        reported <- newIORef []
        outcome <-
            advanceRegistration
                runtime
                (\event -> modifyIORef' reported (<> advanceEventLines event))
                AdvanceRequest
                    { advanceBlueprint = blueprint
                    , advanceIdentity = identity
                    , advanceRecord = record
                    , advanceAid = raAid settings
                    , advanceExport = export
                    , advanceWriter = \ref ->
                        openedAcquire koios (\acquired -> writerOf deployment acquired identifier ref) >>= \case
                            Left failure -> acquireUnavailable failure
                            Right found -> pure found
                    , advancePayer = payer
                    , advancePayee = Nothing
                    }
        fields <- fieldsOfLines <$> readIORef reported
        case outcome of
            Right _ -> pure fields
            Left failure -> submittedBy >>= \submitted -> advanceRefusal submitted failure fields

{- | Advance the live checkpoint of an identifier by its signed rotation, over the Koios opener given. The
rotation is checked against the live checkpoint before anything is built.
-}
runRegistryAdvanceOver :: (String -> IO ()) -> RegistryResolver -> Openers -> RegistryAdvanceSettings -> IO ()
runRegistryAdvanceOver errLine resolver openers settings = do
    refuseTakenBundleOf "registry advance" (raSigner settings)
    transliterateReports
    hPutStrLn stderr "ckeri: not for mainnet"
    opened <- openSignerFor "advance" (raProvider settings) (raSigner settings)
    primary <- loadPrimaryBlueprint (raBlueprint settings)
    (identity, record) <- resolveRegistryFor resolver "advance" (raBlueprint settings) (koiosAccessOf (raProvider settings) opened) primary (raRegistry settings)
    let blueprint = primary
    export <-
        try @IOException (BS.readFile (raRotationExport settings)) >>= \case
            Left failure -> dieZero ("rotation-export-invalid: " <> raRotationExport settings <> ": " <> show failure)
            Right stream -> pure stream
    let identifier = TE.encodeUtf8 (raAid settings)
        go runtime payer writer = do
            outcome <-
                advanceRegistration
                    runtime
                    printAdvanceEvent
                    AdvanceRequest
                        { advanceBlueprint = blueprint
                        , advanceIdentity = identity
                        , advanceRecord = record
                        , advanceAid = raAid settings
                        , advanceExport = export
                        , advanceWriter = writer
                        , advancePayer = payer
                        , advancePayee = Nothing
                        }
            case outcome of
                Right _ -> pure ()
                Left failure -> do
                    mapM_ errLine (renderAdvanceFailure failure)
                    exitFailure
    deployment <- either (dieZero . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment blueprint identity record)
    openersKoiosFold openers (koiosAccessOf (raProvider settings) opened) $ \session payer ->
        go
            (openedRuntime session)
            payer
            ( \ref ->
                openedAcquire session (\acquired -> writerOf deployment acquired identifier ref) >>= \case
                    Left failure -> acquireUnavailable failure
                    Right found -> pure found
            )

printAdvanceEvent :: AdvanceEvent -> IO ()
printAdvanceEvent event = mapM_ putStrLn (advanceEventLines event) >> hFlush stdout

-- | What an advance reports as it happens, line by line.
advanceEventLines :: AdvanceEvent -> [String]
advanceEventLines = \case
    AdvanceSpending{eventSpent = spent, eventSequence = live, eventNextSequence = next} ->
        [ "checkpoint-spent: " <> renderTxIn spent
        , "sequence: " <> show live <> " -> " <> show next
        ]
    AdvanceSubmitting{eventTransaction = txId} ->
        ["handing advance " <> T.unpack (renderTransactionId txId) <> " to the node"]
    AdvanceSettled{eventTransaction = txId, eventSuccessor = successor, eventFee = fee} ->
        [ "advance-transaction: " <> T.unpack (renderTransactionId txId)
        , "checkpoint-output: " <> renderTxIn successor
        , "advance-fee: " <> show fee
        ]

renderAdvanceFailure :: AdvanceFailure -> [String]
renderAdvanceFailure = \case
    AdvanceRefused refusal ->
        ["ckeri: registry advance " <> phrase Command <> ": " <> renderAdvanceRefusal refusal, zeroSpend, "the live checkpoint output is where it was"]
    AdvanceTransaction (EvaluationFailed message) ->
        [ "ckeri: registry advance stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the advance: " <> evidence message
        , zeroSpend
        , "the live checkpoint output is where it was"
        ]
    AdvanceTransaction failure@(SettledReportInterrupted _ message) ->
        ["ckeri: registry advance settled; the command was cut short after that: " <> evidence message] <> failureRow "advance" failure
    AdvanceTransaction failure ->
        renderSubmitFailure "registry advance" "advance" False failure <> [zeroSpend | knownNothingSpent failure]
  where
    -- nothing of this command reached the node: it was refused, failed before signing or was signed and never handed over
    knownNothingSpent = \case
        BuildRefused _ -> True
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        SigningRefused _ -> True
        NodeFailed _ -> True
        NotHandedOver _ _ -> True
        _ -> False

-- | What a transaction that moved the checkpoint after its fold printed as, by what its own evidence showed.
renderTransition :: Transition -> [String]
renderTransition (Transition txId kind basis) =
    [label <> ": " <> T.unpack (renderTransactionId txId) <> note]
  where
    note = case basis of
        RedeemerAndDatums -> ""
        RedeemerOnly -> " (the spend redeemer alone: a datum of the move is not shown)"
        NoRedeemer -> ""
        InvalidEvidence -> ""
    label = case kind of
        AdvanceMove -> "advance-transaction"
        FreezeMove -> "freeze-transaction"
        TopUpMove -> "top-up-transaction"
        OtherMove constructor -> "checkpoint-move-transaction (spend constructor " <> show constructor <> ")"
        UnclassifiedMove why -> "unclassified-transaction (" <> why <> ")"

{- | The blueprint a command was told to build for, read before anything else is asked: a file that cannot be read or is not a blueprint is refused by name,
before the chain is read, with nothing built, signed or sent.
-}
loadPrimaryBlueprint :: FilePath -> IO Blueprint
loadPrimaryBlueprint path =
    try @IOException (loadBlueprint path) >>= \case
        Left failure -> dieZero ("blueprint-unreadable: " <> path <> ": " <> reasonOf failure)
        Right (Left why) -> dieZero ("blueprint-invalid: " <> why)
        Right (Right blueprint) -> pure blueprint
  where
    reasonOf failure
        | isDoesNotExistError failure = "no such file"
        | isPermissionError failure = "permission denied"
        | otherwise = ioeGetErrorString failure

-- | A registry that cannot be read, in Singular's words.
renderRegistryRefusal :: RegistryRefusal -> String
renderRegistryRefusal = \case
    RegistryMissing flag -> "registry-incomplete: missing " <> flag
    RegistryBad flag why -> "registry-incomplete: " <> flag <> " " <> why

-- | The runtime with its submissions counted: what the command reads back is how many transactions have left (a staged run, whose bodies leave at its end, counts what it stages).
countingSettles :: RegistryRuntime -> IO (RegistryRuntime, IO Int)
countingSettles runtime = do
    sent <- newIORef (0 :: Int)
    let counted settle name tx = modifyIORef' sent (+ 1) >> settle name tx
    pure (runtime{rtSettle = counted <$> rtSettle runtime}, readIORef sent)

{- | How a register that stopped ends the command, given the number of transactions that had left: as a refusal of the client, with what its premint settled at the top of the receipt
and the booking's planned fields under expected.
-}
registerRefusal :: Int -> RegisterFailure -> [(Text, Value)] -> IO a
registerRefusal _submitted failure =
    refusedWithPlanned ["premint-transaction", "premint-fee", "proof-output"] (unlines (renderRegisterFailureFor TheProvider failure))

-- | How an advance that stopped ends the command, given the number of transactions that had left.
advanceRefusal :: Int -> AdvanceFailure -> [(Text, Value)] -> IO a
advanceRefusal _submitted failure = refusedWithPlanned [] (unlines (renderAdvanceFailure failure))

-- | How a return that stopped ends the command.
returnRefusal :: ReturnStopped -> [(Text, Value)] -> IO a
returnRefusal stopped = refusedWithPlanned [] (unlines (renderReturnStoppedFor TheProvider stopped))

-- | How a fold that stopped before it built a transaction ends the command.
foldRefusal :: NamedFoldStop -> IO a
foldRefusal stop = failWithFields ClientRefusal (unlines (renderNamedStop stop)) []
