{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryRegisterRehearsalSpec
Description : what @register@ learns of the whole chain before it sends any of it

A registration is several transactions. @register@ sends none of them when one
of them cannot be: a booking over the limit of a transaction is refused with
nothing submitted.
-}
module Cardano.KERI.Deployment.RegistryRegisterRehearsalSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Register (runRegistryRegisterWith)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, withSetup)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedWriter)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Data.IORef (modifyIORef')
import Data.List (isInfixOf)
import Lens.Micro ((&), (.~))
import System.Directory (withCurrentDirectory)
import System.Exit (ExitCode (..))
import Test.Hspec

{- | A chain whose limit of a transaction's memory holds one purpose's measured units (1,000,000 and their margin) and not the three of a
booking.
-}
narrowTheLimit :: World -> IO ()
narrowTheLimit world =
    modifyIORef' (worldChain world) (\chain -> chain{chainParameters = chainParameters chain & ppMaxTxExUnitsL .~ ExUnits 2_000_000 10_000_000_000})

spec :: Spec
spec = describe "#934 register refuses before it spends" $ around_ withinOneMinute $ do
    it "names the booking's units and the limits at the command, exits 10 and records nothing" $ do
        world <- newWorld 1_000
        narrowTheLimit world
        withSetup world $ \setup -> do
            (opener, _) <- openerOver noFaults world walletAddress
            sent0 <- submissionsMade world
            (code, out, _) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
            code `shouldBe` ExitFailure 10
            out `shouldSatisfy` ("against limits of 2000000 and 10000000000" `isInfixOf`)
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
            receiptField "premint-transaction" out `shouldBe` Nothing
            submissionsMade world >>= (`shouldBe` sent0)
