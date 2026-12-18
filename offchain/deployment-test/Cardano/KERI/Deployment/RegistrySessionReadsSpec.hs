{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySessionReadsSpec
Description : what a registry command takes from the outputs, parameters and time a provider session gives it

The session is a stand-in that holds only what a test gives it, so every
expectation is about what ckeri does with a provider's answers: which
queries it asks, which answers it refuses by name, and what the evaluation
of a transaction reads. The service's own wire is not under test here.
-}
module Cardano.KERI.Deployment.RegistrySessionReadsSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.RecordedHistory (refusing)
import Cardano.KERI.Deployment.Registry.Chain (
    Observation (..),
    Refusal (..),
    RegistryRuntime (..),
    bookingWindow,
    txInOfReference,
 )
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Register (RegisterFailure (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.SessionReads (Acquire, SessionFailure (..), SessionReads (..), chainedOver, checkingAddresses, sessionReads)
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    loadExport,
    newAttestedWorld,
    registerRequestOf,
    runtimeOf,
    submissionsMade,
 )
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults)
import Cardano.KERI.Deployment.TestNetworkTime (TestNetwork (..), testNetworkTime)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), transactionId)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Plutus.Evaluate (evalTxExUnits)
import Cardano.Ledger.Api.PParams (
    ppMaxTxExUnitsL,
 )
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (..), ProtVer (..), TxIx (..), natVersion)
import Cardano.Ledger.Binary (decodeFull')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, ppProtocolVersionL)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.Data (Datum (..), makeBinaryData)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult, SlotNo (..))
import Cardano.Slotting.EpochInfo (fixedEpochInfo)
import Cardano.Slotting.Slot (EpochSize (..))
import Cardano.Slotting.Time (SystemStart (..), mkSlotLength)
import Control.Exception (try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Function ((&))
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Time (UTCTime (..), addUTCTime, fromGregorian)
import Data.Word (Word8)
import Lens.Micro ((.~), (^.))
import Paths_cardano_keri (getDataFileName)
import Singular.Registry.ChainedView (StagedTransaction (..))
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (OutputQuery (..), Session (..), TipObservation (..))
import Singular.Registry.LedgerProvider qualified as Provider (Network (..), ReadFailure (..))
import Singular.Registry.NetworkTime (
    NetworkTime,
    NetworkTimeFailure (..),
    slotStartMs,
    validateNetworkTime,
 )
import Singular.Registry.TimeSource (TimeSource (..), loadPinnedSource)
import Test.Hspec

spec :: Spec
spec = describe "what a registry command takes from a provider session" $ do
    outputsAtAddressSpec
    outputsUnderReferencesSpec
    observationSpec
    evaluationSpec

-- ---------------------------------------------------------------------
-- The outputs at an address
-- ---------------------------------------------------------------------

outputsAtAddressSpec :: Spec
outputsAtAddressSpec = describe "the outputs at an address" $ do
    it "are refused by name when the output at another address is one an earlier staged transaction of the run spends: the provider's own answer is checked before the staged view" $ do
        time <- preprodTime
        parameters <- preprodParameters
        let elsewhere = (reference 0x11 1, mkBasicTxOut (scriptAddress 0xb1) (MaryValue (Coin 3_000_000) (MultiAsset Map.empty)))
            staged = StagedTransaction{stagedBody = spendingInputs [fst elsewhere], stagedSpentOutputs = [elsewhere], stagedReferenceOutputs = []}
            session =
                stubSession parameters time $ \case
                    AtAddress _ -> Right [elsewhere]
                    other -> Left (Provider.BackendReadFailure ("the stub answers no " <> T.pack (show other)))
            reads' = sessionReads (chainedOver (pure [staged]) (\body -> body (checkingAddresses session))) (pure 0)
        outcome <- try @SessionFailure (readUtxosAt reads' addressA)
        outcome `shouldBe` Left (OutputAtAnotherAddress (fst elsewhere) (scriptAddress 0xb1))

-- ---------------------------------------------------------------------
-- The outputs under exact references
-- ---------------------------------------------------------------------

outputsUnderReferencesSpec :: Spec
outputsUnderReferencesSpec = describe "the outputs under exact references" $ do
    it "are the live ones, one read of each reference in order and no other query: three of five references are held" $ do
        let held = Map.fromList [(reference 0x11 0, plain 5_000_000), (reference 0x11 1, tokened), (reference 0x22 1, plain 3_000_000)]
            wanted = [reference 0x11 0, reference 0x11 1, reference 0x22 1, reference 0x33 0, reference 0x44 0]
        (reads', asked, sessions) <- exactReads (pure held)
        found <- readOutputs reads' (Set.fromList (reverse wanted))
        found `shouldBe` held
        readIORef asked >>= (`shouldBe` map AtTxIn wanted)
        readIORef sessions >>= (`shouldBe` 1)
    it "ask nothing for no references: no session is acquired" $ do
        (reads', asked, sessions) <- exactReads (pure Map.empty)
        readOutputs reads' Set.empty >>= (`shouldBe` Map.empty)
        readIORef asked >>= (`shouldBe` [])
        readIORef sessions >>= (`shouldBe` 0)
    it "leave a reference the session names as missing out of the answer, whatever the reason: the output is spent, never existed, or its transaction lacks the index" $ do
        (reads', asked, _) <- exactReads (pure Map.empty)
        readOutputs reads' (Set.fromList [reference 0x55 2]) >>= (`shouldBe` Map.empty)
        readIORef asked >>= (`shouldBe` [AtTxIn (reference 0x55 2)])
    it "are refused, naming the failure, when the session fails the read of one reference for another reason than a missing output (the control of the one above)" $ do
        time <- preprodTime
        parameters <- preprodParameters
        let conflict = reference 0x44 0
            session =
                stubSession parameters time $ \case
                    AtTxIn r | r == conflict -> Left (Provider.ConflictingOutput r)
                    AtTxIn r -> Left (Provider.MissingOutput r)
                    other -> Left (Provider.BackendReadFailure ("the stub answers no " <> T.pack (show other)))
            reads' = sessionReads (\body -> body session) (pure 0)
        outcome <- try @SessionFailure (readOutputs reads' (Set.fromList [reference 0x11 0, conflict]))
        outcome `shouldBe` Left (ProviderReadFailed (Provider.ConflictingOutput conflict))
    it "reach a booking as the refusal reference-outputs-missing, naming the reference, when the provider does not hold a published output, and nothing is sent" $ do
        world <- newAttestedWorld 1_000
        export <- loadExport "kli-export-single.cesr"
        let gone = txInOfReference (scriptOutput (recordApplication (deployedRecord (worldDeployed world))))
        (throughProvider, asked, _) <- exactReads (pure Map.empty)
        (throughWorld, _, _) <- exactReads (chainOutputs <$> readIORef (worldChain world))
        -- every other reference is answered from the world's chain, as the session of a node would; the published output is asked of the provider, which does not hold it
        let outputsOfRun refs = do
                held <- readOutputs throughWorld (Set.delete gone refs)
                missing <- readOutputs throughProvider (Set.intersection (Set.singleton gone) refs)
                pure (Map.union held missing)
        sent0 <- submissionsMade world
        outcome <- registerRegistration ((runtimeOf noFaults world){rtOutputs = outputsOfRun}) (\_ -> pure ()) (registerRequestOf world export)
        outcome `shouldBe` Left (RegisterRefused (ReferenceOutputsMissing [gone]))
        readIORef asked >>= (`shouldBe` [AtTxIn gone])
        submissionsMade world >>= (`shouldBe` sent0)

{- | The reads over a session that holds what the action gives it: the queries it is asked, in order, and the number of sessions acquired. An exact
reference it does not hold is answered as a missing output.
-}
exactReads :: IO (Map TxIn (TxOut ConwayEra)) -> IO (SessionReads, IORef [OutputQuery], IORef Int)
exactReads chainNow = do
    time <- preprodTime
    parameters <- preprodParameters
    asked <- newIORef []
    sessions <- newIORef (0 :: Int)
    let session =
            (stubSession parameters time (const (Left (Provider.BackendReadFailure "the outputs are read from the chain the test holds"))))
                { outputs = \query -> do
                    modifyIORef' asked (<> [query])
                    chain <- chainNow
                    pure $ case query of
                        AtTxIn r -> maybe (Left (Provider.MissingOutput r)) (\out -> Right (Evidenced [(r, out)] Nothing)) (Map.lookup r chain)
                        other -> Left (Provider.BackendReadFailure ("the stub answers no " <> T.pack (show other)))
                }
        acquired :: Acquire
        acquired body = modifyIORef' sessions (+ 1) >> body session
    pure (sessionReads acquired (pure 0), asked, sessions)

-- ---------------------------------------------------------------------
-- The evaluation of a transaction
-- ---------------------------------------------------------------------

evaluationSpec :: Spec
evaluationSpec = describe "the evaluation of a transaction" $ do
    it "answers the purposes the scripted evaluation answers, each with positive units inside the maximum" $ do
        (tx, chainBefore, scripted) <- bookingTransaction
        time <- preprodTime
        parameters <- preprodParameters
        local <- evaluateOver parameters time chainBefore tx
        Map.keysSet local `shouldBe` Map.keysSet scripted
        Map.null local `shouldBe` False
        let ExUnits maxMem maxSteps = parameters ^. ppMaxTxExUnitsL
        mapM_
            ( \case
                Right (ExUnits mem steps) -> do
                    mem `shouldSatisfy` (\n -> n > 0 && n <= maxMem)
                    steps `shouldSatisfy` (\n -> n > 0 && n <= maxSteps)
                Left failure -> expectationFailure ("a purpose failed: " <> show failure)
            )
            (Map.elems local)
    it "gives the units the ledger's own evaluator gives, from an era history built apart from Singular's" $ do
        (tx, chainBefore, _) <- bookingTransaction
        time <- preprodTime
        parameters <- preprodParameters
        local <- evaluateOver parameters time chainBefore tx
        let independent =
                evalTxExUnits
                    parameters
                    tx
                    (UTxO chainBefore)
                    (fixedEpochInfo (EpochSize 432_000) (mkSlotLength 1))
                    shiftedSystemStart
        Map.map (either show show) local `shouldBe` Map.map (either show show) independent
    it "is refused by the session's own name when an input of the transaction is not among the outputs the session holds" $ do
        (tx, chainBefore, _) <- bookingTransaction
        time <- preprodTime
        parameters <- preprodParameters
        let missing = Set.findMin (Map.keysSet chainBefore `Set.intersection` (tx ^. bodyTxL . inputsTxBodyL))
        outcome <- try @SessionFailure (evaluateOver parameters time (Map.delete missing chainBefore) tx)
        outcome `shouldBe` Left (ProviderReadFailed (Provider.MissingOutput missing))
    it "is refused when the protocol parameters are of another protocol major than the pinned one" $ do
        (tx, chainBefore, _) <- bookingTransaction
        time <- preprodTime
        parameters <- preprodParameters
        let older = parameters & ppProtocolVersionL .~ ProtVer (natVersion @10) 0
        outcome <- try @SessionFailure (evaluateOver older time chainBefore tx)
        outcome `shouldBe` Left (NetworkTimeRefused (EraBeyondPinned 11 10))
    it "reads its inputs through the session: an input just spent refuses the evaluation by the session's name for it" $ do
        time <- preprodTime
        parameters <- preprodParameters
        outcome <- try @SessionFailure (evaluateOver parameters time Map.empty (spending [reference 0x44 0]))
        outcome `shouldBe` Left (ProviderReadFailed (Provider.MissingOutput (reference 0x44 0)))
    it "reads its inputs through the session: a transaction without scripts has no purpose to answer" $ do
        time <- preprodTime
        parameters <- preprodParameters
        evaluateOver parameters time (Map.singleton (reference 0x11 0) (plain 5_000_000)) (spending [reference 0x11 0])
            >>= (`shouldBe` Map.empty)
  where
    -- the time of a slot after the first four epochs of 20 s slots is the genesis start plus the
    -- 1,641,600 s those epochs add (86,400 slots of 20 s, less 86,400 slots of 1 s)
    shiftedSystemStart = SystemStart (addUTCTime 1_641_600 (UTCTime (fromGregorian 2022 6 1) 0))
    spending = spendingInputs

{- | The evaluation of a transaction as the reads make it: through a session that holds the parameters and the pinned network time given and the outputs
of this chain, and answers an exact reference it does not hold as Singular's provider does, by naming it missing.
-}
evaluateOver :: PParams ConwayEra -> NetworkTime -> Map TxIn (TxOut ConwayEra) -> ConwayTx -> IO (EvaluateTxResult ConwayEra)
evaluateOver parameters time chain =
    readEvaluation (sessionReads (\body -> body (stubSession parameters time answer)) (pure 0))
  where
    answer = \case
        AtTxIn reference' -> maybe (Left (Provider.MissingOutput reference')) (\out -> Right [(reference', out)]) (Map.lookup reference' chain)
        AnyOf queries -> concat <$> traverse answer (NE.toList queries)
        other -> Left (Provider.BackendReadFailure ("the stub session answers no " <> T.pack (show other)))

{- | A booking of the registry, built over the world of the booking specs with its
clock taken from a fixed observation of the preprod tip (the one the first tip
answer gives, written out, so the reads under test are not part of it): the transaction, the
outputs that stood on the chain before it, and what the scripted evaluation of
that chain answers for it. The booking carries a validity interval of whole
slots from the tip, and the registry's script judges the booked time against it,
so the evaluation converts slots to times with the network's era history.
-}
bookingTransaction :: IO (ConwayTx, Map TxIn (TxOut ConwayEra), EvaluateTxResult ConwayEra)
bookingTransaction = do
    world <- newAttestedWorld 1_000
    export <- loadExport "kli-export-single.cesr"
    let observed =
            Observation
                { obsTipSlot = SlotNo (fromInteger tipSlot)
                , obsTipStartMs = tipStart
                , obsSlotLengthMs = 1_000
                , obsClockMs = tipStart + 100
                , obsHorizonSlot = SlotNo (fromInteger lastConvertible)
                }
        runtime = (runtimeOf noFaults world){rtObserve = pure observed, rtNowMs = pure (tipStart + 100)}
    standing <- chainOutputs <$> readIORef (worldChain world)
    outcome <- registerRegistration runtime (\_ -> pure ()) (registerRequestOf world export)
    _ <- either (fail . show) pure outcome
    chain <- readIORef (worldChain world)
    -- the booking is the last transaction landed; the premint of its hash proof is the one before it
    (booking, premint) <- case chainAccepted chain of
        tx : earlier : _ -> pure (tx, earlier)
        _ -> fail "the registration landed no premint and booking"
    let preminted =
            Map.fromList
                [ (TxIn (transactionId premint) (TxIx ix), out)
                | (ix, out) <- zip [0 ..] (toList (premint ^. bodyTxL . outputsTxBodyL))
                ]
        beforeBooking = preminted <> standing
    scripted <- trEvaluate (rtTransactions runtime) booking
    pure (booking, beforeBooking, scripted)

preprodSource :: IO TimeSource
preprodSource = loadPinnedSource 1 Nothing >>= either (fail . show) pure

preprodTime :: IO NetworkTime
preprodTime = do
    TimeSource manifest genesis eras <- preprodSource
    either (fail . show) pure (validateNetworkTime 1 manifest genesis eras)

{- | The preprod protocol parameters, as the ledger decodes the bytes recorded
from the node, and the node's own JSON form of them.
-}
preprodParameters :: IO (PParams ConwayEra)
preprodParameters = do
    bytes <- getDataFileName "deployment-test/fixtures/preprod-protocol-parameters.cbor" >>= BS.readFile
    either (fail . show) pure (decodeFull' (natVersion @11) bytes)

-- ---------------------------------------------------------------------
-- Ledger values
-- ---------------------------------------------------------------------

txIdOfByte :: Word8 -> TxId
txIdOfByte b = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 b))))

reference :: Word8 -> Integer -> TxIn
reference b i = TxIn (txIdOfByte b) (TxIx (fromInteger i))

-- | The address the hand-written answers spell as @addr_test1wzs6rgdp5xs6rgdp5xs6rgdp5xs6rgdp5xs6rgdp5xs6rggqxgwml@.
addressA :: Addr
addressA = scriptAddress 0xa1

scriptAddress :: Word8 -> Addr
scriptAddress b = Addr Testnet (ScriptHashObj (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 b))))) StakeRefNull

plain :: Integer -> TxOut ConwayEra
plain n = mkBasicTxOut addressA (MaryValue (Coin n) (MultiAsset Map.empty))

tokened :: TxOut ConwayEra
tokened =
    mkBasicTxOut
        addressA
        ( MaryValue
            (Coin 2_000_000)
            (MultiAsset (Map.singleton policy (Map.singleton (AssetName (SBS.toShort "token")) 3)))
        )
        & datumTxOutL .~ Datum (either error id (makeBinaryData (SBS.toShort (BS.pack [0xd8, 0x79, 0x80]))))
  where
    policy = PolicyID (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 0xaa))))

tipSlot, tipStart, lastConvertible :: Integer
tipSlot = 68_774_400
tipStart = 1_724_457_600_000
lastConvertible = 69_206_399

-- | A transaction that spends these outputs and has no other part.
spendingInputs :: [TxIn] -> ConwayTx
spendingInputs inputs = mkBasicTx (mkBasicTxBody & inputsTxBodyL .~ Set.fromList inputs)

-- | A session that holds only what a test gives it: the parameters, the pinned network time and the outputs a query asks for.
stubSession :: PParams ConwayEra -> NetworkTime -> (OutputQuery -> Either Provider.ReadFailure [(TxIn, TxOut ConwayEra)]) -> Session NoWitness IO
stubSession parameters time answer =
    refusing
        { sessionNetwork = Provider.Network 1
        , servedNetwork = pure (Right (Evidenced (Provider.Network 1) Nothing))
        , outputs = pure . fmap (`Evidenced` Nothing) . answer
        , protocolParameters = pure (Right (Evidenced parameters Nothing))
        , networkTime = pure (Right (Evidenced time Nothing))
        }

-- ---------------------------------------------------------------------
-- The observation
-- ---------------------------------------------------------------------

-- | A network of the shape of preprod: a slot a second, a horizon far beyond an hour.
oneSecondSlots :: TestNetwork
oneSecondSlots = TestNetwork{slotSeconds = 1, epochLength = 432_000, securityParam = 2_160, activeSlotsCoeff = 0.05, zeroMs = 1_790_000_000_000, laterEra = Nothing}

-- | A network whose epochs are five hundred slots, so that the horizon is near.
shortEpochs :: TestNetwork
shortEpochs = oneSecondSlots{epochLength = 500, securityParam = 10, activeSlotsCoeff = 1.0}

-- | A network whose slots last a tenth of a second, as the local test chain's do.
tenthSecondSlots :: TestNetwork
tenthSecondSlots = oneSecondSlots{slotSeconds = 1 / 10}

-- | A session that holds only the pinned time of a network and a tip.
observing :: NetworkTime -> TipObservation -> Session NoWitness IO
observing time tip =
    refusing
        { networkTime = pure (Right (Evidenced time Nothing))
        , tipObservation = pure (Right (Evidenced tip Nothing))
        }

{- | The observation of a tip at a slot of a network, over a clock, the provider stating the time of its tip as the
function of the true start of the slot says: the start of the slot as the pinned time gives it, and the outcome.
-}
observeAt :: TestNetwork -> IO Integer -> Integer -> (Integer -> Integer) -> IO (Integer, Either SessionFailure Observation)
observeAt network clock slot stated = do
    time <- testNetworkTime network
    start <- either (fail . show) pure (slotStartMs time (SlotNo (fromInteger slot)))
    let tip = TipObservation{observedSlot = SlotNo (fromInteger slot), observedHash = BS.replicate 32 0xab, observedHeight = 1, observedBlockTime = fromInteger (stated start)}
        reads' = sessionReads (\body -> body (observing time tip)) clock
    outcome <- try @SessionFailure (readObservation reads')
    pure (start, outcome)

{- | The observation takes the tip from the provider and every slot start and the horizon from the pinned network
time, and refuses a tip whose stated second is not the one its slot starts in.
-}
observationSpec :: Spec
observationSpec = describe "the observation" $ do
    forM_ [(100, 499), (480, 999)] $ \(slot, horizon) ->
        it ("takes the tip from the provider, the slot starts and the horizon from the pinned network time: slot " <> show slot <> " of epochs of five hundred slots") $ do
            (start, outcome) <- observeAt shortEpochs (pure 1_790_000_000_500) slot (`div` 1_000)
            outcome
                `shouldBe` Right
                    Observation
                        { obsTipSlot = SlotNo (fromInteger slot)
                        , obsTipStartMs = start
                        , obsSlotLengthMs = 1_000
                        , obsClockMs = 1_790_000_000_500
                        , obsHorizonSlot = SlotNo horizon
                        }
    it "reads slot zero as a slot of the first era, with the length of its own" $ do
        (start, outcome) <- observeAt oneSecondSlots{slotSeconds = 20} (pure 1_790_000_000_000) 0 (`div` 1_000)
        start `shouldBe` 1_790_000_000_000
        outcome
            `shouldBe` Right
                Observation
                    { obsTipSlot = SlotNo 0
                    , obsTipStartMs = 1_790_000_000_000
                    , obsSlotLengthMs = 20_000
                    , obsClockMs = 1_790_000_000_000
                    , obsHorizonSlot = SlotNo 431_999
                    }
    it "reads the machine's clock once, whatever the clock then says" $ do
        readings <- newIORef (0 :: Integer)
        let clock = modifyIORef' readings (+ 1) >> ((1_790_000_000_000 +) . (* 1_000) <$> readIORef readings)
        (_, outcome) <- observeAt shortEpochs clock 100 (`div` 1_000)
        readIORef readings >>= (`shouldBe` 1)
        fmap obsClockMs outcome `shouldBe` Right 1_790_000_001_000
    it "carries a clock beyond the horizon as it is, and the booking window follows the tip" $ do
        let clock = 1_790_000_000_000 + 500_000_000
        (_, outcome) <- observeAt shortEpochs (pure clock) 100 (`div` 1_000)
        fmap obsClockMs outcome `shouldBe` Right clock
        fmap obsHorizonSlot outcome `shouldBe` Right (SlotNo 499)
        -- the booking window follows the tip (slot 100, slots a second long), not the clock that is beyond the horizon
        fmap (fmap upperSlot . (`bookingWindow` 5_000)) outcome `shouldBe` Right (Just (SlotNo 105))
    forM_ [100 .. 109 :: Integer] $ \slot ->
        it ("takes the tip of slot " <> show slot <> " of slots a tenth of a second long, which starts " <> show ((slot - 100) * 100) <> " ms into its second, as the second the provider states") $ do
            (start, outcome) <- observeAt tenthSecondSlots (pure 1_790_000_000_000) slot (`div` 1_000)
            fmap obsTipStartMs outcome `shouldBe` Right start
            fmap obsSlotLengthMs outcome `shouldBe` Right 100
    it "refuses a tip the provider states in another second than the one its slot starts in" $ do
        (start, outcome) <- observeAt tenthSecondSlots (pure 1_790_000_000_000) 105 ((+ 1) . (`div` 1_000))
        outcome `shouldBe` Left (TipTimeDisagrees ((start `div` 1_000 + 1) * 1_000) start)
    it "refuses a tip stated one second off, on slots a second long" $ do
        (start, outcome) <- observeAt shortEpochs (pure 1_790_000_000_000) 100 (subtract 1 . (`div` 1_000))
        outcome `shouldBe` Left (TipTimeDisagrees (start - 1_000) start)
