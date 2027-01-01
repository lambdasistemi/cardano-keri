{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Common
Description : What the booking commands share: resolver, blueprint, signer, request reference and rendering

The registry resolver, the blueprint loading, the signer opening, the request reference parsing, the setting
parsers and the rendering of refusals and failures that the booking commands share.
-}
module Cardano.KERI.Deployment.Registry.Command.Common (
    nonEmptyDirectorySetting,
    flagSetting,
    intSetting,
    RegistryWriter,
    productionWriter,
    reportingRebuilds,
    noteRebuild,
    carryingFields,
    carryingRebuilds,
    sayingClosedWindow,
    sayingWhatLanded,
    Handled (..),
    Creation (..),
    CreationState (..),
    phrase,
    zeroSpend,
    renderInstantUtc,
    renderWait,
    renderAda,
    orRefuse,
    attemptRow,
    attemptRows,
    failureRow,
    renderSubmitFailure,
    renderRefusal,
    refusalFields,
    renderTxIn,
    hex,
    RegistryResolver,
    resolveRegistryFor,
    productionResolver,
    resolverOverAccess,
    readExport,
    parseRequestReference,
    renderAddress,
    openSignerFor,
    openedRegistry,
    notForMainnet,
    sayNotForMainnet,
    renderTransition,
    loadPrimaryBlueprint,
    renderRegistryRefusal,
    renderFilesError,
    sameDestinationWords,
    attestationNameOf,
    notAnAttestationName,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport, replayJointExport)
import Cardano.KERI.Deployment.Registry (DepositFloor (..), depositFloorTotal)
import Cardano.KERI.Deployment.Registry.Addresses (hidingAddresses, withoutSecrets)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    DenominatorNote (..),
    Rebuilt (..),
    Refusal (..),
    RegistryRuntime (..),
    SubmitError (..),
    feeOf,
    renderBoundary,
    renderBudgetOver,
    renderTxIn,
    renderUnderDeclared,
    submitBoundary,
 )
import Cardano.KERI.Deployment.Registry.Derivation (
    DerivationAccess,
    blueprintFilePlaceholder,
    deriveDeployment,
    providerDerivationAccess,
    renderDerivationRefusal,
 )
import Cardano.KERI.Deployment.Registry.Files (FilesError (..), ReferenceRecord, ReferenceRecordError (..))
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner, openSigner, refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.LedgerRefusal (ledgerFailureNames, namingRefusal, refusedForFailures)
import Cardano.KERI.Deployment.Registry.Provider (
    evidence,
    nonEmptyDirectory,
    renderProviderNotBuilt,
    withTracedRegistryProvider,
 )
import Cardano.KERI.Deployment.Registry.Readback (
    Transition (..),
    TransitionEvidence (..),
    TransitionKind (..),
 )
import Cardano.KERI.Deployment.Registry.Rebuild (ClosedWindowEnd (..), endOf, rebuildsField, renderRebuilt)
import Cardano.KERI.Deployment.Registry.SessionReads (failureWords, printable)
import Cardano.KERI.Deployment.Registry.Write (errorsAreATerminal, refuse, say, writeRegistry, zeroSpend)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr, getNetwork, serialiseAddr)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Applicative ((<|>))
import Control.Exception (IOException, SomeAsyncException, SomeException, catch, fromException, throwIO, toException, try)
import Control.Monad (when)
import Control.Tracer (Tracer)
import Data.Aeson (Key, Object, Value (..), toJSON)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor (first)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (isHexDigit)
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (dropWhileEnd, intercalate, isInfixOf, nub, (\\))
import Data.Maybe (isJust, isNothing, listToMaybe, mapMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Data.Time.Format (defaultTimeLocale, formatTime)
import OptEnvConf qualified as Opt
import Singular.CLI.Failure (CommandFailure (..), failWithFields, ioReason, markedLike, reportedOf)
import Singular.CLI.Finish (waitEnding)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Inspect qualified as Inspect
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.RegistryReading (RegistryRefusal (..))
import Singular.CLI.Trace (Trace)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (Asset, LedgerProvider)
import Singular.Registry.ProviderAddress (shownWord)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.WaitTypes (WaitFailure (..))
import System.Directory (doesDirectoryExist)
import System.Environment (getArgs, getEnvironment)
import System.IO (hPutStrLn, stderr)
import System.IO.Error (ioeGetErrorString, isDoesNotExistError, isPermissionError)

-- | A setting that names a directory: an empty value is refused by name, by the rule every provider command of ckeri shares.
nonEmptyDirectorySetting :: String -> String -> Opt.Parser FilePath
nonEmptyDirectorySetting name description =
    Opt.setting
        [ Opt.reader (Opt.eitherReader nonEmptyDirectory)
        , Opt.option
        , Opt.long name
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
            , Opt.metavar "VALUE"
            , Opt.help description
            ]

{- | The write a registry command is run through: the tracer of the command, the command's name, the signer opened, the provider and the confirmation time, the registry's token and
the body, which is told whether the run is staged for an external signer, builds and sends the transactions over the runtime it is given, and answers the fields of the receipt.
The packaged command's is Singular's write; a test hands in one that gives the body a runtime of its own. Either answers the receipt as a value: the command ends it.
-}
type RegistryWriter = Tracer IO Trace -> Text -> OpenedSigner -> ProviderSettings -> Maybe Int -> Asset -> (Bool -> LedgerProvider NoWitness IO -> RegistryRuntime -> Addr -> IO [(Text, Value)]) -> IO Value

-- | Singular's write of the registry the token names.
productionWriter :: RegistryWriter
productionWriter = writeRegistry

phrase :: Boundary -> String
phrase = \case
    Unsettled -> "not seen to settle"
    boundary -> "refused by " <> renderBoundary boundary

{- | What is known of a transaction that was signed, by how far it got. The wording is the
whole of what the evidence supports: a handoff that began and whose outcome is unknown is
never called a submission and never called not submitted.
-}
attemptRow :: String -> Attempt -> String
attemptRow kind (Attempt txId status) = case status of
    NotHandedToNode -> label <> " was not handed to the node"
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
        "lift" -> "checkpoint-output"
        "return" -> "refund-output"
        "booking" -> "booking-output"
        other -> other <> "-output"

-- | The row of a failure that carries the transaction it is about.
failureRow :: String -> SubmitError -> [String]
failureRow kind = \case
    NotHandedOver txId _ -> [attemptRow kind (Attempt txId NotHandedToNode)]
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
        (NodeDown _, _) -> "the node could not be read"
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
        UnitsUnderDeclared under ->
            "units-under-declared: "
                <> evidence (intercalate "; " (map renderUnderDeclared (toList under)))
                <> "; the "
                <> kind
                <> " was not submitted"
        SigningRefused message -> "signing-refused: " <> evidence message
        NotHandedOver _ message -> "not-handed-over: " <> evidence message
        SettledReportInterrupted _ message -> "settled-report-interrupted: " <> evidence message
        NodeFailed message -> "node-failed: " <> evidence message
        NodeDown message -> "node-failed: " <> evidence message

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
        "booking-width-below-slot-length: the registry's booking width " <> renderSpan width <> " is shorter than a slot of " <> renderSpan slot
    TimeEvidenceConflicts now deadline tipStart ->
        "time-evidence-conflicts [W2]: the chain's tip slot starts at "
            <> renderInstantUtc tipStart
            <> ", the machine reads "
            <> renderInstantUtc now
            <> " ("
            <> renderSpan (now - tipStart)
            <> " later) and the request's deadline is "
            <> renderInstantUtc deadline
            <> "; these readings leave current return eligibility undetermined"
    NoBookingIntervalYet now ->
        "no-interval-yet: the node's forecast shows no slot to book in at the machine's clock (" <> renderInstantUtc now <> ")"
    DeadlineNotReached deadline tipStart _ ->
        "deadline-not-reached: "
            <> renderWait (deadline - tipStart)
            <> " left until the request's deadline of "
            <> renderInstantUtc deadline
            <> ", measured from the start of the chain's tip slot ("
            <> renderInstantUtc tipStart
            <> "); the command can be run again then"
    NoReturnSlotYet tipStart ->
        "no-return-slot-yet: the chain's tip slot starts at " <> renderInstantUtc tipStart <> ", at or after the deadline, and the node's forecast shows no slot after it to return in"
    RequestRefundUnreadable ref ->
        "request-refund-unreadable: the refund address of " <> renderTxIn ref <> " is not an address of this network; nothing is paid to a guess"
    RequestUnavailable ref -> "request-unavailable: " <> renderTxIn ref <> " is not an output the node holds unspent"
    RequestIsNotARegistration ref -> "request-is-not-a-registration: " <> renderTxIn ref
    RequestHasNoApproval ref -> "request-has-no-approval: " <> renderTxIn ref <> " holds the datum of a request and not the approval the booking minted"
    RequestIsForAnotherRegistry ref -> "request-is-for-another-registry: " <> renderTxIn ref

{- | The readings a time refusal was made from, in milliseconds, as fields of the receipt: the text says them in words and in UTC, the fields keep the numbers.
A refusal that names no time has none.
-}
refusalFields :: Refusal -> [(Text, Text)]
refusalFields = \case
    BookingWidthBelowSlotLength width slot -> [("booking-width-ms", ms width), ("slot-length-ms", ms slot)]
    TimeEvidenceConflicts now deadline tipStart -> [("deadline-ms", ms deadline), ("tip-slot-start-ms", ms tipStart), ("machine-clock-ms", ms now)]
    NoBookingIntervalYet now -> [("machine-clock-ms", ms now)]
    DeadlineNotReached deadline tipStart now -> [("deadline-ms", ms deadline), ("tip-slot-start-ms", ms tipStart), ("machine-clock-ms", ms now)]
    NoReturnSlotYet tipStart -> [("tip-slot-start-ms", ms tipStart)]
    _ -> []
  where
    ms = T.pack . show

-- | An amount of lovelace as ADA, with as many decimals as it has.
renderAda :: Integer -> String
renderAda lovelace = show whole <> (if part == 0 then "" else '.' : decimals)
  where
    (whole, part) = lovelace `divMod` 1_000_000
    decimals = dropWhileEnd (== '0') (drop 1 (show (1_000_000 + part)))

{- | A POSIX instant in milliseconds as a UTC time in ISO 8601, with the milliseconds only when there are some:
@2027-01-15T10:48:15Z@, @2027-01-15T10:48:15.100Z@.
-}
renderInstantUtc :: Integer -> String
renderInstantUtc millis = formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%S" (posixSecondsToUTCTime (fromInteger whole)) <> fraction <> "Z"
  where
    (whole, rest) = millis `divMod` 1000
    fraction = if rest == 0 then "" else '.' : milliDigits rest

{- | A time to wait, from milliseconds: rounded up to whole seconds (a person who waits less has not waited enough), in minutes and seconds.
A wait of an hour or more is still in minutes.
-}
renderWait :: Integer -> String
renderWait millis = minutesAndSeconds ((millis + 999) `div` 1000)

{- | A length of time as it is, from milliseconds: minutes and seconds when it is whole seconds, decimal seconds when it is not.
Nothing is rounded: two lengths a millisecond apart read apart.
-}
renderSpan :: Integer -> String
renderSpan millis
    | rest == 0 = minutesAndSeconds whole
    | otherwise = show whole <> "." <> dropTrailingZeros (milliDigits rest) <> " s"
  where
    (whole, rest) = millis `divMod` 1000
    dropTrailingZeros = reverse . dropWhile (== '0') . reverse

minutesAndSeconds :: Integer -> String
minutesAndSeconds total = unwords ([show minutes <> " min" | minutes > 0] <> [show seconds <> " s" | seconds > 0 || minutes == 0])
  where
    (minutes, seconds) = total `divMod` 60

-- | Three digits of milliseconds.
milliDigits :: Integer -> String
milliDigits n = let digits = show n in replicate (3 - length digits) '0' <> digits

-- | The bytes as lowercase hexadecimal text, as Singular renders them.
hex :: ByteString -> String
hex = T.unpack . Inspect.hex

{- | How a command that acts on a registry gets the deployment its token names: the release identity and the references, from the primary blueprint
and the token alone. The production resolver reads the chain; a test hands in the registry it knows.
-}
type RegistryResolver = ProviderSettings -> LedgerProvider NoWitness IO -> Blueprint -> Asset -> IO (Either String (ReleaseIdentity, ReferenceRecord))

-- | The deployment the token names, or the refusal by name that stops the command before anything is read or spent.
resolveRegistryFor :: Tracer IO Trace -> RegistryResolver -> String -> FilePath -> ProviderSettings -> Blueprint -> Asset -> IO (Either String (ReleaseIdentity, ReferenceRecord))
resolveRegistryFor tracer resolver operation blueprintPath settings blueprint token =
    first (\why -> operation <> ": " <> replaceFile why) . either (Left . renderProviderNotBuilt) id <$> withTracedRegistryProvider tracer settings (\ledger -> resolver settings ledger blueprint token)
  where
    replaceFile = T.unpack . T.replace (T.pack blueprintFilePlaceholder) (T.pack blueprintPath) . T.pack

{- | The production resolver: the derivation of the registry's deployment from the chain by its state token, from the provider alone. A token the chain does not
resolve, or a registry of an earlier generation, is refused by name before anything is built or spent.
-}
productionResolver :: RegistryResolver
productionResolver settings ledger = resolverOverAccess (providerDerivationAccess (providerMagic settings) ledger) settings ledger

-- | The resolver over what the chain answers: the derivation of the deployment from the blueprint and the token, its refusals in the words the commands print.
resolverOverAccess :: DerivationAccess -> RegistryResolver
resolverOverAccess chain _settings _ledger blueprint token =
    either (Left . renderDerivationRefusal) Right <$> deriveDeployment chain blueprint token

readExport :: ReleaseIdentity -> FilePath -> IO InceptionExport
readExport identity path = do
    bytes <- try @IOException (BS.readFile path)
    case bytes of
        Left failure -> do
            directory <- doesDirectoryExist path
            let cause = if directory then "it is a directory" else ioReason failure
            refuse (withoutSecrets [path] (intercalate "\n" ["kli-export-invalid: " <> path <> ": cannot read the export file: " <> cause, zeroSpend]))
        Right stream -> either (refuse . withoutSecrets [path] . (("kli-export-invalid: " <> path <> ": ") <>)) pure $
            case riMaxEquivocators identity of
                Nothing -> parseInceptionExport stream
                Just bound -> (\(opening, _, _) -> opening) <$> replayJointExport bound stream

-- | A booking output as @<transaction id>#<index>@.
parseRequestReference :: String -> Either String TxIn
parseRequestReference text = case break (== '#') text of
    (transaction, '#' : index)
        | [(n, "")] <- reads index
        , n >= 0 && n <= (65_535 :: Integer)
        , -- packing keeps the low byte of each character, which would read a letter outside ASCII as a digit
          all isHexDigit transaction
        , Right bytes <- convertFromBase Base16 (B8.pack transaction)
        , Just hash <- hashFromBytes bytes ->
            Right (TxIn (TxId (unsafeMakeSafeHash hash)) (TxIx (fromInteger n)))
    _ -> Left ("request-reference-invalid: " <> shownWord text <> " is not <transaction id>#<index>, an index from 0 to 65535")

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

{- | The signer the command line named, opened, or the stop before any transaction: the refusal is made by
the command, and nothing was submitted.
-}
openSignerFor :: String -> ProviderSettings -> Signer -> IO OpenedSigner
openSignerFor verb provider signer = do
    args <- getArgs
    -- a path of the signer can come from the wallet settings file: it is shown as the same path given by its option is
    environment <- getEnvironment
    let given = args <> pathsOf signer
    openSigner (providerMagic provider) signer
        >>= either (\refusal -> refuse (hidingAddresses environment given (withoutSecrets given ("registry " <> verb <> " " <> phrase Command <> ": " <> refusal)))) pure
  where
    pathsOf = \case
        SignerKeyFile path -> [path]
        SignerVault path _ _ _ -> [path]
        SignerExternal address bundle -> [T.unpack address, bundle]
        SignerVaultOpened _ -> []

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
        SuspendMove -> "suspend-transaction"
        SettleMove -> "settle-transaction"
        RefuteEarlierMove -> "refute-earlier-transaction"
        OtherMove constructor -> "checkpoint-move-transaction (spend constructor " <> show constructor <> ")"
        UnclassifiedMove why -> "unclassified-transaction (" <> why <> ")"

-- | What a command that spends says first.
notForMainnet :: String
notForMainnet = "ckeri: not for mainnet"

sayNotForMainnet :: IO ()
sayNotForMainnet = hPutStrLn stderr notForMainnet

{- | The signer, the blueprint and the registry of a command that spends a checkpoint, read in this order before
anything of the chain is asked. It runs inside the command's 'preflight'. The first argument says that the software is
not for the main network, before anything is opened; what it throws stops the command.
-}
openedRegistry :: IO () -> Tracer IO Trace -> RegistryResolver -> String -> FilePath -> ProviderSettings -> Signer -> Asset -> IO (OpenedSigner, Blueprint, ReleaseIdentity, ReferenceRecord)
openedRegistry announce tracer resolver verb blueprintPath provider signer registry = do
    refuseTakenBundleOf signer
    announce
    opened <- openSignerFor verb provider signer
    blueprint <- loadPrimaryBlueprint blueprintPath >>= orRefuse
    (identity, record) <- resolveRegistryFor tracer resolver verb blueprintPath provider blueprint registry >>= orRefuse
    pure (opened, blueprint, identity, record)

{- | The blueprint a command was told to build for, read before anything else is asked: a file that cannot be read or is not a blueprint is refused by name,
before the chain is read, with nothing built, signed or sent.
-}
loadPrimaryBlueprint :: FilePath -> IO (Either String Blueprint)
loadPrimaryBlueprint path =
    try @IOException (loadBlueprint path) >>= \case
        Left failure -> pure (Left (withoutSecrets [path] ("blueprint-unreadable: " <> path <> ": " <> reasonOf failure)))
        Right (Left why) -> pure (Left ("blueprint-invalid: " <> why))
        Right (Right blueprint) -> pure (Right blueprint)
  where
    reasonOf failure
        | isDoesNotExistError failure = "no such file"
        | isPermissionError failure = "permission denied"
        | otherwise = ioeGetErrorString failure

-- | A refusal that is a value, as the command that writes refuses it: by name, before anything was submitted.
orRefuse :: Either String a -> IO a
orRefuse = either refuse pure

-- | A registry that cannot be read, in Singular's words.
renderRegistryRefusal :: RegistryRefusal -> String
renderRegistryRefusal = \case
    RegistryMissing flag -> "registry-incomplete: missing " <> flag
    RegistryBad flag why -> "registry-incomplete: " <> flag <> " " <> why

-- | What a command says of a file it could not write or read, by the cause's name.
renderFilesError :: FilesError -> String
renderFilesError = \case
    FileExists path -> "file-exists: " <> printable path <> " is already there; it is not overwritten"
    DirectoryMissing _ -> "directory-missing: the folder it is in is not there"
    DirectoryNotWritable path -> "directory-not-writable: " <> printable path
    NotAFile path -> "not-a-file: " <> printable path
    FileIo path message -> "file-error: " <> printable path <> ": " <> printable message
    SameDestination path -> sameDestinationWords path
    RecordFileInvalid path why -> "attestation-reference-invalid: " <> printable path <> ": " <> recordWords why
    other -> "files: " <> show other

-- | What is said of the release identity file and the reference record file given one destination.
sameDestinationWords :: FilePath -> String
sameDestinationWords path = "files: " <> printable path <> " is given both as the release identity file and as the reference record file; give two different paths"

-- | What is wrong with a reference record file, naming the value by its path in the document.
recordWords :: ReferenceRecordError -> String
recordWords = \case
    RecordNotJson why -> "it is not JSON: " <> printable why
    RecordNotAnObject at
        | T.null at -> "the document is not a JSON object"
        | otherwise -> "the value at " <> named at <> " is not a JSON object"
    RecordMissingField at -> "there is no value at " <> named at
    RecordWrongType at -> "the value at " <> named at <> " is not of the kind this field takes"
    RecordUnknownSchemaVersion version -> "its schema version is " <> show version <> ", which this version does not read"
    RecordPredatesAttestation -> "it is a version 1 record: it names the registration observer, not the booking attestation policy"
    RecordGenerationDisagrees generation
        | T.null generation -> "it names no generation, and its policies show one"
        | otherwise -> "the generation it names, " <> named generation <> ", is not the one its policies show"
    RecordNotHex at -> "the value at " <> named at <> " is not hexadecimal"
    RecordWrongLength at want got -> "the value at " <> named at <> " is " <> show got <> (if got == 1 then " byte" else " bytes") <> " where " <> show want <> " are needed"
    RecordNegativeIndex at -> "the output index at " <> named at <> " is below zero"
    RecordNetworkOutOfRange network -> "the network is " <> show network <> ", which is neither 0 nor 1"
  where
    -- a text of the file as part of one printed line
    named = printable . T.unpack

-- | The name of a freshness attestation as a command line spells it: the hexadecimal digits of thirty-two bytes, or nothing.
attestationNameOf :: Text -> Maybe ByteString
attestationNameOf spelled = case convertFromBase Base16 (TE.encodeUtf8 spelled) of
    Right bytes | BS.length bytes == 32 -> Just bytes
    _ -> Nothing

-- | What is said of a spelling that is not such a name.
notAnAttestationName :: String
notAnAttestationName = "is not the 64 hexadecimal digits of an attestation's name"

{- | A write that tells the person of each body it rebuilt after its validity window closed: one line on the terminal as the rebuilt body is handed over, and the rebuilds as
a field of the receipt, however the run ends. A run with no closed window has the receipt it always had.
-}
reportingRebuilds :: RegistryWriter -> RegistryWriter
reportingRebuilds writer tracer command opened provider timeout token body = do
    rebuilt <- newIORef []
    carryingRebuilds rebuilt $
        writer tracer command opened provider timeout token $ \staged ledger runtime payer -> do
            fields <- sayingClosedWindow rebuilt (body staged ledger runtime{rtRebuilt = noteRebuild rebuilt} payer)
            (fields <>) . rebuildsField <$> readIORef rebuilt

-- | Keep a rebuild for the receipt and say it at the terminal, on one line.
noteRebuild :: IORef [Rebuilt] -> Rebuilt -> IO ()
noteRebuild kept rebuilt
    -- the runtime is told of a rebuild again when the body handed for it failed
    | rebuiltFailed rebuilt = modifyIORef' kept (map (\known -> if rebuiltSent known == rebuiltSent rebuilt then rebuilt else known))
    | otherwise = do
        modifyIORef' kept (<> [rebuilt])
        hPutStrLn stderr (renderRebuilt rebuilt)

{- | A run that ends on a body whose validity window closed and that was not rebuilt ends as a timeout, as Singular's wait ends it, and says what a fresh view of the chain showed. A body
the provider shows off the chain (an input it spends is unspent) is said as that, what the provider shows: a provider can be behind, so it is looked for before the command is run again. Of one that could not be shown off the chain only this is known: the wait ended without seeing it and its
window has closed; it may be on the chain, so the chain is read for it before the command is run again. The receipt holds the transaction, the stage and the bounds of that wait. Any other failure passes.
-}
sayingClosedWindow :: IORef [Rebuilt] -> IO a -> IO a
sayingClosedWindow kept action =
    action `catch` \failure -> case endOf failure of
        Just (ClosedWindowEnd waited shown again) -> do
            made <- length <$> readIORef kept
            let transaction = renderTransactionId (waitTxId waited)
                before
                    | made == 0 = ""
                    | otherwise = " (" <> show made <> (if made == 1 then " rebuild" else " rebuilds") <> " of this run came before it)"
                said
                    | shown =
                        "transaction "
                            <> T.unpack transaction
                            <> " was accepted by the node and the wait saw no block take it before its validity window closed"
                            <> before
                            <> "; the provider shows an input it spends as still unspent, so it shows it as not on the chain, and a provider can be behind: look for the transaction on the chain before running the command again"
                    | otherwise =
                        "the wait for transaction "
                            <> T.unpack transaction
                            <> " ended without seeing it and its validity window has closed"
                            <> before
                            <> "; it may be on the chain (an input it spends is no longer unspent, or the node could not be read): read the chain for it before running the command again"
            failWithFields
                Timeout
                said
                ( [ ("transaction", toJSON transaction)
                  , ("stage", toJSON ("session-confirmation" :: T.Text))
                  , ("waited-seconds", toJSON (waitElapsed waited))
                  , ("bound-seconds", toJSON (waitBound waited))
                  , ("shown-off-chain", toJSON shown)
                  ]
                    <> [("rebuild-stopped-by", toJSON cause) | Just cause <- [again]]
                )
        Nothing -> throwIO failure

{- | A run that ends after it rebuilt bodies says the rebuilds in its receipt, however it ends: the class, the reason and the fields of the failure stay what they would have been and the rebuilds are
added to them. A run that rebuilt nothing ends as it did. The failure is read where the write of the command lets it out, after Singular has said what it sent.
-}
carryingRebuilds :: IORef [Rebuilt] -> IO a -> IO a
carryingRebuilds kept = carryingFields (rebuildsField <$> readIORef kept) . sayingWhatItReplaced kept

{- | A run that the ledger's refusal of a body built again ends says which body it replaced. The inputs the node found spent may have been spent by that one, seen late: it is looked for
before the command is run again. The node's answer stays as it was.
-}
sayingWhatItReplaced :: IORef [Rebuilt] -> IO a -> IO a
sayingWhatItReplaced kept action =
    action `catch` \failure -> do
        refused <- reverse . filter rebuiltFailed <$> readIORef kept
        let (reported, inner) = reportedOf failure
            CommandFailure class' why fields = endingOf inner
        case refused of
            rebuild : _ | class' == LedgerRefusal -> do
                let expired = T.unpack (renderTransactionId (rebuiltExpired rebuild))
                    said =
                        why
                            <> "; transaction "
                            <> T.unpack (renderTransactionId (rebuiltSent rebuild))
                            <> " was built to replace transaction "
                            <> expired
                            <> ", whose window closed and which may be the one that spent the inputs: look for "
                            <> expired
                            <> " on the chain before running the command again"
                throwIO (markedLike reported (toException (CommandFailure class' said fields)))
            _ -> throwIO failure

{- | A run that fails says in its receipt what it held outside the call that threw: the class, the reason and the fields of the failure stay what they would have been, and the held fields
it does not name yet are added to them. A field is named already at the top of the failure or under @expected@, where a run signed through a bundle puts what the command answered. A run
that held nothing ends as it did.
-}
carryingFields :: IO [(T.Text, Value)] -> IO a -> IO a
carryingFields held action =
    action `catch` \failure -> do
        extra <- held
        let (reported, inner) = reportedOf failure
            CommandFailure class' why fields = endingOf inner
            said = map fst fields <> [Key.toText label | ("expected", Object answered) <- fields, label <- KeyMap.keys answered]
            unsaid = [field | field@(label, _) <- extra, label `notElem` said]
        if null unsaid || isJust (fromException failure :: Maybe SomeAsyncException)
            then throwIO failure
            else throwIO (markedLike reported (toException (CommandFailure class' why (fields <> unsaid))))

-- | What the run of a deploy itself knows of its transactions, beside what Singular's receipt says of them.
data Handled = Handled
    { handledOver :: ![T.Text]
    -- ^ the bodies handed over to be sent, by their transaction's identifier
    , handledSeen :: ![T.Text]
    -- ^ the bodies seen on the chain
    , handledSeedOnly :: ![T.Text]
    -- ^ the bodies that only make the seed: they publish no script
    , handledSeed :: !(Maybe T.Text)
    -- ^ the output the registry is created from, once it is known
    , handledSeedCarried :: !Bool
    -- ^ whether a script derived from the seed was on the chain before the run
    , handledSeedBodies :: ![T.Text]
    -- ^ the bodies of this run that publish a script derived from the seed
    , handledBatch :: !Bool
    -- ^ whether every body was built and handed to one batch sent after the run, so that only the batch can say how each went
    , handledStaged :: !Bool
    -- ^ whether the run stages its bodies and sends nothing one by one
    , handledCreation :: !(Maybe Creation)
    -- ^ the registry's creation, once it was built and handed to the write; none before that
    }

-- | The registry's creation as the run handed it to the write, and the names of the registry it makes.
data Creation = Creation
    { creationBodies :: ![T.Text]
    -- ^ the creation's transaction, and each one built again after a window closed
    , creationStateToken :: !T.Text
    , creationAsset :: !Asset
    -- ^ the same state token, as what a settings file records
    , creationRegistry :: !(Maybe T.Text)
    -- ^ the registry's address
    , creationStatus :: !String
    -- ^ the @ckeri status@ line that reads the registry from the chain
    }

{- | What a stopped deploy knows of its registry: it was seen on the chain; its creation was sent and nothing shows whether it landed;
nothing shows whether its creation was sent; or it was not made.
-}
data CreationState = Created | SentUnsettled | SendingUnknown | NotCreated
    deriving (Eq)

{- | A deploy that stops says whether its registry exists. The receipt carries @registryCreation@ (@created@, @unknown@ or
@not-created@); a registry that exists or may exist is named by @stateToken@ and @registry@, and one that may exist comes with the
@statusCommand@ that settles it. A person at a terminal is also told why it stopped, how many of its transactions are on the chain,
and what to do; a terminal that cannot be written to does not change how the run ends. The class and the reason are Singular's, and
so are its receipt's other fields. The run says how many transactions it had to send, and what else its receipt is to carry.
-}
sayingWhatLanded :: IO (Int, [(T.Text, Value)]) -> IO Handled -> (CreationState -> Creation -> IO ([String], [(T.Text, Value)])) -> IO a -> IO a
sayingWhatLanded ofRun handled record action =
    action `catch` \failure -> do
        when (isJust (fromException failure :: Maybe SomeAsyncException)) $ throwIO failure
        known <- handled
        (transactions, ofItsOwn) <- ofRun
        let (reported, inner) = reportedOf failure
            ended@(CommandFailure class' why fields) = endingOf inner
            state = creationState known ended
        -- what is kept of the registry, when there is one or may be one, whether or not anybody watches
        (recordLines, recordFields) <- maybe (pure ([], [])) (record state) (handledCreation known)
        terminal <- errorsAreATerminal
        when terminal $ mapM_ (say stderr) (stoppedLines transactions known state (namingRefusal ended) <> recordLines)
        let unsaid = [field | field@(label, _) <- creationFields known state <> recordFields <> ofItsOwn, label `notElem` map fst fields]
        throwIO (markedLike reported (toException (CommandFailure class' why (fields <> unsaid))))

-- | The fields a stopped deploy's receipt says of its registry.
creationFields :: Handled -> CreationState -> [(T.Text, Value)]
creationFields handled state = case (state, handledCreation handled) of
    (Created, Just creation) -> said "created" : naming creation
    (SentUnsettled, Just creation) -> unsettled creation
    (SendingUnknown, Just creation) -> unsettled creation
    _ -> [said "not-created"]
  where
    unsettled creation = said "unknown" : naming creation <> [("statusCommand", toJSON (creationStatus creation))]
    said value = ("registryCreation", toJSON (value :: T.Text))
    naming creation =
        ("stateToken", toJSON (creationStateToken creation))
            : [("registry", toJSON address) | Just address <- [creationRegistry creation]]

{- | Whether the creation is on the chain, from what the run saw and what the failure lists of its submissions. A creation that was
never handed to the write made no registry, and neither did one a staged run had not sent: its run was not over, or its batch
stopped before it was signed or sent. A run signed from a vault says of each transaction how its batch sent it; a run signed with a
key file says what case its journal records, and a creation its journal does not list was never prepared for sending. A body a
fresh view showed off the chain made nothing. With nothing listed, only a refusal by the ledger says the creation is not there, and
nothing says it was sent.
-}
creationState :: Handled -> CommandFailure -> CreationState
creationState handled (CommandFailure class' _ fields) = case handledCreation handled of
    Nothing -> NotCreated
    Just creation
        | any (`elem` handledSeen handled) (creationBodies creation) -> Created
        -- a creation that was built again is on the chain or may be: the view that let it be built again may have been behind
        | builtAgain creation -> if any (any (landed creation)) (listedSubmissions fields) then Created else SentUnsettled
        | handledStaged handled && (not (handledBatch handled) || stoppedBeforeSending fields) -> NotCreated
        | Just rows <- listedSubmissions fields ->
            fromRows
                [ row
                | row <- rows
                , textOf "step" row == Just "create-registry" || maybe False (`elem` creationBodies creation) (submissionName row)
                , maybe True (`notElem` offChain) (submissionName row)
                ]
        | handledStaged handled -> SendingUnknown
        | all (`elem` offChain) (creationBodies creation) -> NotCreated
        | class' == LedgerRefusal -> NotCreated
        | otherwise -> SendingUnknown
  where
    offChain = shownOffChain (handledSeen handled) fields
    builtAgain creation = length (creationBodies creation) > 1 || any ((`elem` creationBodies creation) . fst) (replacements fields)
    landed creation row = fateOf row == OnChain && maybe False (`elem` creationBodies creation) (submissionName row)
    fromRows rows
        | any ((== OnChain) . fateOf) rows = Created
        | any undecided rows = SentUnsettled
        | otherwise = NotCreated
    undecided row = fateOf row == FateUnknown || textOf "case" row == Just "rolled-back"

-- | Where one listed submission left its transaction.
data Fate = OnChain | FateUnknown | NotOnChain
    deriving (Eq)

{- | Whether a failure of a staged run's batch shows that it stopped before anything was sent. Singular's staged session adds
@sessionEvidence@ to every failure of its run, and names the bundle and its submissions once the batch was handed to the submitter;
one that carries the first and neither of the others stopped while the bundle was still being made or signed. A failure that carries
none of the three shows nothing.
-}
stoppedBeforeSending :: [(T.Text, Value)] -> Bool
stoppedBeforeSending fields = has "sessionEvidence" && not (any has ["bundle", "bundleHash", "submissions"])
  where
    has name = isJust (lookup name fields)

-- | The submissions a failure lists, when it lists any.
listedSubmissions :: [(T.Text, Value)] -> Maybe [Object]
listedSubmissions fields = case lookup "submissions" fields of
    Nothing -> Nothing
    Just listed -> Just [row | Array submissions <- [listed], Object row <- toList submissions]

-- | A text a row holds under a key.
textOf :: Key -> Object -> Maybe T.Text
textOf key row = case KeyMap.lookup key row of
    Just (String said) -> Just said
    _ -> Nothing

-- | The transaction a row names.
submissionName :: Object -> Maybe T.Text
submissionName row = textOf "tx" row <|> textOf "identity" row

fateOf :: Object -> Fate
fateOf row
    | textOf "how" row `elem` [Just "sent", Just "found"] || textOf "case" row == Just "included" = OnChain
    | textOf "how" row == Just "sent-unknown" || textOf "case" row `elem` [Just "acknowledged", Just "timeout", Just "unknown"] = FateUnknown
    | otherwise = NotOnChain

-- | The rebuilds a failure lists, in order: each body whose window closed and the one built in its place.
replacements :: [(T.Text, Value)] -> [(T.Text, T.Text)]
replacements fields =
    [ (expired, sent)
    | Just (Array rebuilds) <- [lookup "rebuilds" fields]
    , Object rebuild <- toList rebuilds
    , Just expired <- [textOf "expired" rebuild]
    , Just sent <- [textOf "sent" rebuild]
    ]

{- | The bodies known to be off the chain, given those seen on it. A body that was built again spends what the one in its place spends, so it is off the chain once that one, or a later
one, is seen on it, and not before: the view that let it be built again may have been behind. A body that was never built again is off the chain when a fresh view shows it so.
-}
shownOffChain :: [T.Text] -> [(T.Text, Value)] -> [T.Text]
shownOffChain seen fields =
    [ body
    | Just (Bool True) <- [lookup "shown-off-chain" fields]
    , Just (String body) <- [lookup "transaction" fields]
    , body `notElem` concatMap (\(expired, sent) -> [expired, sent]) (replacements fields)
    ]
        <> foldr replaced [] (replacements fields)
  where
    replaced (expired, sent) proven
        | sent `elem` seen || sent `elem` proven = expired : proven
        | otherwise = proven

-- | The bodies of a step built again of which nothing shows whether they landed.
inDoubt :: [T.Text] -> [(T.Text, Value)] -> [T.Text]
inDoubt seen fields =
    filter (`notElem` (seen <> shownOffChain seen fields)) (map fst made <> [body | Just (String body) <- [lookup "transaction" fields], body `elem` map snd made, lookup "shown-off-chain" fields == Just (Bool True)])
  where
    made = replacements fields

{- | What is said of a deploy of this many transactions that ended in this failure. A registry that was created is named and called
complete, and the deploy is not to be run again. Otherwise: how many of its transactions are on the chain (nothing when none can be),
then what is known of the registry, and what to do. A run signed from a vault says of each transaction how it was sent, a run signed
with a key file says what case its journal records, and where the failure lists none, what the run handed over and saw stands for
it. With a transaction whose fate is not known, or none said of any, running the command again may pay twice for what already stands:
the last line then says to look on the chain first.
-}
stoppedLines :: Int -> Handled -> CreationState -> CommandFailure -> [String]
stoppedLines transactions handled state (CommandFailure _ why fields)
    | state == Created =
        [ stopped
        , "the registry was created and is complete: its publications and its creation are on the chain"
        ]
            <> names
            <> ["do not run the deploy again: this registry exists"]
    | otherwise = heading <> counts <> registry <> advice
  where
    (counts, advice)
        | handledBatch handled && stoppedBeforeSending fields =
            ( ["nothing of this run was sent, so none of its " <> show transactions <> " transactions is on the chain"]
            , ["the same command can be typed again; a run that finds this run's bundle still waiting for signatures stops and names it"]
            )
        | handledBatch handled && isNothing listed =
            ( ["how many of its " <> show transactions <> " transactions are on the chain is not known"]
            , [lookFirst "what it may have sent"]
            )
        | landed == 0 && unknown == 0 = ([], [])
        | otherwise =
            ( [counted <> ": " <> spent]
            , (if unknown == 0 then "the same command can be typed again: " <> again else lookFirst unknownOnes) : keepSeed
            )
    heading = [stopped | not (null counts) || state `elem` [SentUnsettled, SendingUnknown]]
    registry = case state of
        SentUnsettled -> mayExist "the transaction that creates it was sent and nothing shows whether it landed"
        SendingUnknown -> mayExist "nothing shows whether the transaction that creates it was sent"
        _ -> ["no registry was created by this run"]
    mayExist what =
        ["the registry may exist: " <> what]
            <> names
            <> concat
                [ ("before anything else, run: " <> creationStatus creation)
                    : "(AID: any KERI identifier, registered or not)"
                    : ["(FILE: the file that holds your provider token)" | "--koios-token-file FILE" `isInfixOf` creationStatus creation]
                | Just creation <- [handledCreation handled]
                ]
            <> [ "a checkpoint line in its answer means the registry exists: do not run the deploy again"
               , "registry-unresolved means the provider shows no usable registry under this token; a new one can take a few minutes to appear"
               ]
    names =
        concat
            [ ("state token: " <> T.unpack (creationStateToken creation))
                : ["registry: " <> T.unpack address | Just address <- [creationRegistry creation]]
            | Just creation <- [handledCreation handled]
            ]
    stopped = "this deploy stopped: " <> reason
    -- a new run finds the scripts of a seed only while that seed is unspent; nothing is asked of one that the run found spent, or that the
    -- creation of a registry that may exist may have spent
    keepSeed =
        [ "leave " <> T.unpack seed <> " unspent: the registry is created from it, and once it is spent a new run cannot use the scripts published for it"
        | not (handledStaged handled)
        , state == NotCreated
        , not ("seed-spent: " `isInfixOf` why)
        , handledSeedCarried handled || any (`elem` onChain) (handledSeedBodies handled)
        , Just seed <- [handledSeed handled]
        ]
    again
        | handledStaged handled = "it publishes everything anew, so the wallet needs the whole amount again"
        | otherwise = "it uses the scripts this wallet already published and publishes only the others"
    lookFirst what = "look on the chain for " <> what <> " first; only then run the command again: " <> again
    listed = listedSubmissions fields
    rows = concat listed
    -- a creation that made no registry is not one whose fate is unknown
    offChain = shownOffChain onChain fields <> [body | state == NotCreated, Just creation <- [handledCreation handled], body <- creationBodies creation]
    namedAs fate = [body | row <- rows, fateOf row == fate, Just body <- [submissionName row]]
    unnamed fate = length [() | row <- rows, fateOf row == fate, isNothing (submissionName row)]
    onChain = nub (handledSeen handled <> namedAs OnChain)
    unlisted = handledOver handled \\ mapMaybe submissionName rows
    landed = length onChain + unnamed OnChain
    unknownNamed = map T.unpack (nub (namedAs FateUnknown <> unlisted <> inDoubt onChain fields) \\ (onChain <> offChain))
    unknown = length unknownNamed + unnamed FateUnknown
    -- by their identifiers when each of them has one
    unknownOnes
        | unnamed FateUnknown > 0 = if unknown == 1 then "the unknown transaction" else "the unknown transactions"
        | [one] <- unknownNamed = "transaction " <> one
        | otherwise = "transactions " <> intercalate ", " unknownNamed
    counted =
        show landed
            <> " of its "
            <> show transactions
            <> (if transactions == 1 then " transaction" else " transactions")
            <> (if landed == 1 || transactions == 1 then " is on the chain" else " are on the chain")
            <> case unknown of
                0 -> ""
                1 -> ", one unknown"
                _ -> ", " <> show unknown <> " unknown"
    spent
        | landed == 0 = "what was spent is not known until the chain shows it"
        -- what only made the seed published nothing: its output is an ordinary output of the wallet
        | published == 0 = "its fee is spent, and the output it made stays in the wallet"
        | passed, landed == 1 = "its fee is spent, and the ada in a script it published is tied up"
        | passed = "their fees are spent, and the ada in " <> theirScripts <> " is tied up"
        | landed == 1 = "if its scripts passed, its fee is spent and the ada in a script it published is tied up; if they failed, its collateral is spent instead"
        | otherwise = "if their scripts passed, their fees are spent and the ada in " <> theirScripts <> " is tied up; where they failed, collateral is spent instead"
    published = landed - length (filter (`elem` handledSeedOnly handled) onChain)
    theirScripts = if published == 1 then "a script they published" else "the scripts they published"
    -- the receipt does not say whether a transaction's scripts passed; an output the run itself read on the chain shows they did
    passed = unnamed OnChain == 0 && all (`elem` handledSeen handled) onChain
    answer = listToMaybe [T.unpack said | row <- rows, Just said <- [textOf "ledgerAnswer" row]]
    reason
        -- the ledger names the closed validity window so
        | any ("OutsideValidityInterval" `isInfixOf`) (why : maybe [] pure answer) = "its time ran out"
        | otherwise = maybe why byName answer
    byName = T.unpack . refusedForFailures . ledgerFailureNames . T.pack

{- | The class, the reason and the fields Singular's receipt gives a failure: the failure's own when a command classified it, those Singular exports for a wait that gave up
('waitEnding'), and a client refusal in the failure's words otherwise.
-}
endingOf :: SomeException -> CommandFailure
endingOf failure = case fromException failure of
    Just classified -> classified
    Nothing -> maybe (CommandFailure ClientRefusal (failureWords failure) []) waitEnding (fromException failure)
