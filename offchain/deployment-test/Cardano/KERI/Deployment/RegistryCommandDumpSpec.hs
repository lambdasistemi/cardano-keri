{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommandDumpSpec
Description : the transactions the installed registry commands make from fixed inputs, written down so that two builds can be compared

The commands of the installed command line, each run whole over an in-memory chain with fixed terms, keys,
parameters, tip and clock: the deployment, three registrations and the return of the third request. The command makes its own choices (the payer's outputs, the window, the references); only
the opener it reaches its node through is the test's. Every accepted transaction is written, in order, with the
command that made it, to the file the variable KERI_COMMAND_DUMP names when it is set. The same inputs under
two revisions of a dependency must give the same lines: a difference is what the dependency changed in what a
command built. Without the variable the example only checks that every command succeeded.
-}
module Cardano.KERI.Deployment.RegistryCommandDumpSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Deploy (runRegistryDeployOver)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterOver)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnOver)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, runCaptured, withSetup)
import Cardano.KERI.Deployment.RegistryCommandSpec (settingsIn)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, chargedParameters, newChain, noFaults, pricedParameters, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (coinTxOutL)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, eraProtVerHigh)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (stripPrefix)
import Data.Maybe (mapMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Paths_cardano_keri (getDataFileName)
import System.Directory (withCurrentDirectory)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

line :: String -> Int -> ConwayTx -> String
line label index tx =
    unwords
        [ show index
        , label
        , T.unpack (renderTransactionId (transactionId tx))
        , "fee=" <> show fee
        , "size=" <> show (BS.length (serialize' (eraProtVerHigh @ConwayEra) tx))
        , "inputs=" <> show (Set.size (tx ^. bodyTxL . inputsTxBodyL))
        , "outputs=" <> show (length outputs)
        , "lovelace-out=" <> show (sum [c | out <- outputs, let Coin c = out ^. coinTxOutL])
        ]
  where
    Coin fee = tx ^. bodyTxL . feeTxBodyL
    outputs = toList (tx ^. bodyTxL . outputsTxBodyL)

-- | Run a command whole; its exit must be a success. What it printed is given back.
succeeds :: String -> IO () -> IO String
succeeds label action = do
    (code, out, err) <- runCaptured action
    if code == ExitSuccess then pure out else fail (label <> " exited with " <> show code <> ": " <> err)

-- | The value of the first line of a command's output that begins with the key.
printed :: String -> String -> IO String
printed key out = case mapMaybe (stripPrefix (key <> ": ")) (lines out) of
    value : _ -> pure value
    [] -> fail ("the command did not print " <> key)

-- | Every command of the installed command line, under the protocol parameters given, and the transactions each made.
commandsUnder :: String -> PParams ConwayEra -> IO [String]
commandsUnder label parameters = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    -- the deployment, over a chain of its own
    deployLines <- withSystemTempDirectory "registry-command-dump" $ \directory -> do
        chainRef <- newIORef ((newChain walletOutputs){chainParameters = parameters})
        let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
        _ <- succeeds "deploy" (runRegistryDeployOver (koiosStyle opener) (settingsIn blueprintPath directory))
        chain <- readIORef chainRef
        pure (zipWith (line (label <> "-deploy")) [0 ..] (reverse (chainAccepted chain)))
    -- the registrations and the return, over a registry already deployed
    world <- newWorld 1_000
    modifyIORef' (worldChain world) (\chain -> chain{chainParameters = parameters})
    commandLines <- withSetup world $ \setup -> do
        single <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
        multi <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr"
        (registerOpener, _) <- openerOver noFaults world walletAddress
        booked <- forM [single, multi, single] $ \export -> do
            out <-
                withCurrentDirectory (setupDirectory setup) $
                    succeeds "register" (runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) (koiosStyle registerOpener) (setupRegister setup){rgKliExport = export})
            (,) <$> printed "booking-output" out <*> printed "deadline-ms" out
        -- the third request is returned once its deadline has passed
        (thirdRequest, thirdDeadline) <- case drop 2 booked of
            third : _ -> pure third
            [] -> fail "the third booking was not made"
        let slotMs = worldSlotMs world
        setTip world ((read thirdDeadline - originMs + slotMs - 1) `div` slotMs)
        (returnOpener, _) <- openerOver noFaults world folderAddress
        let fold = setupFold setup
        _ <-
            succeeds "return" $
                runRegistryReturnOver
                    (hPutStrLn stderr)
                    (worldResolver world)
                    (koiosStyle returnOpener)
                    RegistryReturnSettings
                        { rnBlueprint = rfBlueprint fold
                        , rnProvider = rfProvider fold
                        , rnSigner = rfSigner fold
                        , rnConfirmTimeout = rfConfirmTimeout fold
                        , rnRegistry = rfRegistry fold
                        , rnRequest = T.pack thirdRequest
                        }
        transactions <- accepted world
        pure (zipWith (line (label <> "-commands")) [0 ..] transactions)
    length deployLines `shouldSatisfy` (>= 7)
    length commandLines `shouldSatisfy` (> 6)
    pure (deployLines <> commandLines)

spec :: Spec
spec = describe "#558 the transactions the installed registry commands make from fixed inputs" $
    it "are written down in order for comparison between two builds of a dependency, with the reference scripts free and charged" $ do
        free <- commandsUnder "free" pricedParameters
        charged <- commandsUnder "charged" chargedParameters
        -- a price on the reference scripts changes what a transaction pays: none pays less, and those that read one pay more
        let feeOf entry = case [read (drop 4 word) :: Integer | word <- words entry, take 4 word == "fee="] of
                value : _ -> value
                [] -> 0
            commandRows = zip (drop 7 (filter ((== "free-commands") . (!! 1) . words) free)) (drop 7 (filter ((== "charged-commands") . (!! 1) . words) charged))
        forM_ commandRows $ \(uncharged, paying) -> feeOf paying `shouldSatisfy` (>= feeOf uncharged)
        -- the three bookings and the return read scripts by reference; the premints carry theirs
        length [() | (uncharged, paying) <- commandRows, feeOf paying > feeOf uncharged] `shouldSatisfy` (>= 4)
        lookupEnv "KERI_COMMAND_DUMP" >>= \target ->
            mapM_ (\path -> writeFile path (unlines (free <> charged))) target
