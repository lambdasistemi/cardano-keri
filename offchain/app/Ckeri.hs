module Main (main) where

import Cardano.KERI.CLI (Instructions, parseInstructionsFor, registryRefusalOutcome, runInstructions)
import OptEnvConf (runSettingsParser)
import Paths_cardano_keri (version)
import System.Environment (getArgs)
import System.Exit (exitWith)
import System.IO (hPutStrLn, stderr)

{- | The five registry commands (@ckeri registry deploy|register|advance|fold|return@) are read by Singular's
reader through 'parseInstructionsFor', outside opt-env-conf; a refusal is printed as the reader prints it and ends
with status 2. Every other command line is read by opt-env-conf as it always was.
-}
main :: IO ()
main = do
    args <- getArgs
    case args of
        "registry" : _ -> parseInstructionsFor args >>= either refuse runInstructions
        _ -> do
            instructions <-
                runSettingsParser
                    version
                    "Publish and verify cardano-keri releases"
            runInstructions (instructions :: Instructions)
  where
    refuse errors = do
        let (status, printed) = registryRefusalOutcome errors
        mapM_ (hPutStrLn stderr) printed
        exitWith status
