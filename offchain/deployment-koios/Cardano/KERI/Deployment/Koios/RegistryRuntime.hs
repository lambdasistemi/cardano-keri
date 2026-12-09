{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.Koios.RegistryRuntime
Description : The Koios instance of 'RegistryRuntime'

The registry runtime over Koios. Its reads are "Cardano.KERI.Deployment.Koios.Runtime";
this module assembles them and adds nothing of its own to what they decide. The
transactions of a command leave through the write context of the command (Singular's
submit core), never through this runtime.
-}
module Cardano.KERI.Deployment.Koios.RegistryRuntime (
    KoiosAccess (..),
    KoiosStartFailure (..),
    renderKoiosStartFailure,
    KoiosParts (..),
    koiosRegistryRuntime,
    KoiosOpened (..),
    openKoios,
    openProvider,
    acquireLatest,
) where

import Cardano.Crypto.DSIGN.Class (SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.KERI.Deployment.Koios.Runtime (Acquire, KoiosFailure (..), KoiosReads (..), chainedOver, checkingAddresses, koiosReads, overlayReads, wholeAnswers)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Window (resolveTimeSource, validityEndIn)
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.TransactionRuntime (
    TransactionRuntime (..),
    TransactionSigningError,
    signWithSignKey,
 )
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.TxIn (TxId)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Exception (throwIO)
import Control.Monad ((>=>))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Word (Word32)
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..))
import Singular.Provider.Koios.Client (FailureReason (..), Koios (..), defaultClientConfig)
import Singular.Provider.Koios.Client qualified as Client
import Singular.Provider.Koios.Http (HttpConfig (..), defaultHttpConfig, newHttpTransport)
import Singular.Provider.Koios.Provider (koiosProvider)
import Singular.Provider.Koios.Runtime (newIORuntime)
import Singular.Provider.Koios.Wire qualified as Wire
import Singular.Registry.ChainedView (StagedTransaction (..))
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure, Acquisition (..), LedgerProvider (..), Network (..), ReadFailure (..), Session)
import Singular.Registry.LedgerProvider qualified as Provider (Network)
import Singular.Registry.NetworkTime (NetworkTimeFailure (..), validateNetworkTime)
import Singular.Registry.TimeSource (TimeSource (..))
import Singular.Registry.Wallet (Wallet (..), loadWallet)

-- | How a command reaches Koios and who pays.
data KoiosAccess = KoiosAccess
    { koiosUrl :: !Text
    , koiosTokenFile :: !(Maybe FilePath)
    , koiosNetworkMagic :: !Int
    , koiosFundingAddress :: !Text
    , koiosSigningKey :: !Signer
    , koiosNetworkTime :: !(Maybe FilePath)
    }
    deriving stock (Show, Eq)

-- | Why the instance could not be built, before any request.
data KoiosStartFailure
    = -- | the network has no pinned network time
      NetworkNotPinned !Int
    | -- | the token file cannot be read: what the transport said
      TokenUnreadable !Text
    | -- | the pinned network time cannot be loaded or does not validate
      TimeSourceUnreadable !Text
    deriving stock (Eq, Show)

renderKoiosStartFailure :: KoiosStartFailure -> String
renderKoiosStartFailure = \case
    NetworkNotPinned magic ->
        "koios-network-not-pinned: network magic "
            <> show magic
            <> " has no pinned network time; Koios is used on preprod, network magic 1"
    TokenUnreadable message -> "koios-token-file-unreadable: " <> T.unpack message
    TimeSourceUnreadable message -> "koios-time-unreadable: " <> T.unpack message

-- | What the instance is assembled from.
data KoiosParts = KoiosParts
    { partReads :: !KoiosReads
    , partSign :: ConwayTx -> IO (Either TransactionSigningError ConwayTx)
    , partClock :: IO Integer
    -- ^ the machine's clock in POSIX milliseconds
    , partWindow :: IO ValidityEnd
    -- ^ the validity end of a transaction built now, read once for each build
    }

-- | The runtime over parts.
koiosRegistryRuntime :: KoiosParts -> IO RegistryRuntime
koiosRegistryRuntime parts = do
    let reads' = partReads parts
        leavesThroughTheWrite _ = throwIO (userError "a transaction leaves through the write context of the command, not through the runtime")
    pure
        RegistryRuntime
            { rtNetwork = Testnet
            , rtUtxosAt = readUtxosAt reads'
            , rtOutputs = readOutputs reads'
            , rtTransactions =
                TransactionRuntime
                    { trQueryProtocolParams = readProtocolParameters reads'
                    , trEvaluate = readEvaluation reads'
                    , trSign = partSign parts
                    , trSubmit = leavesThroughTheWrite
                    , trObserve = leavesThroughTheWrite
                    }
            , rtObserve = readObservation reads'
            , rtNowMs = partClock parts
            , rtValidityEnd = partWindow parts
            , rtFunding = singularFundingRules
            , rtSettle = \_ _ -> leavesThroughTheWrite ()
            }

{- | The registry runtime of an access and the way to read the chain through Singular's own session: what a
command that builds with Singular's fold needs beside the runtime that signs.
-}
data KoiosOpened = KoiosOpened
    { openedRuntime :: !RegistryRuntime
    , openedTransactions :: [TxId] -> IO [(TxId, ConwayTx)]
    -- ^ the transactions the provider holds under these identifiers, as the provider's client reads them whole; one that is unknown is left out
    , openedAcquire :: forall a. (Session NoWitness IO -> IO a) -> IO (Either AcquireFailure a)
    -- ^ a session of the latest chain state, for the length of the action
    }

{- | The runtime and the session acquirer over the live transport of an access. The staged transactions of a run are laid over its reads: Singular's own
record of them, and an empty one when the run is not staged.
-}
openKoios :: IO [StagedTransaction] -> KoiosAccess -> IO (Either KoiosStartFailure KoiosOpened)
openKoios stagedNow access = do
    let magic = fromIntegral (koiosNetworkMagic access)
    pinned <- resolveTimeSource magic (koiosNetworkTime access)
    case pinned of
        Left (NetworkTimeRefusal (UnknownTimeNetwork _)) -> pure (Left (NetworkNotPinned (koiosNetworkMagic access)))
        Left failure -> pure (Left (TimeSourceUnreadable (T.pack (show failure))))
        Right source@(TimeSource manifest genesis eras) ->
            case validateNetworkTime magic manifest genesis eras of
                Left failure -> pure (Left (TimeSourceUnreadable (T.pack (show failure))))
                Right _ -> do
                    transport <-
                        newHttpTransport
                            (defaultHttpConfig (koiosUrl access)){httpTokenFile = koiosTokenFile access}
                    case transport of
                        Left (TokenFileUnreadable path message) -> pure (Left (TokenUnreadable (T.pack path <> ": " <> message)))
                        Left other -> pure (Left (TokenUnreadable (T.pack (show other))))
                        Right live -> do
                            let client = Koios defaultClientConfig live
                            provider <- openProvider client source (Network magic)
                            let latest = acquireLatest provider (Network magic)
                            runtime <-
                                koiosRegistryRuntime
                                    KoiosParts
                                        { partReads = overlayReads (map stagedBody <$> stagedNow) (koiosReads client (chainedOver stagedNow latest) clock)
                                        , partSign = \tx ->
                                            case koiosSigningKey access of
                                                SignerExternal{} -> pure (Right tx)
                                                signer -> signerKey (fromIntegral (koiosNetworkMagic access)) signer >>= \key -> pure (Right (signWithSignKey key tx))
                                        , partClock = clock
                                        , partWindow = latest validityEndIn
                                        }
                            pure
                                (Right KoiosOpened{openedRuntime = runtime, openedTransactions = Client.txCbor client >=> either (throwIO . userError . show) (pure . map (\t -> (Wire.txCborId t, Wire.txCborTx t))), openedAcquire = acquire provider (Latest (Network magic))})
  where
    clock = (\t -> floor (t * 1_000)) <$> getPOSIXTime

{- | The key a signer signs with: a key file's wallet, or the wallet an opened vault holds. An unopened
vault never reaches the runtime, and an external signer signs elsewhere: the run writes the bundle for
it, which this runtime does not.
-}
signerKey :: Word32 -> Signer -> IO (SignKeyDSIGN Ed25519DSIGN)
signerKey magic = \case
    SignerKeyFile path -> walletSignKey <$> loadWallet magic path
    SignerVaultOpened (OpenedVault wallet) -> pure (walletSignKey wallet)
    SignerVault _ _ -> ioError (userError "the vault was not opened before the run signed")
    SignerExternal{} -> ioError (userError "an external signer signs elsewhere: the bundle it signs is written by the staged run, which this runtime does not carry")

{- | The Koios provider over a client: Singular's provider, with the client's answers taken whole or refused. The answer of a call that is not paged
and signals that it is partial (the status 206, a range that is not the rows) is refused, and no read is made of it.
-}
openProvider :: Koios IO -> TimeSource -> Provider.Network -> IO (LedgerProvider NoWitness IO)
openProvider client source network = do
    runtime <- newIORuntime mempty (\_ -> pure ())
    pure (koiosProvider runtime network (pure (Right source)) client{koiosTransport = wholeAnswers (koiosTransport client)})

-- | A session of the latest chain state of the provider, for the length of the action, its answers to an address query checked against the address; one that cannot be acquired stops the read.
acquireLatest :: LedgerProvider NoWitness IO -> Provider.Network -> Acquire
acquireLatest provider network body = acquire provider (Latest network) (body . checkingAddresses) >>= either (throwIO . ProviderNotAcquired) pure
