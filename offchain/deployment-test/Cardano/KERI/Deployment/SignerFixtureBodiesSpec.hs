{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.SignerFixtureBodiesSpec
Description : the returns to the refund address and the fold of a registration as the builders make them (#762, #899)

The two returns the payment rule is judged on (rules/fixtures/signer/request-return and registration-return): the return of a booked request, and the return of the
registration of a terminal key, each built by the library's own builder over the registry the mock chain deployed, with fixed keys and clock. The refund is one output
that carries the repayment datum naming the request, which is checked here whatever the environment. When KERI_SIGNER_BODIES_DIR names a directory, the example also writes there, for each
return, the body as built (NAME.unaltered.cbor), the same body after a stranger output, a foreign output and a foreign script were added (NAME.altered.cbor),
the transaction that booked the request the return spends (NAME.producer.cbor, whose output datum is the datum of the resolved input), the transactions that
produced the outputs the return reads by reference (NAME.referenceN.cbor, in the order of the reference inputs), the overlay of the registry (NAME.overlay.ttl, the package overlay the command writes) and the signer's own overlay (NAME.local-overlay.ttl, naming the key that pays). The fixtures are those
bodies converted by @cq-rdf body@.

The fold of a booked registration (rules/fixtures/signer/registration-fold, #899) is built by the command's own fold over the same mock chain, and written the same way with,
beside it, the same body whose treasury donation is raised by ten ada (NAME.raised.cbor) and the rule set package the command writes for that registry (NAME.package), so
that a signer's wallet can be shown both.
-}
module Cardano.KERI.Deployment.SignerFixtureBodiesSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), RegistrationData (..), SpendAction (..), spendActionData)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (renderNamedStop)
import Cardano.KERI.Deployment.Registry.Command.Overlay (renderLocalOverlay)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Return
import Cardano.KERI.Deployment.Registry.Transaction.Balance (redeemerMap, scriptExUnits)
import Cardano.KERI.Deployment.Registry.Transaction.Types (repaymentDatumOf)
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec (Prepared (..), State (..), advanceCommand, claimedFirst, first', liftCommand, movedBy, prepare)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedThroughSingular)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.RulesPackageSpec (packageLine, runLine)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (mkRequireAllOfTimelock)
import Cardano.Ledger.Alonzo.Scripts (AlonzoScript (NativeScript), AsIx (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, feeTxBodyL, inputsTxBodyL, mkBasicTxBody, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (..), StrictMaybe (SJust), TxIx (..))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxBody (treasuryDonationTxBodyL)
import Cardano.Ledger.Core (Script, eraProtVerHigh, hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_, void, when, (>=>))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Foldable (toList)
import Data.List (nubBy)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PlutusCore
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The return built for a booking, over a registry the mock chain deployed: the body, the transaction that booked the request it spends (the producer of its input), the transactions that produced the outputs it reads by reference, in the order of the reference inputs, the overlay of the registry and the key that pays.
returnBody :: Bool -> IO (ConwayTx, ConwayTx, [ConwayTx], BS.ByteString, KeyHash Payment)
returnBody terminal = do
    world <- newAttestedWorld 1_000
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    rulesFolder <- getEnv "KERI_SIGNER_RULES"
    single <- loadExport "kli-export-single.cesr"
    when terminal (setRegistryRoot world [] [keyOf single])
    (request, record) <- bookDirectly world single
    let slotMs = worldSlotMs world
    setTip world ((requestProcessDeadline record - originMs + slotMs - 1) `div` slotMs)
    void . either (fail . show) pure
        =<< returnBookedRequest
            (runtimeOf noFaults world)
            (const (pure ()))
            ReturnInput
                { returnBlueprint = worldBlueprint world
                , returnIdentity = deployedIdentity (worldDeployed world)
                , returnRecord = deployedRecord (worldDeployed world)
                , returnRequestOutput = request
                , returnPayerAddress = folderAddress
                }
    returnTx <- last <$> accepted world
    transactions <- accepted world
    let TxIn bookedId _ = request
    producer <- case [tx | tx <- transactions, txIdTx tx == bookedId] of
        [tx] -> pure tx
        found -> fail ("the transaction that booked the request is not one accepted transaction: " <> show (length found))
    -- the registry's configuration record, where the minimum tip is, is one of the outputs the return reads by reference
    references <- forM (Set.toList (returnTx ^. bodyTxL . referenceInputsTxBodyL)) $ \(TxIn referenceId _) ->
        case [tx | tx <- transactions, txIdTx tx == referenceId] of
            [tx] -> pure tx
            found -> fail ("the producer of a reference input is not one accepted transaction: " <> show (length found))
    -- exactly one output is the refund: the repayment datum naming the request, inline
    [out | out <- toList (returnTx ^. bodyTxL . outputsTxBodyL), out ^. datumTxOutL == mkInlineDatum (repaymentDatumOf request)] `shouldSatisfy` ((== 1) . length)
    overlay <- withSystemTempDirectory "return-overlay" $ \work -> do
        let package = work </> "package"
        writeRegistryPackage world blueprint rulesFolder package
        BS.readFile (package </> "overlay" </> "ckeri.overlay.ttl")
    payer <- payerKey
    pure (returnTx, producer, references, overlay, payer)

-- | The rule set package the command writes for the registry of the world, into a directory that does not exist yet.
writeRegistryPackage :: World -> FilePath -> FilePath -> FilePath -> IO ()
writeRegistryPackage world blueprint rulesFolder package = do
    (code, _, err) <- runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--rules", rulesFolder, "--package-out", package])
    (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)

-- | The key that pays a return or a fold of the world.
payerKey :: IO (KeyHash Payment)
payerKey = keyPaying folderAddress

-- | The key of a wallet's address.
keyPaying :: Addr -> IO (KeyHash Payment)
keyPaying = \case
    Addr _ (KeyHashObj key) _ -> pure key
    _ -> fail "the payer is a key"

-- | Registrations folded by the folder of the world with the command's own fold: the body as built, the transactions that produced the outputs it spends and reads by reference (none for the folder's own funds, which no transaction of the world made), and the world.
data Folded = Folded
    { foldedBody :: ConwayTx
    , foldedSpent :: [ConwayTx]
    , foldedRead :: [ConwayTx]
    , foldedRecord :: RegistrationData
    -- ^ the record of the first request folded
    , foldedRequestAddress :: Addr
    -- ^ where the requests are held: the application script
    , foldedWorld :: World
    }

-- | A booking for each export, then one fold of them all.
foldRegistrationBody :: [FilePath] -> IO Folded
foldRegistrationBody names = do
    world <- newAttestedWorldFunding [(TxIn (txIdTx folderFunding) (TxIx index), out) | (index, (_, out)) <- zip [0 ..] folderOutputs] 1_000
    booked <- forM names (loadExport >=> bookDirectly world)
    let requests = map fst booked
    outcome <- foldedThroughSingular world folderAddress requests
    void (either (fail . ("the fold did not settle: " <>) . unwords . renderNamedStop) pure outcome)
    transactions <- accepted world
    let foldTx = last transactions
        producerOf (TxIn made _) = [tx | tx <- folderFunding : transactions, txIdTx tx == made]
        spent = Set.toList (foldTx ^. bodyTxL . inputsTxBodyL)
        taken = spent <> Set.toList (foldTx ^. bodyTxL . collateralInputsTxBodyL)
    references <- forM (Set.toList (foldTx ^. bodyTxL . referenceInputsTxBodyL)) $ \reference ->
        case producerOf reference of
            [tx] -> pure tx
            found -> fail ("the producer of a reference input is not one accepted transaction: " <> show (length found))
    -- every request is one of the spent inputs, and a transaction of the world made it
    (all (`elem` spent) requests, map (length . producerOf) requests) `shouldBe` (True, map (const 1) requests)
    (record, first) <- case (booked, requests) of
        ((_, record) : _, request@(TxIn _ (TxIx index)) : _) -> case producerOf request of
            [tx] -> pure (record, toList (tx ^. bodyTxL . outputsTxBodyL) !! fromIntegral index ^. addrTxOutL)
            _ -> fail "the request has no producer"
        _ -> fail "no request was booked"
    pure
        Folded
            { foldedBody = foldTx
            , foldedSpent = nubBy (\a b -> txIdTx a == txIdTx b) (concatMap producerOf taken)
            , foldedRead = references
            , foldedRecord = record
            , foldedRequestAddress = first
            , foldedWorld = world
            }

-- | The transaction whose outputs are the folder's funds in the worlds of the folds.
folderFunding :: ConwayTx
folderFunding =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xb0))))) (TxIx 0))
            & outputsTxBodyL .~ StrictSeq.fromList (map snd folderOutputs)
            & feeTxBodyL .~ Coin 200_000
        )

donationOf :: ConwayTx -> Coin
donationOf tx = tx ^. bodyTxL . treasuryDonationTxBodyL

-- | What the registry of the world asks for each registration.
costOf :: World -> Coin
costOf = Coin . registrationCost . registryParameters . worldTerms

writeTx :: FilePath -> String -> ConwayTx -> IO ()
writeTx dir name = BS.writeFile (dir </> name <> ".cbor") . serialize' (eraProtVerHigh @ConwayEra)

-- | The files of a fold, when KERI_SIGNER_BODIES_DIR names a directory.
writeFold :: String -> Folded -> IO ()
writeFold name folded = do
    payer <- payerKey
    writeBody payer (foldedWorld folded) name (foldedBody folded) (foldedSpent folded) (foldedRead folded)

-- | The files of a body, when KERI_SIGNER_BODIES_DIR names a directory: the body as built and altered, the producers of what it spends and reads, the package the command writes for the registry and the overlays.
writeBody :: KeyHash Payment -> World -> String -> ConwayTx -> [ConwayTx] -> [ConwayTx] -> IO ()
writeBody payer world name body spent readBy = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    rulesFolder <- getEnv "KERI_SIGNER_RULES"
    lookupEnv "KERI_SIGNER_BODIES_DIR"
        >>= mapM_
            ( \dir -> do
                writeTx dir (name <> ".unaltered") body
                writeTx dir (name <> ".altered") (altered body)
                forM_ (zip [1 :: Int ..] spent) $ \(index, producer) -> writeTx dir (name <> ".producer" <> show index) producer
                forM_ (zip [1 :: Int ..] readBy) $ \(index, reference) -> writeTx dir (name <> ".reference" <> show index) reference
                writeRegistryPackage world blueprint rulesFolder (dir </> name <> ".package")
                BS.writeFile (dir </> name <> ".overlay.ttl") =<< BS.readFile (dir </> name <> ".package" </> "overlay" </> "ckeri.overlay.ttl")
                BS.writeFile (dir </> name <> ".local-overlay.ttl") (TE.encodeUtf8 (renderLocalOverlay Testnet payer))
            )

-- | The lovelace the termination request of the fixtures holds above the minimum tip: what its fold gives the treasury.
terminationCarrier :: Coin
terminationCarrier = Coin 2_000_000

-- | A termination request at the application script, made for the fixtures: the lovelace it holds is the carrier and the minimum tip (`termination_lovelace`), and no datum is read by the fold of a termination.
terminationRequest :: Folded -> (TxIn, ConwayTx)
terminationRequest folded = (TxIn (txIdTx producer) (TxIx 0), producer)
  where
    held = terminationCarrier <> Coin (minimumTip (registryParameters (worldTerms (foldedWorld folded))))
    producer =
        mkBasicTx
            ( mkBasicTxBody
                & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x9a))))) (TxIx 0))
                & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (foldedRequestAddress folded) (inject held))
                & feeTxBodyL .~ Coin 200_000
            )

terminationAction :: Folded -> PlutusCore.Data
terminationAction folded = spendActionData (FoldTermination (requestRegistry record) (requestKey record))
  where
    record = foldedRecord folded

-- | A fold of one termination request and nothing else, reading what the registration's fold reads.
terminationFold :: Folded -> Folded
terminationFold folded =
    folded
        { foldedBody =
            mkBasicTx
                ( mkBasicTxBody
                    & inputsTxBodyL .~ Set.singleton request
                    & referenceInputsTxBodyL .~ foldedBody folded ^. bodyTxL . referenceInputsTxBodyL
                    & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut folderAddress (inject (Coin 1_000_000)))
                    & feeTxBodyL .~ Coin 200_000
                    & treasuryDonationTxBodyL .~ terminationCarrier
                )
                & witsTxL . rdmrsTxWitsL .~ redeemerMap Map.empty [(ConwaySpending (AsIx 0), terminationAction folded, scriptExUnits)]
        , foldedSpent = [producer]
        }
  where
    (request, producer) = terminationRequest folded

-- | The registration's fold with the termination request beside it, and the carrier of the termination donated too.
withTermination :: Folded -> Folded
withTermination folded =
    folded
        { foldedBody =
            tx
                & bodyTxL . inputsTxBodyL .~ inputs
                & bodyTxL . treasuryDonationTxBodyL %~ (<> terminationCarrier)
                & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.fromList (termination : moved))
        , foldedSpent = foldedSpent folded <> [producer]
        }
  where
    tx = foldedBody folded
    (request, producer) = terminationRequest folded
    spentBefore = tx ^. bodyTxL . inputsTxBodyL
    inputs = Set.insert request spentBefore
    indexIn = fromIntegral . (`Set.findIndex` inputs)
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    moved = [(shifted purpose, value) | (purpose, value) <- Map.toList declared]
    shifted = \case
        ConwaySpending (AsIx index) -> ConwaySpending (AsIx (indexIn (Set.elemAt (fromIntegral index) spentBefore)))
        other -> other
    termination = (ConwaySpending (AsIx (indexIn request)), (Ledger.Data (terminationAction folded), scriptExUnits))

-- | The same fold with ten ada more given to the treasury than the fold gives.
raised :: ConwayTx -> ConwayTx
raised tx = tx & bodyTxL . treasuryDonationTxBodyL %~ (<> Coin 10_000_000)

-- | The body after the additions of the necessity study: a 5 ADA output at a stranger's key with a foreign token and a reference script, a 2 ADA output at a foreign script, and that script in the witness set.
altered :: ConwayTx -> ConwayTx
altered tx =
    tx
        & bodyTxL . outputsTxBodyL %~ (<> StrictSeq.fromList [strangerOut, foreignOut])
        & witsTxL . scriptTxWitsL %~ Map.insert (hashScript @ConwayEra foreignScript) foreignScript
  where
    foreignScript :: Script ConwayEra
    foreignScript = NativeScript (mkRequireAllOfTimelock mempty)
    foreignHash = hashScript @ConwayEra foreignScript
    stranger = Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x77))))) StakeRefNull
    strangerOut =
        mkBasicTxOut stranger (MaryValue (Coin 5_000_000) (MultiAsset (Map.singleton (PolicyID foreignHash) (Map.singleton (AssetName "foreign") 1))))
            & referenceScriptTxOutL .~ SJust foreignScript
    foreignOut = mkBasicTxOut (Addr Testnet (ScriptHashObj foreignHash) StakeRefNull) (MaryValue (Coin 2_000_000) mempty)

spec :: Spec
spec = describe "#762 and #899: the returns and the fold of a registration, as the builders make them" $ do
    forM_ [("request-return", False), ("registration-return", True)] $ \(name, terminal) ->
        it ("builds the " <> name <> " with the refund as one output of the repayment datum naming the request, and writes it when asked") $ do
            (returnTx, producer, references, overlay, payer) <- returnBody terminal
            lookupEnv "KERI_SIGNER_BODIES_DIR"
                >>= mapM_
                    ( \dir -> do
                        BS.writeFile (dir </> name <> ".unaltered.cbor") (serialize' (eraProtVerHigh @ConwayEra) returnTx)
                        BS.writeFile (dir </> name <> ".altered.cbor") (serialize' (eraProtVerHigh @ConwayEra) (altered returnTx))
                        BS.writeFile (dir </> name <> ".producer.cbor") (serialize' (eraProtVerHigh @ConwayEra) producer)
                        forM_ (zip [1 :: Int ..] references) $ \(index, reference) ->
                            BS.writeFile (dir </> name <> ".reference" <> show index <> ".cbor") (serialize' (eraProtVerHigh @ConwayEra) reference)
                        BS.writeFile (dir </> name <> ".overlay.ttl") overlay
                        BS.writeFile (dir </> name <> ".local-overlay.ttl") (TE.encodeUtf8 (renderLocalOverlay Testnet payer))
                    )
            BC.unpack overlay `shouldContain` "ckeri.application"

    it "builds a refutation of a claim and a lift of a suspension as the commands send them, and writes them when asked"
        $ forM_
            [ ("claim-refutation", UnderClaim, advanceCommand, Coin 13_200_000)
            , ("suspension-lift", Suspended, liftCommand, Coin 0)
            ]
        $ \(name, state, command, donation) -> do
            prepared <- prepare state claimedFirst
            void (movedBy command prepared [first'])
            let world = preparedWorld prepared
            transactions <- accepted world
            let body = last transactions
                producerOf (TxIn made _) = [tx | tx <- transactions, txIdTx tx == made]
                taken = Set.toList (body ^. bodyTxL . inputsTxBodyL) <> Set.toList (body ^. bodyTxL . collateralInputsTxBodyL)
            references <- forM (Set.toList (body ^. bodyTxL . referenceInputsTxBodyL)) $ \reference ->
                case producerOf reference of
                    [tx] -> pure tx
                    found -> fail ("the producer of a reference input is not one accepted transaction: " <> show (length found))
            donationOf body `shouldBe` donation
            -- the checkpoint it spends is one a transaction of the world made
            length (producerOf (fst (preparedSpent prepared))) `shouldBe` 1
            payer <- keyPaying walletAddress
            writeBody payer world name body (nubBy (\a b -> txIdTx a == txIdTx b) (concatMap producerOf taken)) references

    it "builds the registration-fold that gives the treasury the registration cost of the folded request, and writes it when asked" $ do
        folded <- foldRegistrationBody ["kli-export-single.cesr"]
        donationOf (foldedBody folded) `shouldBe` costOf (foldedWorld folded)
        writeFold "registration-fold" folded
        lookupEnv "KERI_SIGNER_BODIES_DIR" >>= mapM_ (\dir -> writeTx dir "registration-fold.raised" (raised (foldedBody folded)))

    it "builds a fold of two registrations that gives the treasury the registration cost of each, and writes it when asked" $ do
        folded <- foldRegistrationBody ["kli-export-2-of-5.cesr", "kli-export-single.cesr"]
        donationOf (foldedBody folded) `shouldBe` (costOf (foldedWorld folded) <> costOf (foldedWorld folded))
        writeFold "registration-fold-pair" folded

    it "writes a fold of a termination, and one of a termination beside a registration, built for the fixtures over the registry of the world" $ do
        folded <- foldRegistrationBody ["kli-export-single.cesr"]
        let ended = terminationFold folded
            mixed = withTermination folded
        -- the carrier of a termination request is what its fold gives the treasury: all but the tip
        donationOf (foldedBody ended) `shouldBe` terminationCarrier
        donationOf (foldedBody mixed) `shouldBe` (costOf (foldedWorld folded) <> terminationCarrier)
        writeFold "termination-fold" ended
        writeFold "registration-and-termination-fold" mixed
