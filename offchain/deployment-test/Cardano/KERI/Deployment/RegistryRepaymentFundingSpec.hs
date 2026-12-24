{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRepaymentFundingSpec
Description : Ada this application paid a wallet pays for its next command

A return pays a refund, and an advance a premium, to an output whose inline datum is the
application's repayment datum. The wallet's key alone unlocks it, so it is the wallet's money:
here the refund of a real return and the premium of a real advance, made by the commands and
the builders over the chain that keeps its outputs, pay for the next booking. Every other
output that carries a datum, a script or sits at an address the key does not alone unlock is
left alone.
-}
module Cardano.KERI.Deployment.RegistryRepaymentFundingSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.LedgerEvaluation (accepts, parameters)
import Cardano.KERI.Deployment.LiveRuntime (decodePaymentAddress)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Deploy (DeployRequest (..), Deployed (..), chooseSeed)
import Cardano.KERI.Deployment.Registry.Return (ReturnInput (..), returnBookedRequest)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (Funding (..), fundings)
import Cardano.KERI.Deployment.Registry.Transaction.Types (repaymentDatumOf, repaymentNamedBy)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), keyAddressText, keyEnvelope, runCaptured, withSetup)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), deployOn, loadTestBlueprint, newChain, noFaults, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedThroughSingular, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), providerOver, receiptField, scriptedFoldWriter, scriptedWriter)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), loadBlueprint)
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), hashData)
import Cardano.Ledger.Api.Tx (bodyTxL, evalTxExUnits, txIdTx)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (KeyHash (..), ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Slotting.EpochInfo (fixedEpochInfo)
import Cardano.Slotting.Slot (EpochSize (..), SlotNo (..))
import Cardano.Slotting.Time (SystemStart (..), mkSlotLength)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), bodyDeadline, bodyIdentity)
import Cardano.Wallet.Tools.Ledger.Envelope (transactionEnvelope)
import Cardano.Wallet.Tools.Ledger.SignBundle (bundleWitnesses)
import Cardano.Wallet.Tools.Vault.Payload (OpenedKey (..), parseSigningKeyEnvelope, signerFromKey)
import Control.Monad (forM_)
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, isJust, isNothing)
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.CLI.FlagGroup (signerAddress)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.BundleInspection (ChainView (..), inspectBundle, reportPasses)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import System.Directory (withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The wallet of a world
-- ---------------------------------------------------------------------------

type Output = (TxIn, TxOut ConwayEra)

ada :: Integer -> Coin
ada = Coin . (* 1_000_000)

reference :: Word8 -> TxIn
reference n = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n))))) (TxIx 0)

outputsNow :: World -> IO (Map TxIn (TxOut ConwayEra))
outputsNow world = chainOutputs <$> readIORef (worldChain world)

plant :: World -> Output -> IO ()
plant world (ref, out) =
    modifyIORef' (worldChain world) $ \chain -> chain{chainOutputs = Map.insert ref out (chainOutputs chain)}

plain :: Addr -> Integer -> TxOut ConwayEra
plain address amount = mkBasicTxOut address (MaryValue (ada amount) mempty)

{- | Leave the wallet at the address holding the named outputs and no other it could spend; the
scripts it published stay where they are.
-}
keepOnly :: World -> Addr -> [TxIn] -> IO ()
keepOnly world address kept =
    modifyIORef' (worldChain world) $ \chain -> chain{chainOutputs = Map.filterWithKey held (chainOutputs chain)}
  where
    held ref out =
        out ^. addrTxOutL /= address || ref `elem` kept || out ^. referenceScriptTxOutL /= SNothing

publishedAt :: Addr -> Map TxIn (TxOut ConwayEra) -> Map TxIn (TxOut ConwayEra)
publishedAt address = Map.filter (\out -> out ^. addrTxOutL == address && out ^. referenceScriptTxOutL /= SNothing)

{- | The one output of a transaction at the address whose inline datum is the repayment datum of
one of the outputs it spends: what the application paid that wallet.
-}
paidBy :: ConwayTx -> Addr -> IO Output
paidBy tx address = case paid of
    [one] -> pure one
    other -> fail ("the transaction pays the wallet " <> show (length other) <> " repayment outputs, not one")
  where
    spent = Set.toList (tx ^. bodyTxL . inputsTxBodyL)
    paid =
        [ (TxIn (txIdTx tx) (TxIx index), out)
        | (index, out) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
        , out ^. addrTxOutL == address
        , out ^. datumTxOutL `elem` map (mkInlineDatum . repaymentDatumOf) spent
        ]

-- ---------------------------------------------------------------------------
-- The next booking
-- ---------------------------------------------------------------------------

-- | Every transaction a command submitted, with the outputs the chain held when it did.
type Submitted = [(ConwayTx, Map TxIn (TxOut ConwayEra))]

{- | @ckeri registry register@ of the export, paid by the wallet at the address: how it ended,
its receipt (with what it wrote on standard error when it failed) and what it submitted.
-}
booking :: World -> Addr -> (FilePath -> RegistryRegisterSettings -> RegistryRegisterSettings) -> IO (ExitCode, String, Submitted)
booking world payer change = do
    seen <- newIORef []
    let base = runtimeOf noFaults world
        transactions = rtTransactions base
        recording =
            base
                { rtTransactions =
                    transactions
                        { trSubmit = \tx -> do
                            chain <- readIORef (worldChain world)
                            modifyIORef' seen (<> [(tx, chainOutputs chain)])
                            trSubmit transactions tx
                        }
                }
        opener _ use = use (recording, payer)
    (code, out, err) <-
        withSetup world $ \setup ->
            withCurrentDirectory (setupDirectory setup) $
                runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (change (setupDirectory setup) (setupRegister setup)))
    (,,) code (if code == ExitSuccess then out else out <> err) <$> readIORef seen

{- | What the command says of a wallet whose outputs pay for the premint and not for the booking
that follows it.
-}
cannotPay :: String
cannotPay =
    "refused by the command after the premint settled: the booking was not submitted: build-refused: FeeRefused \\\"the outputs that fund the transaction do not hold its payments, its fee and a change output\\\""

bookingBy :: World -> Addr -> IO (ExitCode, String, Submitted)
bookingBy world payer = booking world payer (\_ settings -> settings)

{- | The ledger's own evaluation of every script of each transaction, under the preprod
parameters, on the world's clock.
-}
scriptsAccept :: Submitted -> Expectation
scriptsAccept submitted = do
    params <- parameters
    let start = SystemStart (posixSecondsToUTCTime (fromInteger (originMs `div` 1_000)))
    submitted `shouldSatisfy` (not . null)
    forM_ submitted $ \(tx, held) ->
        accepts (Map.map (() <$) (evalTxExUnits params tx (UTxO held) (fixedEpochInfo (EpochSize 432_000) (mkSlotLength 1)) start))
            `shouldBe` True

spends :: [ConwayTx] -> TxIn -> Bool
spends transactions ref = any (\tx -> Set.member ref (tx ^. bodyTxL . inputsTxBodyL)) transactions

pledges :: [ConwayTx] -> TxIn -> Bool
pledges transactions ref = any (\tx -> Set.member ref (tx ^. bodyTxL . collateralInputsTxBodyL)) transactions

-- | One transaction spends the output and pledges it as its collateral.
spendsAndPledges :: [ConwayTx] -> TxIn -> Bool
spendsAndPledges transactions ref = any (\tx -> spends [tx] ref && pledges [tx] ref) transactions

{- | A version 1 bundle of these transactions, paid and signed for by the test key. It names no producers, which the bundle
@ckeri@ stages does: one output the example spends is planted, so no transaction produced it.
-}
bundleOf :: [ConwayTx] -> Bundle
bundleOf txs =
    Bundle
        { bundleCommand = "registry register"
        , bundleNetworkMagic = 42
        , bundleStateToken = Nothing
        , bundleSigners = keyAddressText :| []
        , bundleProducers = Nothing
        , bundleTransactions = NE.fromList (map recorded txs)
        }
  where
    recorded tx =
        BundleTransaction
            { bundleTxIdentity = bodyIdentity tx
            , bundleTxEnvelope = transactionEnvelope tx
            , bundleTxDeadline = bodyDeadline tx
            , bundleTxEffects = []
            }

-- ---------------------------------------------------------------------------
-- The two real payments
-- ---------------------------------------------------------------------------

{- | A request booked by the wallet at the address and returned after its deadline by another:
the refund the chain then holds for the first wallet.
-}
refunded :: World -> Addr -> IO Output
refunded world booker = do
    export <- loadExport "kli-export-single.cesr"
    (request, _) <- bookFrom world booker export
    setTip world 10_095
    returned <-
        returnBookedRequest
            (runtimeOf noFaults world)
            (\_ -> pure ())
            ReturnInput
                { returnBlueprint = worldBlueprint world
                , returnIdentity = deployedIdentity (worldDeployed world)
                , returnRecord = deployedRecord (worldDeployed world)
                , returnRequestOutput = request
                , returnPayerAddress = folderAddress
                }
    either (const (fail "the set-up return did not settle")) (const (pure ())) returned
    accepted world >>= \transactions -> paidBy (last transactions) booker

-- | The terms of the tests with a premium large enough to matter to a booking.
richPremium :: RegistryTerms
richPremium =
    testTerms
        { registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = 500_000_000}
        }

{- | The premium the chain holds for the wallet that sent the advance of 'advancedAfter', and the
world it is in.
-}
advanced :: IO (World, Output)
advanced = do
    (world, sent) <- advancedAfter (\_ -> pure ())
    premium <- paidBy (last sent) walletAddress
    pure (world, premium)

{- | A checkpoint registered, folded and advanced by the commands, with the wallet as the given step
leaves it before the advance: the world, and the transactions the advance settled.
-}
advancedAfter :: (World -> IO ()) -> IO (World, [ConwayTx])
advancedAfter beforeAdvance = do
    attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
    blueprint <- loadBlueprint attested >>= either fail pure
    world <- newWorldWith richPremium blueprint 1_000
    rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
    (code, said, _) <- booking world walletAddress (\_ settings -> settings{rgKliExport = rotation})
    (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
    bookingOutput <- maybe (fail "register printed no booking output") pure (receiptField "booking-output" said)
    withSetup world $ \setup -> do
        let fold = (setupFold setup){rfPending = [T.pack bookingOutput]}
            over payer = do
                chain <- readIORef (worldChain world)
                history <- accepted world
                let runtime = runtimeOf noFaults world
                session <- sessionOf runtime chain history
                pure (\_ use -> use (Provided runtime (providerOver session)) payer)
        folder <- over folderAddress
        (folded, foldSaid, _) <-
            withCurrentDirectory (setupDirectory setup) $
                runCaptured (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter folder) fold)
        (folded, foldSaid) `shouldSatisfy` ((== ExitSuccess) . fst)
        beforeAdvance world
        earlier <- length <$> accepted world
        holder <- over walletAddress
        (sent, sentSaid, sentErr) <-
            withCurrentDirectory (setupDirectory setup) $
                runCaptured $
                    runRegistryAdvanceWith
                        (worldResolver world)
                        (scriptedFoldWriter holder)
                        RegistryAdvanceSettings
                            { raProvider = rfProvider fold
                            , raBlueprint = attested
                            , raSigner = rfSigner fold
                            , raConfirmTimeout = Nothing
                            , raTrace = noTraceRequest
                            , raRegistry = rfRegistry fold
                            , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                            , raRotationExport = rotation
                            }
        (sent, sentSaid <> sentErr) `shouldSatisfy` ((== ExitSuccess) . fst)
        (,) world . drop earlier <$> accepted world

-- ---------------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------------

-- | The repayment datum of an output reference: a transaction identifier of so many bytes, and an index.
repaid :: Int -> Integer -> PLC.Data
repaid size index = PLC.Constr 0 [PLC.B (BS.replicate size 1), PLC.I index]

-- | An output of 2,000 ada at the address with the inline datum.
carrying :: PLC.Data -> Addr -> TxOut ConwayEra
carrying datum at = plain at 2_000 & datumTxOutL .~ mkInlineDatum datum

repayment :: PLC.Data
repayment = PLC.Constr 3 [repaid 32 7]

{- | The outputs a wallet may hold beside its plain ada that carry the repayment datum or one that
only resembles it, none of which is the wallet's money. The script is one a deployment published.
-}
heldBeside :: TxOut ConwayEra -> [(String, Addr -> TxOut ConwayEra)]
heldBeside published =
    [ ("the hash of the repayment datum", \at -> plain at 2_000 & datumTxOutL .~ DatumHash (hashData (Data repayment :: Data ConwayEra)))
    , ("the repayment datum and a reference script", \at -> carrying repayment at & referenceScriptTxOutL .~ (published ^. referenceScriptTxOutL))
    , ("a datum of another constructor", carrying (PLC.Constr 4 [repaid 32 7]))
    , ("a datum of no field", carrying (PLC.Constr 0 []))
    , ("a repayment of two fields", carrying (PLC.Constr 3 [repaid 32 7, PLC.I 0]))
    , ("a repayment whose reference is not wrapped", carrying (PLC.Constr 3 [PLC.B (BS.replicate 32 1), PLC.I 7]))
    , ("a repayment naming a transaction of 31 bytes", carrying (PLC.Constr 3 [repaid 31 7]))
    , ("a repayment naming a negative index", carrying (PLC.Constr 3 [repaid 32 (-1)]))
    ]

spec :: Spec
spec = describe "#943 ada this application paid a wallet pays for its next command" $ do
    describe "from real payments" $ do
        it "the refund of a real return pays for the next booking, as an input and as collateral" $ do
            world <- newWorld 1_000
            refund@(refundAt, refundOut) <- refunded world walletAddress
            refundOut ^. coinTxOutL `shouldBe` Coin 1_013_000_000
            -- alone, neither the refund nor the plain ada covers the next booking
            plant world (reference 0xd1, plain walletAddress 20)
            keepOnly world walletAddress [fst refund, reference 0xd1]
            published <- publishedAt walletAddress <$> outputsNow world
            (code, said, submitted) <- bookingBy world walletAddress
            (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
            map fst submitted `spendsAndPledges` refundAt `shouldBe` True
            scriptsAccept submitted
            -- the scripts the wallet published when it deployed are where they were
            publishedAt walletAddress <$> outputsNow world `shouldReturn` published

        it "the premium of a real advance pays for the next booking" $ do
            (world, (premiumAt, premiumOut)) <- advanced
            premiumOut ^. coinTxOutL `shouldBe` Coin 500_000_000
            plant world (reference 0xd1, plain walletAddress 1_100)
            keepOnly world walletAddress [premiumAt, reference 0xd1]
            (code, said, submitted) <- bookingBy world walletAddress
            (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
            map fst submitted `spends` premiumAt `shouldBe` True
            scriptsAccept submitted

        it "a booking whose transaction spends and pledges the refund passes the scripts and the test chain, and a bundle the test assembles from it, for a signer the test names, passes the bundle inspection and the wallet's signing" $ do
            world <- newWorld 1_000
            holder <- either fail pure (decodePaymentAddress keyAddressText)
            plant world (reference 0xd2, plain holder 2_000)
            (refundAt, _) <- refunded world holder
            plant world (reference 0xd1, plain holder 20)
            keepOnly world holder [refundAt, reference 0xd1]
            held <- outputsNow world
            tip <- readIORef (worldTip world)
            chain <- readIORef (worldChain world)
            (code, said, submitted) <- bookingBy world holder
            (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
            map fst submitted `spendsAndPledges` refundAt `shouldBe` True
            scriptsAccept submitted
            -- The bundle is assembled here from the submitted bodies, with the signer named here: what
            -- ckeri stages, and whom it names, is not shown by this example, and neither is a ledger's
            -- check of witnesses or collateral. It shows that the inspection of a bundle and the
            -- wallet's signing take such bodies.
            let bundle = bundleOf (map fst submitted)
            signers <- either fail pure (traverse (signerAddress (bundleNetworkMagic bundle)) (toList (bundleSigners bundle)))
            let report =
                    inspectBundle
                        ChainView
                            { viewParams = chainParameters chain
                            , viewTipSlot = SlotNo (fromInteger tip)
                            , viewOutputs = held
                            , viewGone = mempty
                            , viewPayers = signers
                            , viewReads = []
                            }
                        bundle
            (reportPasses report, report) `shouldSatisfy` fst
            key <- either (fail . show) pure (parseSigningKeyEnvelope (BL.toStrict (encode keyEnvelope)))
            signed <- bundleWitnesses (signerFromKey (OpenedPlain key)) bundle
            fmap (map fst) signed `shouldBe` Right (map bundleTxIdentity (toList (bundleTransactions bundle)))

    describe "beside 20 ada of plain output, too little for a booking" $ do
        it "a booking is paid by an output with the repayment datum, inline" $ do
            world <- newWorld 1_000
            (code, said, submitted) <- beside world walletAddress (carrying repayment walletAddress)
            (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
            map fst submitted `spends` reference 0xd3 `shouldBe` True

        it "a booking is refused beside every other output that carries a datum, which is left where it is" $ do
            published <- newWorld 1_000 >>= publishedOutput
            forM_ (heldBeside published) $ \(label, held) -> do
                world <- newWorld 1_000
                leftAlone label world walletAddress (held walletAddress)

        it "an address with a stake part is not the wallet's own plain key address: its repayment output is left alone, as before" $ do
            world <- newWorld 1_000
            let hashOf byte = fromJust (hashFromBytes (BS.replicate 28 byte))
                staked = Addr Testnet (KeyHashObj (KeyHash (hashOf 0x11))) (StakeRefBase (KeyHashObj (KeyHash (hashOf 0x22))))
            leftAlone ("a stake part" :: String) world staked (carrying repayment staked)

        it "a repayment output of another key is not offered at all, and stays" $ do
            world <- newWorld 1_000
            leftAlone ("another key" :: String) world walletAddress (carrying repayment folderAddress)

    describe "an advance" $
        it "is funded by a wallet whose only output to spend is a repayment, as an input and as collateral" $ do
            (_, sent) <- advancedAfter $ \world -> do
                plant world (reference 0xd3, carrying repayment walletAddress)
                keepOnly world walletAddress [reference 0xd3]
            sent `spendsAndPledges` reference 0xd3 `shouldBe` True

    describe "the repayment datum, read back" $ do
        let spent index = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.pack [0 .. 31]))))) (TxIx index)
        it "names the input its writer was given, whatever the index" $
            forM_ [0, 1, 23, 24, 255, 256, 65_535] $ \index ->
                repaymentNamedBy (repaymentDatumOf (spent index)) `shouldBe` Just (spent index)

        it "reads the form the on-chain tests spell (repayment_fixture.ak)" $
            repaymentNamedBy (PLC.Constr 3 [PLC.Constr 0 [PLC.B (BS.pack [0 .. 31]), PLC.I 7]]) `shouldBe` Just (spent 7)

        it "takes what its writer writes and nothing else" $ do
            let written =
                    [ PLC.Constr outer (PLC.Constr inner (PLC.B (BS.replicate size 1) : PLC.I index : more) : rest)
                    | outer <- [0 .. 4]
                    , inner <- [0, 1]
                    , size <- [0, 31, 32, 33]
                    , index <- [-1, 0, 65_535, 65_536]
                    , more <- [[], [PLC.I 0]]
                    , rest <- [[], [PLC.I 0]]
                    ]
                others =
                    [ PLC.Constr 3 []
                    , PLC.Constr 3 [PLC.Constr 0 []]
                    , PLC.Constr 3 [PLC.Constr 0 [PLC.B (BS.replicate 32 1)]]
                    , PLC.Constr 3 [PLC.Constr 0 [PLC.I 7, PLC.B (BS.replicate 32 1)]]
                    , PLC.Constr 3 [PLC.List [PLC.B (BS.replicate 32 1), PLC.I 7]]
                    , PLC.Constr 3 [PLC.B (BS.replicate 32 1), PLC.I 7]
                    , PLC.List [repaid 32 7]
                    , PLC.Map []
                    , PLC.B (BS.replicate 32 1)
                    , PLC.I 3
                    ]
                taken = [(datum, named) | datum <- written <> others, Just named <- [repaymentNamedBy datum]]
            map fst taken `shouldBe` [PLC.Constr 3 [repaid 32 0], PLC.Constr 3 [repaid 32 65_535]]
            map (repaymentDatumOf . snd) taken `shouldBe` map fst taken

    describe "the seed, the funding and the collateral decide by one rule" $
        it "take the plain ada and the repayment output of a payment key, and nothing else a deployment or a booking writes" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            _ <- bookDirectly world export
            chainHolds <- Map.elems <$> outputsNow world
            published <- publishedOutput world
            let hashOf byte = fromJust (hashFromBytes (BS.replicate 28 byte))
                staked = Addr Testnet (KeyHashObj (KeyHash (hashOf 0x11))) (StakeRefBase (KeyHashObj (KeyHash (hashOf 0x22))))
                script = Addr Testnet (ScriptHashObj (ScriptHash (hashOf 0x33))) StakeRefNull
                written = [datum | out <- chainHolds, Just datum <- [inlineDatumOf out], isNothing (repaymentNamedBy datum)]
                money =
                    [ ("plain ada", plain walletAddress 2_000)
                    , ("plain ada at an address with a stake part, as before", plain staked 2_000)
                    , ("the repayment datum", carrying repayment walletAddress)
                    ]
                notMoney =
                    [(label, held walletAddress) | (label, held) <- heldBeside published]
                        <> [("a datum the deployment or the booking wrote: " <> show datum, carrying datum walletAddress) | datum <- written]
                        <> [("an output the deployment published", out & coinTxOutL .~ ada 2_000) | out <- Map.elems (publishedAt walletAddress (Map.fromList (zip (map reference [1 ..]) chainHolds)))]
                        <> [ ("the repayment datum at an address with a stake part", carrying repayment staked)
                           , ("the repayment datum at a script", carrying repayment script)
                           ]
                verdict out =
                    ( isJust (chooseSeed singularFundingRules [(reference 0xd3, out)])
                    , [(map fst (fundingInputs f), fst (fundingCollateral f)) | f <- fundings singularFundingRules [] [(reference 0xd3, out)]]
                    )
                taken = (True, [([reference 0xd3], reference 0xd3)])
            -- the state, the configuration and the request at least
            length written `shouldSatisfy` (>= 3)
            forM_ money $ \(label, out) -> (label :: String, verdict out) `shouldBe` (label, taken)
            forM_ notMoney $ \(label, out) -> (label :: String, verdict out) `shouldBe` (label, (False, []))

    describe "the seed of a deploy, the first output a new registry spends" $ do
        it "may be the wallet's repayment output" $ do
            (deployed, chain) <- deployingFrom (carrying repayment walletAddress)
            either (Left . show) (const (Right ())) deployed `shouldBe` Right ()
            Map.member (reference 0xd3) (chainOutputs chain) `shouldBe` False

        it "is not an output with another datum" $ do
            (deployed, chain) <- deployingFrom (carrying (PLC.Constr 0 []) walletAddress)
            either (const True) (const False) deployed `shouldBe` True
            chainSubmissions chain `shouldBe` 0

    describe "a fold, which Singular funds" $
        it "spends the folder's repayment output, as an input and as collateral" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            (request, _) <- bookDirectly world export
            keepOnly world folderAddress []
            plant world (reference 0xd4, carrying repayment folderAddress)
            folded <- foldedThroughSingular world folderAddress [request]
            either (const (Left ("the fold did not settle" :: String))) (const (Right ())) folded `shouldBe` Right ()
            fold <- last <$> accepted world
            Set.member (reference 0xd4) (fold ^. bodyTxL . inputsTxBodyL) `shouldBe` True
            Set.member (reference 0xd4) (fold ^. bodyTxL . collateralInputsTxBodyL) `shouldBe` True
  where
    -- one of the outputs holding a script that the deployment of the world published
    publishedOutput world =
        outputsNow world >>= \outputs -> case Map.elems (publishedAt walletAddress outputs) of
            out : _ -> pure out
            [] -> fail "the deployment published no script"

    -- the next booking of a wallet holding 20 ada of plain output and the other output
    beside world payer other = do
        plant world (reference 0xd1, plain payer 20)
        plant world (reference 0xd3, other)
        keepOnly world payer [reference 0xd1, reference 0xd3]
        bookingBy world payer

    -- refused as the command always refuses a wallet that cannot pay: the premint alone was
    -- submitted, and the other output is untouched
    leftAlone label world payer other = do
        (code, said, submitted) <- beside world payer other
        (label, code) `shouldBe` (label, exitCodeOf ClientRefusal)
        (label, said) `shouldSatisfy` ((cannotPay `isInfixOf`) . snd)
        (label, length submitted) `shouldBe` (label, 1)
        map fst submitted `spends` reference 0xd3 `shouldBe` False
        map fst submitted `pledges` reference 0xd3 `shouldBe` False
        Map.member (reference 0xd3) <$> outputsNow world `shouldReturn` True

    deployingFrom out = do
        blueprint <- loadTestBlueprint
        chain <- newIORef (newChain [(reference 0xd3, out & coinTxOutL .~ ada 5_000)])
        deployed <-
            deployOn
                noFaults
                chain
                DeployRequest
                    { requestTerms = testTerms
                    , requestBlueprint = blueprint
                    , requestPayer = walletAddress
                    , requestReferenceLovelace = Nothing
                    }
        (,) deployed <$> readIORef chain
