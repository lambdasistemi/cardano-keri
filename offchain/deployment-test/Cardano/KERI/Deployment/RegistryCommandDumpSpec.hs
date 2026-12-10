{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommandDumpSpec
Description : the transactions the installed registry commands make from fixed inputs, written down in full so that two builds can be compared byte for byte

The commands of the installed command line, each run whole through its entry point over an in-memory chain with fixed terms, keys,
parameters, tip and clock: the deployment, three registrations, the fold of the first two, the return of the third request, and, in
a registry of the attested generation, the registration, the fold and the advance of an identity with its matched rotation. The command makes its own choices (the payer's outputs, the window, the references); only
the opener it reaches its node through is the test's. Every accepted transaction is written, in order, with the
command that made it and its complete serialized bytes in hex (body, witnesses and validity flag), to the file the variable KERI_COMMAND_DUMP names when it is set. The same inputs under
two revisions of a dependency must give the same lines: a difference is what the dependency changed in what a
command built. Without the variable the example only checks that every command succeeded.
-}
module Cardano.KERI.Deployment.RegistryCommandDumpSpec (spec) where

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Deploy (runRegistryDeployWith)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (Setup (..), openerOver, runCaptured, withSetup)
import Cardano.KERI.Deployment.RegistryCommandSpec (settingsIn)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), chainRuntime, chargedParameters, newChain, noFaults, pricedParameters, walletAddress, walletOutputs)
import Cardano.KERI.Deployment.RegistrySingularFold (sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedDeployWriter, scriptedFoldWriter, scriptedWriter)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, inputsTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (coinTxOutL)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, eraProtVerHigh)
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_, void)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((^.))
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.Trace (noTraceRequest)
import System.Directory (withCurrentDirectory)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec
import Text.Printf (printf)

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
        , "bytes=" <> concatMap (printf "%02x") (BS.unpack (serialize' (eraProtVerHigh @ConwayEra) tx))
        ]
  where
    Coin fee = tx ^. bodyTxL . feeTxBodyL
    outputs = toList (tx ^. bodyTxL . outputsTxBodyL)

-- | How many transactions the world had accepted when each command ended, in order of the commands.
type Marks = IORef [(String, Int)]

-- | The marks of a world, with the transactions it holds before any command has run (its own deployment).
newMarks :: World -> IO Marks
newMarks world = do
    count <- length <$> accepted world
    newIORef [("world-deployment", count)]

-- | Run a command and note, once it ended, how many transactions the world had accepted.
marked :: World -> Marks -> String -> IO a -> IO a
marked world marks name action = do
    result <- action
    count <- length <$> accepted world
    modifyIORef' marks (<> [(name, count)])
    pure result

-- | The transactions of a world, each line naming the command that made it.
labelled :: Marks -> String -> [ConwayTx] -> IO [String]
labelled marks label transactions = do
    ends <- readIORef marks
    let commandOf position = case [name | (name, end) <- ends, position < end] of
            name : _ -> name
            [] -> "unattributed"
    pure [line (label <> ":" <> commandOf position) position tx | (position, tx) <- zip [0 ..] transactions]

-- | Run a command whole; its exit must be a success. What it printed is given back.
succeeds :: String -> IO () -> IO String
succeeds label action = do
    (code, out, err) <- runCaptured action
    if code == ExitSuccess then pure out else fail (label <> " exited with " <> show code <> ": " <> err <> out)

-- | The value the receipt of a command gives under the key.
printed :: String -> String -> IO String
printed key out = case receiptField key out of
    Just value -> pure value
    Nothing -> fail ("the command did not print " <> key)

-- | The fold command, run whole through its entry point over the session the world's chain gives, for the booking named.
foldByCommand :: World -> FilePath -> RegistryFoldSettings -> Addr -> String -> IO ()
foldByCommand world directory settings payer requestRef = do
    chain <- readIORef (worldChain world)
    history <- accepted world
    let runtime = runtimeOf noFaults world
    session <- sessionOf runtime chain history
    let koios = KoiosOpened runtime (\act -> Right <$> act session)
        script _ use = use koios payer
    void . withCurrentDirectory directory $
        succeeds "fold" (runRegistryFoldWith (worldResolver world) (scriptedFoldWriter script) settings{rfPending = [T.pack requestRef]})

{- | A registry of the attested generation: the identity of the two-of-five export is booked by the register command, folded by the fold command, and its checkpoint
advanced by the advance command with the matched rotation, each through its entry point, and the transactions each made.
-}
attestedLeg :: String -> PParams ConwayEra -> IO [String]
attestedLeg label parameters = do
    attested <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- newAttestedWorld 1_000
    modifyIORef' (worldChain world) (\chain -> chain{chainParameters = parameters})
    marks <- newMarks world
    withSetup world $ \setup -> do
        rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        (registerOpener, _) <- openerOver noFaults world walletAddress
        out <-
            marked world marks "register" $
                withCurrentDirectory (setupDirectory setup) $
                    succeeds "register (attested)" (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgBlueprint = attested, rgKliExport = rotation})
        booking <- printed "booking-output" out
        let fold = (setupFold setup){rfBlueprint = attested}
        marked world marks "fold" (foldByCommand world (setupDirectory setup) fold folderAddress booking)
        chain <- readIORef (worldChain world)
        history <- accepted world
        let runtime = runtimeOf noFaults world
        session <- sessionOf runtime chain history
        let koios = KoiosOpened runtime (\act -> Right <$> act session)
            script _ use = use koios walletAddress
        _ <-
            marked world marks "advance" $
                withCurrentDirectory (setupDirectory setup) $
                    succeeds "advance" $
                        runRegistryAdvanceWith
                            (worldResolver world)
                            (scriptedFoldWriter script)
                            RegistryAdvanceSettings
                                { raProvider = rfProvider fold
                                , raBlueprint = attested
                                , raSigner = rfSigner fold
                                , raConfirmTimeout = rfConfirmTimeout fold
                                , raTrace = noTraceRequest
                                , raRegistry = rfRegistry fold
                                , raAid = "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
                                , raRotationExport = rotation
                                }
        transactions <- accepted world
        labelled marks (label <> "-attested") transactions

-- | Every command of the installed command line, under the protocol parameters given, and the transactions each made.
commandsUnder :: String -> PParams ConwayEra -> IO [String]
commandsUnder label parameters = do
    blueprintPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    -- the deployment, over a chain of its own
    deployLines <- withSystemTempDirectory "registry-command-dump" $ \directory -> do
        chainRef <- newIORef ((newChain walletOutputs){chainParameters = parameters})
        let opener _ use = use (chainRuntime noFaults chainRef, walletAddress)
        _ <- succeeds "deploy" (runRegistryDeployWith (scriptedDeployWriter opener) (settingsIn blueprintPath directory))
        chain <- readIORef chainRef
        pure (zipWith (line (label <> "-deploy:deploy")) [0 ..] (reverse (chainAccepted chain)))
    -- the registrations and the return, over a registry already deployed
    world <- newWorld 1_000
    modifyIORef' (worldChain world) (\chain -> chain{chainParameters = parameters})
    marks <- newMarks world
    commandLines <- withSetup world $ \setup -> do
        single <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
        multi <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr"
        (registerOpener, _) <- openerOver noFaults world walletAddress
        booked <- forM [single, multi, single] $ \export -> do
            out <-
                marked world marks "register" $
                    withCurrentDirectory (setupDirectory setup) $
                        succeeds "register" (runRegistryRegisterWith (worldResolver world) (scriptedWriter registerOpener) (setupRegister setup){rgKliExport = export})
            (,) <$> printed "booking-output" out <*> printed "deadline-ms" out
        -- the first two bookings are folded, each by the fold command
        forM_ (take 2 booked) $ \(requestRef, _) -> marked world marks "fold" (foldByCommand world (setupDirectory setup) (setupFold setup) folderAddress requestRef)
        -- the third request is returned once its deadline has passed
        (thirdRequest, thirdDeadline) <- case drop 2 booked of
            third : _ -> pure third
            [] -> fail "the third booking was not made"
        let slotMs = worldSlotMs world
        setTip world ((read thirdDeadline - originMs + slotMs - 1) `div` slotMs)
        (returnOpener, _) <- openerOver noFaults world folderAddress
        let fold = setupFold setup
        _ <-
            marked world marks "return" $
                succeeds "return" $
                    runRegistryReturnWith
                        (worldResolver world)
                        (scriptedWriter returnOpener)
                        RegistryReturnSettings
                            { rnBlueprint = rfBlueprint fold
                            , rnProvider = rfProvider fold
                            , rnSigner = rfSigner fold
                            , rnConfirmTimeout = rfConfirmTimeout fold
                            , rnTrace = noTraceRequest
                            , rnRegistry = rfRegistry fold
                            , rnRequest = T.pack thirdRequest
                            }
        transactions <- accepted world
        labelled marks (label <> "-commands") transactions
    advanceLines <- attestedLeg label parameters
    length deployLines `shouldSatisfy` (>= 7)
    length commandLines `shouldSatisfy` (> 8)
    length advanceLines `shouldSatisfy` (>= 3)
    pure (deployLines <> commandLines <> advanceLines)

spec :: Spec
spec = describe "#558 the transactions the installed registry commands make from fixed inputs" $
    it "are written down in order for comparison between two builds of a dependency, with the reference scripts free and charged" $ do
        free <- commandsUnder "free" pricedParameters
        charged <- commandsUnder "charged" chargedParameters
        -- a price on the reference scripts changes what a transaction pays: none pays less, and those that read one pay more
        let feeOf entry = case [read (drop 4 word) :: Integer | word <- words entry, take 4 word == "fee="] of
                value : _ -> value
                [] -> 0
            sectionOf = takeWhile (/= ':') . (!! 1) . words
            commandRows = zip (drop 7 (filter ((== "free-commands") . sectionOf) free)) (drop 7 (filter ((== "charged-commands") . sectionOf) charged))
        forM_ commandRows $ \(uncharged, paying) -> feeOf paying `shouldSatisfy` (>= feeOf uncharged)
        -- the three bookings and the return read scripts by reference; the premints carry theirs
        length [() | (uncharged, paying) <- commandRows, feeOf paying > feeOf uncharged] `shouldSatisfy` (>= 4)
        lookupEnv "KERI_COMMAND_DUMP" >>= \target ->
            mapM_ (\path -> writeFile path (unlines (free <> charged))) target
