{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRegisterReuseSpec
Description : a registration run again uses what the wallet already paid for

A @register@ that stopped part way leaves chunk certificates, and perhaps the hash
proof of the event, at the paying address. Run again by key file it sends only what
the chain lacks. Each case stops a real run on the scripted chain by having the node
refuse one of its transactions, then runs it again.
-}
module Cardano.KERI.Deployment.RegistryRegisterReuseSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.Deployment.KEL (InceptionExport)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), SubmitError (..))
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), registerEventFields, renderRegisterFailure, runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Register
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (certificateName, chunkCertificatesOf)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (inceptionProofName)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, withSetup)
import Cardano.KERI.Deployment.RegistryChunkCertificateSpec (groupInception)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), Faults (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedWriter)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.RegistryVaultSpec (developmentMagic, keyA, rightPassphrase, sealed, vaultFileIn, withBooking)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), transactionId)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Types (ConnectionLost (..))
import Control.Exception (SomeException, throwIO, try)
import Control.Monad (forM_, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (atomicModifyIORef', modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import Singular.CLI.FlagGroup (DevelopmentPassphrase (..), Signer (..))
import System.Directory (withCurrentDirectory)
import System.Exit (ExitCode (..))
import Test.Hspec

-- | A run of a registration: its outcome, what it reported and the transactions the chain took from it.
data Run = Run
    { ran :: Either RegisterFailure Registered
    , reports :: [RegisterEvent]
    , sent :: [ConwayTx]
    }

runOver :: RegistryRuntime -> World -> RegisterRequest -> IO Run
runOver runtime world request = do
    counted <- length <$> accepted world
    events <- newIORef []
    outcome <- registerRegistration runtime (\event -> modifyIORef' events (<> [event])) request
    Run outcome <$> readIORef events <*> (drop counted <$> accepted world)

again :: World -> InceptionExport -> IO Run
again world export = runOver (runtimeOf noFaults world) world (registerRequestOf world export)

succeeded :: Run -> IO Registered
succeeded = either (fail . ("the run did not book: " <>) . show) pure . ran

{- | A registration stopped by the node refusing its transaction of this number (0 the first): the transactions before it, which stay on the
chain.
-}
stoppedAt :: Int -> World -> InceptionExport -> IO [ConwayTx]
stoppedAt n world export = do
    counted <- submissionsMade world
    landedBefore <- length <$> accepted world
    outcome <- try @SomeException (registerRegistration (runtimeOf noFaults{rejectSubmissionAt = Just (counted + n)} world) (\_ -> pure ()) (registerRequestOf world export))
    case outcome of
        Right (Right _) -> fail "the registration was not stopped"
        _ -> pure ()
    landed <- drop landedBefore <$> accepted world
    length landed `shouldBe` n
    pure landed

firstOutput :: ConwayTx -> TxIn
firstOutput tx = TxIn (transactionId tx) (TxIx 0)

proofOf :: World -> ConwayTx -> IO TxIn
proofOf world tx = maybe (fail "the transaction made no hash proof") pure (proofOutputOf world tx)

spentBy, readBy :: ConwayTx -> [TxIn]
spentBy tx = toList (tx ^. bodyTxL . inputsTxBodyL)
readBy tx = toList (tx ^. bodyTxL . referenceInputsTxBodyL)

outputOf :: World -> TxIn -> IO (TxOut ConwayEra)
outputOf world ref = readIORef (worldChain world) >>= maybe (fail ("not on the chain: " <> show ref)) pure . Map.lookup ref . chainOutputs

-- | The chain forgets the outputs named and holds the ones given.
replaced :: World -> [TxIn] -> [(TxIn, TxOut ConwayEra)] -> IO ()
replaced world gone given =
    modifyIORef' (worldChain world) $ \chain ->
        chain{chainOutputs = Map.union (Map.fromList given) (foldr Map.delete (chainOutputs chain) gone)}

-- | The paying wallet keeps what the deployment published and the outputs named, and holds beside them the outputs given.
walletKeeps :: World -> [TxIn] -> [(TxIn, TxOut ConwayEra)] -> IO ()
walletKeeps world kept given =
    modifyIORef' (worldChain world) $ \chain ->
        let stays ref out = out ^. addrTxOutL /= walletAddress || out ^. referenceScriptTxOutL /= SNothing || ref `elem` kept
         in chain{chainOutputs = Map.union (Map.fromList given) (Map.filterWithKey stays (chainOutputs chain))}

-- | An output a test plants, by one byte: the lower the byte, the lower the reference.
planted :: Word8 -> TxIn
planted tag = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 tag))))) (TxIx 0)

plain :: Integer -> TxOut ConwayEra
plain lovelace = mkBasicTxOut walletAddress (MaryValue (Coin lovelace) mempty)

-- | A policy that is none of the registry's.
elsewhere :: PolicyID
elsewhere = PolicyID (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 0x77))))

tokens :: PolicyID -> [(ByteString, Integer)] -> MultiAsset
tokens policy names = MultiAsset (Map.singleton policy (Map.fromList [(AssetName (SBS.toShort name), quantity) | (name, quantity) <- names]))

-- | This many tokens of the other policy, each with a name of 32 bytes.
many :: Int -> MultiAsset
many count = tokens elsewhere [(BS.replicate 30 0x61 <> BS.pack [fromIntegral (i `div` 256), fromIntegral i], 1) | i <- [1 .. count]]

valueOf :: TxOut ConwayEra -> MaryValue
valueOf out = out ^. valueTxOutL

assetsOfOutput :: TxOut ConwayEra -> MultiAsset
assetsOfOutput out = case valueOf out of MaryValue _ assets -> assets

lovelaceOfOutput :: TxOut ConwayEra -> Integer
lovelaceOfOutput out = case valueOf out of MaryValue (Coin lovelace) _ -> lovelace

withValue :: Integer -> MultiAsset -> TxOut ConwayEra -> TxOut ConwayEra
withValue lovelace assets out = out & valueTxOutL .~ MaryValue (Coin lovelace) assets

policyOf :: TxOut ConwayEra -> IO PolicyID
policyOf out = case assetsOfOutput out of
    MultiAsset assets -> maybe (fail "the output holds no token") (pure . fst) (Map.lookupMin assets)

heldCertificates :: Run -> [(Int, TxIn)]
heldCertificates run = [(fromIntegral index, ref) | CertificateHeld index ref <- reports run]

heldProofs :: Run -> [TxIn]
heldProofs run = [ref | ProofHeld ref <- reports run]

mintedCertificates :: Run -> [Int]
mintedCertificates run = [fromIntegral (settledChunk c) | CertificateSettled c <- reports run]

preminted :: Run -> Int
preminted run = length [() | PremintSettledForBooking{} <- reports run]

shortOf :: Run -> IO FundsShort
shortOf run = case ran run of
    Left (RegisterFundsShort short) -> pure short
    other -> fail ("not a refusal for funds: " <> show other)

single :: IO InceptionExport
single = loadExport "kli-export-single.cesr"

spec :: Spec
spec = describe "#939 a registration run again uses what the wallet already paid for" $ around_ withinOneMinute $ do
    sending
    finding
    ignoring
    spentMeanwhile
    commandSays

sending :: Spec
sending = describe "sends only what the chain lacks" $ do
    forM_ [("one chunk", single, 1), ("two chunks", groupInception, 3)] $ \(label, getExport, booking) ->
        it ("sends the booking alone, spending the hash proof it holds, for an event of " <> label) $ do
            world <- newWorld 1_000
            export <- getExport
            landed <- stoppedAt booking world export
            proof <- proofOf world (last landed)
            run <- again world export
            result <- succeeded run
            length (sent run) `shouldBe` 1
            forM_ (sent run) $ \tx -> spentBy tx `shouldSatisfy` elem proof
            (heldProofs run, heldCertificates run) `shouldBe` ([proof], [])
            (preminted run, mintedCertificates run) `shouldBe` (0, [])
            registeredPremint result `shouldBe` transactionId (last landed)
            map transactionId (sent run) `shouldBe` [registeredTransaction result]

    it "sends the premint and the booking when it holds every chunk certificate" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 2
        forM_ (take 1 (sent run)) $ \premint -> readBy premint `shouldMatchList` certificates
        heldCertificates run `shouldBe` zip [0, 1] certificates
        (mintedCertificates run, preminted run) `shouldBe` ([], 1)

    it "sends the missing certificate, the premint and the booking when it holds one of two" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 1 world export
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 3
        case sent run of
            [second, premint, _] -> readBy premint `shouldMatchList` (certificates <> [firstOutput second])
            other -> expectationFailure ("not three transactions: " <> show (length other))
        heldCertificates run `shouldBe` zip [0] certificates
        mintedCertificates run `shouldBe` [1]

    forM_ [("one chunk", single), ("two chunks", groupInception)] $ \(label, getExport) ->
        it ("sends the same transactions as a run that does not look, when it holds nothing of an event of " <> label) $ do
            export <- getExport
            let from reuses = do
                    world <- newWorld 1_000
                    run <- runOver (runtimeOf noFaults world) world (registerRequestOf world export){registerReusesPaid = reuses}
                    _ <- succeeded run
                    pure (map transactionId (sent run), heldCertificates run, heldProofs run)
            looking <- from True
            notLooking <- from False
            looking `shouldBe` notLooking

    it "books from a wallet that could not pay the certificates again, and names the smaller figure" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        walletKeeps world certificates [(planted 0xb1, plain 1_000_000)]
        let request = registerRequestOf world export
            run reuses = runOver (runtimeOf noFaults world) world request{registerReusesPaid = reuses}
        held <- fundsEnough <$> (shortOf =<< run True)
        fresh <- fundsEnough <$> (shortOf =<< run False)
        held `shouldSatisfy` (< fresh)
        -- far enough under the figure that a run which pays the certificates again is refused, the ada of their outputs included
        walletKeeps world certificates [(planted 0xb1, plain (held - 2_500_000))]
        _ <- shortOf =<< run False
        booked <- run True
        _ <- succeeded booked
        length (sent booked) `shouldBe` 2

finding :: Spec
finding = describe "finds what it paid for by its bytes" $ do
    it "stops with nothing submitted when the paying address cannot be read, and does not pay again for what it holds" $ do
        world <- newWorld 1_000
        export <- single
        _ <- stoppedAt 1 world export
        looked <- newIORef (0 :: Int)
        counted <- submissionsMade world
        let runtime = runtimeOf noFaults world
            -- only the first read of the paying address fails: a run that went on without it would pay for the proof again
            failingFirst address = do
                nth <- atomicModifyIORef' looked (\n -> (n + 1, n))
                when (nth == 0) (throwIO ConnectionLost)
                rtUtxosAt runtime address
        run <- runOver runtime{rtUtxosAt = failingFirst} world (registerRequestOf world export)
        ran run `shouldBe` Left (RegisterTransaction (NodeFailed (show ConnectionLost)))
        submissionsMade world >>= (`shouldBe` counted)

    it "finds two certificates that sit in one output with other tokens" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        outputs <- mapM (outputOf world) certificates
        case outputs of
            out : _ -> replaced world certificates [(planted 0xb7, withValue (5_000_000 + sum (map lovelaceOfOutput outputs)) (foldMap assetsOfOutput outputs <> many 3) out)]
            [] -> fail "no certificate landed"
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 2
        forM_ (take 1 (sent run)) $ \premint -> readBy premint `shouldBe` [planted 0xb7]
        heldCertificates run `shouldBe` [(0, planted 0xb7), (1, planted 0xb7)]

    it "finds a hash proof that sits in an output with other tokens" $ do
        world <- newWorld 1_000
        export <- single
        proof <- proofOf world . last =<< stoppedAt 1 world export
        out <- outputOf world proof
        replaced world [proof] [(planted 0xb8, withValue (lovelaceOfOutput out + 2_000_000) (assetsOfOutput out <> many 3) out)]
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 1
        forM_ (sent run) $ \booking -> spentBy booking `shouldSatisfy` elem (planted 0xb8)

    it "counts two copies of a certificate that sit in one output, as the premint reads them" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        forM_ (take 1 certificates) $ \ref -> do
            out <- outputOf world ref
            replaced world [ref] [(ref, withValue (lovelaceOfOutput out) (assetsOfOutput out <> assetsOfOutput out) out)]
        run <- again world export
        _ <- succeeded run
        (length (sent run), heldCertificates run, mintedCertificates run) `shouldBe` (2, zip [0 ..] certificates, [])
        forM_ (take 1 (sent run)) $ \premint -> readBy premint `shouldMatchList` certificates

    it "takes the lower reference of two copies of a certificate" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        copy <- mapM (outputOf world) (take 1 certificates)
        replaced world [] [(planted 0x00, out) | out <- copy]
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 2
        lookup 0 (heldCertificates run) `shouldBe` Just (planted 0x00)
        forM_ (take 1 (sent run)) $ \premint -> readBy premint `shouldMatchList` (planted 0x00 : drop 1 certificates)

    it "leaves a hash proof that sits with more tokens than a booking can carry, and premints a new one" $ do
        world <- newWorld 1_000
        export <- single
        proof <- proofOf world . last =<< stoppedAt 1 world export
        out <- outputOf world proof
        replaced world [proof] [(planted 0xb9, withValue 2_000_000_000 (assetsOfOutput out <> many 141) out)]
        run <- again world export
        _ <- succeeded run
        length (sent run) `shouldBe` 2
        [outputs | HeldSetAside outputs <- reports run] `shouldBe` [[planted 0xb9]]
        heldProofs run `shouldBe` []

ignoring :: Spec
ignoring = describe "uses nothing that is not this run's" $ do
    forM_ [("two of this event's proof", \name -> [(name, 2)]), ("this event's proof beside another", \name -> [(name, 1), (BS.replicate 32 0x05, 1)])] $ \(label, held) ->
        it ("uses no output that holds " <> label <> " under the proof policy") $ do
            world <- newWorld 1_000
            export <- single
            proof <- proofOf world . last =<< stoppedAt 1 world export
            out <- outputOf world proof
            policy <- policyOf out
            replaced world [proof] [(proof, withValue (lovelaceOfOutput out) (tokens policy (held (inceptionProofName export))) out)]
            run <- again world export
            _ <- succeeded run
            (length (sent run), heldProofs run, preminted run) `shouldBe` (2, [], 1)

    it "uses no proof of another event" $ do
        world <- newWorld 1_000
        other <- groupInception
        _ <- stoppedAt 3 world other
        export <- single
        run <- again world export
        _ <- succeeded run
        (length (sent run), heldProofs run, preminted run) `shouldBe` (2, [], 1)

    it "uses no token of the same name under another policy" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- either (fail . show) pure (chunkCertificatesOf export)
        replaced
            world
            []
            [ (planted tag, mkBasicTxOut walletAddress (MaryValue (Coin 5_000_000) (tokens elsewhere [(name, 1)])))
            | (tag, name) <- zip [0x01 ..] (inceptionProofName export : map certificateName certificates)
            ]
        run <- again world export
        _ <- succeeded run
        (length (sent run), heldProofs run, heldCertificates run) `shouldBe` (4, [], [])

    it "uses no copy at another address" $ do
        world <- newWorld 1_000
        export <- groupInception
        landed <- stoppedAt 3 world export
        forM_ (map firstOutput landed) $ \ref -> do
            out <- outputOf world ref
            replaced world [ref] [(ref, out & addrTxOutL .~ folderAddress)]
        run <- again world export
        _ <- succeeded run
        (length (sent run), heldProofs run, heldCertificates run) `shouldBe` (4, [], [])

    it "uses nothing in a run that only stages" $ do
        world <- newWorld 1_000
        export <- single
        _ <- stoppedAt 1 world export
        run <- runOver (runtimeOf noFaults world){rtStaged = True} world (registerRequestOf world export)
        _ <- succeeded run
        (length (sent run), heldProofs run) `shouldBe` (2, [])

    it "says of a certificate that sits with the wallet's money that funds are short, never that somebody spent it" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificate <- map firstOutput <$> stoppedAt 1 world export
        outputs <- mapM (outputOf world) certificate
        walletKeeps
            world
            []
            -- the plain output covers a mint's collateral and not its whole cost, so a mint takes a second output: never the one that holds the certificate
            ( (planted 0xb1, plain 3_120_000)
                : (planted 0xb3, mkBasicTxOut walletAddress (MaryValue (Coin 60_000_000) (many 1)))
                : [(planted 0xb2, withValue 100_000_000 (assetsOfOutput out) out) | out <- outputs]
            )
        counted <- submissionsMade world
        foreseen <- newIORef []
        let runtime = runtimeOf noFaults world
            transactions = rtTransactions runtime
            watched = transactions{trForesee = \held tx -> modifyIORef' foreseen (tx :) >> trForesee transactions held tx}
        run <- runOver runtime{rtTransactions = watched} world (registerRequestOf world export)
        _ <- shortOf run
        submissionsMade world >>= (`shouldBe` counted)
        -- a mint did take a second output: with the plain one alone there would be nothing to choose
        readIORef foreseen >>= (`shouldSatisfy` elem (planted 0xb3)) . concatMap spentBy

spentMeanwhile :: Spec
spentMeanwhile = describe "stops when a found output is spent before its use, and pays nothing more" $ do
    it "sends nothing when the hash proof is gone once the rehearsal is over" $ do
        world <- newWorld 1_000
        export <- single
        proof <- proofOf world . last =<< stoppedAt 1 world export
        reads' <- newIORef (0 :: Int)
        let runtime = runtimeOf noFaults world
            transactions = rtTransactions runtime
            -- the parameters are read before the rehearsal and after it
            moving =
                transactions
                    { trQueryProtocolParams = do
                        earlier <- atomicModifyIORef' reads' (\n -> (n + 1, n))
                        when (earlier == 1) (replaced world [proof] [])
                        trQueryProtocolParams transactions
                    }
        run <- runOver runtime{rtTransactions = moving} world (registerRequestOf world export)
        ran run `shouldBe` Left (RegisterHeldSpent [proof])
        sent run `shouldBe` []
        let said = either (unlines . renderRegisterFailure) (const "") (ran run)
        said `shouldSatisfy` (("output " <> renderTxIn proof <> ", found on the chain, is no longer unspent") `isInfixOf`)
        said `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)

    it "builds no premint when a certificate it found is gone after the missing one settled" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 1 world export
        counted <- length <$> accepted world
        outcome <-
            registerRegistration
                (runtimeOf noFaults world)
                ( \case
                    CertificateSettled _ -> replaced world certificates []
                    _ -> pure ()
                )
                (registerRequestOf world export)
        case outcome of
            Left (RegisterAfterCertificates [minted] (RegisterHeldSpent gone)) -> (settledChunk minted, gone) `shouldBe` (1, certificates)
            other -> expectationFailure ("not a stop for a spent certificate: " <> show other)
        now <- length <$> accepted world
        now `shouldBe` counted + 1

commandSays :: Spec
commandSays = describe "at the command" $ do
    it "says every output it uses before it submits anything" $ do
        world <- newWorld 1_000
        export <- groupInception
        certificates <- map firstOutput <$> stoppedAt 2 world export
        -- the certificate of the first chunk is gone: its mint is submitted by this run, ahead of the premint that reads the one held
        replaced world (take 1 certificates) []
        counted <- submissionsMade world
        said <- newIORef []
        _ <-
            registerRegistration
                (runtimeOf noFaults world)
                ( \case
                    CertificateHeld index _ -> submissionsMade world >>= \submitted -> modifyIORef' said (<> [(index, submitted)])
                    _ -> pure ()
                )
                (registerRequestOf world export)
        readIORef said >>= (`shouldBe` [(1, counted)])

    it "says on the screen and in the receipt what was found and used, with its output and no fee" $ do
        world <- newWorld 1_000
        export <- single
        proof <- proofOf world . last =<< stoppedAt 1 world export
        withSetup world $ \setup -> do
            (opener, _) <- openerOver noFaults world walletAddress
            (code, out, err) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            receiptField "held-proof-output" out `shouldBe` Just (renderTxIn proof)
            (receiptField "premint-transaction" out, receiptField "premint-fee" out, receiptField "proof-output" out) `shouldBe` (Nothing, Nothing, Nothing)
            err `shouldSatisfy` (("already on the chain, used: the hash proof of this event, output " <> renderTxIn proof) `isInfixOf`)

    it "names a found certificate in the receipt by its chunk" $
        registerEventFields 0 (CertificateHeld 1 (planted 0xb1))
            `shouldBe` [("certificate-1-held-output", T.pack (renderTxIn (planted 0xb1)))]

    it "builds every transaction of its own when the key is in a vault" $ do
        world <- newWorld 1_000
        export <- single
        _ <- stoppedAt 1 world export
        vaultBytes <- sealed rightPassphrase keyA
        withBooking world $ \work settings -> do
            vault <- vaultFileIn work vaultBytes
            (opener, _) <- openerOver noFaults world walletAddress
            counted <- length <$> accepted world
            (code, out, err) <-
                withCurrentDirectory work $
                    runCaptured
                        ( runRegistryRegisterWith
                            (worldResolver world)
                            (scriptedWriter opener)
                            settings{rgSigner = SignerVault vault Nothing Nothing (Just (DevelopmentPassphrase rightPassphrase))}
                        )
            (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
            now <- length <$> accepted world
            (now - counted, receiptField "held-proof-output" out) `shouldBe` (2, Nothing)
            receiptField "premint-transaction" out `shouldSatisfy` (/= Nothing)
            developmentMagic `shouldBe` 42

    it "builds every transaction of its own for an external signer" $ do
        world <- newWorld 1_000
        export <- single
        _ <- stoppedAt 1 world export
        withSetup world $ \setup -> do
            (opener, _) <- openerOver noFaults world walletAddress
            counted <- length <$> accepted world
            let external = (setupRegister setup){rgSigner = SignerExternal "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d" (setupDirectory setup <> "/register.bundle")}
            (_, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) external))
            now <- length <$> accepted world
            (now - counted, receiptField "held-proof-output" out) `shouldBe` (2, Nothing)
