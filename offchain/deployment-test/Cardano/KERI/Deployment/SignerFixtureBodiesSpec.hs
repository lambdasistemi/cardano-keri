{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.SignerFixtureBodiesSpec
Description : the returns to the refund address as the builders make them (#762)

The two returns the payment rule is judged on (rules/fixtures/signer/request-return and registration-return): the return of a booked request, and the return of the
registration of a terminal key, each built by the library's own builder over the registry the mock chain deployed, with fixed keys and clock. The refund is one output
that carries the repayment datum naming the request, which is checked here whatever the environment. When KERI_SIGNER_BODIES_DIR names a directory, the example also writes there, for each
return, the body as built (NAME.unaltered.cbor), the same body after a stranger output, a foreign output and a foreign script were added (NAME.altered.cbor),
the transaction that booked the request the return spends (NAME.producer.cbor, whose output datum is the datum of the resolved input), the transactions that
produced the outputs the return reads by reference (NAME.referenceN.cbor, in the order of the reference inputs), the overlay of the registry (NAME.overlay.ttl, the package overlay the command writes) and the signer's own overlay (NAME.local-overlay.ttl, naming the key that pays). The fixtures are those
bodies converted by @cq-rdf body@.
-}
module Cardano.KERI.Deployment.SignerFixtureBodiesSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (RegistrationData (..))
import Cardano.KERI.Deployment.Registry.Command.Overlay (renderLocalOverlay)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Return
import Cardano.KERI.Deployment.Registry.Transaction.Types (repaymentDatumOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.RulesPackageSpec (packageLine, runLine)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (mkRequireAllOfTimelock)
import Cardano.Ledger.Alonzo.Scripts (AlonzoScript (NativeScript))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.Api.Tx.Wits (scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (SJust))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script, eraProtVerHigh, hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_, void, when)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Foldable (toList)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Lens.Micro ((%~), (&), (.~), (^.))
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
        (code, _, err) <- runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--rules", rulesFolder, "--package-out", package])
        (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
        BS.readFile (package </> "overlay" </> "ckeri.overlay.ttl")
    payer <- case folderAddress of
        Addr _ (KeyHashObj key) _ -> pure key
        _ -> fail "the payer is a key"
    pure (returnTx, producer, references, overlay, payer)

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
spec = describe "#762 the returns to the refund address, as the builders make them" $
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
