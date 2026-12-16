{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Retired
Description : The names ckeri read the network, the provider, the signing key and the vault from, which the shared wallet settings replaced

The network, the Koios provider, the signing key and the vault are settings of the wallet library, read by every ckeri command from the flags
@--koios-url@, @--koios-token-file@, @--network-magic@, @--network-time@, @--signing-key@, @--signing-key-vault@ and @--vault-identity@, the
@CWT_@ variables and the wallet configuration file. The names ckeri and Singular read them from before are removed with no transition: a name
present is refused, by name, with the setting that replaces it, before any network or signing step.
-}
module Cardano.KERI.Deployment.Registry.Command.Retired (
    retiredVariables,
    retiredFlags,
    retiredVariableNames,
    retiredSentence,
    retiredName,
) where

import Data.List (isPrefixOf)
import Data.Maybe (listToMaybe)

-- | The shared settings that took over the network and the provider, as a sentence ends.
provider :: String -> String -> String
provider flag variable = "give " <> flag <> ", set " <> variable <> ", or put the key in the wallet configuration file"

-- | The environment variables that are removed, each with what replaces it.
retiredVariables :: [(String, String)]
retiredVariables =
    [ ("CKERI_KOIOS_URL", provider "--koios-url" "CWT_KOIOS_URL")
    , ("CKERI_KOIOS_TOKEN_FILE", provider "--koios-token-file" "CWT_KOIOS_TOKEN_FILE")
    , ("CKERI_NETWORK_MAGIC", provider "--network-magic" "CWT_NETWORK_MAGIC")
    , ("CKERI_NETWORK_TIME", provider "--network-time" "CWT_NETWORK_TIME")
    , ("CKERI_VAULT", provider "--signing-key-vault" "CWT_SIGNING_KEY_VAULT")
    , ("CKERI_SIGNING_KEY_FILE", provider "--signing-key" "CWT_SIGNING_KEY")
    , ("CKERI_NODE_SOCKET", "ckeri reads the chain through Koios: " <> provider "--koios-url" "CWT_KOIOS_URL")
    , ("CKERI_FUNDING_ADDRESS", "the address of the signing key pays; no address is named apart from it")
    , ("SINGULAR_VAULT", provider "--signing-key-vault" "CWT_SIGNING_KEY_VAULT")
    , ("SINGULAR_PASSPHRASE", "set CWT_PASSPHRASE (a development network only), or give --passphrase-fd")
    ]

-- | The flags that are removed, each with what replaces it.
retiredFlags :: [(String, String)]
retiredFlags =
    [ ("--wallet-skey", provider "--signing-key" "CWT_SIGNING_KEY")
    , ("--vault", provider "--signing-key-vault" "CWT_SIGNING_KEY_VAULT")
    ]

-- | The names of the removed variables.
retiredVariableNames :: [String]
retiredVariableNames = map fst retiredVariables

-- | The sentence that refuses a removed name: the name, then what replaces it. Nothing for a name this table does not hold.
retiredSentence :: String -> Maybe String
retiredSentence name =
    (\replacement -> name <> " was removed: " <> replacement) <$> lookup name (retiredVariables <> retiredFlags)

{- | The first removed name a command line holds: a removed variable present in the environment, or a removed flag among the arguments (alone or as
@--flag=value@).
-}
retiredName :: [(String, String)] -> [String] -> Maybe String
retiredName environment arguments =
    listToMaybe
        ( [name | (name, _) <- retiredVariables, Just _ <- [lookup name environment]]
            <> [flag | (flag, _) <- retiredFlags, any (named flag) arguments]
        )
  where
    named flag argument = argument == flag || (flag <> "=") `isPrefixOf` argument
