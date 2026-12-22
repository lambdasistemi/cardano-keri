{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryWalletBundleSpec
Description : The version 1 bundles of @ckeri@ 0.13.1 are still read, a payment is still signed and sent, and the other kind of network is refused

Two fixtures, both of version 1.

@ckeri-0.13.1-booking.bundle@ was written by the packaged program: @ckeri@ 0.13.1 built at commit b21256b87fdefd0f13ffb0b21df2beb5a7226f44, linking
cardano-wallet-tools 0.2.0, run as @ckeri registry register --bundle@ on a local devnet with throwaway keys. It holds the booking's two transactions.
Its key is not kept, so the examples read and check it and sign nothing.

@ckeri-0.13.1-payment.bundle@ was not written by the packaged program. A test program that is not committed, built at commit
0fa953fc8c24df24c9a7d475f55c484113c94af5 before the pins moved, with the same wallet release (cardano-wallet-tools 0.2.0), ran the wallet as @ckeri@ mounts it, over a chain kept in memory: @send --yes --bundle FILE
--from ADDRESS --to RECIPIENT --koios-url URL --network-magic 42@, a payment of 5 ADA from the address of the key of the vault examples ('keyA'),
spending one output of 100 ADA. The examples read it, sign it with @ckeri wallet sign@ and send it with @ckeri wallet submit@ over a chain kept in
memory, and hold the transaction sent to the identity the file records. A copy that declares the main network's magic, its addresses unchanged, is
refused.
-}
module Cardano.KERI.Deployment.RegistryWalletBundleSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.Deployment.RegistryVaultSpec (envelopeOf, keyA)
import Cardano.KERI.Deployment.RegistryWalletSendSpec (chainHolding, mounted)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (addrTxWitsL, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Binary (decCBOR, decodeFullAnnotator, serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh, extractHash)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Ledger.Val (inject)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), decodeBundle, encodeBundle, renderBundleRefusal)
import Cardano.Wallet.Tools.Wallet (ChainBackend (..))
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Lens.Micro ((^.))
import Lockness.Seam.Objects qualified as L
import Lockness.Seam.Provider (Provider (..))
import Lockness.Submit (SignedTransaction (..), SubmitResult (..), Submitter (..))
import Paths_cardano_keri (getDataFileName)
import Singular.Registry.Wallet (walletAddr, walletFromSignKey)
import System.Directory (doesDirectoryExist, listDirectory)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The address that pays in the fixture: that of 'keyA' on a test network.
payer :: Addr
payer = walletAddr (walletFromSignKey 42 keyA)

-- | The one output the fixture spends.
spent :: (TxIn, TxOut ConwayEra)
spent =
    ( TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xee))))) (TxIx 0)
    , mkBasicTxOut payer (inject (Coin 100_000_000))
    )

fixtureBundle :: String -> IO (FilePath, Bundle)
fixtureBundle name = do
    path <- getDataFileName ("deployment-test/fixtures/ckeri-0.13.1-" <> name <> ".bundle")
    bundle <- either (fail . renderBundleRefusal) pure . decodeBundle =<< BS.readFile path
    pure (path, bundle)

{- | The chain of the fixture: the output it spends, a tip, and a submitter that keeps what it is handed. A transaction is on the chain once it was
handed over, and not before.
-}
chainAccepting :: IORef [ConwayTx] -> ChainBackend
chainAccepting sent =
    base
        { chainProvider =
            (chainProvider base)
                { providerTip = \(L.TipRequest network) ->
                    pure (Right (L.OperationAnswer network L.AtTip (L.TipValue 100 (L.BlockHash (BS.replicate 32 1)) 10 0) ()))
                , providerOutputs = \request -> case L.outputsQuery request of
                    L.QueryInput reference ->
                        pure
                            ( Right
                                ( L.OperationAnswer
                                    (L.outputsNetwork request)
                                    L.AtTip
                                    [L.OutputEntry reference (L.Output (serialize' (eraProtVerHigh @ConwayEra) (snd spent))) | reference == referenceOf (fst spent)]
                                    Nothing
                                )
                            )
                    _ -> providerOutputs (chainProvider base) request
                , providerInclusion = \request -> do
                    held <- map (identityOf . txIdTx) <$> readIORef sent
                    let result (L.TxId identity)
                            | identity `elem` held = L.Included (L.ChainPoint 101 (L.BlockHash (BS.replicate 32 2))) 1
                            | otherwise = L.NotFound
                    pure (Right (L.OperationAnswer (L.inclusionNetwork request) L.AtTip (fmap result (L.inclusionTxIds request)) ()))
                }
        , chainSubmitter = Submitter $ \(SignedTransaction bytes) -> do
            tx <- either (fail . show) pure (decodeFullAnnotator (eraProtVerHigh @ConwayEra) "transaction" decCBOR (BSL.fromStrict bytes))
            modifyIORef' sent (<> [tx])
            pure (Submitted (L.TxId (identityOf (txIdTx tx))))
        }
  where
    base = chainHolding payer [spent]
    referenceOf (TxIn identity (TxIx index)) = L.TxInput (L.TxId (identityOf identity)) (fromIntegral index)

-- | The bytes of a transaction id, as a bundle and a provider name a transaction.
identityOf :: TxId -> BS.ByteString
identityOf (TxId identity) = hashToBytes (extractHash identity)

-- | The files of a directory, none when there is no such directory.
filesOf :: FilePath -> IO [FilePath]
filesOf directory = do
    present <- doesDirectoryExist directory
    if present then listDirectory directory else pure []

spec :: Spec
spec =
    describe "a version 1 bundle of ckeri 0.13.1" $ do
        it "the booking the packaged program wrote is read: version 1, no producers, two transactions" $ do
            (_, bundle) <- fixtureBundle "booking"
            bundleCommand bundle `shouldBe` "registry register"
            bundleProducers bundle `shouldBe` Nothing
            length (bundleTransactions bundle) `shouldBe` 2

        it "the booking the packaged program wrote passes ckeri wallet bundle check" $
            withSystemTempDirectory "registry-wallet-booking" $ \dir -> do
                (path, _) <- fixtureBundle "booking"
                (checked, out, err) <- mounted dir (chainHolding payer [spent]) ["bundle", "check", path]
                (checked, out <> err) `shouldSatisfy` ((== ExitSuccess) . fst)
                out `shouldSatisfy` isInfixOf "ok: transactions=2 signers=1 networkMagic=42"

        it "the payment is read: version 1, no producers, one transaction of the payer's" $ do
            (_, bundle) <- fixtureBundle "payment"
            bundleProducers bundle `shouldBe` Nothing
            bundleNetworkMagic bundle `shouldBe` 42
            length (bundleTransactions bundle) `shouldBe` 1

        it "the payment is signed by ckeri wallet sign and sent by ckeri wallet submit" $
            withSystemTempDirectory "registry-wallet-old-bundle" $ \dir -> do
                (path, bundle) <- fixtureBundle "payment"
                let key = dir </> "payment.skey"
                    witnesses = dir </> "witnesses"
                BSL.writeFile key (encode (envelopeOf keyA))
                sent <- newIORef []
                let chain = chainAccepting sent
                (signed, signOut, signErr) <- mounted dir chain ["sign", path, "--signing-key", key, "--network-magic", "42", "--out", witnesses]
                (signed, signOut <> signErr) `shouldSatisfy` ((== ExitSuccess) . fst)
                (submitted, out, err) <-
                    mounted dir chain ["submit", path, "--witnesses", witnesses, "--koios-url", "http://koios.invalid", "--network-magic", "42"]
                (submitted, out <> err) `shouldSatisfy` ((== ExitSuccess) . fst)
                transactions <- readIORef sent
                map (identityOf . txIdTx) transactions `shouldBe` map bundleTxIdentity (toList (bundleTransactions bundle))
                map (Set.size . (^. witsTxL . addrTxWitsL)) transactions `shouldBe` [1]

        it "the payment is refused with the reason when it declares the other kind of network, and no witness is written" $
            withSystemTempDirectory "registry-wallet-network" $ \dir -> do
                (_, bundle) <- fixtureBundle "payment"
                let path = dir </> "mainnet.bundle"
                    key = dir </> "payment.skey"
                    witnesses = dir </> "witnesses"
                BS.writeFile path (encodeBundle bundle{bundleNetworkMagic = 764_824_073})
                BSL.writeFile key (encode (envelopeOf keyA))
                sent <- newIORef []
                let chain = chainAccepting sent
                    reason said = do
                        said `shouldSatisfy` isInfixOf "and the bundle declares network magic 764824073, mainnet"
                        said `shouldSatisfy` isInfixOf "an address tells mainnet from a test network only, not one test network from another"
                (checked, checkOut, checkErr) <- mounted dir chain ["bundle", "check", path]
                checked `shouldBe` ExitFailure 22
                reason (checkOut <> checkErr)
                (signed, signOut, signErr) <- mounted dir chain ["sign", path, "--signing-key", key, "--out", witnesses]
                signed `shouldBe` ExitFailure 25
                reason (signOut <> signErr)
                filesOf witnesses `shouldReturn` []
                length <$> readIORef sent `shouldReturn` 0
