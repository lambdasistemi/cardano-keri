{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.ProviderRuntime
Description : The registry runtime over a ledger provider

The registry runtime a command works with, built over the 'LedgerProvider' the command was given: every read is
"Cardano.KERI.Deployment.Registry.SessionReads", a session of the provider's latest chain state. This module assembles
the reads with a signer and the machine's clock and adds nothing of its own to what they decide. The transactions of a
command leave through the write context of the command (Singular's submit core), never through this runtime.
-}
module Cardano.KERI.Deployment.Registry.ProviderRuntime (
    ProviderParts (..),
    providerRegistryRuntime,
    providerRuntimeOf,
    acquireLatest,
    latestSessionOf,
) where

import Cardano.KERI.Deployment.Registry.Chain (BodyWindow, RegistryRuntime (..), TimeReached, ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.SessionReads (Acquire, SessionFailure (..), SessionReads (..), chainedOver, checkingAddresses, overlayReads, providerOutage, sessionReads)
import Cardano.KERI.Deployment.Registry.Window (bodyLifeIn, reachedIn, validityEndIn, windowWithinIn)
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.TransactionRuntime (
    TransactionRuntime (..),
    TransactionSigningError,
 )
import Cardano.Ledger.BaseTypes qualified as Ledger (Network (Testnet))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (throwIO)
import Data.Maybe (fromMaybe, isJust)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Word (Word32)
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..))
import Singular.CLI.Session (loadKeyFileWallet)
import Singular.Registry.ChainedView (StagedTransaction (..))
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure, Acquisition (..), LedgerProvider (..), Network (..), Session)
import Singular.Registry.Signing (signTx, signedTx)
import Singular.Registry.Wallet (Wallet)

-- | What the runtime is assembled from.
data ProviderParts = ProviderParts
    { partReads :: !SessionReads
    , partSign :: ConwayTx -> IO (Either TransactionSigningError ConwayTx)
    , partClock :: IO Integer
    -- ^ the machine's clock in POSIX milliseconds
    , partWindow :: IO ValidityEnd
    -- ^ the validity end of a transaction built now, read once for each build
    , partBodyLife :: IO (Maybe Integer)
    -- ^ how long, in milliseconds, a body built now can still be put on the chain
    , partWindowWithin :: Integer -> IO (Maybe BodyWindow)
    -- ^ the window of a transaction built now, at most this many milliseconds wide
    , partReached :: Integer -> IO TimeReached
    -- ^ whether the tip has reached a POSIX time, and the first slot at or after it
    }

-- | The runtime over parts.
providerRegistryRuntime :: ProviderParts -> IO RegistryRuntime
providerRegistryRuntime parts = do
    let reads' = partReads parts
        leavesThroughTheWrite _ = throwIO (userError "a transaction leaves through the write context of the command, not through the runtime")
    pure
        RegistryRuntime
            { rtNetwork = Ledger.Testnet
            , rtUtxosAt = readUtxosAt reads'
            , rtOutputs = readOutputs reads'
            , rtTransactions =
                TransactionRuntime
                    { trQueryProtocolParams = readProtocolParameters reads'
                    , trEvaluate = readEvaluation reads'
                    , trForesee = readForeseen reads'
                    , trSign = partSign parts
                    , trSubmit = leavesThroughTheWrite
                    , trObserve = leavesThroughTheWrite
                    }
            , rtObserve = readObservation reads'
            , rtNowMs = partClock parts
            , rtValidityEnd = partWindow parts
            , rtBodyLife = partBodyLife parts
            , rtWindowWithin = partWindowWithin parts
            , rtReached = partReached parts
            , rtFunding = singularFundingRules
            , rtProviderOutage = providerOutage
            , rtStaged = False
            , rtRebuilt = \_ -> pure ()
            , rtSettle = \_ _ -> leavesThroughTheWrite ()
            }

{- | The registry runtime over a provider: the network it serves and the signer of the command. A staged run is one that gives the
transactions it has made and not sent: they are laid over its reads (Singular's own record of them), and the runtime says that it is
staged, from that one value.
-}
providerRuntimeOf :: Word32 -> Signer -> Maybe (IO [StagedTransaction]) -> LedgerProvider NoWitness IO -> IO RegistryRuntime
providerRuntimeOf magic signer staged provider = do
    let latest = acquireLatest provider (Network magic)
        stagedNow = fromMaybe (pure []) staged
    runtime <-
        providerRegistryRuntime
            ProviderParts
                { partReads = overlayReads (map stagedBody <$> stagedNow) (sessionReads (chainedOver stagedNow latest) clock)
                , partSign = \tx -> case signer of
                    SignerExternal{} -> pure (Right tx)
                    _ -> signerWallet magic signer >>= \wallet -> pure (Right (signedTx (signTx wallet tx)))
                , partClock = clock
                , partWindow = latest validityEndIn
                , partBodyLife = latest bodyLifeIn
                , partWindowWithin = latest . windowWithinIn
                , partReached = latest . reachedIn
                }
    pure runtime{rtStaged = isJust staged}
  where
    clock = (\t -> floor (t * 1_000)) <$> getPOSIXTime

{- | The wallet a signer signs with: a key file's wallet, or the wallet an opened vault holds. An unopened
vault never reaches the runtime, and an external signer signs elsewhere: the run writes the bundle for
it, which this runtime does not.
-}
signerWallet :: Word32 -> Signer -> IO Wallet
signerWallet magic = \case
    SignerKeyFile path -> loadKeyFileWallet magic path
    SignerVaultOpened (OpenedVault wallet) -> pure wallet
    SignerVault{} -> ioError (userError "the vault was not opened before the run signed")
    SignerExternal{} -> ioError (userError "an external signer signs elsewhere: the bundle it signs is written by the staged run, which this runtime does not carry")

-- | A session of the latest chain state of the provider, for the length of the action, its answers to an address query checked against the address; one that cannot be acquired stops the read.
acquireLatest :: LedgerProvider NoWitness IO -> Network -> Acquire
acquireLatest provider network body = acquire provider (Latest network) (body . checkingAddresses) >>= either (throwIO . ProviderNotAcquired) pure

-- | A session of the latest chain state of the provider, for the length of the action; the failure to acquire it is the answer.
latestSessionOf :: LedgerProvider NoWitness IO -> Word32 -> (forall a. (Session NoWitness IO -> IO a) -> IO (Either AcquireFailure a))
latestSessionOf provider magic = acquire provider (Latest (Network magic))
