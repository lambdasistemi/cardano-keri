{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Register
Description : @ckeri registry register@ books a registration

The settings, the body and the rendering of @ckeri registry register@.
-}
module Cardano.KERI.Deployment.Registry.Command.Register (
    RegistryRegisterSettings (..),
    runRegistryRegister,
    runRegistryRegisterWith,
    runRegistryRegisterOver,
    renderRegisterFailure,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry.Chain (Boundary (..), RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Common (
    ProofCustody (..),
    RegistryResolver,
    RegistryWriter,
    failureRow,
    loadPrimaryBlueprint,
    openSignerFor,
    phrase,
    productionResolver,
    productionWriter,
    readExport,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    Counterpart (..),
    Openers (..),
    evidence,
    forCounterpart,
    koiosAccessOf,
    transliterateReports,
    withKoios,
 )
import Cardano.KERI.Deployment.Registry.Register (
    RegisterEvent (..),
    RegisterFailure (..),
    RegisterRequest (..),
    RegisterStep (..),
    SettledCertificate (..),
    registerRegistration,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Write (fieldsOfLines, refusedWithPlanned)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (intercalate)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (hFlush, hPutStrLn, stderr, stdout)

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

{- | Book a registration through Singular's write path, whichever way it is signed: the premint and the booking leave through its submit core, a
staged run keeps them for the external signer, and the one output is Singular's receipt, with the fields the booking reports.
-}
runRegistryRegister :: RegistryRegisterSettings -> IO ()
runRegistryRegister = runRegistryRegisterWith productionResolver productionWriter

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
    writer "registry register" opened (rgProvider settings) (rgConfirmTimeout settings) (rgRegistry settings) $ \_ runtime payer -> do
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
            -- a run that only stages its transactions settled none: whatever it built is what it planned, and nothing was spent
            Left failure
                | rtStaged runtime ->
                    refusedWithPlanned [] (unlines (renderRegisterFailureFor TheProvider failure <> ["the transactions built before the refusal were only staged for the signer: none was signed or sent"])) fields
                | otherwise ->
                    refusedWithPlanned (["premint-transaction", "premint-fee", "proof-output", "premint-evaluated-units"] <> [label | (label, _) <- fields, "certificate-" `T.isPrefixOf` label]) (unlines (renderRegisterFailureFor TheProvider failure)) fields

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
    CertificateSettled settled ->
        let label field = "certificate-" <> show (settledChunk settled) <> "-" <> field <> ": "
         in [ label "transaction" <> T.unpack (renderTransactionId (settledTransaction settled))
            , label "output" <> renderTxIn (settledOutput settled)
            , label "fee" <> show (settledFee settled)
            , label "evaluated-units" <> renderUnits (settledEvaluated settled)
            ]
    PremintSettledForBooking{eventTransaction = txId, eventProof = proof, eventFee = fee, eventEvaluated = units} ->
        [ "premint-transaction: " <> T.unpack (renderTransactionId txId)
        , "proof-output: " <> renderTxIn proof
        , "premint-fee: " <> show fee
        , "premint-evaluated-units: " <> renderUnits units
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
    BookingSettled{eventTransaction = txId, eventOutput = output, eventFee = fee, eventEvaluated = units} ->
        [ "booking-transaction: " <> T.unpack (renderTransactionId txId)
        , "booking-output: " <> renderTxIn output
        , "booking-fee: " <> show fee
        , "booking-evaluated-units: " <> renderUnits units
        ]

-- | What a step before the booking is called where a transaction is said not to have been submitted.
stepKind :: RegisterStep -> String
stepKind = \case
    CertificateStep index -> "certificate of chunk " <> show index
    PremintStep -> "premint"

-- | What a step before the booking is called in a refusal.
stepName :: RegisterStep -> String
stepName = \case
    CertificateStep index -> "the certificate of chunk " <> show index
    PremintStep -> "the premint of the hash proof"

-- | The units the node measured for a transaction: its memory and its steps, as the limits are stated.
renderUnits :: ExUnits -> String
renderUnits (ExUnits memory steps) = show memory <> " memory, " <> show steps <> " steps"

renderRegisterFailure :: RegisterFailure -> [String]
renderRegisterFailure = renderRegisterFailureFor TheNode

-- | The report of a failed booking, as it reads for the other end of the chain.
renderRegisterFailureFor :: Counterpart -> RegisterFailure -> [String]
renderRegisterFailureFor counterpart = \case
    -- the certificates of the chunks settled before the stop: their fees are spent, and what the stop says of the rest stays true except that nothing was spent
    RegisterAfterCertificates settled inner ->
        map (forCounterpart counterpart) (certificatesLanded settled) <> filter (/= zeroSpend) (renderRegisterFailureFor counterpart inner)
    failure -> renderStopFor counterpart failure
  where
    certificatesLanded settled =
        [ "the chunk certificates settled: "
            <> intercalate
                ", "
                [ "chunk " <> show (settledChunk c) <> " in " <> T.unpack (renderTransactionId (settledTransaction c)) <> " (output " <> renderTxIn (settledOutput c) <> ")"
                | c <- settled
                ]
            <> "; their fees are spent and the certificates stay with the controller"
        ]

-- | The report of one stop that is not preceded by certificates.
renderStopFor :: Counterpart -> RegisterFailure -> [String]
renderStopFor counterpart =
    map (forCounterpart counterpart) . \case
        RegisterAfterCertificates _ inner -> renderStopFor counterpart inner
        RegisterStepStopped step failure ->
            renderSubmitFailure "registry register" (stepKind step) False failure <> [zeroSpend | knownNothingSpent failure]
        RegisterStepEvaluationRefused step message ->
            [ "ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused " <> stepName step <> ": " <> evidence message
            , zeroSpend
            ]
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
