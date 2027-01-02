{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RulesPackageSpec
Description : @ckeri registry rules-package@: the package it writes, and that the examples are tied to the overlay (#897)

The package is judged by the checker the wallet's rule library comes with: @cq-rdf rules check@ loads it and runs every rule on every example, a violating one
having to be reported and a satisfying one passed. Nothing here re-implements that judgement.

Nine things are shown:

* the two packages of the fixture deployment, the one for a burn and the one for every other step, are the committed ones (@rules-packages/@ at the root of
  the repository), byte for byte, so a committed package is the writer's output and not a second copy that can drift;
* a package written for any deployment, by the writer over other values and by the command over a registry, passes its own examples check once the payer of its
  examples (the local overlay beside them, in the layout of @cwt local-overlay@) is joined to its overlay, as @cwt sign --local-overlay@ joins a signer's own;
* a package names no payer: its overlay holds no @signer.payer@ entity and no entity labelled with an address, the command takes no payer, and two runs over one
  registry write the same bytes whoever runs them and on whichever test network;
* the local overlay adds only: no subject of it is a subject of the package's overlay, and the key it declares is the one every example pays;
* the examples are tied to the overlay: the examples of another deployment put into a package are refused, so a pass is not a property of the examples
  alone;
* each example exercises what its rule judges: the satisfying example of the rule on carried scripts carries a script of the deployment, and the output of the
  violating example of the payment rule is at an address other than the payer's of the examples;
* everything a builder can add outside the outputs (a certificate, a proposal, a vote, a withdrawal, a collateral return at another address) is a violating example, and the one step that
  withdraws is a satisfying one, bound to the two observers the overlay names;
* every way a script outside the deployment can run without being carried is a violating example, and the sweep of a commitment is a satisfying one, bound to the commitment script the overlay
  names;
* an output at a script of the registry that holds no token of the registry, or holds another token, is a violating example, and the request and the checkpoint a step places are satisfying
  ones, bound to the application and the state program the overlay names; a registry's state with one lovelace more or less than the one it follows is a violating example too.
-}
module Cardano.KERI.Deployment.RulesPackageSpec (spec, packageLine, runLine) where

import Cardano.Crypto.DSIGN.Class (deriveVerKeyDSIGN, rawDeserialiseSignKeyDSIGN)
import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.CLI (parseInstructionsFor, registryRefusalOutcome, runInstructionsWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, hex)
import Cardano.KERI.Deployment.Registry.Command.Overlay (OverlayScripts (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (PackageInputs (..), examplePayerKey, examplePayerOverlayFile, packageFiles, ruleFileNames, writePackage)
import Cardano.KERI.Deployment.Registry.Transaction.Types (scriptOfProgram)
import Cardano.KERI.Deployment.RegistryBookingChain (newAttestedWorld)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.RegistryTokenFixture (trapResolver, worldResolver, worldToken)
import Cardano.KERI.Deployment.Script (extractCompiledCode, loadBlueprint)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashScript)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyRole (..), VKey (..), hashKey)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Control.Monad (forM, forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Short qualified as SBS
import Data.List (isInfixOf, isPrefixOf, isSuffixOf, nub, sort, stripPrefix)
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
    OverlayScripts (BS.replicate 28 (fromIntegral byte)) (BS.replicate 28 (fromIntegral byte + 1)) (BS.replicate 28 (fromIntegral byte + 2)) (policyHashBytes program) [("ckeri.hash-proof-policy", policyHashBytes published)] (BS.replicate 32 (fromIntegral byte + 4)) (BS.replicate 32 (fromIntegral byte + 5)) (BS.replicate 28 (fromIntegral byte + 6)) (BS.replicate 28 (fromIntegral byte + 7)) (BS.replicate 28 (fromIntegral byte + 8))

-- | The fixture deployment: an attestation of 32 bytes.
fixtureInputs :: (SBS.ShortByteString, SBS.ShortByteString) -> [(FilePath, ByteString)] -> PackageInputs
fixtureInputs (program, published) rules =
    PackageInputs
        { piScripts = scriptsOf 0x01 program published
        , piPolicyProgram = program
        , piPublishedPrograms = [published]
        , piBurnAttestation = Just (BS.replicate 32 0x5a)
        , piRules = rules
        }

-- | Another deployment.
otherInputs :: (SBS.ShortByteString, SBS.ShortByteString) -> [(FilePath, ByteString)] -> PackageInputs
otherInputs (program, published) rules =
    PackageInputs
        { piScripts = scriptsOf 0x21 program published
        , piPolicyProgram = program
        , piPublishedPrograms = [published]
        , piBurnAttestation = Just (BS.replicate 32 0x6b)
        , piRules = rules
        }

-- | The same package for a step that is not a burn: no attestation is named, so no burn rule is in it.
withoutBurn :: PackageInputs -> PackageInputs
withoutBurn inputs = inputs{piBurnAttestation = Nothing}

-- | The name of a freshness attestation, as a signer gives it: thirty-two bytes.
chosen :: String
chosen = concat (replicate 32 "5a")

-- | The shipped rule files, read from the folder the runner names.
shippedRules :: IO [(FilePath, ByteString)]
shippedRules = do
    folder <- getEnv "KERI_SIGNER_RULES"
    traverse (\name -> (,) name <$> BS.readFile (folder </> name)) ruleFileNames

{- | The files of a package with the local overlay of its examples joined to its overlay: the statements of the one after those of the other, as @cwt sign --local-overlay@
joins a signer's own to the overlay of the package before the rules run. @cq-rdf rules check@ judges the examples under the package's overlay alone, so the payer
the examples pay is put there for the judgement and for nothing else.
-}
joined :: [(FilePath, ByteString)] -> [(FilePath, ByteString)]
joined files = [(path, if path == overlayFile then contents <> "\n" <> fromMaybe BS.empty (lookup examplePayerOverlayFile files) else contents) | (path, contents) <- files]

-- | The overlay of a package, by path.
overlayFile :: FilePath
overlayFile = "overlay/ckeri.overlay.ttl"

-- | @cq-rdf rules check@ over a package whose examples have their payer: the exit and what it said.
checkPackage :: FilePath -> IO (ExitCode, String)
checkPackage directory = do
    files <- listFiles directory >>= traverse (\path -> (,) path <$> BS.readFile (directory </> path))
    withSystemTempDirectory "rules-package-judged" $ \work -> do
        let judged = work </> "package"
        written judged (joined files)
        (code, out, err) <- readProcessWithExitCode "cq-rdf" ["rules", "check", judged] ""
        pure (code, out <> err)

-- | Write a package's files into a new directory.
written :: FilePath -> [(FilePath, ByteString)] -> IO ()
written directory files = writePackage directory files >>= either (fail . show) pure

filesOf :: PackageInputs -> IO [(FilePath, ByteString)]
filesOf inputs = either (fail . T.unpack) pure (packageFiles inputs)

-- | The lines that declare a payer in an overlay: an entity labelled @signer.payer@, or labelled with an address, which is how the overlay writes the payer's whole address.
payerEntitiesIn :: ByteString -> [ByteString]
payerEntitiesIn text = [line | line <- BC.lines text, Just label <- [labelOf line], label == "signer.payer" || "addr" `BS.isPrefixOf` label]
  where
    labelOf line = case BS.breakSubstring "rdfs:label \"" line of
        (_, rest) | not (BS.null rest) -> Just (BS.takeWhile (/= 34) (BS.drop 12 rest))
        _ -> Nothing

-- | The subjects of a Turtle overlay as the writers lay it out: the words that open a line at its first column, a named node or a blank node.
subjectsOf :: ByteString -> [ByteString]
subjectsOf text = [BC.takeWhile (/= ' ') line | line <- BC.lines text, Just (c, _) <- [BC.uncons line], c == ':' || c == '_']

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
packageLine = packageLineOn "42"

-- | The line a signer types for the test network of the magic given.
packageLineOn :: String -> FilePath -> Asset -> [String]
packageLineOn magic blueprint token =
    ["registry", "rules-package", "--blueprint", blueprint, "--state-token", tokenText token, "--koios-url", "http://koios.invalid", "--network-magic", magic]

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

-- | The steps whose builders write a repayment, as satisfying examples of the payment rule: the conviction and the return paid to the refund address of the request it spends. The sweep pays bare outputs and is no repayment: it is an example of its own (see 'sweepSteps').
repaymentSteps :: [FilePath]
repaymentSteps = ["repayment-conviction", "repayment-return"]

-- | The controls of the repayment datum, as violating examples of the payment rule: the datum names an input the transaction does not spend, another datum, no datum, a token, a stake credential, a return paid to another address than the request names, a payment of the conviction that is not the repayment it owes, and a payout index or a key that names no output.
repaymentControls :: [FilePath]
repaymentControls = ["repayment-names-an-input-that-is-not-repaid", "repayment-names-an-input-it-does-not-spend", "repayment-other-datum", "repayment-no-datum", "repayment-with-a-token", "repayment-with-a-stake-credential", "repayment-action-at-another-script", "repayment-to-another-key", "repayment-to-the-payer", "repayment-to-the-application", "repayment-to-a-script-of-the-key", "repayment-return-to-another-address", "repayment-conviction-payer-extra-field", "repayment-conviction-payer-with-a-token", "repayment-conviction-index-past-the-outputs", "repayment-conviction-key-of-27-bytes", "repayment-return-only-refund-to-the-payer", "repayment-return-without-the-stake-credential-it-owes", "repayment-return-with-another-stake-credential", "repayment-two-returns-the-second-unpaid"]

-- | The returns whose refund is judged beside the payment of the request: the payer's change that carries the datum of the return and pays nothing toward its refund, and the request whose refund address is the payer's own, which a return owes nothing in this check, and the request whose refund address has a stake credential, paid at that whole address. Each is a satisfying example of the payment rule.
refundSteps :: [FilePath]
refundSteps = ["repayment-return-with-the-payers-change-tagged", "repayment-return-refund-address-is-the-payer", "repayment-return-to-an-address-with-a-stake-credential", "repayment-two-returns-both-paid"]

-- | The sweep of an expired commitment, built for the package: the payer is the recipient and is paid by a bare output (satisfying), and a stranger is paid by a bare output (violating). Neither holds a repayment datum.
sweepSteps :: [FilePath]
sweepSteps = ["sweep-to-the-payer", "sweep-to-a-stranger"]

-- | The folds, each giving the treasury what it owes (satisfying), and the donations the rule refuses (violating, #899).
foldSteps, foldControls :: [FilePath]
foldSteps = ["fold-of-a-registration", "fold-of-two-registrations", "fold-of-a-termination", "fold-of-a-registration-and-a-termination"]
foldControls = ["fold-of-a-registration-donating-one-lovelace-more", "fold-of-a-registration-donating-one-lovelace-less", "fold-of-a-registration-donating-nothing", "fold-of-two-registrations-donating-one-lovelace-more", "fold-of-two-registrations-donating-one-lovelace-less", "fold-of-two-registrations-donating-the-cost-of-one", "fold-of-a-termination-donating-one-lovelace-more", "fold-of-a-termination-donating-one-lovelace-less", "fold-of-a-registration-without-this-registrys-configuration", "donation-on-a-step-that-owes-none", "donation-on-a-return"]

-- | The rule on what lies outside the outputs, its satisfying examples and its controls: what a builder can add to a transaction beside its inputs and outputs.
outsideRule :: FilePath
outsideRule = "nothing-outside-the-outputs"

-- | The rule on the scripts that run, its satisfying examples and its controls: a script that runs without being carried.
scriptsRule :: FilePath
scriptsRule = "only-the-deployments-scripts"

scriptsSteps, scriptsControls :: [FilePath]
scriptsSteps = ["return-of-a-request", "sweep-of-a-commitment"]
scriptsControls = ["burn-under-a-foreign-policy", "output-spent-at-a-foreign-script", "output-spent-at-a-policy-of-the-deployment"]

-- | The rule on the registry's tokens, its satisfying examples and its controls: what an output at a script of the registry holds.
tokensRule :: FilePath
tokensRule = "only-registry-tokens-at-the-registry"

tokensSteps, tokensControls :: [FilePath]
tokensSteps = ["request-with-its-token", "conviction-keeping-the-checkpoint-with-its-token", "state-keeping-its-ada"]
tokensControls = ["ada-alone-at-the-application", "ada-alone-at-the-checkpoint", "another-token-at-the-application", "another-token-beside-the-requests-own", "state-with-one-lovelace-more", "state-with-one-lovelace-less"]

-- | The rule on the refund address of a booking, its satisfying examples and its controls.
bookingsRule :: FilePath
bookingsRule = "a-booking-refunds-the-signer"

bookingSteps, bookingControls :: [FilePath]
bookingSteps = ["booking-that-refunds-the-payer", "two-bookings-that-refund-the-payer", "booking-of-a-termination"]
bookingControls = ["booking-that-refunds-another-key", "booking-that-refunds-a-script", "booking-that-refunds-the-payers-key-with-another-staking-key", "two-bookings-the-second-refunds-another-key", "booking-whose-request-is-only-a-hash"]

-- | The two warnings: the directory of their examples, those that report nothing, and those that are reported.
warningsRule :: FilePath
warningsRule = "fee-and-collateral-warnings"

thriftySteps, wastefulSteps :: [FilePath]
thriftySteps = ["honest", "fee-of-ten-ada", "fifteen-ada-of-collateral-at-risk"]
wastefulSteps = ["fee-above-ten-ada", "collateral-at-risk-above-fifteen-ada", "collateral-with-no-return", "collateral-with-a-return-and-no-total"]

outsideSteps, outsideControls :: [FilePath]
outsideSteps = ["honest", "collateral-with-no-return", "conviction-with-its-two-empty-withdrawals"]
outsideControls =
    [ "staking-certificate"
    , "governance-proposal"
    , "governance-vote"
    , "withdrawal-from-a-key-account"
    , "the-withdrawals-of-a-conviction-in-another-step"
    , "conviction-withdrawing-one-lovelace"
    , "conviction-with-a-third-withdrawal"
    , "collateral-return-to-another-key"
    , "collateral-return-with-another-stake-credential"
    , "collateral-return-that-nobody-paid"
    ]

-- | The claim and the claimant's own settlement, which satisfy the payment rule, and the settlement for another claimant, which it reports.
suspensionSteps, suspensionControls :: [FilePath]
suspensionSteps = ["claim", "settlement-by-the-claimant"]
suspensionControls = ["settlement-for-another-claimant"]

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
    it "passes the examples check of the checker the wallet's rule library comes with, for deployments, with and without a burn" $ do
        rules <- shippedRules
        pair <- programs
        let deployments = [("fixture", fixtureInputs pair rules), ("other", otherInputs (swap pair) rules)]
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
            forM_ ([("nothing-but-payments", "stranger-output"), ("nothing-but-payments", "foreign-script-output"), ("nothing-but-payments", "output-at-a-published-policy"), ("nothing-but-payments", "burn-with-change-at-a-published-policy")] <> [(outsideRule, name) | name <- outsideControls] <> [(warningsRule, name) | name <- wastefulSteps] <> [("nothing-but-payments", name) | name <- repaymentControls <> foldControls <> suspensionControls] <> [("no-foreign-script-carried", "foreign-reference-script"), ("no-foreign-script-carried", "foreign-script-in-the-witness-set"), ("attestation-burn-only-chosen", "burn-of-another-asset")]) $ \(rule, violating) -> do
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
    it "has the examples of the repayment datum (#762): the steps that pay a payee are satisfying examples of the payment rule, each refusal control a violating one" $ do
        rules <- shippedRules
        pair <- programs
        mine <- filesOf (fixtureInputs pair rules)
        let get name = fromMaybe BS.empty (exampleOf "nothing-but-payments" name mine)
            datumOpening = "d87c9fd8799f5820"
        -- every step that pays a payee is an example, and the repayment datum is in it
        forM_ repaymentSteps $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            get name `shouldSatisfy` BS.isInfixOf datumOpening
            get name `shouldNotBe` get "honest"
        -- the controls differ from the steps they alter and from each other; the one with no datum carries none, and the one of another datum carries not the repayment datum
        forM_ repaymentControls $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            forM_ repaymentSteps $ \step -> get name `shouldNotBe` get step
        -- the repayment datums each example holds: a step holds its own, a control the valid one beside the altered output, which holds none of the repayment datum when its alteration is the datum
        let datums name = length (filter (BS.isPrefixOf datumOpening) (BS.tails (get name)))
        forM_ repaymentSteps $ \step -> datums step `shouldBe` 1
        forM_ [("repayment-no-datum", 1), ("repayment-other-datum", 1), ("repayment-to-another-key", 1), ("repayment-with-a-token", 2), ("repayment-with-a-stake-credential", 2), ("repayment-names-an-input-it-does-not-spend", 2), ("repayment-names-an-input-that-is-not-repaid", 2), ("repayment-action-at-another-script", 1), ("repayment-to-the-payer", 1), ("repayment-to-the-application", 1), ("repayment-to-a-script-of-the-key", 1), ("repayment-return-to-another-address", 1), ("repayment-return-without-the-stake-credential-it-owes", 1), ("repayment-return-with-another-stake-credential", 1), ("repayment-conviction-payer-extra-field", 1), ("repayment-conviction-payer-with-a-token", 1), ("repayment-conviction-index-past-the-outputs", 1), ("repayment-conviction-key-of-27-bytes", 1), ("repayment-return-only-refund-to-the-payer", 1), ("repayment-two-returns-the-second-unpaid", 1), ("repayment-two-returns-both-paid", 2), ("repayment-return-with-the-payers-change-tagged", 2), ("repayment-return-refund-address-is-the-payer", 0)] $ \(name, count) -> datums name `shouldBe` count
        -- the returns judged beside the payer's change and the payer's own refund address are satisfying examples of the payment rule and differ from the honest one
        forM_ refundSteps $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            get name `shouldNotBe` get "honest"
        -- the sweeps are examples of the payment rule, differ from the honest one and from each other, and hold no repayment datum
        forM_ sweepSteps $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            get name `shouldNotBe` get "honest"
            datums name `shouldBe` 0
        nub (map get sweepSteps) `shouldSatisfy` ((== length sweepSteps) . length)
        -- the folds and the donations are examples of the payment rule, no two the same transaction, none the honest one
        forM_ (foldSteps <> foldControls) $ \name -> do
            exampleOf "nothing-but-payments" name mine `shouldSatisfy` (/= Nothing)
            get name `shouldNotBe` get "honest"
        nub (map get (foldSteps <> foldControls)) `shouldSatisfy` ((== length (foldSteps <> foldControls)) . length)
        nub (map get (repaymentSteps <> refundSteps <> repaymentControls)) `shouldSatisfy` ((== length (repaymentSteps <> refundSteps <> repaymentControls)) . length)
    it "has the examples of a claim and of its settlement: a claim and the claimant's own settlement satisfy the payment rule, a settlement for another claimant does not" $ do
        rules <- shippedRules
        pair <- programs
        mine <- filesOf (fixtureInputs pair rules)
        let get name = exampleOf "nothing-but-payments" name mine
        forM_ (suspensionSteps <> suspensionControls) $ \name -> do
            get name `shouldSatisfy` (/= Nothing)
            get name `shouldNotBe` get "honest"
        nub (map get (suspensionSteps <> suspensionControls)) `shouldSatisfy` ((== 3) . length)
    it "has an example for everything a builder can add outside the outputs, and a conviction that names the two observers of the overlay" $ do
        rules <- shippedRules
        pair <- programs
        forM_ [fixtureInputs pair rules, withoutBurn (fixtureInputs pair rules)] $ \inputs -> do
            mine <- filesOf inputs
            let get name = fromMaybe BS.empty (exampleOf outsideRule name mine)
                observers = [BC.pack (hex (observer (piScripts inputs))) | observer <- [osEnforcementObserver, osEntitlementObserver]]
                named = [takeWhile (/= '.') name | path <- map fst mine, Just name <- [stripPrefix ("examples/" <> outsideRule <> "/") path]]
            named `shouldMatchList` (outsideSteps <> outsideControls)
            length (nub (map get (outsideSteps <> outsideControls))) `shouldBe` length (outsideSteps <> outsideControls)
            forM_ observers $ \observer -> do
                get "conviction-with-its-two-empty-withdrawals" `shouldSatisfy` BS.isInfixOf observer
                get "honest" `shouldNotSatisfy` BS.isInfixOf observer
    it "has an example for each way a script outside the deployment runs without being carried (#754), and a sweep that spends at the commitment script of the overlay" $ do
        rules <- shippedRules
        pair <- programs
        forM_ [fixtureInputs pair rules, withoutBurn (fixtureInputs pair rules)] $ \inputs -> do
            mine <- filesOf inputs
            let named = [takeWhile (/= '.') name | path <- map fst mine, Just name <- [stripPrefix ("examples/" <> scriptsRule <> "/") path]]
                transactions = [exampleOf scriptsRule name mine | name <- scriptsSteps <> scriptsControls]
            named `shouldMatchList` (scriptsSteps <> scriptsControls)
            length (nub transactions) `shouldBe` length (scriptsSteps <> scriptsControls)
            fromMaybe BS.empty (lookup "examples/producer-commitment.hex" mine) `shouldSatisfy` BS.isInfixOf (BC.pack (hex (osCommitment (piScripts inputs))))
    it "is refused by the checker when the overlay does not name the commitment script, so that the sweep's input is bound to it" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            let without = [(path, if path == overlayFile then BS.intercalate "\n\n" (filter (not . BS.isInfixOf "bounty_commitment") (paragraphs contents)) else contents) | (path, contents) <- mine]
                package = work </> "package"
            lookup overlayFile without `shouldNotBe` lookup overlayFile mine
            written package without
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldContain` scriptsRule
    it "has an example for each thing an output at a script of the registry may not hold (#754), and the honest ones hold the tokens of the registry the overlay names" $ do
        rules <- shippedRules
        pair <- programs
        forM_ [fixtureInputs pair rules, withoutBurn (fixtureInputs pair rules)] $ \inputs -> do
            mine <- filesOf inputs
            let get name = fromMaybe BS.empty (exampleOf tokensRule name mine)
                named = [takeWhile (/= '.') name | path <- map fst mine, Just name <- [stripPrefix ("examples/" <> tokensRule <> "/") path]]
                -- an asset map of one policy: the policy's 28 bytes, and one token under it
                tokenUnder policy = "a1581c" <> BC.pack (hex policy) <> "a1"
            named `shouldMatchList` (tokensSteps <> tokensControls)
            length (nub (map get (tokensSteps <> tokensControls))) `shouldBe` length (tokensSteps <> tokensControls)
            get "request-with-its-token" `shouldSatisfy` BS.isInfixOf (tokenUnder (osApplication (piScripts inputs)))
            get "conviction-keeping-the-checkpoint-with-its-token" `shouldSatisfy` BS.isInfixOf (tokenUnder (osStateProgram (piScripts inputs)))
    it "has an example for each refund address a booking may not name (#754)" $ do
        rules <- shippedRules
        pair <- programs
        forM_ [fixtureInputs pair rules, withoutBurn (fixtureInputs pair rules)] $ \inputs -> do
            mine <- filesOf inputs
            let named = [takeWhile (/= '.') name | path <- map fst mine, Just name <- [stripPrefix ("examples/" <> bookingsRule <> "/") path]]
            named `shouldMatchList` (bookingSteps <> bookingControls)
            length (nub [exampleOf bookingsRule name mine | name <- bookingSteps <> bookingControls]) `shouldBe` length (bookingSteps <> bookingControls)
    it "is refused by the checker, for the rule on the refund address of a booking, when the honest booking refunds another key" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            let honest = "examples" </> bookingsRule </> "booking-that-refunds-the-payer.hex"
                package = work </> "package"
            map fst mine `shouldContain` [honest]
            another <- maybe (fail "the package has no example of a booking that refunds another key") pure (exampleOf bookingsRule "booking-that-refunds-another-key" mine)
            written package [(path, if path == honest then another else contents) | (path, contents) <- mine]
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldContain` bookingsRule
    it "is refused by the checker, for the rule on the registry's tokens, when the honest examples hold no token of the registry" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            let honest = "examples" </> tokensRule </> "request-with-its-token.hex"
                package = work </> "package"
            map fst mine `shouldContain` [honest]
            bare <- maybe (fail "the package has no example of ada alone at the application") pure (exampleOf tokensRule "ada-alone-at-the-application" mine)
            written package [(path, if path == honest then bare else contents) | (path, contents) <- mine]
            (code, said) <- checkPackage package
            code `shouldNotBe` ExitSuccess
            said `shouldContain` tokensRule
    it "has an example at each amount of the two warnings and one above it, and no rule changes its level unseen: the warnings are of severity Warning, and every other rule refuses" $ do
        rules <- shippedRules
        pair <- programs
        mine <- filesOf (fixtureInputs pair rules)
        let get name = fromMaybe BS.empty (exampleOf warningsRule name mine)
            severities text = nub [word | line <- BC.lines text, "sh:severity" : word : _ <- [BC.words line]]
            level name = severities (fromMaybe BS.empty (lookup ("rules" </> name) mine))
        nub (map get (thriftySteps <> wastefulSteps)) `shouldSatisfy` ((== length (thriftySteps <> wastefulSteps)) . length)
        level (warningsRule <> ".shacl.ttl") `shouldBe` ["sh:Warning"]
        forM_ [name | (name, _) <- rules, name /= warningsRule <> ".shacl.ttl"] $ \name -> level name `shouldBe` ["sh:Violation"]
    it "is refused by the checker when the overlay does not name the two observers, so that the conviction's withdrawals are bound to them" $ do
        rules <- shippedRules
        pair <- programs
        withSystemTempDirectory "rules-package" $ \work -> do
            mine <- filesOf (fixtureInputs pair rules)
            forM_ ["enforcement_observer", "entitlement_observer"] $ \observer -> do
                let without = [(path, if path == overlayFile then BS.intercalate "\n\n" (filter (not . BS.isInfixOf observer) (paragraphs contents)) else contents) | (path, contents) <- mine]
                    package = work </> BC.unpack observer
                lookup overlayFile without `shouldNotBe` lookup overlayFile mine
                written package without
                (code, said) <- checkPackage package
                code `shouldNotBe` ExitSuccess
                said `shouldContain` outsideRule
    it "refuses a rule that is missing and a program that is not the attestation policy" $ do
        rules <- shippedRules
        pair@(program, published) <- programs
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
    it "names no payer: the overlay holds no signer.payer entity and no entity labelled with an address, for every deployment, with and without a burn" $ do
        rules <- shippedRules
        pair <- programs
        forM_ ([inputs | base <- [fixtureInputs pair rules, otherInputs (swap pair) rules], inputs <- [base, withoutBurn base]] :: [PackageInputs]) $ \inputs -> do
            files <- filesOf inputs
            payerEntitiesIn (fromMaybe BS.empty (lookup overlayFile files)) `shouldBe` []
    it "reports a payer planted in an overlay, so that the check above can fail" $ do
        rules <- shippedRules
        pair <- programs
        files <- filesOf (fixtureInputs pair rules)
        let planted = fromMaybe BS.empty (lookup overlayFile files) <> "\n" <> fromMaybe BS.empty (lookup examplePayerOverlayFile files)
        length (payerEntitiesIn planted) `shouldBe` 2
        payerEntitiesIn planted `shouldSatisfy` any ("\"signer.payer\"" `BS.isInfixOf`)
    it "has a local overlay for its examples that adds only: no subject of it is a subject of the overlay, and the one key it declares is paid by every example" $ do
        rules <- shippedRules
        pair <- programs
        files <- filesOf (fixtureInputs pair rules)
        let overlay = fromMaybe BS.empty (lookup overlayFile files)
            local = fromMaybe BS.empty (lookup examplePayerOverlayFile files)
            keys = nub [BC.takeWhile (/= '"') (BS.drop 1 (BC.dropWhile (/= '"') (BS.drop 1 (snd (BS.breakSubstring "bytesHex" line))))) | line <- BC.lines local, "bytesHex" `BS.isInfixOf` line]
        length (subjectsOf local) `shouldBe` 4
        subjectsOf overlay `shouldSatisfy` (not . null)
        filter (`elem` subjectsOf overlay) (subjectsOf local) `shouldBe` []
        -- the transactions of the examples, not the transactions that produced the outputs they spend (those at a script pay no payer)
        let transactions = [contents | (path, contents) <- files, ".hex" `isSuffixOf` path, not ("examples/producer" `isPrefixOf` path)]
        length transactions `shouldSatisfy` (> 3)
        case keys of
            [key] -> forM_ transactions $ \transaction -> transaction `shouldSatisfy` BS.isInfixOf key
            _ -> expectationFailure ("the local overlay declares " <> show (length keys) <> " keys, not one")
    it "has the payer of its examples be the key of the test signing key of 32 bytes of 0x5a, derived here from that key" $ do
        key <- maybe (fail "the signing key was not read") pure (rawDeserialiseSignKeyDSIGN (BS.replicate 32 0x5a))
        examplePayerKey `shouldBe` hashKey (VKey (deriveVerKeyDSIGN key) :: VKey Payment)
    it "writes the same files whoever runs the command, on every test network" $ do
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
        rulesFolder <- getEnv "KERI_SIGNER_RULES"
        world <- newAttestedWorld 1_000
        withSystemTempDirectory "rules-package-identical" $ \work -> do
            outcomes <- forM [("one", "42"), ("two", "42"), ("three", "1"), ("four", "2")] $ \(name, magic) -> do
                let package = work </> name
                (code, _, err) <- runLine (worldResolver world) (packageLineOn magic blueprint (worldToken world) <> ["--burn-attestation", chosen, "--rules", rulesFolder, "--package-out", package])
                (code, err) `shouldSatisfy` ((== ExitSuccess) . fst)
                paths <- listFiles package
                traverse (\path -> (,) path <$> BS.readFile (package </> path)) paths
            case outcomes of
                first : others -> do
                    length others `shouldBe` 3
                    forM_ others (`shouldBe` first)
                    length first `shouldSatisfy` (> 8)
                [] -> expectationFailure "no package was written"
    describe "the command, run whole over a registry the mock chain deployed" $ do
        it "writes a package that passes its own examples check, and writes it nowhere else" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            rulesFolder <- getEnv "KERI_SIGNER_RULES"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                let package = work </> "package"
                (code, _, err) <-
                    runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--burn-attestation", chosen, "--rules", rulesFolder, "--package-out", package])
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
                    runLine (trapResolver "the registry was resolved for a path that cannot be written") (packageLine blueprint (worldToken world) <> ["--rules", rulesFolder, "--package-out", package])
                code `shouldBe` exitCodeOf ClientRefusal
                receiptField "reason" out `shouldSatisfy` maybe False (("package-exists: " <> package) `isInfixOf`)
                readFile package `shouldReturn` "someone else's file"
        it "refuses the payer flag by name when the line is read, with nothing resolved and nothing written" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            rulesFolder <- getEnv "KERI_SIGNER_RULES"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                (code, _, err) <-
                    runLine (trapResolver "the registry was resolved for a line that names a payer") (packageLine blueprint (worldToken world) <> ["--payer", "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d", "--rules", rulesFolder, "--package-out", work </> "package"])
                code `shouldBe` ExitFailure 2
                err `shouldContain` "--payer is not accepted by registry rules-package"
                listDirectory work `shouldReturn` []
        it "refuses a rules folder that lacks a rule, with nothing written" $ do
            world <- newAttestedWorld 1_000
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            withSystemTempDirectory "rules-package-command" $ \work -> do
                (code, out, _) <-
                    runLine (worldResolver world) (packageLine blueprint (worldToken world) <> ["--rules", work, "--package-out", work </> "package"])
                code `shouldBe` exitCodeOf ClientRefusal
                receiptField "reason" out `shouldSatisfy` maybe False ("rules-missing" `isInfixOf`)
                doesPathExist (work </> "package") `shouldReturn` False
  where
    isInfixOfText needle text = T.pack needle `T.isInfixOf` text

-- | The files under a directory, by path relative to it, in the order of their names.
listFiles :: FilePath -> IO [FilePath]
listFiles root = sort <$> go ""
  where
    go relative = do
        names <- listDirectory (root </> relative)
        concat <$> traverse (visit relative) names
    visit relative name = do
        let path = if null relative then name else relative </> name
        isDirectory <- doesDirectoryExist (root </> path)
        if isDirectory then go path else pure [path]
