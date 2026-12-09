{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySingularFold
Description : Fold booked requests of a test world through Singular's fold, the one fold there is

The specs that need a folded registry (to advance it, to read it back, to replay it) fold it the way the
command does: 'foldNamed', which is Singular's fold with the KERI application, over an in-memory Singular
session of the world's chain and its accepted transactions. Nothing here builds a fold.
-}
module Cardano.KERI.Deployment.RegistrySingularFold (
    sessionOf,
    foldedThroughSingular,
    foldedOver,
    foldedAt,
    foldedWithChain,
    foldedWithChainOver,
    foldedThroughSession,
    foldedOnHistory,
    foldedReporting,
    foldedUnderIdentity,
    foldedOrFail,
) where

import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.RecordedHistory (outputsSession, recordedBlocks, recordedSession)
import Cardano.KERI.Deployment.Registry.Chain (Attempt, Observation (..), RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (renderNamedStop)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.FoldNamed (NamedFoldDone, NamedFoldInput (..), NamedFoldStop, foldNamed)
import Cardano.KERI.Deployment.RegistryBookingChain (
    World (..),
    accepted,
    folderAddress,
    folderOutputs,
    runtimeOf,
 )
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletOutputs)
import Cardano.KERI.Deployment.TestNetworkTime (TestNetwork (..), testNetworkTime)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.BaseTypes (ProtVer (..), natVersion)
import Cardano.Ledger.Core (ppProtocolVersionL)
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Map.Strict qualified as Map
import Lens.Micro ((&), (.~))
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Session (..), TipObservation (..))

{- | The world as one Singular session: the public history is the transactions it accepted, the live outputs
are those of the given chain, and the protocol parameters, the tip and the network time are the runtime's.
-}
sessionOf :: RegistryRuntime -> Chain -> [ConwayTx] -> IO (Session NoWitness IO)
sessionOf runtime chain txs = do
    time <- testNetworkTime network
    pure
        history
            { outputs = outputs (outputsSession (chainOutputs chain))
            , protocolParameters =
                (\params -> Right (Evidenced (params & ppProtocolVersionL .~ ProtVer (natVersion @11) 0) Nothing))
                    <$> trQueryProtocolParams (rtTransactions runtime)
            , tipObservation = do
                observed <- rtObserve runtime
                pure (Right (Evidenced (TipObservation (obsTipSlot observed) (BS.replicate 32 0xaa) 1 (fromInteger (obsTipStartMs observed `div` 1_000))) Nothing))
            , networkTime = pure (Right (Evidenced time Nothing))
            }
  where
    history = recordedSession (recordedBlocks (Map.fromList (walletOutputs <> folderOutputs)) txs)
    network = TestNetwork{slotSeconds = 1, epochLength = 432_000, securityParam = 2_160, activeSlotsCoeff = 0.05, zeroMs = 1_800_000_000_000, laterEra = Nothing}

{- | Fold the named booked requests (none: the ones Singular discovers), paid by the given address, through a
runtime and a session the caller chose, reporting every step of the handoff to the callback.
-}
foldedWithChainOver :: World -> RegistryRuntime -> Chain -> [ConwayTx] -> (Attempt -> IO ()) -> Addr -> [TxIn] -> IO (Either NamedFoldStop NamedFoldDone)
foldedWithChainOver world runtime chain txs report payer named = do
    session <- sessionOf runtime chain txs
    foldedThroughSession world runtime session report payer named

-- | The fold over a session the caller built (a history that fails, a history that stops short): the rest of the world as it is.
foldedThroughSession :: World -> RegistryRuntime -> Session NoWitness IO -> (Attempt -> IO ()) -> Addr -> [TxIn] -> IO (Either NamedFoldStop NamedFoldDone)
foldedThroughSession world runtime session report payer named =
    foldNamed
        (KoiosOpened runtime (\_ -> fail "a transaction was read") (\act -> Right <$> act session))
        report
        NamedFoldInput
            { namedBlueprint = worldBlueprint world
            , namedIdentity = deployedIdentity (worldDeployed world)
            , namedRecord = deployedRecord (worldDeployed world)
            , namedPending = named
            , namedPayer = payer
            }

{- | The fold over the world as it is now, with the public history of the state token served by the given session: what
a history that fails, stops short or lacks its genesis does to the fold. The caller
wraps it with 'countingHistory' when it needs the reads.
-}
foldedOnHistory :: World -> Session NoWitness IO -> TxIn -> IO (Either NamedFoldStop NamedFoldDone)
foldedOnHistory world served request = do
    chain <- readIORef (worldChain world)
    txs <- accepted world
    let runtime = runtimeOf noFaults world
    base <- sessionOf runtime chain txs
    foldedThroughSession world runtime base{history = history served} (\_ -> pure ()) folderAddress [request]

-- | The same over a view of the chain the caller chose: a folder that read it before another fold landed.
foldedWithChain :: World -> Chain -> [ConwayTx] -> Addr -> [TxIn] -> IO (Either NamedFoldStop NamedFoldDone)
foldedWithChain world chain txs = foldedWithChainOver world (runtimeOf noFaults world) chain txs (\_ -> pure ())

-- | The same over the chain the world is in now.
foldedThroughSingular :: World -> Addr -> [TxIn] -> IO (Either NamedFoldStop NamedFoldDone)
foldedThroughSingular world payer named = do
    chain <- readIORef (worldChain world)
    txs <- accepted world
    foldedWithChain world chain txs payer named

-- | The same, with the world's own runtime replaced (a failing node, a racing tip), and the steps of the handoff in the order they were reported.
foldedOver :: World -> RegistryRuntime -> Addr -> [TxIn] -> IO (Either NamedFoldStop NamedFoldDone, [Attempt])
foldedOver world runtime payer named = do
    chain <- readIORef (worldChain world)
    txs <- accepted world
    seen <- newIORef []
    outcome <- foldedWithChainOver world runtime chain txs (\attempt -> modifyIORef' seen (attempt :)) payer named
    steps <- readIORef seen
    pure (outcome, reverse steps)

-- | Fold one request, paid by the folder of the world.
foldedAt :: World -> TxIn -> IO (Either NamedFoldStop NamedFoldDone)
foldedAt world request = foldedThroughSingular world folderAddress [request]

{- | Fold one request, paid by the folder of the world, over a runtime the caller chose, telling the callback of
every step of the handoff.
-}
foldedReporting :: World -> RegistryRuntime -> (Attempt -> IO ()) -> TxIn -> IO (Either NamedFoldStop NamedFoldDone)
foldedReporting world runtime report request = do
    chain <- readIORef (worldChain world)
    txs <- accepted world
    foldedWithChainOver world runtime chain txs report folderAddress [request]

-- | A set-up fold: it settles or the example fails with the command's own words for the stop.
foldedOrFail :: World -> TxIn -> IO NamedFoldDone
foldedOrFail world request =
    foldedAt world request
        >>= either (fail . ("the set-up fold did not settle: " <>) . unwords . renderNamedStop) pure

{- | One request folded by the folder of the world, told the release identity the registry's files are checked against
changed by the given function: the files that do not describe the scripts the blueprint derives.
-}
foldedUnderIdentity :: World -> (ReleaseIdentity -> ReleaseIdentity) -> TxIn -> IO (Either NamedFoldStop NamedFoldDone)
foldedUnderIdentity world change request = do
    chain <- readIORef (worldChain world)
    txs <- accepted world
    let runtime = runtimeOf noFaults world
    session <- sessionOf runtime chain txs
    foldNamed
        (KoiosOpened runtime (\_ -> fail "a transaction was read") (\act -> Right <$> act session))
        (\_ -> pure ())
        NamedFoldInput
            { namedBlueprint = worldBlueprint world
            , namedIdentity = change (deployedIdentity (worldDeployed world))
            , namedRecord = deployedRecord (worldDeployed world)
            , namedPending = [request]
            , namedPayer = folderAddress
            }
