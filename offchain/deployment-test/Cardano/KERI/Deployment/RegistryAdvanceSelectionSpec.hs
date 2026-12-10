{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceSelectionSpec
Description : the registry advance command over the blueprint it is given and the reference record it is given

The supported path of the advance command is the attested one: the blueprint of the attested generation, given with
@--blueprint@ (the packaged @ckeri@ exports it as @CKERI_ATTESTED_BLUEPRINT@), and the reference record of a registry
deployed from it. The command is run whole through its entry point over each pairing of a blueprint and a record, and
what it does is observed: it goes on to the chain only for the matching pair, and for every other pairing (the
packaged default blueprint, which is of the deployed generation, beside an attested record; an attested blueprint
beside a record of the deployed generation; an attested blueprint beside a record that names other policies, or one
policy only) it refuses by name before any reference output is read.
-}
module Cardano.KERI.Deployment.RegistryAdvanceSelectionSpec (spec) where

import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosOpened (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceOver)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Provider (Openers (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (keyAddressText, keyEnvelope, runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.Ledger.TxIn (TxIn)
import Control.Exception (Exception, IOException, bracket, catch, throwIO, try)
import Control.Monad (forM_, when)
import Data.Aeson (encode)
import Data.Bits ((.&.))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Either (fromLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, nub, sort)
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Foreign.C.Types (CSize)
import Foreign.Ptr (Ptr, castPtr, plusPtr)
import System.Directory (createDirectory, createFileLink, getSymbolicLinkTarget, listDirectory, withCurrentDirectory)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Error (isAlreadyExistsError)
import System.Posix.Directory qualified as Posix
import System.Posix.IO (OpenFileFlags (..), OpenMode (..), closeFd, defaultFileFlags, fdWriteBuf, openFd)
import System.Posix.Types (Fd)

import System.IO.Temp (withSystemTempDirectory)

import Cardano.KERI.Deployment.RegistryTestSupport (testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (recordedAnswers, releaseWorld, worldResolverWith, worldToken)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.Registry.StateToken (renderStateToken)
import System.Posix.Files (fileMode, getSymbolicLinkStatus, setFdMode)
import Test.Hspec

-- | The registry the command is run over, and the blueprint it is given.
data Pairing = Pairing
    { pairingRegistry :: Registry
    , pairingBlueprint :: Blueprint'
    , pairingRecord :: ReferenceRecord -> ReferenceRecord
    }

data Registry = Attested

data Blueprint' = AttestedBlueprint

-- | What the command exited with, what it printed as an error, and the reference outputs it asked the chain for.
run :: Pairing -> IO (ExitCode, String, [TxIn])
run pairing = withSystemTempDirectory "advance-selection" $ \scratch -> do
    attestedPath <- getEnv "KERI_ATTESTED_BLUEPRINT"
    world <- case pairingRegistry pairing of
        Attested -> newAttestedWorld 1_000
    let work = scratch </> "work"
        exportFile = scratch </> "rotation.cesr"
        blueprint = case pairingBlueprint pairing of
            AttestedBlueprint -> attestedPath
    createDirectory work
    BS.writeFile exportFile "the export is read only after the deployment is loaded"
    asked <- newIORef []
    let base = runtimeOf noFaults world
        runtime = base{rtOutputs = \refs -> modifyIORef' asked (<> Set.toList refs) >> rtOutputs base refs}
        openers =
            Openers
                { openersNode = \_ _ -> fail "the node was reached"
                , openersKoios = \_ _ -> fail "the Koios opener was reached"
                , openersKoiosFold = \_ use -> use (KoiosOpened runtime (\_ -> pure ()) (\_ -> fail "a transaction was read") (\_ -> fail "a session of the chain was acquired")) walletAddress
                }
        settings =
            RegistryAdvanceSettings
                { raProvider = testProvider 42
                , raBlueprint = blueprint
                , raSigner = SignerKeyFile testKeyFile
                , raConfirmTimeout = Nothing
                , raRegistry = worldToken world
                , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                , raRotationExport = exportFile
                }
    (code, _, err) <- withCurrentDirectory work (runCaptured (runRegistryAdvanceOver (hPutStrLn stderr) (worldResolverWith (pairingRecord pairing) world) openers settings))
    (,,) code err <$> readIORef asked

-- | A policy reference of the record with another script hash.
other :: ScriptReference -> ScriptReference
other reference = reference{scriptHash = BS.map (+ 1) (scriptHash reference)}

spec :: Spec
spec = describe "the registry advance command over a blueprint and a reference record" $ do
    it "goes on to the chain over the attested blueprint and the record of a registry deployed from it: the reference outputs are read, and the checkpoint that is not there is the refusal" $ do
        (code, err, asked) <- run (Pairing Attested AttestedBlueprint id)
        code `shouldBe` ExitFailure 1
        err `shouldSatisfy` ("no-live-checkpoint" `isInfixOf`)
        length asked `shouldSatisfy` (>= 7)
    describe "refuses by name, before any reference output is read" $ do
        let refusedWith reason pairing = do
                (code, err, asked) <- run pairing
                (code, reason `isInfixOf` err, asked) `shouldBe` (ExitFailure 1, True, [])
        it "the attested blueprint beside a record whose fact policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordFactPolicy = other <$> recordFactPolicy r}))
        it "the attested blueprint beside a record whose change policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordChangePolicy = other <$> recordChangePolicy r}))
