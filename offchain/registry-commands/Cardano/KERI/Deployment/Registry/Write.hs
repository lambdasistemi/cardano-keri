{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Write
Description : The registry commands as Singular writes

A registry command that sends transactions is one of Singular's writes: its journal is the registry's, its transactions are built here with
this program's builders and handed one by one to Singular's submit core, which signs them (the key file, or the vault at the end of its
staged run), journals, sends and confirms them, or stages them for an external signer; its one output is Singular's receipt, with its
exit status.
-}
module Cardano.KERI.Deployment.Registry.Write (
    refusedWithPlanned,
    refuse,
    zeroSpend,
    stopClass,
    preflight,
    finishCommand,
    textFields,
    resultKeysOf,
    DeployRun (..),
    DeployWriter,
    productionDeployWriter,
    withCommandTracing,
    withCommandTracingOn,
    noticeBeforeSending,
    leaveThrough,
    writeRegistry,
    registryToken,
    errorsAreATerminal,
    say,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.Registry (stateTokenName)
import Cardano.KERI.Deployment.Registry.Addresses (sayingNoAddress)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner (..))
import Cardano.KERI.Deployment.Registry.LedgerRefusal (namingLedgerRefusals)
import Cardano.KERI.Deployment.Registry.Provider (renderProviderNotBuilt, withTracedRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (providerRuntimeOf)
import Cardano.KERI.Deployment.Registry.SessionReads (ProviderUnreadable (..), providerOutage)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (IOException, SomeAsyncException, catch, fromException, throwIO, try)
import Control.Monad (forM_, void, when)
import Control.Tracer (Tracer (..))
import Data.Aeson (Value (..), toJSON)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Either (fromRight)
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.List (partition)
import Data.Maybe (isNothing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8', encodeUtf8)
import Lens.Micro ((^.))
import Singular.CLI.Command (WriteSettings (..))
import Singular.CLI.Failure (failWith, failWithFields)
import Singular.CLI.Finish (finishNaming)
import Singular.CLI.Live (receipt)
import Singular.CLI.Promise (matchesOutput, renderPromise)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Session (StagedEnd (..), StagedRun (..), WriteContext (..), confirmedTx, expecting, serviceEnv, submitBuilt)
import Singular.CLI.Steps (observeOutput, stateWrite)
import Singular.CLI.Trace (Event (..), How (..), SubmitVerdict (..), Trace (..), TraceLevel (..), TraceRequest (..), TxEvent (..), noTraceRequest, withTracing)
import Singular.Registry.ChainedView (StagedTransaction)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (Asset, LedgerProvider)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..), exitWith)
import System.IO (Handle, hFlush, hIsTerminalDevice, hPutStrLn, stderr, stdout)

{- | The token of a registry the release identity names: the state policy of the release and the name its seed gives, the asset the registry's
journal is kept under.
-}
registryToken :: ReleaseIdentity -> Either String Asset
registryToken identity = do
    hash <-
        maybe
            (Left "the release's state policy is not a script hash")
            (Right . ScriptHash)
            (hashFromBytes (rlStatePolicy (riRelease identity)))
    name <- stateTokenName (riSeed identity) (rlApplicationPolicy (riRelease identity))
    Right (PolicyID hash, AssetName (SBS.toShort name))

{- | Hand a built transaction to Singular's submit core under a journal step, and read its first output back against what it must hold: the
transaction as it left (signed, or unsigned when a staged run keeps it), laid over the later reads of this run when the run is staged. An
empty name is the command's to give: it is numbered in the order its transactions leave.
-}
leaveThrough :: WriteContext -> IORef Int -> Text -> ConwayTx -> IO ConwayTx
leaveThrough wc counter given tx = do
    name <-
        if T.null given
            then atomicModifyIORef' counter (\n -> (n + 1, wcCommand wc <> "-" <> T.pack (show n)))
            else pure given
    promise <- case toList (tx ^. bodyTxL . outputsTxBodyL) of
        first : _ -> pure (matchesOutput first)
        [] -> failWith ClientRefusal ("the step " <> T.unpack name <> " built a transaction with no output")
    (confirmed, ()) <- submitBuilt wc name (const (expecting (renderPromise promise))) (\_ -> pure (tx, ()))
    _ <- observeOutput wc name confirmed 0 promise
    pure (confirmedTx confirmed)

{- | Run a registry command as a write of the registry its release identity names: the journal under its token, the earlier run reconciled,
the runtime over the provider with its transactions leaving through Singular's submit core, and the receipt of the fields the body
gives. The body is told whether the run is staged for an external signer (nothing it settles is sent). The receipt is the value answered: the
command ends it through 'finishCommand', with the status of its class.
-}
writeRegistry ::
    Tracer IO Trace ->
    Text ->
    OpenedSigner ->
    ProviderSettings ->
    Maybe Int ->
    Asset ->
    (Bool -> LedgerProvider NoWitness IO -> RegistryRuntime -> Addr -> IO [(Text, Value)]) ->
    IO Value
writeRegistry tracer command opened provider confirmTimeout token body = do
    let writeSettings = WriteSettings provider (openedSigner opened) confirmTimeout
    stateWrite (serviceEnv tracer) Nothing token command writeSettings $ \wc reconciled -> do
        built <- withTracedRegistryProvider tracer provider $ \ledger -> do
            runtime <- providerRuntimeOf (providerMagic provider) (openedSigner opened) (stagedReader wc) ledger
            counter <- newIORef 1
            payer <- either (failWith ClientRefusal) pure (decodePaymentAddress (openedPayer opened))
            body (rtStaged runtime) ledger runtime{rtSettle = leaveThrough wc counter} payer
        fields <- either (failWith ClientRefusal . renderProviderNotBuilt) pure built
        announceSend wc
        -- the reconciliation of the earlier run, as Singular's own write reports it, stays in the receipt
        pure (receipt command Success (("reconciled", reconciled) : fields))

{- | The line a run says before it sends what it built: on a terminal, for a run that signs from a vault, whose submissions are not traced. The
arguments are whether standard error is a terminal, whether this run signs what it built itself, and how many transactions it built.
-}
noticeBeforeSending :: Bool -> Bool -> Int -> Maybe String
noticeBeforeSending terminal signsHere transactions
    | terminal && signsHere && transactions > 0 =
        Just ("signing and sending " <> show transactions <> (if transactions == 1 then " transaction" else " transactions") <> "; this can take a minute")
    | otherwise = Nothing

-- | Say the line of 'noticeBeforeSending' for a run that has built all it will send: a run that signs from a vault sends after its body returns.
announceSend :: WriteContext -> IO ()
announceSend wc = forM_ (wcStaged wc) $ \staged -> do
    terminal <- errorsAreATerminal
    built <- readIORef (srTxs staged)
    let signsHere = case srEnd staged of
            SignFromVault _ -> True
            WriteBundleFile _ -> False
    forM_ (noticeBeforeSending terminal signsHere (length built)) (say stderr)

-- | Whether standard error is a terminal; a handle that cannot be asked is not one.
errorsAreATerminal :: IO Bool
errorsAreATerminal = fromRight False <$> try @IOException (hIsTerminalDevice stderr)

-- | A line for the person at the terminal; a terminal that cannot be written to does not stop the command.
say :: Handle -> String -> IO ()
say errors line = void (try @IOException (hPutStrLn errors line >> hFlush errors))

{- | What a terminal says with no trace flag: one line for each transaction the node accepted, as it is sent. The summary the command ends
with says everything else.
-}
sentLines :: Handle -> Tracer IO Trace
sentLines errors = Tracer $ \case
    Trace _ (How (Tx TxSubmitted{submitVerdict = Accepted, submitTxId = sent})) ->
        say errors ("transaction " <> T.unpack sent <> " sent; waiting until it is on the chain")
    _ -> pure ()

-- | The fields of a receipt that are text: a label and the value it names, kept apart as they were made.
textFields :: [(Text, Text)] -> [(Text, Value)]
textFields fields = [(label, toJSON value) | (label, value) <- fields]

{- | Run a command with the tracing Singular's own commands run with, as Singular's binary composes it: the request of the command line (the flags @--trace@, @--trace-to@ and @--trace-format@), the process's
standard error, whether it is a terminal, and the phase log @SINGULAR_LOG@ names. With no trace flag, a terminal gets one line for each transaction as it is sent ('sentLines') and nothing of
Singular's own trace, and off a terminal nothing is written. With a flag, the trace is Singular's, at the level asked for; a destination or a format without a level gets the level
@how@, which shows every transaction. The receipt on standard output and the exit status do not depend on any of this.
-}
withCommandTracing :: TraceRequest -> (Tracer IO Trace -> IO a) -> IO a
withCommandTracing request body = do
    terminal <- errorsAreATerminal
    withCommandTracingOn stderr terminal request body

-- | 'withCommandTracing' with the handle it writes to and whether that handle is a terminal.
withCommandTracingOn :: Handle -> Bool -> TraceRequest -> (Tracer IO Trace -> IO a) -> IO a
withCommandTracingOn errors terminal request body = do
    phaseLog <- lookupEnv "SINGULAR_LOG"
    let plain = terminal && request == noTraceRequest
        level
            | plain = Just TraceOff
            | terminal && isNothing (requestLevel request) = Just TraceHow
            | otherwise = requestLevel request
    withTracing (Just errors) terminal (phaseLog >>= \path -> if null path then Nothing else Just path) request{requestLevel = level} $
        \tracer -> body (if plain then tracer <> sentLines errors else tracer)

{- | Run a command to its receipt: the tracing of 'withCommandTracing', the receipt Singular's write of the command makes (or the failure it ends in) printed on
standard output, and the exit status of its class. Every step of the command that can refuse is inside it, so every refusal leaves the same way.
-}
finishCommand :: TraceRequest -> Text -> (Tracer IO Trace -> IO Value) -> IO ()
finishCommand request command body = do
    made <- newIORef Nothing
    code <- withCommandTracing request $ \tracer ->
        finishNaming (filter (`notElem` map fst listedValues) (resultKeysOf command)) tracer command Nothing $ do
            answered <- sayingNoAddress (namingLedgerRefusals (body tracer))
            writeIORef made (Just answered)
            pure answered
    terminal <- fromRight False <$> try @IOException (hIsTerminalDevice stdout)
    when (terminal && code == ExitSuccess) $ readIORef made >>= mapM_ (mapM_ (say stdout . T.unpack) . listedLines)
    exitWith code

{- | The values of a receipt that are lists, each with what a terminal says of one of its entries. Singular's summary shows a list as JSON on one line, so
these names are kept from it and said after it, one line for each entry: a folded request by its output, its kind and the identifier it is for, a
skipped one by its output and the reason.
-}
listedValues :: [(Text, KeyMap.KeyMap Value -> Text)]
listedValues =
    [ ("folded", \entry -> T.unwords [field "output" entry, field "kind" entry, identifierOf (field "key" entry)])
    , ("skipped", \entry -> T.unwords [field "output" entry, field "reason" entry])
    ]
  where
    field name entry = case KeyMap.lookup name entry of
        Just (String text) -> text
        _ -> ""

-- | The lines a terminal is given for the lists a receipt holds ('listedValues'), or for each empty one that it holds none.
listedLines :: Value -> [Text]
listedLines = \case
    Object answered -> concatMap (linesOf answered) listedValues
    _ -> []
  where
    linesOf answered (name, one) = case KeyMap.lookup (Key.fromText name) answered of
        Just (Array entries)
            | null entries -> [name <> ": none"]
            | otherwise -> [name <> ": " <> one entry | Object entry <- toList entries]
        _ -> []

{- | The identifier a request's key spells, from the hexadecimal a receipt gives it in: a qualified identifier's bytes are its text, as a person knows
it. Bytes that spell no such text stay as they are given.
-}
identifierOf :: Text -> Text
identifierOf given = case decodeUtf8' <$> (convertFromBase Base16 (encodeUtf8 given) :: Either String ByteString) of
    Right (Right text) | not (T.null text), T.all qualified text -> text
    _ -> given
  where
    qualified letter = isAsciiUpper letter || isAsciiLower letter || isDigit letter || letter == '-' || letter == '_'

-- | What a command that sent nothing says: the check it can make, and that it cost nothing.
zeroSpend :: String
zeroSpend = "nothing was submitted; nothing was spent"

-- | Refuse by name before anything was submitted: Singular's client refusal, with the sentence that nothing was spent as a field of its own.
refuse :: String -> IO a
refuse why = failWithFields ClientRefusal why [("spend", toJSON zeroSpend)]

{- | The steps of a command before its write starts. A provider that cannot be reached, or that fails at its backend, in any of them ends the command as
Singular's node-unavailable, with nothing spent; every other failure keeps its own class.
-}
preflight :: IO a -> IO a
preflight action =
    action `catch` \failure -> case providerOutage failure of
        Just said | not (isAsync failure) -> failWithFields NodeUnavailable (reasonOf failure said) [("spend", toJSON zeroSpend)]
        _ -> throwIO failure
  where
    isAsync failure = case fromException failure of
        Just (_ :: SomeAsyncException) -> True
        Nothing -> False
    reasonOf failure said = case fromException failure of
        Just (ProviderUnreadable why) -> why
        Nothing -> said

{- | The class a command's stop ends in when its cause may be the provider being down: node-unavailable when the provider is down and nothing of this run was
sent to the node; a client refusal otherwise, which Singular's write makes partial, naming what was sent, when its journal records a send.
-}
stopClass :: Bool -> Bool -> OutcomeClass
stopClass sent down
    | down && not sent = NodeUnavailable
    | otherwise = ClientRefusal

{- | The values a person keeps from the receipt of each write, which the summary at a terminal shows after the outcome, in this order. They are the receipt's own names, the ones the
runbook has the person read: the deployment's state token; a booking's output (the request) and its deadline; a fold's transaction, its fee, the requests it folded, those it skipped and what is left to fold; a return's
transaction, the request it returned, the refund and the tip it paid; an advance's transaction, its fee, the sequence reached, the checkpoint output it spent and the one it made, and over a claim that it
refuted it, the part of the stake and the premium paid to the sender and what went to the treasury; a lift's transaction, its fee, the sequence reached, the two checkpoint outputs, the bond restored and the
premium paid and to whom; a claim's transaction, its fee, the number claimed, the stake, the time it can be settled from, whether the rotation has its receipts, and the two checkpoint outputs; a settlement's transaction, its fee, the number settled, the claimant, what the claimant was paid and the two checkpoint outputs. A command that is not one of these shows none.
-}
resultKeysOf :: Text -> [Text]
resultKeysOf = \case
    "registry deploy" -> ["stateToken"]
    "registry register" -> ["booking-output", "deadline-ms"]
    "registry fold" -> ["fold-transaction", "fold-fee", "folded", "skipped", "left"]
    "registry return" -> ["return-transaction", "return-request", "refund-address", "refund-lovelace", "tip-lovelace", "return-fee"]
    "registry advance" -> ["advance-transaction", "advance-fee", "sequence", "checkpoint-spent", "checkpoint-output", "claim-refuted", "claim-stake-paid", "premium-paid", "treasury-donation"]
    "registry claim" -> ["claim-transaction", "claim-fee", "claimed-sequence-number", "claim-stake", "settle-from", "rotation-receipts", "checkpoint-spent", "checkpoint-output"]
    "registry settle" -> ["settle-transaction", "settle-fee", "settled-sequence-number", "claimant", "claimant-paid", "checkpoint-spent", "checkpoint-output"]
    "registry lift" -> ["lift-transaction", "lift-fee", "sequence", "checkpoint-spent", "checkpoint-output", "freeze-bond-restored", "premium-paid", "premium-paid-to"]
    "attestation publish" -> ["policy-id", "reference-output", "publish-transaction", "attestation-reference"]
    "attestation mint" -> ["attestation-name", "attestation-output", "mint-transaction", "attestation-replies"]
    "attestation burn" -> ["burn-transaction", "attestation-name", "burn-fee"]
    "registry overlay" -> ["overlay"]
    _ -> []

{- | A refusal of a command that had already formed a part of what it would have made: the fields of what it had settled (the keys given) stay at the top of the receipt, and the others are what the command planned, and stay under @expected@ (the name Singular's own
refusals give planned values), never at the top of the receipt, where a success has its result.
-}
refusedWithPlanned :: OutcomeClass -> [Text] -> String -> [(Text, Value)] -> IO a
refusedWithPlanned class' settled why fields =
    failWithFields
        class'
        why
        ( kept
            <> [("expected", Object (KeyMap.fromList [(Key.fromText k, v) | (k, v) <- planned])) | not (null planned)]
        )
  where
    (kept, planned) = partition ((`elem` settled) . fst) fields

{- | The transactions the staged run of a write holds, read as they stand, in the order they were built: Singular's own record of them.
A write that is not staged has none to give, which is how the runtime knows it is not. The reads of the command are laid over them.
-}
stagedReader :: WriteContext -> Maybe (IO [StagedTransaction])
stagedReader wc = fmap (map snd) . readIORef . srTxs <$> wcStaged wc

-- | What the body of a deployment is given by the write it runs through: the reconciliation of an earlier run, the runtime over the provider with its transactions leaving through the write, and the paying address.
data DeployRun = DeployRun
    { deployReconciled :: !Value
    , deployRuntime :: !RegistryRuntime
    , deployPayer :: !Addr
    }

{- | The write a deployment is run through: the tracer, the signer opened, the provider, the confirmation time, the token the journal is kept under, and the body, which builds
and sends the ten transactions and answers the receipt. The packaged command's is Singular's write; a test hands in one that gives the body a runtime of its own.
-}
type DeployWriter = Tracer IO Trace -> OpenedSigner -> ProviderSettings -> Maybe Int -> Asset -> (DeployRun -> IO Value) -> IO Value

-- | Singular's write of a deployment: the journal under the token, the earlier run reconciled, the runtime over the provider.
productionDeployWriter :: DeployWriter
productionDeployWriter tracer opened provider confirmTimeout token body =
    stateWrite (serviceEnv tracer) Nothing token "registry deploy" (WriteSettings provider (openedSigner opened) confirmTimeout) $ \wc reconciled -> do
        built <- withTracedRegistryProvider tracer provider $ \ledger -> do
            runtime <- providerRuntimeOf (providerMagic provider) (openedSigner opened) (stagedReader wc) ledger
            counter <- newIORef 1
            payer <- either (failWith ClientRefusal) pure (decodePaymentAddress (openedPayer opened))
            body
                DeployRun
                    { deployReconciled = reconciled
                    , deployRuntime = runtime{rtSettle = leaveThrough wc counter}
                    , deployPayer = payer
                    }
        answered <- either (failWith ClientRefusal . renderProviderNotBuilt) pure built
        announceSend wc
        pure answered
