{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryStatusSpec
Description : @ckeri status@ and @ckeri checkpoint@ answer one status of an identifier

The statuses are those of the Lean model @CardanoKeri.ReaderStatus@. Both commands are
run through the production parser and dispatcher over the transactions the builders
wrote on a test chain: registrations are booked and folded by the installed builders
and Singular's fold. The convicted checkpoint, the booked termination and the
terminating fold are built by the test; no script runs on them, so these rows show
how the commands read such outputs, not that the chain makes them. The connected
journey on a local chain shows that.
-}
module Cardano.KERI.Deployment.RegistryStatusSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), checkpointDatumFromData, checkpointDatumToData)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity (..), releaseClaimTerms)
import Cardano.KERI.Deployment.KEL (StreamEvent (..), parseInceptionExport, streamEvents)
import Cardano.KERI.Deployment.RecordedHistory
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Read (renderReadback)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..))
import Cardano.KERI.Deployment.Registry.Pending (pendingBookings)
import Cardano.KERI.Deployment.Registry.Readback (readCheckpoint)
import Cardano.KERI.Deployment.Registry.SessionReads (spelledOutput)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), activeTokenName, applicationAddress, applicationPolicyId, statePolicyId, terminationApprovalName)
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), loadTestBlueprint, noFaults, testTerms, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (resolverOf, runWith, stub)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (namesNothingOfTheProgram, quoted)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Scripts.Data (Datum (NoDatum))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Builder (byteStringHex, toLazyByteString)
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.Evidence (Evidenced (..), NoWitness, SessionId (..))
import Singular.Registry.LedgerProvider (Asset, HistoricalTransaction (..), HistoryFailure (..), OutputQuery (..), ReadFailure (..), Session (..), WithheldText (..))
import Singular.Registry.NetworkTime (NetworkTimeFailure (..))
import Singular.Registry.ProviderAddress (providerAddress)
import Singular.Registry.StateToken (renderStateToken)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (Change (..), genesisRedeemer)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- * The chain

-- | An attested registry in which the first identifier is booked and folded and the second is booked and waits.
data Scene = Scene
    { scWorld :: World
    , scFolded :: ByteString
    , scWaiting :: ByteString
    , scFoldedRequest :: TxIn
    }

scene :: IO Scene
scene = newAttestedWorld 1_000 >>= sceneOver

-- | The same identifiers over a registry whose claim window is forty seconds, as the journeys' registry has, not the release's seven days.
sceneWithShortWindow :: IO Scene
sceneWithShortWindow = do
    blueprint <- loadTestBlueprint
    let checkpoint = registryCheckpointTerms testTerms
        terms = testTerms{registryCheckpointTerms = checkpoint{termsClaim = releaseClaimTerms{claimWindowMilliseconds = 40_000}}}
    newWorldWith terms blueprint 1_000 >>= sceneOver

sceneOver :: World -> IO Scene
sceneOver world = do
    first' <- loadExport "kli-export-single.cesr"
    second' <- loadExport "kli-export-2-of-5.cesr"
    (request, _) <- bookDirectly world first'
    _ <- bookDirectly world second'
    _ <- foldedOrFail world request
    pure (Scene world (keyOf first') (keyOf second') request)

-- | What a provider shows: the live outputs and the accepted transactions.
data View = View
    { viewOutputs :: Map TxIn (TxOut ConwayEra)
    , viewHistory :: [ConwayTx]
    }

viewOf :: World -> IO View
viewOf world = View . chainOutputs <$> readIORef (worldChain world) <*> accepted world

sessionFor :: World -> View -> IO (Session NoWitness IO)
sessionFor world (View live history) = do
    chain <- readIORef (worldChain world)
    sessionOf (runtimeOf noFaults world) chain{chainOutputs = live} history

-- | The same session, with the history of the state token served without the transactions not kept.
hiding :: World -> (ConwayTx -> Bool) -> Session NoWitness IO -> IO (Session NoWitness IO)
hiding world keep session = do
    history <- accepted world
    pure session{tokenPath = tokenPath (recordedSession (kept history))}
  where
    kept history =
        [ step
        | step <- recordedSteps (Map.fromList (walletOutputs <> folderOutputs)) history
        , historicalId step `elem` map txIdTx (filter keep history)
        ]

stateAsset :: World -> Asset
stateAsset world =
    ( PolicyID (ScriptHash (fromJust (hashFromBytes (registryStatePolicy (registryOf world)))))
    , AssetName (SBS.toShort (registryName (registryOf world)))
    )

activeAsset :: World -> ByteString -> Asset
activeAsset world key =
    ( fst (stateAsset world)
    , AssetName (SBS.toShort (activeTokenName (registryOf world) key))
    )

-- | The one output holding the active token of a key.
holdingOf :: World -> ByteString -> IO (TxIn, TxOut ConwayEra)
holdingOf world key =
    checkpointHolding world key >>= \case
        [one] -> pure one
        other -> fail ("not one holding: " <> show (length other))

liveFactsOf :: TxOut ConwayEra -> IO CheckpointDatumV2
liveFactsOf out = case inlineDatumOf out >>= checkpointDatumFromData of
    Just (V2 facts@CheckpointLive{}) -> pure facts
    other -> fail ("not a live checkpoint: " <> show other)

-- | A view with one output replaced.
replacing :: TxIn -> TxOut ConwayEra -> View -> View
replacing ref out view = view{viewOutputs = Map.insert ref out (viewOutputs view)}

-- * The commands

-- | What both commands say of an identifier over a session: they must say the same. Every answer they print has a line that begins @checkpoint@.
asked :: World -> Session NoWitness IO -> ByteString -> IO (ExitCode, [String], String)
asked = askedWith []

-- | 'asked' with further arguments of the two commands.
askedWith :: [String] -> World -> Session NoWitness IO -> ByteString -> IO (ExitCode, [String], String)
askedWith further world session key = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let deployed = worldDeployed world
        identity = deployedIdentity deployed
        token = either error id (registryToken identity)
        args =
            ["--aid", B8.unpack key, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprint, "--state-token", T.unpack (renderStateToken token)]
    answers <- forM ["status", "checkpoint"] $ \command -> do
        (code, out, err) <- runWith (stub session) (resolverOf token identity (deployedRecord deployed)) (command : args <> further)
        pure (code, lines out, err)
    case answers of
        [status@(_, printed, _), checkpoint] -> do
            checkpoint `shouldBe` status
            (printed, null printed || any ("checkpoint" `isPrefixOf`) printed) `shouldBe` (printed, True)
            pure status
        _ -> fail "two commands were run"

-- | The lines about the requests that wait, which follow every answer, taken apart from the rest.
apart :: [String] -> ([String], [String])
apart = break ("pending-request" `isPrefixOf`)

headerOf :: ByteString -> [String]
headerOf key = ["source: http://provider.invalid", "identifier: " <> B8.unpack key]

noneLine :: String
noneLine = "checkpoint: none (no output holds the active token of this identifier)"

hexOf :: ByteString -> String
hexOf = B8.unpack . BSL.toStrict . toLazyByteString . byteStringHex

genesisOf :: World -> View -> String
genesisOf world view = case filter (touchesToken (stateAsset world)) (viewHistory view) of
    genesis : _ -> T.unpack (renderTransactionId (txIdTx genesis))
    [] -> error "no transaction touches the state token"

proofLine :: String -> String -> TxIn -> ByteString -> String
proofLine folds genesis output root =
    "proof: " <> folds <> " from " <> genesis <> " to " <> renderTxIn output <> ", root " <> hexOf root

-- | An answer of @unavailable@ because what was read contradicts itself: status 18, no status word but @unavailable@, the checkpoint not determined and the case's own reason said twice.
contradiction :: ByteString -> String -> (ExitCode, [String], String) -> IO ()
contradiction key said (code, printed, _) = do
    code `shouldBe` ExitFailure 18
    fst (apart printed) `shouldBe` headerOf key <> ["status: read-unavailable", "checkpoint: not determined (" <> said <> ")", "reason: " <> said]

-- | An answer of @unavailable@ because the history was not had whole: status 17, the absent checkpoint said as before.
notWhole :: ByteString -> String -> (ExitCode, [String], String) -> IO ()
notWhole key said (code, printed, _) = do
    code `shouldBe` ExitFailure 17
    fst (apart printed) `shouldBe` headerOf key <> [noneLine, "status: read-unavailable", "reason: " <> said]

-- | Why a history is not had whole, as the reason says it.
stopSaid :: String -> String
stopSaid why = "the registry's history is not had whole (" <> why <> ")"

notAHolder, twoHolders, activeWithoutHolder :: String
notAHolder = "the output that holds the identifier's token is neither its checkpoint nor the request of its termination"
twoHolders = "more than one output holds the active token"
activeWithoutHolder = "the registry's history holds this identifier active, and the provider shows no output with its token; a fold may have landed between the two reads; ask again"

-- | 2027-01-01T00:00:00Z in POSIX milliseconds.
newYear :: Integer
newYear = 1_798_761_600_000

-- | A claim that records the wallet's address, against rotation 1, holding a stake of five ada, opened at the time given.
claimOpenedAt :: Integer -> SuspensionClaim
claimOpenedAt opened = SuspensionClaim (serialiseAddr walletAddress) 1 (BS.replicate 32 0x22) opened 5_000_000

{- | The two recorded forms over the facts of a live checkpoint: the status of each, and the lines that follow it. The claim
opened at the new year of 2027 under the release's window of seven days.
-}
recordedForms :: [(String, CheckpointDatumV2 -> RecordedDatum, [String])]
recordedForms =
    [
        ( "checkpoint-claimed"
        , (`CheckpointClaimedDatum` claimOpenedAt newYear)
        ,
            [ "keys: do not rely on them; a rotation to sequence number 1 is claimed and the claim is open"
            , "claimant: " <> renderAddress walletAddress
            , "claim-stake: 5000000"
            , "settle-from: 2027-01-08T00:00:00Z"
            ]
        )
    ,
        ( "checkpoint-suspended"
        , \facts -> CheckpointSuspendedDatum facts (RecordedRotation 1 (BS.replicate 32 0x22))
        , ["keys: do not rely on them, nor on content this checkpoint anchors; the claimed rotation to sequence number 1 has settled"]
        )
    ]

-- | The same world, over a registry record that gives no claim window.
withoutClaimWindow :: World -> World
withoutClaimWindow world =
    let deployed = worldDeployed world
     in world{worldDeployed = deployed{deployedIdentity = (deployedIdentity deployed){riClaimTerms = Nothing}}}

{- | Both commands over the folded identifier's checkpoint recorded in another form, with the lines the stored checkpoint
alone prints.
-}
recordedAs :: (CheckpointDatumV2 -> RecordedDatum) -> (World -> World) -> IO ((ExitCode, [String], String), [String])
recordedAs = recordedOver scene

-- | 'recordedAs' over the registry of the scene given.
recordedOver :: IO Scene -> (CheckpointDatumV2 -> RecordedDatum) -> (World -> World) -> IO ((ExitCode, [String], String), [String])
recordedOver deployed recorded changed = do
    Scene{scWorld = world, scFolded = key} <- deployed
    view <- viewOf world
    (ref, out) <- holdingOf world key
    facts <- liveFactsOf out
    session <- sessionFor world (replacing ref (out & datumTxOutL .~ mkInlineDatum (recordedDatumToData (recorded facts))) view)
    deployment <- deploymentOf world
    readback <- readCheckpoint deployment session key >>= either (fail . show) pure
    let address = fromJust (providerAddress "http://provider.invalid")
        today = renderReadback (riMaxEquivocators (deployedIdentity (worldDeployed world))) address (TE.decodeUtf8 key) readback
    answer <- asked (changed world) session key
    pure (answer, today)

-- | What a read that fails ends a command with.
data Answered = NotReached | NotHad | Contradicts

-- | Every way an output read can fail, how a command ends on it, and the words of its reason where it prints one.
readFailures :: TxIn -> [(ReadFailure, Answered, String)]
readFailures ref =
    [ (ReleasedSession (SessionId "released"), NotReached, "")
    , (ProviderUnavailable (WithheldText "s3cret"), NotReached, "")
    , (BackendReadFailure "down", NotReached, "")
    , (MissingOutput ref, NotHad, "the provider shows no output " <> renderTxIn ref)
    , (NetworkTimeRefusal (UnknownTimeNetwork 42), NotHad, "the network time was refused: no time data is held for network magic 42")
    , (ConflictingOutput ref, Contradicts, "the provider shows conflicting outputs for " <> renderTxIn ref)
    ]

-- | Every way the walk of the state token's history can fail, and how a command ends on it.
historyFailures :: TxIn -> [(HistoryFailure, Answered, String)]
historyFailures ref@(TxIn tx _) =
    [(HistoryReadFailure failure, ending, said) | (failure, ending, said) <- readFailures ref]
        <> [(HistoryTransactionUnavailable tx, NotHad, "the provider does not supply the transaction " <> named)]
        <> [ (HistoryWalkRefused "no answer", NotHad, "the walk of the token's history was refused; " <> quoted "no answer")
           , (HistoryMaterialMismatch tx "created outputs disagree with transaction CBOR", Contradicts, "what was given for the transaction " <> named <> " does not match it; " <> quoted "created outputs disagree with transaction CBOR")
           ]
  where
    named = T.unpack (renderTransactionId tx)

-- | What the provider's library hands over when its walk of a token stops: its own refusal, as it shows it.
refusedByTheWalk :: String
refusedByTheWalk = "the walk is refused: StartWithoutToken (TxInput {inputTxId = TxId \"\\SOH\\STX\", inputIndex = 0})"

-- | What its reader hands over of an answer whose body is not the one asked, as it shows it.
refusedOfAWrongBody :: String
refusedOfAWrongBody = "EntryNotAsked OperationTransactions 0"

-- | What its decoder hands over of a transaction it cannot read, as it shows it.
refusedByTheDecoder :: String
refusedByTheDecoder = "DecoderErrorDeserialiseFailure \"ConwayTx\" (DeserialiseFailure 0 \"expected list len or indef\")"

{- | An answer over a read that failed: 12 with nothing printed where the provider was not read, 17 where what was asked is not had, 18 where what was
read contradicts itself. A reason that is printed says the failure in words and holds no name of the program.
-}
ends :: String -> String -> Answered -> (ExitCode, [String], String) -> IO ()
ends failure said ending (code, printed, _) =
    namesNothingOfTheProgram printed >> case ending of
        NotReached -> (failure, code, printed) `shouldBe` (failure, ExitFailure 12, [])
        NotHad -> do
            (failure, code) `shouldBe` (failure, ExitFailure 17)
            printed `shouldSatisfy` elem "status: read-unavailable"
            printed `shouldSatisfy` any (\line -> "reason: " `isPrefixOf` line && said `isInfixOf` line)
        Contradicts -> do
            (failure, code) `shouldBe` (failure, ExitFailure 18)
            printed `shouldSatisfy` elem "status: read-unavailable"
            printed `shouldSatisfy` any (\line -> "reason: " `isPrefixOf` line && said `isInfixOf` line)

-- * The outputs and transactions the cases build

deploymentOf :: World -> IO RegistryDeployment
deploymentOf world = do
    let deployed = worldDeployed world
    either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))

-- | The holding, convicted: its datum is the pending termination of the key.
convictedOutput :: ByteString -> TxOut ConwayEra -> IO (TxOut ConwayEra, Integer)
convictedOutput key out = do
    facts <- liveFactsOf out
    case facts of
        CheckpointLive{lvSn, lvEpoch} -> pure (out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (CheckpointConvicted key lvSn lvEpoch))), lvSn)
        other -> fail ("not a live checkpoint: " <> show other)

-- | The holding as the booked termination holds it, with the approval the given registry names.
terminationRequestOutput :: World -> RegistryIdentity -> ByteString -> TxOut ConwayEra -> IO (TxOut ConwayEra)
terminationRequestOutput world approving key out = do
    deployment <- deploymentOf world
    let MaryValue coin _ = out ^. valueTxOutL
        single policy name = Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) 1)
        tokens =
            MultiAsset $
                single (statePolicyId deployment) (activeTokenName (registryOf world) key)
                    <> single (applicationPolicyId deployment) (terminationApprovalName approving key)
    pure (out & addrTxOutL .~ applicationAddress deployment & valueTxOutL .~ MaryValue coin tokens & datumTxOutL .~ NoDatum)

-- | The view after the terminating fold of a key, built by the test: the holder is spent and the state carries the root with the key terminal.
ended :: World -> ByteString -> TxIn -> View -> IO (View, TxIn, ByteString)
ended world key request view = do
    Just (stateIn, stateOut) <- stateOutputOf world
    (held, _) <- holdingOf world key
    let identity = deployedIdentity (worldDeployed world)
        root = registryRootOf [] [key]
        ending = terminatingFold (txInOfReference (riSeed identity)) (rlApplicationPolicy (riRelease identity)) (stateIn, stateOut) request key root
        endingState = TxIn (txIdTx ending) (TxIx 0)
    endedOutput <- case toList (ending ^. bodyTxL . outputsTxBodyL) of
        [one] -> pure one
        other -> fail ("not one output of the ending fold: " <> show (length other))
    pure
        ( View
            (Map.insert endingState endedOutput (Map.delete stateIn (Map.delete held (viewOutputs view))))
            (viewHistory view <> [ending])
        , endingState
        , root
        )

-- | The session, with every read of it written down.
writingDown :: IORef [String] -> Session NoWitness IO -> Session NoWitness IO
writingDown reads' session =
    session
        { outputs = \query -> note ("outputs " <> show query) >> outputs session query
        , tokenPath = \asset from -> note ("tokenPath " <> show asset) >> tokenPath session asset from
        , transactions = \ids -> note ("transactions " <> show ids) >> transactions session ids
        , inclusion = \ids -> note ("inclusion " <> show ids) >> inclusion session ids
        , tipObservation = note "tip" >> tipObservation session
        }
  where
    note said = modifyIORef' reads' (said :)

-- | A joint-witness registry in which the identifier of the handover export is booked and folded, with that export.
data Joint = Joint
    { jointWorld :: World
    , jointExport :: ByteString
    , jointKey :: ByteString
    , jointRequest :: TxIn
    }

joint :: IO Joint
joint = do
    world <- newJointWorld 1 1_000
    bytes <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr" >>= BS.readFile
    opening <- either fail pure (parseInceptionExport bytes)
    (request, _) <- bookDirectly world opening
    _ <- foldedOrFail world request
    pure (Joint world bytes (keyOf opening) request)

-- | The joint handover with the signed export cut after the inception, where the checkpoint stands until it is advanced.
throughInception :: Joint -> IO Joint
throughInception whole@Joint{jointExport = bytes} = do
    events <- either fail pure (streamEvents bytes)
    later <- case events of
        _ : second' : _ -> pure second'
        _ -> fail "the export has no second event"
    pure whole{jointExport = fst (BS.breakSubstring (streamRaw later) bytes)}

-- | Both commands with the export offered as qualification, over a view.
offered :: Joint -> View -> ByteString -> IO (ExitCode, [String], String)
offered = offeredOver pure

-- | 'offered' over the session of the view as changed.
offeredOver :: (Session NoWitness IO -> IO (Session NoWitness IO)) -> Joint -> View -> ByteString -> IO (ExitCode, [String], String)
offeredOver change Joint{jointWorld = world, jointExport = bytes} view key =
    withSystemTempDirectory "offered" $ \dir -> do
        let path = dir </> "offered.cesr"
        BS.writeFile path bytes
        session <- sessionFor world view >>= change
        askedWith ["--qualified-export", path] world session key

-- | Nothing but an active identifier is verified.
unqualified :: Joint -> View -> ByteString -> String -> ExitCode -> IO ()
unqualified j view key word expected = do
    (code, printed, _) <- offered j view key
    code `shouldBe` expected
    printed `shouldSatisfy` elem ("status: " <> word)
    printed `shouldSatisfy` elem ("qualified-prefix: not verified: the status of this identifier is " <> word)
    printed `shouldSatisfy` (not . any ("qualified-prefix: verified" `isInfixOf`))

spec :: Spec
spec = describe "#239 one status for an identifier" $ do
    describe "checkpoint-live" $ do
        it "says checkpoint-live third and keeps every other line of a live checkpoint" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            session <- sessionFor world view
            deployment <- deploymentOf world
            readback <- readCheckpoint deployment session key >>= either (fail . show) pure
            let address = fromJust (providerAddress "http://provider.invalid")
                today = renderReadback (riMaxEquivocators (deployedIdentity (worldDeployed world))) address (TE.decodeUtf8 key) readback
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed) `shouldBe` take 2 today <> ["status: checkpoint-live"] <> drop 2 today
        it "reads for a live checkpoint what the lookup of the checkpoint and of the waiting requests read, and nothing more" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            session <- viewOf world >>= sessionFor world
            deployment <- deploymentOf world
            written <- newIORef []
            let watched = writingDown written session
            _ <- readCheckpoint deployment watched key
            _ <- pendingBookings watched deployment key
            expected <- atomicModifyIORef' written (\said -> ([], reverse said))
            (code, _, _) <- asked world watched key
            code `shouldBe` ExitSuccess
            got <- reverse <$> readIORef written
            expected `shouldSatisfy` (not . null)
            -- once for each of the two commands
            got `shouldBe` expected <> expected
        it "is not moved by another registry's token of the same identifier" $ do
            Scene{scWorld = world, scFolded = key, scWaiting = waiting} <- scene
            view <- viewOf world
            (TxIn made _, out) <- holdingOf world key
            other <- case hashFromBytes (BS.replicate 28 0x33) of
                Just hash -> pure (PolicyID (ScriptHash hash))
                Nothing -> fail "not a policy"
            let MaryValue coin _ = out ^. valueTxOutL
                stranger identifier = out & valueTxOutL .~ MaryValue coin (MultiAsset (Map.singleton other (Map.singleton (snd (activeAsset world identifier)) 1)))
                crowded = replacing (TxIn made (TxIx 8)) (stranger key) (replacing (TxIn made (TxIx 9)) (stranger waiting) view)
            forM_ [key, waiting] $ \identifier -> do
                alone <- sessionFor world view >>= \session -> asked world session identifier
                beside <- sessionFor world crowded >>= \session -> asked world session identifier
                beside `shouldBe` alone

        it "is still checkpoint-live when its checkpoint holds another token of the registry beside its own, with the token line not linked" $ do
            Scene{scWorld = world, scFolded = key, scWaiting = waiting} <- scene
            view <- viewOf world
            (ref, out) <- holdingOf world key
            let MaryValue coin (MultiAsset held) = out ^. valueTxOutL
                (policy, _) = activeAsset world key
                second = Map.singleton (snd (activeAsset world waiting)) 1
                both = out & valueTxOutL .~ MaryValue coin (MultiAsset (Map.insertWith Map.union policy second held))
            (code, printed, _) <- sessionFor world (replacing ref both view) >>= \session -> asked world session key
            code `shouldBe` ExitSuccess
            printed `shouldSatisfy` elem "status: checkpoint-live"
            printed `shouldSatisfy` any ("checkpoint-token: not linked (" `isPrefixOf`)

    describe "checkpoint-convicted" $ do
        it "names the convicted checkpoint and its sequence number" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (ref, out) <- holdingOf world key
            (convicted, sn) <- convictedOutput key out
            session <- sessionFor world (replacing ref convicted view)
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key
                    <> [ "status: checkpoint-convicted"
                       , "checkpoint-output: " <> renderTxIn ref
                       , "holder: convicted checkpoint " <> renderTxIn ref
                       , "sequence-number: " <> show sn
                       ]
        it "names the termination request once the termination is booked" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (ref@(TxIn made _), out) <- holdingOf world key
            request <- terminationRequestOutput world (registryOf world) key out
            let requestRef = TxIn made (TxIx 7)
            session <- sessionFor world view{viewOutputs = Map.insert requestRef request (Map.delete ref (viewOutputs view))}
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key
                    <> [ "checkpoint: none (the booked termination holds its token)"
                       , "status: checkpoint-convicted"
                       , "holder: termination request " <> renderTxIn requestRef
                       ]

    describe "no holder: the registry's history answers" $ do
        it "says key-terminal, with the proof, for a key the history terminates" $ do
            Scene{scWorld = world, scFolded = key, scFoldedRequest = request} <- scene
            (view, endingState, root) <- viewOf world >>= ended world key request
            session <- sessionFor world view
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key <> [noneLine, "status: key-terminal", proofLine "2 folds" (genesisOf world view) endingState root]
        it "says never-registered, with the proof, for a key no fold names, and lists its booking that waits" $ do
            Scene{scWorld = world, scFolded = key, scWaiting = waiting} <- scene
            view <- viewOf world
            Just (stateRef, _) <- stateOutputOf world
            session <- sessionFor world view
            (code, printed, _) <- asked world session waiting
            code `shouldBe` ExitSuccess
            let (answer, waits) = apart printed
            answer `shouldBe` headerOf waiting <> [noneLine, "status: never-registered", proofLine "1 fold" (genesisOf world view) stateRef (registryRootOf [key] [])]
            map (takeWhile (/= ' ')) waits `shouldBe` ["pending-request:"]
        it "says never-registered for a registry that has folded nothing" $ do
            world <- newAttestedWorld 1_000
            other <- loadExport "kli-export-single.cesr"
            view <- viewOf world
            Just (stateRef, _) <- stateOutputOf world
            session <- sessionFor world view
            (code, printed, _) <- asked world session (keyOf other)
            code `shouldBe` ExitSuccess
            fst (apart printed) `shouldBe` headerOf (keyOf other) <> [noneLine, "status: never-registered", proofLine "0 folds" (genesisOf world view) stateRef (registryRootOf [] [])]

    describe "read-unavailable: the history is not had whole" $ do
        it "does not say never-registered of a registered key when the provider hides its output and the fold that registered it" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (held, _) <- holdingOf world key
            fold <- last <$> accepted world
            session <- sessionFor world view{viewOutputs = Map.delete held (viewOutputs view)} >>= hiding world (/= fold)
            asked world session key >>= notWhole key (stopSaid "it does not hold the output that holds the state now")
        it "does not answer from a history that misses a fold before the last" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            second' <- loadExport "kli-export-2-of-5.cesr"
            earlier <- last <$> accepted world
            (again, _) <- bookDirectly world second'
            _ <- foldedOrFail world again
            absent <- loadExport "spelling-export-i21.cesr"
            session <- viewOf world >>= sessionFor world >>= hiding world (/= earlier)
            [waiting] `shouldNotContain` [keyOf absent]
            asked world session (keyOf absent) >>= notWhole (keyOf absent) (stopSaid "one of its transactions does not follow from the states before it")
        it "does not say a history ended early when it holds every fold and not the output that holds the state now" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            view <- viewOf world
            Just (held@(TxIn made _), stateOut) <- stateOutputOf world
            let elsewhere = view{viewOutputs = Map.insert (TxIn made (TxIx 6)) stateOut (Map.delete held (viewOutputs view))}
            session <- sessionFor world elsewhere
            asked world session waiting >>= notWhole waiting (stopSaid "it does not hold the output that holds the state now")
        it "does not decide from a provider that shows no output with the state token" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            session <- viewOf world >>= sessionFor world
            let stateless =
                    session
                        { outputs = \case
                            HoldingAsset asset | asset == stateAsset world -> pure (Right (Evidenced [] Nothing))
                            query -> outputs session query
                        }
            asked world stateless waiting >>= notWhole waiting "the provider shows no output with the registry's state token"
        it "does not say that no output holds the token when the read of its holders is not answered or is refused" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            session <- viewOf world >>= sessionFor world
            (ref, _) <- holdingOf world key
            let failing failure =
                    session
                        { outputs = \case
                            HoldingAsset asset
                                | asset == activeAsset world key -> pure (Left failure)
                                | asset == stateAsset world -> fail "the registry's state was read"
                            query -> outputs session query
                        }
            -- not answered: the provider was not read, as before
            (unread, silent, _) <- asked world (failing (BackendReadFailure "down")) key
            (unread, silent) `shouldBe` (ExitFailure 12, [])
            -- refused: nothing is decided, and nothing says there is no checkpoint
            let refusal = MissingOutput ref
                said = "the provider refused the read of the identifier's token: the provider shows no output " <> renderTxIn ref
            (code, printed, _) <- asked world (failing refusal) key
            code `shouldBe` ExitFailure 17
            fst (apart printed) `shouldBe` headerOf key <> ["status: read-unavailable", "checkpoint: not determined (" <> said <> ")", "reason: " <> said]

    describe "read-unavailable: what was read contradicts itself" $ do
        it "does not say never-registered of a key the whole history holds active, when the provider shows no holder" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (held, _) <- holdingOf world key
            session <- sessionFor world view{viewOutputs = Map.delete held (viewOutputs view)}
            asked world session key >>= contradiction key activeWithoutHolder
        it "refuses a history that does not chain to the recorded root" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            view <- viewOf world
            fold <- last <$> accepted world
            let altered = withFoldRedeemer (map (\change -> change{changeKey = BS.replicate 44 0x41})) fold
            session <- sessionFor world view{viewHistory = map (\tx -> if tx == fold then altered else tx) (viewHistory view)}
            asked world session waiting >>= contradiction waiting "the registry's history contradicts its state (the root rebuilt from it is not the root it records)"
        forM_ [("no redeemer to its mint", Nothing), ("a redeemer to its mint that is no genesis", Just (PLC.I 5))] $ \(what, redeemer) ->
            it ("says no more than that a transaction cannot be read, when the only one, which creates the registry, gives " <> what) $ do
                world <- newAttestedWorld 1_000
                other <- loadExport "kli-export-single.cesr"
                view <- viewOf world
                session <- sessionFor world view{viewHistory = map (withMintRedeemer redeemer) (viewHistory view)}
                asked world session (keyOf other) >>= contradiction (keyOf other) "the registry's history contradicts its state (one of its transactions cannot be read as one of this registry)"
        it "says a transaction does not fit the registry when the one that creates it does not spend the seed it names" $ do
            world <- newAttestedWorld 1_000
            other <- loadExport "kli-export-single.cesr"
            view <- viewOf world
            Just (TxIn made _, _) <- stateOutputOf world
            let unspent = genesisRedeemer (TxIn made (TxIx 9)) (BS.replicate 28 0x2b)
            session <- sessionFor world view{viewHistory = map (withMintRedeemer (Just unspent)) (viewHistory view)}
            asked world session (keyOf other) >>= contradiction (keyOf other) "the registry's history contradicts its state (one of its transactions does not fit this registry)"
        it "refuses two outputs with the state token" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            view <- viewOf world
            Just (TxIn made _, stateOut) <- stateOutputOf world
            session <- sessionFor world (replacing (TxIn made (TxIx 6)) stateOut view)
            asked world session waiting >>= contradiction waiting "the registry's state is not one output that carries a root"
        it "refuses two holders of the identifier's token" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (TxIn made _, out) <- holdingOf world key
            session <- sessionFor world (replacing (TxIn made (TxIx 7)) out view)
            asked world session key >>= contradiction key twoHolders
        let strange =
                [ ("a datum of nothing this reader knows", \_ _ out -> pure (out & datumTxOutL .~ mkInlineDatum (PLC.I 5)))
                , ("the pending termination of another identifier", \_ _ out -> pure (out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (CheckpointConvicted "another" 0 0)))))
                ,
                    ( "the live datum of another identifier"
                    , \_ _ out ->
                        liveFactsOf out >>= \case
                            facts@CheckpointLive{} -> pure (out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 facts{lvAid = "another"})))
                            other -> fail ("not a live checkpoint: " <> show other)
                    )
                , ("its datum at a wallet's address", \_ _ out -> pure (out & addrTxOutL .~ walletAddress))
                ,
                    ( "no token of the registry's state policy"
                    , \_ _ out -> do
                        let MaryValue coin _ = out ^. valueTxOutL
                        pure (out & valueTxOutL .~ MaryValue coin mempty)
                    )
                ,
                    ( "the termination approval of another registry beside the token"
                    , \world key -> terminationRequestOutput world (RegistryIdentity (registryStatePolicy (registryOf world)) "another registry") key
                    )
                ]
        forM_ strange $ \(what, change) ->
            it ("refuses a holder that is none of the three forms: " <> what) $ do
                Scene{scWorld = world, scFolded = key} <- scene
                view <- viewOf world
                (ref, out) <- holdingOf world key
                shown <- change world key out
                session <- sessionFor world (replacing ref shown view)
                -- the provider answers the read of the token with that output whatever it holds
                let answering =
                        session
                            { outputs = \case
                                HoldingAsset asset | asset == activeAsset world key -> pure (Right (Evidenced [(ref, shown)] Nothing))
                                query -> outputs session query
                            }
                asked world answering key >>= contradiction key notAHolder

    describe "read-unavailable: the provider was not reached" $
        it "prints nothing and ends with 12 when the history of a missing identifier cannot be reached" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            session <- viewOf world >>= sessionFor world
            let unreached = session{tokenPath = \_ _ -> pure (Left (HistoryReadFailure (ProviderUnavailable (WithheldText "s3cret"))))}
            (code, printed, err) <- asked world unreached waiting
            (code, printed) `shouldBe` (ExitFailure 12, [])
            err `shouldSatisfy` ("could not be read from the provider" `isInfixOf`)

    describe "each way a read of the provider fails ends with its own exit status" $ do
        it "when it is the read of the identifier's token" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            session <- viewOf world >>= sessionFor world
            (ref, _) <- holdingOf world key
            forM_ (readFailures ref) $ \(failure, ending, said) -> do
                let failing =
                        session
                            { outputs = \case
                                HoldingAsset asset | asset == activeAsset world key -> pure (Left failure)
                                query -> outputs session query
                            }
                asked world failing key >>= ends (show failure) said ending
        it "when it is the read of the registry's state" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            session <- viewOf world >>= sessionFor world
            Just (ref, _) <- stateOutputOf world
            forM_ (readFailures ref) $ \(failure, ending, said) -> do
                let failing =
                        session
                            { outputs = \case
                                HoldingAsset asset | asset == stateAsset world -> pure (Left failure)
                                query -> outputs session query
                            }
                asked world failing waiting >>= ends (show failure) said ending
        it "when it is the walk of the state token's history" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            session <- viewOf world >>= sessionFor world
            Just (ref, _) <- stateOutputOf world
            forM_ (historyFailures ref) $ \(failure, ending, said) ->
                asked world session{tokenPath = \_ _ -> pure (Left failure)} waiting >>= ends (show failure) said ending

        forM_
            [ ("the refusal of its walk, as it shows it", NotHad, \_ -> HistoryWalkRefused (T.pack refusedByTheWalk), refusedByTheWalk)
            , ("what its decoder says of a transaction", Contradicts, \tx -> HistoryMaterialMismatch tx (T.pack refusedByTheDecoder), refusedByTheDecoder)
            ]
            $ \(what, ending, failureOn, text) ->
                it ("holds no name of the program in its own words when the history reader hands over " <> what) $ do
                    Scene{scWorld = world, scWaiting = waiting} <- scene
                    session <- viewOf world >>= sessionFor world
                    Just (TxIn made _, _) <- stateOutputOf world
                    let failure = failureOn made
                    asked world session{tokenPath = \_ _ -> pure (Left failure)} waiting >>= ends (show failure) (quoted text) ending

    describe "a qualified export" $ do
        it "says in words that the provider does not show the output of the registry's configuration" $ do
            j@Joint{jointWorld = world, jointKey = key} <- joint
            view <- viewOf world
            let configuration = txInOfReference (recordConfiguration (deployedRecord (worldDeployed world)))
                unshown session =
                    pure
                        session
                            { outputs = \case
                                AtTxIn input | input == configuration -> pure (Left (MissingOutput input))
                                query -> outputs session query
                            }
            (code, _, err) <- offeredOver unshown j view key
            (code, err) `shouldBe` (ExitFailure 1, "ckeri: provider-read-failed: the provider shows no output " <> spelledOutput configuration <> "\nnothing was submitted; nothing was spent\n")
        forM_
            [ ("a walk refused", HistoryWalkRefused (T.pack refusedByTheWalk), refusedByTheWalk)
            , ("a failure of the provider's backend", HistoryReadFailure (BackendReadFailure (T.pack refusedOfAWrongBody)), refusedOfAWrongBody)
            ]
            $ \(what, failure, text) ->
                it ("holds no name of the program in its own words when the writer cannot be read back for " <> what) $ do
                    j@Joint{jointWorld = world, jointKey = key} <- joint >>= throughInception
                    view <- viewOf world
                    seen <- newIORef (0 :: Int)
                    -- the writer is the last reader of the walk of the identifier's token: the reads of one command are counted first, and then
                    -- the last read of each command fails
                    let failingAt fails session =
                            pure
                                session
                                    { tokenPath = \asset from ->
                                        if asset /= activeAsset world key
                                            then tokenPath session asset from
                                            else do
                                                ahead <- atomicModifyIORef' seen (\n -> (n + 1, n))
                                                if fails ahead then pure (Left failure) else tokenPath session asset from
                                    }
                    (sound, _, _) <- offeredOver (failingAt (const False)) j view key
                    sound `shouldBe` ExitSuccess
                    reads' <- (`div` 2) <$> readIORef seen
                    writeIORef seen 0
                    (code, _, err) <- offeredOver (failingAt (\ahead -> ahead `mod` reads' == reads' - 1)) j view key
                    code `shouldBe` ExitFailure 1
                    err `shouldSatisfy` ("ckeri: provider-read-failed: " `isPrefixOf`)
                    err `shouldSatisfy` (quoted text `isInfixOf`)
                    namesNothingOfTheProgram (lines err)
        forM_ recordedForms $ \(word, recorded, _) ->
            it ("does not verify an identifier that is " <> word) $ do
                j@Joint{jointWorld = world, jointKey = key} <- joint >>= throughInception
                view <- viewOf world
                (ref, out) <- holdingOf world key
                facts <- liveFactsOf out
                -- without the record the same export and writer verify
                (plain, unmarked, why) <- offered j view key
                (plain, why, filter ("qualified-prefix" `isPrefixOf`) unmarked) `shouldBe` (ExitSuccess, "", ["qualified-prefix: verified through the installed checkpoint"])
                (code, printed, err) <- offered j (replacing ref (out & datumTxOutL .~ mkInlineDatum (recordedDatumToData (recorded facts))) view) key
                (code, err) `shouldBe` (ExitFailure 1, "nothing was submitted; nothing was spent\n")
                filter ("qualified-prefix" `isPrefixOf`) printed `shouldBe` ["qualified-prefix: not verified: the status of this identifier is " <> word]
                filter ("status:" `isPrefixOf`) printed `shouldBe` ["status: " <> word]
                printed `shouldSatisfy` (not . any ("checkpoint-live" `isInfixOf`))
        it "does not verify an identifier whose termination is pending" $ do
            j@Joint{jointWorld = world, jointKey = key} <- joint
            view <- viewOf world
            (ref@(TxIn made _), out) <- holdingOf world key
            (convicted, _) <- convictedOutput key out
            unqualified j (replacing ref convicted view) key "checkpoint-convicted" (ExitFailure 1)
            request <- terminationRequestOutput world (registryOf world) key out
            unqualified j view{viewOutputs = Map.insert (TxIn made (TxIx 7)) request (Map.delete ref (viewOutputs view))} key "checkpoint-convicted" (ExitFailure 1)
        it "does not verify an identifier that was terminated" $ do
            j@Joint{jointWorld = world, jointKey = key, jointRequest = request} <- joint
            (view, _, _) <- viewOf world >>= ended world key request
            unqualified j view key "key-terminal" (ExitFailure 1)
        it "does not verify an identifier that was never registered" $ do
            j@Joint{jointWorld = world} <- joint
            other <- loadExport "kli-export-single.cesr"
            view <- viewOf world
            unqualified j view (keyOf other) "never-registered" (ExitFailure 1)
        it "does not verify an identifier whose status is unavailable" $ do
            j@Joint{jointWorld = world, jointKey = key} <- joint
            view <- viewOf world
            (TxIn made _, out) <- holdingOf world key
            unqualified j (replacing (TxIn made (TxIx 7)) out view) key "read-unavailable" (ExitFailure 18)

    describe "checkpoint-claimed and checkpoint-suspended" $ do
        forM_ recordedForms $ \(word, recorded, following) ->
            it ("says " <> word <> " third, then what not to rely on, and keeps the stored lines") $ do
                ((code, printed, err), today) <- recordedAs recorded id
                (code, err) `shouldBe` (ExitSuccess, "")
                fst (apart printed) `shouldBe` take 2 today <> (("status: " <> word) : following) <> drop 2 today
                (printed <> lines err) `shouldSatisfy` (not . any ("checkpoint-live" `isInfixOf`))
        -- the bound is closed: the model's @c.openedAt + p.window ≤ t@, the contract's @opened_at + window <= from@
        it "gives the opening time plus the window to the millisecond, the first moment a settlement is accepted" $ do
            ((_, printed, _), _) <- recordedAs (`CheckpointClaimedDatum` claimOpenedAt (newYear + 1)) id
            filter ("settle-from" `isPrefixOf`) printed `shouldBe` ["settle-from: 2027-01-08T00:00:00.001Z"]
        it "adds the registry's own window, forty seconds where the registry gives forty" $ do
            ((code, printed, _), _) <- recordedOver sceneWithShortWindow (`CheckpointClaimedDatum` claimOpenedAt newYear) id
            code `shouldBe` ExitSuccess
            filter ("settle-from" `isPrefixOf`) printed `shouldBe` ["settle-from: 2027-01-01T00:00:40Z"]
        it "says when the claim opened, and why, where the registry's claim window is not recorded" $ do
            ((code, printed, _), _) <- recordedAs (`CheckpointClaimedDatum` claimOpenedAt newYear) withoutClaimWindow
            code `shouldBe` ExitSuccess
            printed `shouldSatisfy` elem "claim-opened-at: 2027-01-01T00:00:00Z (the registry's claim window is not recorded, so the time a settlement is accepted from is not shown)"
            printed `shouldSatisfy` (not . any ("settle-from" `isPrefixOf`))
        it "shows the recorded bytes, and says they are not an address, where the claim records none" $ do
            let unreadable = (claimOpenedAt newYear){scSuspender = BS.replicate 28 0x11}
            ((code, printed, _), _) <- recordedAs (`CheckpointClaimedDatum` unreadable) id
            code `shouldBe` ExitSuccess
            filter ("claimant:" `isPrefixOf`) printed `shouldBe` ["claimant: not an address (" <> concat (replicate 28 "11") <> ")"]
        forM_ recordedForms $ \(word, recorded, _) ->
            it ("says read-unavailable of a holder recorded as " <> word <> " for another identifier") $ do
                Scene{scWorld = world, scFolded = key} <- scene
                view <- viewOf world
                (ref, out) <- holdingOf world key
                facts <- liveFactsOf out
                other <- case facts of
                    ours@CheckpointLive{} -> pure (recorded ours{lvAid = "another"})
                    _ -> fail "the holding is not a live checkpoint"
                session <- sessionFor world (replacing ref (out & datumTxOutL .~ mkInlineDatum (recordedDatumToData other)) view)
                asked world session key >>= contradiction key notAHolder
