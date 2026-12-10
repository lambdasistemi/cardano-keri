module Main (main) where

import Cardano.KERI.CLI.Backend.ConfigSpec qualified as ConfigSpec
import Cardano.KERI.CLI.CommandSurfaceSpec qualified as CommandSurfaceSpec
import Cardano.KERI.CLI.RegistryCommandLineSpec qualified as RegistryCommandLineSpec
import Cardano.KERI.CLI.RegistrySelectorSpec qualified as RegistrySelectorSpec
import Cardano.KERI.CLI.RegistrySettingsSpec qualified as RegistrySettingsSpec
import Test.Hspec (hspec)

main :: IO ()
main = hspec $ do
    ConfigSpec.spec
    CommandSurfaceSpec.spec
    RegistryCommandLineSpec.spec
    RegistrySelectorSpec.spec
    RegistrySettingsSpec.spec
