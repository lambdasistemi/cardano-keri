{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryLegacyRecordCommandSpec
Description : the commands over a registry deployed by this version go on to ask for the provider

A command names a registry by its state token and reads its deployment from the chain, so no command reads the files of a deployment: the earlier
examples that handed each command the genuine version 1 pair of files and expected it to refuse by name have no subject left, and are retired. What
they protected, the refusal of a registry of an earlier generation, by name and before anything is built or spent, is held by the derivation's own
examples (RegistryDerivationSpec), for each command's entry point. What stays here is the nominal case: each command over a registry deployed by this
version goes on to ask for the provider.
-}
module Cardano.KERI.Deployment.RegistryLegacyRecordCommandSpec (spec) where

import Cardano.KERI.Deployment.NodeSocketRuntime (RegistryOpener)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldOver)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterOver)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnOver)
import Cardano.KERI.Deployment.Registry.Provider (Openers (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.RegistryTestSupport (koiosStyle, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Control.Exception (SomeException, fromException, try)
import Control.Monad (forM_)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | What a command did: its exit, its two outputs and how many times it opened a provider.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    , ranOpened :: Int
    }

{- | Run a command with an opener that only counts, and refuses to give a provider: a command
that asks for one has got past the registry's resolution.
-}
counting :: (Openers -> IO ()) -> FilePath -> IO Ran
counting command work = do
    opened <- newIORef (0 :: Int)
    let opener :: RegistryOpener
        opener _ _ = modifyIORef' opened (+ 1) >> fail "the provider was opened"
        openers = (koiosStyle opener){openersKoiosFold = \_ _ -> modifyIORef' opened (+ 1) >> fail "the provider was opened"}
    ((outcome, out), err) <-
        capturing stderr (capturing stdout (withCurrentDirectory work (try @SomeException (command openers))))
    count <- readIORef opened
    pure Ran{ranCode = either exitOf (const ExitSuccess) outcome, ranOut = out, ranErr = err, ranOpened = count}
  where
    exitOf failure = fromMaybe (ExitFailure 1) (fromException failure)

requestOf :: Text
requestOf = T.replicate 32 "ab" <> "#0"

registerOver :: World -> FilePath -> IO Ran
registerOver world work = do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    counting
        ( \openers ->
            runRegistryRegisterOver (hPutStrLn stderr) (worldResolver world) openers $
                RegistryRegisterSettings
                    { rgProvider = testProvider 42
                    , rgBlueprint = blueprint
                    , rgSigner = SignerKeyFile testKeyFile
                    , rgConfirmTimeout = Nothing
                    , rgRegistry = worldToken world
                    , rgKliExport = export
                    , rgDeposit = Nothing
                    }
        )
        work

returnOver :: World -> FilePath -> IO Ran
returnOver world work = do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    counting
        ( \openers ->
            runRegistryReturnOver (hPutStrLn stderr) (worldResolver world) openers $
                RegistryReturnSettings
                    { rnProvider = testProvider 42
                    , rnBlueprint = blueprint
                    , rnSigner = SignerKeyFile testKeyFile
                    , rnConfirmTimeout = Nothing
                    , rnRegistry = worldToken world
                    , rnRequest = requestOf
                    }
        )
        work

foldOver :: World -> FilePath -> IO Ran
foldOver world work = do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    counting
        ( \openers ->
            runRegistryFoldOver (hPutStrLn stderr) (worldResolver world) openers $
                RegistryFoldSettings
                    { rfProvider = testProvider 42
                    , rfBlueprint = blueprint
                    , rfSigner = SignerKeyFile testKeyFile
                    , rfConfirmTimeout = Nothing
                    , rfRegistry = worldToken world
                    , rfPending = [requestOf]
                    }
        )
        work

spec :: Spec
spec = describe "#559 the commands over a registry deployed by this version" $
    forM_ commands $ \(operation, run) ->
        it (operation <> " proceeds over a registry deployed by this version: it asks for the provider") $ do
            world <- newWorld 1_000
            withSystemTempDirectory "registry-current" $ \scratch -> do
                let work = scratch </> "work"
                createDirectory work
                ran <- run world work
                if ranOpened ran == 1 then pure () else expectationFailure ("the provider was not asked for; the command said: " <> ranErr ran)
                ranErr ran `shouldSatisfy` (not . ("registry-predates-attestation" `isInfixOf`))
                ranErr ran `shouldSatisfy` (not . ("registry-unresolved" `isInfixOf`))
  where
    commands = [("register", registerOver), ("return", returnOver), ("fold", foldOver)]
