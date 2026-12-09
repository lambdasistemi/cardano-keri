-- | Entry point for the live-boundary withDevnet E2E suite.
module Main (main) where

import Test.Hspec (hspec)

import CageE2ESpec qualified
import CheckpointE2ESpec qualified
import ConsumerE2ESpec qualified
import FollowerE2ESpec qualified
import ReferenceInputMarginsE2ESpec qualified
import RegistryDeployE2ESpec qualified

main :: IO ()
main = hspec $ do
    CageE2ESpec.spec
    CheckpointE2ESpec.spec
    ConsumerE2ESpec.spec
    FollowerE2ESpec.spec
    ReferenceInputMarginsE2ESpec.spec
    RegistryDeployE2ESpec.spec
