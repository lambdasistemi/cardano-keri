{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryChunkCertificateSpec
Description : the certificate transactions and the premint of an event over 1,024 bytes, as the builders write them and the ledger evaluates them

An inception over 1,024 bytes is hashed in chunks of 1,024 bytes: one transaction mints the certificate of each chunk, and the
premint reads them. Every expected name and value is computed here from the event's own bytes with the BLAKE3 chunk functions,
and the real validators, run by the ledger's own script evaluator, decide whether the transactions are accepted.
-}
module Cardano.KERI.Deployment.RegistryChunkCertificateSpec (spec, groupInception, wideInception, chunksOf, mintedBy, redeemersOf) where

import Cardano.KERI.AID.Blake3.Chunks (chunkCertificateName, chunkValue)
import Cardano.KERI.AID.Checkpoint.EventDecoder (decodeSaidPreimage)
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rule (..), inception)
import Cardano.KERI.Deployment.LedgerEvaluation (
    Purpose (..),
    accepts,
    evaluated,
    measuredBudgets,
    mintOf,
    negative,
    parameters,
    withMint,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Balance (hashProofExUnits, mintingIndex)
import Cardano.KERI.Deployment.Registry.Transaction.Certificate (
    ChunkCertificate (..),
    certificateName,
    certificatePolicyId,
    chunkCertificatesOf,
    mintChunkCertificate,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Register (mintHashProof, premintHashProof)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), hashProofArtifact)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (
    afterTx,
    attestedDeployment,
    built,
    interval,
    load,
    outputAt,
    pricedParameters,
    walletOf,
 )
import Cardano.KERI.Deployment.Script (ScriptArtifact (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set qualified as Set
import Data.Word (Word64)
import Lens.Micro ((%~), (&), (^.))
import PlutusCore.Data qualified as PLC
import Test.Hspec

-- | A 2-of-3 group with twelve witnesses, signed by seeds the test holds: an inception of 1,050 bytes, two chunks.
groupInception :: IO InceptionExport
groupInception = exportOf (Inception [1, 2, 3] (Count 2) [4, 5, 6] (Count 2) [20 .. 31] 9 [])

-- | An inception of more witnesses: the largest the bound admits is 2,048 bytes; this one is over it.
wideInception :: Int -> IO InceptionExport
wideInception witnesses = exportOf (Inception [1, 2, 3] (Count 2) [4, 5, 6] (Count 2) (take witnesses [20 ..]) (max 1 (witnesses - 3)) [])

exportOf :: Inception -> IO InceptionExport
exportOf spec' = either fail pure (parseInceptionExport (madeMessage (inception spec')))

-- | The chunks of the digest preimage of an event, cut as the premint cuts them.
chunksOf :: InceptionExport -> IO [ByteString]
chunksOf export = case decodeSaidPreimage (reEventBytes (inceptionEvidence export)) of
    Right preimage -> pure (cut preimage)
    Left failure -> fail ("the event has no preimage: " <> show failure)
  where
    cut bytes
        | BS.null bytes = []
        | otherwise = BS.take 1024 bytes : cut (BS.drop 1024 bytes)

-- | What the certificate of each chunk is, computed here.
expectedCertificates :: [ByteString] -> [ChunkCertificate]
expectedCertificates chunks = [ChunkCertificate i c (chunkValue i c) | (i, c) <- zip [0 ..] chunks]

redeemersOf :: ConwayTx -> Map (ConwayPlutusPurpose AsIx ConwayEra) (PLC.Data, ExUnits)
redeemersOf tx =
    let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
     in Map.map (\(Data plc, units) -> (plc, units)) redeemers

spec :: Spec
spec = describe "#706 the certificates and the premint of an event over 1,024 bytes" $ do
    certificateTransactions
    premintOfTwoChunks
    declaredUnits

mintedBy :: ConwayTx -> [(PolicyID, ByteString, Integer)]
mintedBy tx =
    let MultiAsset assets = mintOf tx
     in [(policy, SBS.fromShort name, quantity) | (policy, names) <- Map.toList assets, (AssetName name, quantity) <- Map.toList names]

holds :: TxOut ConwayEra -> PolicyID -> ByteString -> Bool
holds out policy name =
    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
     in (Map.lookup policy assets >>= Map.lookup (AssetName (SBS.toShort name))) == Just 1

certificateTransactions :: Spec
certificateTransactions = describe "the certificate transaction of one chunk" $ do
    it "mints exactly one token named by the index, the chunk and its value, and pays it to the registering wallet" $ do
        registry <- attestedDeployment
        export <- groupInception
        chunks <- chunksOf export
        length chunks `shouldBe` 2
        policy <- maybe (fail "the deployment has no certificate policy") pure (certificatePolicyId registry)
        let wallet = walletOf 0x10
        forM' (zip [0 :: Word64 ..] chunks) $ \(index, chunk) -> do
            (tx, purposes) <- built (mintChunkCertificate pricedParameters registry wallet index chunk interval Map.empty)
            let name = chunkCertificateName index chunk (chunkValue index chunk)
            mintedBy tx `shouldBe` [(policy, name, 1)]
            Set.size purposes `shouldBe` 1
            let (_, certificateOut) = outputAt tx 0
            holds certificateOut policy name `shouldBe` True
            certificateOut ^. addrTxOutL `shouldBe` payerAddress wallet
            [redeemer | (redeemer, _) <- Map.elems (redeemersOf tx)] `shouldBe` [PLC.Constr 0 [PLC.I (fromIntegral index), PLC.B chunk]]
    it "refuses an empty chunk and a chunk over 1,024 bytes before building anything" $ do
        registry <- attestedDeployment
        let attempt chunk = mintChunkCertificate pricedParameters registry (walletOf 0x10) 0 chunk interval Map.empty
        attempt "" `shouldSatisfy` isLeft'
        attempt (BS.replicate 1025 0x61) `shouldSatisfy` isLeft'
        -- the control: the largest chunk is built
        attempt (BS.replicate 1024 0x61) `shouldSatisfy` (not . isLeft')
    it "is accepted by the certificate policy under the ledger's evaluation, the full chunk and the last one" $ do
        registry <- attestedDeployment
        export <- groupInception
        chunks <- chunksOf export
        params <- parameters
        let wallet = walletOf 0x10
        forM' (zip [0 ..] chunks) $ \(index, chunk) -> do
            (tx, _) <- built (mintChunkCertificate pricedParameters registry wallet index chunk interval Map.empty)
            evaluated params (Map.fromList (payerFunds wallet)) tx `shouldSatisfy` accepts
    it "is refused when the token is named for another value: the policy computes the value itself" $ do
        registry <- attestedDeployment
        export <- groupInception
        chunks <- chunksOf export
        policy <- maybe (fail "no certificate policy") pure (certificatePolicyId registry)
        params <- parameters
        let wallet = walletOf 0x10
        chunk <- maybe (fail "the event has no chunk") pure (listToMaybe chunks)
        (tx, _) <- built (mintChunkCertificate pricedParameters registry wallet 0 chunk interval Map.empty)
        let wrong = chunkCertificateName 0 chunk (BS.replicate 32 0)
            rename = withMint (Map.adjust (const (Map.singleton (AssetName (SBS.toShort wrong)) 1)) policy)
        negative params (Map.fromList (payerFunds wallet)) tx rename mintOf [Minting policy] []
    it "gives the certificates of an event: none up to 1,024 bytes, one per chunk above" $ do
        export <- groupInception
        chunks <- chunksOf export
        chunkCertificatesOf export `shouldBe` Right (expectedCertificates chunks)
        map certificateName (expectedCertificates chunks)
            `shouldBe` [chunkCertificateName i c (chunkValue i c) | (i, c) <- zip [0 ..] chunks]
        single <- load "kli-export-single.cesr"
        chunkCertificatesOf single `shouldBe` Right []

-- | The wallet after the certificate transactions of an event, with each certificate and the output that holds it.
certifiedWallet :: RegistryDeployment -> Payer -> InceptionExport -> IO (Payer, [(ChunkCertificate, (TxIn, TxOut ConwayEra))])
certifiedWallet registry wallet export = do
    chunks <- chunksOf export
    let step (payer, done) certificate = do
            (tx, _) <-
                built
                    ( mintChunkCertificate
                        pricedParameters
                        registry
                        payer
                        (certificateIndex certificate)
                        (certificateChunk certificate)
                        interval
                        Map.empty
                    )
            pure (afterTx payer tx, done <> [(certificate, outputAt tx 0)])
    -- an event of one chunk is proved inline and needs no certificate
    foldM' step (wallet, []) (if length chunks == 1 then [] else expectedCertificates chunks)

premintOfTwoChunks :: Spec
premintOfTwoChunks = describe "the premint of the 1,050-byte group inception" $ do
    it "claims the value of each chunk in its redeemer and reads the two certificates by reference" $ do
        registry <- attestedDeployment
        export <- groupInception
        (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
        chunks <- chunksOf export
        (tx, _) <- built (premintHashProof pricedParameters registry payer export certified interval Map.empty)
        let expectedValues = [chunkValue i c | (i, c) <- zip [0 ..] chunks]
        case [redeemer | (redeemer, _) <- Map.elems (redeemersOf tx)] of
            [PLC.Constr 0 [PLC.B event, PLC.B _, PLC.List values]] -> do
                event `shouldBe` reEventBytes (inceptionEvidence export)
                values `shouldBe` map PLC.B expectedValues
            other -> fail ("the premint redeemer is not the event, the identifier and the claimed values: " <> show other)
        tx ^. bodyTxL . referenceInputsTxBodyL `shouldBe` Set.fromList (map (fst . snd) certified)
        -- it mints the proof token and nothing else, and does not spend the certificates
        let proofPolicy = PolicyID (artifactScriptHash (hashProofArtifact registry))
        map (\(p, _, q) -> (p, q)) (mintedBy tx) `shouldBe` [(proofPolicy, 1)]
        Set.fromList (toList (tx ^. bodyTxL . outputsTxBodyL) & map (^. addrTxOutL)) `shouldSatisfy` (not . null)
    it "is not built when a chunk has no certificate, or the output given does not hold it" $ do
        registry <- attestedDeployment
        export <- groupInception
        (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
        let attempt given = premintHashProof pricedParameters registry payer export given interval Map.empty
        attempt certified `shouldSatisfy` (not . isLeft')
        attempt (take 1 certified) `shouldSatisfy` isLeft'
        attempt [] `shouldSatisfy` isLeft'
        attempt (reverse certified) `shouldSatisfy` isLeft'
        -- the output of the first certificate given for the second: it holds another token
        case certified of
            [first', second'] -> attempt [first', (fst second', snd first')] `shouldSatisfy` isLeft'
            _ -> fail "the group has two certificates"
    it "does not spend a certificate to fund itself" $ do
        registry <- attestedDeployment
        export <- groupInception
        (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
        (tx, _) <- built (premintHashProof pricedParameters registry payer export certified interval Map.empty)
        let spent = tx ^. bodyTxL . inputsTxBodyL
        Set.intersection spent (Set.fromList (map (fst . snd) certified)) `shouldBe` mempty
    it "is accepted by the premint under the ledger's evaluation, and refused without one certificate" $ do
        registry <- attestedDeployment
        export <- groupInception
        (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
        params <- parameters
        (tx, _) <- built (premintHashProof pricedParameters registry payer export certified interval Map.empty)
        let utxo = Map.fromList (payerFunds payer <> map snd certified)
            proofPolicy = PolicyID (artifactScriptHash (hashProofArtifact registry))
        evaluated params utxo tx `shouldSatisfy` accepts
        negative
            params
            utxo
            tx
            (\t -> t & bodyTxL . referenceInputsTxBodyL %~ Set.delete (fst (snd (last certified))))
            (\t -> t ^. bodyTxL . referenceInputsTxBodyL)
            [Minting proofPolicy]
            []
    it "reads a certificate held twice in one output, as the policy does: a retried run that re-minted a chunk" $ do
        registry <- attestedDeployment
        export <- groupInception
        (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
        params <- parameters
        let twice out = out & valueTxOutL %~ (\(MaryValue coin (MultiAsset assets)) -> MaryValue coin (MultiAsset (Map.map (Map.map (* 2)) assets)))
            doubled = [(certificate, (ref, twice out)) | (certificate, (ref, out)) <- certified]
        (tx, _) <- built (premintHashProof pricedParameters registry payer export doubled interval Map.empty)
        evaluated params (Map.fromList (payerFunds payer <> map snd doubled)) tx `shouldSatisfy` accepts
        tx ^. bodyTxL . referenceInputsTxBodyL `shouldBe` Set.fromList (map (fst . snd) doubled)
    it "is the premint of an event of one chunk unchanged: no claimed value, no reference input" $ do
        registry <- attestedDeployment
        single <- load "kli-export-single.cesr"
        let wallet = walletOf 0x10
        old <- built (mintHashProof pricedParameters registry wallet single interval)
        (new, _) <- built (premintHashProof pricedParameters registry wallet single [] interval Map.empty)
        new `shouldBe` old
        case [redeemer | (redeemer, _) <- Map.elems (redeemersOf new)] of
            [PLC.Constr 0 [PLC.B _, PLC.B _, PLC.List []]] -> pure ()
            other -> fail ("a premint of one chunk claims values: " <> show other)
        new ^. bodyTxL . referenceInputsTxBodyL `shouldBe` mempty

-- | The premint declares what the ledger measures for it, for one chunk and for two: not a fixed constant.
declaredUnits :: Spec
declaredUnits = describe "the units the premint declares" $
    it "are the units its evaluation measures, for an event of one chunk and one of two" $ do
        registry <- attestedDeployment
        params <- parameters
        single <- load "kli-export-single.cesr"
        group <- groupInception
        forM' [("one chunk", single), ("two chunks", group)] $ \(label, export) -> do
            (payer, certified) <- certifiedWallet registry (walletOf 0x10) export
            let utxo = Map.fromList (payerFunds payer <> map snd certified)
                premint budgets = built (premintHashProof pricedParameters registry payer export certified interval budgets)
            (discovery, _) <- premint Map.empty
            let measured = Map.map (either (error . show) id) (measuredBudgets params utxo discovery)
            (declared, _) <- premint measured
            let declaredUnits' = [units | (_, units) <- Map.elems (redeemersOf declared)]
            putStrLn (label <> ": declared " <> show declaredUnits' <> ", evaluated " <> show (Map.elems measured))
            declaredUnits' `shouldBe` Map.elems measured
            declaredUnits' `shouldNotBe` [hashProofExUnits]
            -- the measured transaction is the one the ledger accepts
            evaluated params utxo declared `shouldSatisfy` accepts
  where
    _unused = mintingIndex

isLeft' :: Either a b -> Bool
isLeft' = either (const True) (const False)

forM' :: (Monad m) => [a] -> (a -> m b) -> m ()
forM' xs f = mapM_ f xs

foldM' :: (Monad m) => (b -> a -> m b) -> b -> [a] -> m b
foldM' _ z [] = pure z
foldM' f z (x : xs) = f z x >>= \z' -> foldM' f z' xs
