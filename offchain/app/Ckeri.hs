module Main (main) where

import Cardano.KERI.CLI (Instructions, parseInstructionsFor, registryRefusalOutcome, runInstructions, runWalletMount, sharedReadArgs, versionRows)
import OptEnvConf (runSettingsParser)
import Paths_cardano_keri (version)
import System.Environment (getArgs, getEnvironment, withArgs)
import System.Exit (exitWith)
import System.IO (hPutStrLn, stderr)

{- | @ckeri wallet …@ is the wallet command tree of cardano-wallet-tools, run by the library before anything of ckeri reads the line. The five registry
commands (@ckeri registry deploy|register|advance|fold|return@) are read by Singular's reader through 'parseInstructionsFor', outside opt-env-conf; a refusal is printed as the reader prints it and ends
with status 2. The lines of checkpoint and status are read by opt-env-conf as they always were, after the shared wallet settings (the variables @CWT_*@, the wallet configuration file) have been added to them as flags.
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
    refuse errors = do
        let (status, printed) = registryRefusalOutcome errors
        mapM_ (hPutStrLn stderr) printed
        exitWith status
    run readArgs = do
        instructions <-
            withArgs readArgs $
                runSettingsParser
                    version
                    "Register and rotate KERI identities on Cardano, and read their checkpoints."
        runInstructions (instructions :: Instructions)
