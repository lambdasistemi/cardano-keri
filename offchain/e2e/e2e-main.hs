-- | Entry point for the live-boundary withDevnet E2E suite.
module Main (main) where

import Test.Hspec (hspec)

import AttestationE2ESpec qualified
import CageE2ESpec qualified
import CheckpointE2ESpec qualified
import ConsumerE2ESpec qualified
import DoubleSatisfactionE2ESpec qualified
import ReferenceInputMarginsE2ESpec qualified
import RegistryDeployE2ESpec qualified
import SuspensionE2ESpec qualified

main :: IO ()
main = hspec $ do
    AttestationE2ESpec.spec
    CageE2ESpec.spec
    CheckpointE2ESpec.spec
    ConsumerE2ESpec.spec
    DoubleSatisfactionE2ESpec.spec
    ReferenceInputMarginsE2ESpec.spec
    RegistryDeployE2ESpec.spec
    SuspensionE2ESpec.spec
