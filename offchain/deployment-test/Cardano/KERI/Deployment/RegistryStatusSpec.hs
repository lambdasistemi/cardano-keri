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
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.RecordedHistory
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Read (renderReadback)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Readback (readCheckpoint)
import Cardano.KERI.Deployment.Registry.Transaction.Types (activeTokenName, applicationAddress, applicationPolicyId, statePolicyId, terminationApprovalName)
import Cardano.KERI.Deployment.Registry.Write (registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (resolverOf, runWith, stub)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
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
import Data.IORef (readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Asset, HistoricalTransaction (..), HistoryFailure (..), OutputQuery (..), ReadFailure (..), Session (..), WithheldText (..))
import Singular.Registry.ProviderAddress (providerAddress)
import Singular.Registry.StateToken (renderStateToken)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (Change (..))
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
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
scene = do
    world <- newAttestedWorld 1_000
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
    Just (V2 facts@Live{}) -> pure facts
    other -> fail ("not a live checkpoint: " <> show other)

-- | A view with one output replaced.
replacing :: TxIn -> TxOut ConwayEra -> View -> View
replacing ref out view = view{viewOutputs = Map.insert ref out (viewOutputs view)}

-- * The commands

-- | What both commands say of an identifier over a session: they must say the same. Every answer they print has a line that begins @checkpoint@.
asked :: World -> Session NoWitness IO -> ByteString -> IO (ExitCode, [String], String)
asked world session key = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let deployed = worldDeployed world
        identity = deployedIdentity deployed
        token = either error id (registryToken identity)
        args =
            ["--aid", B8.unpack key, "--koios-url", "http://provider.invalid", "--network-magic", "1", "--blueprint", blueprint, "--state-token", T.unpack (renderStateToken token)]
    answers <- forM ["status", "checkpoint"] $ \command -> do
        (code, out, err) <- runWith (stub session) (resolverOf token identity (deployedRecord deployed)) (command : args)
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

-- | An answer of @unavailable@ because what was read contradicts itself: status 18, no status word but @unavailable@, the checkpoint not determined and the reason said twice.
contradiction :: ByteString -> (ExitCode, [String], String) -> IO ()
contradiction key (code, printed, _) = do
    code `shouldBe` ExitFailure 18
    let (answer, _) = apart printed
    take 3 answer `shouldBe` headerOf key <> ["status: unavailable"]
    case drop 3 answer of
        [checkpoint, reason] -> do
            checkpoint `shouldSatisfy` ("checkpoint: not determined (" `isPrefixOf`)
            reason `shouldSatisfy` ("reason: " `isPrefixOf`)
            checkpoint `shouldBe` "checkpoint: not determined (" <> drop (length ("reason: " :: String)) reason <> ")"
        other -> expectationFailure ("not a checkpoint line and a reason: " <> show other)

-- | An answer of @unavailable@ because the history was not had whole: status 17, the absent checkpoint said as before.
notWhole :: ByteString -> String -> (ExitCode, [String], String) -> IO ()
notWhole key stop (code, printed, _) = do
    code `shouldBe` ExitFailure 17
    let (answer, _) = apart printed
    take 4 answer `shouldBe` headerOf key <> [noneLine, "status: unavailable"]
    case drop 4 answer of
        [reason] -> do
            reason `shouldSatisfy` ("reason: " `isPrefixOf`)
            reason `shouldSatisfy` (stop `isInfixOf`)
        other -> expectationFailure ("not one reason: " <> show other)

spec :: Spec
spec = describe "#239 one status for an identifier" $ do
    describe "active" $ do
        it "says active third and keeps every other line of a live checkpoint" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            session <- sessionFor world view
            let deployed = worldDeployed world
            deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))
            readback <- readCheckpoint deployment session key >>= either (fail . show) pure
            let address = fromJust (providerAddress "http://provider.invalid")
                today = renderReadback (riMaxEquivocators (deployedIdentity deployed)) address (TE.decodeUtf8 key) readback
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed) `shouldBe` take 2 today <> ["status: active"] <> drop 2 today
        it "reads no history of the registry for a live checkpoint" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            session <- viewOf world >>= sessionFor world
            let unasked = session{tokenPath = \asset from -> if asset == stateAsset world then fail "the history of the state token was read" else tokenPath session asset from}
            (code, _, _) <- asked world unasked key
            code `shouldBe` ExitSuccess

    describe "pending termination" $ do
        it "names the convicted checkpoint and its sequence number" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (ref, out) <- holdingOf world key
            facts <- liveFactsOf out
            let convicted = out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (TerminationPending key (lvSn facts) (lvEpoch facts))))
            session <- sessionFor world (replacing ref convicted view)
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key
                    <> [ "status: pending-termination"
                       , "checkpoint-output: " <> renderTxIn ref
                       , "holder: convicted checkpoint " <> renderTxIn ref
                       , "sequence-number: " <> show (lvSn facts)
                       ]
        it "names the termination request once the termination is booked" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (ref@(TxIn made _), out) <- holdingOf world key
            let deployed = worldDeployed world
            deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))
            let MaryValue coin _ = out ^. valueTxOutL
                single policy name = Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) 1)
                tokens =
                    MultiAsset $
                        single (statePolicyId deployment) (activeTokenName (registryOf world) key)
                            <> single (applicationPolicyId deployment) (terminationApprovalName (registryOf world) key)
                request = out & addrTxOutL .~ applicationAddress deployment & valueTxOutL .~ MaryValue coin tokens & datumTxOutL .~ NoDatum
                requestRef = TxIn made (TxIx 7)
            session <- sessionFor world view{viewOutputs = Map.insert requestRef request (Map.delete ref (viewOutputs view))}
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key
                    <> [ "checkpoint: none (the booked termination holds its token)"
                       , "status: pending-termination"
                       , "holder: termination request " <> renderTxIn requestRef
                       ]

    describe "no holder: the registry's history answers" $ do
        it "says terminal, with the proof, for a key the history terminates" $ do
            Scene{scWorld = world, scFolded = key, scFoldedRequest = request} <- scene
            earlier <- viewOf world
            Just (stateIn, stateOut) <- stateOutputOf world
            (held, _) <- holdingOf world key
            let root = registryRootOf [] [key]
                seed = txInOfReference (riSeed (deployedIdentity (worldDeployed world)))
                application = rlApplicationPolicy (riRelease (deployedIdentity (worldDeployed world)))
                ending = terminatingFold seed application (stateIn, stateOut) request key root
                endingState = TxIn (txIdTx ending) (TxIx 0)
            endedOutput <- case toList (ending ^. bodyTxL . outputsTxBodyL) of
                [one] -> pure one
                other -> fail ("not one output of the ending fold: " <> show (length other))
            let view =
                    View
                        (Map.insert endingState endedOutput (Map.delete stateIn (Map.delete held (viewOutputs earlier))))
                        (viewHistory earlier <> [ending])
            session <- sessionFor world view
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            fst (apart printed)
                `shouldBe` headerOf key <> [noneLine, "status: terminal", proofLine "2 folds" (genesisOf world view) endingState root]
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

    describe "unavailable: the history is not had whole" $ do
        it "does not say never-registered of a registered key when the provider hides its output and the fold that registered it" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (held, _) <- holdingOf world key
            fold <- last <$> accepted world
            session <- sessionFor world view{viewOutputs = Map.delete held (viewOutputs view)} >>= hiding world (/= fold)
            asked world session key >>= notWhole key "WrongRegistry"
        it "does not answer from a history that misses a fold before the last" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            second' <- loadExport "kli-export-2-of-5.cesr"
            earlier <- last <$> accepted world
            (again, _) <- bookDirectly world second'
            _ <- foldedOrFail world again
            absent <- loadExport "spelling-export-i21.cesr"
            session <- viewOf world >>= sessionFor world >>= hiding world (/= earlier)
            [waiting] `shouldNotContain` [keyOf absent]
            asked world session (keyOf absent) >>= notWhole (keyOf absent) "HistoryIncomplete"

    describe "unavailable: what was read contradicts itself" $ do
        it "does not say never-registered of a key the whole history holds active, when the provider shows no holder" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (held, _) <- holdingOf world key
            session <- sessionFor world view{viewOutputs = Map.delete held (viewOutputs view)}
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitFailure 18
            let said = "the registry's history holds this identifier active, and the provider shows no output with its token"
            fst (apart printed) `shouldBe` headerOf key <> ["status: unavailable", "checkpoint: not determined (" <> said <> ")", "reason: " <> said]
        it "refuses a history that does not chain to the recorded root" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            view <- viewOf world
            fold <- last <$> accepted world
            let altered = withFoldRedeemer (map (\change -> change{changeKey = BS.replicate 44 0x41})) fold
            session <- sessionFor world view{viewHistory = map (\tx -> if tx == fold then altered else tx) (viewHistory view)}
            asked world session waiting >>= contradiction waiting
        it "refuses two holders of the identifier's token" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (TxIn made _, out) <- holdingOf world key
            session <- sessionFor world (replacing (TxIn made (TxIx 7)) out view)
            asked world session key >>= contradiction key
        let strange =
                [ ("a datum of nothing this reader knows", \_ out -> pure (out & datumTxOutL .~ mkInlineDatum (PLC.I 5)))
                , ("the pending termination of another identifier", \_ out -> pure (out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (TerminationPending "another" 0 0)))))
                ,
                    ( "the live datum of another identifier"
                    , \_ out -> do
                        liveFactsOf out >>= \case
                            facts@Live{} -> pure (out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 facts{lvAid = "another"})))
                            other -> fail ("not a live checkpoint: " <> show other)
                    )
                , ("its datum at a wallet's address", \_ out -> pure (out & addrTxOutL .~ walletAddress))
                ,
                    ( "no token of the registry's state policy"
                    , \_ out -> do
                        let MaryValue coin _ = out ^. valueTxOutL
                        pure (out & valueTxOutL .~ MaryValue coin mempty)
                    )
                ]
        forM_ strange $ \(what, change) ->
            it ("refuses a holder that is none of the three forms: " <> what) $ do
                Scene{scWorld = world, scFolded = key} <- scene
                view <- viewOf world
                (ref, out) <- holdingOf world key
                shown <- change world out
                session <- sessionFor world (replacing ref shown view)
                -- the provider answers the read of the token with that output whatever it holds
                let answering =
                        session
                            { outputs = \case
                                HoldingAsset asset | asset == activeAsset world key -> pure (Right (Evidenced [(ref, shown)] Nothing))
                                query -> outputs session query
                            }
                asked world answering key >>= contradiction key

    describe "unavailable: the provider was not reached" $
        it "prints nothing and ends with 12 when the history of a missing identifier cannot be reached" $ do
            Scene{scWorld = world, scWaiting = waiting} <- scene
            session <- viewOf world >>= sessionFor world
            let unreached = session{tokenPath = \_ _ -> pure (Left (HistoryReadFailure (ProviderUnavailable (WithheldText "s3cret"))))}
            (code, printed, err) <- asked world unreached waiting
            (code, printed) `shouldBe` (ExitFailure 12, [])
            err `shouldSatisfy` ("could not be read from the provider" `isInfixOf`)

    describe "a checkpoint whose status is not decided yet" $
        it "prints the lines of a checkpoint under a claim without a status line" $ do
            Scene{scWorld = world, scFolded = key} <- scene
            view <- viewOf world
            (ref, out) <- holdingOf world key
            facts <- liveFactsOf out
            let claim = SuspensionClaim (BS.replicate 28 0x11) 1 (BS.replicate 32 0x22) 0 5_000_000
                claimed = out & datumTxOutL .~ mkInlineDatum (recordedDatumToData (ClaimedDatum facts claim))
            session <- sessionFor world (replacing ref claimed view)
            (code, printed, _) <- asked world session key
            code `shouldBe` ExitSuccess
            printed `shouldSatisfy` any ("checkpoint-output: " `isPrefixOf`)
            printed `shouldSatisfy` (not . any ("status:" `isPrefixOf`))
