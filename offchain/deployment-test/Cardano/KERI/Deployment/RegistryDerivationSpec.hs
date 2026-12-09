{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDerivationSpec
Description : The deployment a state token names, derived from what the chain answers, for each generation and through the four commands (#621, A-131)

The commands read no file of a deployment: the release identity and the references of the registry a token names are derived from the blueprint and
from the chain (the mint record of the token, the transaction that created the registry and its configuration record, the published scripts). The world
of an example is a registry really deployed on its mock chain, and what the derivation is asked is what that chain would answer (a recorded answer of
the whole deployment), for the deployed generation, the attested generation and the protected generation of joint witnesses alike.

What the retired record-file examples protected is held here, for each command's own entry point:

* a token the chain does not resolve is refused by name, @registry-unresolved@, before anything is built or spent;
* a registry whose state policy the blueprint does not derive is refused by name, @registry-predates-attestation@, saying what the chain shows (the blueprint file,
  the policy it derives and the token's) and the two possibilities, without telling the operator to redeploy as the only remedy;
* a published script that is missing is refused by name, @reference-missing@.
-}
module Cardano.KERI.Deployment.RegistryDerivationSpec (spec, commands, Ran (..)) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.KoiosRuntime (KoiosFailure (..))
import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.RecordedHistory (recordedSession)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommand
import Cardano.KERI.Deployment.RegistryChain (RegistryRuntime (..))
import Cardano.KERI.Deployment.RegistryCommand (RegistryDeploySettings (..), deployRefusal, runRegistryDeployWith)
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.RegistryDeploy (DeployError (..), DeployFailure (..), Deployed (..))
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults)
import Cardano.KERI.Deployment.RegistryDerivation (DerivationAccess (..), DerivationRefusal (..), deriveDeployment, koiosDerivationAccess)
import Cardano.KERI.Deployment.RegistryFiles (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.RegistryProvider (Openers (..))
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (recordedAnswers, releaseWorld, trapResolver, trapToken, worldDerivationAccess, worldToken)
import Cardano.KERI.Deployment.Script (Blueprint, loadBlueprint)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Control.Exception (IOException, SomeException, finally, fromException, throwIO, try)
import Control.Monad (forM_)
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Provider.Koios.Client (ClientFailure (..), FailureReason (..))
import Singular.Provider.Koios.Wire (AssetInfo (..), Call (..), TxCbor (..), TxInfo (..), decodeAssetInfos, decodeTxCbors, decodeTxInfos)
import Singular.Registry.Evidence (Evidenced (..))
import Singular.Registry.LedgerProvider (AcquireFailure (..), MintRecord (..), OutputQuery (..), ReadFailure (..), Session (..))
import Singular.Registry.StateToken (renderStateToken)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (Handle, hFlush, hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.IO (closeFd, dup, dupTo, fdToHandle, stdOutput)
import System.Posix.Terminal (openPseudoTerminal)
import Test.Hspec

-- | The three generations a registry is deployed in, each as a world of the mock chain.
generations :: [(String, IO World)]
generations =
    [ ("the deployed generation", releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT")
    , ("the attested generation", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT")
    , ("the protected generation (joint witnesses, F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT")
    ]

-- | What a command did over some chain answers: its exit, its two outputs, how many times it opened a provider.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranOpened :: Int
    , ranEscaped :: Maybe String
    -- ^ what the command ended with when it was not an exit: an exception that left it
    }

counting :: (Openers -> IO ()) -> FilePath -> IO Ran
counting command work = do
    opened <- newIORef (0 :: Int)
    let opener :: RegistryOpener
        opener _ _ = modifyIORef' opened (+ 1) >> fail "the provider was opened"
        openers = (koiosStyle opener){openersKoiosFold = \_ _ -> modifyIORef' opened (+ 1) >> fail "the provider was opened"}
    ((outcome, out), err) <-
        capturing stderr (capturing stdout (withCurrentDirectory work (try @SomeException (command openers))))
    count <- readIORef opened
    pure
        Ran
            { ranCode = either (fromMaybe (ExitFailure 1) . fromException) (const ExitSuccess) outcome
            , ranOut = out
            , ranErr = err
            , ranOpened = count
            , ranEscaped = either (\e -> case fromException @ExitCode e of Just _ -> Nothing; Nothing -> Just (show e)) (const Nothing) outcome
            }

-- | The refusal Koios gave in the rehearsal: the request limit, after five attempts.
rateLimited :: ReadFailure
rateLimited = BackendReadFailure "ClientFailure {failureCall = CallAssetInfo, failureAttempts = 5, failureReason = RateLimited Nothing}"

{- | The ways a provider's refusal reaches a command before the write phase, each raising what the production path raises:

* the session cannot be acquired: DEFENSIVE. The provider of the pinned Singular does not refuse the acquisition for a rate limit (its acquire answers without a read the limit can refuse), so
  this arm is the case 'inSession' handles for a provider that does, and is no evidence of the failure the rehearsal met;
* a read after the session is acquired: the failure of the asset information read (CallAssetInfo) that Singular's provider returns inside the session as a BackendReadFailure of the client
  failure's text (the rehearsal's failure, "BackendReadFailure \"ClientFailure {failureCall = CallAssetInfo ...}\""), reaching the second branch of 'inSession';
* the transaction read after the mint record: the userError of the client failure of CallTxCbor (KoiosRegistryRuntime.hs, openedTransactions);
* the reference-output read after the genesis transaction: KoiosCallFailed of CallUtxoInfo, raised by 'answered' (KoiosRuntime.hs:153) under outputsUnder.
-}
refusedReads :: [(String, Acquiring)]
refusedReads =
    [ ("the session cannot be acquired", AcquireRefused)
    , ("a read after the session is acquired", ReadRefused)
    , ("the transaction read after the mint record", TransactionRefused)
    , ("the reference-output read after the genesis transaction", OutputsRefused)
    ]

data Acquiring = AcquireRefused | ReadRefused | TransactionRefused | OutputsRefused

-- | An opened instance of a provider that refuses as told.
refusingProvider :: Acquiring -> World -> IO KoiosOpened
refusingProvider acquiring world = do
    access <- worldDerivationAccess world
    let runtime = runtimeOf noFaults world
        -- the 429 after five attempts, as the Koios client reports it
        limited call = ClientFailure{failureCall = call, failureAttempts = 5, failureReason = RateLimited Nothing}
        -- what the registry runtime raises for a refused transaction read: a userError of the failure (KoiosRegistryRuntime.hs, openedTransactions)
        refuseTransactions = ioError (userError (show (limited CallTxCbor)))
        -- what a refused read of the outputs under references raises: KoiosCallFailed, thrown by 'answered' (KoiosRuntime.hs:153, outputsUnder)
        refuseOutputs = throwIO (KoiosCallFailed (limited CallUtxoInfo))
        known =
            (recordedSession [])
                { mintRecord = fmap (\found -> Right (Evidenced found Nothing)) . daMintRecord access
                , outputs = \case
                    CarryingReferenceScript hash -> (\found -> Right (Evidenced found Nothing)) <$> daCarrying access hash
                    _ -> pure (Left rateLimited)
                }
        transactions ids = concat <$> mapM (\i -> maybe [] (\t -> [(i, t)]) <$> daTransaction access i) ids
        opened =
            KoiosOpened
                { openedRuntime = runtime
                , openedStage = \_ -> pure ()
                , openedTransactions = \_ -> pure []
                , openedAcquire = \_ -> pure (Left (AcquisitionReadFailure rateLimited))
                }
    pure $ case acquiring of
        AcquireRefused -> opened
        ReadRefused -> opened{openedAcquire = \act -> Right <$> act refusing}
        TransactionRefused -> opened{openedAcquire = \act -> Right <$> act known, openedTransactions = const refuseTransactions}
        OutputsRefused -> opened{openedAcquire = \act -> Right <$> act known, openedTransactions = transactions, openedRuntime = runtime{rtOutputs = const refuseOutputs}}
  where
    refusing = (recordedSession []){mintRecord = \_ -> pure (Left rateLimited), outputs = \_ -> pure (Left rateLimited)}

-- | Like 'counting', with standard output a terminal for the length of the command: what the person sees is in 'ranOut'.
countingAtTerminal :: (Openers -> IO ()) -> FilePath -> IO Ran
countingAtTerminal command work = do
    opened <- newIORef (0 :: Int)
    let opener :: RegistryOpener
        opener _ _ = modifyIORef' opened (+ 1) >> fail "the provider was opened"
        openers = (koiosStyle opener){openersKoiosFold = \_ _ -> modifyIORef' opened (+ 1) >> fail "the provider was opened"}
    (master, slave) <- openPseudoTerminal
    masterHandle <- fdToHandle master
    hFlush stdout
    saved <- dup stdOutput
    (outcome, err) <-
        capturing stderr (dupTo slave stdOutput >> withCurrentDirectory work (try @SomeException (command openers)))
            `finally` (hFlush stdout >> dupTo saved stdOutput >> closeFd saved >> closeFd slave)
    shown <- drainTerminal masterHandle
    count <- readIORef opened
    pure
        Ran
            { ranCode = either (fromMaybe (ExitFailure 1) . fromException) (const ExitSuccess) outcome
            , ranOut = BC.unpack shown
            , ranErr = err
            , ranOpened = count
            , ranEscaped = either (\e -> case fromException @ExitCode e of Just _ -> Nothing; Nothing -> Just (show e)) (const Nothing) outcome
            }

-- | What is left to read of a terminal's master side once the slave is closed.
drainTerminal :: Handle -> IO BS.ByteString
drainTerminal handle = go []
  where
    go acc =
        try @IOException (BS.hGetSome handle 4096) >>= \case
            Right bytes | not (BS.null bytes) -> go (bytes : acc)
            _ -> pure (BS.concat (reverse acc))

-- | The default state root of the run, in a directory of the test's own: the summary at a terminal writes its receipt there.
withStateIn :: FilePath -> IO a -> IO a
withStateIn dir action = do
    previous <- lookupEnv "XDG_STATE_HOME"
    setEnv "XDG_STATE_HOME" dir
    action `finally` maybe (unsetEnv "XDG_STATE_HOME") (setEnv "XDG_STATE_HOME") previous

requestOf :: Text
requestOf = T.replicate 32 "ab" <> "#0"

-- | The four commands, each at its own entry point, over a resolver and a registry token, with the blueprint the world was deployed with.
commands :: [(String, RegistryResolver -> World -> Blueprint' -> IO Ran)]
commands = commandsWith ViaOpeners counting

-- | How a command is reached: the alternative openers the tests hand in, or the entry point the package runs (over the resolver given).
data Entry = ViaOpeners | ViaEntry

-- | A writer for a command that must end before it: reaching it fails the example.
unreachedWriter :: RegistryWriter
unreachedWriter _ _ _ _ _ _ = fail "the write phase was reached"

-- | The same commands, run by the way given: captured, or with standard output a terminal.
commandsWith :: Entry -> ((Openers -> IO ()) -> FilePath -> IO Ran) -> [(String, RegistryResolver -> World -> Blueprint' -> IO Ran)]
commandsWith entry howRun =
    [
        ( "register"
        , \resolver world blueprint -> inDirectory $ \work -> do
            export <- getDataFileName (if isJust (riMaxEquivocators (deployedIdentity (worldDeployed world))) then "deployment-test/fixtures/keripy-joint-handover.cesr" else "deployment-test/fixtures/kli-export-single.cesr")

            let settings =
                    RegistryRegisterSettings
                        { rgProvider = testProvider 42
                        , rgBlueprint = blueprint
                        , rgSigner = SignerKeyFile testKeyFile
                        , rgConfirmTimeout = Nothing
                        , rgRegistry = worldToken world
                        , rgKliExport = export
                        , rgDeposit = Nothing
                        }
            howRun
                ( \openers -> case entry of
                    ViaOpeners -> runRegistryRegisterOver (hPutStrLn stderr) resolver openers settings
                    ViaEntry -> runRegistryRegisterWith resolver unreachedWriter settings
                )
                work
        )
    ,
        ( "fold"
        , \resolver world blueprint ->
            inDirectory $ do
                let settings =
                        RegistryFoldSettings
                            { rfProvider = testProvider 42
                            , rfBlueprint = blueprint
                            , rfSigner = SignerKeyFile testKeyFile
                            , rfConfirmTimeout = Nothing
                            , rfRegistry = worldToken world
                            , rfPending = [requestOf]
                            }
                howRun
                    ( \openers -> case entry of
                        ViaOpeners -> runRegistryFoldOver (hPutStrLn stderr) resolver openers settings
                        ViaEntry -> runRegistryFoldWith resolver unreachedWriter settings
                    )
        )
    ,
        ( "return"
        , \resolver world blueprint ->
            inDirectory $ do
                let settings =
                        RegistryReturnSettings
                            { rnProvider = testProvider 42
                            , rnBlueprint = blueprint
                            , rnSigner = SignerKeyFile testKeyFile
                            , rnConfirmTimeout = Nothing
                            , rnRegistry = worldToken world
                            , rnRequest = requestOf
                            }
                howRun
                    ( \openers -> case entry of
                        ViaOpeners -> runRegistryReturnOver (hPutStrLn stderr) resolver openers settings
                        ViaEntry -> runRegistryReturnWith resolver settings
                    )
        )
    ,
        ( "advance"
        , \resolver world blueprint -> inDirectory $ \work -> do
            let export = work </> "rotation.cesr"
            writeFile export "the export is read only after the deployment is resolved"
            let settings =
                    RegistryAdvanceSettings
                        { raProvider = testProvider 42
                        , raBlueprint = blueprint
                        , raSigner = SignerKeyFile testKeyFile
                        , raConfirmTimeout = Nothing
                        , raRegistry = worldToken world
                        , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                        , raRotationExport = export
                        }
            howRun
                ( \openers -> case entry of
                    ViaOpeners -> runRegistryAdvanceOver (hPutStrLn stderr) resolver openers settings
                    ViaEntry -> runRegistryAdvanceWith resolver settings
                )
                work
        )
    ]

type Blueprint' = FilePath

-- | A working directory for a command, removed after it.
inDirectory :: (FilePath -> IO a) -> IO a
inDirectory use = withSystemTempDirectory "registry-derivation" $ \scratch -> do
    let work = scratch </> "work"
    createDirectory work
    use work

loadBlueprintAt :: FilePath -> IO Blueprint
loadBlueprintAt path = loadBlueprint path >>= either fail pure

spec :: Spec
spec = describe "#621 the deployment a registry's state token names is derived from what the chain answers" $ do
    forM_ generations $ \(generation, newWorld') ->
        describe generation $ do
            it "derives the release identity and the references the deployment made, from the token alone (the positive)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access (worldBlueprint world) (worldToken world)
                derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
            it "derives the same registry from the recorded Koios answers the packaged gate replays, read by Koios's own wire decoders" $ do
                world <- newWorld'
                chain <- worldDerivationAccess world
                answers <- recordedAnswers world "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
                let rows key decode = case answers of
                        Object o | Just value <- KeyMap.lookup key o -> either (fail . show) pure (decode value)
                        _ -> fail ("no recorded answer: " <> show key)
                infos <- rows "asset_info" decodeAssetInfos
                transactions <- rows "tx_info" decodeTxInfos
                cbors <- rows "tx_cbor" decodeTxCbors
                let replayed =
                        chain
                            { daMintRecord = \_ -> pure (listToMaybe [MintRecord (assetInfoMintingTx info) (map fst (txInfoInputs tx)) (assetInfoSupply info) | info <- infos, tx <- transactions, txInfoId tx == assetInfoMintingTx info])
                            , daTransaction = \txId -> pure (listToMaybe [txCborTx cbor | cbor <- cbors, txCborId cbor == txId])
                            }
                derived <- deriveDeployment replayed (worldBlueprint world) (worldToken world)
                derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
            it "refuses a token the chain does not resolve, by name (R1: registry-unresolved)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access (worldBlueprint world) trapToken
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "refuses a registry whose creating transaction the chain cannot give, by name (R1)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daTransaction = \_ -> pure Nothing} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (RegistryUnresolved _) -> True
                    _ -> False
            it "refuses a published script the chain does not carry, by name (reference-missing)" $ do
                world <- newWorld'
                access <- worldDerivationAccess world
                derived <- deriveDeployment access{daCarrying = \_ -> pure []} (worldBlueprint world) (worldToken world)
                derived `shouldSatisfy` \case
                    Left (ReferenceMissing _) -> True
                    _ -> False
    describe "a registry of another generation than the blueprint's" $ do
        it "the attested registry over the deployed generation's blueprint is refused by name, in the words of the retired examples (R2: registry-predates-attestation)" $ do
            world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
            deployed <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            blueprint <- loadBlueprintAt deployed
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "the deployed registry over the attested blueprint is refused by name (R2)" $ do
            world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt attested
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "a protected registry (F = 1) over the deployed generation's blueprint is refused by name as another generation, not as unresolved (R2)" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            blueprint <- loadBlueprintAt deployedPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "a protected registry (F = 1) over the pinned historical attested blueprint, which lacks the joint-witness validators, is refused by name as another generation, with the reason the blueprint gives" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt historicalPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldSatisfy` \case
                Left (RegistryPredatesAttestation{}) -> True
                _ -> False
        it "the control: a registry deployed with the historical attested blueprint derives over that blueprint" $ do
            world <- releaseWorld Nothing "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt historicalPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
        it "the matching companion: the protected registry over the attested blueprint derives its deployment" $ do
            world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
            attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
            blueprint <- loadBlueprintAt attestedPath
            access <- worldDerivationAccess world
            derived <- deriveDeployment access blueprint (worldToken world)
            derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
    describe "each published script is checked on its own: reference-missing, per role, every other answer valid" $
        forM_ roleWorlds $ \(generation, newWorld', roles) ->
            forM_ roles $ \(role, pick) -> do
                it (generation <> ": the " <> role <> " is absent from the chain's answers, every other published script answered as it is") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    let target = scriptHashOf (pick (deployedRecord (worldDeployed world)))
                    derived <- deriveDeployment access{daCarrying = \hash -> if hash == target then pure [] else daCarrying access hash} (worldBlueprint world) (worldToken world)
                    derived `shouldSatisfy` namesRole role
                it (generation <> ": the " <> role <> " is answered by an output that carries another script, every other published script answered as it is") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    let record = deployedRecord (worldDeployed world)
                        target = scriptHashOf (pick record)
                        another = scriptHashOf (recordApplication record)
                        other = if target == another then scriptHashOf (recordAttestation record) else another
                    derived <- deriveDeployment access{daCarrying = \hash -> if hash == target then daCarrying access other else daCarrying access hash} (worldBlueprint world) (worldToken world)
                    derived `shouldSatisfy` namesRole role
                it (generation <> ": with the " <> role <> " answered as it is, the deployment derives (the control)") $ do
                    world <- newWorld'
                    access <- worldDerivationAccess world
                    derived <- deriveDeployment access (worldBlueprint world) (worldToken world)
                    derived `shouldBe` Right (deployedIdentity (worldDeployed world), deployedRecord (worldDeployed world))
    describe "deploy, at the entry point the package runs" $
        it "a provider's refusal before the first submission: at a terminal the summary line of the class, the reason and the statement that nothing was submitted, exit 12" $ do
            blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
            let settings directory =
                    RegistryDeploySettings
                        { rdProvider = testProvider 42
                        , rdBlueprint = blueprint
                        , rdSigner = SignerKeyFile testKeyFile
                        , rdConfirmTimeout = Nothing
                        , rdReferenceLovelace = Nothing
                        , rdReleaseIdentityOut = directory </> "release-identity.json"
                        , rdReferenceRecordOut = directory </> "reference-outputs.json"
                        , rdRegistrationCost = 1_000_000
                        , rdMinimumTip = 500_000
                        , rdProcessTime = 90_000
                        , rdBookingWidth = 5_000
                        , rdMinimumAda = 2_000_000
                        , rdMaxEquivocators = 1
                        }
                refused = DeployFailure{failureLanded = [], failureStoppedAt = Nothing, failureNotLanded = [], failureCause = NodeFailed (show (KoiosCallFailed (ClientFailure{failureCall = CallAddressUtxos, failureAttempts = 5, failureReason = RateLimited Nothing})))}
            ran <- withSystemTempDirectory "state" $ \state -> withStateIn state $ inDirectory $ \work ->
                countingAtTerminal (\_ -> runRegistryDeployWith (\_ _ _ -> deployRefusal 0 refused) (settings work)) work
            let screen = lines (filter (/= '\r') (ranOut ran))
            ranEscaped ran `shouldBe` Nothing
            ranCode ran `shouldBe` exitCodeOf NodeUnavailable
            screen `shouldSatisfy` any ("registry deploy node-unavailable (" `isPrefixOf`)
            screen `shouldSatisfy` any (\l -> "reason: " `isPrefixOf` l && "request limit" `isInfixOf` l && "nothing was submitted" `isInfixOf` l)
            screen `shouldSatisfy` notElem "{"
    describe "each command's own entry point, over what the chain answers" $
        forM_ commands $ \(operation, run) -> do
            forM_ refusedReads $ \(arm, acquiring) -> do
                it (operation <> ", " <> arm <> ": a provider that refuses a read ends as node-unavailable, exit 12, a receipt with the reason in plain words and the statement that nothing was submitted, and no exception leaves the command") $ do
                    world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                    path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                    provider <- refusingProvider acquiring world
                    ran <- run (resolverOverAccess (koiosDerivationAccess provider)) world path
                    ranEscaped ran `shouldBe` Nothing
                    ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                    ranOut ran `shouldSatisfy` ("\"outcome\": \"node-unavailable\"" `isInfixOf`)
                    ranOut ran `shouldSatisfy` (("\"command\": \"registry " <> operation <> "\"") `isInfixOf`)
                    ranOut ran `shouldSatisfy` ("request limit" `isInfixOf`)
                    ranOut ran `shouldSatisfy` ("nothing was submitted" `isInfixOf`)
                    (ranOut ran <> ranErr ran) `shouldSatisfy` (not . isInfixOf "HasCallStack")
                it (operation <> ", " <> arm <> ": at a terminal the person sees the summary line of the class, the reason and the statement that nothing was submitted, and not the receipt") $ do
                    world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                    path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                    run' <- maybe (fail "no such command") pure (lookup operation (commandsWith ViaEntry countingAtTerminal))
                    provider <- refusingProvider acquiring world
                    ran <- withSystemTempDirectory "state" $ \state -> withStateIn state (run' (resolverOverAccess (koiosDerivationAccess provider)) world path)
                    let screen = lines (filter (/= '\r') (ranOut ran))
                    ranEscaped ran `shouldBe` Nothing
                    ranCode ran `shouldBe` exitCodeOf NodeUnavailable
                    screen `shouldSatisfy` any (("registry " <> operation <> " node-unavailable (") `isPrefixOf`)
                    screen `shouldSatisfy` any (\l -> "reason: " `isPrefixOf` l && "request limit" `isInfixOf` l && "nothing was submitted" `isInfixOf` l)
                    screen `shouldSatisfy` notElem "{"
                    (unlines screen <> ranErr ran) `shouldSatisfy` (not . isInfixOf "HasCallStack")
            it (operation <> ": a token the chain does not resolve is refused, by name, before the provider is opened and with nothing spent (R1)") $ do
                world <- releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access{daMintRecord = \_ -> pure Nothing}) world path
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("registry-unresolved" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the deployed generation's blueprint is refused as another generation, by name, with the blueprint and what the chain shows, before the provider is opened and with nothing spent") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` ExitFailure 1
                forM_ ["registry-predates-attestation", "--blueprint", deployedPath, "derives no state policy for a registry whose witness fault bound is F = 1", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on"] $ \said ->
                    (said, said `isInfixOf` ranErr ran) `shouldBe` (said, True)
                -- what the blueprint cannot derive is not printed as if it were a policy: the ordinary shape's words are absent
                ranErr ran `shouldSatisfy` (not . ("derives state policy" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the pinned historical attested blueprint is refused as another generation, by name, with the reason the blueprint gives, the token's policy, and that nothing was built or sent, before the provider is opened") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                historicalPath <- getEnv "KERI_HISTORICAL_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world historicalPath
                ranCode ran `shouldBe` ExitFailure 1
                forM_ ["registry-predates-attestation", "--blueprint", historicalPath, "derives no state policy for a registry whose witness fault bound is F = 1", "compiled code not found", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on", "Nothing was built or sent."] $ \said ->
                    (said, said `isInfixOf` ranErr ran) `shouldBe` (said, True)
                forM_ ["registry-unresolved", "deployed again", "<blueprint-file>", "derives state policy"] $ \absent ->
                    (absent, absent `isInfixOf` ranErr ran) `shouldBe` (absent, False)
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a protected registry (F = 1) over the attested blueprint passes the selection and asks for the provider (the companion)") $ do
                world <- releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world attestedPath
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranErr ran)
                ranErr ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
            it (operation <> ": a registry of the other generation is refused, by name and in plain words, before the provider is opened and with nothing spent (R2)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                deployedPath <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
                ran <- run (resolverOverAccess access) world deployedPath
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("registry-predates-attestation" `isInfixOf`)
                forM_ ["--blueprint", deployedPath, "derives state policy", "while the token's state policy is " <> policyOf world, "pass the matching one", "which this version does not act on", "Nothing was built or sent."] $ \said ->
                    (said, said `isInfixOf` ranErr ran) `shouldBe` (said, True)
                ranErr ran `shouldSatisfy` (not . ("derives no state policy" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("<blueprint-file>" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("deployed again" `isInfixOf`))
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a blueprint that cannot be read is refused by name before the chain is asked and with nothing spent") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                ran <- run (trapResolver "the resolver was asked although the blueprint cannot be read") world "/nonexistent/plutus.json"
                ranCode ran `shouldBe` ExitFailure 1
                ranErr ran `shouldSatisfy` ("blueprint-unreadable" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("/nonexistent/plutus.json" `isInfixOf`)
                ranErr ran `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                ranOpened ran `shouldBe` 0
            it (operation <> ": a registry the chain resolves goes on and asks for the provider (the companion)") $ do
                world <- releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT"
                access <- worldDerivationAccess world
                path <- getEnv "KERI_ATTESTED_BLUEPRINT"
                ran <- run (resolverOverAccess access) world path
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranErr ran)
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))

-- | The script hash a published reference names.
scriptHashOf :: ScriptReference -> ScriptHash
scriptHashOf reference = ScriptHash (fromMaybe (error "a script hash is 28 bytes") (hashFromBytes (scriptHash reference)))

-- | A refusal that is @reference-missing@ and names the role.
namesRole :: String -> Either DerivationRefusal a -> Bool
namesRole role = \case
    Left (ReferenceMissing why) -> role `isInfixOf` why
    _ -> False

{- | The worlds of each generation, with the published scripts each has: the five of the deployed generation, and the fact and change policies of the
attested and the protected generations; the names are those the derivation gives them.
-}
roleWorlds :: [(String, IO World, [(String, ReferenceRecord -> ScriptReference)])]
roleWorlds =
    [ ("the deployed generation", releaseWorld Nothing "KERI_CHECKPOINT_BLUEPRINT", common)
    , ("the attested generation", releaseWorld Nothing "KERI_ATTESTED_BLUEPRINT", common <> policies)
    , ("the protected generation (F = 1)", releaseWorld (Just 1) "KERI_ATTESTED_BLUEPRINT", common <> policies)
    ]
  where
    common =
        [ ("application", recordApplication)
        , ("booking attestation", recordAttestation)
        , ("hash proof", recordHashProof)
        , ("checkpoint validator", recordCheckpoint)
        , ("state", recordState)
        ]
    policies =
        [ ("fact policy", fromMaybe (error "the attested record names a fact policy") . recordFactPolicy)
        , ("change policy", fromMaybe (error "the attested record names a change policy") . recordChangePolicy)
        ]

-- | The state policy of the token a world's registry is named by, in hex, as the refusals print it.
policyOf :: World -> String
policyOf = takeWhile (/= '.') . T.unpack . renderStateToken . worldToken
