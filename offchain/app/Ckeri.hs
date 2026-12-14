module Main (main) where

import Cardano.KERI.CLI (Instructions, parseInstructionsFor, registryRefusalOutcome, runInstructions, sharedReadArgs)
import OptEnvConf (runSettingsParser)
import Paths_cardano_keri (version)
import System.Environment (getArgs, withArgs)
import System.Exit (exitWith)
import System.IO (hPutStrLn, stderr)

{- | The five registry commands (@ckeri registry deploy|register|advance|fold|return@) are read by Singular's
reader through 'parseInstructionsFor', outside opt-env-conf; a refusal is printed as the reader prints it and ends
with status 2. The lines of checkpoint and status are read by opt-env-conf as they always were, after the settings of Singular's reader (the variables SINGULAR_*, the file singular.json) have been added to them as flags.
-}
main :: IO ()
main = do
    args <- getArgs
    case args of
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
