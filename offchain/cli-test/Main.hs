module Main (main) where

import Cardano.KERI.CLI.AttestationCommandLineSpec qualified as AttestationCommandLineSpec
import Cardano.KERI.CLI.Backend.ConfigSpec qualified as ConfigSpec
import Cardano.KERI.CLI.CommandSurfaceSpec qualified as CommandSurfaceSpec
import Cardano.KERI.CLI.RegistryCommandLineSpec qualified as RegistryCommandLineSpec
import Cardano.KERI.CLI.RegistryHonoursSpec qualified as RegistryHonoursSpec
import Cardano.KERI.CLI.RegistryOverlayLineSpec qualified as RegistryOverlayLineSpec
import Cardano.KERI.CLI.RegistryRulesPackageLineSpec qualified as RegistryRulesPackageLineSpec
import Cardano.KERI.CLI.RegistrySelectorSpec qualified as RegistrySelectorSpec
import Cardano.KERI.CLI.RegistrySettingsSpec qualified as RegistrySettingsSpec
import Cardano.KERI.CLI.RegistryTerminalSpec qualified as RegistryTerminalSpec
import Cardano.KERI.CLI.StrayWordsSpec qualified as StrayWordsSpec
import Cardano.KERI.CLI.WalletMountSpec qualified as WalletMountSpec
import Test.Hspec (hspec)

main :: IO ()
main = hspec $ do
    AttestationCommandLineSpec.spec
    ConfigSpec.spec
    CommandSurfaceSpec.spec
    RegistryCommandLineSpec.spec
    RegistryHonoursSpec.spec
    RegistryOverlayLineSpec.spec
    RegistryRulesPackageLineSpec.spec
    RegistrySelectorSpec.spec
    RegistrySettingsSpec.spec
    RegistryTerminalSpec.spec
    StrayWordsSpec.spec
    WalletMountSpec.spec
