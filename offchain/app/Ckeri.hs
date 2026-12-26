{-# LANGUAGE LambdaCase #-}

module Main (main) where

import Cardano.KERI.CLI (Instructions, parseInstructionsFor, readByOptEnvConf, registryRefusalOutcome, runInstructions, runWalletMount, sharedReadArgs, versionRows)
import OptEnvConf (runSettingsParser)
import Paths_cardano_keri (version)
import System.Environment (getArgs, getEnvironment, withArgs)
import System.Exit (exitFailure, exitWith)
import System.IO (hPutStrLn, stderr, stdout)

{- | @ckeri wallet …@ is the wallet command tree of cardano-wallet-tools, run by the library before anything of ckeri reads the line. The five registry
commands (@ckeri registry deploy|register|advance|fold|return@) are read by Singular's reader through 'parseInstructionsFor', outside opt-env-conf; a refusal is printed as the reader prints it and ends
with status 2. The lines of checkpoint and status are read by opt-env-conf, after the shared wallet settings (the variables @CWT_*@, the wallet configuration file) have been added to them as flags; where
the library would repeat words of a refused line, ckeri says the refusal ('readByOptEnvConf') and ends with the library's status 1.
-}
main :: IO ()
main = do
    args <- getArgs
    case args of
        ["--version"] -> mapM_ putStrLn (versionRows version)
        "wallet" : _ -> getEnvironment >>= \environment -> runWalletMount environment args >>= exitWith
        group : _ | group `elem` ["registry", "attestation"] -> parseInstructionsFor args >>= either refuse runInstructions
        _ -> do
            shared <- sharedReadArgs args
            either refuse run shared
  where
    -- opt-env-conf renders the overview and the pages of checkpoint and status: each opens with the line the registry pages open with, on the
    -- stream the page goes to. It is decided on the arguments opt-env-conf is given, so a refused setting prints no heading over no page
    openPage args
        | any (`elem` ["--help", "-h"]) args = heading stdout
        | null args = heading stderr
        | otherwise = pure ()
    heading stream = mapM_ (hPutStrLn stream) (take 1 (versionRows version) <> [""])
    refuse errors = do
        let (status, printed) = registryRefusalOutcome errors
        mapM_ (hPutStrLn stderr) printed
        exitWith status
    run readArgs = do
        openPage readArgs
        readByOptEnvConf readArgs >>= \case
            Left (_, Just refusal) -> hPutStrLn stderr refusal >> exitFailure
            _ -> do
                instructions <-
                    withArgs readArgs $
                        runSettingsParser
                            version
                            "Register and rotate KERI identities on Cardano, and read their checkpoints."
                runInstructions (instructions :: Instructions)
