{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Registry.SuspensionCommands
Description : A claim refuted and a suspension lifted by the registry's commands, on a protocol-11 devnet

The journeys of 'E2E.Registry.Suspension' move their checkpoints through the library's builders. These bring a checkpoint
under a claim, or to a suspension, the same way, and then run @ckeri registry advance@ or @ckeri registry lift@ over it:
the command's own entry point, in this process, with the production write and a resolver for the journeys' registry. What
each receipt says is checked against the node: the datum of the successor and what the paying wallet holds.

A run says that a transaction was handed over on a terminal only. So the refutations run with the error output on a
pseudo-terminal, and read there that the lines about the claim come first. A vault is opened, and its passphrase read,
before anything of the chain is asked, so before those lines too; nothing is signed then.
-}
module E2E.Registry.SuspensionCommands (
    advanceFromAKeyJourney,
    advanceFromAVaultJourney,
    liftSignedOutsideJourney,

    -- * What the journeys of the other commands share
    Command,
    commandsOf,
    Errors (..),
    runCommand,
    withState,
    field,
    fieldsAre,
    shown,
    terms,
    checkpointNow,
    passphrase,
    passphraseDescriptor,
    signedAndSent,
    walletRun,
    walletSucceeds,
) where

import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), rotationOverWriter)
import Cardano.KERI.Deployment.KelFixtures qualified as KelFixtures
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter, productionWriter, renderAddress, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Lift (runRegistryLiftWith)
import Cardano.KERI.Deployment.Registry.Command.Rotation (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (checkpointAddress)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Api.Tx.Wits (addrTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), decodeBundle)
import Cardano.Wallet.Tools.Ledger.Envelope (decodeTransactionEnvelope)
import Control.Concurrent (forkIO)
import Control.Concurrent.MVar (newEmptyMVar, putMVar, takeMVar)
import Control.Exception (IOException, bracket, bracket_, try)
import Data.Aeson (Value (..), eitherDecodeStrict')
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Foldable (toList)
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TE
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios (holdsCheckpointToken)
import E2E.Registry.InstalledBookFold (sealFolderVault)
import E2E.Registry.InstalledDeploy (signingKeyEnvelope, walletLovelace)
import E2E.Registry.Suspension
import Lens.Micro ((^.))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Trace (noTraceRequest)
import System.Directory (createDirectoryIfMissing, withCurrentDirectory)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hClose, hFlush, stderr)
import System.Posix.IO (closeFd, createPipe, dup, dupTo, fdToHandle, stdError)
import System.Posix.Terminal (openPseudoTerminal)
import System.Process (readProcessWithExitCode)

-- | The throwaway passphrase of the vaults these journeys make of the folder's devnet key.
passphrase :: String
passphrase = "devnet-folder-passphrase"

-- ---------------------------------------------------------------------
-- A claimed checkpoint and the command over it
-- ---------------------------------------------------------------------

-- | An identifier whose checkpoint is under a claim, made at its inception.
data UnderClaim = UnderClaim
    { ucAid :: !Text
    , ucOpening :: !InceptionExport
    , ucStream :: !ByteString
    , ucClaimed :: !Claimed
    , ucNamed :: !Integer
    -- ^ the sequence number of the rotation the claim names
    , ucView :: !KeyStateView
    -- ^ the key state the first rotation writes
    , ucWriter :: ![ByteString]
    -- ^ the signed events that write the checkpoint once the first rotation is in
    , ucNext :: !KelFixtures.Made
    -- ^ the second rotation
    }

-- | Which of an identifier's two rotations a claim made at the inception names.
data Named = TheFirst | TheSecond

{- | Register an identifier of the key given and claim one of its rotations from the inception, by the owner, through the
library's builders. A claim of the second needs the keys reused: the first rotation adds a witness, the second cuts it,
and both are signed by the key the inception committed to.
-}
claimFromInception :: Scene -> Word -> Named -> IO UnderClaim
claimFromInception sc seed named = do
    let key = fromIntegral seed
        icp = inceptionOfKey key
        (adds, cuts) = case named of
            TheFirst -> ([], [])
            TheSecond -> ([25], [25])
        r1 = rotationOfKey key icp 1 [] adds (witnesses <> adds)
        r2 = rotationOfKey key r1 2 cuts [] witnesses
    registered <- register sc (KelFixtures.stream [icp, r1, r2])
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
        view0 = inceptionDatum opening
        over view writer event = either (fail . show) pure (rotationOverWriter view writer (KelFixtures.madeMessage event))
    first <- over view0 [icpBytes] r1
    let view1 = rotationDatum first
        writer = [icpBytes, aeEventBytes (rotationEvidence first)]
    (sequenceNamed, claimedRotation) <- case named of
        TheFirst -> pure (1, first)
        TheSecond -> (,) 2 <$> over view1 writer r2
    claimed <- claimRotation sc (const (pure ())) (regCheckpoint registered) view0 claimedRotation "claim made at the inception"
    -- the command reads the history, which may be behind the node: wait until it shows the claim
    _ <- writtenOnChain sc (inceptionAid opening) (fst (claimedOutput claimed))
    pure
        UnderClaim
            { ucAid = inceptionAid opening
            , ucOpening = opening
            , ucStream = KelFixtures.stream [icp, r1, r2]
            , ucClaimed = claimed
            , ucNamed = sequenceNamed
            , ucView = view1
            , ucWriter = writer
            , ucNext = r2
            }

-- | A registry command that moves a checkpoint by a rotation.
type Command = RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()

commandsOf :: Scene -> IO Commands
commandsOf = maybe (fail "this devnet has no provider the commands read") pure . sceneCommands

-- | Where a command's error output goes while it runs.
data Errors = Captured | OnTerminal

{- | The action with this process's standard error on a pseudo-terminal: the descriptor itself is turned to it, under
the handle. What was printed there is left in the reference, however the action ends.
-}
onTerminal :: IORef String -> IO a -> IO a
onTerminal printed action = do
    (master, slave) <- openPseudoTerminal
    reading <- fdToHandle master
    ended <- newEmptyMVar
    -- reading ends in an error once no end of the terminal is open for writing
    let collect chunks =
            try @IOException (BS.hGetSome reading 4096) >>= \case
                Right chunk | not (BS.null chunk) -> collect (chunk : chunks)
                _ -> putMVar ended (BS.concat (reverse chunks))
    _ <- forkIO (collect [])
    hFlush stderr
    saved <- dup stdError
    let restore = do
            hFlush stderr
            _ <- dupTo saved stdError
            closeFd saved >> closeFd slave
            bytes <- takeMVar ended
            writeIORef printed (filter (/= '\r') (Text.unpack (TE.decodeUtf8Lenient bytes)))
            hClose reading
    bracket_ (dupTo slave stdError) restore action

{- | Run a command over the identifier of an export, from a directory of its own, with a state directory of its own:
its exit code, its receipt and what it said on either output.
-}
runCommand :: Commands -> Command -> Errors -> String -> Signer -> Text -> ByteString -> IO (ExitCode, Value, String)
runCommand commands command errors label signer aid stream = do
    let dir = commandsScratch commands </> label
        exportFile = dir </> "rotation.cesr"
    createDirectoryIfMissing True dir
    BS.writeFile exportFile stream
    let settings =
            RegistryAdvanceSettings
                { raBlueprint = commandsBlueprint commands
                , raProvider = commandsProvider commands
                , raSigner = signer
                , raConfirmTimeout = Nothing
                , raTrace = noTraceRequest
                , raRegistry = commandsRegistry commands
                , raAid = aid
                , raRotationExport = exportFile
                }
    printed <- newIORef ""
    let run = command (commandsResolver commands) productionWriter settings
        heard = case errors of
            Captured -> run
            OnTerminal -> onTerminal printed run
    (code, out, err) <-
        withState commands $
            withCurrentDirectory dir $
                withinSecs 600 label $
                    runCaptured heard
    seen <- (err <>) <$> readIORef printed
    dbg (label <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> seen)
    expect (not (passphrase `isInfixOf` (out <> seen))) (label <> ": the output holds the passphrase")
    receipt <- either (fail . ((label <> ": no receipt: ") <>)) pure (eitherDecodeStrict' (TE.encodeUtf8 (Text.pack out)))
    pure (code, receipt, out <> seen)

-- | The action with the state of the commands kept in the journeys' own directory.
withState :: Commands -> IO a -> IO a
withState commands action =
    bracket (lookupEnv name) (maybe (unsetEnv name) (setEnv name)) $ \_ ->
        setEnv name (commandsScratch commands </> "state") >> action
  where
    name = "XDG_STATE_HOME"

field :: Text -> Value -> Maybe Text
field name (Object receipt) = case KeyMap.lookup (Key.fromText name) receipt of
    Just (String value) -> Just value
    _ -> Nothing
field _ _ = Nothing

fieldsAre :: String -> Value -> [(Text, Maybe Text)] -> IO ()
fieldsAre label receipt wanted =
    expect
        (got == wanted)
        (label <> ": the receipt says " <> show got <> ", not " <> show wanted)
  where
    got = [(name, field name receipt) | (name, _) <- wanted]

shown :: Integer -> Maybe Text
shown = Just . Text.pack . show

terms :: CheckpointTerms
terms = registryCheckpointTerms journeyTerms

donation, share :: Integer
donation = claimRefutedTreasuryAmount journeyClaimTerms
share = claimStake journeyClaimTerms - donation

-- | The one output at the checkpoint validator's address that holds the identifier's token, as the node has it.
checkpointNow :: Scene -> InceptionExport -> IO (TxIn, TxOut ConwayEra)
checkpointNow sc opening = do
    held <- withinSecs 30 "query the checkpoints" (queryUTxOs (sceneProvider sc) (checkpointAddress (sceneDeployment sc)))
    case [one | one@(_, out) <- held, holdsCheckpointToken (sceneEnv sc) (inceptionDatum opening) out] of
        [one] -> pure one
        other -> fail ("the node holds " <> show (length other) <> " checkpoints of the identifier")

{- | The four lines about a claim are said one after the other, in their order, before the first line that says a
transaction was handed over: for a vault, that the run signs and sends; for a key file, that the transaction was sent.
-}
saidBeforeHandingOver :: String -> Integer -> String -> IO ()
saidBeforeHandingOver label named said = do
    expect
        (take 1 heard == take 1 wanted && length heard == length wanted && and (zipWith isPrefixOf wanted heard))
        (label <> ": before anything was handed over it said " <> show heard)
    expect (not (null after)) (label <> ": no line says that a transaction was handed over")
  where
    (before, after) = break handsOver (lines said)
    heard = take (length wanted) (dropWhile (not . isPrefixOf "ckeri: a claim is open") before)
    handsOver line =
        "signing and sending " `isPrefixOf` line
            || ("transaction " `isPrefixOf` line && " sent; waiting" `isInfixOf` line)
    wanted =
        [ "ckeri: a claim is open on this checkpoint, for a rotation to sequence number " <> show named
        , "ckeri: settled, it would pay "
        , "ckeri: this advance refutes it: "
        , "ckeri: if you control this identifier and the rotation that claim names is not one of yours"
        ]

-- | An advance over a claim: the receipt, the successor the node holds, what the refuting wallet gained, what was said.
refutes :: Scene -> String -> Signer -> UnderClaim -> IO (TxIn, TxOut ConwayEra)
refutes sc label signer claim = do
    commands <- commandsOf sc
    held <- walletLovelace (sceneProvider sc) folderAddress
    (code, receipt, said) <- runCommand commands runRegistryAdvanceWith OnTerminal label signer (ucAid claim) (ucStream claim)
    expect (code == ExitSuccess) (label <> ": the advance ended " <> show code)
    successor <- checkpointNow sc (ucOpening claim)
    fieldsAre
        label
        receipt
        [ ("outcome", Just "success")
        , ("claim-refuted", Just "true")
        , ("sequence", Just "0 -> 1")
        , ("claim-stake-paid", shown share)
        , ("premium-paid", shown (termsPremium terms))
        , ("treasury-donation", shown donation)
        , ("checkpoint-spent", Just (Text.pack (renderTxIn (fst (claimedOutput (ucClaimed claim))))))
        , ("checkpoint-output", Just (Text.pack (renderTxIn (fst successor))))
        ]
    expectRotated (claimedOutput (ucClaimed claim)) successor (ucView claim) label
    fee <- maybe (fail (label <> ": the receipt names no fee")) (pure . read . Text.unpack) (field "advance-fee" receipt)
    gained <- subtract held <$> walletLovelace (sceneProvider sc) folderAddress
    expect
        (gained == share + termsPremium terms - fee)
        (label <> ": the refuting wallet gained " <> show gained <> ", not the share of the stake and the premium less the fee " <> show fee)
    saidBeforeHandingOver label (ucNamed claim) said
    _ <- writtenOnChain sc (ucAid claim) (fst successor)
    pure successor

-- ---------------------------------------------------------------------
-- The journeys
-- ---------------------------------------------------------------------

{- | A claim refuted by @ckeri registry advance@ with a key file, by a wallet that is not the claimant's, then the next
rotation advanced by the same command over the checkpoint the refutation wrote.
-}
advanceFromAKeyJourney :: Scene -> IO ()
advanceFromAKeyJourney sc = do
    commands <- commandsOf sc
    let keyFile = commandsScratch commands </> "folder.skey"
    writeFile keyFile (signingKeyEnvelope folderKey)
    claim <- claimFromInception sc 61 TheFirst
    successor <- refutes sc "advance from a key over a claim" (SignerKeyFile keyFile) claim
    rx <- either (fail . show) pure (rotationOverWriter (ucView claim) (ucWriter claim) (KelFixtures.madeMessage (ucNext claim)))
    held <- walletLovelace (sceneProvider sc) folderAddress
    (code, receipt, said) <- runCommand commands runRegistryAdvanceWith Captured "advance again" (SignerKeyFile keyFile) (ucAid claim) (ucStream claim)
    expect (code == ExitSuccess) ("the second advance ended " <> show code)
    next <- checkpointNow sc (ucOpening claim)
    fieldsAre
        "advance again"
        receipt
        [ ("outcome", Just "success")
        , ("claim-refuted", Nothing)
        , ("sequence", Just "1 -> 2")
        , ("checkpoint-spent", Just (Text.pack (renderTxIn (fst successor))))
        , ("checkpoint-output", Just (Text.pack (renderTxIn (fst next))))
        ]
    expectRotated successor next (rotationDatum rx) "advance again"
    fee <- maybe (fail "advance again: the receipt names no fee") (pure . read . Text.unpack) (field "advance-fee" receipt)
    gained <- subtract held <$> walletLovelace (sceneProvider sc) folderAddress
    expect (gained == negate fee) ("advance again: the wallet gained " <> show gained <> " for a fee of " <> show fee)
    expect (not ("ckeri: if " `isInfixOf` said)) "advance again: advice about a claim where there is none"

{- | A claim of the second rotation refuted by the first, with the wallet's key sealed in a vault and its passphrase on a
descriptor: the export holds both rotations, and the command takes the first by itself.
-}
advanceFromAVaultJourney :: Scene -> IO ()
advanceFromAVaultJourney sc = do
    commands <- commandsOf sc
    let vault = commandsScratch commands </> "folder.vault"
    sealFolderVault vault passphrase
    claim <- claimFromInception sc 62 TheSecond
    descriptor <- passphraseDescriptor
    _ <- refutes sc "advance from a vault over a claim" (SignerVault vault (Just descriptor) Nothing Nothing) claim
    pure ()

{- | A descriptor of this process that holds the passphrase on one line, as @--passphrase-fd@ is given one. The command
that reads it closes it.
-}
passphraseDescriptor :: IO Int
passphraseDescriptor = do
    (readEnd, writeEnd) <- createPipe
    handle <- fdToHandle writeEnd
    BS.hPut handle (B8.pack (passphrase <> "\n"))
    hClose handle
    pure (fromIntegral readEnd)

{- | The one transaction of a staged bundle, which carries no signature yet: signed by @ckeri wallet sign@ from the
vault, with the rule flags given, and sent by @ckeri wallet submit@.
-}
signedAndSent :: Commands -> String -> FilePath -> FilePath -> [String] -> FilePath -> IO ConwayTx
signedAndSent commands label vault bundlePath rules witnessDir = do
    bundle <- BS.readFile bundlePath >>= either (fail . ((label <> ": the bundle is refused: ") <>) . show) pure . decodeBundle
    tx <- case toList (bundleTransactions bundle) of
        [one] -> either (fail . ((label <> ": the body does not decode: ") <>)) pure (decodeTransactionEnvelope (bundleTxEnvelope one))
        other -> fail (label <> ": the bundle holds " <> show (length other) <> " transactions")
    expect (null (tx ^. witsTxL . addrTxWitsL)) (label <> ": the staged body carries a signature")
    let sign = ["sign", bundlePath, "--signing-key-vault", vault, "--passphrase-fd", "0", "--out", witnessDir]
    _ <- walletSucceeds commands label (sign <> rules) (passphrase <> "\n")
    _ <- walletSucceeds commands label (["submit", bundlePath, "--witnesses", witnessDir] <> commandsProviderFlags commands) ""
    pure tx

-- | A @ckeri wallet@ command of the installed program: how it ended and what it wrote on either output.
walletRun :: Commands -> String -> [String] -> String -> IO (ExitCode, String, String)
walletRun commands label arguments input = do
    (ended, out, err) <- withState commands (withinSecs 300 label (readProcessWithExitCode "ckeri" ("wallet" : arguments) input))
    dbg (label <> ": ckeri wallet " <> unwords (take 2 arguments) <> " exit " <> show ended <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
    expect (not (passphrase `isInfixOf` (out <> err))) (label <> ": the output holds the passphrase")
    pure (ended, out, err)

-- | 'walletRun' of a command that has to succeed: what it wrote on its output.
walletSucceeds :: Commands -> String -> [String] -> String -> IO String
walletSucceeds commands label arguments input = do
    (ended, out, err) <- walletRun commands label arguments input
    expect (ended == ExitSuccess) (label <> ": ckeri wallet " <> unwords (take 2 arguments) <> " ended " <> show ended <> ": " <> err <> out)
    pure out

{- | A suspension lifted by @ckeri registry lift@ for a wallet whose key the command never sees: it writes a bundle,
@ckeri wallet sign@ signs it from a vault and @ckeri wallet submit@ sends it.
-}
liftSignedOutsideJourney :: Scene -> IO ()
liftSignedOutsideJourney sc = do
    commands <- commandsOf sc
    claim <- claimFromInception sc 63 TheFirst
    awaitWindow sc (ucClaimed claim) "window of the claim"
    suspended <- settleClaim sc (ucClaimed claim) (ucView claim) "settlement of the claim"
    _ <- writtenOnChain sc (ucAid claim) (fst suspended)
    let dir = commandsScratch commands </> "outside"
        vault = dir </> "outside.vault"
        bundlePath = dir </> "lift.bundle"
        witnessDir = dir </> "witnesses"
        label = "lift with a bundle for an outside signer"
    createDirectoryIfMissing True dir
    sealFolderVault vault passphrase
    held <- walletLovelace (sceneProvider sc) folderAddress
    let outside = SignerExternal (Text.pack (renderAddress folderAddress)) bundlePath
    (code, receipt, _) <- runCommand commands runRegistryLiftWith Captured "outside-stage" outside (ucAid claim) (ucStream claim)
    expect (code == ExitFailure 19) (label <> ": the staged command ended " <> show code)
    fieldsAre label receipt [("outcome", Just "waiting-for-signatures"), ("lift-transaction", Nothing)]
    staged <- checkpointNow sc (ucOpening claim)
    expect (fst staged == fst suspended) (label <> ": the checkpoint moved before anything was signed")
    kept <- walletLovelace (sceneProvider sc) folderAddress
    expect (kept == held) (label <> ": the wallet paid before anything was signed")
    tx <- signedAndSent commands label vault bundlePath [] witnessDir
    successor <-
        pollOutput (sceneProvider sc) (txIdTx tx) [0] (holdsCheckpointToken (sceneEnv sc) (inceptionDatum (ucOpening claim)))
            >>= maybe (fail (label <> ": the successor did not settle")) pure
    expectRotated suspended successor (ucView claim) label
    let Coin fee = tx ^. bodyTxL . feeTxBodyL
    expect
        (lovelaceOf (snd successor) == lovelaceOf (snd suspended) + termsFreezeBond terms - termsPremium terms)
        (label <> ": the checkpoint does not hold the freeze bond again, less the premium")
    gained <- subtract held <$> walletLovelace (sceneProvider sc) folderAddress
    expect
        (gained == termsPremium terms - termsFreezeBond terms - fee)
        (label <> ": the wallet gained " <> show gained <> ", not the premium less the freeze bond and the fee " <> show fee)
