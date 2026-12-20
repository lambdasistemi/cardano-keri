{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RulesPackageSpec
Description : @ckeri registry rules-package@: the package it writes, and that the examples are tied to the overlay (#897)

The package is judged by the checker the wallet's rule library comes with: @cq-rdf rules check@ loads it and runs every rule on every example, a violating one
having to be reported and a satisfying one passed. Nothing here re-implements that judgement.

Four things are shown:

* the two packages of the fixture deployment, the one for a burn and the one for every other step, are the committed ones (@rules-packages/@ at the root of
  the repository), byte for byte, so a committed package is the writer's output and not a second copy that can drift;
* a package written for any deployment and payer, by the writer over other values and by the command over a registry, passes its own examples check;
* the examples are tied to the overlay: the examples of another deployment put into a package are refused, so a pass is not a property of the examples
  alone;
* each example exercises what its rule judges: the satisfying example of the rule on carried scripts carries a script of the deployment, and the output of the
  violating example of the payment rule is at an address other than the payer's, whichever payer the command is given.
-}
module Cardano.KERI.Deployment.RulesPackageSpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome, runInstructionsWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, hex)
import Cardano.KERI.Deployment.Registry.Command.Overlay (OverlayScripts (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (PackageInputs (..), packageFiles, ruleFileNames, writePackage)
import Cardano.KERI.Deployment.Registry.Transaction.Types (scriptOfProgram)
import Cardano.KERI.Deployment.RegistryBookingChain (newAttestedWorld)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, worldResolver, worldToken)
import Cardano.KERI.Deployment.Script (extractCompiledCode, loadBlueprint)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.BaseTypes (Network (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Short qualified as SBS
import Data.List (isInfixOf, isPrefixOf, isSuffixOf)
import Data.Maybe (fromMaybe)
import Data.Text qualified as T
import Data.Tuple (swap)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.LedgerProvider (Asset)
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, doesPathExist, listDirectory, removePathForcibly)
import System.Environment (getEnv, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readProcessWithExitCode)
import Test.Hspec

-- | The programs of two scripts of the release: the attestation policy of the fixture deployment, and another script it published. The other deployment has them the other way round.
programs :: IO (SBS.ShortByteString, SBS.ShortByteString)
programs = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
    let program prefix = maybe (fail ("no validator " <> T.unpack prefix <> " in the blueprint")) pure (extractCompiledCode prefix blueprint)
    (,) <$> program "advance_attestation." <*> program "booking_attestation."

-- | The hash of a program as the script of a deployment: what the overlay names as the attestation policy.
policyHashBytes :: SBS.ShortByteString -> ByteString
policyHashBytes program = case hashScript @ConwayEra (scriptOfProgram program) of ScriptHash hash -> hashToBytes hash

-- | The scripts of a deployment: three made of one byte each, the attestation policy (the hash of the program the examples carry), and another script the deployment published (the hash of a second program the examples carry).
scriptsOf :: Int -> SBS.ShortByteString -> SBS.ShortByteString -> OverlayScripts
scriptsOf byte program published =
    OverlayScripts (BS.replicate 28 (fromIntegral byte)) (BS.replicate 28 (fromIntegral byte + 1)) (BS.replicate 28 (fromIntegral byte + 2)) (policyHashBytes program) [("ckeri.hash-proof-policy", policyHashBytes published)]

-- | The fixture deployment: a payer at an enterprise address, an attestation of 32 bytes.
fixtureInputs :: (SBS.ShortByteString, SBS.ShortByteString) -> [(FilePath, ByteString)] -> PackageInputs
fixtureInputs (program, published) rules =
    PackageInputs
        { piScripts = scriptsOf 0x01 program published
        , piPolicyProgram = program
        , piPublishedPrograms = [published]
        , piBurnAttestation = Just (BS.replicate 32 0x5a)
        , piPayer = payerAt 0x10 StakeRefNull
        , piRules = rules
        }

-- | Another deployment and another payer, with a base address.
otherInputs :: (SBS.ShortByteString, SBS.ShortByteString) -> [(FilePath, ByteString)] -> PackageInputs
otherInputs (program, published) rules =
    PackageInputs
        { piScripts = scriptsOf 0x21 program published
        , piPolicyProgram = program
        , piPublishedPrograms = [published]
        , piBurnAttestation = Just (BS.replicate 32 0x6b)
        , piPayer = payerAt 0x30 (StakeRefBase (KeyHashObj (keyHashOf 0x31)))
        , piRules = rules
        }

-- | The fixture deployment for a payer whose key is the one a fixed stranger once was: every byte 0xaa.
payerOfTheOldStranger :: (SBS.ShortByteString, SBS.ShortByteString) -> [(FilePath, ByteString)] -> PackageInputs
payerOfTheOldStranger programs' rules = (fixtureInputs programs' rules){piPayer = payerAt 0xaa StakeRefNull}

-- | The same package for a step that is not a burn: no attestation is named, so no burn rule is in it.
withoutBurn :: PackageInputs -> PackageInputs
withoutBurn inputs = inputs{piBurnAttestation = Nothing}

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

-- | The paragraphs of a text: what lies between blank lines.
paragraphs :: ByteString -> [ByteString]
paragraphs = go
  where
    go text = case BS.breakSubstring "\n\n" text of
        (leading, rest)
            | BS.null rest -> [leading]
            | otherwise -> leading : go (BS.drop 2 rest)

-- | Whether a path is one of the examples' transactions, and not the note beside them.
isExample :: (FilePath, a) -> Bool
isExample (path, _) = "examples/" `isPrefixOf` path && ".hex" `isSuffixOf` path

-- | Whether the transaction of an example, in hexadecimal, holds the bytes of a program, in hexadecimal.
carries :: SBS.ShortByteString -> ByteString -> Bool
carries program transaction = BC.pack (hex (SBS.fromShort program)) `BS.isInfixOf` transaction

-- | The transaction of the example of a rule, by its name.
exampleOf :: FilePath -> FilePath -> [(FilePath, ByteString)] -> Maybe ByteString
exampleOf rule name = lookup ("examples" </> rule </> name <> ".hex")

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
    it "is, for the fixture deployment, the two committed packages byte for byte: one for a burn, one for every other step" $ do
        rules <- shippedRules
        pair <- programs
        committed <- getEnv "KERI_RULES_PACKAGES"
        regenerate <- lookupEnv "KERI_RULES_PACKAGES_REGENERATE"
        let packages = [("burn-step", fixtureInputs pair rules), ("other-steps", withoutBurn (fixtureInputs pair rules))]
        case regenerate of
            Just _ -> do
                removePathForcibly committed
                createDirectoryIfMissing True committed
                forM_ packages $ \(name, inputs) -> filesOf inputs >>= written (committed </> name)
            Nothing -> do
                listDirectory committed >>= (`shouldMatchList` map fst packages)
                forM_ packages $ \(name, inputs) -> do
                    files <- filesOf inputs
                    forM_ files $ \(path, contents) -> do
                        onDisk <- BS.readFile (committed </> name </> path)
                        (name, path, onDisk) `shouldBe` (name, path, contents)
                    listFiles (committed </> name) >>= (`shouldMatchList` map fst files)
    it "passes the examples check of the checker the wallet's rule library comes with, for deployments and payers, with and without a burn" $ do
        rules <- shippedRules
        pair <- programs
        let deployments = [("fixture", fixtureInputs pair rules), ("other", otherInputs (swap pair) rules), ("payer of the old stranger", payerOfTheOldStranger pair rules)]
        forM_ ([(label, inputs) | (label, base) <- deployments, inputs <- [base, withoutBurn base]] :: [(String, PackageInputs)]) $ \(label, inputs) ->
            withSystemTempDirectory "rules-package" $ \work -> do
                files <- filesOf inputs
                let package = work </> "package"
                written package files
                (code, said) <- checkPackage package
                (label, code, said) `shouldSatisfy` \(_, c, _) -> c == ExitSuccess
    it "is refused when the examples of another deployment are put into it" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            others <- filesOf (otherInputs (swap pair) rules)
            let swapped = filter (not . isExample) mine <> filter isExample others
                package = work </> "package"
            map fst (filter isExample mine) `shouldMatchList` map fst (filter isExample others)
            filter isExample mine `shouldNotBe` filter isExample others
            written package swapped
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldSatisfy` (not . null)
    it "is refused when a violating example of a rule is replaced by the satisfying one of its own rule" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            forM_ [("nothing-but-payments", "stranger-output"), ("nothing-but-payments", "foreign-script-output"), ("nothing-but-payments", "output-at-a-published-policy"), ("nothing-but-payments", "burn-with-change-at-a-published-policy"), ("no-foreign-script-carried", "foreign-reference-script"), ("no-foreign-script-carried", "foreign-script-in-the-witness-set"), ("attestation-burn-only-chosen", "burn-of-another-asset")] $ \(rule, violating) -> do
                let honest = exampleOf rule "honest" mine
                    replaced = [(path, if path == "examples" </> rule </> violating <> ".hex" then fromMaybe BS.empty honest else contents) | (path, contents) <- mine]
                    package = work </> (rule <> "-" <> violating)
                honest `shouldSatisfy` (/= exampleOf rule violating mine)
                written package replaced
                (code, _) <- checkPackage package
                (rule, violating, code) `shouldSatisfy` (\(_, _, c) -> c /= ExitSuccess)
    it "has examples that exercise what their rule judges" $ do
        rules <- shippedRules
        pair@(program, published) <- programs
        mine <- filesOf (fixtureInputs pair rules)
        let get rule name = fromMaybe BS.empty (exampleOf rule name mine)
            carriedHonest = get "no-foreign-script-carried" "honest"
        -- the satisfying example of the rule on carried scripts carries a script of the deployment, and so does each violating copy of it
        carriedHonest `shouldSatisfy` carries program
        get "no-foreign-script-carried" "foreign-script-in-the-witness-set" `shouldSatisfy` carries program
        get "no-foreign-script-carried" "foreign-reference-script" `shouldSatisfy` carries program
        -- and the other script the deployment published, in the same three
        carriedHonest `shouldSatisfy` carries published
        get "no-foreign-script-carried" "foreign-script-in-the-witness-set" `shouldSatisfy` carries published
        get "no-foreign-script-carried" "foreign-reference-script" `shouldSatisfy` carries published
        -- it is not the satisfying example of the payment rule, which carries nothing
        carriedHonest `shouldNotBe` get "nothing-but-payments" "honest"
        get "nothing-but-payments" "honest" `shouldNotSatisfy` carries program
        get "nothing-but-payments" "honest" `shouldNotSatisfy` carries published
        -- an output at a policy the deployment published is a violating example of the payment rule, on a plain transaction and on a correct burn; each differs from the honest one
        forM_ ["output-at-a-published-policy", "burn-with-change-at-a-published-policy"] $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            get "nothing-but-payments" name `shouldNotBe` get "nothing-but-payments" "honest"
        -- each violating copy differs from the satisfying one: the foreign script is the one alteration
        get "no-foreign-script-carried" "foreign-script-in-the-witness-set" `shouldNotBe` carriedHonest
        get "no-foreign-script-carried" "foreign-reference-script" `shouldNotBe` carriedHonest
    it "refuses a payer that is not at a payment key, a rule that is missing, and a program that is not the attestation policy" $ do
        rules <- shippedRules
        pair@(program, published) <- programs
        let scriptPayer = Addr Testnet (ScriptHashObj (ScriptHash (fromMaybe (error "28 bytes form a hash") (hashFromBytes (BS.replicate 28 0x07))))) StakeRefNull
        packageFiles (fixtureInputs pair rules){piPayer = scriptPayer} `shouldSatisfy` either (isInfixOfText "payment key") (const False)
        packageFiles (fixtureInputs pair (drop 1 rules)) `shouldSatisfy` either (isInfixOfText "is missing") (const False)
        packageFiles (fixtureInputs pair rules){piScripts = (scriptsOf 0x01 program published){osAttestationPolicy = BS.replicate 28 0x04}}
            `shouldSatisfy` either (isInfixOfText "does not hash") (const False)
        -- a published script that is carried and that the overlay does not name is refused, so a script is never carried that the overlay leaves out
        packageFiles (fixtureInputs pair rules){piScripts = (scriptsOf 0x01 program published){osPublished = []}}
            `shouldSatisfy` either (isInfixOfText "does not name") (const False)
    it "is refused by the checker when the overlay leaves out a script of the deployment that the honest example carries" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            let overlayPath = "overlay/ckeri.overlay.ttl"
                entityNamed text entity = text `BS.isInfixOf` entity
                kept entity = not (entityNamed "hash_proof_policy" entity || entityNamed "hash-proof-policy" entity)
                without = [(path, if path == overlayPath then BS.intercalate "\n\n" (filter kept (paragraphs contents)) else contents) | (path, contents) <- mine]
                package = work </> "package"
            lookup overlayPath without `shouldNotBe` lookup overlayPath mine
            written package without
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldContain` "no-foreign-script-carried"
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
