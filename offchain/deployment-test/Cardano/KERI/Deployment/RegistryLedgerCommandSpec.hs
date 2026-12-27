{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLedgerCommandSpec
Description : @ckeri registry deploy@, @register@ and @return@ on a provider, over a scripted write

Each command is run whole, over the chain the node journeys run over, through a scripted write that gives the
body that chain's runtime: its reads, the signing of its transactions as the spec prepares them, and the
hand-over of a signed transaction to the chain. What is observed is what the write is handed (the provider
settings and the signer, as told), what the commands refuse before reading anything, and the words of the
stops that need the chain's clock or its evaluation.
-}
module Cardano.KERI.Deployment.RegistryLedgerCommandSpec (
    spec,
    Case (..),
    Wired (..),
    Hooks (..),
    plainHooks,
    wireWith,
    withDeploy,
    withRegisterIn,
    withReturn,
    idText,
    providerAt,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (writeDeploymentFiles)
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    accepted,
    advanceClock,
    bookDirectly,
    loadExport,
    newWorld,
    runtimeOf,
    setTip,
    withinOneMinute,
 )
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, newChain, noFaults, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryTestSupport (Reached (..), Scripted, addressOf, scriptedDeployWriter, scriptedWriter, testKeyFile, testPayer, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Alonzo.Plutus.Evaluate (TransactionScriptFailure (UnknownTxIn))
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Submitter (SubmitResult (..))
import Control.Monad (forM_, void, when)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- ---------------------------------------------------------------------
-- The wiring: a write over one runtime, noting how it was reached
-- ---------------------------------------------------------------------

data Wired = Wired
    { wiredScript :: Scripted
    , wiredReached :: IO [Reached]
    , wiredHanded :: IO [ConwayTx]
    -- ^ the transactions the write signed and handed to the chain, in order
    , wiredEvents :: IO [String]
    -- ^ "sign" and "handoff", in the order they happened
    }

{- | What the runtime is given besides the runtime's reads: what validity end it builds with, what is done to a
transaction before it is signed, whether the chain includes a transaction it was handed, and what the test's
world does as the hand-over ends.
-}
data Hooks = Hooks
    { hookWindow :: IO ValidityEnd
    , hookAfterHandoff :: IO ()
    , hookPrepare :: ConwayTx -> IO ConwayTx
    -- ^ what is done to a transaction before it is signed
    , hookIncludes :: IO Bool
    -- ^ whether the chain includes a transaction that was handed to it
    , hookBodyLife :: IO (Maybe Integer)
    -- ^ how long the runtime says a body built now lives
    , hookStaged :: Bool
    -- ^ whether the run builds every body before it sends one
    }

-- | No validity end asked for, a world that does not move, a chain that includes what it is handed.
plainHooks :: Hooks
plainHooks = Hooks{hookWindow = pure EndNotSet, hookAfterHandoff = pure (), hookIncludes = pure True, hookPrepare = pure, hookBodyLife = pure Nothing, hookStaged = False}

-- | The runtime of a case, the hooks given, and a note of how the write was reached and what it handed over.
wireWith :: Hooks -> RegistryRuntime -> Addr -> IO Wired
wireWith hooks base payer = do
    reached <- newIORef []
    handed <- newIORef []
    events <- newIORef []
    let transactions = rtTransactions base
        script access use = do
            modifyIORef' reached (access :)
            use
                ( base
                    { rtValidityEnd = hookWindow hooks
                    , rtBodyLife = hookBodyLife hooks
                    , rtStaged = hookStaged hooks
                    , rtTransactions =
                        transactions
                            { trSign = \tx -> modifyIORef' events (<> ["sign"]) >> hookPrepare hooks tx >>= trSign transactions
                            , trSubmit = \tx -> do
                                modifyIORef' events (<> ["handoff"])
                                modifyIORef' handed (<> [tx])
                                included <- hookIncludes hooks
                                when included (void (trSubmit transactions tx))
                                hookAfterHandoff hooks
                                pure (Submitted (transactionId tx))
                            , trObserve = \_ -> pure ()
                            }
                    }
                , payer
                )
    pure
        Wired
            { wiredScript = script
            , wiredReached = reverse <$> readIORef reached
            , wiredHanded = readIORef handed
            , wiredEvents = readIORef events
            }

idText :: ConwayTx -> String
idText = T.unpack . renderTransactionId . transactionId

-- ---------------------------------------------------------------------
-- Cases: one command over one chain
-- ---------------------------------------------------------------------

data Case = Case
    { caseRuntime :: RegistryRuntime
    , casePayer :: Addr
    , caseRun :: Scripted -> ProviderSettings -> IO (ExitCode, String, String)
    -- ^ the command, run whole in a directory of its own, with its exit, output and error output
    , caseLanded :: IO [ConwayTx]
    -- ^ the transactions the chain accepted since the command's world was made
    , caseDirectory :: FilePath
    }

-- | A registry with the registration booked by the command: register.
withRegister :: (Case -> IO a) -> IO a
withRegister use = withRegisterIn (const use)

-- | The same, with the world the registration is booked in, whose tip a spec may move.
withRegisterIn :: (World -> Case -> IO a) -> IO a
withRegisterIn use = do
    world <- newWorld 1_000
    withFiles world $ \work blueprint -> do
        export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
        landedBefore <- length <$> accepted world
        let settings provider =
                RegistryRegisterSettings
                    { rgProvider = provider
                    , rgBlueprint = blueprint
                    , rgSigner = SignerKeyFile testKeyFile
                    , rgConfirmTimeout = Nothing
                    , rgTrace = noTraceRequest
                    , rgRegistry = worldToken world
                    , rgKliExport = export
                    , rgDeposit = Nothing
                    , rgYes = False
                    }
        use
            world
            Case
                { caseRuntime = runtimeOf noFaults world
                , casePayer = walletAddress
                , caseRun = \script provider ->
                    withCurrentDirectory work (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter script) (settings provider)))
                , caseLanded = drop landedBefore <$> accepted world
                , caseDirectory = work
                }

-- | A registry with a request booked and its deadline reached: return.
withReturn :: Bool -> (World -> Case -> IO a) -> IO a
withReturn atDeadline use = do
    world <- newWorld 1_000
    export <- loadExport "kli-export-single.cesr"
    (request, _) <- bookDirectly world export
    setTip world (if atDeadline then 10_095 else 10_094)
    withFiles world $ \work blueprint -> do
        landedBefore <- length <$> accepted world
        let settings provider =
                RegistryReturnSettings
                    { rnProvider = provider
                    , rnBlueprint = blueprint
                    , rnSigner = SignerKeyFile testKeyFile
                    , rnConfirmTimeout = Nothing
                    , rnTrace = noTraceRequest
                    , rnRegistry = worldToken world
                    , rnRequest = T.pack (requestText request)
                    }
        use world $
            Case
                { caseRuntime = runtimeOf noFaults world
                , casePayer = walletAddress
                , caseRun = \script provider ->
                    withCurrentDirectory work (runCaptured (runRegistryReturnWith (worldResolver world) (scriptedWriter script) (settings provider)))
                , caseLanded = drop landedBefore <$> accepted world
                , caseDirectory = work
                }

-- | An empty chain with the wallet funded: deploy.
withDeploy :: (Case -> IO a) -> IO a
withDeploy use = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-koios-deploy" $ \scratch -> do
        let work = scratch </> "cwd"
            out = scratch </> "out"
        createDirectory work
        createDirectory out
        chainRef <- newIORef (newChain walletOutputs)
        let settings provider =
                RegistryDeploySettings
                    { rdProvider = provider
                    , rdBlueprint = blueprint
                    , rdSigner = SignerKeyFile testKeyFile
                    , rdConfirmTimeout = Nothing
                    , rdTrace = noTraceRequest
                    , rdReferenceLovelace = Nothing
                    , rdReleaseIdentityOut = Just (out </> "release-identity.json")
                    , rdReferenceRecordOut = Just (out </> "reference-outputs.json")
                    , rdRegistrationCost = 1_000_000
                    , rdMinimumTip = 500_000
                    , rdProcessTime = 90_000
                    , rdBookingWidth = 5_000
                    , rdMaxEquivocators = 1
                    , rdSettingsFile = scratch </> "singular.json"
                    }
        use
            Case
                { caseRuntime = chainRuntime noFaults chainRef
                , casePayer = walletAddress
                , caseRun = \script provider ->
                    withCurrentDirectory work (runCaptured (runRegistryDeployWith (scriptedDeployWriter script) (settings provider)))
                , caseLanded = reverse . chainAccepted <$> readIORef chainRef
                , caseDirectory = out
                }

-- | A working directory with the two deployment files of a world, and where to find the rest.
withFiles :: World -> (FilePath -> FilePath -> IO a) -> IO a
withFiles world action = withSystemTempDirectory "registry-koios-command" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
    createDirectory work
    written <-
        writeDeploymentFiles
            identityFile
            recordFile
            (deployedIdentity (worldDeployed world))
            (deployedRecord (worldDeployed world))
    either (fail . show) pure written
    action work blueprint

requestText :: TxIn -> String
requestText (TxIn txId (TxIx ix)) = T.unpack (renderTransactionId txId) <> "#" <> show ix

-- ---------------------------------------------------------------------
-- Choices
-- ---------------------------------------------------------------------

providerAt :: Text -> ProviderSettings
providerAt url = (testProvider 42){providerUrl = addressOf (T.unpack url)}

-- | The three commands, each with a case of its own.
commands :: [(String, Scenario)]
commands =
    [ ("register", Scenario withRegister)
    , ("return", Scenario (\use -> withReturn True (\_ c -> use c)))
    , ("deploy", Scenario withDeploy)
    ]

-- | Something that sets a case up for an action and gives the action's result back.
newtype Scenario = Scenario {withScenario :: forall a. (Case -> IO a) -> IO a}

-- | The wiring over a case, and the run of the command through it.
run :: Case -> ProviderSettings -> IO (Wired, (ExitCode, String, String))
run c provider = do
    wired <- wireWith plainHooks (caseRuntime c) (casePayer c)
    result <- caseRun c (wiredScript wired) provider
    pure (wired, result)

spec :: Spec
spec = describe "#546 the three commands over a provider" $ around_ withinOneMinute $ do
    choiceSpec
    evaluationSpec
    returnWindowSpec

-- ---------------------------------------------------------------------
-- One provider
-- ---------------------------------------------------------------------

choiceSpec :: Spec
choiceSpec = describe "the provider a command is given" $
    forM_ commands $ \(name, scenario) -> do
        it (name <> " reaches its write once, with the provider and the signer as told") $
            withScenario scenario $ \c -> do
                (wired, (code, _, _)) <- run c (providerAt "http://provider.invalid")
                code `shouldBe` ExitSuccess
                reached <- wiredReached wired
                map (providerMagic . reachedProvider) reached `shouldBe` [42]
                map reachedPayer reached `shouldBe` [testPayer]
                map reachedSigner reached `shouldBe` [SignerKeyFile testKeyFile]
                map (providerTokenFile . reachedProvider) reached `shouldBe` [Nothing]
        it (name <> " passes the token file the choice names to its write, the file readable and its content never shown") $
            withSystemTempDirectory "token-file" $ \directory -> do
                let tokenFile = directory <> "/token"
                writeFile tokenFile "a-secret-token\n"
                withScenario scenario $ \c -> do
                    (wired, (_, out, err)) <- run c (providerAt "http://provider.invalid"){providerTokenFile = Just tokenFile}
                    reached <- wiredReached wired
                    map (providerTokenFile . reachedProvider) reached `shouldBe` [Just tokenFile]
                    (out <> err) `shouldNotSatisfy` isInfixOf "a-secret-token"
        it (name <> " passes the network time directory the choice names to its write, unread") $
            withScenario scenario $ \c -> do
                (wired, _) <- run c (providerAt "http://provider.invalid"){providerTimeDirectory = Just "a-time-directory"}
                reached <- wiredReached wired
                map (providerTimeDirectory . reachedProvider) reached `shouldBe` [Just "a-time-directory"]
        it (name <> " refuses, in the provider's words and with nothing landed, when the provider cannot be read") $
            withScenario scenario $ \c -> do
                let broken = (caseRuntime c){rtUtxosAt = \_ -> ioError (userError "provider unreachable")}
                wired <- wireWith plainHooks broken (casePayer c)
                (code, out, _) <- caseRun c (wiredScript wired) (providerAt "http://provider.invalid")
                code `shouldBe` exitCodeOf ClientRefusal
                out `shouldSatisfy` ("provider unreachable" `isInfixOf`)
                out `shouldSatisfy` (not . ("the node" `isInfixOf`))
                caseLanded c >>= (`shouldBe` []) . map idText

-- ---------------------------------------------------------------------
-- Time: the window rules as on the node
-- ---------------------------------------------------------------------

returnWindowSpec :: Spec
returnWindowSpec = describe "the window of a return on a provider" $
    it "refuses by name when the clock reads the deadline as reached and the chain's tip does not, before any transaction" $
        withReturn False $ \world c -> do
            advanceClock world 1_000
            (wired, (code, out, _)) <- run c (providerAt "http://provider.invalid")
            code `shouldBe` exitCodeOf ClientRefusal
            wiredReached wired >>= (`shouldBe` 1) . length
            out `shouldSatisfy` ("time-evidence-conflicts" `isInfixOf`)
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
            wiredHanded wired >>= (`shouldBe` []) . map idText
            caseLanded c >>= (`shouldBe` []) . map idText

-- ---------------------------------------------------------------------
-- The evaluation
-- ---------------------------------------------------------------------

evaluationSpec :: Spec
evaluationSpec = describe "an evaluation that refuses a booking on a provider" $
    it "is labelled the local evaluation of the transaction, which is where it happened, and the booking is not handed over" $
        withRegister $ \c -> do
            let base = caseRuntime c
                missing = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xee))))) (TxIx 0)
                refusing' =
                    base
                        { rtTransactions =
                            (rtTransactions base)
                                { -- the premint is evaluated too: only the booking, the transaction of several purposes, is refused
                                  trEvaluate = fmap (\answer -> if Map.size answer > 1 then Map.map (const (Left (UnknownTxIn missing))) answer else answer) . trEvaluate (rtTransactions base)
                                }
                        }
            wired <- wireWith plainHooks refusing' (casePayer c)
            (code, out, _) <- caseRun c (wiredScript wired) (providerAt "http://provider.invalid")
            code `shouldBe` exitCodeOf ClientRefusal
            out `shouldSatisfy` ("refused by the local evaluation of the transaction" `isInfixOf`)
            out `shouldSatisfy` ("the local evaluation refused the booking" `isInfixOf`)
            out `shouldSatisfy` (not . ("the provider's evaluation" `isInfixOf`))
            out `shouldSatisfy` (not . ("the node" `isInfixOf`))
            -- the premint of the hash proof was handed over and landed; the booking was never submitted
            out `shouldSatisfy` ("the booking was not submitted" `isInfixOf`)
            out `shouldSatisfy` (not . ("nothing was submitted; nothing was spent" `isInfixOf`))
            wiredHanded wired >>= (`shouldBe` 1) . length
