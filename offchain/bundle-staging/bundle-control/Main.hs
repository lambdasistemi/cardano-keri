{-# LANGUAGE LambdaCase #-}

{- |
Module      : Main
Description : Violate one thing of an unsigned bundle, for the journeys that show @singular bundle-check@ can refuse.

@ckeri-bundle-control --list@ prints the names of the controls. @ckeri-bundle-control NAME BUNDLE OUT@ writes to OUT a copy of the bundle BUNDLE with the
control NAME applied to the first transaction it can violate, and prints one JSON line naming the control, the check of @singular bundle-check@ that must
refuse it and the position of the violated transaction (counted from 1). It reads no chain, opens no key and sends nothing; it exits 0 when the copy is
written and 2 when the arguments, the bundle or the control cannot be used.
-}
module Main (main) where

import Cardano.KERI.Deployment.BundleControl (Control (..), applicablePosition, applyControl, controls)
import Cardano.Wallet.Tools.Ledger.Bundle (decodeBundle, encodeBundle, renderBundleRefusal)
import Data.Aeson (object, (.=))
import Data.Aeson qualified as Aeson
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as LBS
import Data.List (find)
import Data.Text qualified as Text
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitSuccess, exitWith)
import System.IO (hPutStrLn, stderr)

main :: IO ()
main =
    getArgs >>= \case
        ["--list"] -> mapM_ (putStrLn . Text.unpack . controlName) controls >> exitSuccess
        [name, bundlePath, outPath] -> do
            control <- maybe (die' ("no control named " <> name)) pure (find ((== Text.pack name) . controlName) controls)
            bundle <- BS.readFile bundlePath >>= either (die' . ("the file is not a bundle: " <>) . renderBundleRefusal) pure . decodeBundle
            position <- either die' pure (applicablePosition control bundle)
            violated <- either die' pure (applyControl control position bundle)
            BS.writeFile outPath (encodeBundle violated)
            LBS.putStr (Aeson.encode (object ["control" .= controlName control, "must-fail" .= controlFails control, "position" .= position]))
            putStrLn ""
        _ -> die' "usage: ckeri-bundle-control --list | NAME BUNDLE OUT"

die' :: String -> IO a
die' message = hPutStrLn stderr message >> exitWith (ExitFailure 2)
