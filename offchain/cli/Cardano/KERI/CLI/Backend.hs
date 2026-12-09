{- |
Module      : Cardano.KERI.CLI.Backend
Description : The settings @ckeri status@ and @ckeri checkpoint@ read beside the registry's

The identifier to read and the ledger provider's address. The registry itself
(its state token or address, the blueprint, the network) is named by
'Cardano.KERI.Deployment.RegistryBookingCommand.RegistryReadFlags'.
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
    Opt.withDefault "https://preprod.koios.rest/api/v1" $
        T.pack
            <$> Opt.setting
                [ Opt.reader Opt.str
                , Opt.option
                , Opt.long "koios-url"
                , Opt.env "CKERI_KOIOS_URL"
                , Opt.conf "koios-url"
                , Opt.metavar "VALUE"
                , Opt.help "Koios API base URL"
                ]
