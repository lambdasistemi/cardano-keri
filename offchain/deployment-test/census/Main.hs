{- |
Module      : Main
Description : The source census of version remnants, and the register's identity

Two commands that read the live blueprint fixture the deployment suite also loads, and are not tests:

A first argument of exactly @scan@ or @self-test@ runs the S254-R derived deployment control. The arity truth it
reports comes from the compiled artifact, not from any source text.

@KERI_REGISTER_IDENTITY@ makes the program emit the corrected register's deployment identity. The M8 register
recipe needs that identity to come from the production derivation itself, so reading it here keeps the announced
identity and the derived one the same value rather than two that must be kept in step. This mirrors the Lean
evidence binary's own @MIGRATION_EVIDENCE@ entry point.
-}
module Main (main) where

import Cardano.KERI.Deployment.ScriptCensus (derivedControlMain, emitRegisterIdentity)
import System.Environment (getArgs, lookupEnv)

main :: IO ()
main = do
    args <- getArgs
    case args of
        (command : _)
            | command == "scan" || command == "self-test" ->
                derivedControlMain args
        _ -> do
            identityMode <- lookupEnv "KERI_REGISTER_IDENTITY"
            case identityMode of
                Just _ -> emitRegisterIdentity
                Nothing -> derivedControlMain args
