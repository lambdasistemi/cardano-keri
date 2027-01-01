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
    runRegistryRegisterAsking,
    Asking (..),
    asker,
    renderRegisterFailure,
    registerEventFields,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry.Chain (Boundary (..), Refusal, RegistryRuntime (..), SubmitError (..), deriveRecordedDeployment, exportKey, tryNode)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    carryingFields,
    failureRow,
    loadPrimaryBlueprint,
    openSignerFor,
    orRefuse,
    phrase,
    productionResolver,
    productionWriter,
    readExport,
    refusalFields,
    renderInstantUtc,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    reportingRebuilds,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Pending (PendingBooking (..), bookingIsPast, foundBookings, judgedBookings, pastDeadlineAdvice)
import Cardano.KERI.Deployment.Registry.Provider (
    evidence,
    inProviderWords,
 )
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Register (
    FundsShort (..),
    RegisterEvent (..),
    RegisterFailure (..),
    RegisterRequest (..),
    RegisterStep (..),
    SettledCertificate (..),
    registerRegistration,
 )
import Cardano.KERI.Deployment.Registry.Rehearsal (Unsendable (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment, ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Write (errorsAreATerminal, finishCommand, preflight, refusedWithPlanned, say, stopClass, textFields)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (IOException, try)
import Control.Monad (unless, when)
import Data.Aeson (Value (..), object, toJSON, (.=))
import Data.ByteString (ByteString)
import Data.Either (fromRight)
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (intercalate)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word32)
import Singular.CLI.Failure (failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (Asset, LedgerProvider)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hFlush, hIsTerminalDevice, hPutStr, hPutStrLn, stderr, stdin)
import System.Timeout (timeout)

-- | Everything @ckeri registry register@ is given.
data RegistryRegisterSettings = RegistryRegisterSettings
    { rgBlueprint :: !FilePath
    , rgProvider :: !ProviderSettings
    , rgSigner :: !Signer
    , rgConfirmTimeout :: !(Maybe Int)
    , rgTrace :: !TraceRequest
    , rgRegistry :: !Asset
    , rgKliExport :: !FilePath
    , rgDeposit :: !(Maybe Integer)
    , rgYes :: !Bool
    -- ^ a second booking of an identifier with one pending was confirmed on the line
    }
    deriving stock (Show, Eq)

{- | Book a registration through Singular's write path, whichever way it is signed: the premint and the booking leave through its submit core, a
staged run keeps them for the external signer, and the one output is Singular's receipt, with the fields the booking reports.
-}
runRegistryRegister :: RegistryRegisterSettings -> IO ()
runRegistryRegister = runRegistryRegisterAsking asker productionResolver productionWriter

-- | How long a booking waits for the read of what is pending, in microseconds: the whole read, not each call of it.
readPatience :: Int
readPatience = 60_000_000

-- | The register command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryRegisterWith :: RegistryResolver -> RegistryWriter -> RegistryRegisterSettings -> IO ()
runRegistryRegisterWith = runRegistryRegisterAsking (Asking (pure False) (\_ -> pure Nothing) readPatience)

-- | The person a booking may ask: whether one is at a terminal, and the line they answer a question with.
data Asking = Asking
    { askingAtTerminal :: IO Bool
    , askingAnswer :: String -> IO (Maybe String)
    , askingPatience :: Int
    -- ^ how long a booking waits for the read of what is pending, in microseconds
    }

-- | The person at the terminal: there is one when the input and the error output both are a terminal. The question goes to the error output.
asker :: Asking
asker =
    Asking
        { askingAtTerminal = (&&) <$> terminal stdin <*> errorsAreATerminal
        , askingAnswer = \question -> answered <$> try @IOException (hPutStr stderr (question <> " ") >> hFlush stderr >> getLine)
        , askingPatience = readPatience
        }
  where
    terminal handle = fromRight False <$> try @IOException (hIsTerminalDevice handle)
    answered = either (const Nothing) Just

-- | What was read of the requests waiting for an identifier: what the provider shows, or nothing when it could not be read.
type Waiting = Maybe [PendingBooking]

{- | Read the requests waiting for the identifier and say each one. A read that fails, or that takes longer than the booking
waits, is said and stops nothing; a registry that cannot be derived is left to the booking, which refuses it by name.
-}
readWaiting :: Int -> LedgerProvider NoWitness IO -> Word32 -> Either a RegistryDeployment -> ByteString -> IO Waiting
readWaiting patience ledger magic derived aid = case derived of
    Left _ -> pure Nothing
    Right deployment -> do
        -- kept as soon as they are found, so that what fails or hangs after the find does not lose them
        seen <- newIORef Nothing
        outcome <- timeout patience . tryNode . latestSessionOf ledger magic $ \session -> do
            found <- foundBookings session deployment aid
            writeIORef seen (Just found)
            judgedBookings session found
        kept <- case outcome of
            Just (Right (Right judged)) -> pure (Just judged)
            _ -> readIORef seen
        case kept of
            Just found -> do
                mapM_ (say stderr . saidPending) found
                unless (all bookingIsPast found) $ say stderr "ckeri: a second booking locks another deposit until its deadline, and at most one of them can be folded"
                pure kept
            Nothing -> unread (maybe ("could not be read from the provider within " <> show (patience `div` 1_000_000) <> " s") (const "could not be read from the provider") outcome)
  where
    unread why = do
        say stderr ("ckeri: the requests pending for this identifier " <> why <> "; a booking may already be waiting")
        pure Nothing
    saidPending booking =
        "ckeri: the provider shows "
            <> (if bookingIsPast booking then "a booking of this identifier that is past its deadline" else "a booking already pending for this identifier")
            <> ": output "
            <> renderTxIn (bookingRef booking)
            <> ", deposit "
            <> show (bookingDeposit booking)
            <> " lovelace, deadline "
            <> renderInstantUtc (bookingDeadline booking)
            <> " ("
            <> show (bookingDeadline booking)
            <> " ms)"
            <> (if bookingIsPast booking then ": " <> pastDeadlineAdvice (renderTxIn (bookingRef booking)) else "")

-- | What the receipt says of the waiting requests: each one, that they were not read, or nothing when the provider shows none.
waitingFields :: Waiting -> [(Text, Value)]
waitingFields = \case
    Nothing -> [("pending-requests-read", String "failed")]
    Just [] -> []
    Just found ->
        [
            ( "pending-requests"
            , toJSON
                [ object $
                    [ "output" .= renderTxIn (bookingRef booking)
                    , "deposit-lovelace" .= show (bookingDeposit booking)
                    , "deadline-ms" .= show (bookingDeadline booking)
                    ]
                        <> ["past-deadline" .= True | bookingIsPast booking]
                | booking <- found
                ]
            )
        ]

-- | What this command checks before it books, and what it cannot see.
checkedNote :: Waiting -> Text
checkedNote = \case
    Nothing -> "this checks the registry's checkpoint address only: it cannot see a terminal key, and the pending requests were not read; the fold is where a duplicate is stopped"
    Just _ -> "this checks the registry's checkpoint address and the requests the provider shows pending for this identifier: it cannot see a terminal key, and the provider may omit a request; the fold is where a duplicate is stopped"

{- | A booking beside one that can still be folded is asked about once at a terminal, unless the line said yes; anything but yes
books nothing. With nobody at a terminal it goes on, and beside bookings past their deadlines nothing is asked.
-}
confirmSecond :: Asking -> Bool -> Waiting -> IO ()
confirmSecond person yes waiting = unless (yes || maybe True (all bookingIsPast) waiting) $ do
    present <- askingAtTerminal person
    when present $ do
        answer <- askingAnswer person "Book it a second time? [y/N]"
        unless (answer `elem` map Just ["y", "Y", "yes"]) $
            failWithFields ClientRefusal "not booked: a booking is already pending for this identifier; nothing was signed or spent" (waitingFields waiting)

-- | The register command with the person it may ask.
runRegistryRegisterAsking :: Asking -> RegistryResolver -> RegistryWriter -> RegistryRegisterSettings -> IO ()
runRegistryRegisterAsking person resolver writer settings = finishCommand (rgTrace settings) "registry register" $ \tracer -> do
    (opened, blueprint, identity, record, export) <- preflight $ do
        refuseTakenBundleOf (rgSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        opened <- openSignerFor "register" (rgProvider settings) (rgSigner settings)
        primary <- loadPrimaryBlueprint (rgBlueprint settings) >>= orRefuse
        (identity, record) <- resolveRegistryFor tracer resolver "register" (rgBlueprint settings) (rgProvider settings) primary (rgRegistry settings) >>= orRefuse
        export <- readExport identity (rgKliExport settings)
        pure (opened, primary, identity, record, export)
    -- what was read of the pending requests, and a difference already reported, outlive a later write that throws: both are kept
    -- outside the call and added to that failure
    held <- newIORef []
    differed <- newIORef []
    carryingFields ((<>) <$> readIORef held <*> (textFields <$> readIORef differed)) $ reportingRebuilds writer tracer "registry register" opened (rgProvider settings) (rgConfirmTimeout settings) (rgRegistry settings) $ \staged ledger runtime payer -> do
        -- before anything is signed: what already waits for this identifier
        waiting <- readWaiting (askingPatience person) ledger (providerMagic (rgProvider settings)) (deriveRecordedDeployment blueprint identity record) (exportKey export)
        writeIORef held (waitingFields waiting)
        confirmSecond person (rgYes settings) waiting
        reported <- newIORef []
        stagedSoFar <- newIORef (0 :: Int)
        let counted = runtime{rtSettle = \name tx -> rtSettle runtime name tx <* modifyIORef' stagedSoFar (+ 1)}
            note = [("note", checkedNote waiting)]
        outcome <-
            registerRegistration
                counted
                ( \event -> do
                    mapM_ (say stderr) (saidOfHeld event)
                    let said = registerEventFields (bookingWidth (riApplicationParameters identity)) event
                    modifyIORef' reported (<> said)
                    case event of
                        EvaluationDiffers{} -> modifyIORef' differed (<> said)
                        _ -> pure ()
                )
                RegisterRequest
                    { registerBlueprint = blueprint
                    , registerIdentity = identity
                    , registerRecord = record
                    , registerExport = export
                    , registerPayer = payer
                    , registerDeposit = rgDeposit settings
                    , registerReusesPaid = case rgSigner settings of
                        SignerKeyFile _ -> True
                        _ -> False
                    }
        reportedFields <- (<> waitingFields waiting) . textFields . (note <>) <$> readIORef reported
        stagedCount <- readIORef stagedSoFar
        -- a run that stages says what it left with the signer: a refusal before the first transaction leaves nothing
        let leftForSigner
                | stagedCount == 0 = "nothing was staged for the signer: nothing was signed or sent"
                | otherwise = "the transactions built before the refusal were only staged for the signer: none was signed or sent"
        case outcome of
            Right _ -> pure reportedFields
            -- a run that only stages its transactions settled none: whatever it built is what it planned, and nothing was spent
            Left failure ->
                let readings = textFields (concatMap refusalFields (registerRefusal failure))
                    fields = reportedFields <> readings
                    -- the readings a time refusal was made from stay at the top of the receipt, in milliseconds
                    settledLabels = map fst readings
                 in if staged
                        then refusedWithPlanned (registerStopClass staged failure) (map fst (waitingFields waiting) <> settledLabels) (unlines (renderRegisterFailure failure <> [leftForSigner])) fields
                        else
                            refusedWithPlanned
                                (registerStopClass staged failure)
                                (["premint-transaction", "premint-fee", "proof-output", "premint-evaluated-units", "held-proof-output", "held-outputs-not-used"] <> map fst (waitingFields waiting) <> [label | (label, _) <- reportedFields, "certificate-" `T.isPrefixOf` label || "-foreseen-units" `T.isSuffixOf` label] <> settledLabels)
                                (unlines (renderRegisterFailure failure))
                                fields

-- | The refusal a booking stopped on, when it stopped on one, whatever settled before it.
registerRefusal :: RegisterFailure -> Maybe Refusal
registerRefusal = \case
    RegisterWalletAdvice failure _ -> registerRefusal failure
    RegisterRefused refusal -> Just refusal
    RegisterRefusedAfterPremint _ _ refusal -> Just refusal
    RegisterAfterCertificates _ inner -> registerRefusal inner
    _ -> Nothing

{- | What a booking reports as it happens, as the fields of its receipt: each is a label and the value it names, kept apart as they were made. A step that is only
said (the handoff of the booking to the node) makes no field.
-}
registerEventFields :: Integer -> RegisterEvent -> [(Text, Text)]
registerEventFields intended = \case
    CertificateHeld index output -> [("certificate-" <> T.pack (show index) <> "-held-output", T.pack (renderTxIn output))]
    ProofHeld output -> [("held-proof-output", T.pack (renderTxIn output))]
    HeldSetAside outputs -> [("held-outputs-not-used", T.pack (intercalate ", " (map renderTxIn outputs)))]
    CertificateSettled settled ->
        let label field = "certificate-" <> T.pack (show (settledChunk settled)) <> "-" <> field
         in [ (label "transaction", renderTransactionId (settledTransaction settled))
            , (label "output", T.pack (renderTxIn (settledOutput settled)))
            , (label "fee", T.pack (show (settledFee settled)))
            , (label "evaluated-units", T.pack (renderUnits (settledEvaluated settled)))
            ]
    PremintSettledForBooking{eventTransaction = txId, eventProof = proof, eventFee = fee, eventEvaluated = units} ->
        [ ("premint-transaction", renderTransactionId txId)
        , ("proof-output", T.pack (renderTxIn proof))
        , ("premint-fee", T.pack (show fee))
        , ("premint-evaluated-units", T.pack (renderUnits units))
        ]
    BookingWindow{eventPlan = plan, eventDeadline = deadline} ->
        let slots (SlotNo n) = show n
         in [ ("validity-interval-slots", T.pack (slots (lowerSlot plan) <> ".." <> slots (upperSlot plan)))
            , ("validity-interval-ms", T.pack (show (lowerPosixMs plan) <> ".." <> show (upperPosixMs plan)))
            , ("intended-width-ms", T.pack (show intended))
            , ("actual-width-ms", T.pack (show (upperPosixMs plan - lowerPosixMs plan)))
            , ("deadline-ms", T.pack (show deadline))
            ]
    BookingSubmitting{eventTimeLeftMs = left} ->
        [("time-left-ms", T.pack (show left))]
    BookingSettled{eventTransaction = txId, eventOutput = output, eventFee = fee, eventEvaluated = units} ->
        [ ("booking-transaction", renderTransactionId txId)
        , ("booking-output", T.pack (renderTxIn output))
        , ("booking-fee", T.pack (show fee))
        , ("booking-evaluated-units", T.pack (renderUnits units))
        ]
    EvaluationDiffers{eventStep = step, eventForeseen = units} ->
        [(stepLabel step <> "-foreseen-units", T.pack (renderUnits units))]
  where
    stepLabel = \case
        Just (CertificateStep index) -> "certificate-" <> T.pack (show index)
        Just PremintStep -> "premint"
        Nothing -> "booking"

-- | What the person is told of what an earlier run left on the chain: nothing for any other event.
saidOfHeld :: RegisterEvent -> [String]
saidOfHeld = \case
    CertificateHeld index output -> ["ckeri: already on the chain, used: the certificate of chunk " <> show index <> ", output " <> renderTxIn output <> "; it is not minted or paid again"]
    ProofHeld output -> ["ckeri: already on the chain, used: the hash proof of this event, output " <> renderTxIn output <> "; nothing is preminted or paid for it"]
    HeldSetAside outputs -> ["ckeri: found on the chain and not used: " <> outputWords outputs <> "; the registration cannot be built with what was found, so it is paid again"]
    _ -> []

-- | Outputs as a sentence names them.
outputWords :: [TxIn] -> String
outputWords outputs = intercalate ", " ["output " <> renderTxIn output | output <- outputs]

-- | The units the node measured for a transaction: its memory and its steps, as the limits are stated.
renderUnits :: ExUnits -> String
renderUnits (ExUnits memory steps) = show memory <> " memory, " <> show steps <> " steps"

{- | The class a stopped booking ends in: node-unavailable when the provider was down before anything was sent, and a client refusal (which Singular's write makes
partial when its journal records a send) when the premint had been sent. A premint that was only staged for an external signer was not sent.
-}
registerStopClass :: Bool -> RegisterFailure -> OutcomeClass
registerStopClass staged = \case
    RegisterWalletAdvice failure _ -> registerStopClass staged failure
    RegisterTransaction (NodeDown _) -> NodeUnavailable
    RegisterWithHeldProof _ (NodeDown _) -> NodeUnavailable
    RegisterStepStopped _ (NodeDown _) -> NodeUnavailable
    -- a stop after certificates settled: the provider being down is then a refusal that names what was sent, as after the premint
    RegisterAfterCertificates _ inner -> case inner of
        RegisterStepStopped _ (NodeDown _) -> stopClass (not staged) True
        RegisterTransaction (NodeDown _) -> stopClass (not staged) True
        RegisterAfterPremint _ _ (NodeDown _) -> stopClass (not staged) True
        _ -> ClientRefusal
    RegisterAfterPremint _ _ (NodeDown _) -> stopClass (not staged) True
    _ -> ClientRefusal

-- | The report of a failed booking, as it reads for the provider.
renderRegisterFailure :: RegisterFailure -> [String]
renderRegisterFailure = \case
    -- the certificates of the chunks settled before the stop: what the stop says of the rest stays true except that nothing was spent
    RegisterAfterCertificates settled inner ->
        map inProviderWords (certificatesLanded settled) <> filter (/= zeroSpend) (renderRegisterFailure inner)
    failure -> renderStop failure
  where
    certificatesLanded settled =
        [ "the chunk certificates settled: "
            <> intercalate
                ", "
                [ "chunk " <> show (settledChunk c) <> " in " <> T.unpack (renderTransactionId (settledTransaction c)) <> " (output " <> renderTxIn (settledOutput c) <> ")"
                | c <- settled
                ]
            <> "; their fees are spent and the certificates stay with the registering wallet"
        ]

-- | The report of one stop that is not preceded by certificates.
renderStop :: RegisterFailure -> [String]
renderStop = map inProviderWords . stopLines

{- | The same report before it is worded for the provider: it is worded once, so a stop that holds another one takes its lines from here and
what they quote stays marked until then.
-}
stopLines :: RegisterFailure -> [String]
stopLines =
    \case
        RegisterAfterCertificates _ inner -> stopLines inner
        -- the whole chain was evaluated before anything was sent: what stops the booking, and that nothing was spent
        RegisterBookingForeseen (EvaluationFailed message) ->
            [ "ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the booking: " <> evidence message
            , zeroSpend
            ]
        RegisterBookingForeseen failure ->
            renderSubmitFailure "registry register" "booking" False failure <> [zeroSpend]
        RegisterStepStopped step failure ->
            renderSubmitFailure "registry register" (stepKind step) False failure <> [zeroSpend | knownNothingSpent failure]
        RegisterStepEvaluationRefused step message ->
            [ "ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused " <> stepName step <> ": " <> evidence message
            , zeroSpend
            ]
        RegisterLimitsChanged ->
            ["ckeri: registry register " <> phrase Command <> ": the network's limits changed while the registration was prepared; nothing was sent"]
        -- the advice is the second sentence, before the line that says nothing was spent
        RegisterWalletAdvice failure advice ->
            let second = either unreadWords (\short -> enoughWords short <> " would be enough for this registration; " <> holdingWords short) advice
             in case stopLines failure of
                    refusal : rest -> refusal : second : rest
                    [] -> [second]
        RegisterFundsShort short ->
            [ "ckeri: registry register " <> phrase Command <> ": funds-below-requirement: " <> enoughWords short <> " is enough for this registration; " <> holdingWords short
            , zeroSpend
            ]
        RegisterUnsendable step refused ->
            [ "ckeri: registry register " <> phrase Command <> ": build-refused: the " <> maybe "booking" stepKind step <> " cannot be sent: " <> unsendableWords refused
            , zeroSpend
            ]
        RegisterRefused refusal ->
            ["ckeri: registry register " <> phrase Command <> ": " <> renderRefusal refusal, zeroSpend]
        RegisterHeldSpent outputs ->
            [ "ckeri: registry register stopped: " <> outputWords outputs <> ", found on the chain, is no longer unspent; nothing more was paid, and a run again reads the chain afresh"
            , zeroSpend
            ]
        RegisterWithHeldProof _ failure@(SettledReportInterrupted _ message) ->
            ["ckeri: registry register settled; the command was cut short after that: " <> evidence message]
                <> failureRow "booking" failure
        RegisterWithHeldProof proof failure ->
            bookingStopped failure
                <> ["the hash proof already on the chain, output " <> renderTxIn proof <> ", stays with the controller"]
                <> (if knownNothingSpent failure then ["the booking was not submitted", zeroSpend] else [])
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
            premintLanded premintId proofIn
                <> ["ckeri: registry register stopped, refused by the command before building the booking: " <> renderRefusal refusal, "the booking was not built"]
        -- the run stopped between the premint and the booking: the report failed, no booking exists
        RegisterStoppedAfterPremint premintId proofIn message ->
            ["ckeri: registry register stopped after the premint settled, before the booking was built: " <> evidence message]
                <> premintLanded premintId proofIn
                <> ["the booking was not built"]
        -- the premint of the hash proof settled and the booking stopped: what landed, and what did not
        RegisterAfterPremint _ _ failure@(SettledReportInterrupted _ message) ->
            ["ckeri: registry register settled; the command was cut short after that: " <> evidence message]
                <> failureRow "booking" failure
        RegisterAfterPremint premintId proofIn failure ->
            bookingStopped failure
                <> premintLanded premintId proofIn
                <> ["the booking was not submitted" | knownNothingSpent failure]
  where
    bookingStopped = \case
        EvaluationFailed message ->
            ["ckeri: registry register stopped, " <> phrase NodeEvaluation <> ": the node's evaluation refused the booking: " <> evidence message]
        failure -> renderSubmitFailure "registry register" "booking" True failure
    premintLanded premintId proofIn =
        [ "the premint of the hash proof settled: "
            <> T.unpack (renderTransactionId premintId)
            <> " (its fee is spent, as the premint-fee line above says); the proof output "
            <> renderTxIn proofIn
            <> " stays with the controller"
        ]
    -- nothing of this command reached the node: it was refused, failed before signing or was signed and never handed over
    knownNothingSpent = \case
        BuildRefused _ -> True
        EvaluationFailed _ -> True
        PurposesDiffer _ -> True
        BudgetExceeded _ _ -> True
        UnitsUnderDeclared _ -> True
        SigningRefused _ -> True
        NodeFailed _ -> True
        NodeDown _ -> True
        NotHandedOver _ _ -> True
        _ -> False

-- | The figure the advice names.
enoughWords :: FundsShort -> String
enoughWords short = "one output of " <> show (fundsEnough short) <> " lovelace that holds nothing else"

-- | What the wallet holds: what the command may spend and what of it sits beside tokens, and what it may not spend.
holdingWords :: FundsShort -> String
holdingWords short =
    "the wallet holds "
        <> show (fundsSpendable short)
        <> " lovelace in outputs this command may spend (not a published script, nor a datum that is not a repayment of this application)"
        <> intercalate "" [", " <> show (fundsBesideTokens short) <> " of them beside tokens" | fundsBesideTokens short > 0]
        <> intercalate "" ["; held and not spent: " <> intercalate ", " unspent | not (null unspent)]
  where
    unspent =
        [show (fundsBesideScripts short) <> " lovelace with published scripts" | fundsBesideScripts short > 0]
            <> [show (fundsUnderData short) <> " lovelace under other data" | fundsUnderData short > 0]

-- | What is said after a refusal whose figures could not be read.
unreadWords :: SubmitError -> String
unreadWords failure = "what would be enough could not be read: " <> evidence said
  where
    said = case failure of
        NodeFailed message -> message
        other -> show other

-- | Why the node would refuse a transaction as it was built, in words.
unsendableWords :: Unsendable -> String
unsendableWords = \case
    OutputUnderMinimum index holds least ->
        the index <> " holds " <> show holds <> " lovelace, under the ledger's least for it, " <> show least
    OutputValueTooLarge index size largest ->
        the index <> " has a value of " <> show size <> " bytes, over the largest an output may hold, " <> show largest
    SizeOverLimit size largest ->
        "the transaction is " <> show size <> " bytes with its signature, over the largest a transaction may have, " <> show largest
    ReferenceScriptsOverLimit size largest ->
        "the reference scripts of the outputs the transaction spends or reads are " <> show size <> " bytes, over the largest total one transaction may name, " <> show largest
  where
    the index = "output " <> show index <> " of the transaction"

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
