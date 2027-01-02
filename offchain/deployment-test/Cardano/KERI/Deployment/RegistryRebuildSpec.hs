{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRebuildSpec
Description : A write that signs in the run rebuilds a body whose validity window closed (#911)

Each command is run whole over its emulated chain, through a write whose signer is slow: at the handovers a spec names, the
chain runs past the last slot of the body it was handed, takes nothing, and the wait for the body ends as Singular's submit
core ends it, with the typed failure of a window that closed ('WaitFailure' of the session confirmation, with the closing
time). The body is a real one, built by the command; what closes it is its own upper slot against the tip the spec moves.
What is observed is what the command handed over, what the chain took, what the command printed, and how it ended.
-}
module Cardano.KERI.Deployment.RegistryRebuildSpec (spec, closedWindow) where

import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..), WriteStopped (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationPublishSettings (..), runAttestationPublishWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Rebuild (ClosedWindowEnd (..), Decision (..), Inclusion (..), closedWindowOf, decide, endOf, keepsInputs, rebuildLimit, rebuildingExpired, shownOffChain)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), accepted, folderAddress, newAttestedWorld, runtimeOf)
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, withSetup)
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryLedgerCommandSpec (
    Case (..),
    idText,
    providerAt,
    withDeploy,
    withRegisterIn,
    withReturn,
 )
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), Scripted, providerOver, receiptField, scriptedFoldWriter, scriptedWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mkBasicTxBody, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Ledger.Val (inject)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Cardano.Node.Client.Submitter (SubmitResult (..))
import Control.Applicative ((<|>))
import Control.Exception (AsyncException (UserInterrupt), SomeException, bracket, catch, throwIO, toException, try)
import Control.Monad (forM_, when)
import Data.Aeson (Value (..), decode)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy.Char8 qualified as BLC
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (JournalEntry (..), OutcomeClass (..), exitCodeOf)
import Singular.CLI.Session (admitSubmissions)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.WaitTypes (WaitFailure (..), WaitStage (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- ---------------------------------------------------------------------
-- A slow signer over an emulated chain
-- ---------------------------------------------------------------------

-- | The upper slot of a transaction's validity, when it has one.
upperOf :: ConwayTx -> Maybe Integer
upperOf tx = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
    SJust (SlotNo upper) -> Just (toInteger upper)
    SNothing -> Nothing

-- | The window that closed: the failure Singular's submit core gives a body that was accepted and that no block took before its last slot.
closedWindow :: ConwayTx -> WaitFailure
closedWindow tx =
    WaitFailure
        { waitStage = SessionConfirmationWait
        , waitTxId = transactionId tx
        , waitElapsed = 31.5
        , waitBound = 600
        , waitClosedAt = Just 1_790_000_030_000
        }

-- | How the wait for one handed body ends, and what the chain does with it.
data Ending
    = -- | the chain takes the body
      Lands
    | -- | the chain takes the body and the wait still ends with the window closed: the node saw nothing of it before the window passed
      LandsThenCloses
    | -- | the chain runs past the body's last slot while it is awaited and takes nothing: the window closed
      Closes
    | -- | the chain takes nothing and the wait ends for another reason, which says nothing of the body's window
      WaitEnds (ConwayTx -> WaitFailure)
    | -- | the chain takes nothing and the provider fails while the body is awaited
      ProviderFails
    | -- | the ledger refuses the body as it is handed over
      LedgerRefuses
    | -- | the temporary directory is one no file can be made in from the hand-over of the body on; the wait then ends as named
      WithoutTemporaryFiles Ending

{- | Run an action and put the temporary directory the environment names back as it was: an ending may name one that does not
exist, and the next run of a spec needs the real one.
-}
restoringTemporaryDirectory :: IO a -> IO a
restoringTemporaryDirectory action = bracket (lookupEnv "TMPDIR") (maybe (unsetEnv "TMPDIR") (setEnv "TMPDIR")) (const action)

{- | What else the chain does when a window closes: outputs the provider no longer shows, and a wallet output that arrives. Both happen while the closed body is awaited,
before the wait ends.
-}
data Stand = Stand
    { standHides :: ConwayTx -> [TxIn]
    -- ^ the outputs the provider shows no more once the wait for the body ended
    , standArrival :: Bool
    -- ^ whether a wallet output much larger than any it holds arrives
    , standBehind :: Bool
    -- ^ whether the first read of outputs after the wait ended is answered as the chain stood before the body was handed over
    }

undisturbed :: Stand
undisturbed = Stand (const []) False False

-- | What the slow signer did with a body it was handed: the body, the tip it was built from and whether the chain took it.
data Handed = Handed
    { handedBody :: ConwayTx
    , handedAtTip :: Integer
    -- ^ the tip when the body was handed over, the one it was built from
    , handedTaken :: Bool
    }

instance Show Handed where
    show h = "handed " <> T.unpack (idOf (handedBody h)) <> " at tip " <> show (handedAtTip h) <> ", valid before " <> show (upperOf (handedBody h))

-- | The body of the handover of this number, the first being zero.
bodyAt :: [Handed] -> Int -> ConwayTx
bodyAt handed n = handedBody (handed !! n)

{- | The runtime of a case with the hand-over replaced: the handovers numbered from zero in the order they happen, and each ends as the
test names. A closed window is the chain running past the body's last slot while the body is awaited, taking nothing.
-}
slowly :: IORef Integer -> Stand -> (Int -> Ending) -> RegistryRuntime -> Addr -> IO (Scripted, IO [Handed])
slowly tip stand endings base payer = do
    counter <- newIORef (0 :: Int)
    handed <- newIORef []
    awaited <- newIORef Map.empty
    hidden <- newIORef Set.empty
    arrived <- newIORef []
    viewBefore <- newIORef Map.empty
    stale <- newIORef Nothing
    let transactions = rtTransactions base
        script :: Scripted
        script _ use =
            use
                ( base
                    { rtOutputs = \refs ->
                        readIORef stale >>= \case
                            -- an older view, once: a provider behind the node that took the body
                            Just old -> writeIORef stale Nothing >> pure (Map.restrictKeys old refs)
                            Nothing -> Map.withoutKeys <$> rtOutputs base refs <*> readIORef hidden
                    , rtUtxosAt = \address -> do
                        found <- rtUtxosAt base address
                        extra <- readIORef arrived
                        pure (if address == payer then found <> extra else found)
                    , rtTransactions =
                        transactions
                            { trSubmit = \tx -> do
                                -- the output that arrived is in view until the next body is handed over: the chain of this spec does not hold it
                                writeIORef arrived []
                                n <- atomicModifyIORef' counter (\k -> (k + 1, k))
                                when (standBehind stand) $ rtOutputs base (tx ^. bodyTxL . inputsTxBodyL) >>= writeIORef viewBefore
                                now <- readIORef tip
                                let kept ending = modifyIORef' awaited (Map.insert (transactionId tx) (ending, tx))
                                    nothingTaken = modifyIORef' handed (<> [Handed tx now False])
                                    taken = modifyIORef' handed (<> [Handed tx now True])
                                let ends = \case
                                        Lands -> taken >> trSubmit transactions tx
                                        LandsThenCloses -> taken >> kept (Left (closedWindow tx)) >> trSubmit transactions tx
                                        Closes -> nothingTaken >> kept (Left (closedWindow tx)) >> pure (Submitted (transactionId tx))
                                        WaitEnds waited -> nothingTaken >> kept (Left (waited tx)) >> pure (Submitted (transactionId tx))
                                        ProviderFails -> nothingTaken >> kept (Right ()) >> pure (Submitted (transactionId tx))
                                        LedgerRefuses -> nothingTaken >> pure (Rejected "the ledger refuses it")
                                        WithoutTemporaryFiles ending -> setEnv "TMPDIR" "/nonexistent/no-temporary-files" >> ends ending
                                ends (endings n)
                            , trObserve = \txId ->
                                readIORef awaited >>= \waits -> case Map.lookup txId waits of
                                    Just (Left waited, tx) -> do
                                        -- the chain runs on while the body is awaited: past its last slot when its window closed
                                        when (isJust (waitClosedAt waited) && waitStage waited == SessionConfirmationWait) $
                                            forM_ (upperOf tx) (\upper -> modifyIORef' tip (max (upper + 1)))
                                        modifyIORef' hidden (Set.union (Set.fromList (standHides stand tx)))
                                        when (standBehind stand) $ readIORef viewBefore >>= writeIORef stale . Just
                                        when (standArrival stand) $
                                            writeIORef arrived [(TxIn (txIdTx tx) (TxIx 99), mkBasicTxOut payer (inject (Coin 5_000_000_000_000)))]
                                        throwIO waited
                                    Just (Right (), _) -> ioError (userError "the provider failed")
                                    Nothing -> pure ()
                            }
                    }
                , payer
                )
    pure (script, readIORef handed)

-- | A command over a chain whose tip a spec moves: how it is run, and what the chain took.
data Ground = Ground
    { groundName :: String
    , groundHandovers :: Int
    -- ^ how many bodies a run that closes nothing hands over
    , groundSteps :: Maybe [T.Text]
    -- ^ the steps of those bodies in order, when the command names them the same on every run
    , groundWith :: forall a. (IORef Integer -> Case -> RegistryRuntime -> IO a) -> IO a
    }

grounds :: [Ground]
grounds =
    [ Ground "deploy" 10 Nothing $ \use' -> withDeploy $ \c -> do
        tip <- newIORef 100_000
        use' tip c (caseRuntime c){rtValidityEnd = (\slot -> EndAt (SlotNo (fromInteger slot + 3_600))) <$> readIORef tip}
    , Ground "register" 2 (Just ["premint", "booking"]) $ \use' -> withRegisterIn $ \world c -> use' (worldTip world) c (caseRuntime c)
    , Ground "return" 1 (Just ["return"]) $ \use' -> withReturn True $ \world c -> use' (worldTip world) c (caseRuntime c)
    , Ground "advance" 1 (Just ["advance"]) withAdvance
    , Ground "attestation publish" 1 (Just ["publication"]) withPublication
    ]

{- | A registry with one booking, so that the command that folds it can be run whole. Its write is the scripted one with what Singular's does to a failure once the node
accepted a body ('admitSubmissions'): there a failure Singular does not know ends the run as partial. Not one of 'grounds': a fold builds nothing again.
-}
foldGround :: Ground
foldGround = Ground "fold" 1 (Just ["fold"]) $ \use' -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newAttestedWorld 1_000
    withSetup world $ \setup -> do
        (registerOpener, _) <- openerOver noFaults world walletAddress
        (registered, booking, _) <- withCurrentDirectory (setupDirectory setup) $ runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = blueprint})
        registered `shouldBe` ExitSuccess
        requestRef <- maybe (fail "the booking printed no output") pure (receiptField "booking-output" booking)
        let fold = (setupFold setup){rfBlueprint = blueprint, rfPending = [T.pack requestRef]}
            plain = runtimeOf noFaults world
        landedBefore <- length <$> accepted world
        let foldCase =
                Case
                    { caseRuntime = plain
                    , casePayer = folderAddress
                    , caseRun = \script _ -> do
                        chain <- readIORef (worldChain world)
                        history <- accepted world
                        session <- sessionOf plain chain history
                        sent <- newIORef []
                        let slow reached use = script reached (\(runtime, payer) -> use (Provided (noting sent runtime) (providerOver session)) payer)
                        withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryFoldWith (worldResolver world) (endingAsSingular (readIORef sent) (scriptedFoldWriter slow)) fold))
                    , caseLanded = drop landedBefore <$> accepted world
                    , caseDirectory = setupDirectory setup
                    }
        use' (worldTip world) foldCase plain

-- | The runtime that keeps the identifier of every body the node accepted.
noting :: IORef [T.Text] -> RegistryRuntime -> RegistryRuntime
noting sent runtime =
    runtime
        { rtTransactions =
            transactions
                { trSubmit = \tx -> do
                    answer <- trSubmit transactions tx
                    case answer of
                        Submitted _ -> modifyIORef' sent (<> [idOf tx])
                        Rejected _ -> pure ()
                    pure answer
                }
        }
  where
    transactions = rtTransactions runtime

-- | A write that ends a failure as Singular's write does: 'admitSubmissions' over the journal it keeps of the bodies the node accepted.
endingAsSingular :: IO [T.Text] -> RegistryWriter -> RegistryWriter
endingAsSingular sent writer tracer command opened provider timeout token body =
    writer tracer command opened provider timeout token body `catch` \(failure :: SomeException) -> do
        identifiers <- sent
        throwIO (admitSubmissions (map submitted identifiers) failure)
  where
    submitted identifier =
        JournalEntry
            { journalCommand = command
            , journalStep = command
            , journalTxId = identifier
            , journalEvent = "submitted"
            , journalDetail = Nothing
            , journalInputs = Nothing
            , journalBody = Nothing
            , journalBodyHash = Nothing
            , journalNetwork = Nothing
            , journalEra = Nothing
            , journalChainPoint = Nothing
            , journalSession = Nothing
            , journalObservedTip = Nothing
            , journalKey = Nothing
            , journalExpect = Nothing
            , journalEdge = Nothing
            , journalRootBefore = Nothing
            , journalRootAfter = Nothing
            , journalTransitions = Nothing
            , journalTime = Nothing
            }

{- | A body that lands at the end of its window while the provider still shows an older view: the wait ends with the window closed and the first view shows
every input unspent, so the body is built again, and the reads of that second build show the inputs gone.
-}
lateSpec :: Spec
lateSpec = describe "#939 a body that landed late, behind the provider's view, is never said not to have been submitted" $ do
    it "says of a booking over a hash proof found on the chain that it may be on the chain" $
        groundWith registerGround $ \tip c runtime -> do
            -- an earlier run whose booking the ledger refused: its premint stays, and the next run books with that proof
            (refusing, _) <- slowly tip undisturbed (\n -> if n == 1 then LedgerRefuses else Lands) runtime (casePayer c)
            _ <- caseRun c refusing (providerAt "http://provider.invalid")
            earlier <- length <$> caseLanded c
            earlier `shouldBe` 1
            (script, handedNow) <- slowly tip behind (const LandsThenCloses) runtime (casePayer c)
            (code, out, err) <- caseRun c script (providerAt "http://provider.invalid")
            handed <- handedNow
            length handed `shouldBe` 1
            err `shouldSatisfy` ("already on the chain, used: the hash proof of this event" `isInfixOf`)
            mayBeOnTheChain (idOf (bodyAt handed 0)) code out err
    it "says the same of a booking over the premint of the run itself" $
        runStanding registerGround behind (\n -> if n == 1 then LandsThenCloses else Lands) $ \ran -> do
            length (ranHanded ran) `shouldBe` 2
            length (ranLanded ran) `shouldBe` 2
            mayBeOnTheChain (idOf (bodyAt (ranHanded ran) 1)) (ranCode ran) (ranOut ran) (ranErr ran)
    it "says the same of a premint" $
        runStanding registerGround behind (\n -> if n == 0 then LandsThenCloses else Lands) $ \ran -> do
            length (ranHanded ran) `shouldBe` 1
            length (ranLanded ran) `shouldBe` 1
            mayBeOnTheChain (idOf (bodyAt (ranHanded ran) 0)) (ranCode ran) (ranOut ran) (ranErr ran)
    it "says the same when the body built again fails and the expired one then shows on the chain" $
        withReturn True $ \_ c -> do
            wallet <- rtUtxosAt (caseRuntime c) (casePayer c)
            (ref, out) <- case wallet of
                held : _ -> pure held
                [] -> fail "the wallet holds nothing"
            asked <- newIORef (0 :: Int)
            handed <- newIORef (0 :: Int)
            let body = mkBasicTx (mkBasicTxBody & inputsTxBodyL .~ Set.singleton ref) :: ConwayTx
                -- behind at the check that lets the body be built again, up to date after the node's refusal
                view _ = atomicModifyIORef' asked (\n -> (n + 1, Map.singleton (if n == 0 then ref else TxIn (txIdTx body) (TxIx 0)) out))
                handOver _ tx = do
                    n <- atomicModifyIORef' handed (\k -> (k + 1, k))
                    if n == 0 then throwIO (closedWindow tx) else throwIO (userError "the node refuses it")
                lagging = (caseRuntime c){rtStaged = False, rtOutputs = view, rtSettle = handOver}
            outcome <- try @SomeException (rebuildingExpired lagging "step" (\rt -> rtSettle rt "step" body))
            either (fmap closedShownOffChain . endOf) (const Nothing) outcome `shouldBe` Just False
            readIORef handed `shouldReturn` 2
    forM_ ["register", "return", "advance"] $ \name ->
        it ("says which body may have spent the inputs when the node refuses the one built again: " <> name) $
            runWith (ground name) (\case 0 -> Closes; 1 -> LedgerRefuses; _ -> Lands) $ \ran -> do
                let expired = idOf (bodyAt (ranHanded ran) 0)
                    sent = idOf (bodyAt (ranHanded ran) 1)
                ranCode ran `shouldBe` exitCodeOf LedgerRefusal
                ranOut ran `shouldSatisfy` ("the ledger refuses it" `isInfixOf`)
                ranOut ran `shouldSatisfy` (T.unpack (mayHaveSpent sent (Just expired)) `isInfixOf`)
    it "keeps the cause the second build stopped on" $
        runStanding registerGround behind (\n -> if n == 1 then LandsThenCloses else Lands) $ \ran ->
            fmap (T.isInfixOf "NotEnoughFunds") (receipted ran "rebuild-stopped-by") `shouldBe` Just True
    -- the creation is the tenth body of a deploy
    it "names the registry that may exist when the node refuses the creation built again" $
        runWith (ground "deploy") (\case 9 -> Closes; 10 -> LedgerRefuses; _ -> Lands) mayExist
    it "names the registry that may exist when the third window of its creation closes" $
        runWith (ground "deploy") (closing [9, 10, 11]) mayExist
    it "names the registry that may exist when the creation landed late and could not be built again" $
        runStanding (ground "deploy") behind (\n -> if n == 9 then LandsThenCloses else Lands) mayExist
  where
    ground name = case [one | one <- grounds, groundName one == name] of
        [one] -> one
        _ -> error ("no ground " <> name)
    receipted ran key =
        let fields = fieldsOf (ranOut ran)
            expected = case KeyMap.lookup "expected" fields of
                Just (Object answered) -> answered
                _ -> KeyMap.empty
         in text fields key <|> text expected key
    mayExist ran = do
        receipted ran "registryCreation" `shouldBe` Just "unknown"
        receipted ran "stateToken" `shouldSatisfy` isJust
        receipted ran "statusCommand" `shouldSatisfy` isJust
    behind = undisturbed{standBehind = True}
    registerGround = ground "register"
    mayBeOnTheChain transaction code out err = do
        let said = out <> err
        said `shouldSatisfy` ("may be on the chain" `isInfixOf`)
        said `shouldSatisfy` ("read the chain for it before running the command again" `isInfixOf`)
        said `shouldSatisfy` (T.unpack transaction `isInfixOf`)
        said `shouldNotSatisfy` ("nothing was submitted" `isInfixOf`)
        said `shouldNotSatisfy` ("nothing was spent" `isInfixOf`)
        said `shouldNotSatisfy` ("was not submitted" `isInfixOf`)
        out `shouldSatisfy` ("\"shown-off-chain\": false" `isInfixOf`)
        code `shouldBe` exitCodeOf Timeout

-- | What is added to the node's refusal of a body that was built to replace an expired one.
mayHaveSpent :: T.Text -> Maybe T.Text -> T.Text
mayHaveSpent sent expired =
    "; transaction "
        <> sent
        <> " was built to replace transaction "
        <> other
        <> ", whose window closed and which may be the one that spent the inputs: look for "
        <> other
        <> " on the chain before running the command again"
  where
    other = fromMaybe "" expired

-- | What a fold says of a body that was handed over and not seen to land: each ending in the class and words Singular has for it.
foldSpec :: Spec
foldSpec = describe "a fold whose body is not seen to land ends as Singular ends it, and builds nothing again" $ do
    it "hands over one body and succeeds when the chain takes it (the control)" $
        runWith foldGround (const Lands) $ \ran -> do
            ranCode ran `shouldBe` ExitSuccess
            length (ranHanded ran) `shouldBe` 1
    forM_ endings $ \(name, ending, class', stage, said) ->
        it name $
            runWith foldGround (const ending) $ \ran -> do
                let fields = fieldsOf (ranOut ran)
                ranCode ran `shouldBe` exitCodeOf class'
                length (ranHanded ran) `shouldBe` 1
                rebuildsOf (ranOut ran) `shouldBe` []
                text fields "stage" `shouldBe` stage
                ranOut ran `shouldSatisfy` (said `isInfixOf`)
                forM_ stage $ \_ -> do
                    text fields "transaction" `shouldBe` Just (idOf (bodyAt (ranHanded ran) 0))
                    number fields "waited-seconds" `shouldSatisfy` isJust
                    number fields "bound-seconds" `shouldBe` Just 600
  where
    open tx = (closedWindow tx){waitClosedAt = Nothing}
    endings =
        [ ("the chain did not show whether a block took it: look for it first", WaitEnds (\tx -> (open tx){waitStage = UndecidedConfirmationWait}), Timeout, Just "session-confirmation", "may be on the chain: look for it on the chain before running the command again")
        , ("its window closed with nothing of it on the chain", Closes, Timeout, Just "session-confirmation", "no block took it before its validity window closed")
        , ("the wait gave up with the window still open", WaitEnds open, Timeout, Just "session-confirmation", "so it may still land: look for it on the chain")
        , ("the node gave no answer for it", WaitEnds (\tx -> (open tx){waitStage = SubmissionWait}), Timeout, Just "submission", "it may or may not have been accepted: look for it on the chain")
        , ("the indexer did not show it", WaitEnds (\tx -> (open tx){waitStage = IndexedConfirmationWait}), Timeout, Just "indexed-confirmation", "did not reach the indexer")
        , ("the provider failed while it was awaited", ProviderFails, Partial, Nothing, "never resubmitted")
        , ("the node refused it", LedgerRefuses, LedgerRefusal, Nothing, "refused by the provider for the ledger")
        ]

-- | An attested registry whose attestation policy is published by the command, once.
withPublication :: (IORef Integer -> Case -> RegistryRuntime -> IO a) -> IO a
withPublication use' = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newAttestedWorld 1_000
    withSystemTempDirectory "rebuild-publication" $ \scratch -> do
        let work = scratch <> "/work"
        createDirectory work
        landedBefore <- length <$> accepted world
        let plain = runtimeOf noFaults world
            settings =
                AttestationPublishSettings
                    { apBlueprint = blueprint
                    , apProvider = testProvider 42
                    , apSigner = SignerKeyFile testKeyFile
                    , apConfirmTimeout = Nothing
                    , apTrace = noTraceRequest
                    , apRegistry = worldToken world
                    , apReferenceOut = work <> "/attestation-reference.json"
                    }
            publishCase =
                Case
                    { caseRuntime = plain
                    , casePayer = walletAddress
                    , caseRun = \script _ -> withCurrentDirectory work (runCaptured (runAttestationPublishWith (worldResolver world) (scriptedWriter script) settings))
                    , caseLanded = drop landedBefore <$> accepted world
                    , caseDirectory = work
                    }
        use' (worldTip world) publishCase plain{rtValidityEnd = (\slot -> EndAt (SlotNo (fromInteger slot + 3_600))) <$> readIORef (worldTip world)}

{- | An attested registry whose one identity was booked and folded, so that its checkpoint can be advanced with the matched rotation: the advance command is run whole over a session of the chain as it stands when it starts. The window of an
 advance is the runtime's, so it is made from the tip the spec moves.
-}
withAdvance :: (IORef Integer -> Case -> RegistryRuntime -> IO a) -> IO a
withAdvance use' = do
    attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newAttestedWorld 1_000
    withSetup world $ \setup -> do
        rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        (registerOpener, _) <- openerOver noFaults world walletAddress
        (registered, booking, _) <- withCurrentDirectory (setupDirectory setup) $ runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = attested, rgKliExport = rotation})
        registered `shouldBe` ExitSuccess
        requestRef <- maybe (fail "the booking printed no output") pure (receiptField "booking-output" booking)
        let fold = (setupFold setup){rfBlueprint = attested}
            plain = runtimeOf noFaults world
        chain0 <- readIORef (worldChain world)
        history0 <- accepted world
        session0 <- sessionOf plain chain0 history0
        let foldScript _ use = use (Provided plain (providerOver session0)) folderAddress
        (folded, _, _) <- withCurrentDirectory (setupDirectory setup) $ runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter foldScript) fold{rfPending = [T.pack requestRef]})
        folded `shouldBe` ExitSuccess
        landedBefore <- length <$> accepted world
        let settings =
                RegistryAdvanceSettings
                    { raProvider = rfProvider fold
                    , raBlueprint = attested
                    , raSigner = rfSigner fold
                    , raConfirmTimeout = rfConfirmTimeout fold
                    , raTrace = noTraceRequest
                    , raRegistry = rfRegistry fold
                    , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                    , raRotationExport = rotation
                    }
            advanceCase =
                Case
                    { caseRuntime = plain
                    , casePayer = walletAddress
                    , caseRun = \script _ -> do
                        chain <- readIORef (worldChain world)
                        history <- accepted world
                        session <- sessionOf plain chain history
                        let slow reached use = script reached (\(runtime, payer) -> use (Provided runtime (providerOver session)) payer)
                        withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryAdvanceWith (worldResolver world) (scriptedFoldWriter slow) settings))
                    , caseLanded = drop landedBefore <$> accepted world
                    , caseDirectory = setupDirectory setup
                    }
        use' (worldTip world) advanceCase plain{rtValidityEnd = (\slot -> EndAt (SlotNo (fromInteger slot + 3_600))) <$> readIORef (worldTip world)}

-- | One run of a command with the endings of the handovers named.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranHanded :: [Handed]
    , ranLanded :: [ConwayTx]
    }

runWith :: Ground -> (Int -> Ending) -> (Ran -> IO a) -> IO a
runWith ground = runStanding ground undisturbed

-- | One run with what else the chain does when a window closes.
runStanding :: Ground -> Stand -> (Int -> Ending) -> (Ran -> IO a) -> IO a
runStanding ground stand endings use' = groundWith ground $ \tip c runtime -> do
    (script, handedNow) <- slowly tip stand endings runtime (casePayer c)
    (code, out, err) <- restoringTemporaryDirectory (caseRun c script (providerAt "http://provider.invalid"))
    handed <- handedNow
    landed <- caseLanded c
    use' Ran{ranCode = code, ranOut = out, ranErr = err, ranHanded = handed, ranLanded = landed}

-- | The windows closing at the handovers the list names; every other handover lands.
closing :: [Int] -> Int -> Ending
closing named n = if n `elem` named then Closes else Lands

-- | The entries of the receipt's list of rebuilds, as the fields they carry.
rebuildsOf :: String -> [KeyMap.KeyMap Value]
rebuildsOf out = case decode (BLC.pack out) of
    Just (Object fields) | Just (Array entries) <- KeyMap.lookup "rebuilds" fields -> [entry | Object entry <- toList entries]
    _ -> []

-- | The fields of a receipt.
fieldsOf :: String -> KeyMap.KeyMap Value
fieldsOf out = case decode (BLC.pack out) of
    Just (Object fields) -> fields
    _ -> KeyMap.empty

-- | A receipt value with one transaction's identifier written in place of another's, so that two runs whose bodies differ can be compared.
replaced :: T.Text -> T.Text -> Value -> Value
replaced old new = \case
    String said -> String (T.replace old new said)
    other -> other

text :: KeyMap.KeyMap Value -> T.Text -> Maybe T.Text
text entry key = case KeyMap.lookup (Key.fromText key) entry of
    Just (String value) -> Just value
    _ -> Nothing

number :: KeyMap.KeyMap Value -> T.Text -> Maybe Integer
number entry key = case KeyMap.lookup (Key.fromText key) entry of
    Just (Number n) -> Just (truncate n)
    _ -> Nothing

idOf :: ConwayTx -> T.Text
idOf = renderTransactionId . transactionId

inputsOf :: ConwayTx -> [String]
inputsOf tx = map show (toList (tx ^. bodyTxL . inputsTxBodyL))

-- | The steps a run of a command hands bodies for, in order: the command's own, or the ones its receipt lists.
stepsOf :: Ground -> String -> [T.Text]
stepsOf ground out = case groundSteps ground of
    Just steps -> steps
    Nothing -> case decode (BLC.pack out) of
        Just (Object fields) | Just (Array steps) <- KeyMap.lookup "steps" fields -> [step | String step <- toList steps]
        _ -> []

-- | The window of a body is open at the tip it was built from: it has an upper bound, and that bound is after the tip.
openAtItsTip :: Handed -> Bool
openAtItsTip h = maybe False (> handedAtTip h) (upperOf (handedBody h))

spec :: Spec
spec = do
    decisionSpec
    viewSpec
    stagedSpec
    commandsSpec
    lateSpec
    foldSpec

-- | What ends a step as a rebuild and what ends it as it is: a table, each row by the rebuilds the body already had and the failure that ended the step.
decisionSpec :: Spec
decisionSpec = describe "#911 which failures rebuild a body" $ do
    let closed = closedWindow (mkBasicTx mkBasicTxBody)
        quiet = closed{waitClosedAt = Nothing}
        table =
            [ ("a closed window, no rebuild yet", 0, toException closed, Rebuild)
            , ("a closed window, one rebuild made", 1, toException closed, Rebuild)
            , ("a closed window, two rebuilds made", 2, toException closed, Stop)
            , ("a closed window carried as the stop of the write path", 0, toException (WriteStopped (toException closed)), Rebuild)
            , ("a closed window carried as the stop of the write path, two rebuilds made", 2, toException (WriteStopped (toException closed)), Stop)
            , ("a confirmation wait that gave up with the window still open", 0, toException quiet, Stop)
            , ("a closed window after which the chain showed neither that the body landed nor that it did not", 0, toException quiet{waitStage = UndecidedConfirmationWait}, Stop)
            , ("that undecided wait carried as the stop of the write path", 0, toException (WriteStopped (toException quiet{waitStage = UndecidedConfirmationWait})), Stop)
            , ("an undecided wait that kept the time its window closed", 0, toException closed{waitStage = UndecidedConfirmationWait}, Stop)
            , ("the wait for the node's answer", 0, toException closed{waitStage = SubmissionWait}, Stop)
            , ("the wait for the indexer", 0, toException closed{waitStage = IndexedConfirmationWait}, Stop)
            , ("a failure of the provider", 0, toException (userError "the provider failed"), Stop)
            , ("an interrupt", 0, toException UserInterrupt, Stop)
            ]
    forM_ table $ \(label, done, failure, expected) ->
        it label $ decide done failure `shouldBe` expected
    it "allows two rebuilds of a body" $ rebuildLimit `shouldBe` 2

-- | What a fresh view of the chain allows: a body is shown off the chain by an unspent input, and built again only when every input it spends is unspent.
viewSpec :: Spec
viewSpec = describe "#911 what a view of the chain lets a closed window become" $ do
    let ref n = TxIn (txIdTx (mkBasicTx mkBasicTxBody :: ConwayTx)) (TxIx n)
        spent = Set.fromList [ref 1, ref 2]
    it "an unspent input shows the body off the chain" $ shownOffChain (OffChain [ref 1]) `shouldBe` True
    it "the first output live shows it on the chain" $ shownOffChain OnChain `shouldBe` False
    it "neither the first output nor an input live shows nothing" $ shownOffChain Undetermined `shouldBe` False
    it "every input unspent lets it be built again" $ keepsInputs spent (OffChain [ref 1, ref 2]) `shouldBe` True
    it "an input spent by another transaction does not" $ keepsInputs spent (OffChain [ref 2]) `shouldBe` False
    it "the first output live does not" $ keepsInputs spent OnChain `shouldBe` False
    it "an undetermined view does not" $ keepsInputs spent Undetermined `shouldBe` False

-- | A run that only stages its bodies hands none over: whatever it is given, the step is run once and its failure stands.
stagedSpec :: Spec
stagedSpec = describe "#911 a staged run keeps its behaviour" $ do
    let bodyOver ref = mkBasicTx (mkBasicTxBody & inputsTxBodyL .~ Set.singleton ref) :: ConwayTx
        stepOver calls body rt = modifyIORef' calls (+ 1) >> rtSettle rt "step" body
        withLiveInput use = withReturn True $ \_ c -> do
            wallet <- rtUtxosAt (caseRuntime c) (casePayer c)
            case wallet of
                (ref, _) : _ -> use c (bodyOver ref)
                [] -> expectationFailure "the wallet holds nothing"
    it "runs its step once and lets a closed window pass as the failure it is" $
        withLiveInput $ \c body -> do
            calls <- newIORef (0 :: Int)
            let staged = (caseRuntime c){rtStaged = True, rtSettle = \_ tx -> throwIO (closedWindow tx)}
            outcome <- try @SomeException (rebuildingExpired staged "step" (stepOver calls body))
            either (fmap waitTxId . closedWindowOf) (const Nothing) outcome `shouldBe` Just (transactionId body)
            readIORef calls `shouldReturn` 1
    it "runs the same step three times when the run is not staged, its inputs are unspent and every window closes: the control" $
        withLiveInput $ \c body -> do
            calls <- newIORef (0 :: Int)
            let signing = (caseRuntime c){rtStaged = False, rtSettle = \_ tx -> throwIO (closedWindow tx)}
            outcome <- try @SomeException (rebuildingExpired signing "step" (stepOver calls body))
            either (fmap (waitTxId . closedWaited) . endOf) (const Nothing) outcome `shouldBe` Just (transactionId body)
            either (fmap closedShownOffChain . endOf) (const Nothing) outcome `shouldBe` Just True
            readIORef calls `shouldReturn` (rebuildLimit + 1)

    it "does not hand a body built again over other inputs, which could land beside the expired one" $
        withLiveInput $ \c body -> do
            handed <- newIORef (0 :: Int)
            builds <- newIORef (0 :: Int)
            rebuilds <- newIORef (0 :: Int)
            let other = bodyOver (TxIn (txIdTx body) (TxIx 99))
                signing =
                    (caseRuntime c)
                        { rtStaged = False
                        , rtSettle = \_ tx -> modifyIORef' handed (+ 1) >> throwIO (closedWindow tx)
                        , rtRebuilt = \_ -> modifyIORef' rebuilds (+ 1)
                        }
                step rt = do
                    n <- atomicModifyIORef' builds (\k -> (k + 1, k))
                    rtSettle rt "step" (if n == 0 then body else other)
            outcome <- try @SomeException (rebuildingExpired signing "step" step)
            either (fmap closedShownOffChain . endOf) (const Nothing) outcome `shouldBe` Just True
            readIORef builds `shouldReturn` 2
            readIORef handed `shouldReturn` 1
            readIORef rebuilds `shouldReturn` 0

commandsSpec :: Spec
commandsSpec = describe "#911 a write that signs in the run rebuilds a body whose window closed" $
    forM_ grounds $ \ground -> describe (groundName ground) $ do
        it "hands over nothing more and ends as before when no window closes (the control)" $
            runWith ground (const Lands) $ \ran -> do
                ranCode ran `shouldBe` ExitSuccess
                length (ranHanded ran) `shouldBe` groundHandovers ground
                length (ranLanded ran) `shouldBe` groundHandovers ground
                rebuildsOf (ranOut ran) `shouldBe` []
                ranErr ran `shouldNotSatisfy` ("rebuilt from the tip" `isInfixOf`)
        it "rebuilds the first body once when its window closed, from the tip as it then was, and the run completes as the control does" $
            runWith ground (closing [0]) $ \ran -> do
                ranCode ran `shouldBe` ExitSuccess
                let handed = ranHanded ran
                    expired = bodyAt handed 0
                    sent = bodyAt handed 1
                -- one more body was handed than the run holds, and the chain took every one but the expired
                length handed `shouldBe` groundHandovers ground + 1
                map handedTaken handed `shouldBe` False : replicate (groundHandovers ground) True
                length (ranLanded ran) `shouldBe` groundHandovers ground
                map idText (ranLanded ran) `shouldNotSatisfy` (idText expired `elem`)
                -- the rebuilt body takes the expired one's place: the same inputs, a different transaction
                idOf sent `shouldNotBe` idOf expired
                inputsOf sent `shouldBe` inputsOf expired
                -- the tip ran past the expired body's last slot; the rebuilt body is open at that tip, and so is every body at the tip it was built from
                forM_ (upperOf expired) $ \upper -> handedAtTip (handed !! 1) `shouldSatisfy` (> upper)
                (handed !! 1) `shouldSatisfy` openAtItsTip
                forM_ handed (`shouldSatisfy` openAtItsTip)
                -- nothing is handed twice: every body handed is a different transaction
                length (Set.toList (Set.fromList (map (idOf . handedBody) handed))) `shouldBe` length handed
        it "names the rebuild at the terminal and in the receipt: the step, how many, the closed window, the new one, the expired body and the one sent" $
            runWith ground (closing [0]) $ \ran -> do
                let handed = ranHanded ran
                    expired = bodyAt handed 0
                    sent = bodyAt handed 1
                    firstStep = take 1 (stepsOf ground (ranOut ran))
                firstStep `shouldSatisfy` (not . null)
                case rebuildsOf (ranOut ran) of
                    [entry] -> do
                        number entry "count" `shouldBe` Just 1
                        text entry "expired" `shouldBe` Just (idOf expired)
                        text entry "sent" `shouldBe` Just (idOf sent)
                        fmap (: []) (text entry "step") `shouldBe` Just firstStep
                        upperOf expired `shouldSatisfy` isJust
                        upperOf sent `shouldSatisfy` isJust
                        number entry "expired-valid-before-slot" `shouldBe` upperOf expired
                        number entry "sent-valid-before-slot" `shouldBe` upperOf sent
                        number entry "closed-at-ms" `shouldBe` Just 1_790_000_030_000
                    other -> expectationFailure ("the receipt names " <> show (length other) <> " rebuilds, not one")
                let said = filter (T.unpack (idOf expired) `isInfixOf`) (lines (ranErr ran))
                length said `shouldBe` 1
                forM_ said $ \line -> do
                    line `shouldSatisfy` (T.unpack (idOf sent) `isInfixOf`)
                    forM_ firstStep $ \step -> line `shouldSatisfy` (T.unpack step `isInfixOf`)
                    upperOf expired `shouldSatisfy` isJust
                    upperOf sent `shouldSatisfy` isJust
                    forM_ (upperOf expired) $ \upper -> line `shouldSatisfy` (("valid before slot " <> show upper) `isInfixOf`)
                    forM_ (upperOf sent) $ \upper -> line `shouldSatisfy` (("valid before slot " <> show upper) `isInfixOf`)
        it "rebuilds a body twice and hands the third, which lands" $
            runWith ground (closing [0, 1]) $ \ran -> do
                ranCode ran `shouldBe` ExitSuccess
                map handedTaken (ranHanded ran) `shouldBe` [False, False] <> replicate (groundHandovers ground) True
                map (`number` "count") (rebuildsOf (ranOut ran)) `shouldBe` [Just 1, Just 2]
                forM_ (ranHanded ran) (`shouldSatisfy` openAtItsTip)
        it "ends as it does today when the third window closes too, after handing three bodies for the step and no more, and says the two rebuilds that came before" $
            runWith ground (closing [0, 1, 2]) $ \ran -> do
                ranCode ran `shouldBe` exitCodeOf Timeout
                length (ranHanded ran) `shouldBe` 3
                ranLanded ran `shouldBe` []
                ranOut ran `shouldSatisfy` ("saw no block take it" `isInfixOf`)
                ranOut ran `shouldSatisfy` ("the provider shows an input it spends as still unspent" `isInfixOf`)
                ranOut ran `shouldSatisfy` ("look for the transaction on the chain before running the command again" `isInfixOf`)
                ranOut ran `shouldNotSatisfy` ("nothing was spent" `isInfixOf`)
                map (`number` "count") (rebuildsOf (ranOut ran)) `shouldBe` [Just 1, Just 2]
                map (`text` "expired") (rebuildsOf (ranOut ran)) `shouldBe` map (Just . idOf . bodyAt (ranHanded ran)) [0, 1]
                map (`text` "sent") (rebuildsOf (ranOut ran)) `shouldBe` map (Just . idOf . bodyAt (ranHanded ran)) [1, 2]
        it "says of a wait left undecided that the transaction may be on the chain, to look for it before running again, and nothing of it not being there" $
            runWith ground (const (WaitEnds undecided)) $ \ran -> do
                ranCode ran `shouldBe` exitCodeOf Timeout
                length (ranHanded ran) `shouldBe` 1
                rebuildsOf (ranOut ran) `shouldBe` []
                ranOut ran `shouldSatisfy` ("may be on the chain: look for it on the chain before running the command again" `isInfixOf`)
                ranOut ran `shouldSatisfy` (T.unpack (idOf (bodyAt (ranHanded ran) 0)) `isInfixOf`)
                ranOut ran `shouldNotSatisfy` ("nothing was spent" `isInfixOf`)
                ranOut ran `shouldNotSatisfy` ("not on the chain" `isInfixOf`)
        describe "a wait that ends for another reason is not a closed window" $ do
            forM_ otherEndings $ \(label, ending, code) ->
                it ("hands over one body and ends as before when " <> label) $
                    runWith ground (const ending) $ \ran -> do
                        ranCode ran `shouldBe` code
                        length (ranHanded ran) `shouldBe` 1
                        rebuildsOf (ranOut ran) `shouldBe` []
                        ranErr ran `shouldNotSatisfy` ("rebuilt from the tip" `isInfixOf`)
        describe "a body whose window closed is not rebuilt unless the chain shows it off with every input unspent" $ do
            forM_ notShownOff $ \(label, stand, ending, landed) ->
                it ("hands over one body and ends saying it could not be shown off the chain when " <> label) $
                    runStanding ground stand (const ending) $ \ran -> do
                        ranCode ran `shouldBe` exitCodeOf Timeout
                        length (ranHanded ran) `shouldBe` 1
                        length (ranLanded ran) `shouldBe` (if landed then 1 else 0)
                        rebuildsOf (ranOut ran) `shouldBe` []
                        ranErr ran `shouldNotSatisfy` ("rebuilt from the tip" `isInfixOf`)
                        -- what is said is what is known: not seen, its window closed, and it may be on the chain
                        ranOut ran `shouldSatisfy` ("may be on the chain" `isInfixOf`)
                        ranOut ran `shouldSatisfy` ("read the chain for it before running the command again" `isInfixOf`)
                        ranOut ran `shouldNotSatisfy` ("saw no block take it" `isInfixOf`)
                        ranOut ran `shouldSatisfy` ("\"shown-off-chain\": false" `isInfixOf`)
                        ranOut ran `shouldNotSatisfy` ("the provider shows an input it spends as still unspent" `isInfixOf`)
            it "hands over one body and ends without a rebuild when an input of it was spent by another transaction, the others still unspent" $
                runStanding ground undisturbed{standHides = \tx -> take 1 (toList (tx ^. bodyTxL . inputsTxBodyL))} (closing [0]) $ \ran -> do
                    ranCode ran `shouldBe` exitCodeOf Timeout
                    length (ranHanded ran) `shouldBe` 1
                    rebuildsOf (ranOut ran) `shouldBe` []
                    ranErr ran `shouldNotSatisfy` ("rebuilt from the tip" `isInfixOf`)
            it "rebuilds with the inputs of the expired body when a much larger wallet output arrived while it was awaited" $
                runStanding ground undisturbed{standArrival = True} (closing [0]) $ \ran -> do
                    ranCode ran `shouldBe` ExitSuccess
                    let handed = ranHanded ran
                    length handed `shouldBe` groundHandovers ground + 1
                    inputsOf (bodyAt handed 1) `shouldBe` inputsOf (bodyAt handed 0)
                    forM_ handed $ \h -> [ix | TxIn _ ix <- toList (handedBody h ^. bodyTxL . inputsTxBodyL), ix == TxIx 99] `shouldBe` []
        describe "a run that ends for any other reason after a rebuild keeps its rebuilds in the receipt, and ends as it would have" $ do
            -- the same failure met with no rebuild before it is what the receipt must still say
            let keeps label control rebuilt code =
                    it label $
                        runWith ground control $ \plainly ->
                            runWith ground rebuilt $ \ran -> do
                                ranCode plainly `shouldBe` code
                                ranCode ran `shouldBe` code
                                map (`number` "count") (rebuildsOf (ranOut ran)) `shouldBe` [Just 1]
                                let awaitedIn = idOf . handedBody . last . ranHanded
                                    renamed = replaced (awaitedIn plainly) (awaitedIn ran)
                                    without = KeyMap.delete "rebuilds" (fieldsOf (ranOut ran))
                                    -- a refused body that replaced an expired one says so, and says nothing else differently
                                    alsoSaid = case (code == exitCodeOf LedgerRefusal, rebuildsOf (ranOut ran)) of
                                        (True, [entry]) | text entry "sent" == Just (awaitedIn ran) -> \case
                                            String said -> String (said <> mayHaveSpent (awaitedIn ran) (text entry "expired"))
                                            other -> other
                                        _ -> id
                                without `shouldBe` KeyMap.mapWithKey (\key -> (if key == "reason" then alsoSaid else id) . renamed) (fieldsOf (ranOut plainly))
            forM_ (otherEndings <> [("the ledger refuses the body", LedgerRefuses, exitCodeOf LedgerRefusal)]) $ \(label, ending, code) -> do
                keeps ("when, on the rebuilt body, " <> label) (const ending) (\n -> if n == 0 then Closes else ending) code
                when (groundHandovers ground > 1) $
                    keeps
                        ("when, at the step after the rebuilt one, " <> label)
                        (\n -> if n == 0 then Lands else ending)
                        (\case 0 -> Closes; 1 -> Lands; _ -> ending)
                        code
            -- what is said of a wait that gave up takes no temporary file: the run ends the same where none can be made
            let unseen = WithoutTemporaryFiles (WaitEnds (closedWindowFor Nothing))
            keeps "when, on the rebuilt body, the wait gave up with the window still open and no temporary file can be made" (const unseen) (\n -> if n == 0 then Closes else unseen) (exitCodeOf Timeout)
            when (groundHandovers ground > 1) $
                keeps
                    "when, at the step after the rebuilt one, the wait gave up with the window still open and no temporary file can be made"
                    (\n -> if n == 0 then Lands else unseen)
                    (\case 0 -> Closes; 1 -> Lands; _ -> unseen)
                    (exitCodeOf Timeout)
        when (groundHandovers ground > 1) $ do
            it "rebuilds a later body without handing again what the chain already took" $
                runWith ground (closing [1]) $ \ran -> do
                    ranCode ran `shouldBe` ExitSuccess
                    let handed = ranHanded ran
                    map handedTaken handed `shouldBe` True : False : replicate (groundHandovers ground - 1) True
                    length (ranLanded ran) `shouldBe` groundHandovers ground
                    -- the first body is handed once, and the rebuilt one is not the first again
                    length (filter ((== idOf (bodyAt handed 0)) . idOf . handedBody) handed) `shouldBe` 1
                    map (`number` "count") (rebuildsOf (ranOut ran)) `shouldBe` [Just 1]
                    forM_ (ranHanded ran) (`shouldSatisfy` openAtItsTip)
            it "gives each body its own two rebuilds: a second step rebuilds after the first used both" $
                runWith ground (closing [0, 1, 3]) $ \ran -> do
                    ranCode ran `shouldBe` ExitSuccess
                    let handed = ranHanded ran
                        steps = stepsOf ground (ranOut ran)
                    map handedTaken handed `shouldBe` [False, False, True, False] <> replicate (groundHandovers ground - 1) True
                    length (ranLanded ran) `shouldBe` groundHandovers ground
                    map (`number` "count") (rebuildsOf (ranOut ran)) `shouldBe` [Just 1, Just 2, Just 1]
                    map (`text` "step") (rebuildsOf (ranOut ran)) `shouldBe` map (Just . (steps !!)) [0, 0, 1]
                    map (`text` "expired") (rebuildsOf (ranOut ran)) `shouldBe` map (Just . idOf . bodyAt handed) [0, 1, 3]
  where
    notShownOff =
        [ ("the body landed and its first output is still unspent", undisturbed, LandsThenCloses, True)
        , ("the body landed and its first output was spent before the wait ended", undisturbed{standHides = \tx -> [TxIn (txIdTx tx) (TxIx 0)]}, LandsThenCloses, True)
        ]
    otherEndings =
        [ ("the wait gave up with the window still open", WaitEnds (closedWindowFor Nothing), exitCodeOf Timeout)
        , ("the wait for the node's answer gave up", WaitEnds (\tx -> (closedWindowFor Nothing tx){waitStage = SubmissionWait}), exitCodeOf Timeout)
        , ("the wait for the indexer gave up", WaitEnds (\tx -> (closedWindowFor (Just 1) tx){waitStage = IndexedConfirmationWait}), exitCodeOf Timeout)
        , ("the provider fails while the body is awaited", ProviderFails, exitCodeOf Partial)
        , ("the window closed and the chain did not show whether a block took the body", WaitEnds undecided, exitCodeOf Timeout)
        ]
    undecided tx = (closedWindowFor Nothing tx){waitStage = UndecidedConfirmationWait}
    closedWindowFor closedAt tx = (closedWindow tx){waitElapsed = 600, waitClosedAt = closedAt}
