{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Registry.ClaimCommand
Description : A claim opened and settled by the registry's commands, on a protocol-11 devnet

Each claim here is opened by @ckeri registry claim@ and settled by @ckeri registry settle@, run as the commands of
"E2E.Registry.SuspensionCommands" are: their own entry points, in this process, with the production write and a resolver
for the journeys' registry. What each receipt says is checked against the node: the datum of the successor and what each
wallet holds.

A transaction signed outside is also judged, before it is signed, by @ckeri wallet bundle check@ with the rule set
package @ckeri registry rules-package@ writes for the journeys' registry.
-}
module E2E.Registry.ClaimCommand (
    claimSettledByAnotherJourney,
    claimantSettlesAndSignsOutsideJourney,
    claimantSpendsSettlementJourney,
) where

import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..))
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.KelFixtures qualified as KelFixtures
import Cardano.KERI.Deployment.Registry.Command.Advance (runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..), runRegistryClaimAsking)
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..))
import Cardano.KERI.Deployment.Registry.Command.Rotation (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (RegistryRulesPackageSettings (..), runRegistryRulesPackageWith)
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..), runRegistrySettleWith)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, txIdTx)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), StrictMaybe (SNothing))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.E2E.Setup (genesisAddr, genesisSignKey, keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Tx.Balance (BalanceResult (..), balanceTx)
import Control.Concurrent (threadDelay)
import Data.Aeson (Value)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.List (isInfixOf, sortOn)
import Data.Map.Strict qualified as Map
import Data.Ord (Down (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word8)
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios (holdsCheckpointToken)
import E2E.Registry.InstalledBookFold (sealFolderVault)
import E2E.Registry.InstalledDeploy (signingKeyEnvelope, walletLovelace)
import E2E.Registry.Suspension
import E2E.Registry.SuspensionCommands
import Lens.Micro ((&), (.~), (^.))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Trace (noTraceRequest)
import System.Directory (createDirectoryIfMissing)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)

-- ---------------------------------------------------------------------
-- The two commands
-- ---------------------------------------------------------------------

-- | @ckeri registry claim --yes@.
claimCommand :: Command
claimCommand resolver writer settings = runRegistryClaimAsking nobody (hPutStrLn stderr) resolver writer (RegistryClaimSettings settings True)
  where
    nobody = Asking (pure False) (\_ -> pure Nothing) 0

-- | @ckeri registry settle@, which reads no export.
settleCommand :: Command
settleCommand resolver writer given =
    runRegistrySettleWith
        resolver
        writer
        RegistrySettleSettings
            { rsBlueprint = raBlueprint given
            , rsProvider = raProvider given
            , rsSigner = raSigner given
            , rsConfirmTimeout = raConfirmTimeout given
            , rsTrace = raTrace given
            , rsRegistry = raRegistry given
            , rsAid = raAid given
            }

-- ---------------------------------------------------------------------
-- What the journeys act on
-- ---------------------------------------------------------------------

-- | An identifier with a live checkpoint, and the export that holds the rotation a claim of it names.
data Booked = Booked
    { bkAid :: !Text
    , bkOpening :: !InceptionExport
    , bkStream :: !ByteString
    , bkLive :: !(TxIn, TxOut ConwayEra)
    }

booked :: Scene -> Word8 -> IO Booked
booked sc seed = do
    let icp = inceptionOfKey seed
        stream = KelFixtures.stream [icp, rotationOfKey seed icp 1 [] [] witnesses]
    done <- register sc stream
    let opening = regOpening done
    -- the commands read the history, which may be behind the node: wait until it shows the checkpoint
    _ <- writtenOnChain sc (inceptionAid opening) (fst (regCheckpoint done))
    pure (Booked (inceptionAid opening) opening stream (regCheckpoint done))

stake, paidBySettlement :: Integer
stake = claimStake journeyClaimTerms
paidBySettlement = termsFreezeBond terms + stake

-- | The outputs at an address that carry no script, as the node has them.
heldAt :: Scene -> Addr -> IO [(TxIn, TxOut ConwayEra)]
heldAt sc address = do
    held <- withinSecs 30 "query a wallet" (queryUTxOs (sceneProvider sc) address)
    pure [one | one@(_, out) <- held, out ^. referenceScriptTxOutL == SNothing]

keyFileIn :: Commands -> String -> String -> IO FilePath
keyFileIn commands name envelope = do
    let path = commandsScratch commands </> name
    writeFile path envelope
    pure path

numberOf :: String -> Value -> Text -> IO Integer
numberOf label receipt name =
    maybe (fail (label <> ": the receipt names no " <> Text.unpack name)) (pure . read . Text.unpack) (field name receipt)

-- | A claim the command opens for the signer's wallet: the receipt, the claimed datum and what the wallet paid.
claims :: Scene -> String -> Signer -> Addr -> Booked -> IO (TxIn, TxOut ConwayEra)
claims sc label signer claimant identifier = do
    commands <- commandsOf sc
    held <- walletLovelace (sceneProvider sc) claimant
    (code, receipt, _) <- runCommand commands claimCommand Captured label signer (bkAid identifier) (bkStream identifier)
    expect (code == ExitSuccess) (label <> ": the claim ended " <> show code)
    claimed <- checkpointNow sc (bkOpening identifier)
    fee <- numberOf label receipt "claim-fee"
    kept <- walletLovelace (sceneProvider sc) claimant
    expect (held - kept == stake + fee) (label <> ": the claimant paid " <> show (held - kept) <> ", not the stake and the fee " <> show fee)
    judgeClaim sc label claimant identifier receipt claimed

judgeClaim :: Scene -> String -> Addr -> Booked -> Value -> (TxIn, TxOut ConwayEra) -> IO (TxIn, TxOut ConwayEra)
judgeClaim sc label claimant identifier receipt claimed = do
    expect (lovelaceOf (snd claimed) == lovelaceOf (snd (bkLive identifier)) + stake) (label <> ": the claimed checkpoint does not hold the stake")
    record <-
        recordedAt (snd claimed) >>= \case
            CheckpointClaimedDatum _ record -> pure record
            other -> fail (label <> ": the checkpoint holds no claim: " <> show other)
    expect
        (scSuspender record == serialiseAddr claimant && scSn record == 1 && scStake record == stake)
        (label <> ": the claim records " <> show record)
    fieldsAre
        label
        receipt
        [ ("outcome", Just "success")
        , ("claimed-sequence-number", Just "1")
        , ("claim-stake", shown stake)
        , ("checkpoint-spent", Just (Text.pack (renderTxIn (fst (bkLive identifier)))))
        , ("checkpoint-output", Just (Text.pack (renderTxIn (fst claimed))))
        ]
    _ <- writtenOnChain sc (bkAid identifier) (fst claimed)
    pure claimed

{- | The command run until the window of the claim has passed: before that it ends as a client refusal that names the
window and sends nothing. Each attempt takes a signer of its own, as a passphrase descriptor is read once.
-}
whenDue :: Scene -> String -> ExitCode -> IO Signer -> Booked -> IO (Value, String)
whenDue sc label ends signer identifier = do
    commands <- commandsOf sc
    let attempt left = do
            as <- signer
            (code, receipt, said) <- runCommand commands settleCommand Captured label as (bkAid identifier) (bkStream identifier)
            if code == ExitFailure 10 && "window-open: " `isInfixOf` said && left > (0 :: Int)
                then threadDelay 2_000_000 >> attempt (left - 1)
                else do
                    expect (code == ends) (label <> ": the settlement ended " <> show code)
                    pure (receipt, said)
    attempt 60

-- | What the node holds after a settlement: the checkpoint suspended on the claimed rotation and the claimant paid.
judgeSettled ::
    Scene -> String -> Addr -> Booked -> (TxIn, TxOut ConwayEra) -> [(TxIn, TxOut ConwayEra)] -> IO (TxIn, TxOut ConwayEra)
judgeSettled sc label claimant identifier claimed claimantBefore = do
    (facts, record) <-
        recordedAt (snd claimed) >>= \case
            CheckpointClaimedDatum facts record -> pure (facts, record)
            other -> fail (label <> ": the checkpoint held no claim: " <> show other)
    suspended <- checkpointNow sc (bkOpening identifier)
    written <- recordedAt (snd suspended)
    expect
        (written == CheckpointSuspendedDatum facts (RecordedRotation (scSn record) (scDigest record)))
        (label <> ": the checkpoint is not suspended on the claimed rotation: " <> show written)
    expect (lovelaceOf (snd suspended) == lovelaceOf (snd claimed) - paidBySettlement) (label <> ": the checkpoint did not pay the bond and the stake")
    now <- heldAt sc claimant
    case [one | one@(ref, out) <- now, ref `notElem` map fst claimantBefore, lovelaceOf out == paidBySettlement] of
        [payment] -> pure payment
        other -> fail (label <> ": the claimant holds " <> show (length other) <> " new outputs of the bond and the stake")

settledReceipt :: Scene -> String -> Addr -> Booked -> (TxIn, TxOut ConwayEra) -> Value -> IO ()
settledReceipt sc label claimant identifier claimed receipt = do
    suspended <- checkpointNow sc (bkOpening identifier)
    fieldsAre
        label
        receipt
        [ ("outcome", Just "success")
        , ("settled-sequence-number", Just "1")
        , ("claimant", Just (Text.pack (renderAddress claimant)))
        , ("claimant-paid", shown paidBySettlement)
        , ("checkpoint-spent", Just (Text.pack (renderTxIn (fst claimed))))
        , ("checkpoint-output", Just (Text.pack (renderTxIn (fst suspended))))
        ]

-- ---------------------------------------------------------------------
-- A bundle and the rules
-- ---------------------------------------------------------------------

-- | The rule set package of the journeys' registry, written by the entry point of @ckeri registry rules-package@.
rulesOfTheRegistry :: Commands -> FilePath -> IO FilePath
rulesOfTheRegistry commands dir = do
    rules <- getEnv "KERI_SIGNER_RULES"
    let package = dir </> "package"
        settings =
            RegistryRulesPackageSettings
                { rpBlueprint = commandsBlueprint commands
                , rpProvider = commandsProvider commands
                , rpTrace = noTraceRequest
                , rpRegistry = commandsRegistry commands
                , rpBurnAttestation = Nothing
                , rpRules = rules
                , rpPackageOut = package
                }
    (code, out, err) <-
        withState commands $
            withinSecs 300 "rules package" (runCaptured (runRegistryRulesPackageWith (commandsResolver commands) settings))
    expect (code == ExitSuccess) ("the rules package is not written: " <> out <> err)
    pure package

-- | The overlay of a signer's key, which the rules read to know who signs.
overlayOf :: Commands -> FilePath -> String -> [String] -> String -> IO FilePath
overlayOf commands dir name key input = do
    let path = dir </> (name <> ".overlay.ttl")
    written <- walletSucceeds commands (name <> " overlay") (["local-overlay"] <> key <> ["--network-magic", "42"]) input
    writeFile path written
    pure path

judged :: FilePath -> FilePath -> [String]
judged package overlay = ["--rules", package, "--local-overlay", overlay]

rulesCheck :: Commands -> String -> FilePath -> FilePath -> FilePath -> IO (ExitCode, String, String)
rulesCheck commands label package overlay bundle =
    walletRun commands (label <> ", rules") (["bundle", "check", bundle, "--network-magic", "42"] <> judged package overlay) ""

rulesPass, rulesReport :: Commands -> String -> FilePath -> FilePath -> FilePath -> IO ()
rulesPass commands label package overlay bundle = do
    (code, out, err) <- rulesCheck commands label package overlay bundle
    expect (code == ExitSuccess) (label <> ": the rules refuse it: " <> take 3000 (out <> err))
rulesReport commands label package overlay bundle = do
    (code, out, err) <- rulesCheck commands label package overlay bundle
    expect (code /= ExitSuccess) (label <> ": the rules pass it")
    expect
        ("names an input the step does not repay" `isInfixOf` (out <> err))
        (label <> ": the payment rule does not report the payment to the claimant: " <> take 3000 (out <> err))

-- | The checkpoint that a signed and sent transaction of an identifier left, read from the node.
landed :: Scene -> String -> Booked -> ConwayTx -> IO (TxIn, TxOut ConwayEra)
landed sc label identifier tx =
    pollOutput (sceneProvider sc) (txIdTx tx) [0] (holdsCheckpointToken (sceneEnv sc) (inceptionDatum (bkOpening identifier)))
        >>= maybe (fail (label <> ": the successor did not settle")) pure

feeIn :: ConwayTx -> Coin
feeIn tx = tx ^. bodyTxL . feeTxBodyL

-- ---------------------------------------------------------------------
-- The journeys
-- ---------------------------------------------------------------------

{- | A claim from a key file; a settlement by another wallet, refused while the window is open and accepted once it has
passed: the claimant gains the bond and the stake, the sender loses the fee alone.
-}
claimSettledByAnotherJourney :: Scene -> IO ()
claimSettledByAnotherJourney sc = do
    commands <- commandsOf sc
    claimant <- SignerKeyFile <$> keyFileIn commands "claimant.skey" (signingKeyEnvelope folderKey)
    stranger <- SignerKeyFile <$> keyFileIn commands "stranger.skey" (signingKeyEnvelope genesisSignKey)
    identifier <- booked sc 64
    claimed <- claims sc "claim from a key file" claimant folderAddress identifier
    let early = "settle before the window has passed"
    (code, receipt, said) <- runCommand commands settleCommand Captured early stranger (bkAid identifier) (bkStream identifier)
    expect (code == ExitFailure 10 && "window-open: the claim cannot be settled before " `isInfixOf` said) (early <> ": ended " <> show code)
    fieldsAre early receipt [("outcome", Just "client-refusal"), ("settle-transaction", Nothing)]
    still <- checkpointNow sc (bkOpening identifier)
    expect (fst still == fst claimed) (early <> ": the checkpoint moved")
    let label = "settle by another wallet"
    claimantBefore <- heldAt sc folderAddress
    claimantHeld <- walletLovelace (sceneProvider sc) folderAddress
    senderHeld <- walletLovelace (sceneProvider sc) genesisAddr
    (paid, _) <- whenDue sc label ExitSuccess (pure stranger) identifier
    _ <- judgeSettled sc label folderAddress identifier claimed claimantBefore
    settledReceipt sc label folderAddress identifier claimed paid
    fee <- numberOf label paid "settle-fee"
    claimantKept <- walletLovelace (sceneProvider sc) folderAddress
    senderKept <- walletLovelace (sceneProvider sc) genesisAddr
    expect (claimantKept - claimantHeld == paidBySettlement) (label <> ": the claimant gained " <> show (claimantKept - claimantHeld))
    expect (senderHeld - senderKept == fee) (label <> ": the sender lost " <> show (senderHeld - senderKept) <> ", not the fee " <> show fee)

{- | The same two commands with a signing-key vault and with bundles signed outside. The claimant settles its own claim
from the wallet that opened it: the bond and the stake come in, the fee goes out. Each bundle is judged by the registry's
rule set package before anything is signed: the claim and the claimant's settlement pass it, the same settlement staged
for another wallet does not. A refutation of the claim, staged for another wallet, is judged too.
-}
claimantSettlesAndSignsOutsideJourney :: Scene -> IO ()
claimantSettlesAndSignsOutsideJourney sc = do
    commands <- commandsOf sc
    let dir = commandsScratch commands </> "claim-outside"
        vault = dir </> "claimant.vault"
    createDirectoryIfMissing True dir
    sealFolderVault vault passphrase
    (refuterAddress, refuterKeyFile) <- bystander sc commands "refuter" 0x78
    (strangerAddress, strangerKeyFile) <- bystander sc commands "stranger-outside" 0x79
    fromVault <- booked sc 65
    byBundle <- booked sc 66
    let vaultSigner = (\descriptor -> SignerVault vault (Just descriptor) Nothing Nothing) <$> passphraseDescriptor
    package <- rulesOfTheRegistry commands dir
    claimantOverlay <- overlayOf commands dir "claimant" ["--signing-key-vault", vault, "--passphrase-fd", "0"] (passphrase <> "\n")
    refuterOverlay <- overlayOf commands dir "refuter" ["--signing-key", refuterKeyFile] ""
    strangerOverlay <- overlayOf commands dir "stranger" ["--signing-key", strangerKeyFile] ""

    signer <- vaultSigner
    claimedFromVault <- claims sc "claim from a vault" signer folderAddress fromVault

    let claimLabel = "claim as a bundle"
        claimBundle = dir </> "claim.bundle"
        outside = SignerExternal (Text.pack (renderAddress folderAddress))
    held <- walletLovelace (sceneProvider sc) folderAddress
    (code, staged, _) <- runCommand commands claimCommand Captured claimLabel (outside claimBundle) (bkAid byBundle) (bkStream byBundle)
    expect (code == ExitFailure 19) (claimLabel <> ": the staged command ended " <> show code)
    fieldsAre claimLabel staged [("outcome", Just "waiting-for-signatures"), ("claim-transaction", Nothing)]
    rulesPass commands claimLabel package claimantOverlay claimBundle
    claimTx <- signedAndSent commands claimLabel vault claimBundle (judged package claimantOverlay) (dir </> "claim-witnesses")
    claimedByBundle <- landed sc claimLabel byBundle claimTx
    kept <- walletLovelace (sceneProvider sc) folderAddress
    let Coin claimFee = feeIn claimTx
    expect (held - kept == stake + claimFee) (claimLabel <> ": the claimant paid " <> show (held - kept))
    record <-
        recordedAt (snd claimedByBundle) >>= \case
            CheckpointClaimedDatum _ record -> pure record
            other -> fail (claimLabel <> ": no claim: " <> show other)
    expect (scSuspender record == serialiseAddr folderAddress) (claimLabel <> ": the claim names another claimant")
    _ <- writtenOnChain sc (bkAid byBundle) (fst claimedByBundle)

    let ownLabel = "settle by the claimant, from the vault"
    claimantBefore <- heldAt sc folderAddress
    claimantHeld <- walletLovelace (sceneProvider sc) folderAddress
    (paid, _) <- whenDue sc ownLabel ExitSuccess vaultSigner fromVault
    _ <- judgeSettled sc ownLabel folderAddress fromVault claimedFromVault claimantBefore
    settledReceipt sc ownLabel folderAddress fromVault claimedFromVault paid
    fee <- numberOf ownLabel paid "settle-fee"
    claimantKept <- walletLovelace (sceneProvider sc) folderAddress
    expect
        (claimantKept - claimantHeld == paidBySettlement - fee)
        (ownLabel <> ": the claimant gained " <> show (claimantKept - claimantHeld) <> ", not the bond and the stake less the fee " <> show fee)

    -- the refutation of the same claim, staged for another wallet and judged; nothing of it is signed
    let refuteLabel = "refute as a bundle for another wallet"
        refuteBundle = dir </> "refute.bundle"
        refuter = SignerExternal (Text.pack (renderAddress refuterAddress)) refuteBundle
    (refuted, stagedRefutation, _) <- runCommand commands runRegistryAdvanceWith Captured refuteLabel refuter (bkAid byBundle) (bkStream byBundle)
    expect (refuted == ExitFailure 19) (refuteLabel <> ": the staged command ended " <> show refuted)
    fieldsAre refuteLabel stagedRefutation [("outcome", Just "waiting-for-signatures")]
    rulesPass commands refuteLabel package refuterOverlay refuteBundle

    let strangerLabel = "settle as a bundle for another wallet"
        strangerBundle = dir </> "stranger.bundle"
    _ <- whenDue sc strangerLabel (ExitFailure 19) (pure (SignerExternal (Text.pack (renderAddress strangerAddress)) strangerBundle)) byBundle
    rulesReport commands strangerLabel package strangerOverlay strangerBundle

    let settleLabel = "settle as a bundle for the claimant"
        settleBundle = dir </> "settle.bundle"
    before <- heldAt sc folderAddress
    held' <- walletLovelace (sceneProvider sc) folderAddress
    _ <- whenDue sc settleLabel (ExitFailure 19) (pure (outside settleBundle)) byBundle
    rulesPass commands settleLabel package claimantOverlay settleBundle
    settleTx <- signedAndSent commands settleLabel vault settleBundle (judged package claimantOverlay) (dir </> "settle-witnesses")
    _ <- landed sc settleLabel byBundle settleTx
    _ <- judgeSettled sc settleLabel folderAddress byBundle claimedByBundle before
    kept' <- walletLovelace (sceneProvider sc) folderAddress
    let Coin settleFee = feeIn settleTx
    expect (kept' - held' == paidBySettlement - settleFee) (settleLabel <> ": the claimant gained " <> show (kept' - held'))

{- | The bond and the stake a settlement pays can be spent by the claimant's next command. The claimant is a wallet of
its own that holds too little for a second claim until the first is settled.
-}
claimantSpendsSettlementJourney :: Scene -> IO ()
claimantSpendsSettlementJourney sc = do
    commands <- commandsOf sc
    let key = mkSignKey (BS.replicate 32 0x77)
        address = Addr Testnet (KeyHashObj (keyHashFromSignKey key)) StakeRefNull
    signer <- SignerKeyFile <$> keyFileIn commands "little.skey" (signingKeyEnvelope key)
    stranger <- SignerKeyFile <$> keyFileIn commands "stranger-little.skey" (signingKeyEnvelope genesisSignKey)
    funded sc address [26_000_000, 5_000_000]
    first <- booked sc 67
    second <- booked sc 68
    claimed <- claims sc "claim by a wallet of little" signer address first
    left <- walletLovelace (sceneProvider sc) address
    expect (left < stake) ("the wallet still holds " <> show left <> ", enough for another claim without the settlement")
    before <- heldAt sc address
    _ <- whenDue sc "settle for a wallet of little" ExitSuccess (pure stranger) first
    (payment, _) <- judgeSettled sc "settle for a wallet of little" address first claimed before
    _ <- claims sc "claim again, from what the settlement paid" signer address second
    unspent <- withinSecs 30 "query the payment of the settlement" (queryUTxOByTxIn (sceneProvider sc) (Set.singleton payment))
    expect (Map.null unspent) "the second claim did not spend what the settlement paid"

{- | A funded wallet that only has bundles staged for it: its address and its signing key file. A bundle that is staged
and never signed keeps the wallet's other commands of the registry waiting until its deadline, so a wallet that has one
judged and left does nothing else.
-}
bystander :: Scene -> Commands -> String -> Word8 -> IO (Addr, FilePath)
bystander sc commands name byte = do
    let key = mkSignKey (BS.replicate 32 byte)
        address = Addr Testnet (KeyHashObj (keyHashFromSignKey key)) StakeRefNull
    funded sc address [50_000_000, 5_000_000]
    file <- keyFileIn commands (name <> ".skey") (signingKeyEnvelope key)
    pure (address, file)

-- | Outputs of these amounts paid to the address by the devnet's genesis wallet.
funded :: Scene -> Addr -> [Integer] -> IO ()
funded sc address coins = do
    let provider = sceneProvider sc
    params <- withinSecs 30 "query protocol parameters" (queryProtocolParams provider)
    wallet <- heldAt sc genesisAddr
    input <- case sortOn (Down . lovelaceOf . snd) wallet of
        largest : _ -> pure largest
        [] -> fail "the genesis wallet holds nothing"
    let outputs = [mkBasicTxOut address (inject (Coin coin)) | coin <- coins]
        body = mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList outputs
    tx <- either (fail . show) (pure . balancedTx) (balanceTx params [input] [] genesisAddr (mkBasicTx body))
    txId <- submitWith (envSubmitter (sceneEnv sc)) genesisSignKey "fund a wallet" tx
    _ <- pollOutput provider txId [0] (const True) >>= maybe (fail "the funding did not settle") pure
    now <- walletLovelace provider address
    expect (now == sum coins) ("the funded wallet holds " <> show now)
