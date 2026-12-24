{-# LANGUAGE LambdaCase #-}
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
import Cardano.KERI.AID.Application (ApplicationParameters (..))
import Cardano.KERI.Deployment.LedgerEvaluation (parameters)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Register (renderRegisterFailure, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.Registry.Rehearsal (Unsendable (..), unsendable)
import Cardano.KERI.Deployment.Registry.Transaction.Types (scriptOfProgram)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, withSetup)
import Cardano.KERI.Deployment.RegistryChunkCertificateSpec (groupInception)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), Faults (..), loadTestBlueprint, noFaults, pricedParameters, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (Scripted, noSessionProvider, receiptField, scriptedWriter, testKeyFile)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Alonzo.PParams (ppCollateralPercentageL, ppMaxTxExUnitsL, ppMaxValSizeL)
import Cardano.Ledger.Alonzo.Scripts (AsIx)
import Cardano.Ledger.Api.PParams (ppCoinsPerUTxOByteL)
import Cardano.Ledger.Api.Tx (bodyTxL, evalTxExUnits, mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, collateralReturnTxBodyL, inputsTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..), CoinPerByte (..), compactCoinOrError)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose)
import Cardano.Ledger.Core (getMinCoinTxOut, ppMaxTxSizeL, sizeTxF)
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Slotting.EpochInfo (fixedEpochInfo)
import Cardano.Slotting.Slot (EpochSize (..))
import Cardano.Slotting.Time (SystemStart (..), mkSlotLength)
import Control.Exception (throwIO)
import Control.Monad (forM_, unless, when)
import Data.Aeson (Object, Value (..), decode)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Either (isLeft, isRight)
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Session (loadKeyFileWallet)
import Singular.Registry.Signing (signTx, signedTx)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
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

-- | The script whose submission of this number, counted within the run, is taken by the chain and loses its answer.
losingAnswer :: Maybe Int -> Scripted -> Scripted
losingAnswer lost opener access use = do
    sent <- newIORef (0 :: Int)
    opener access $ \(runtime, payer) -> do
        let transactions = rtTransactions runtime
            submit tx = do
                n <- atomicModifyIORef' sent (\n -> (n + 1, n + 1))
                answer <- trSubmit transactions tx
                if Just n == lost then throwIO (userError "the answer to the submission was lost") else pure answer
        use (runtime{rtTransactions = transactions{trSubmit = submit}}, payer)

-- | A transaction id made of one byte.
txIdOfTag :: Word8 -> TxId
txIdOfTag tag = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 tag))))

-- | The reference of an output planted beside what the deployment published, by its tag.
besideRef :: Word8 -> TxIn
besideRef tag = TxIn (txIdOfTag tag) (TxIx 0)

-- | The outputs given, planted on the chain beside what is there.
addOutputs :: World -> [(TxIn, TxOut ConwayEra)] -> IO ()
addOutputs world outputs =
    modifyIORef' (worldChain world) (\chain -> chain{chainOutputs = Map.union (Map.fromList outputs) (chainOutputs chain)})

-- | The booking wallet keeps what the deployment published and holds, beside it, the outputs given.
holdOnly :: World -> [(Word8, TxOut ConwayEra)] -> IO ()
holdOnly world beside =
    modifyIORef' (worldChain world) $ \chain ->
        let published out = out ^. addrTxOutL /= walletAddress || out ^. referenceScriptTxOutL /= SNothing
            given = Map.fromList [(besideRef tag, out) | (tag, out) <- beside]
         in chain{chainOutputs = Map.union given (Map.filter published (chainOutputs chain))}

-- | An output of the booking wallet holding lovelace alone.
plainOut :: Integer -> TxOut ConwayEra
plainOut lovelace = mkBasicTxOut walletAddress (MaryValue (Coin lovelace) mempty)

-- | An output of the booking wallet holding lovelace beside this many tokens of one policy, each with a name of 32 bytes.
tokensOut :: Int -> Integer -> TxOut ConwayEra
tokensOut count lovelace = mkBasicTxOut walletAddress (MaryValue (Coin lovelace) (MultiAsset (Map.singleton policy (Map.fromList names))))
  where
    policy = PolicyID (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 0x77))))
    names = [(AssetName (SBS.toShort (BS.replicate 30 0x61 <> BS.pack [fromIntegral (i `div` 256), fromIntegral i])), 1) | i <- [1 .. count]]

-- | The transactions a registration of the single-signer export sends from this world, which must succeed.
sentBy :: World -> RegisterRequest -> IO [ConwayTx]
sentBy world request = do
    landed <- length <$> accepted world
    _ <- either (fail . show) pure =<< registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) request
    drop landed <$> accepted world

spec :: Spec
spec = funds >> rereading >> fits

fits :: Spec
fits = describe "#934 register refuses before it spends" $ around_ withinOneMinute $ do
    it "sends a fitting booking as it was: the fee not yet known does not make the premint take a second output" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        holdOnly world [(0xb1, plainOut 7_600_000), (0xb2, plainOut 7_500_000), (0xb3, tokensOut 1 2_000_000_000)]
        sent <- sentBy world (registerRequestOf world export)
        map (Set.toList . (^. bodyTxL . inputsTxBodyL)) (take 1 sent) `shouldBe` [[besideRef 0xb1]]
        -- the two transactions the builder gave for this wallet before any check was made on what it builds
        map (renderTransactionId . transactionId) sent
            `shouldBe` ["d29984a7180026f5cd645609846dfc8b5f68db9274efc3955f5fc9a020a48e25", "7117b4faab6aa87630fb1b103fc5f36f080d735a21a8c76b2b40f91609bc39ff"]

    it "refuses a booking whose change would hold more than an output may, naming the output, its size and the limit" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        holdOnly world [(0xb1, plainOut 100_000_000), (0xb2, tokensOut 141 2_000_000_000)]
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
        case outcome of
            Left failure -> do
                let said = unlines (renderRegisterFailure failure)
                said `shouldSatisfy` ("refused by the command, before any transaction: build-refused: the booking cannot be sent: output " `isInfixOf`)
                said `shouldSatisfy` ("output " `isInfixOf`)
                said `shouldSatisfy` (" bytes, over the largest an output may hold, 5000" `isInfixOf`)
                said `shouldSatisfy` ("lovelace that holds nothing else would be enough for this registration" `isInfixOf`)
                said `shouldSatisfy` (zeroLine `isInfixOf`)
            Right _ -> expectationFailure "a booking with a change over the largest value was not refused"
        submissionsMade world >>= (`shouldBe` sent0)

    it "sends a premint exactly at the largest size with its signature, though its first build is over it" $ do
        export <- loadExport "kli-export-single.cesr"
        signedSize <- do
            world <- newWorld 1_000
            sent <- sentBy world (registerRequestOf world export)
            case sent of
                premint : _ -> pure (fromIntegral (premint ^. sizeTxF) + 106)
                [] -> fail "nothing was sent"
        world <- newWorld 1_000
        modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppMaxTxSizeL .~ signedSize})
        sent <- sentBy world (registerRequestOf world export)
        length sent `shouldBe` 2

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

    it "says that nothing was staged when the rehearsal refuses a run that only stages" $ do
        world <- newWorld 1_000
        narrowTheLimit world
        staged <- newIORef (0 :: Int)
        withSetup world $ \setup -> do
            let writer = stagingWriter staged (runtimeOf noFaults world){rtStaged = True}
            (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) writer (setupRegister setup)))
            code `shouldBe` ExitFailure 10
            out `shouldSatisfy` ("against limits of 2000000 and 10000000000" `isInfixOf`)
            out `shouldSatisfy` ("nothing was staged for the signer: nothing was signed or sent" `isInfixOf`)
            out `shouldSatisfy` (not . ("only staged for the signer" `isInfixOf`))
        readIORef staged >>= (`shouldBe` 0)

    forM_
        [
            ( "holds less than the ledger's least for it"
            , ppCoinsPerUTxOByteL .~ CoinPerByte (compactCoinOrError (Coin 25_000))
            , "output 0 of the transaction holds 5000000 lovelace, under the ledger's least for it, "
            )
        ,
            ( "has a value over the largest an output may hold"
            , ppMaxValSizeL .~ 40
            , " bytes, over the largest an output may hold, 40"
            )
        ]
        $ \(what, narrowed, words') ->
            it ("sends nothing when an output of the premint " <> what <> ", and names the output, the measure and the limit") $ do
                export <- loadExport "kli-export-single.cesr"
                world <- newWorld 1_000
                modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & narrowed})
                sent0 <- submissionsMade world
                outcome <- registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
                case outcome of
                    Left failure -> do
                        unlines (renderRegisterFailure failure) `shouldSatisfy` (words' `isInfixOf`)
                        unlines (renderRegisterFailure failure) `shouldSatisfy` ("output 0 of the transaction" `isInfixOf`)
                    Right _ -> expectationFailure "a premint the ledger's output rules refuse was not refused"
                submissionsMade world >>= (`shouldBe` sent0)

    it "passes an output at the ledger's least and at its largest value, and refuses one lovelace less or one byte more, the collateral's return as well" $ do
        let out coin = mkBasicTxOut walletAddress (MaryValue (Coin coin) mempty)
            paying outputs = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList outputs)
            Coin least = getMinCoinTxOut pricedParameters (out 1_000_000)
            refusal under = unsendable under Map.empty
            -- a value of lovelace alone this large is five bytes
            holding bytes = pricedParameters & ppMaxValSizeL .~ bytes
        refusal pricedParameters (paying [out least]) `shouldBe` Nothing
        refusal pricedParameters (paying [out (least - 1)]) `shouldBe` Just (OutputUnderMinimum 0 (least - 1) least)
        refusal (holding 5) (paying [out least]) `shouldBe` Nothing
        refusal (holding 4) (paying [out least]) `shouldBe` Just (OutputValueTooLarge 0 5 4)
        refusal pricedParameters (paying [out least] & bodyTxL . collateralReturnTxBodyL .~ SJust (out (least - 1)))
            `shouldBe` Just (OutputUnderMinimum 1 (least - 1) least)

    it "holds a transaction to the largest size with the room one signature takes, to the byte" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        _ <- either (fail . show) pure =<< registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
        premint <- last . init <$> accepted world
        wallet <- loadKeyFileWallet 42 testKeyFile
        let signed = toInteger (signedTx (signTx wallet premint) ^. sizeTxF)
            holding bytes = pricedParameters & ppMaxTxSizeL .~ fromInteger bytes
            refusal bytes = unsendable (holding bytes) Map.empty premint
        signed - toInteger (premint ^. sizeTxF) `shouldBe` 106
        refusal signed `shouldBe` Nothing
        refusal (signed - 1) `shouldBe` Just (SizeOverLimit signed (signed - 1))

    it "names the script and the limit it was evaluated under when one script alone needs more than a transaction may use" $ do
        export <- loadExport "kli-export-single.cesr"
        let scarce = ExUnits 1_000 1_000_000
        -- what the ledger's own evaluator answers for a premint a builder wrote, when a transaction may use almost nothing
        exhausted <- do
            world <- newWorld 1_000
            held <- chainOutputs <$> readIORef (worldChain world)
            _ <- either (fail . show) pure =<< registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
            premint <- last . init <$> accepted world
            under <- (ppMaxTxExUnitsL .~ scarce) <$> parameters
            let start = SystemStart (posixSecondsToUTCTime (fromInteger (originMs `div` 1_000)))
                answers = evalTxExUnits under premint (UTxO held) (fixedEpochInfo (EpochSize 432_000) (mkSlotLength 1)) start
            Map.filter isLeft answers `shouldSatisfy` (not . Map.null)
            pure answers
        world <- newWorld 1_000
        modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppMaxTxExUnitsL .~ scarce})
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults{distortForeseen = \_ _ -> exhausted} world) (\_ -> pure ()) (registerRequestOf world export)
        case outcome of
            Left failure -> do
                let said = unlines (renderRegisterFailure failure)
                said `shouldSatisfy` ("the script of minting purpose 0 alone needs more than the 1000 memory and 1000000 steps one transaction may use" `isInfixOf`)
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

    -- a later write that fails by throwing takes the booking's events with it: the difference already reported must stay
    let fails =
            [ ("loses the answer to the booking", const (Nothing, Just 2))
            , ("is refused by the ledger at the booking", \sentBefore -> (Just (sentBefore + 1), Nothing))
            ]
    forM_ fails $ \(how, faultsAfter) ->
        it ("keeps the premint's differing evaluation in the receipt of a run that " <> how) $ do
            let run foreseen = do
                    world <- newWorld 1_000
                    withSetup world $ \setup -> do
                        (rejected, lost) <- faultsAfter <$> submissionsMade world
                        (opener, _) <- openerOver noFaults{distortForeseen = const foreseen, rejectSubmissionAt = rejected} world walletAddress
                        (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter (losingAnswer lost opener)) (setupRegister setup)))
                        printed <- maybe (fail ("not a receipt: " <> out)) pure (decode (BL.fromStrict (encodeUtf8 (T.pack out))))
                        pure (code, printed :: Object)
            (code, printed) <- run halved
            (codeAlike, printedAlike) <- run id
            code `shouldBe` codeAlike
            code `shouldNotBe` ExitSuccess
            KeyMap.lookup "premint-foreseen-units" printed `shouldBe` Just (String "500000 memory, 200000000 steps")
            KeyMap.lookup "premint-foreseen-units" printedAlike `shouldBe` Nothing
            -- only the difference is carried: the other fields of the booking do not come with it
            KeyMap.lookup "premint-transaction" printed `shouldBe` Nothing
            KeyMap.delete "premint-foreseen-units" printed `shouldBe` printedAlike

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
            Left failure@(RegisterUnsendable (Just PremintStep) (SizeOverLimit size limit)) -> do
                limit `shouldBe` toInteger largest
                size `shouldSatisfy` (> limit)
                let said = unlines (renderRegisterFailure failure)
                said `shouldSatisfy` ((show size <> " bytes with its signature, over the largest a transaction may have, " <> show limit) `isInfixOf`)
                said `shouldSatisfy` (zeroLine `isInfixOf`)
            other -> expectationFailure ("not a refusal of the premint's size before anything was sent: " <> show other)
        submissionsMade world >>= (`shouldBe` sent0)

    it "refuses a transaction whose reference scripts are over the largest total one transaction may name" $ do
        let spentOrRead tag = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 tag))))) (TxIx 0)
            large = scriptOfProgram (SBS.toShort (BS.replicate 204_801 0))
            readByReference = (spentOrRead 2, mkBasicTxOut walletAddress (MaryValue (Coin 5_000_000_000) mempty) & referenceScriptTxOutL .~ SJust large)
            template = mkBasicTx (mkBasicTxBody & referenceInputsTxBodyL .~ Set.singleton (fst readByReference))
        case unsendable pricedParameters (Map.fromList [readByReference]) template of
            Just (ReferenceScriptsOverLimit size limit) -> do
                limit `shouldBe` 204_800
                size `shouldSatisfy` (> limit)
            other -> expectationFailure ("not refused for the size of its reference scripts: " <> show other)

funds :: Spec
funds = describe "#925 register says what would be enough before it spends" $ around_ withinOneMinute $ do
    it "says what one plain output is enough with, what may be spent and what is held beside it, before anything is sent" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        let program = scriptOfProgram (SBS.toShort (BS.replicate 10 0))
        holdOnly
            world
            [ (0xb1, plainOut 59_000_000)
            , (0xb2, plainOut 460_000_000 & referenceScriptTxOutL .~ SJust program)
            , (0xb3, plainOut 7_000_000 & datumTxOutL .~ mkInlineDatum (PLC.I 7))
            , (0xb4, tokensOut 1 5_000_000)
            ]
        published <- publishedLovelace world
        sent0 <- submissionsMade world
        outcome <- registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
        short <- shortOf outcome
        (fundsSpendable short, fundsBesideTokens short) `shouldBe` (64_000_000, 5_000_000)
        (fundsBesideScripts short, fundsUnderData short) `shouldBe` (published, 7_000_000)
        fundsEnough short `shouldSatisfy` (> 64_000_000)
        fundsEnough short `mod` 1_000_000 `shouldBe` 0
        let said = either (unlines . renderRegisterFailure) (const "") outcome
        said `shouldSatisfy` (("refused by the command, before any transaction: funds-below-requirement: " <> enoughIs short " is enough for this registration") `isInfixOf`)
        said `shouldSatisfy` ("the wallet holds 64000000 lovelace in outputs this command may spend (not a published script, nor a datum that is not a repayment of this application)" `isInfixOf`)
        said `shouldSatisfy` ("5000000 of them beside tokens" `isInfixOf`)
        said `shouldSatisfy` ((show published <> " lovelace with published scripts") `isInfixOf`)
        said `shouldSatisfy` ("7000000 lovelace under other data" `isInfixOf`)
        said `shouldSatisfy` (not . ("at least" `isInfixOf`))
        said `shouldSatisfy` (zeroLine `isInfixOf`)
        submissionsMade world >>= (`shouldBe` sent0)

    forM_ shortWallets $ \(label, held) ->
        it ("refuses " <> label <> ", and books once the output it named is added, the rest in place") $ do
            export <- loadExport "kli-export-single.cesr"
            world <- newWorld 1_000
            holdOnly world []
            addOutputs world held
            short <- shortOf =<< booking world export
            addOutputs world [(besideRef 0xee, plainOut (fundsEnough short))]
            booking world export >>= either (expectationFailure . show) (const (pure ()))

    forM_ [("one chunk", loadExport "kli-export-single.cesr"), ("two chunks", groupInception)] $ \(label, getExport) ->
        it ("books an event of " <> label <> " from one output of the figure it named, and refuses one five ada short of it") $ do
            export <- getExport
            let from lovelace = do
                    world <- newWorld 1_000
                    holdOnly world [(0xb1, plainOut lovelace)]
                    booking world export
            enough <- fundsEnough <$> (shortOf =<< from 20_000_000)
            from enough >>= either (expectationFailure . show) (const (pure ()))
            short <- shortOf =<< from (enough - 5_000_000)
            (fundsSpendable short, fundsEnough short) `shouldBe` (enough - 5_000_000, enough)

    forM_ [24, 300] $ \position ->
        it ("books when the output of the figure it named is the one at position " <> show position <> " of its payment") $ do
            export <- loadExport "kli-export-single.cesr"
            world <- newWorld 1_000
            holdOnly world []
            short <- shortOf =<< booking world export
            addOutputs world [(TxIn (txIdOfTag 0xee) (TxIx position), plainOut (fundsEnough short))]
            booking world export >>= either (expectationFailure . show) (const (pure ()))

    it "names a figure that books, or none, when the network asks for a collateral of 400 times the fee" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppCollateralPercentageL .~ 40_000})
        holdOnly world []
        booking world export >>= \case
            Left (RegisterFundsShort short) -> do
                addOutputs world [(besideRef 0xee, plainOut (fundsEnough short))]
                booking world export >>= either (expectationFailure . show) (const (pure ()))
            Left _ -> pure ()
            Right _ -> expectationFailure "a wallet holding nothing to spend booked"

    it "names a figure for a deposit of 23 billion ada, which is under all the ada there is" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        holdOnly world [(0xb1, plainOut 20_000_000)]
        let large = (registerRequestOf world export){registerDeposit = Just 23_000_000_000_000_000}
            bookingLarge = registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) large
        short <- shortOf =<< bookingLarge
        fundsEnough short `shouldSatisfy` (> 23_000_000_000_000_000)
        addOutputs world [(besideRef 0xee, plainOut (fundsEnough short))]
        bookingLarge >>= either (expectationFailure . show) (const (pure ()))

    it "derives the figure from the registry's terms: a registration cost of 5,000 ada is in it" $ do
        export <- loadExport "kli-export-single.cesr"
        blueprint <- loadTestBlueprint
        let costly = testTerms{registryParameters = (registryParameters testTerms){registrationCost = 5_000_000_000}}
        world <- newWorldWith costly blueprint 1_000
        holdOnly world [(0xb1, plainOut 20_000_000)]
        short <- shortOf =<< booking world export
        fundsEnough short `shouldSatisfy` (> 6_000_000_000)
        addOutputs world [(besideRef 0xee, plainOut (fundsEnough short))]
        booking world export >>= either (expectationFailure . show) (const (pure ()))

    it "refuses as before, with no figure, a deposit that no ada there is could cover" $ do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        outcome <- registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export){registerDeposit = Just 10_000_000_000_000_000_000}
        case outcome of
            Left failure -> unlines (renderRegisterFailure failure) `shouldSatisfy` (not . ("is enough" `isInfixOf`))
            Right _ -> expectationFailure "a deposit of more than all ada was booked"

    it "says why no figure follows the refusal when a read fails while the figures are made, whichever read it is" $ do
        export <- loadExport "kli-export-single.cesr"
        -- a registration that is refused for funds, whose read of the wallet numbered as given (from 0) fails
        let reading failing = do
                world <- newWorld 1_000
                holdOnly world [(0xb1, plainOut 20_000_000)]
                readsMade <- newIORef (0 :: Int)
                let runtime = runtimeOf noFaults world
                    faulty =
                        runtime
                            { rtUtxosAt = \address -> do
                                earlier <- atomicModifyIORef' readsMade (\n -> (n + 1, n))
                                when (earlier == failing) (throwIO (userError "the provider went away"))
                                rtUtxosAt runtime address
                            }
                outcome <- registerRegistration faulty (\_ -> pure ()) (registerRequestOf world export)
                (,) (either (unlines . renderRegisterFailure) (const "") outcome) <$> readIORef readsMade
        (_, total) <- reading (-1)
        said <- mapM (fmap fst . reading) [0 .. total - 1]
        said `shouldSatisfy` all ("the provider went away" `isInfixOf`)
        filter ("what would be enough could not be read: " `isInfixOf`) said `shouldSatisfy` (not . null)
        filter ("what would be enough could not be read: " `isInfixOf`) said `shouldSatisfy` all ("build-refused: FeeRefused" `isInfixOf`)
  where
    shortOf = \case
        Left (RegisterFundsShort short) -> pure short
        other -> fail ("not a refusal for funds: " <> show other)
    booking world export = registerRegistration (runtimeOf noFaults world) (\_ -> pure ()) (registerRequestOf world export)
    shortWallets =
        [ ("59 ada plain beside 25 ada with 100 tokens", [(besideRef 0xb1, plainOut 59_000_000), (besideRef 0xb2, tokensOut 100 25_000_000)])
        , ("a wallet whose one output holds a token beside 2,000 ada", [(besideRef 0xb1, tokensOut 1 2_000_000_000)])
        , ("1,200 outputs of 1 ada", [(TxIn (txIdOfTag 0xc0) (TxIx index), plainOut 1_000_000) | index <- [0 .. 1_199]])
        ]
    -- the lovelace of the booking wallet's outputs that hold a published script
    publishedLovelace world = do
        chain <- readIORef (worldChain world)
        pure (sum [lovelace | out <- Map.elems (chainOutputs chain), out ^. addrTxOutL == walletAddress, out ^. referenceScriptTxOutL /= SNothing, let Coin lovelace = out ^. coinTxOutL])

-- | How the advice names the figure.
enoughIs :: FundsShort -> String -> String
enoughIs short rest = "one output of " <> show (fundsEnough short) <> " lovelace that holds nothing else" <> rest

-- | What the line of a registration refused for limits that would not stand still says.
limitsMoved :: String
limitsMoved = "ckeri: registry register refused by the command, before any transaction: the network's limits changed while the registration was prepared; nothing was sent"

rereading :: Spec
rereading = describe "#934 register reads the network's parameters again when its rehearsal ends" $ around_ withinOneMinute $ do
    it "rehearses once when they stand" $ do
        (outcome, evaluations, _) <- under (\_ current -> current)
        outcome `shouldSatisfy` isRight
        evaluations `shouldBe` 4

    it "rehearses once more when they changed, and the second rehearsal decides" $ do
        -- a booking that did not fit under the limits first read fits under those read after
        (outcome, _, sent) <- under (\n current -> if n == 0 then current & ppMaxTxExUnitsL .~ ExUnits 2_000_000 10_000_000_000 else current)
        outcome `shouldSatisfy` isRight
        sent `shouldBe` 2
        -- and the other way round
        (refused, _, unsent) <- under (\n current -> if n == 0 then current else current & ppMaxTxExUnitsL .~ ExUnits 2_000_000 10_000_000_000)
        either (unlines . renderRegisterFailure) (const "") refused `shouldSatisfy` ("against limits of 2000000 and 10000000000" `isInfixOf`)
        unsent `shouldBe` 0

    it "refuses in one line, with nothing sent, when they changed again during the second" $ do
        (outcome, evaluations, sent) <- under (\n current -> current & ppMaxTxExUnitsL .~ ExUnits (20_000_000 + fromIntegral n) 10_000_000_000)
        either renderRegisterFailure (const []) outcome `shouldBe` [limitsMoved]
        (evaluations, sent) `shouldBe` (8, 0)
  where
    -- a registration whose nth read of the parameters (from 0) answers what the chain holds, changed as given: its outcome, the
    -- evaluations made before anything was sent and the transactions sent
    under changed = do
        export <- loadExport "kli-export-single.cesr"
        world <- newWorld 1_000
        readsMade <- newIORef (0 :: Int)
        evaluations <- newIORef (0 :: Int)
        let runtime = runtimeOf noFaults world
            transactions = rtTransactions runtime
            moving =
                transactions
                    { trQueryProtocolParams = do
                        earlier <- atomicModifyIORef' readsMade (\n -> (n + 1, n))
                        changed earlier <$> trQueryProtocolParams transactions
                    , trForesee = \held tx -> modifyIORef' evaluations (+ 1) >> trForesee transactions held tx
                    }
        sent0 <- length <$> accepted world
        outcome <- registerRegistration runtime{rtTransactions = moving} (\_ -> pure ()) (registerRequestOf world export)
        sent <- subtract sent0 . length <$> accepted world
        (,,) outcome <$> readIORef evaluations <*> pure sent

-- | Singular's write as a run for an external signer meets it: what the command settles is kept and counted, and nothing is sent.
stagingWriter :: IORef Int -> RegistryRuntime -> RegistryWriter
stagingWriter staged runtime _tracer command _opened _provider _timeout _token body = do
    fields <- body True noSessionProvider runtime{rtSettle = \_ tx -> modifyIORef' staged (+ 1) >> pure tx} walletAddress
    pure (receipt command Success fields)
