{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Registry.Suspension
Description : The suspension of a checkpoint on a bonded claim, on a protocol-11 devnet

A registry is deployed in process with a claim window of forty seconds (the release's is seven days; the amounts are the release's), and
each journey registers identifiers of its own into it. Every identifier is made here from seeds the journey holds, so its events, the
signatures of its key and the receipts of its witnesses are real, and every journey signs and submits through the library's builders:
the claim, its refutation by a rotation, its settlement, the top-up of a claimed or suspended checkpoint and the lift of a
suspension by late receipts.

Two registries are deployed, each on a devnet of its own. The one from these sources lets every rotation it would take without
a claim refute it, whatever number the claim names. The one from the blueprint of release 0.15.0 keeps the earlier rule: the
claimed rotation refutes by the ordinary advance, an earlier one by an action of its own, and no other does.
-}
module E2E.Registry.Suspension (
    Scene (..),
    Commands (..),
    sceneProvider,
    sceneDeployment,
    journeyTerms,
    journeyClaimTerms,
    Registered (..),
    register,
    Claimed (..),
    claimRotation,
    settleClaim,
    awaitWindow,
    recordedAt,
    expect,
    expectRotated,
    lovelaceOf,
    writtenOnChain,
    inceptionOfKey,
    rotationOfKey,
    witnesses,
    suspensionDevnet,
    releasedSuspensionDevnet,
    anyRotationRefutesJourney,
    claimRefutedJourney,
    convictDuringClaimJourney,
    convictionDevnet,
    unfollowableSettlesJourney,
    lateReceiptsJourney,
    reusedKeysJourney,
    earlierAtClaimJourney,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (RegistrationData (..), RegistryIdentity (..))
import Cardano.KERI.AID.Application qualified as App
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyStateView (..), blake2b_256, keyMaterialOf, rotatedLive)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Freeze (FreezeEvidence (..), frozenLive)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
    recordedLive,
 )
import Cardano.KERI.AID.Checkpoint.TopUp (markedLive)
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData, freezeEvidenceData)
import Cardano.KERI.AID.Consumer (
    Clause (..),
    Context (..),
    Environment (..),
    ObservedOutput (..),
    OutputDatum (..),
    Release (..),
    consumableAnchorHolding,
    consumableHolding,
 )
import Cardano.KERI.AID.E2E.DevnetTerms (checkpointJourneyTerms, checkpointValiditySlots)
import Cardano.KERI.AID.E2E.Script (loadBlueprint)
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.AID.Release qualified as Rel
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), jointRotationOverWriter, parseInceptionExport, rotationOverWriter)
import Cardano.KERI.Deployment.KelFixtures qualified as KelFixtures
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), requireRefusedAt, verdictAt)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts, registryInitialFloor)
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, renderAddress, renderInstantUtc, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Read (RegistryReadFlags (..), openRegistryProviderRead, runRegistryReadbackOver)
import Cardano.KERI.Deployment.Registry.Deploy qualified as Deploy
import Cardano.KERI.Deployment.Registry.Files qualified as Files
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf, providerRuntimeOf)
import Cardano.KERI.Deployment.Registry.Readback (writerOf)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL, outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, valueTxOutL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Credential (Credential (..))
import Cardano.Ledger.Hashes (ScriptHash)
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisAddr, genesisSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Provider (mkN2CProvider)
import Cardano.Node.Client.N2C.Submitter (mkN2CSubmitter)
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Cardano.Node.Client.Provider (
    LedgerSnapshot (..),
    Provider (..),
    SlotNo (..),
 )
import Control.Concurrent (threadDelay)
import Control.Monad (foldM, forM_, unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Either (isLeft, isRight)
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef, newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Word (Word8)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Registry.InstalledDeploy
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum, scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))

-- ---------------------------------------------------------------------
-- The registry
-- ---------------------------------------------------------------------

{- | The window of a claim on the journeys' registry, in milliseconds. The release's is seven days; the amounts of the stake and of the
donation are the release's.
-}
journeyClaimTerms :: ClaimTerms
journeyClaimTerms =
    ClaimTerms
        { claimWindowMilliseconds = 40_000
        , claimStake = claimStake Rel.releaseClaimTerms
        , claimRefutedTreasuryAmount = claimRefutedTreasuryAmount Rel.releaseClaimTerms
        }

-- | The terms of the registry of the journeys: the checkpoint journeys' (the protected generation, one equivocator) and the journeys' claim window.
journeyTerms :: RegistryTerms
journeyTerms =
    checkpointJourneyTerms
        { registryMaxEquivocators = Just 1
        , registryCheckpointTerms = (registryCheckpointTerms checkpointJourneyTerms){termsClaim = journeyClaimTerms}
        }

-- | What every journey acts on: the environment of the registry, the outputs that hold its scripts and the deployment.
data Scene = Scene
    { sceneEnv :: !CheckpointEnv
    , sceneReferences :: !Tx.AttestedReferences
    , sceneRegistered :: !(IORef [ByteString])
    -- ^ the keys the registry holds as active, as the journeys have folded them
    , sceneStatus :: !(Maybe (Text -> IO [String]))
    -- ^ what @status@ prints of an identifier of this registry, on a devnet with a provider the commands read
    , sceneHistory :: !(Maybe ProviderSettings)
    -- ^ the development chain's provider, which shows the transactions of its history, on a devnet that serves one
    , sceneCommands :: !(Maybe Commands)
    -- ^ what a journey runs the registry's commands over, on a devnet that serves a provider
    , sceneCheckpoints :: !(Maybe (ScriptHash, ScriptHash))
    -- ^ on a registry with a record: the checkpoint validator it names, and the one these sources derive from the same seed and terms
    }

{- | What a command of this registry is run over in this process. The built @ckeri@ derives a registry from the chain with
the release's terms and refuses one whose claim window is the journeys', so the commands' entry points are given a
resolver that answers the identity and record the registry was deployed with.
-}
data Commands = Commands
    { commandsResolver :: !RegistryResolver
    , commandsRegistry :: !Asset
    , commandsBlueprint :: !FilePath
    , commandsProvider :: !ProviderSettings
    , commandsProviderFlags :: ![String]
    -- ^ the flags that name the devnet's provider to the built @ckeri@
    , commandsScratch :: !FilePath
    }

sceneProvider :: Scene -> Provider IO
sceneProvider = envProvider . sceneEnv

sceneDeployment :: Scene -> Tx.RegistryDeployment
sceneDeployment = deploymentOf . sceneEnv

-- | A protocol-11 devnet with the registry of the journeys deployed on it, and the action run against it.
suspensionDevnet :: Int -> (Scene -> IO ()) -> IO ()
suspensionDevnet = suspensionDevnetOver resolveAttestedBlueprintPath

-- | The same with the registry deployed from the blueprint of release 0.15.0.
releasedSuspensionDevnet :: Int -> (Scene -> IO ()) -> IO ()
releasedSuspensionDevnet seconds action =
    suspensionDevnetOver released seconds $ \sc -> do
        (named, ours) <- maybe (fail "the devnet of release 0.15.0 has no registry record") pure (sceneCheckpoints sc)
        dbg ("release 0.15.0 registry: its record names checkpoint validator " <> show named <> "; these sources derive " <> show ours)
        expect (named /= ours) "the registry was not deployed from the contracts of release 0.15.0"
        action sc
  where
    released = lookupEnv "KERI_RELEASED_BLUEPRINT" >>= maybe (fail "KERI_RELEASED_BLUEPRINT not set: the blueprint of release 0.15.0") pure

suspensionDevnetOver :: IO FilePath -> Int -> (Scene -> IO ()) -> IO ()
suspensionDevnetOver blueprintNamed seconds action = do
    blueprintPath <- blueprintNamed
    stagedFacadeDevnetStarted True seconds $ \_ socket lsq ltxs -> deployScene blueprintPath socket lsq ltxs >>= action

deployScene :: FilePath -> FilePath -> LSQChannel -> LTxSChannel -> IO Scene
deployScene blueprintPath socket lsq ltxs = do
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    let provider = mkN2CProvider lsq
    scratch <- freshScratch "suspension"
    let payerKeyFile = scratch </> "payer.skey"
    writeFile payerKeyFile (signingKeyEnvelope genesisSignKey)
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    providerSettings <- facadeProviderSettings socket
    let settleOnDevnet label tx = do
            let step = Text.unpack label
            txId <- submitWith (mkN2CSubmitter ltxs) genesisSignKey step tx
            seen <- pollOutput provider txId [0] (const True)
            maybe (fail (step <> ": the transaction " <> show txId <> " was not seen on the node")) (const (pure (addKeyWitness genesisSignKey tx))) seen
    deployedOver <- withRegistryProvider providerSettings $ \ledger -> do
        base <- providerRuntimeOf 42 (SignerKeyFile payerKeyFile) Nothing ledger
        Deploy.deployRegistry base{rtSettle = settleOnDevnet} (const (pure ())) (Deploy.DeployRequest journeyTerms blueprint genesisAddr Nothing)
    deployed <- either (fail . Text.unpack) pure deployedOver >>= either (fail . show) pure
    let identity = Deploy.deployedIdentity deployed
        record = Deploy.deployedRecord deployed
    env0 <- mkCheckpointEnvAttested journeyTerms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    let resolveRef label reference = resolveOutputAt provider label (txInOfReference (Files.scriptOutput reference))
        resolveOptional label = \case
            Nothing -> fail ("the record names no " <> label)
            Just reference -> resolveRef label reference
    applicationRef <- resolveRef "application" (Files.recordApplication record)
    stateRef <- resolveRef "state" (Files.recordState record)
    attestationRef <- resolveRef "booking attestation" (Files.recordAttestation record)
    hashProofRef <- resolveRef "hash proof" (Files.recordHashProof record)
    configurationOut <- resolveOutputAt provider "configuration" (txInOfReference (Files.recordConfiguration record))
    factOut <- resolveOptional "fact policy" (Files.recordFactPolicy record)
    changeOut <- resolveOptional "change policy" (Files.recordChangePolicy record)
    claimOut <- resolveOptional "claim policy" (Files.recordClaimPolicy record)
    checkpointRefOut <- resolveRef "checkpoint validator" (Files.recordCheckpoint record)
    let env =
            env0
                { envWideValiditySlots = checkpointValiditySlots
                , envApplicationReference = Just applicationRef
                , envStateReference = Just stateRef
                , envAttestationReference = Just attestationRef
                , envHashProofReference = Just hashProofRef
                , envConfiguration = Just configurationOut
                }
        references =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRefOut
                , Tx.attestedFactScript = factOut
                , Tx.attestedConfiguration = Just configurationOut
                , Tx.attestedChangeScript = changeOut
                , Tx.attestedClaimScript = Just claimOut
                }
    current <- resolveAttestedBlueprintPath >>= loadBlueprint >>= either fail pure
    derived <- either fail pure (deriveAttestedRegistryScripts journeyTerms (Tx.outputReferenceOf (txInOfReference (Rel.riSeed identity))) current)
    let named = envCheckpointHash env
    expect (scriptHashBytes named == Files.scriptHash (Files.recordCheckpoint record)) "the record names another checkpoint validator than the journeys act on"
    registered <- newIORef []
    providerFlags <- providerArgsFor socket
    let token = (statePolicyId env, AssetName (SBS.toShort (registryName (registryIdentity env))))
        resolver :: RegistryResolver
        resolver _ _ _ asked
            | asked == token = pure (Right (identity, record))
            | otherwise = pure (Left "registry-unresolved: not the registry of the journeys")
        commands = Commands resolver token blueprintPath providerSettings providerFlags scratch
    status <- statusOver commands
    pure Scene{sceneEnv = env, sceneReferences = references, sceneRegistered = registered, sceneStatus = Just status, sceneHistory = Just providerSettings, sceneCommands = Just commands, sceneCheckpoints = Just (named, artifactScriptHash (scriptsCheckpoint (attestedScripts derived)))}

-- | What @status@ prints of an identifier of the registry: the command's entry point, run as the other commands are.
statusOver :: Commands -> IO (Text -> IO [String])
statusOver Commands{commandsResolver = resolver, commandsRegistry = token, commandsBlueprint = blueprintPath, commandsProviderFlags = providerFlags} = do
    (url, networkTime) <- case providerFlags of
        ["--koios-url", url, "--network-magic", "42", "--network-time", networkTime] -> pure (url, networkTime)
        _ -> fail ("the devnet's provider flags are not the ones read here: " <> unwords providerFlags)
    let flags =
            RegistryReadFlags
                { rrStateToken = Nothing
                , rrRegistryAddress = Nothing
                , rrBlueprint = Just blueprintPath
                , rrNetworkMagic = Just 42
                , rrKoiosTokenFile = Nothing
                , rrQualifiedExport = Nothing
                , rrNetworkTime = Just networkTime
                }
    pure $ \aid -> do
        (code, out, err) <-
            withinSecs 300 "status" $
                runCaptured (runRegistryReadbackOver resolver openRegistryProviderRead flags token blueprintPath (Text.pack url) aid)
        dbg ("status of " <> Text.unpack aid <> " exit " <> show code <> "\nstdout:\n" <> out <> "\nstderr:\n" <> err)
        unless (code == ExitSuccess) $ fail ("status ended " <> show code <> ": " <> err)
        pure (lines out)

{- | @status@, asked at a step of a journey, says the status word on its one status line, carries every line wanted, and says
nowhere that the checkpoint is live.
-}
statusSays :: Scene -> Text -> String -> String -> [String] -> IO ()
statusSays sc aid step word wanted = do
    status <- maybe (fail "this devnet has no provider the commands read") pure (sceneStatus sc)
    out <- status aid
    let wrong what = fail (step <> ": status " <> what <> " in " <> unlines out)
    unless (filter ("status:" `isPrefixOf`) out == ["status: " <> word]) $ wrong ("does not carry the one line status: " <> word)
    forM_ wanted $ \line -> unless (line `elem` out) $ wrong ("has no line " <> show line)
    when (any ("checkpoint-live" `isInfixOf`) out) $ wrong "says checkpoint-live"

resolveOutputAt :: Provider IO -> String -> TxIn -> IO (TxIn, TxOut ConwayEra)
resolveOutputAt provider label ix = do
    found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
    out <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
    pure (ix, out)

-- ---------------------------------------------------------------------
-- Identifiers
-- ---------------------------------------------------------------------

-- | The five witnesses every identifier of the journeys opens with.
witnesses :: [Word8]
witnesses = [20 .. 24]

{- | An identifier whose one key never changes: its inception commits to the key it signs with, and each rotation reveals it and commits to it again.
Rotation @n@ is therefore a rotation of the checkpoint at the inception and of the checkpoint at any rotation before it.
-}
inceptionOfKey :: Word8 -> KelFixtures.Made
inceptionOfKey key = KelFixtures.inception (KelFixtures.Inception [key] (KelFixtures.Count 1) [key] (KelFixtures.Count 1) witnesses 3 [])

{- | The rotation of that identifier after an event: the witnesses it cuts and adds, the receipt threshold, and the witnesses of the rotated
roster that receipt it, in the order of the roster.
-}
rotationOfKey :: Word8 -> KelFixtures.Made -> Int -> [Word8] -> [Word8] -> [Word8] -> KelFixtures.Made
rotationOfKey key prior sn cuts adds receipted =
    KelFixtures.rotation
        KelFixtures.Rotation
            { KelFixtures.rotAid = KelFixtures.madeAid prior
            , KelFixtures.rotSn = sn
            , KelFixtures.rotPrior = KelFixtures.madeDigest prior
            , KelFixtures.rotPriorNext = KelFixtures.madeNext prior
            , KelFixtures.rotKeys = [key]
            , KelFixtures.rotThreshold = KelFixtures.Count 1
            , KelFixtures.rotNext = [key]
            , KelFixtures.rotNextThreshold = KelFixtures.Count 1
            , KelFixtures.rotCuts = cuts
            , KelFixtures.rotAdds = adds
            , KelFixtures.rotToad = 3
            , KelFixtures.rotSigners = [key]
            , KelFixtures.rotWitnesses = receipted
            }

-- | An identifier registered in the registry: its inception, the events it will rotate by and the output that holds its checkpoint.
data Registered = Registered
    { regOpening :: !InceptionExport
    , regStream :: !ByteString
    , regCheckpoint :: !(TxIn, TxOut ConwayEra)
    }

-- | Book and fold the inception of a stream of events and read the checkpoint the fold delivers.
register :: Scene -> ByteString -> IO Registered
register sc = registerWithPool sc initialPool

-- | The registration of an identifier whose pool, beyond the checkpoint's floor, is the given one.
registerWithPool :: Scene -> Integer -> ByteString -> IO Registered
registerWithPool sc pool stream = do
    let env = sceneEnv sc
    opening <- either fail pure (parseInceptionExport stream)
    booking <- bookRegistrationWithPool env pool opening
    held <- readIORef (sceneRegistered sc)
    state <- currentState env
    foldTxId <- retryExpired "registration fold" $ do
        (validity, plannedAt) <- wideValidity env (Just (requestProcessDeadline (bookingRecord booking))) "registration fold"
        let request =
                FoldRequest
                    { foldBooking = booking
                    , foldRegistered = held
                    , foldTerminated = []
                    , foldState = Just state
                    , foldValidity = validity
                    , foldParty = folderParty
                    }
        submissionId <$> submitTwoPassPlanned (Just plannedAt) folderParty env "registration fold" (buildFoldTx env request)
    modifyIORef (sceneRegistered sc) (checkpointKey env opening :)
    delivered <-
        pollOutput (sceneProvider sc) foldTxId [0] (holdsCheckpointToken env (inceptionDatum opening))
            >>= requireJust "the delivered checkpoint did not settle"
    pure Registered{regOpening = opening, regStream = stream, regCheckpoint = delivered}

-- ---------------------------------------------------------------------
-- Moves
-- ---------------------------------------------------------------------

expect :: Bool -> String -> IO ()
expect condition message = unless condition (fail message)

-- | The datum of a checkpoint output, in whatever form it is.
recordedAt :: TxOut ConwayEra -> IO RecordedDatum
recordedAt out = maybe (fail "the checkpoint output holds no checkpoint datum") pure (inlineDatumOf out >>= recordedDatumFromData)

-- | The tip of the chain.
tipOf :: Scene -> IO SlotNo
tipOf sc = ledgerTipSlot <$> withinSecs 30 "query the tip" (queryLedgerSnapshot (sceneProvider sc))

-- | One signed transaction of a journey, built by the two-pass submission from the wallet of the party, and what was submitted.
submitMove ::
    Scene ->
    Party ->
    String ->
    (PParams ConwayEra -> Tx.Payer -> Tx.Budgets -> Either Tx.RegistryTransactionError Tx.BuiltTransaction) ->
    IO Submission
submitMove sc party label construct = do
    let env = sceneEnv sc
    params <- withinSecs 30 (label <> ": protocol parameters") (queryProtocolParams (sceneProvider sc))
    payer <- payerOf env party
    submitTwoPassReported party env label $ \budgets ->
        either (fail . show) pure (construct params payer budgets)

outputsOf :: ConwayTx -> [TxOut ConwayEra]
outputsOf tx = toList (tx ^. bodyTxL . outputsTxBodyL)

lovelaceOf :: TxOut ConwayEra -> Integer
lovelaceOf out = let Coin c = out ^. coinTxOutL in c

-- | The output the transaction wrote at its first index, once the chain has it, when the checkpoint it writes holds the token of the key state.
successorOf :: Scene -> Submission -> KeyStateView -> String -> IO (TxIn, TxOut ConwayEra)
successorOf sc submission view label =
    pollOutput (sceneProvider sc) (submissionId submission) [0] (holdsCheckpointToken (sceneEnv sc) view)
        >>= requireJust (label <> ": the checkpoint it writes did not settle")

-- | The claim of a rotation on the checkpoint a registered identifier holds.
data Claimed = Claimed
    { claimedOutput :: !(TxIn, TxOut ConwayEra)
    , claimedRecord :: !SuspensionClaim
    , claimedUpperSlot :: !SlotNo
    }

-- | The claim of a rotation (as signed) on a checkpoint with nothing recorded, by the owner.
claimRotation :: Scene -> (KeyStateView -> IO ()) -> (TxIn, TxOut ConwayEra) -> KeyStateView -> RotationExport -> String -> IO Claimed
claimRotation sc check spent view rx label = do
    let env = sceneEnv sc
        claimant = envOwner env
        stake = claimStake journeyClaimTerms
    (plan, _) <- tipValidityPlanned checkpointValiditySlots Nothing env label
    recorded <- recordedAt (snd spent)
    facts <- case recorded of
        NoRecordDatum f -> pure f
        _ -> fail (label <> ": the checkpoint is not an ordinary one")
    rotatedFacts <- requireJust (label <> ": the rotation cannot be applied to the facts") (rotatedLive facts (rotationDatum rx))
    check (rotationDatum rx)
    let evidence = (rotationEvidence rx){aeCtrlSigs = rotationEventSignatures rx}
        record =
            SuspensionClaim
                { scSuspender = serialiseAddr claimant
                , scSn = lvSn rotatedFacts
                , scDigest = blake2b_256 (aeEventBytes evidence)
                , scOpenedAt = upperPosixMs plan
                , scStake = stake
                }
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = spent
                , Tx.moveSuccessor = recordedDatumToData (CheckpointClaimedDatum facts record)
                , Tx.movePayload = advanceEvidenceData evidence
                , Tx.movePayee = claimant
                , Tx.moveOutgoingReceipts = []
                }
    submission <-
        submitMove sc (ownerParty env) label $ \params payer budgets ->
            Tx.suspendAttested params (sceneDeployment sc) (sceneReferences sc) payer move (asPlcData (V2 rotatedFacts)) (lowerSlot plan, upperSlot plan) budgets
    out <- successorOf sc submission view label
    written <- recordedAt (snd out)
    expect (written == CheckpointClaimedDatum facts record) (label <> ": the checkpoint does not record the claim it was given")
    expect (lovelaceOf (snd out) == lovelaceOf (snd spent) + stake) (label <> ": the claimed checkpoint does not hold the stake")
    pure Claimed{claimedOutput = out, claimedRecord = record, claimedUpperSlot = upperSlot plan}

-- | The slot from which the window of a claim has passed.
windowPassedAt :: Claimed -> SlotNo
windowPassedAt claimed =
    SlotNo (unSlotNo (claimedUpperSlot claimed) + fromInteger (claimWindowMilliseconds journeyClaimTerms `div` 100) + 2)

-- | The tip is past the slot the window of the claim has passed from.
awaitWindow :: Scene -> Claimed -> String -> IO ()
awaitWindow sc claimed label = awaitTipPast (sceneEnv sc) label (windowPassedAt claimed)

-- | The settlement of a claim whose window has passed: the suspended successor, the claimant paid the bond and the stake.
settleClaim :: Scene -> Claimed -> KeyStateView -> String -> IO (TxIn, TxOut ConwayEra)
settleClaim sc claimed view label = do
    let env = sceneEnv sc
    recorded <- recordedAt (snd (claimedOutput claimed))
    facts <- case recorded of
        CheckpointClaimedDatum f _ -> pure f
        _ -> fail (label <> ": the checkpoint holds no claim")
    let record = claimedRecord claimed
        suspended = CheckpointSuspendedDatum facts (RecordedRotation (scSn record) (scDigest record))
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = claimedOutput claimed
                , Tx.moveSuccessor = recordedDatumToData suspended
                , Tx.movePayload = PLC.List []
                , Tx.movePayee = envOwner env
                , Tx.moveOutgoingReceipts = []
                }
        from = windowPassedAt claimed
    tip <- tipOf sc
    expect (tip > from) (label <> ": the settlement is planned before the window has passed")
    submission <-
        submitMove sc (ownerParty env) label $ \params payer budgets ->
            Tx.settleAttested params (sceneDeployment sc) (sceneReferences sc) payer move from (Just (SlotNo (unSlotNo tip + 100))) budgets
    out <- successorOf sc submission view label
    written <- recordedAt (snd out)
    expect (written == suspended) (label <> ": the settled checkpoint does not record the rotation of the claim")
    let bond = termsFreezeBond (registryCheckpointTerms (envTerms env))
    case outputsOf (submissionTx submission) of
        _ : paid : _ ->
            expect
                (paid ^. addrTxOutL == envOwner env && lovelaceOf paid == bond + scStake record)
                (label <> ": the claimant is not paid the freeze bond and the stake")
        _ -> fail (label <> ": the settlement has no payment")
    pure out

-- | The slot a move that must end is planned to end by.
endAfter :: Scene -> IO SlotNo
endAfter sc = (\(SlotNo tip) -> SlotNo (tip + 100)) <$> tipOf sc

{- | What a refutation of a claim pays: the donation, and to the refuter the rest of the stake with the premium when the pool pays it.
The checkpoint it spent is conserved: what it held is what it keeps, what the refuter receives and what is donated.
-}
expectRefuted :: Scene -> (TxIn, TxOut ConwayEra) -> Submission -> SuspensionClaim -> Addr -> Bool -> String -> IO ()
expectRefuted sc spent submission record refuter premiumPaid label = do
    let checkpointTerms = registryCheckpointTerms (envTerms (sceneEnv sc))
        tx = submissionTx submission
        donated = claimRefutedTreasuryAmount journeyClaimTerms
        share = scStake record - donated
        expected = if premiumPaid then termsPremium checkpointTerms + share else share
    expect (tx ^. bodyTxL . treasuryDonationTxBodyL == Coin donated) (label <> ": the refutation does not donate the treasury amount")
    case outputsOf tx of
        kept : paid : _ -> do
            expect
                (paid ^. addrTxOutL == refuter && lovelaceOf paid == expected)
                (label <> ": the refuter is not paid " <> show expected <> " lovelace, the rest of the stake" <> (if premiumPaid then " and the premium" else " (the pool is below the premium)"))
            expect
                (lovelaceOf (snd spent) == lovelaceOf kept + lovelaceOf paid + donated)
                (label <> ": the checkpoint it spent is not conserved between the successor, the refuter and the treasury")
        _ -> fail (label <> ": the refutation has no payment")

-- | The rotation an advance of the checkpoint spent plans: the first of the stream after it, over the events that wrote it, paid to the payee.
planAfter :: ByteString -> [ByteString] -> Addr -> (TxIn, TxOut ConwayEra) -> IO (Tx.CheckpointMove, RotationExport)
planAfter stream writer payee spent = either (fail . show) pure (planAdvanceFor (Just 1) stream writer payee spent)

-- | The checkpoint advanced (or the claim on it refuted) by the rotation planned, paid to the refuter.
advanceBy :: Scene -> Tx.CheckpointMove -> String -> IO Submission
advanceBy sc move label = do
    end <- endAfter sc
    submitMove sc (ownerParty (sceneEnv sc)) label $ \params payer budgets ->
        Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer move Keep budgets

{- | The receipts of a planned advance on these journeys are the three the rotation's witness threshold asks for and the four of the witnesses
before it that the registry asks for, whatever the rotation was offered.
-}
expectTrimmed :: String -> RotationExport -> IO ()
expectTrimmed label planned =
    expect (kept == (3, 4)) (label <> ": the advance attaches " <> show (fst kept) <> " receipts and " <> show (snd kept) <> " outgoing receipts, not 3 and 4")
  where
    kept = (length (aeWitReceipts (rotationEvidence planned)), length (rotationOutgoingReceipts planned))

{- | The signed events that wrote a live checkpoint output, read from the development chain's history as @ckeri registry advance@ reads them.
The history may be behind the node, so the read is made again until it answers.
-}
writtenOnChain :: Scene -> Text.Text -> TxIn -> IO [ByteString]
writtenOnChain sc identifier ref = do
    history <- requireJust "this devnet serves no history" (sceneHistory sc)
    attempt history (60 :: Int)
  where
    attempt history left = do
        answer <- withRegistryProvider history $ \ledger ->
            latestSessionOf ledger 42 (\session -> writerOf (sceneDeployment sc) session (encodeUtf8 identifier) ref)
        case answer of
            Right (Right (Right events)) -> pure events
            _
                | left > 0 -> threadDelay 1_000_000 >> attempt history (left - 1)
                | otherwise -> fail ("the chain's history does not give the events that wrote " <> show ref <> ": " <> either Text.unpack (either show (either show (const ""))) answer)

-- | The checkpoint a rotation writes is the rotated facts.
expectRotated :: (TxIn, TxOut ConwayEra) -> (TxIn, TxOut ConwayEra) -> KeyStateView -> String -> IO ()
expectRotated before after view label = do
    old <- recordedAt (snd before)
    new <- recordedAt (snd after)
    expected <- requireJust (label <> ": the rotation cannot be applied") (rotatedLive (recordedLive old) view)
    expect (new == NoRecordDatum expected) (label <> ": the successor is not the rotated facts as a checkpoint with nothing recorded")

{- | A refutation of a claim written as the lift of a suspension is: the successor is the checkpoint with nothing recorded the refutation writes (what an
ordinary lift holds, the stake not being part of the pool), nothing is donated to the treasury, and the refuter is paid no share of the stake.
-}
asLift :: ConwayTx -> ConwayTx
asLift tx =
    tx
        & bodyTxL . treasuryDonationTxBodyL .~ Coin 0
        & bodyTxL . outputsTxBodyL %~ (StrictSeq.fromList . unpaid . toList)
  where
    unpaid (kept : paid : rest) = kept : (paid & coinTxOutL .~ Coin 1_000_000) : rest
    unpaid outputs = outputs

-- ---------------------------------------------------------------------
-- What a consumer reads
-- ---------------------------------------------------------------------

-- | What a consumer is served of a checkpoint.
data Served
    = -- | keys and anchored content
      ServedWhole
    | -- | anchored content alone: a claim is open
      ServedAnchorsOnly
    | -- | nothing: the claim settled
      ServedNothing
    deriving stock (Eq, Show)

{- | The library's consumer predicates over the output the chain holds, as a consumer of the registry reads it: the keys of a checkpoint
are served only when it is ordinary, its anchored content also while a claim is open, and neither once the claim has settled. The
maturity window is nil and the time past every birth, so the failed clauses are those of the record alone.
-}
expectServed :: Scene -> String -> (TxIn, TxOut ConwayEra) -> Served -> IO ()
expectServed sc label (_, out) served = do
    let env = sceneEnv sc
    recorded <- recordedAt out
    let aid = lvAid (recordedLive recorded)
        cx =
            Context
                { cxNetwork = 0
                , cxRelease =
                    Release
                        { rlApplicationPolicy = scriptHashBytes (envApplicationHash env)
                        , rlApplicationCredential = scriptHashBytes (envApplicationHash env)
                        , rlStateProgram = scriptHashBytes (envStateHash env)
                        , rlStatePolicy = scriptHashBytes (envStateHash env)
                        }
                , cxSeed = registrySeed env
                , cxAid = aid
                , cxCheckpointCredential = App.ScriptCredential (scriptHashBytes (envCheckpointHash env))
                }
        environment =
            Environment
                { envNetwork = cxNetwork cx
                , envRelease = Just (cxRelease cx)
                , envCheckpointCredential = Just (cxCheckpointCredential cx)
                }
        observed =
            ObservedOutput
                { ooCredential = case out ^. addrTxOutL of
                    Addr _ (ScriptHashObj h) _ -> App.ScriptCredential (scriptHashBytes h)
                    Addr _ (KeyHashObj (KeyHash h)) _ -> App.KeyCredential (hashToBytes h)
                    _ -> App.KeyCredential BS.empty
                , ooAssets = case out ^. valueTxOutL of
                    MaryValue _ (MultiAsset assets) ->
                        [ (scriptHashBytes policy, SBS.fromShort name, quantity)
                        | (PolicyID policy, byName) <- Map.toList assets
                        , (AssetName name, quantity) <- Map.toList byName
                        ]
                , ooDatum = maybe DatumAbsent (DatumInline . canonicalCborData) (inlineDatumOf out)
                }
        farFuture = 10 ^ (18 :: Int)
        keys = consumableHolding 0 farFuture environment cx observed
        anchors = consumableAnchorHolding 0 farFuture environment cx observed
        (expectedKeys, expectedAnchors) = case served of
            ServedWhole -> ([], [])
            ServedAnchorsOnly -> ([CheckpointClaimOpen], [])
            ServedNothing -> ([CheckpointSuspended], [CheckpointSuspended])
    expect
        (keys == expectedKeys && anchors == expectedAnchors)
        (label <> ": a consumer is not served as " <> show served <> ": the keys fail " <> show keys <> ", the anchored content fails " <> show anchors)

-- ---------------------------------------------------------------------
-- J1
-- ---------------------------------------------------------------------

{- | A claim refuted by the confirmed rotation it claims, and again by a rotation that is a late refutation after the window: the refuter is paid
the stake less the donation with the premium, the treasury is donated the rest, and the checkpoint is the ordinary one the rotation writes.
-}
claimRefutedJourney :: Scene -> IO ()
claimRefutedJourney sc = do
    let key = 1
        icp = inceptionOfKey key
        r1 = rotationOfKey key icp 1 [] [25] (witnesses <> [25])
        r2 = rotationOfKey key r1 2 [25] [] witnesses
        stream = KelFixtures.stream [icp, r1, r2]
        refuter = folderAddress
    registered <- register sc stream
    expectServed sc "the registered checkpoint" (regCheckpoint registered) ServedWhole
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
    -- the first rotation is claimed from the inception and refuted by itself, with the receipts it carries, by a wallet that is not the claimant's
    rx1 <- either (fail . show) pure (rotationOverWriter (inceptionDatum opening) [icpBytes] (KelFixtures.madeMessage r1))
    claimed1 <- claimRotation sc (const (pure ())) (regCheckpoint registered) (inceptionDatum opening) rx1 "claim of the first rotation"
    expectServed sc "the first claim is open" (claimedOutput claimed1) ServedAnchorsOnly
    (move1, planned1) <- planAfter stream [icpBytes] refuter (claimedOutput claimed1)
    expect (rotationDatum planned1 == rotationDatum rx1) "the refutation does not plan the claimed rotation"
    refuted1 <- advanceBy sc move1 "refutation of the claim by its own rotation"
    expectRefuted sc (claimedOutput claimed1) refuted1 (claimedRecord claimed1) refuter True "refutation of the claim by its own rotation"
    tip1 <- successorOf sc refuted1 (rotationDatum planned1) "refutation of the claim by its own rotation"
    expectRotated (claimedOutput claimed1) tip1 (rotationDatum planned1) "refutation of the claim by its own rotation"
    expectServed sc "the first claim is refuted" tip1 ServedWhole
    -- the second rotation is claimed from the first, its window passes, and the rotation still refutes the claim until it is settled, here by the claimant
    -- the refutation attached three of the six receipts of the rotation and four of the five of the witnesses it leaves; the events that
    -- wrote its successor are read back from the chain, and the next advance is planned over them
    expectTrimmed "refutation of the claim by its own rotation" planned1
    writer <- writtenOnChain sc (inceptionAid opening) (fst tip1)
    expect (writer == [icpBytes, aeEventBytes (rotationEvidence planned1)]) "the chain's history does not show the events that wrote the refuted checkpoint"
    rx2 <- either (fail . show) pure (rotationOverWriter (rotationDatum planned1) writer (KelFixtures.madeMessage r2))
    claimed2 <- claimRotation sc (const (pure ())) tip1 (rotationDatum planned1) rx2 "claim of the second rotation"
    expectServed sc "the second claim is open" (claimedOutput claimed2) ServedAnchorsOnly
    awaitWindow sc claimed2 "window of the second claim"
    (move2, planned2) <- planAfter stream writer (envOwner (sceneEnv sc)) (claimedOutput claimed2)
    expect (rotationDatum planned2 == rotationDatum rx2) "the late refutation does not plan the claimed rotation"
    expectTrimmed "late refutation of the claim by its own rotation" planned2
    -- what the claimed checkpoint refuses, in its own script: the refutation written as a lift, with the successor of an ordinary lift and
    -- neither the donation nor the payment of the stake
    end <- endAfter sc
    refuseSpendMutated sc "a lift of the claimed checkpoint: no donation, no payment of the stake" (claimedOutput claimed2) asLift $
        \params payer budgets -> Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer move2 Keep budgets
    refuted2 <- advanceBy sc move2 "late refutation of the claim by its own rotation"
    -- the first refutation took the premium from the pool the registration left, which holds no second one
    expectRefuted sc (claimedOutput claimed2) refuted2 (claimedRecord claimed2) (envOwner (sceneEnv sc)) False "late refutation of the claim by its own rotation"
    tip2 <- successorOf sc refuted2 (rotationDatum planned2) "late refutation of the claim by its own rotation"
    expectRotated (claimedOutput claimed2) tip2 (rotationDatum planned2) "late refutation of the claim by its own rotation"
    expectServed sc "the second claim is refuted" tip2 ServedWhole
    -- the settlement presents the refuted claim's record to the checkpoint with nothing recorded that replaced it: the checkpoint's script refuses
    let record2 = claimedRecord claimed2
        (tipIn, tipOut) = tip2
    tipFacts <- recordedLive <$> recordedAt tipOut
    let asClaimed =
            tipOut
                & datumTxOutL .~ mkInlineDatum (recordedDatumToData (CheckpointClaimedDatum tipFacts record2))
                & coinTxOutL .~ Coin (lovelaceOf tipOut + scStake record2)
        settleMove =
            Tx.CheckpointMove
                { Tx.moveSpent = (tipIn, asClaimed)
                , Tx.moveSuccessor = recordedDatumToData (CheckpointSuspendedDatum tipFacts (RecordedRotation (scSn record2) (scDigest record2)))
                , Tx.movePayload = PLC.List []
                , Tx.movePayee = envOwner (sceneEnv sc)
                , Tx.moveOutgoingReceipts = []
                }
    refuseSpend sc "a settlement of the checkpoint with nothing recorded a refutation wrote" tip2 $
        \params payer budgets -> Tx.settleAttested params (sceneDeployment sc) (sceneReferences sc) payer settleMove (windowPassedAt claimed2) (Just end) budgets
    freezeOfClaimedWithEmptyPool sc
    dbg "J1: both claims refuted by the rotation they claim, one before and one after the window; a freeze of a claimed checkpoint with an empty pool refused"

{- | A claimed checkpoint whose pool is empty is not frozen: an identifier registered with a pool of one premium has it paid by the refutation of
its first claim, and the freeze of the checkpoint claimed again, whose pool is zero, is refused by the checkpoint's script and the change policy,
with every other purpose accepted.
-}
freezeOfClaimedWithEmptyPool :: Scene -> IO ()
freezeOfClaimedWithEmptyPool sc = do
    let env = sceneEnv sc
        key = 7
        icp = inceptionOfKey key
        r1 = rotationOfKey key icp 1 [] [25] (witnesses <> [25])
        r2 = rotationOfKey key r1 2 [25] [] witnesses
        stream = KelFixtures.stream [icp, r1, r2]
        paid = termsPremium (registryCheckpointTerms (envTerms env))
    registered <- registerWithPool sc paid stream
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
    rx1 <- either (fail . show) pure (rotationOverWriter (inceptionDatum opening) [icpBytes] (KelFixtures.madeMessage r1))
    claimed1 <- claimRotation sc (const (pure ())) (regCheckpoint registered) (inceptionDatum opening) rx1 "claim of the first rotation, pool of one premium"
    (move1, planned1) <- planAfter stream [icpBytes] folderAddress (claimedOutput claimed1)
    refuted1 <- advanceBy sc move1 "refutation of the claim, paying the premium out of the pool"
    tip1 <- successorOf sc refuted1 (rotationDatum planned1) "refutation of the claim, paying the premium out of the pool"
    expect (lovelaceOf (snd tip1) == registryInitialFloor (envTerms env) - paid) "the pool is not empty after the premium was paid"
    let writer = [icpBytes, aeEventBytes (rotationEvidence planned1)]
    rx2 <- either (fail . show) pure (rotationOverWriter (rotationDatum planned1) writer (KelFixtures.madeMessage r2))
    claimed2 <- claimRotation sc (const (pure ())) tip1 (rotationDatum planned1) rx2 "claim of the second rotation, pool empty"
    (move2, planned2) <- planAfter stream writer (envOwner env) (claimedOutput claimed2)
    claimedFacts <- recordedLive <$> recordedAt (snd (claimedOutput claimed2))
    frozenFacts <- requireJust "the claimed checkpoint cannot be frozen" (frozenLive claimedFacts)
    let rotated = rotationDatum planned2
        freezeMove =
            move2
                { Tx.moveSuccessor = asPlcData (V2 frozenFacts)
                , Tx.movePayload =
                    freezeEvidenceData
                        FreezeEvidence
                            { feRotatedKeys = keyMaterialOf rotated
                            , feRotatedSn = cdNativeSn rotated
                            , feRotation = (rotationEvidence planned2){aeCtrlSigs = rotationEventSignatures planned2}
                            }
                , Tx.moveOutgoingReceipts = rotationOutgoingReceipts planned2
                }
    refuseSpendAndChange sc "a freeze of the claimed checkpoint with an empty pool" (claimedOutput claimed2) $
        \params payer budgets -> Tx.freezeAttested params (sceneDeployment sc) (sceneReferences sc) payer freezeMove budgets

-- ---------------------------------------------------------------------
-- Refusals, refutation by an earlier rotation, top-up
-- ---------------------------------------------------------------------

{- | The node's evaluation of a spend of the checkpoint refuses it in the checkpoint's own script: the transaction the builder writes, its
placeholder budgets as they are, and the script that ran and failed the spend of that checkpoint.
-}
refuseSpend ::
    Scene ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (PParams ConwayEra -> Tx.Payer -> Tx.Budgets -> Either Tx.RegistryTransactionError Tx.BuiltTransaction) ->
    IO ()
refuseSpend sc label spent = refuseSpendMutated sc label spent id

{- | The same, on the transaction the builder writes after an edit of it: what the builder would not write, a transaction that pays or
keeps otherwise than the script asks.
-}
refuseSpendMutated ::
    Scene ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (ConwayTx -> ConwayTx) ->
    (PParams ConwayEra -> Tx.Payer -> Tx.Budgets -> Either Tx.RegistryTransactionError Tx.BuiltTransaction) ->
    IO ()
refuseSpendMutated sc label (spentIn, _) edit construct = do
    let env = sceneEnv sc
    params <- withinSecs 30 (label <> ": protocol parameters") (queryProtocolParams (sceneProvider sc))
    payer <- payerOf env (ownerParty env)
    (built, _) <- either (fail . show) pure (construct params payer Map.empty)
    let tx = edit built
        index = fromIntegral (Set.findIndex spentIn (tx ^. bodyTxL . inputsTxBodyL))
    refusedOnlyAt env label (ownerParty env) (ConwaySpending (AsIx index)) tx

{- | The node's evaluation of a lift refuses it in the change policy that checks the digest the checkpoint was settled on: the checkpoint's spend
accepts the transaction, and the executed change policy fails the mint of its attestation.
-}
refuseAtChangePolicy ::
    Scene ->
    String ->
    (PParams ConwayEra -> Tx.Payer -> Tx.Budgets -> Either Tx.RegistryTransactionError Tx.BuiltTransaction) ->
    IO ()
refuseAtChangePolicy sc label construct = do
    let env = sceneEnv sc
        policy = PolicyID (artifactScriptHash (attestationChange (envPolicies env)))
    params <- withinSecs 30 (label <> ": protocol parameters") (queryProtocolParams (sceneProvider sc))
    payer <- payerOf env (ownerParty env)
    (tx, _) <- either (fail . show) pure (construct params payer Map.empty)
    let MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
    index <- maybe (fail (label <> ": the transaction does not mint under the change policy")) (pure . fromIntegral) (Map.lookupIndex policy minted)
    refusedOnlyAt env label (ownerParty env) (ConwayMinting (AsIx index)) tx

{- | The node's evaluation of a move the checkpoint's own script refuses together with the change policy: the script of the checkpoint ran and
failed the spend, the change policy ran and failed its mint, and every other purpose (the fact policy's mint among them) was accepted. The
change policy reads the checkpoint's datum as a live one, and a claimed datum is not.
-}
refuseSpendAndChange ::
    Scene ->
    String ->
    (TxIn, TxOut ConwayEra) ->
    (PParams ConwayEra -> Tx.Payer -> Tx.Budgets -> Either Tx.RegistryTransactionError Tx.BuiltTransaction) ->
    IO ()
refuseSpendAndChange sc label (spentIn, _) construct = do
    let env = sceneEnv sc
        change = PolicyID (artifactScriptHash (attestationChange (envPolicies env)))
    params <- withinSecs 30 (label <> ": protocol parameters") (queryProtocolParams (sceneProvider sc))
    payer <- payerOf env (ownerParty env)
    (tx, _) <- either (fail . show) pure (construct params payer Map.empty)
    let spend = ConwaySpending (AsIx (fromIntegral (Set.findIndex spentIn (tx ^. bodyTxL . inputsTxBodyL))))
        MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
    changeMint <- maybe (fail (label <> ": the transaction does not mint under the change policy")) (pure . ConwayMinting . AsIx . fromIntegral) (Map.lookupIndex change minted)
    observed <- withinSecs 120 (label <> ": evaluate") (evaluateTx (sceneProvider sc) (addKeyWitness (partyKey (ownerParty env)) tx))
    requireRefusedAt label observed spend
    requireRefusedAt label observed changeMint
    let others = [(purpose, verdictAt observed purpose) | purpose <- Map.keys observed, purpose `notElem` [spend, changeMint], verdictAt observed purpose /= Accepted]
    unless (null others) $
        fail (label <> ": the refusal is not the checkpoint's and the change policy's alone, these purposes did not accept: " <> show others)
    dbg (label <> ": refused by the checkpoint's spend and by the change policy's mint " <> show changeMint <> ", accepted at " <> show (Map.size observed - 2) <> " other purposes")

-- | An earlier refutation the checkpoint's own script refuses alone, on the transaction the builder writes.
refuseEarlier :: Scene -> String -> (TxIn, TxOut ConwayEra) -> Tx.CheckpointMove -> IO ()
refuseEarlier sc label spent move =
    refuseSpend sc label spent $ \params payer budgets ->
        Tx.refuteEarlierAttested params (sceneDeployment sc) (sceneReferences sc) payer move Keep budgets

-- | The refutation of a claim by a rotation strictly earlier than the claimed one.
refuteEarlierBy :: Scene -> Tx.CheckpointMove -> String -> IO Submission
refuteEarlierBy sc move label =
    submitMove sc (ownerParty (sceneEnv sc)) label $ \params payer budgets ->
        Tx.refuteEarlierAttested params (sceneDeployment sc) (sceneReferences sc) payer move Keep budgets

-- | The top-up of a claimed or suspended checkpoint: the pool grows by a premium and the record is kept byte for byte, the top-up mark set.
topUp :: Scene -> (TxIn, TxOut ConwayEra) -> KeyStateView -> String -> IO (TxIn, TxOut ConwayEra)
topUp sc spent view label = do
    let env = sceneEnv sc
        addedPool = termsPremium (registryCheckpointTerms (envTerms env))
    before <- recordedAt (snd spent)
    submission <-
        submitMove sc (ownerParty env) label $ \params payer budgets ->
            Tx.topUpCheckpoint params (sceneDeployment sc) (sceneReferences sc) payer spent addedPool budgets
    out <- successorOf sc submission view label
    after <- recordedAt (snd out)
    marked <- requireJust (label <> ": the checkpoint cannot be marked") (markedLive (recordedLive before))
    let expected = case before of
            CheckpointClaimedDatum _ claim -> CheckpointClaimedDatum marked claim
            CheckpointSuspendedDatum _ rotation -> CheckpointSuspendedDatum marked rotation
            NoRecordDatum _ -> NoRecordDatum marked
    expect (after == expected) (label <> ": the top-up does not keep the record and set the mark alone")
    expect (lovelaceOf (snd out) == lovelaceOf (snd spent) + addedPool) (label <> ": the pool did not grow by the premium")
    pure out

-- | The key state the events of a writer project to, and the rotation of the next event over it.
over :: KeyStateView -> [ByteString] -> KelFixtures.Made -> IO RotationExport
over live writer event = either (fail . show) pure (rotationOverWriter live writer (KelFixtures.madeMessage event))

-- ---------------------------------------------------------------------
-- J2
-- ---------------------------------------------------------------------

{- | A rotation that replaces every witness and that the old witnesses never confirmed cannot be followed: it is claimed, the settlement
before the window has passed is refused and after it the checkpoint is suspended on the claimed rotation, with every other field kept, and
the claimant is paid the bond and the stake.
-}
unfollowableSettlesJourney :: Scene -> IO ()
unfollowableSettlesJourney sc = do
    let key = 2
        icp = inceptionOfKey key
        replacement = [30 .. 34]
        r1 = rotationOfKey key icp 1 witnesses replacement replacement
        stream = KelFixtures.stream [icp, r1]
    registered <- register sc stream
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
        view = inceptionDatum opening
    rx1 <- over view [icpBytes] r1
    expect
        (isLeft (jointRotationOverWriter 1 view [icpBytes] stream))
        "the rotation is followable: it carries the outgoing quorum"
    before <- recordedAt (snd (regCheckpoint registered))
    claimed <- claimRotation sc (const (pure ())) (regCheckpoint registered) view rx1 "claim of the rotation nobody confirmed"
    expectServed sc "J2: the claim is open" (claimedOutput claimed) ServedAnchorsOnly
    -- the slot before the window has passed: the settlement is refused by the checkpoint
    let early = SlotNo (unSlotNo (windowPassedAt claimed) - 3)
    awaitTipPast (sceneEnv sc) "just before the window" early
    recorded <- recordedAt (snd (claimedOutput claimed))
    (facts, claimOnChain) <- case recorded of
        CheckpointClaimedDatum f c -> pure (f, c)
        _ -> fail "the checkpoint holds no claim"
    aid <- either (fail . show) (pure . inceptionAid) (parseInceptionExport stream)
    statusSays
        sc
        aid
        "the claim is open"
        "checkpoint-claimed"
        [ "keys: do not rely on them; a rotation to sequence number 1 is claimed and the claim is open"
        , "claimant: " <> renderAddress (envOwner (sceneEnv sc))
        , "claim-stake: " <> show (claimStake journeyClaimTerms)
        , "settle-from: " <> renderInstantUtc (scOpenedAt claimOnChain + claimWindowMilliseconds journeyClaimTerms)
        , "checkpoint-output: " <> renderTxIn (fst (claimedOutput claimed))
        ]
    let record = claimedRecord claimed
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = claimedOutput claimed
                , Tx.moveSuccessor = recordedDatumToData (CheckpointSuspendedDatum facts (RecordedRotation (scSn record) (scDigest record)))
                , Tx.movePayload = PLC.List []
                , Tx.movePayee = envOwner (sceneEnv sc)
                , Tx.moveOutgoingReceipts = []
                }
    refuseSpend sc "settlement before the window has passed" (claimedOutput claimed) $ \params payer budgets ->
        Tx.settleAttested params (sceneDeployment sc) (sceneReferences sc) payer move (SlotNo (unSlotNo (claimedUpperSlot claimed) + 399)) Nothing budgets
    awaitWindow sc claimed "window of the claim"
    suspended <- settleClaim sc claimed view "settlement of the claim"
    expectServed sc "J2: the claim is settled" suspended ServedNothing
    statusSays
        sc
        aid
        "the claim is settled"
        "checkpoint-suspended"
        [ "keys: do not rely on them, nor on content this checkpoint anchors; the claimed rotation to sequence number 1 has settled"
        , "checkpoint-output: " <> renderTxIn (fst suspended)
        ]
    after <- recordedAt (snd suspended)
    expect (recordedLive after == recordedLive before) "the settlement changed a field of the checkpoint"
    expect (after == CheckpointSuspendedDatum (recordedLive before) (RecordedRotation (scSn record) (scDigest record))) "the suspended checkpoint does not record the claimed rotation"
    dbg "J2: the claim of an unfollowable rotation was refused to settle early, settled after its window and paid the claimant"

-- ---------------------------------------------------------------------
-- J3
-- ---------------------------------------------------------------------

{- | Receipts that arrive after a suspension lift it. Identifier A is topped up while claimed, its claim read back unchanged, then settled and
lifted by the original rotation with the receipts that came late. Identifier B is settled without a top-up, topped up while suspended, its
recorded sequence number and digest read back unchanged, lifts by a rotation that is not the recorded one are refused, and it is lifted by
the original.
-}
lateReceiptsJourney :: Scene -> IO ()
lateReceiptsJourney sc = do
    let env = sceneEnv sc
    -- A: the rotation cuts one witness and adds one; the three first witnesses of the rotated roster receipt it, then all five do
    let keyA = 3
        icpA = inceptionOfKey keyA
        earlyA = rotationOfKey keyA icpA 1 [24] [26] [20, 21, 22]
        lateA = rotationOfKey keyA icpA 1 [24] [26] [20, 21, 22, 23, 26]
    expect (KelFixtures.madeEvent earlyA == KelFixtures.madeEvent lateA) "the early and the late rotation are not one event"
    registeredA <- register sc (KelFixtures.stream [icpA, earlyA])
    let openingA = regOpening registeredA
        icpBytesA = reEventBytes (inceptionEvidence openingA)
        viewA = inceptionDatum openingA
        lateStreamA = KelFixtures.stream [icpA, lateA]
    rxA <- over viewA [icpBytesA] earlyA
    expect (isLeft (jointRotationOverWriter 1 viewA [icpBytesA] (KelFixtures.stream [icpA, earlyA]))) "A: the early rotation is followable"
    expect (isRight (jointRotationOverWriter 1 viewA [icpBytesA] lateStreamA)) "A: the late rotation is not followable"
    claimedA <- claimRotation sc (const (pure ())) (regCheckpoint registeredA) viewA rxA "A: claim"
    expectServed sc "A: the claim is open" (claimedOutput claimedA) ServedAnchorsOnly
    toppedA <- topUp sc (claimedOutput claimedA) viewA "A: top-up of the claimed checkpoint"
    expectServed sc "A: the topped-up claim is open" toppedA ServedAnchorsOnly
    recordedA <- recordedAt (snd toppedA)
    case recordedA of
        CheckpointClaimedDatum _ claim -> expect (claim == claimedRecord claimedA) "A: the top-up changed the claim"
        _ -> fail "A: the topped-up checkpoint holds no claim"
    awaitWindow sc claimedA "A: window"
    suspendedA <- settleClaim sc claimedA{claimedOutput = toppedA} viewA "A: settlement"
    expectServed sc "A: the claim is settled" suspendedA ServedNothing
    (liftOfA, plannedA) <- planAfter lateStreamA [icpBytesA] (envOwner env) suspendedA
    liftedA <- advanceBy sc liftOfA "A: lift by the late receipts"
    tipA <- successorOf sc liftedA (rotationDatum plannedA) "A: lift by the late receipts"
    expectRotated suspendedA tipA (rotationDatum plannedA) "A: lift by the late receipts"
    expectServed sc "A: the suspension is lifted" tipA ServedWhole
    -- B: the second rotation is claimed from the inception, while a followable first rotation exists
    let keyB = 4
        icpB = inceptionOfKey keyB
        r1B = rotationOfKey keyB icpB 1 [] [25] (witnesses <> [25])
        earlyB = rotationOfKey keyB r1B 2 [24] [26] [20, 21, 22]
        lateB = rotationOfKey keyB r1B 2 [24] [26] [20, 21, 22, 23, 26]
        siblingB = rotationOfKey keyB r1B 2 [23] [26] [20, 21, 22, 24, 26]
    registeredB <- register sc (KelFixtures.stream [icpB, r1B, earlyB])
    let openingB = regOpening registeredB
        icpBytesB = reEventBytes (inceptionEvidence openingB)
        viewB = inceptionDatum openingB
    rxB <- over viewB [icpBytesB] earlyB
    claimedB <- claimRotation sc (const (pure ())) (regCheckpoint registeredB) viewB rxB "B: claim"
    expectServed sc "B: the claim is open" (claimedOutput claimedB) ServedAnchorsOnly
    awaitWindow sc claimedB "B: window"
    suspendedB <- settleClaim sc claimedB viewB "B: settlement"
    expectServed sc "B: the claim is settled" suspendedB ServedNothing
    toppedB <- topUp sc suspendedB viewB "B: top-up of the suspended checkpoint"
    expectServed sc "B: the topped-up suspension" toppedB ServedNothing
    recordedB <- recordedAt (snd toppedB)
    case recordedB of
        CheckpointSuspendedDatum _ rotation -> expect (rotation == RecordedRotation (scSn (claimedRecord claimedB)) (scDigest (claimedRecord claimedB))) "B: the top-up changed the recorded rotation"
        _ -> fail "B: the topped-up checkpoint is not suspended"
    -- the first rotation, with its receipts, is not the rotation the checkpoint was settled on
    (moveFirst, _) <- planAfter (KelFixtures.stream [icpB, r1B, lateB]) [icpBytesB] (envOwner env) toppedB
    end <- endAfter sc
    refuseSpend sc "B: lift by the first rotation" toppedB $ \params payer budgets ->
        Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer moveFirst Keep budgets
    -- a rotation of the same sequence number with another digest, fully receipted, is not it either
    (moveSibling, _) <- planAfter (KelFixtures.stream [icpB, siblingB]) [icpBytesB] (envOwner env) toppedB
    refuseAtChangePolicy sc "B: lift by a rotation of the same sequence number and another digest" $ \params payer budgets ->
        Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer moveSibling Keep budgets
    (moveLate, plannedB) <- planAfter (KelFixtures.stream [icpB, lateB]) [icpBytesB] (envOwner env) toppedB
    liftedB <- advanceBy sc moveLate "B: lift by the late receipts"
    tipB <- successorOf sc liftedB (rotationDatum plannedB) "B: lift by the late receipts"
    expectRotated toppedB tipB (rotationDatum plannedB) "B: lift by the late receipts"
    expectServed sc "B: the suspension is lifted" tipB ServedWhole
    dbg "J3: late receipts lifted both suspensions, the claimed and the suspended checkpoints keeping their records through a top-up"

-- ---------------------------------------------------------------------
-- J5
-- ---------------------------------------------------------------------

{- | On a registry of the earlier rule. The next keys are reused: the first rotation adds a witness, a rotation of the third sequence number
cuts it again, and both are signed by the key the inception committed to. The third is claimed from the inception and the first refutes the
claim as an earlier rotation. The very same rotation is claimed again from the first and its claim settles, which a rotation of the second
sequence number, earlier than the claimed one, no longer refutes.
-}
reusedKeysJourney :: Scene -> IO ()
reusedKeysJourney sc = do
    let env = sceneEnv sc
        key = 5
        icp = inceptionOfKey key
        r1 = rotationOfKey key icp 1 [] [25] (witnesses <> [25])
        r2 = rotationOfKey key r1 2 [] [] (witnesses <> [25])
        r3 = rotationOfKey key r1 3 [25] [] witnesses
        stream = KelFixtures.stream [icp, r1, r2]
    registered <- register sc stream
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
        view0 = inceptionDatum opening
    rx1 <- over view0 [icpBytes] r1
    let r1Bytes = aeEventBytes (rotationEvidence rx1)
        view1 = rotationDatum rx1
    rx3 <- over view1 [icpBytes, r1Bytes] r3
    let digest3 = blake2b_256 (aeEventBytes (rotationEvidence rx3))
    -- claim the third rotation from the inception
    claimed <- claimRotation sc (const (pure ())) (regCheckpoint registered) view0 rx3 "claim of the third rotation from the inception"
    expect (scSn (claimedRecord claimed) == 3 && scDigest (claimedRecord claimed) == digest3) "the claim does not record the third rotation"
    expectServed sc "J5: the claim is open" (claimedOutput claimed) ServedAnchorsOnly
    -- the first rotation, strictly earlier, refutes it
    (moveFirst, plannedFirst) <- planAfter stream [icpBytes] folderAddress (claimedOutput claimed)
    expect (rotationDatum plannedFirst == view1) "the earlier refutation does not plan the first rotation"
    refuted <- refuteEarlierBy sc moveFirst "refutation of the claim by the first rotation"
    expectRefuted sc (claimedOutput claimed) refuted (claimedRecord claimed) folderAddress True "refutation of the claim by the first rotation"
    tip1 <- successorOf sc refuted view1 "refutation of the claim by the first rotation"
    expectRotated (claimedOutput claimed) tip1 view1 "refutation of the claim by the first rotation"
    expectServed sc "J5: the claim is refuted by the earlier rotation" tip1 ServedWhole
    -- the same rotation is claimed again, from the first, and settles
    claimedAgain <- claimRotation sc (const (pure ())) tip1 view1 rx3 "claim of the third rotation from the first"
    expectServed sc "J5: the claim is open again" (claimedOutput claimedAgain) ServedAnchorsOnly
    awaitWindow sc claimedAgain "window of the second claim"
    suspended <- settleClaim sc claimedAgain view1 "settlement of the second claim"
    expectServed sc "J5: the second claim is settled" suspended ServedNothing
    after <- recordedAt (snd suspended)
    case after of
        CheckpointSuspendedDatum _ rotation -> expect (rotation == RecordedRotation 3 digest3) "the suspended checkpoint does not record the rotation first claimed"
        _ -> fail "the settled checkpoint is not suspended"
    (moveSecond, _) <- planAfter stream [icpBytes, r1Bytes] folderAddress suspended
    refuseEarlier sc "J5: earlier refutation of a settled claim by the second rotation" suspended moveSecond
    dbg ("J5: the earlier rotation refuted the claim, the claim of the reused keys settled; payee " <> show (envOwner env))

-- ---------------------------------------------------------------------
-- J6
-- ---------------------------------------------------------------------

{- | On a registry of the earlier rule. The earlier refutation is strict at the claimed sequence number and below the numbers above it, on
the protected scripts, and the ordinary advance by a rotation above it is refused too. A rotation of
the second sequence number is claimed from the inception. The claimed rotation itself, planned as the earlier refutation of its own claim, and a
rotation of the third sequence number, each with the joint receipts of the inception's roster, are accepted by the change policy and the other
scripts and refused by the checkpoint's own script alone, whose upper bound is strict. (The lower bound, a rotation of the checkpoint's own number, has
no transaction here: the planner refuses to write one, so the change policy's strict lower bound is observed in the ledger evaluation of the builders.) (A different rotation of the claimed number is refused by
the change policy, which holds an advance of the claimed number to the claimed digest; that refusal is not the bound observed here.)
-}
earlierAtClaimJourney :: Scene -> IO ()
earlierAtClaimJourney sc = do
    let key = 6
        icp = inceptionOfKey key
        claimedSecond = rotationOfKey key icp 2 [] [] witnesses
        above = rotationOfKey key claimedSecond 3 [] [] witnesses
    registered <- register sc (KelFixtures.stream [icp, claimedSecond])
    let opening = regOpening registered
        icpBytes = reEventBytes (inceptionEvidence opening)
        view0 = inceptionDatum opening
    rxClaimed <- over view0 [icpBytes] claimedSecond
    claimed <- claimRotation sc (const (pure ())) (regCheckpoint registered) view0 rxClaimed "claim of the second rotation from the inception"
    expect (scSn (claimedRecord claimed) == 2) "the claim does not record the second sequence number"
    (moveAtClaim, _) <- planAfter (KelFixtures.stream [icp, claimedSecond]) [icpBytes] folderAddress (claimedOutput claimed)
    refuseEarlier sc "earlier refutation by the claimed rotation itself" (claimedOutput claimed) moveAtClaim
    (moveAbove, _) <- planAfter (KelFixtures.stream [icp, above]) [icpBytes] folderAddress (claimedOutput claimed)
    refuseEarlier sc "earlier refutation by a rotation above the claimed sequence number" (claimedOutput claimed) moveAbove
    end <- endAfter sc
    refuseSpend sc "advance by a rotation above the claimed sequence number" (claimedOutput claimed) $ \params payer budgets ->
        Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer moveAbove Keep budgets
    dbg "J6: an earlier refutation at and above the claimed sequence number, and an advance above it, were refused by the checkpoint's script alone"

-- ---------------------------------------------------------------------
-- J7
-- ---------------------------------------------------------------------

{- | The controller is not stopped by claims it did not answer for. Three times over, a rotation is claimed as one the registry cannot follow,
and the controller's next rotation, numbered above, at and below the claimed one, answers the claim by the ordinary advance; the rotation
after it advances as on any checkpoint. A fourth claim is left past its window and settles, and then a rotation numbered below, at or above
it no longer moves the checkpoint.
-}
anyRotationRefutesJourney :: Scene -> IO ()
anyRotationRefutesJourney sc = do
    let env = sceneEnv sc
        key = 8
        icp = inceptionOfKey key
        -- the claimed rotation adds a witness, so it is another event than the controller's of the same number
        claimedAfter prior sn = rotationOfKey key prior sn [] [25] (witnesses <> [25])
        ownedAfter prior sn = rotationOfKey key prior sn [] [] witnesses
        -- more than every move of this journey pays from the pool
        pool = 10 * termsPremium (registryCheckpointTerms (envTerms env))
    registered <- registerWithPool sc pool (KelFixtures.stream [icp])
    let opening = regOpening registered
        start = Followed [icp] [reEventBytes (inceptionEvidence opening)] (inceptionDatum opening) (regCheckpoint registered) 0
        round_ at (name, claimedBy, ownedBy) = do
            let label step = "J7: a claim numbered " <> name <> " the controller's rotation: " <> step
                prior = last (followedLog at)
                sn = followedSn at
                owned = ownedAfter prior (sn + ownedBy)
            rx <- over (followedView at) (followedWriter at) (claimedAfter prior (sn + claimedBy))
            claimed <- claimRotation sc (const (pure ())) (followedCheckpoint at) (followedView at) rx (label "claim")
            expectServed sc (label "the claim is open") (claimedOutput claimed) ServedAnchorsOnly
            (refuted, after) <- advanceFollowed sc at (claimedOutput claimed) owned (sn + ownedBy) (label "the controller's advance")
            expectRefuted sc (claimedOutput claimed) refuted (claimedRecord claimed) folderAddress True (label "the controller's advance")
            expectRotated (claimedOutput claimed) (followedCheckpoint after) (followedView after) (label "the controller's advance")
            expectServed sc (label "refuted") (followedCheckpoint after) ServedWhole
            let next = ownedAfter owned (followedSn after + 1)
            (_, further) <- advanceFollowed sc after (followedCheckpoint after) next (followedSn after + 1) (label "the next advance")
            expectRotated (followedCheckpoint after) (followedCheckpoint further) (followedView further) (label "the next advance")
            pure further
    at <- foldM round_ start [("below", 1, 2), ("at", 2, 2), ("above", 2, 1)]
    let prior = last (followedLog at)
        sn = followedSn at
    rx <- over (followedView at) (followedWriter at) (claimedAfter prior (sn + 2))
    claimed <- claimRotation sc (const (pure ())) (followedCheckpoint at) (followedView at) rx "J7: the claim left unanswered"
    awaitWindow sc claimed "J7: window"
    suspended <- settleClaim sc claimed (followedView at) "J7: settlement"
    expectServed sc "J7: the claim is settled" suspended ServedNothing
    let moveBy made = fst <$> planAfter (KelFixtures.stream (followedLog at <> [made])) (followedWriter at) folderAddress suspended
    below <- moveBy (ownedAfter prior (sn + 1))
    level <- moveBy (ownedAfter prior (sn + 2))
    above <- moveBy (ownedAfter prior (sn + 3))
    end <- endAfter sc
    let advancing move params payer =
            Tx.advanceAttestedUntil (Just end) params (sceneDeployment sc) (sceneReferences sc) payer move Keep
    refuseSpend sc "J7: lift by a rotation numbered below the settled one" suspended (advancing below)
    refuseAtChangePolicy sc "J7: lift by another rotation of the settled number" (advancing level)
    refuseSpend sc "J7: lift by a rotation numbered above the settled one" suspended (advancing above)
    dbg "J7: a claim numbered below, at and above the controller's rotation was refuted by its advance; a settled one was not"

-- | A checkpoint as a journey follows it: the events of its log, those that wrote it, its keys, its output and its number.
data Followed = Followed
    { followedLog :: ![KelFixtures.Made]
    , followedWriter :: ![ByteString]
    , followedView :: !KeyStateView
    , followedCheckpoint :: !(TxIn, TxOut ConwayEra)
    , followedSn :: !Int
    }

-- | The ordinary advance of the output given by the next rotation of the log, which refutes an open claim on it.
advanceFollowed :: Scene -> Followed -> (TxIn, TxOut ConwayEra) -> KelFixtures.Made -> Int -> String -> IO (Submission, Followed)
advanceFollowed sc at spent made sn label = do
    let events = followedLog at <> [made]
    (move, planned) <- planAfter (KelFixtures.stream events) (followedWriter at) folderAddress spent
    submission <- advanceBy sc move label
    successor <- successorOf sc submission (rotationDatum planned) label
    pure
        ( submission
        , Followed events (followedWriter at <> [aeEventBytes (rotationEvidence planned)]) (rotationDatum planned) successor sn
        )

-- ---------------------------------------------------------------------
-- J4
-- ---------------------------------------------------------------------

{- | A claim does not shield duplicity: the rotation after the recorded one is claimed on the ACTIVE checkpoint of the conviction story, a
sibling of the claimed rotation is refused as evidence (it is no rival of the checkpoint's own sequence number), and the rival of the
recorded rotation convicts the claimed checkpoint, which returns the whole stake to the claimant in an output naming the spent checkpoint.
-}
convictDuringClaimJourney :: CheckpointEnv -> IO ()
convictDuringClaimJourney env = do
    fixture <- loadConvictStoryFixture
    references <- deployRegisterReferences env
    checkpointRef <- requireJust "the checkpoint reference is absent" (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <- requireJust "the enforcement reference was not deployed during setup" (envEnforcementReference env)
    configurationOut <- requireJust "the registry holds no configuration record" (envConfiguration env)
    claimRef <-
        deployReferenceScript
            env
            "claim policy reference deployment"
            (Tx.scriptOfProgram (artifactProgram (scriptsClaim (envRegistry env))))
    active <- prepareConvictActive env references checkpointRef advanceRef "CLAIMED" fixture
    registered <- newIORef []
    let scene =
            Scene
                { sceneEnv = env
                , sceneRegistered = registered
                , sceneStatus = Nothing
                , sceneHistory = Nothing
                , sceneCommands = Nothing
                , sceneCheckpoints = Nothing
                , sceneReferences =
                    Tx.AttestedReferences
                        { Tx.attestedCheckpointScript = checkpointRef
                        , Tx.attestedFactScript = mrFact advanceRef
                        , Tx.attestedConfiguration = Just configurationOut
                        , Tx.attestedChangeScript = mrChange advanceRef
                        , Tx.attestedClaimScript = Just claimRef
                        }
                }
        rotation = fsClaimedRotation fixture
        evidence =
            signedRotateEvidence env active rotation (rsRotationSigners rotation) (aeWitReceipts (rsUnsignedEvidence rotation))
        claimedRotation =
            RotationExport
                { rotationAid = ""
                , rotationDatum = rsCreated rotation
                , rotationEvidence = evidence
                , rotationOutgoingReceipts = []
                , rotationEventSignatures = aeCtrlSigs evidence
                }
        convictor = beneficiaryPkh storyConvictor
    claimed <- claimRotation scene (const (pure ())) (checkpointUtxo active) (checkpointDatum active) claimedRotation "claim of the rotation after the recorded one"
    let input = active{checkpointUtxo = claimedOutput claimed}
    -- the sibling of the claimed rotation is no rival of the sequence number the checkpoint holds
    siblingPlan <-
        prepareLiveEntitlement env input (fsClaimedSiblingEvidence fixture) convictor (commitmentNonce "claimed-sibling")
    rejectConvictEvidence env checkpointRef enforcementRef input convictor "Convict the sibling of the claimed rotation" siblingPlan
    -- the rival of the recorded rotation convicts, claim or no claim
    plan <-
        prepareLiveEntitlement env input (fsConflictEvidence fixture) convictor (commitmentNonce "claimed-conflict")
    convictTxId <- submitTwoPassConvict env "Convict a claimed checkpoint" checkpointRef enforcementRef input convictor plan
    assertConvictSettlement env "CLAIMED" input convictor convictTxId
    dbg "J4: the claimed checkpoint was convicted and the stake returned to the claimant"

{- | The devnet of the conviction story, on a registry of the protected generation (the joint change policy reads the outgoing receipts of
every rotation) with the journeys' claim window. The story's identifier has three witnesses and its rotations carry two receipts each, so the
fault bound of this registry is none: the joint policy asks two of three, where a bound of one asks three.
-}
convictionDevnet :: (CheckpointEnv -> IO ()) -> IO ()
convictionDevnet =
    stagedCheckpointDevnetWith
        checkpointJourneyTerms
            { registryMaxEquivocators = Just 0
            , registryCheckpointTerms = (registryCheckpointTerms checkpointJourneyTerms){termsClaim = journeyClaimTerms}
            }
