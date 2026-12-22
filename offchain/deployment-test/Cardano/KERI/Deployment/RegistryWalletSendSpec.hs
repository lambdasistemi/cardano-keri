{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryWalletSendSpec
Description : @ckeri wallet send@ from the wallet that deployed a registry spends none of its published scripts

@registry deploy@ leaves each script of the registry in an output of the deployer's own wallet, where later transactions read it by reference. A payment from
that wallet must not spend one. The wallet of these examples is that of a deployment made on the chain of
"Cardano.KERI.Deployment.RegistryDeploySpec": its published outputs as the deployment left them, and one plain output of 12 ADA that is smaller than the
largest published one, so that a selection that takes the largest output first takes a script. @send@ runs as @ckeri@ mounts the wallet tree, with a chain
backend that serves these outputs, and writes a bundle; what the bundle's body spends is read from the bundle.
-}
module Cardano.KERI.Deployment.RegistryWalletSendSpec (spec, mounted, chainHolding) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), folderAddress, newWorld, worldReferences)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), walletAddress)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr, serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh, extractHash)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Ledger.Val (inject)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), decodeBundle, renderBundleRefusal)
import Cardano.Wallet.Tools.Ledger.Envelope (decodeTransactionEnvelope)
import Cardano.Wallet.Tools.Wallet (
    ChainBackend (..),
    runWallet,
    unavailableChainBackend,
    walletParser,
    walletSummary,
    walletVersion,
 )
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (readIORef)
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Ord (Down (..))
import Data.Set (Set)
import Data.Set qualified as Set
import Lens.Micro ((^.))
import Lockness.Seam.Objects qualified as L
import Lockness.Seam.Provider (Provider (..))
import OptEnvConf (command, commands, runParser)
import Singular.CLI.WalletMount (walletMountFor, withEnvironment)
import Singular.Registry.Wallet (bech32Address)
import System.Directory (doesPathExist)
import System.Environment (withArgs, withProgName)
import System.Exit (ExitCode (..), exitWith)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The wallet that deployed a registry, and what the examples hold it to.
data Deployer = Deployer
    { deployerHeld :: [(TxIn, TxOut ConwayEra)]
    -- ^ every output the wallet holds: the published scripts and the plain one
    , deployerPublished :: Set TxIn
    -- ^ the outputs that carry a published script
    , deployerPlain :: TxIn
    -- ^ the one plain output
    }

plainAda :: Integer
plainAda = 12

{- | The wallet of a deployment just made: its published outputs, and one plain output in place of everything else it held. The controls are that the
deployment published something of the registry's, that the plain output is smaller than the largest published one, and that the published ones hold more than
any payment an example asks of them.
-}
deployer :: IO Deployer
deployer = do
    world <- newWorld 1_000
    references <- worldReferences world
    chain <- readIORef (worldChain world)
    let held = [entry | entry@(_, out) <- Map.toList (chainOutputs chain), out ^. addrTxOutL == walletAddress]
        published = [entry | entry@(_, out) <- held, out ^. referenceScriptTxOutL /= SNothing]
        plain =
            ( TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xee))))) (TxIx 0)
            , mkBasicTxOut walletAddress (inject (Coin (plainAda * 1_000_000)))
            )
        coins = sortOn Down [coin | (_, out) <- published, let Coin coin = out ^. coinTxOutL]
    Set.fromList (map fst published) `shouldSatisfy` Set.member (fst (Tx.referenceApplication references))
    take 1 coins `shouldSatisfy` any (> plainAda * 1_000_000)
    sum coins `shouldSatisfy` (> 60_000_000)
    pure (Deployer (plain : published) (Set.fromList (map fst published)) (fst plain))

{- | @ckeri wallet send@ of this many ADA to another address, from the deployer's address, into a bundle, over a chain that serves the deployer's outputs; the
exit status, the two streams, and the bundle if one was written.
-}
send :: Deployer -> Integer -> IO (ExitCode, String, Maybe Bundle)
send wallet amount = withSystemTempDirectory "registry-wallet-send" $ \dir -> do
    let bundlePath = dir </> "payment.bundle"
        args =
            ["send", "--yes", "--bundle", bundlePath, "--from", bech32Address walletAddress]
                <> ["--to", bech32Address folderAddress <> " " <> show amount <> " ada"]
                <> ["--koios-url", "http://koios.invalid", "--network-magic", "42"]
    (status, out, err) <- mounted dir (chainHolding walletAddress (deployerHeld wallet)) args
    written <- doesPathExist bundlePath
    bundle <-
        if written
            then Just . either (error . renderBundleRefusal) id . decodeBundle <$> BS.readFile bundlePath
            else pure Nothing
    pure (status, out <> err, bundle)

-- | @ckeri wallet@ of these words as @ckeri@ mounts it, with the chain given and the home directory given: the exit status and the two streams.
mounted :: FilePath -> ChainBackend -> [String] -> IO (ExitCode, String, String)
mounted home backend args =
    runCaptured
        . withEnvironment [("HOME", home)]
        . withProgName "ckeri"
        . withArgs ("wallet" : args)
        $ do
            parsed <- runParser walletVersion walletSummary (commands [command "wallet" walletSummary (walletParser mount)])
            runWallet mount backend parsed >>= exitWith
  where
    mount = walletMountFor "ckeri"

-- | What every transaction of the bundle spends.
spentBy :: Bundle -> Set TxIn
spentBy bundle =
    Set.unions
        [ either error (^. bodyTxL . inputsTxBodyL) (decodeTransactionEnvelope (bundleTxEnvelope entry))
        | entry <- toList (bundleTransactions bundle)
        ]

-- | A chain of network 42 that serves these outputs at this address, and nothing else it is not asked for by a payment.
chainHolding :: Addr -> [(TxIn, TxOut ConwayEra)] -> ChainBackend
chainHolding address held =
    base
        { chainProvider =
            (chainProvider base)
                { providerServedNetwork = \(L.ServedNetworkRequest asked) -> pure (Right (L.OperationAnswer asked L.AtTip asked ()))
                , providerOutputs = \request -> case L.outputsQuery request of
                    L.QueryAddress (L.Address bytes)
                        | bytes == serialiseAddr address ->
                            pure (Right (L.OperationAnswer (L.outputsNetwork request) L.AtTip (map entry held) Nothing))
                    _ -> pure (Left (L.RefuseUnavailable (L.UnavailableRefusal "only that address is served")))
                , providerProtocolParameters = \request -> pure (Right (L.OperationAnswer (L.protocolParametersNetwork request) L.AtTip parameters Nothing))
                }
        }
  where
    base = unavailableChainBackend "the chain of this example does not serve this read"
    entry (TxIn (TxId identity) (TxIx index), out) =
        L.OutputEntry
            (L.TxInput (L.TxId (hashToBytes (extractHash identity))) (fromIntegral index))
            (L.Output (serialize' (eraProtVerHigh @ConwayEra) out))

-- | The protocol parameters of the public test networks, as the provider serves them.
parameters :: L.ProtocolParameters
parameters =
    L.ProtocolParameters
        { L.ppMinFeeA = 44
        , L.ppMinFeeB = 155_381
        , L.ppMaxBlockBodySize = 90_112
        , L.ppMaxTxSize = 16_384
        , L.ppMaxBlockHeaderSize = 1_100
        , L.ppKeyDeposit = 2_000_000
        , L.ppPoolDeposit = 500_000_000
        , L.ppMaxEpoch = 18
        , L.ppNOpt = 500
        , L.ppPoolPledgeInfluence = L.Ratio 3 10
        , L.ppExpansionRate = L.Ratio 3 1000
        , L.ppTreasuryGrowthRate = L.Ratio 1 5
        , L.ppMinPoolCost = 170_000_000
        , L.ppCoinsPerUtxoByte = 4_310
        , L.ppCostModels = L.CostModels [1, 2] [3] [-4, 5]
        , L.ppExecutionPrices = L.ExecutionPrices (L.Ratio 577 10_000) (L.Ratio 721 10_000_000)
        , L.ppMaxTxExUnits = L.ExUnits 14_000_000 10_000_000_000
        , L.ppMaxBlockExUnits = L.ExUnits 62_000_000 20_000_000_000
        , L.ppMaxValueSize = 5_000
        , L.ppCollateralPercentage = 150
        , L.ppMaxCollateralInputs = 3
        , L.ppPoolVotingThresholds = L.PoolVotingThresholds two three two three two
        , L.ppDrepVotingThresholds = L.DrepVotingThresholds two three two three two three two three two three
        , L.ppMinCommitteeSize = 7
        , L.ppCommitteeTermLimit = 146
        , L.ppGovActionValidityPeriod = 6
        , L.ppGovActionDeposit = 100_000_000_000
        , L.ppDrepDeposit = 500_000_000
        , L.ppDrepInactivityPeriod = 20
        , L.ppMinFeeRefScriptCostPerByte = L.Ratio 15 1
        , L.ppProtocolVersion = L.ProtocolVersion 10 0
        }
  where
    two = L.Ratio 2 3
    three = L.Ratio 3 5

spec :: Spec
spec =
    describe "ckeri wallet send from the wallet that deployed a registry" $ do
        it "pays from the plain output and spends no published script" $ do
            wallet <- deployer
            (status, said, bundle) <- send wallet 5
            (status, said) `shouldSatisfy` ((== ExitSuccess) . fst)
            spent <- maybe (fail ("no bundle was written: " <> said)) (pure . spentBy) bundle
            Set.intersection spent (deployerPublished wallet) `shouldBe` Set.empty
            spent `shouldBe` Set.singleton (deployerPlain wallet)
        it "refuses a payment only the published scripts could cover, and writes no bundle" $ do
            wallet <- deployer
            (status, said, bundle) <- send wallet 40
            fmap (Set.toList . (`Set.intersection` deployerPublished wallet) . spentBy) bundle `shouldBe` Nothing
            (status, said) `shouldSatisfy` ((== ExitFailure 27) . fst)
