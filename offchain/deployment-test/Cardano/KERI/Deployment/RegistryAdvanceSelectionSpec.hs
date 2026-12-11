{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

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
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.Ledger.TxIn (TxIn)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Set qualified as Set
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))

import System.IO.Temp (withSystemTempDirectory)

import Cardano.KERI.Deployment.RegistryTestSupport (receiptField, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolverWith, worldToken)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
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
run :: Pairing -> IO (ExitCode, String, String, [TxIn])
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
        script _ use = use (KoiosOpened runtime (\_ -> fail "a session of the chain was acquired")) walletAddress
        settings =
            RegistryAdvanceSettings
                { raProvider = testProvider 42
                , raBlueprint = blueprint
                , raSigner = SignerKeyFile testKeyFile
                , raConfirmTimeout = Nothing
                , raTrace = noTraceRequest
                , raRegistry = worldToken world
                , raAid = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
                , raRotationExport = exportFile
                }
    (code, out, err) <- withCurrentDirectory work (runCaptured (runRegistryAdvanceWith (worldResolverWith (pairingRecord pairing) world) (scriptedFoldWriter script) settings))
    (,,,) code out err <$> readIORef asked

-- | A policy reference of the record with another script hash.
other :: ScriptReference -> ScriptReference
other reference = reference{scriptHash = BS.map (+ 1) (scriptHash reference)}

spec :: Spec
spec = describe "the registry advance command over a blueprint and a reference record" $ do
    it "goes on to the chain over the attested blueprint and the record of a registry deployed from it: the reference outputs are read, and the checkpoint that is not there is the refusal" $ do
        (code, out, _, asked) <- run (Pairing Attested AttestedBlueprint id)
        code `shouldBe` exitCodeOf ClientRefusal
        out `shouldSatisfy` ("no-live-checkpoint" `isInfixOf`)
        length asked `shouldSatisfy` (>= 7)
    describe "refuses by name, before any reference output is read" $ do
        let refusedWith reason pairing = do
                (code, out, _, asked) <- run pairing
                (code, maybe False (reason `isInfixOf`) (receiptField "reason" out), asked) `shouldBe` (exitCodeOf ClientRefusal, True, [])
        it "the attested blueprint beside a record whose fact policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordFactPolicy = other <$> recordFactPolicy r}))
        it "the attested blueprint beside a record whose change policy is another" $
            refusedWith "the record names other attestation policies than the blueprint derives" (Pairing Attested AttestedBlueprint (\r -> r{recordChangePolicy = other <$> recordChangePolicy r}))
