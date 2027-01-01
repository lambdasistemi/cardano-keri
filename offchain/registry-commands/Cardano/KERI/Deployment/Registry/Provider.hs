{- |
Module      : Cardano.KERI.Deployment.Registry.Provider
Description : The ledger provider a registry command runs over, built where it is built and nowhere else, what is printed of its address, and the one rule for the directory of the network time

A registry command runs over the ledger provider Singular builds from the provider settings (a URL and an optional token file): the node-socket provider it
once could run on is retired, and its flags are refused by the shared reader. This module holds the one construction of that provider, the rule for the directory of the network time that every
provider command of ckeri shares, and the noun the reports use for the other end of the chain.

The address of the provider may carry a user, a password or a token. What the commands of ckeri print of it is decided here alone: the scheme, the
host, the port and the path.
-}
module Cardano.KERI.Deployment.Registry.Provider (
    nonEmptyDirectory,
    networkTimeNeedsValue,
    inProviderWords,
    evidence,
    quotationKept,
    reasonText,
    withRegistryProvider,
    withTracedRegistryProvider,
    renderProviderNotBuilt,
    shownHost,
) where

import Cardano.KERI.Deployment.Registry.SessionReads (quotationOpenings)
import Control.Tracer (Tracer, nullTracer, traceWith)
import Data.ByteString (ByteString)
import Data.List (isPrefixOf, stripPrefix)
import Data.Maybe (isJust)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Text.Encoding.Error (lenientDecode)
import Network.HTTP.Client qualified as Http
import Network.URI (URI (..), URIAuth (..), escapeURIString, isAllowedInURI, parseURI)
import Singular.CLI.Trace (Trace, backendUnder)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (LedgerProvider)
import Singular.Registry.LocknessKoios (withLocknessKoiosObserved)
import Singular.Registry.ProviderAddress (addressAsGiven)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.ServiceEvidence (serviceBackendEvent)

{- | The address as a strict parser reads it, with the part that names the host. The client takes some texts this one does not read: nothing of such a
text is printed.
-}
namedAddress :: String -> Maybe (URI, URIAuth)
namedAddress given = do
    uri <- parseURI (escapeURIString isAllowedInURI given)
    (,) uri <$> uriAuthority uri

-- | The host of the provider's address, or the setting where no host can be read.
shownHost :: String -> String
shownHost = maybe unshownAddress (uriRegName . snd) . namedAddress

-- | What stands for an address of which nothing is printed.
unshownAddress :: String
unshownAddress = "the value of --koios-url"

-- | What a refusal of an empty directory of the network time says after the name of the flag.
networkTimeNeedsValue :: String
networkTimeNeedsValue = "needs a nonempty value"

-- | A directory that is named: an empty value is refused, as public Singular refuses it. The one rule: the registry commands, status and checkpoint apply it.
nonEmptyDirectory :: String -> Either String FilePath
nonEmptyDirectory "" = Left ("--network-time " <> networkTimeNeedsValue)
nonEmptyDirectory directory = Right directory

{- | A report line as it reads for the provider: the provider named where the node was, the local
evaluation where the node's evaluation was, and the provider where the ledger refused a
submission. What the provider said (marked by 'evidence') is kept word for word, and the marks
are taken off. The line may hold text built at run time, which is reworded as the rest is.
-}
inProviderWords :: String -> String
inProviderWords = outside
  where
    outside [] = []
    outside ('\xE000' : rest) = inside rest
    outside line@(c : rest)
        | Just after <- stripPrefix "the node's evaluation" line =
            "the local evaluation" <> outside after
        | Just after <- stripPrefix "refused by the ledger" line =
            "refused by the provider" <> outside after
        | Just after <- stripPrefix "the node" line =
            "the provider" <> outside after
        | otherwise = c : outside rest
    -- what was marked: a mark inside it is doubled, so only a single closing mark ends it
    inside [] = []
    inside ('\xE001' : '\xE001' : rest) = '\xE001' : inside rest
    inside ('\xE000' : '\xE000' : rest) = '\xE000' : inside rest
    inside ('\xE001' : rest) = outside rest
    inside (c : rest) = c : inside rest

{- | A failure's words as they enter a line that is worded for the provider: from where they quote the provider's library they are kept as
'evidence', and the words of ours before the quotation are reworded with the rest of the line. A quotation ends the words that hold it.
-}
quotationKept :: String -> String
quotationKept [] = []
quotationKept said@(c : rest)
    | any (`isPrefixOf` said) quotationOpenings = evidence said
    | otherwise = c : quotationKept rest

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

{- | Run an action with the ledger provider Singular builds from the settings, with every operation asked of the service
reported to the trace of the command that runs it: its opening, the network time it read, each operation and its closing.
This is the one place this program asks for the provider. A provider that cannot be built (a token file that cannot be read,
a URL that is none) is the reason in words, without the path of the token file.
-}
withTracedRegistryProvider :: Tracer IO Trace -> ProviderSettings -> (LedgerProvider NoWitness IO -> IO a) -> IO (Either T.Text a)
withTracedRegistryProvider tracer settings use
    | isBaseAddress (addressAsGiven (providerUrl settings)) = withLocknessKoiosObserved (mapM_ (traceWith (backendUnder tracer)) . serviceBackendEvent) settings use
    | otherwise = pure (Left notABaseAddress)

{- | Whether the library takes the text for the address of its service: the library's own test, asked before the library is, because its refusal
repeats the text.
-}
isBaseAddress :: String -> Bool
isBaseAddress address = isJust (Http.parseRequest address :: Maybe Http.Request)

-- | The refusal of a text that is no address: where it is set, and none of the text.
notABaseAddress :: T.Text
notABaseAddress = "the address given by --koios-url (also CWT_KOIOS_URL, or koios-url in the wallet configuration file) is not a base address: an http or https URL with a host"

-- | The provider of a command that keeps no trace: the status and checkpoint reads, and the stand-ins of the tests.
withRegistryProvider :: ProviderSettings -> (LedgerProvider NoWitness IO -> IO a) -> IO (Either T.Text a)
withRegistryProvider = withTracedRegistryProvider nullTracer

-- | How a command words a provider that could not be built.
renderProviderNotBuilt :: T.Text -> String
renderProviderNotBuilt reason = "provider-not-built: " <> T.unpack reason
