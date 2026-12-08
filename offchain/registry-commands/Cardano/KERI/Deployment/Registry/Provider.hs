{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Provider
Description : What a registry command runs over on Koios, and the one rule for the directory of the network time

A registry command runs on Koios (a URL and an optional token file); the node-socket provider it once could run on is retired, and its flags are
refused by the shared reader. This module holds the openers a command may be run over, the rule for the directory of the network time that every
provider command of ckeri shares, and the noun the reports use for the other end of the chain.
-}
module Cardano.KERI.Deployment.Registry.Provider (
    nonEmptyDirectory,
    networkTimeNeedsValue,
    Counterpart (..),
    forCounterpart,
    evidence,
    reasonText,
    KoiosOpener,
    KoiosFoldOpener,
    Openers (..),
    withKoios,
    koiosAccessOf,
    printHandoffReport,
    transliterateReports,
) where

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosAccess (..), KoiosOpened)
import Cardano.KERI.Deployment.Koios.Submission (Handoff, renderHandoff)
import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime)
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner (..))
import Cardano.Ledger.Address (Addr)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.List (isInfixOf, stripPrefix)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Text.Encoding.Error (lenientDecode)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hFlush, hGetEncoding, hSetEncoding, mkTextEncoding, stderr, stdout)

-- | What a refusal of an empty directory of the network time says after the name of the flag.
networkTimeNeedsValue :: String
networkTimeNeedsValue = "needs a nonempty value"

-- | A directory that is named: an empty value is refused, as public Singular refuses it. The one rule: the registry commands, status and checkpoint apply it.
nonEmptyDirectory :: String -> Either String FilePath
nonEmptyDirectory "" = Left ("--network-time " <> networkTimeNeedsValue)
nonEmptyDirectory directory = Right directory

-- | What a report calls the other end of the chain.
data Counterpart = TheNode | TheProvider
    deriving stock (Show, Eq)

{- | A report line as it reads for the other end: the node's words, with the provider named
where the node was, the local evaluation where the node's evaluation was, and the provider
where the ledger refused a submission. What the provider said (marked by 'evidence') is kept
word for word, and the marks are taken off.
-}
forCounterpart :: Counterpart -> String -> String
forCounterpart counterpart = outside
  where
    outside [] = []
    outside ('\xE000' : rest) = inside rest
    outside line@(c : rest)
        | TheProvider <- counterpart
        , Just after <- stripPrefix "the node's evaluation" line =
            "the local evaluation" <> outside after
        | TheProvider <- counterpart
        , Just after <- stripPrefix "refused by the ledger" line =
            "refused by the provider" <> outside after
        | TheProvider <- counterpart
        , Just after <- stripPrefix "the node" line =
            "the provider" <> outside after
        | otherwise = c : outside rest
    -- what was marked: a mark inside it is doubled, so only a single closing mark ends it
    inside [] = []
    inside ('\xE001' : '\xE001' : rest) = '\xE001' : inside rest
    inside ('\xE000' : '\xE000' : rest) = '\xE000' : inside rest
    inside ('\xE001' : rest) = outside rest
    inside (c : rest) = c : inside rest

{- | Text the provider or the chain supplied, which a report quotes: it is not changed when the
report is worded for the other end.
-}
evidence :: String -> String
evidence text = "\xE000" <> concatMap doubled text <> "\xE001"
  where
    doubled c
        | c == '\xE000' || c == '\xE001' = [c, c]
        | otherwise = [c]

-- | The words of a refusal the provider or the node gave as bytes: text in UTF-8, as the submission result says.
reasonText :: ByteString -> String
reasonText = T.unpack . TE.decodeUtf8With lenientDecode

{- | Make what the command prints unable to fail on a character the terminal's encoding lacks: it is
written as the nearest the encoding has. A report that failed to be written would otherwise hide what the
command knew, the identifier of a transaction and the refusal that came with it.
-}
transliterateReports :: IO ()
transliterateReports = forM_ [stdout, stderr] $ \handle ->
    hGetEncoding handle >>= \case
        Just encoding | not ("//" `isInfixOf` show encoding) -> mkTextEncoding (show encoding <> "//TRANSLIT") >>= hSetEncoding handle
        _ -> pure ()

-- | How a command reaches Koios: the runtime and the paying address.
type KoiosOpener = KoiosAccess -> ((RegistryRuntime, Addr) -> IO ()) -> IO ()

{- | How the fold reaches Koios: the runtime that signs and hands over, the way to read the chain as one
session through Singular, and the paying address.
-}
type KoiosFoldOpener = KoiosAccess -> (KoiosOpened -> Addr -> IO ()) -> IO ()

-- | The ways a command may be opened; it uses the one its settings choose.
data Openers = Openers
    { openersNode :: RegistryOpener
    , openersKoios :: KoiosOpener
    , openersKoiosFold :: KoiosFoldOpener
    }

{- | Open the Koios provider the reader named, with the signer already opened: the five registry commands reach no other. The
provider the access names is the one the reader gave (its URL, token file, network magic and time directory), the payer is the
signer's own address, and the key is the signer the opener is handed.
-}
withKoios :: Openers -> ProviderSettings -> OpenedSigner -> ((RegistryRuntime, Addr) -> IO ()) -> IO ()
withKoios openers settings opened = openersKoios openers (koiosAccessOf settings opened)

-- | The access a Koios opener is handed: the provider the reader named, the signer's own address as the payer, and the signer.
koiosAccessOf :: ProviderSettings -> OpenedSigner -> KoiosAccess
koiosAccessOf settings opened =
    KoiosAccess
        { koiosUrl = T.pack (providerUrl settings)
        , koiosTokenFile = providerTokenFile settings
        , koiosNetworkMagic = fromIntegral (providerMagic settings)
        , koiosFundingAddress = openedPayer opened
        , koiosSigningKey = openedSigner opened
        , koiosNetworkTime = providerTimeDirectory settings
        }

{- | What a handoff came to, and what its attempt count is: printed, flushed,
as the handoff ends, whatever it came to.
-}
printHandoffReport :: Handoff -> IO ()
printHandoffReport handoff = do
    putStrLn ("provider-handoff: " <> T.unpack (renderHandoff handoff))
    putStrLn
        "provider-handoff-limits: the attempt count is the transport's; a redirect the provider answers is followed inside one attempt and is not detected (https://github.com/lambdasistemi/singular/issues/819)"
    hFlush stdout
