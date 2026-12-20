{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RulesPackageSpec
Description : @ckeri registry rules-package@: the package it writes, and that the examples are tied to the overlay (#897)

The package is judged by the checker the wallet's rule library comes with: @cq-rdf rules check@ loads it and runs every rule on every example, a violating one
having to be reported and a satisfying one passed. Nothing here re-implements that judgement.

Three things are shown:

* the package of the fixture deployment is the committed one (@rules-package/@ at the root of the repository), byte for byte, so the committed package is
  the writer's output and not a second copy that can drift;
* a package written for any deployment and payer, by the writer over other values and by the command over a registry, passes its own examples check;
* the examples are tied to the overlay: the examples of another deployment put into a package are refused, so a pass is not a property of the examples
  alone.
-}
module Cardano.KERI.Deployment.RulesPackageSpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome, runInstructionsWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, hex)
import Cardano.KERI.Deployment.Registry.Command.Overlay (OverlayScripts (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (PackageInputs (..), packageFiles, ruleFileNames, writePackage)
import Cardano.KERI.Deployment.RegistryBookingChain (newAttestedWorld)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, worldResolver, worldToken)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.BaseTypes (Network (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.List (isInfixOf, isPrefixOf, isSuffixOf)
import Data.Maybe (fromMaybe)
import Data.Text qualified as T
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.LedgerProvider (Asset)
import System.Directory (doesDirectoryExist, doesPathExist, listDirectory, removePathForcibly)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readProcessWithExitCode)
import Test.Hspec

-- | The fixture deployment's values: scripts made of one byte each, a payer at an enterprise address, an attestation of 32 bytes.
fixtureInputs :: [(FilePath, ByteString)] -> PackageInputs
fixtureInputs rules =
    PackageInputs
        { piScripts = OverlayScripts (BS.replicate 28 0x01) (BS.replicate 28 0x02) (BS.replicate 28 0x03) (BS.replicate 28 0x04)
        , piPolicyProgram = Nothing
        , piBurnAttestation = Just (BS.replicate 32 0x5a)
        , piPayer = payerAt 0x10 StakeRefNull
        , piRules = rules
        }

-- | Another deployment and another payer, with a base address.
otherInputs :: [(FilePath, ByteString)] -> PackageInputs
otherInputs rules =
    PackageInputs
        { piScripts = OverlayScripts (BS.replicate 28 0x21) (BS.replicate 28 0x22) (BS.replicate 28 0x23) (BS.replicate 28 0x24)
        , piPolicyProgram = Nothing
        , piBurnAttestation = Just (BS.replicate 32 0x6b)
        , piPayer = payerAt 0x30 (StakeRefBase (KeyHashObj (keyHashOf 0x31)))
        , piRules = rules
        }

keyHashOf :: Int -> KeyHash r
keyHashOf byte = KeyHash (fromMaybe (error "28 bytes form a key hash") (hashFromBytes (BS.replicate 28 (fromIntegral byte))))

payerAt :: Int -> StakeReference -> Addr
payerAt byte = Addr Testnet (KeyHashObj (keyHashOf byte))

-- | The address a payer is given as on a command line.
payerEnterprise :: String
payerEnterprise = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"

-- | The name of a freshness attestation, as a signer gives it: thirty-two bytes.
chosen :: String
chosen = concat (replicate 32 "5a")

-- | The shipped rule files, read from the folder the runner names.
shippedRules :: IO [(FilePath, ByteString)]
shippedRules = do
    folder <- getEnv "KERI_SIGNER_RULES"
    traverse (\name -> (,) name <$> BS.readFile (folder </> name)) ruleFileNames

-- | @cq-rdf rules check@ over a package: the exit and what it said.
checkPackage :: FilePath -> IO (ExitCode, String)
checkPackage directory = do
    (code, out, err) <- readProcessWithExitCode "cq-rdf" ["rules", "check", directory] ""
    pure (code, out <> err)

-- | Write a package's files into a new directory.
written :: FilePath -> [(FilePath, ByteString)] -> IO ()
written directory files = writePackage directory files >>= either (fail . show) pure

filesOf :: PackageInputs -> IO [(FilePath, ByteString)]
filesOf inputs = either (fail . T.unpack) pure (packageFiles inputs)

-- | Whether a path is one of the examples' transactions, and not the note beside them.
isExample :: (FilePath, a) -> Bool
isExample (path, _) = "examples/" `isPrefixOf` path && ".hex" `isSuffixOf` path

tokenText :: Asset -> String
tokenText (PolicyID (ScriptHash policy), AssetName name) = hex (hashToBytes policy) <> "." <> hex (SBS.fromShort name)

-- | The line a signer types.
packageLine :: FilePath -> Asset -> [String]
packageLine blueprint token =
    ["registry", "rules-package", "--blueprint", blueprint, "--state-token", tokenText token, "--koios-url", "http://koios.invalid", "--network-magic", "42"]

{- | Read the line with the program's reader and run it with the program's dispatcher, over the resolver given and no provider: the exit, what was printed
and what was printed as an error.
-}
runLine :: RegistryResolver -> [String] -> IO (ExitCode, String, String)
runLine resolver args =
    parseInstructionsFor args >>= \case
        Left errors -> let (code, said) = registryRefusalOutcome errors in pure (code, "", unlines said)
        Right instructions -> runCaptured (runInstructionsWith unreached resolver instructions)
  where
    unreached _ _ = fail "the package command reached the provider it has no use for"

spec :: Spec
spec = describe "#897 the rule set package ckeri writes" $ do
    it "is, for the fixture deployment, the committed package byte for byte" $ do
        rules <- shippedRules
        files <- filesOf (fixtureInputs rules)
        committed <- getEnv "KERI_RULES_PACKAGE"
        regenerate <- lookupEnv "KERI_RULES_PACKAGE_REGENERATE"
        case regenerate of
            Just _ -> removePathForcibly committed >> written committed files
            Nothing -> do
                forM_ files $ \(path, contents) -> do
                    onDisk <- BS.readFile (committed </> path)
                    (path, onDisk) `shouldBe` (path, contents)
                listFiles committed >>= (`shouldMatchList` map fst files)
    it "passes the examples check of the checker the wallet's rule library comes with, for two deployments and payers" $ do
        rules <- shippedRules
        forM_ ([("fixture", fixtureInputs rules), ("other", otherInputs rules)] :: [(String, PackageInputs)]) $ \(label, inputs) ->
            withSystemTempDirectory "rules-package" $ \work -> do
                files <- filesOf inputs
                let package = work </> "package"
                written package files
                (code, said) <- checkPackage package
                (label, code, said) `shouldSatisfy` \(_, c, _) -> c == ExitSuccess
    it "is refused when the examples of another deployment are put into it" $ do
        rules <- shippedRules
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs rules)
            others <- filesOf (otherInputs rules)
            let swapped = filter (not . isExample) mine <> filter isExample others
                package = work </> "package"
            map fst (filter isExample mine) `shouldMatchList` map fst (filter isExample others)
            filter isExample mine `shouldNotBe` filter isExample others
            written package swapped
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldSatisfy` (not . null)
    it "is refused when the violating example of a rule is replaced by its satisfying one" $ do
        rules <- shippedRules
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs rules)
            let honest = lookup "examples/nothing-but-payments/honest.hex" mine
                violating = "examples/nothing-but-payments/stranger-output.hex"
                replaced = [(path, if path == violating then fromMaybe BS.empty honest else contents) | (path, contents) <- mine]
                package = work </> "package"
            honest `shouldSatisfy` (/= lookup violating mine)
            written package replaced
            (code, _) <- checkPackage package
            code `shouldNotBe` ExitSuccess
    it "carries no burn rule and no burn example when no attestation is chosen, and still passes its examples check" $ do
        rules <- shippedRules
        files <- filesOf (fixtureInputs rules){piBurnAttestation = Nothing}
        map fst files `shouldSatisfy` (not . any (isInfixOf "attestation-burn"))
        withSystemTempDirectory "rules-package" $ \work -> do
            let package = work </> "package"
            written package files
            (code, said) <- checkPackage package
            (code, said) `shouldSatisfy` ((== ExitSuccess) . fst)
    it "refuses a payer that is not at a payment key, and a rule that is missing" $ do
        rules <- shippedRules
        let scriptPayer = Addr Testnet (ScriptHashObj (ScriptHash (fromMaybe (error "28 bytes form a hash") (hashFromBytes (BS.replicate 28 0x07))))) StakeRefNull
        packageFiles (fixtureInputs rules){piPayer = scriptPayer} `shouldSatisfy` either (isInfixOfText "payment key") (const False)
        packageFiles (fixtureInputs (drop 1 rules)) `shouldSatisfy` either (isInfixOfText "is missing") (const False)
    describe "the command, run whole over a registry the mock chain deployed" $ do
        it "writes a package that passes its own examples check, and writes it nowhere else" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            rulesFolder <- getEnv "KERI_SIGNER_RULES"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                let package = work </> "package"
                (code, _, err) <-
                    runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--payer", payerEnterprise, "--burn-attestation", chosen, "--rules", rulesFolder, "--package-out", package])
                (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
                (checkCode, said) <- checkPackage package
                (checkCode, said) `shouldSatisfy` ((== ExitSuccess) . fst)
                listDirectory work `shouldReturn` ["package"]
                doesDirectoryExist (package </> "examples") `shouldReturn` True
        it "refuses a path that is already there, before the registry is resolved, and leaves it as it was" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            rulesFolder <- getEnv "KERI_SIGNER_RULES"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                let package = work </> "package"
                writeFile package "someone else's file"
                (code, out, _) <-
                    runLine (trapResolver "the registry was resolved for a path that cannot be written") (packageLine blueprint (worldToken world) <> ["--payer", payerEnterprise, "--rules", rulesFolder, "--package-out", package])
                code `shouldBe` exitCodeOf ClientRefusal
                receiptField "reason" out `shouldSatisfy` maybe False (("package-exists: " <> package) `isInfixOf`)
                readFile package `shouldReturn` "someone else's file"
        it "refuses a line with no payer when it is read, with nothing resolved and nothing written" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            rulesFolder <- getEnv "KERI_SIGNER_RULES"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                (code, _, err) <-
                    runLine (trapResolver "the registry was resolved for a line that names no payer") (packageLine blueprint (worldToken world) <> ["--rules", rulesFolder, "--package-out", work </> "package"])
                code `shouldBe` ExitFailure 2
                err `shouldContain` "--payer"
                listDirectory work `shouldReturn` []
        it "refuses a rules folder that lacks a rule, with nothing written" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                (code, out, _) <-
                    runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--payer", payerEnterprise, "--rules", work, "--package-out", work </> "package"])
                code `shouldBe` exitCodeOf ClientRefusal
                receiptField "reason" out `shouldSatisfy` maybe False ("rules-missing" `isInfixOf`)
                doesPathExist (work </> "package") `shouldReturn` False
  where
    isInfixOfText needle text = T.pack needle `T.isInfixOf` text

-- | The files under a directory, by path relative to it.
listFiles :: FilePath -> IO [FilePath]
listFiles root = go ""
  where
    go relative = do
        names <- listDirectory (root </> relative)
        concat <$> traverse (visit relative) names
    visit relative name = do
        let path = if null relative then name else relative </> name
        isDirectory <- doesDirectoryExist (root </> path)
        if isDirectory then go path else pure [path]
