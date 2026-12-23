{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRegisterRehearsalSpec
Description : what @register@ learns of the whole chain before it sends any of it

A registration of an event over 1,024 bytes is several transactions: the chunk
certificates, the premint and the booking. @register@ builds and evaluates all of
them, each over the outputs the earlier ones make, before the first is sent or
staged, and sends nothing when one of them cannot be.
-}
module Cardano.KERI.Deployment.RegistryRegisterRehearsalSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.LedgerEvaluation (parameters)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Register (renderRegisterFailure, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.Registry.Transaction.Balance (Funding (..), balanced)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryTransactionError (..), scriptOfProgram)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, withSetup)
import Cardano.KERI.Deployment.RegistryChunkCertificateSpec (groupInception)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), Faults (..), noFaults, pricedParameters, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedWriter)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx)
import Cardano.Ledger.Api.Tx (bodyTxL, evalTxExUnits, mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, inputsTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose)
import Cardano.Ledger.Core (ppMaxTxSizeL, sizeTxF)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Slotting.EpochInfo (fixedEpochInfo)
import Cardano.Slotting.Slot (EpochSize (..))
import Cardano.Slotting.Time (SystemStart (..), mkSlotLength)
import Control.Monad (forM_, unless)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Either (isLeft)
import Data.List (isInfixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Lens.Micro ((&), (.~), (^.))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import System.Directory (withCurrentDirectory)
import System.Exit (ExitCode (..))
import Test.Hspec

{- | A chain whose limit of a transaction's memory holds one purpose's measured units (1,000,000 and their margin) and not the three of a
booking.
-}
narrowTheLimit :: World -> IO ()
narrowTheLimit world =
    modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppMaxTxExUnitsL .~ ExUnits 2_000_000 10_000_000_000})

{- | A runtime that counts what leaves through the write and, for each evaluation made before anything is sent, checks that every
output the transaction needs is one the chain holds or one a transaction given with it makes: what a chain would answer, and a
rehearsal that drops an earlier step's outputs cannot satisfy.
-}
watched :: World -> RegistryRuntime -> IO (RegistryRuntime, IO [ConwayTx], IO [(Int, Int)])
watched world runtime = do
    left <- newIORef []
    foreseen <- newIORef []
    let transactions = rtTransactions runtime
    pure
        ( runtime
            { rtSettle = \name tx -> do
                modifyIORef' left (<> [tx])
                rtSettle runtime name tx
            , rtTransactions =
                transactions
                    { trForesee = \held tx -> do
                        chain <- chainOutputs <$> readIORef (worldChain world)
                        let made = Set.fromList [TxIn (transactionId each) (TxIx index) | each <- held, (index, _) <- zip [0 ..] (toList (each ^. bodyTxL . outputsTxBodyL))]
                            spent = foldMap (\each -> each ^. bodyTxL . inputsTxBodyL) held
                            needed = tx ^. bodyTxL . inputsTxBodyL <> tx ^. bodyTxL . referenceInputsTxBodyL <> tx ^. bodyTxL . collateralInputsTxBodyL
                            missing = needed `Set.difference` ((Map.keysSet chain <> made) `Set.difference` spent)
                        unless (Set.null missing) (fail ("a rehearsed transaction needs outputs that neither the chain nor the rehearsal holds: " <> show missing))
                        modifyIORef' foreseen (<> [(length held, Set.size (needed `Set.intersection` made))])
                        trForesee transactions held tx
                    }
            }
        , readIORef left
        , readIORef foreseen
        )

booked :: RegistryRuntime -> RegisterRequest -> IO (Either RegisterFailure Registered, [RegisterEvent])
booked runtime request = do
    events <- newIORef []
    outcome <- registerRegistration runtime (\event -> modifyIORef' events (<> [event])) request
    (,) outcome <$> readIORef events

halved :: Map (ConwayPlutusPurpose AsIx era) (Either failure ExUnits) -> Map (ConwayPlutusPurpose AsIx era) (Either failure ExUnits)
halved = Map.map (fmap (\(ExUnits memory steps) -> ExUnits (memory `div` 2) (steps `div` 2)))

zeroLine :: String
zeroLine = "nothing was submitted; nothing was spent"

spec :: Spec
spec = describe "#934 register refuses before it spends" $ around_ withinOneMinute $ do
    forM_ [("one chunk", loadExport "kli-export-single.cesr"), ("two chunks", groupInception)] $ \(label, getExport) -> do
        it ("sends and stages nothing when the booking of an event of " <> label <> " does not fit, and names its units and the limits") $ do
            world <- newWorld 1_000
            narrowTheLimit world
            export <- getExport
            sent0 <- submissionsMade world
            (runtime, left, _) <- watched world (runtimeOf noFaults world)
            (outcome, events) <- booked runtime (registerRequestOf world export)
            case outcome of
                Left failure@(RegisterBookingForeseen (BudgetExceeded _ _)) -> do
                    let said = unlines (renderRegisterFailure failure)
                    said `shouldSatisfy` ("against limits of 2000000 and 10000000000" `isInfixOf`)
                    said `shouldSatisfy` ("the declared units are " `isInfixOf`)
                    said `shouldSatisfy` ("over in memory" `isInfixOf`)
                    said `shouldSatisfy` ("the booking was not submitted" `isInfixOf`)
                    said `shouldSatisfy` (zeroLine `isInfixOf`)
                other -> expectationFailure ("not a refusal of the booking before anything was sent: " <> show other)
            events `shouldBe` []
            left >>= (`shouldBe` [])
            submissionsMade world >>= (`shouldBe` sent0)

        it ("builds the whole chain of an event of " <> label <> " before sending any of it, each step over the outputs the earlier ones make") $ do
            world <- newWorld 1_000
            export <- getExport
            sent0 <- submissionsMade world
            (runtime, left, foreseen) <- watched world (runtimeOf noFaults world)
            (outcome, events) <- booked runtime (registerRequestOf world export)
            _ <- either (fail . show) pure outcome
            sent <- left
            rehearsal <- foreseen
            -- as many transactions are rehearsed as are sent, each evaluated twice; the last reads or spends what the ones before it make
            map fst rehearsal `shouldBe` concat [[n, n] | n <- [0 .. length sent - 1]]
            snd (last rehearsal) `shouldSatisfy` (>= 1)
            submissionsMade world >>= (`shouldBe` (sent0 + length sent))
            [() | EvaluationDiffers{} <- events] `shouldBe` []

    it "names the script and the limit when one script alone needs more than a transaction may use" $ do
        export <- loadExport "kli-export-single.cesr"
        -- what the ledger's own evaluator answers for a premint a builder wrote, when a transaction may use almost nothing
        exhausted <- do
            world <- newWorld 1_000
            held <- chainOutputs <$> readIORef (worldChain world)
            _ <- either (fail . show) pure =<< registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
            premint <- last . init <$> accepted world
            scarce <- (ppMaxTxExUnitsL .~ ExUnits 1_000 1_000_000) <$> parameters
            let start = SystemStart (posixSecondsToUTCTime (fromInteger (originMs `div` 1_000)))
                answers = evalTxExUnits scarce premint (UTxO held) (fixedEpochInfo (EpochSize 432_000) (mkSlotLength 1)) start
            Map.filter isLeft answers `shouldSatisfy` (not . Map.null)
            pure answers
        world <- newWorld 1_000
        narrowTheLimit world
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults{distortForeseen = \_ _ -> exhausted} world) (\_ -> pure ()) (registerRequestOf world export)
        case outcome of
            Left failure -> do
                let said = unlines (renderRegisterFailure failure)
                said `shouldSatisfy` ("the script of minting purpose 0 alone needs more than the 2000000 memory and 10000000000 steps one transaction may use" `isInfixOf`)
                said `shouldSatisfy` (zeroLine `isInfixOf`)
                -- the evaluator's dump, which names no limit and echoes the units the purpose declared, is not what is said
                said `shouldSatisfy` (not . ("PlutusWithContext" `isInfixOf`))
            Right _ -> expectationFailure "a premint the evaluation could not finish was not refused"
        submissionsMade world >>= (`shouldBe` sent0)

    it "refuses a premint the rehearsal's evaluation refuses, with nothing sent" $ do
        world <- newWorld 1_000
        export <- loadExport "kli-export-single.cesr"
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults{distortForeseen = \_ _ -> mempty} world) (\_ -> pure ()) (registerRequestOf world export)
        case outcome of
            Left (RegisterTransaction (PurposesDiffer _)) -> pure ()
            other -> expectationFailure ("not a refusal of the premint before anything was sent: " <> show other)
        submissionsMade world >>= (`shouldBe` sent0)

    it "reports each step whose evaluation as it was sent differs from the one made before" $ do
        world <- newWorld 1_000
        export <- loadExport "kli-export-single.cesr"
        let cheaper = noFaults{distortForeseen = const halved}
        (outcome, events) <- booked (runtimeOf cheaper world) (registerRequestOf world export)
        _ <- either (fail . show) pure outcome
        [(step, units) | EvaluationDiffers step units <- events]
            `shouldBe` [(Just PremintStep, ExUnits 500_000 200_000_000), (Nothing, ExUnits 1_500_000 600_000_000)]

    it "says what the booking was evaluated at before anything was sent when the evaluation refuses it after the premint" $ do
        world <- newWorld 1_000
        withSetup world $ \setup -> do
            firstEvaluation <- chainEvaluations <$> readIORef (worldChain world)
            -- the third evaluation of the sending run is the booking's first
            (opener, _) <- openerOver noFaults{distortEvaluation = \n -> if n == firstEvaluation + 2 then mempty else id} world walletAddress
            (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
            code `shouldBe` exitCodeOf ClientRefusal
            receiptField "booking-foreseen-units" out `shouldBe` Just "3000000 memory, 1200000000 steps"

    it "names the booking's units and the limits at the command, exits 10 and records nothing" $ do
        world <- newWorld 1_000
        narrowTheLimit world
        withSetup world $ \setup -> do
            (opener, _) <- openerOver noFaults world walletAddress
            sent0 <- submissionsMade world
            (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
            code `shouldBe` ExitFailure 10
            out `shouldSatisfy` ("against limits of 2000000 and 10000000000" `isInfixOf`)
            out `shouldSatisfy` (zeroLine `isInfixOf`)
            receiptField "premint-transaction" out `shouldBe` Nothing
            submissionsMade world >>= (`shouldBe` sent0)

    it "sends nothing when the premint is over the largest size of a transaction, and names the size and the limit" $ do
        export <- loadExport "kli-export-single.cesr"
        premintSize <- do
            world <- newWorld 1_000
            _ <- either (fail . show) pure =<< registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
            transactions <- accepted world
            pure (last (init transactions) ^. sizeTxF)
        world <- newWorld 1_000
        let largest = fromIntegral premintSize - 1
        modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppMaxTxSizeL .~ largest})
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
        case outcome of
            Left failure@(RegisterTransaction (BuildRefused (TransactionTooLarge size limit))) -> do
                limit `shouldBe` toInteger largest
                size `shouldSatisfy` (> limit)
                let said = unlines (renderRegisterFailure failure)
                said `shouldSatisfy` (("TransactionTooLarge " <> show size <> " " <> show limit) `isInfixOf`)
                said `shouldSatisfy` (zeroLine `isInfixOf`)
            other -> expectationFailure ("not a refusal of the premint's size before anything was sent: " <> show other)
        submissionsMade world >>= (`shouldBe` sent0)

    it "refuses a transaction whose reference scripts are over the largest total one transaction may name" $ do
        let spentOrRead tag = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 tag))))) (TxIx 0)
            funds = (spentOrRead 1, mkBasicTxOut walletAddress (MaryValue (Coin 10_000_000_000) mempty))
            large = scriptOfProgram (SBS.toShort (BS.replicate 204_801 0))
            readByReference = (spentOrRead 2, mkBasicTxOut walletAddress (MaryValue (Coin 5_000_000_000) mempty) & referenceScriptTxOutL .~ SJust large)
            template = mkBasicTx (mkBasicTxBody & referenceInputsTxBodyL .~ Set.singleton (fst readByReference))
        case balanced pricedParameters [readByReference] [funds] [] walletAddress (Funding [funds] funds) template of
            Left (ReferenceScriptsTooLarge size limit) -> do
                limit `shouldBe` 204_800
                size `shouldSatisfy` (> limit)
            other -> expectationFailure ("not refused for the size of its reference scripts: " <> show (fmap transactionId other))
