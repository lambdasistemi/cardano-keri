{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProvider
Description : The one provider a registry command runs on

A registry command runs on exactly one provider: a node's socket, or a Koios
service (a URL and an optional token file). Both, or neither, is refused by
name before anything is read. This module holds the choice as given, the choice
as resolved, the two openers a command may be run over, and the noun the
reports use for the other end of the chain.
-}
module Cardano.KERI.Deployment.RegistryProvider (
    ProviderChoice (..),
    Provider (..),
    ProviderRefusal (..),
    resolveProvider,
    renderProviderRefusal,
    providerChoiceParser,
    Counterpart (..),
    counterpartOf,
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

import Cardano.KERI.Deployment.KoiosRegistryRuntime (KoiosAccess (..), KoiosOpened)
import Cardano.KERI.Deployment.KoiosSubmission (Handoff, renderHandoff)
import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.RegistryChain (RegistryRuntime)
import Cardano.KERI.Deployment.RegistryKeySource (OpenedSigner (..))
import Cardano.Ledger.Address (Addr)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.List (isInfixOf, stripPrefix)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Text.Encoding.Error (lenientDecode)
import OptEnvConf qualified as Opt
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hFlush, hGetEncoding, hSetEncoding, mkTextEncoding, stderr, stdout)

-- | What the settings name, as given: a node socket, a Koios URL, a token file.
data ProviderChoice = ProviderChoice
    { chosenNodeSocket :: !(Maybe FilePath)
    , chosenKoiosUrl :: !(Maybe Text)
    , chosenKoiosTokenFile :: !(Maybe FilePath)
    , chosenNetworkTime :: !(Maybe FilePath)
    }
    deriving stock (Show, Eq)

-- | The provider a choice resolves to.
data Provider
    = OnNode !FilePath
    | OnKoios !Text !(Maybe FilePath)
    deriving stock (Show, Eq)

-- | Why a choice is not exactly one provider.
data ProviderRefusal
    = BothProviders
    | NoProvider
    | TokenFileWithoutKoios
    deriving stock (Show, Eq)

{- | Exactly one provider: a node socket alone, or a Koios URL with an optional
token file. A token file needs the URL.
-}
resolveProvider :: ProviderChoice -> Either ProviderRefusal Provider
resolveProvider ProviderChoice{..} = case (chosenNodeSocket, chosenKoiosUrl) of
    (Just _, Just _) -> Left BothProviders
    (Nothing, Nothing) -> Left NoProvider
    (Just socket, Nothing) -> maybe (Right (OnNode socket)) (const (Left TokenFileWithoutKoios)) chosenKoiosTokenFile
    (Nothing, Just url) -> Right (OnKoios url chosenKoiosTokenFile)

-- | The refusal, beginning with its name.
renderProviderRefusal :: ProviderRefusal -> String
renderProviderRefusal = \case
    BothProviders -> "provider-both-given: give --koios-url (with an optional --koios-token-file) or --node-socket, not both"
    NoProvider -> "provider-none-given: give --koios-url (with an optional --koios-token-file) or --node-socket"
    TokenFileWithoutKoios -> "koios-token-file-without-koios-url: --koios-token-file goes with --koios-url"

-- | A directory that is named: an empty value is refused, as public Singular refuses it.
nonEmptyDirectory :: String -> Either String FilePath
nonEmptyDirectory "" = Left "--network-time needs a nonempty value"
nonEmptyDirectory directory = Right directory

{- | The node socket, or a Koios URL with its token file: the options every provider command shares, before the
directory of the network time.
-}
providerChoiceWithoutTimeParser :: Opt.Parser ProviderChoice
providerChoiceWithoutTimeParser = do
    chosenNodeSocket <-
        Opt.optional $
            Opt.setting
                [ Opt.reader Opt.str
                , Opt.option
                , Opt.long "node-socket"
                , Opt.env "CKERI_NODE_SOCKET"
                , Opt.conf "node-socket"
                , Opt.metavar "VALUE"
                , Opt.help "Cardano node socket (give this or --koios-url, not both)"
                ]
    chosenKoiosUrl <-
        Opt.optional $
            Opt.setting
                [ Opt.reader (T.pack <$> Opt.str)
                , Opt.option
                , Opt.long "koios-url"
                , Opt.env "CKERI_KOIOS_URL"
                , Opt.conf "koios-url"
                , Opt.metavar "URL"
                , Opt.help "Koios API base URL (give this or --node-socket, not both)"
                ]
    chosenKoiosTokenFile <-
        Opt.optional $
            Opt.setting
                [ Opt.reader Opt.str
                , Opt.option
                , Opt.long "koios-token-file"
                , Opt.env "CKERI_KOIOS_TOKEN_FILE"
                , Opt.conf "koios-token-file"
                , Opt.metavar "FILE"
                , Opt.help "File holding the Koios bearer token, read by the transport (with --koios-url)"
                ]
    let chosenNetworkTime = Nothing
    pure ProviderChoice{..}

{- | The provider options of a command that reads a network time: those of 'providerChoiceWithoutTimeParser' and the directory
of the network time, as public Singular selects it.
-}
providerChoiceParser :: Opt.Parser ProviderChoice
providerChoiceParser = do
    choice <- providerChoiceWithoutTimeParser
    chosenNetworkTime <-
        Opt.optional $
            Opt.setting
                [ Opt.reader (Opt.eitherReader nonEmptyDirectory)
                , Opt.option
                , Opt.long "network-time"
                , Opt.env "SINGULAR_NETWORK_TIME"
                , Opt.metavar "DIR"
                , Opt.help "Directory of the network time, as public Singular reads it (the option first, then the variable; preprod's pinned package without either); read by registry deploy and by the commands on Koios"
                ]
    pure choice{chosenNetworkTime}

-- | What a report calls the other end of the chain.
data Counterpart = TheNode | TheProvider
    deriving stock (Show, Eq)

counterpartOf :: Provider -> Counterpart
counterpartOf = \case
    OnNode _ -> TheNode
    OnKoios _ _ -> TheProvider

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
