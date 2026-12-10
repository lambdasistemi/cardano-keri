module Main (main) where

import Cardano.KERI.Deployment.StagingWindowSpec qualified as Spec
import Test.Hspec (hspec)

main :: IO ()
main = hspec Spec.spec
