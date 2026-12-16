{- |
Module      : Cardano.KERI.CLI.Backend
Description : The settings @ckeri status@ and @ckeri checkpoint@ read beside the registry's

The identifier to read and the ledger provider's address. The registry itself
(its state token or address, the blueprint, the network) is named by
'Cardano.KERI.Deployment.Registry.Command.Read.RegistryReadFlags'. The
provider's address is a setting of the shared wallet settings: it reaches this
parser as the flag @--koios-url@, which "Cardano.KERI.CLI.SharedSettings" fills
from @CWT_KOIOS_URL@ and the wallet configuration file, and no name of ckeri's
own reads it.
-}
module Cardano.KERI.CLI.Backend (
    ReadSettings (..),
    readSettingsParser,
) where

import Data.Text (Text)
import Data.Text qualified as T
import OptEnvConf qualified as Opt

-- | What a read of the registry is given: the identifier and the Koios base URL.
data ReadSettings = ReadSettings
    { readAid :: !Text
    , readKoiosUrl :: !Text
    }
    deriving stock (Show, Eq)

readSettingsParser :: Opt.Parser ReadSettings
readSettingsParser = ReadSettings <$> aidSetting <*> koiosUrlSetting

aidSetting :: Opt.Parser Text
aidSetting =
    T.pack
        <$> Opt.setting
            [ Opt.reader Opt.str
            , Opt.option
            , Opt.long "aid"
            , Opt.env "CKERI_AID"
            , Opt.conf "aid"
            , Opt.metavar "AID"
            , Opt.help "44-character KERI E-code identifier"
            ]

koiosUrlSetting :: Opt.Parser Text
koiosUrlSetting =
    T.pack
        <$> Opt.setting
            [ Opt.reader Opt.str
            , Opt.option
            , Opt.long "koios-url"
            , Opt.metavar "URL"
            , Opt.help "Koios API base URL, a shared wallet setting: also CWT_KOIOS_URL or the wallet configuration file"
            ]
