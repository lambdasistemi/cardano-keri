{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Read
Description : The read side of @ckeri status@ and @ckeri checkpoint@

The registry read flags and mode, the readback body, the rendering of what it reads, and what a command that only reads says when
its provider cannot be read.
-}
module Cardano.KERI.Deployment.Registry.Command.Read (
    RegistryReadFlags (..),
    RegistryReadMode (..),
    registryReadFlagsParser,
    registryReadMode,
    ProviderReadOpener,
    openRegistryProviderRead,
    sayingUnread,
    stoppingUnread,
    resolvingUnread,
    unacquired,
    runRegistryReadbackOver,
    renderReadback,
    renderStatus,
) where

import Cardano.KERI.AID.Checkpoint.Suspension (RecordedRotation (..), SuspensionClaim (..))
import Cardano.KERI.AID.Consumer (CheckpointRecord (..))
import Cardano.KERI.AID.Reader (Status (..), statusWord)
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (replayJointExport)
import Cardano.KERI.Deployment.Registry.Addresses (hidingAddresses)
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment, tryNode, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    flagSetting,
    hex,
    intSetting,
    loadPrimaryBlueprint,
    nonEmptyDirectorySetting,
    renderAddress,
    renderInstantUtc,
    renderRefusal,
    renderRegistryRefusal,
    renderTransition,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (recordConfiguration))
import Cardano.KERI.Deployment.Registry.Pending (PendingBooking (..), bookingIsPast, pastDeadlineAdvice, pendingBookings)
import Cardano.KERI.Deployment.Registry.Provider (renderProviderNotBuilt, shownHost, withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Readback (
    LinkFailure (..),
    Linked (..),
    Readback (..),
    renderLink,
    verifyInstalledWriter,
 )
import Cardano.KERI.Deployment.Registry.SessionReads (acquireWords, providerOutage, readWords)
import Cardano.KERI.Deployment.Registry.Status (IdentifierStatus (..), Proof (..), Unanswered (..), readStatus)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Address (decodeAddr)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Applicative ((<|>))
import Control.Exception (Exception (..), IOException, catch, throwIO, try)
import Control.Monad (unless, when, (>=>))
import Control.Tracer (nullTracer)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.CESR (Primitive (..), parsePrimitive, qb64Aid)
import Numeric.Natural (Natural)
import OptEnvConf qualified as Opt
import Singular.CLI.Command (CLIError (..), renderCLIErrorFor)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.RegistryReading (completeRegistry)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure, Asset, HistoryFailure (..), LedgerProvider (..), ReadFailure (..), Session (..))
import Singular.Registry.ProviderAddress (ProviderAddress, notAnAddress, providerAddress, shownAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Environment (getArgs, getEnvironment)
import System.Exit (ExitCode (..), exitFailure, exitWith)
import System.IO (hFlush, hPutStrLn, stderr, stdout)

{- | What @ckeri status@ and @ckeri checkpoint@ are given beside their identifier and provider address to read the
registry: the registry (its state token, or its address), the blueprint, and the provider settings @registry fold@ takes. With
none of the registry and blueprint settings the command is refused.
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

-- | What a command reads.
data RegistryReadMode
    = -- | the registry, through the ledger provider: the token it is named by, the blueprint, the network magic
      ReadRegistry !Asset !FilePath !Int
    deriving stock (Show, Eq)

registryReadFlagsParser :: Opt.Parser RegistryReadFlags
registryReadFlagsParser = do
    rrStateToken <- Opt.optional (flagSetting "state-token" "Read the rebuilt registry: its state token, POLICY.NAME in hex (the release it was made by is derived from the chain)")
    rrRegistryAddress <- Opt.optional (flagSetting "registry" "Read the rebuilt registry: the address of its state, which gives the token and the network")
    rrBlueprint <- Opt.optional (flagSetting "blueprint" "Read the rebuilt registry: the immutable Aiken plutus.json")
    rrNetworkMagic <- Opt.optional (intSetting "network-magic" Nothing "Cardano network magic of the rebuilt registry's provider, a shared wallet setting: also CWT_NETWORK_MAGIC or the wallet configuration file; given with --registry it must be the address's own")
    rrKoiosTokenFile <-
        Opt.optional $
            flagSetting "koios-token-file" "File holding the Koios bearer token, read by the transport (rebuilt registry)"
    rrNetworkTime <-
        Opt.optional $
            nonEmptyDirectorySetting "network-time" "Directory of the network time, as public Singular reads it (rebuilt registry)"
    rrQualifiedExport <- Opt.optional (flagSetting "qualified-export" "Verify this signed historical export against the protected registry and its installed writer")
    pure RegistryReadFlags{..}

-- | The registry the flags name: its token or address, and the blueprint; a line that names neither is refused.
registryReadMode :: RegistryReadFlags -> Either String RegistryReadMode
registryReadMode flags = case (named, rrBlueprint flags) of
    (Just _, Just blueprint) -> do
        completed <- first renderRegistryRefusal (completeRegistry [] given)
        token <- case lookup "--state-token" completed of
            Just (Just spelling) -> first T.unpack (parseStateToken (T.pack spelling))
            _ -> Left "registry-incomplete: reading the rebuilt registry needs --state-token or --registry"
        magic <- case lookup "--network-magic" completed of
            Just (Just spelling) | [(n, "")] <- reads spelling -> Right n
            _ -> Left "registry-incomplete: reading the rebuilt registry needs --network-magic, a shared wallet setting (the flag, CWT_NETWORK_MAGIC or the wallet configuration file)"
        Right (ReadRegistry token blueprint magic)
    (Nothing, Nothing)
        | isJust (rrQualifiedExport flags) -> Left "qualified verification needs the protected registry (--state-token or --registry) and the blueprint"
        | isJust (rrKoiosTokenFile flags) || isJust (rrNetworkTime flags) ->
            Left "registry-flags-without-registry: --koios-token-file and --network-time are for the rebuilt registry, which is chosen with --state-token (or --registry) and --blueprint"
        | otherwise -> Left "registry-not-selected: ckeri status and ckeri checkpoint read a registry; choose it with --state-token (or --registry) and --blueprint, or in singular.json"
    _ -> Left "registry-incomplete: reading the rebuilt registry needs --state-token (or --registry) and --blueprint together"
  where
    named = rrStateToken flags <|> rrRegistryAddress flags
    given =
        [(flag, Just value) | (flag, Just value) <- [("--state-token", rrStateToken flags), ("--registry", rrRegistryAddress flags)]]
            <> [("--network-magic", Just (show magic)) | Just magic <- [rrNetworkMagic flags]]

-- | Stop with a named reason before anything was submitted: nothing was spent. The read commands print their refusal as a line on standard error and end with status 1.
dieZero :: String -> IO a
dieZero message = do
    hidden <- hidingAddresses <$> getEnvironment <*> getArgs
    hPutStrLn stderr ("ckeri: " <> hidden message) >> hPutStrLn stderr zeroSpend >> exitFailure

{- | A provider's address that is no http or https address is a wrong setting, refused as the registry commands refuse it: status 2, before anything
is read, and nothing of the text as given.
-}
refuseAddress :: IO a
refuseAddress = do
    hPutStrLn stderr ("ckeri: " <> renderCLIErrorFor "ckeri" (BadValue "--koios-url" notAnAddress))
    hPutStrLn stderr zeroSpend
    exitWith (ExitFailure 2)

-- | A read the command has no answer without was not answered: 'sayingUnread' says so.
data Unread = Unread
    deriving stock (Show)

instance Exception Unread

{- | Run a command that only reads the chain. When its provider cannot be read it ends as Singular's node-unavailable, with nothing on standard
output and one line on standard error: what was not read, the host of the provider, and that the command sent nothing and can be run again. Nothing
else is said: no exception, nothing the provider answered, and of its address only the host, since the rest may carry a user, a password or a token.
-}
sayingUnread :: String -> String -> IO a -> IO a
sayingUnread what url command =
    command `catch` \failure ->
        if isJust (fromException failure :: Maybe Unread) || isJust (providerOutage failure)
            then do
                hPutStrLn stderr ("ckeri: " <> what <> " could not be read from the provider at " <> shownHost url <> "; this command sent nothing and can be run again")
                exitWith (exitCodeOf NodeUnavailable)
            else throwIO failure

{- | A session that stops its command at a read the provider did not answer, wherever the command makes it, so that no part of a state is printed as if it
were the whole answer.

The line between two kinds of read is drawn here. A read of the outputs or of the tip is one the command has nothing without: every failure
'providerOutage' names stops it. A read that follows the links from the stored state to its evidence stops it only when the provider could not be reached
or no longer holds the point asked, which asking again can cure; a read the provider refuses (an operation it does not cover, another network) would be
refused again, and stays the reason of its link in the readback.
-}
stoppingUnread :: Session w IO -> Session w IO
stoppingUnread served =
    served
        { outputs = outputs served >=> stopWhen withoutAnswer
        , tipObservation = tipObservation served >>= stopWhen withoutAnswer
        , inclusion = inclusion served >=> stopWhen unreached
        , tokenPath = \asset from -> tokenPath served asset from >>= stopWhen unreachedHistory
        , transactions = transactions served >=> stopWhen unreachedHistory
        }
  where
    stopWhen :: (e -> Bool) -> Either e a -> IO (Either e a)
    stopWhen stops answered = do
        when (either stops (const False) answered) (throwIO Unread)
        pure answered
    unreached :: ReadFailure -> Bool
    unreached = \case
        ProviderUnavailable _ -> True
        ReleasedSession _ -> True
        _ -> False
    unreachedHistory :: HistoryFailure -> Bool
    unreachedHistory = \case
        HistoryReadFailure failure -> unreached failure
        _ -> False
    withoutAnswer :: ReadFailure -> Bool
    withoutAnswer failure = unreached failure || isJust (providerOutage (toException failure))

{- | The resolver of a command that only reads: the sessions it derives the registry over stop the command as 'stoppingUnread' says. A released point is
among what stops it there, though 'providerOutage' does not name it: the commands that write keep what they had.
-}
resolvingUnread :: RegistryResolver -> RegistryResolver
resolvingUnread resolver settings ledger =
    resolver settings LedgerProvider{acquire = acquired, submitTx = submitTx ledger}
  where
    -- the derivation does not say a refusal in words, so it is said here, before the derivation sees it
    acquired wanted use = acquire ledger wanted (use . sayingRefused . stoppingUnread) >>= either unacquired (pure . Right)
    sayingRefused served =
        served{outputs = outputs served >=> either (dieZero . ("provider-read-failed: " <>) . readWords) (pure . Right)}

-- | A session that could not be acquired: the provider not read, or, for any other cause, a refusal that names it.
unacquired :: AcquireFailure -> IO a
unacquired failure
    | isJust (providerOutage (toException failure)) = throwIO Unread
    | otherwise = dieZero ("provider-not-acquired: " <> acquireWords failure)

-- | How the readback opens the provider: no key and no payer, since nothing is signed.
type ProviderReadOpener = ProviderSettings -> (LedgerProvider NoWitness IO -> IO ()) -> IO ()

-- | The opener the readback ships: the ledger provider built from the settings.
openRegistryProviderRead :: ProviderReadOpener
openRegistryProviderRead settings use =
    withRegistryProvider settings use >>= either (dieZero . renderProviderNotBuilt) pure

{- | Read the checkpoint of an identifier, exactly as signed and booked, through the ledger provider, and print
what the registry stores for it with the references that tie it to the booking.
-}
runRegistryReadbackOver :: RegistryResolver -> ProviderReadOpener -> RegistryReadFlags -> Asset -> FilePath -> Text -> Text -> IO ()
runRegistryReadbackOver resolver open flags token blueprintPath url aid = do
    identifier <- case parsePrimitive (TE.encodeUtf8 aid) of
        Right (Ed25519PublicKey _, rest) | B8.null rest -> pure (TE.encodeUtf8 aid)
        Right (SelfAddressing _, rest) | B8.null rest -> pure (TE.encodeUtf8 aid)
        _ -> dieZero "aid-invalid: the identifier must be one complete qualified B, D or E identifier, as it was signed"
    address <- maybe refuseAddress pure (providerAddress (T.unpack url))
    primary <- loadPrimaryBlueprint blueprintPath >>= either dieZero pure
    let settings =
            ProviderSettings
                { providerUrl = address
                , providerMagic = maybe 1 fromIntegral (rrNetworkMagic flags)
                , providerTokenFile = rrKoiosTokenFile flags
                , providerTimeDirectory = rrNetworkTime flags
                }
    sayingUnread "the checkpoint" (shownAddress address) $ do
        (identity, record) <- resolveRegistryFor nullTracer (resolvingUnread resolver) "status" blueprintPath settings primary token >>= either dieZero pure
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
        let waitingRequests served = either (const Nothing) Just <$> tryNode (pendingBookings served deployment identifier)
        open settings $ \ledger ->
            latestSessionOf
                ledger
                (providerMagic settings)
                ( \served -> do
                    let session = stoppingUnread served
                    observed <- readStatus identity deployment session identifier
                    checked <- case (proof, observed) of
                        -- a read the provider did not answer ends the command as any other such read does
                        (_, Left _) -> throwIO Unread
                        (Nothing, Right found) -> pure (Right (found, Nothing))
                        (Just (writer, tip), Right found@(Checkpointed result CheckpointLive _)) ->
                            case readbackLinks result of
                                -- a qualified read says the prefix is verified only when every link of the readback holds, the token among them
                                Left (link, failure) -> pure (Right (found, Just ("the link " <> renderLink link <> " failed: " <> renderLinkFailure failure)))
                                Right _ -> do
                                    verified <- verifyInstalledWriter deployment session (txInOfReference (recordConfiguration record)) result writer tip
                                    pure ((\() -> (found, Nothing)) <$> verified)
                        -- nothing but a live checkpoint qualifies a prefix
                        (Just _, Right found) -> pure (Right (found, Just ("the status of this identifier is " <> statusWord (statusOf found))))
                    -- the requests that wait are listed beside the state: a read of them that fails is said and takes nothing else away
                    traverse (\(found, unverified) -> (,,) found unverified <$> waitingRequests served) checked
                )
                >>= \case
                    Left failure -> unacquired failure
                    Right (Left failure) -> dieZero ("provider-read-failed: " <> failure)
                    Right (Right (found, unverified, waiting)) -> do
                        mapM_ putStrLn (renderStatus (riMaxEquivocators identity) (claimWindowMilliseconds <$> riClaimTerms identity) address aid found <> renderWaiting waiting)
                        case (proof, unverified) of
                            (Just _, Just why) -> putStrLn ("qualified-prefix: not verified: " <> why)
                            (Just _, Nothing) -> do
                                putStrLn "qualified-prefix: verified through the installed checkpoint"
                                putStrLn "off-chain freshness: unresolved"
                                putStrLn "credential spending: separate authorization required"
                            (Nothing, _) -> pure ()
                        hFlush stdout
                        case statusExit found of
                            Just code -> hPutStrLn stderr zeroSpend >> exitWith code
                            Nothing -> unless (null unverified) (hPutStrLn stderr zeroSpend >> exitFailure)

-- | The status of an identifier, which where nothing is decided is that the read is unavailable.
statusOf :: IdentifierStatus -> Status
statusOf = \case
    Checkpointed _ word _ -> word
    Convicted word _ _ -> word
    TerminationBooked word _ -> word
    Unheld word _ -> word
    Unavailability _ _ -> ReadUnavailable

{- | The status a command ends with where nothing is decided: Singular's proof
that is missing for a history not had, its proof that is inconsistent for what
contradicts itself.
-}
statusExit :: IdentifierStatus -> Maybe ExitCode
statusExit = \case
    Unavailability Contradiction _ -> Just (exitCodeOf ProofInconsistent)
    Unavailability HistoryNotWhole _ -> Just (exitCodeOf ProofMissing)
    Unavailability HoldersNotRead _ -> Just (exitCodeOf ProofMissing)
    _ -> Nothing

{- | What @status@ and @checkpoint@ print of an identifier: the status third,
or fourth after @checkpoint: none@, and in every answer a line that begins
@checkpoint@. A claimed or a suspended checkpoint says, before what it stores,
that its keys are not to be relied on.
-}
renderStatus :: Maybe Natural -> Maybe Integer -> ProviderAddress -> Text -> IdentifierStatus -> [String]
renderStatus faultBound claimWindow url aid = \case
    Checkpointed readback word record ->
        let (heading', stored) = splitAt 2 (renderReadback faultBound url aid (Just readback))
         in heading' <> [statusLine word] <> renderRecord claimWindow record <> stored
    Convicted word ref sn ->
        heading <> [statusLine word, "checkpoint-output: " <> renderTxIn ref, "holder: convicted checkpoint " <> renderTxIn ref, "sequence-number: " <> show sn]
    TerminationBooked word ref ->
        heading <> ["checkpoint: none (the booked termination holds its token)", statusLine word, "holder: termination request " <> renderTxIn ref]
    Unheld word proof ->
        absent <> [statusLine word, renderProof proof]
    Unavailability HistoryNotWhole reason ->
        absent <> [statusLine ReadUnavailable, "reason: " <> reason]
    Unavailability _ reason ->
        heading <> [statusLine ReadUnavailable, "checkpoint: not determined (" <> reason <> ")", "reason: " <> reason]
  where
    absent = renderReadback faultBound url aid Nothing
    heading = take 2 absent
    statusLine word = "status: " <> statusWord word
    renderProof Proof{proofGenesis, proofFolds, proofOutput, proofRoot} =
        "proof: "
            <> show proofFolds
            <> (if proofFolds == 1 then " fold from " else " folds from ")
            <> T.unpack (renderTransactionId proofGenesis)
            <> " to "
            <> renderTxIn proofOutput
            <> ", root "
            <> hex proofRoot

{- | What a checkpoint records beside its live state: that its keys are not to be relied on, and of an open claim the address
it records, the stake it holds, and the first moment a settlement is accepted. A settlement pays that address; nothing on the
chain ties it to who made or funded the claim. That moment is the claim's opening time plus the claim window
of the registry (the Lean @c.openedAt + p.window ≤ t@); where the window is not recorded it is not stated.
-}
renderRecord :: Maybe Integer -> CheckpointRecord -> [String]
renderRecord claimWindow = \case
    NoRecord -> []
    OpenClaim SuspensionClaim{scSuspender, scSn, scOpenedAt, scStake} ->
        [ "keys: do not rely on them; a rotation to sequence number " <> show scSn <> " is claimed and the claim is open"
        , "claimant: " <> maybe ("not an address (" <> hex scSuspender <> ")") renderAddress (decodeAddr scSuspender)
        , "claim-stake: " <> show scStake
        , case claimWindow of
            Just window -> "settle-from: " <> renderInstantUtc (scOpenedAt + window)
            Nothing ->
                "claim-opened-at: "
                    <> renderInstantUtc scOpenedAt
                    <> " (the registry's claim window is not recorded, so the time a settlement is accepted from is not shown)"
        ]
    SettledClaim RecordedRotation{rrSn} ->
        ["keys: do not rely on them, nor on content this checkpoint anchors; the claimed rotation to sequence number " <> show rrSn <> " has settled"]

{- | The requests the provider shows pending for the identifier, one to a line with its output, deposit and deadline. A provider
may leave one out, so with none it says only that it shows none; nothing is read when it says it was not.
-}
renderWaiting :: Maybe [PendingBooking] -> [String]
renderWaiting = \case
    Nothing -> ["pending-requests: not read (the provider did not answer the read of them)"]
    Just [] -> ["pending-requests: the provider shows none for this identifier"]
    Just bookings ->
        [ "pending-request: "
            <> renderTxIn (bookingRef booking)
            <> (if bookingIsPast booking then " (booked, past its deadline: " <> pastDeadlineAdvice (renderTxIn (bookingRef booking)) <> "), deposit " else " (booked, not folded yet), deposit ")
            <> show (bookingDeposit booking)
            <> " lovelace, deadline "
            <> renderInstantUtc (bookingDeadline booking)
            <> " ("
            <> show (bookingDeadline booking)
            <> " ms)"
        | booking <- bookings
        ]

-- | What the readback prints: the stored state, with the fault bound of the registry that holds it (none when the registry was deployed without one), then the links, or the link that could not be followed.
renderReadback :: Maybe Natural -> ProviderAddress -> Text -> Maybe Readback -> [String]
renderReadback faultBound url aid = \case
    Nothing ->
        [ "source: " <> shownAddress url
        , "identifier: " <> T.unpack aid
        , "checkpoint: none (no output holds the active token of this identifier)"
        ]
    Just readback ->
        ["source: " <> shownAddress url, "identifier: " <> B8.unpack (readbackIdentifier readback)]
            <> ["current-key: " <> B8.unpack key | key <- readbackKeys readback]
            <> ["sequence-number: " <> show (readbackSequence readback)]
            <> ["witness: " <> B8.unpack witness | witness <- readbackWitnesses readback]
            <> ["witness-threshold: " <> show (readbackWitnessThreshold readback), "fault-bound: " <> maybe "none (the registry is not protected)" show faultBound]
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

renderLinkFailure :: LinkFailure -> String
renderLinkFailure = \case
    NotShown link -> "the provider does not show the " <> renderLink link
    ProviderRefused link message -> "the provider refused the read of the " <> renderLink link <> ": " <> message
    ProviderUnreachable link message -> "the read of the " <> renderLink link <> " failed: " <> message
    EvidenceUndecodable -> "the evidence of the booking at this output is not one complete inception"
    IdentifierDiffers -> "the identifier in the signed bytes is not the stored one"
    DigestDoesNotBind -> "the signed bytes do not bind the digest they carry"
    TokenDiffers held derived ->
        "the checkpoint output holds "
            <> (if null held then "no token of the registry's state policy" else "the token " <> unwords (map hex held) <> " of the registry's state policy")
            <> " where the identifier's registry-bound token is "
            <> hex derived
