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
    stringSetting,
    flagSetting,
    intSetting,
    RegistryWriter,
    productionWriter,
    phrase,
    zeroSpend,
    attemptRow,
    attemptRows,
    failureRow,
    renderSubmitFailure,
    renderRefusal,
    renderTxIn,
    hex,
    dieZero,
    RegistryResolver,
    resolveRegistryFor,
    productionResolver,
    resolverOverAccess,
    readExport,
    parseRequestReference,
    openRegistryKoios,
    shippedOpeners,
    renderAddress,
    openSignerFor,
    ProofCustody (..),
    openRegistryKoiosFold,
    renderTransition,
    loadPrimaryBlueprint,
    renderRegistryRefusal,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport, replayJointExport)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (
    KoiosAccess (..),
    KoiosOpened (..),
    openKoios,
    openKoiosRuntime,
    renderKoiosStartFailure,
 )
import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.Registry (DepositFloor (..), depositFloorTotal)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    DenominatorNote (..),
    Refusal (..),
    RegistryRuntime,
    SubmitError (..),
    feeOf,
    renderBoundary,
    renderBudgetOver,
    submitBoundary,
 )
import Cardano.KERI.Deployment.Registry.Derivation (
    DerivationAccess,
    blueprintFilePlaceholder,
    deriveDeployment,
    koiosDerivationAccess,
    renderDerivationRefusal,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner, openSigner, renderSignerRefusal)
import Cardano.KERI.Deployment.Registry.Provider (
    KoiosFoldOpener,
    KoiosOpener,
    Openers (..),
    evidence,
    nonEmptyDirectory,
    printHandoffReport,
    reasonText,
 )
import Cardano.KERI.Deployment.Registry.Readback (
    Transition (..),
    TransitionEvidence (..),
    TransitionKind (..),
 )
import Cardano.KERI.Deployment.Registry.Write (writeRegistry)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr, getNetwork, serialiseAddr)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Exception (IOException, try)
import Data.Aeson (Value)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Char (toUpper)
import Data.Text (Text)
import Data.Text qualified as T
import OptEnvConf qualified as Opt
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.RegistryReading (RegistryRefusal (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)
import System.IO.Error (ioeGetErrorString, isDoesNotExistError, isPermissionError)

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

{- | The write a registry command is run through: the command's name, the signer opened, the provider and the confirmation time, the registry's token and
the body, which builds and sends the transactions over the runtime it is given. The packaged command's is Singular's write; a test hands in one that gives the body
a runtime of its own and prints the receipt and exits as Singular's write does.
-}
type RegistryWriter = Text -> OpenedSigner -> ProviderSettings -> Maybe Int -> Asset -> (KoiosOpened -> RegistryRuntime -> Addr -> IO [(Text, Value)]) -> IO ()

-- | Singular's write of the registry the token names.
productionWriter :: RegistryWriter
productionWriter command opened provider confirmTimeout token body =
    writeRegistry command opened provider confirmTimeout token (\_ koios runtime payer -> body koios runtime payer)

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

{- | Read the two files of a registry, of either version, at the entry point of a command. A record of the
earlier development form is read and refused here, by name and in plain words, before a provider is opened:
this version builds no transaction for it.
-}

{- | How a command that acts on a registry gets the deployment its token names: the release identity and the references, from the primary blueprint
and the token alone. The production resolver reads the chain; a test hands in the registry it knows.
-}
type RegistryResolver = KoiosAccess -> Blueprint -> Asset -> IO (Either String (ReleaseIdentity, ReferenceRecord))

-- | The deployment the token names, or the command stops by name before anything is read or spent.
resolveRegistryFor :: RegistryResolver -> String -> FilePath -> KoiosAccess -> Blueprint -> Asset -> IO (ReleaseIdentity, ReferenceRecord)
resolveRegistryFor resolver operation blueprintPath access blueprint token =
    resolver access blueprint token >>= either (\why -> dieZero (operation <> ": " <> replaceFile why)) pure
  where
    replaceFile = T.unpack . T.replace (T.pack blueprintFilePlaceholder) (T.pack blueprintPath) . T.pack

{- | The production resolver: the derivation of the registry's deployment from the chain by its state token, from the provider alone. A token the chain does not
resolve, or a registry of an earlier generation, is refused by name before anything is built or spent.
-}
productionResolver :: RegistryResolver
productionResolver access blueprint token =
    openKoios (pure []) (\_ -> pure ()) access >>= \case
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
openSignerFor verb provider signer =
    openSigner (providerMagic provider) signer
        >>= either (\refusal -> dieZero ("registry " <> verb <> " " <> phrase Command <> ": " <> renderSignerRefusal refusal)) pure

-- | What the report may say of the proof output the premint left, once the booking stopped.
data ProofCustody
    = -- | the booking never reached the node, or was refused: the output is unspent
      StaysWithController
    | -- | the booking was handed over and not seen to settle: it spends the proof output if it landed
      MayBeSpent !TxId

-- | The opener the fold ships for Koios: the key is checked against the paying address, then the runtime and the session.
openRegistryKoiosFold :: KoiosFoldOpener
openRegistryKoiosFold access use = do
    payer <- either dieZero pure (decodePaymentAddress (koiosFundingAddress access))
    refuseExternalSigner (koiosSigningKey access)
    opened <- openKoios (pure []) printHandoffReport access
    session <- either (dieZero . renderKoiosStartFailure) pure opened
    use session payer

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
