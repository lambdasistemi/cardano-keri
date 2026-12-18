{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProviderTraceSpec
Description : every operation a command asks of the provider is in the command's trace

A registry command that writes keeps a trace of what it asked of the chain service. The provider
the command reads through is built with that trace: one entry for each operation asked, one opening
and one closing for each session, and nothing for an operation never asked. The count is taken
for none, one and several operations, so a provider that reports nothing, or one operation fewer
than it was asked, does not pass.
-}
module Cardano.KERI.Deployment.RegistryProviderTraceSpec (spec) where

import Cardano.KERI.Deployment.Registry.Provider (withTracedRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (acquireLatest)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionReads (..), sessionReads)
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec (recordedDirectory, recordedTipStart, replayed, walletAddress)
import Control.Monad (replicateM)
import Control.Tracer (Tracer (..))
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Text qualified as T
import Singular.CLI.Trace (Event (..), How (..), Trace (..))
import Singular.Registry.LedgerProvider qualified as Ledger (Network (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.Trace (BackendEvent (..), Query (..), QueryEnd (..))
import Singular.Testing.FakeService (withFakeService)
import Singular.Testing.Recorded (FixtureSet (..), loadFixtureSet)
import Test.Hspec

spec :: Spec
spec = describe "the operations a command asks of the provider are in its trace" $ mapM_ asked [0, 1, 3]

-- | The trace of a command that reads the wallet's outputs this many times, each read a session of its own: a session asks the profile and the network time when it opens, and the read asks the outputs.
asked :: Int -> Spec
asked count =
    it ("carries the profile, the network time and the outputs read of each of " <> show count <> " sessions, and an opening and a closing for each") $ do
        fixtures <- recordedDirectory >>= loadFixtureSet >>= either (fail . show) (pure . setFixtures)
        traced <- newIORef []
        withFakeService (replayed fixtures) $ \base _ -> do
            let settings =
                    ProviderSettings
                        { providerUrl = T.unpack base
                        , providerMagic = 1
                        , providerTokenFile = Nothing
                        , providerTimeDirectory = Nothing
                        }
            built <- withTracedRegistryProvider (Tracer (\event -> modifyIORef' traced (<> [event]))) settings $ \ledger -> do
                let reads' = sessionReads (acquireLatest ledger (Ledger.Network 1)) (pure recordedTipStart)
                replicateM count (length <$> readUtxosAt reads' (snd walletAddress))
            built `shouldBe` Right (replicate count 15)
        events <- backendEvents <$> readIORef traced
        let exchanged = [query | Exchanged query <- events]
        map queryName exchanged `shouldBe` concat (replicate count ["profile", "network-time", "outputs"])
        length [() | BackendViewOpened _ <- events] `shouldBe` count
        length [() | BackendViewReleased _ <- events] `shouldBe` count
        all (answered . queryEnd) exchanged `shouldBe` True
  where
    answered = \case
        Answered _ -> True
        _ -> False

-- | The mechanics of the service the trace carries, in the order they were reported.
backendEvents :: [Trace] -> [BackendEvent]
backendEvents traces = [event | Trace _ (How (Backend event)) <- traces]
