{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrySingularSignerSpec
Description : The six registry commands take Singular's signer and provider flags and hand Singular's typed Signer to the Koios opener

The supplied-state fold is retired: no `--request`, `--snapshot` or `--snapshot-out` on fold, only `--pending`. The six commands take Singular's own spellings
(@--signing-key@, @--wallet-address@ with @--bundle@, @--signing-key-vault@ with @--passphrase-fd@, @--koios-url@,
@--network-magic@) directly, on the Koios provider only, and no alias of the old spellings.

Every example goes through production parsing: the arguments are parsed by the production
'Instructions' parser and the parsed command is run at its own @Over@ entry over scripted Koios
scripted writes, for each call site (deploy, register, advance, lift, claim, settle, fold from public history, return). The writes record what they are handed. The load-bearing observation is
typed: the type of the signer the opener receives is checked by its type constructor's module and
name ('Singular.CLI.FlagGroup.Signer', so a local type that merely renders alike is refused) and
its value by the exact rendering of the expected 'Signer'. The one production field read for it is
'koiosSigningKey', which is the 'Signer'; the projection 'signerSeen' below reads it.

Controls on the real boundary, each run on the real candidate path with the other field held
correct and a valid control run first: a different valid payment-key address with the same bundle
path, and the same address with a different bundle path. Old spellings are refused one by one.
The main network by magic is refused by the shared reader; a main-network payment-key address with a
test-network magic passes the shared selection (the scripted opener, which makes no network check,
receives it) and is stopped by the kept address check at the shipped Koios opener, before the build
continuation is entered and before any bundle is written.

Not exercised here (named, with where they are): the printed hints and the exit statuses 2, 10 and 19
(scripts/check-ckeri-signer-flags.sh, the packaged binary), and the signer session and bundle
writing (the staged component).
-}
module Cardano.KERI.Deployment.RegistrySingularSignerSpec (spec) where

import Cardano.KERI.CLI (Instructions (..), parseInstructionsFor, registryRefusalOutcome)
import Cardano.KERI.Deployment.Registry.Command.Line (readRegistryLine, refusalLines)

import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..), runRegistryClaimAsking)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Deploy
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..), runRegistryFoldWith)
import Cardano.KERI.Deployment.Registry.Command.Lift (runRegistryLiftWith)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..), RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..), runRegistryReturnWith)
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..), runRegistrySettleWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Write (DeployWriter, registryToken)
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newWorld)
import Cardano.KERI.Deployment.RegistryTestSupport (Reached (..), receiptField, scriptedDeployWriter, scriptedFoldWriter)
import Cardano.KERI.Deployment.RegistryVaultSpec (
    descriptorHolding,
    envelopeOf,
    keyA,
    lineOn,
    rightPassphrase,
    runCaptured,
    sealed,
    vaultFileIn,
    withVariable,
 )
import Cardano.Wallet.Tools.Wallet.Passphrase (passphraseVariable)
import Control.Exception (IOException, try)
import Control.Monad (forM_, void, when)
import Data.Aeson (encode)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Either (fromLeft)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf, sort)
import Data.List.NonEmpty (NonEmpty)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Typeable (Typeable, cast)
import OptEnvConf.Error (ParseError)
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.Command (CLIError (..), renderCLIError)
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..), signerAddress)
import Singular.Registry.ProviderAddress (addressAsGiven)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (renderStateToken)
import Singular.Registry.Wallet (bech32Address, walletAddr, walletFromSignKey)
import System.Directory (createDirectory, doesDirectoryExist, doesPathExist, listDirectory)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)
import Test.Hspec

-- ---------------------------------------------------------------------
-- The inputs: every one valid
-- ---------------------------------------------------------------------

data Fixture = Fixture
    { fxWork :: FilePath
    -- ^ the command's working directory
    , fxOut :: FilePath
    -- ^ a directory of fresh output paths, none of which exists
    , fxBlueprint :: FilePath
    , fxAttestedBlueprint :: FilePath
    -- ^ the blueprint a deployment is built from: the shipped deployment derives its scripts from it before it reaches the write
    , fxToken :: Text
    -- ^ the registry the lines name: its state token as POLICY.NAME, as Singular's create prints it
    , fxKliExport :: FilePath
    , fxRotation :: FilePath
    , fxKeyFile :: FilePath
    , fxVault :: FilePath
    }

requestText :: Text
requestText = "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3"

-- | A payment-key address of a test network, a script address of one, and a main-network payment-key address (CIP-19).
testnetPayer, mainnetPayer :: Text
testnetPayer = "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d"
mainnetPayer = "addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8"

-- | The reader's refusal of a main-network address under the test magic of the fixtures.
mainnetRefusal :: String
mainnetRefusal = "--wallet-address " <> T.unpack mainnetPayer <> " is a main-network address, but --network-magic 42 names a test network"

withFixture :: (Fixture -> IO a) -> IO a
withFixture action = do
    world <- newWorld 1_000
    blueprint <- getEnvOrFail "KERI_ATTESTED_BLUEPRINT"
    attested <- getEnvOrFail "KERI_ATTESTED_BLUEPRINT"
    withSystemTempDirectory "registry-bundle-entry" $ \scratch -> do
        let work = scratch </> "work"
            out = scratch </> "out"
            fixture =
                Fixture
                    { fxWork = work
                    , fxOut = out
                    , fxBlueprint = blueprint
                    , fxAttestedBlueprint = attested
                    , fxToken = renderStateToken (either error id (registryToken (deployedIdentity (worldDeployed world))))
                    , fxKliExport = scratch </> "export.cesr"
                    , fxRotation = scratch </> "rotation.cesr"
                    , fxKeyFile = scratch </> "payment.skey"
                    , fxVault = scratch </> "wallet.vault"
                    }
        mapM_ createDirectory [work, out]
        kli <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-single.cesr"
        BS.writeFile (fxKliExport fixture) kli
        rotation <- BS.readFile =<< dataFile "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
        BS.writeFile (fxRotation fixture) rotation
        BL.writeFile (fxKeyFile fixture) (encode (envelopeOf keyA))
        sealed rightPassphrase keyA >>= \bytes -> void (vaultFileIn scratch bytes)
        action fixture

getEnvOrFail :: String -> IO String
getEnvOrFail name = maybe (fail (name <> " is not set")) pure =<< lookupEnv name

dataFile :: FilePath -> IO FilePath
dataFile = getDataFileName

-- ---------------------------------------------------------------------
-- Routes, arguments, production parsing
-- ---------------------------------------------------------------------

-- | How the command is told to sign: Singular's own spellings.
data Route
    = ByBundle Text FilePath
    | ByKeyFile FilePath
    | ByVault FilePath Int

signerArgs :: Route -> [String]
signerArgs = \case
    ByBundle address path -> ["--wallet-address", T.unpack address, "--bundle", path]
    ByKeyFile path -> ["--signing-key", path]
    ByVault path descriptor -> ["--signing-key-vault", path, "--passphrase-fd", show descriptor]

-- | A registry named by its state token, in Singular's spelling.
registryArgs :: Fixture -> [String]
registryArgs fx = ["--state-token", T.unpack (fxToken fx)]

-- | Singular's provider spellings; the URL names no server and is never connected.
providerArgs :: [String]
providerArgs = ["--koios-url", "http://koios.invalid", "--network-magic", "42"]

-- | One of the call sites of the registry commands.
data Entry = Entry
    { entryName :: String
    , entryArgs :: Fixture -> [String]
    -- ^ the command's own options, with no signer and no provider
    }

entries :: [Entry]
entries =
    [ Entry "registry deploy" $ \fx ->
        ["registry", "deploy", "--blueprint", fxAttestedBlueprint fx]
            <> ["--release-identity-out", fxOut fx </> "release-identity-out.json", "--reference-record-out", fxOut fx </> "reference-record-out.json"]
            <> ["--registration-cost", "1000000", "--minimum-tip", "500000", "--process-time", "90000", "--booking-width", "5000"]
            <> ["--max-equivocators", "1"]
    , Entry "registry register" $ \fx ->
        ["registry", "register", "--blueprint", fxBlueprint fx] <> registryArgs fx <> ["--kli-export", fxKliExport fx]
    , Entry "registry advance" $ \fx ->
        ["registry", "advance", "--blueprint", fxBlueprint fx]
            <> registryArgs fx
            <> ["--aid", "Dexample", "--rotation-export", fxRotation fx]
    , Entry "registry lift" $ \fx ->
        ["registry", "lift", "--blueprint", fxBlueprint fx]
            <> registryArgs fx
            <> ["--aid", "Dexample", "--rotation-export", fxRotation fx]
    , Entry "registry claim" $ \fx ->
        ["registry", "claim", "--blueprint", fxBlueprint fx]
            <> registryArgs fx
            <> ["--aid", "Dexample", "--rotation-export", fxRotation fx]
    , Entry "registry settle" $ \fx ->
        ["registry", "settle", "--blueprint", fxBlueprint fx] <> registryArgs fx <> ["--aid", "Dexample"]
    , Entry "registry fold (public history only)" $ \fx ->
        ["registry", "fold", "--blueprint", fxBlueprint fx] <> registryArgs fx <> ["--pending", T.unpack requestText]
    , Entry "registry return" $ \fx ->
        ["registry", "return", "--blueprint", fxBlueprint fx] <> registryArgs fx <> ["--request", T.unpack requestText]
    ]

-- | The production entry point: the registry commands through the shared reader, every other line through opt-env-conf.
parseInstructions :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseInstructions = parseInstructionsFor

-- ---------------------------------------------------------------------
-- What the production boundaries show
-- ---------------------------------------------------------------------

{- | The signer an opener is handed, as Singular's own type: 'cast' succeeds only when the value's type is 'Signer' (so a local type that renders
alike is refused), and the result is compared by 'Signer''s own equality.
-}
castSigner :: (Typeable a) => a -> Maybe Signer
castSigner = cast

-- | The one production field read at the write: the signer it is handed is Singular's 'Signer' and this projection reads it.
signerAtWrite :: Reached -> Maybe Signer
signerAtWrite reached = castSigner (reachedSigner reached)

{- | The typed signer the production parser put in a parsed command, before anything is opened. The five settings
records carry it.
-}
signerParsed :: Instructions -> Maybe Signer
signerParsed = \case
    RegistryDeploy settings -> Just (rdSigner settings)
    RegistryRegister settings -> Just (rgSigner settings)
    RegistryAdvance settings -> Just (raSigner settings)
    RegistryLift settings -> Just (raSigner settings)
    RegistryClaim settings -> Just (raSigner (rcRotation settings))
    RegistrySettle settings -> Just (rsSigner settings)
    RegistryFold settings -> Just (rfSigner settings)
    RegistryReturn settings -> Just (rnSigner settings)
    _ -> Nothing

-- | What the opener is handed in all.
data Seen = Seen
    { seenPayer :: Text
    , seenUrl :: Text
    , seenMagic :: Int
    , seenSigner :: Maybe Signer
    }
    deriving stock (Eq, Show)

-- | The writes a command is run through, one for the commands that write a registry and one for the deployment.
data Writers = Writers
    { writersRegistry :: RegistryWriter
    , writersDeploy :: DeployWriter
    }

-- | Scripted writes that note what they are handed and do not run the command's body.
recordingWriters :: IORef [Seen] -> Writers
recordingWriters seen = Writers (scriptedFoldWriter (\reached _ -> note reached)) (scriptedDeployWriter (\reached _ -> note reached))
  where
    note reached = modifyIORef' seen (Seen (reachedPayer reached) (T.pack (addressAsGiven (providerUrl (reachedProvider reached)))) (fromIntegral (providerMagic (reachedProvider reached))) (signerAtWrite reached) :)

{- | The transition's resolver: until the derivation reads a registry's deployment from the chain, the entry points of the commands are handed the
deployment of the registry they were told to act on by a function of its state token. The fixture's registry is the one deployment of the test world;
a token that names any other registry is refused, so that the observations below also show that the token the reader parsed is the one the command
reaches its opener for.
-}
fixtureResolver :: RegistryResolver
fixtureResolver _settings _ledger _blueprint token = do
    world <- newWorld 1_000
    let identity = deployedIdentity (worldDeployed world)
    pure $ case registryToken identity of
        Right known | known == token -> Right (identity, deployedRecord (worldDeployed world))
        _ -> Left "registry-unresolved: the registry the line names is not the fixture's"

-- | Run the instructions a command line parses to, at the command's own entry, over the given writes.
dispatch :: Writers -> Instructions -> IO ()
dispatch writers = \case
    RegistryDeploy settings -> runRegistryDeployWith (writersDeploy writers) settings
    RegistryRegister settings -> runRegistryRegisterWith fixtureResolver (writersRegistry writers) settings
    RegistryAdvance settings -> runRegistryAdvanceWith fixtureResolver (writersRegistry writers) settings
    RegistryLift settings -> runRegistryLiftWith fixtureResolver (writersRegistry writers) settings
    RegistryClaim settings -> runRegistryClaimAsking (Asking (pure False) (const (pure Nothing)) 0) (hPutStrLn stderr) fixtureResolver (writersRegistry writers) settings
    RegistrySettle settings -> runRegistrySettleWith fixtureResolver (writersRegistry writers) settings
    RegistryFold settings -> runRegistryFoldWith fixtureResolver (writersRegistry writers) settings
    RegistryReturn settings -> runRegistryReturnWith fixtureResolver (writersRegistry writers) settings
    _ -> fail "the arguments were taken for another command"

data Ran = Ran
    { ranSeen :: [Seen]
    , ranCode :: ExitCode
    , ranOut :: String
    , ranErr :: String
    }

-- | Parse (refusing with the parse errors shown) and run a command line over the given openers, whole.
runWith :: (IORef [Seen] -> Writers) -> [String] -> IO Ran
runWith writersOf args = do
    seen <- newIORef []
    instructions <- parseInstructions args >>= either (\errors -> fail ("not parsed: " <> show errors)) pure
    ended <-
        timeout 10_000_000 $
            withVariable passphraseVariable Nothing . runCaptured $
                dispatch (writersOf seen) instructions
    (code, out, err) <- maybe (fail "the command did not end within ten seconds") pure ended
    found <- reverse <$> readIORef seen
    pure (Ran found code out err)

runScripted :: [String] -> IO Ran
runScripted = runWith recordingWriters

-- | Writes that note only that the command reached a write at all.
enteringWriters :: IORef Bool -> Writers
enteringWriters entered = Writers (scriptedFoldWriter (\_ _ -> writeIORef entered True)) (scriptedDeployWriter (\_ _ -> writeIORef entered True))

withDescriptor :: (Int -> IO a) -> IO a
withDescriptor use = descriptorHolding rightPassphrase >>= use

-- | The address of a key on the test magic, as Singular's wallet shows it: a valid payment-key address other than the fixtures'.
keyAAddress :: Text
keyAAddress = T.pack (bech32Address (walletAddr (walletFromSignKey 42 keyA)))

-- | A local type that renders as Singular's external signer does, to show the observation tells it apart.
data Imitation = ImitationExternal Text FilePath

instance Show Imitation where
    showsPrec p (ImitationExternal a b) = showParen (p > 10) (showString "SignerExternal " . showsPrec 11 a . showString " " . showsPrec 11 b)

-- | The parse refusal's text, as the production parser reports it.
refusalText :: Either (NonEmpty ParseError) a -> String
refusalText = either show (const "")

{- | The refusal of a main-network address under the test magic, read exactly: the reader's own error value for the line, the exit class the program maps
the refusal to (the function the executable calls, called here), and the lines as the shared renderer prints them: the diagnostic behind the program
name, the usage of the command, every continuation indented, the hint last.
-}
refusalIsExact :: [String] -> Either (NonEmpty ParseError) a -> Expectation
refusalIsExact args parsed = case parsed of
    Right _ -> expectationFailure "the line was accepted"
    Left errors -> do
        let expected = BadValue "--wallet-address" (drop (length ("--wallet-address " :: String)) mainnetRefusal)
            (status, printed) = registryRefusalOutcome errors
            verb = args !! 1
        either Just (const Nothing) (readRegistryLine args) `shouldBe` Just expected
        status `shouldBe` ExitFailure 2
        printed `shouldBe` refusalLines args expected
        take 1 printed `shouldBe` ["ckeri: " <> renderCLIError expected]
        (printed !! 1) `shouldSatisfy` isPrefixOf ("Usage: ckeri registry " <> verb)
        forM_ (take (length printed - 3) (drop 2 printed)) $ \continuation -> continuation `shouldSatisfy` isPrefixOf "       "
        last printed `shouldBe` "Try 'ckeri registry " <> verb <> " --help'."

-- ---------------------------------------------------------------------
-- The examples
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "the registry commands take Singular's flags and hand Singular's Signer to the write" $ do
    describe "the observation discriminates (green: it runs on constructed values, before any command is run)" $ do
        it "the controls' payment-key addresses are valid under Singular's own rule and differ" $ do
            signerAddress 42 testnetPayer `shouldSatisfy` either (const False) (const True)
            signerAddress 42 keyAAddress `shouldSatisfy` either (const False) (const True)
            keyAAddress `shouldNotBe` testnetPayer
        it "a typed Signer is recovered as itself, a key source and a local imitation are not" $ do
            castSigner (SignerExternal testnetPayer "p") `shouldBe` Just (SignerExternal testnetPayer "p")
            castSigner (ImitationExternal testnetPayer "p") `shouldBe` Nothing
            castSigner ("KeyFile" :: String) `shouldBe` Nothing
        it "the typed equality tells a different address, a different path, a key file and a vault apart" $ do
            let right = Just (SignerExternal testnetPayer "p")
            castSigner (SignerExternal keyAAddress "p") `shouldNotBe` right
            castSigner (SignerExternal testnetPayer "q") `shouldNotBe` right
            castSigner (SignerKeyFile "p") `shouldNotBe` right
            castSigner (SignerVault "p" (Just 3) Nothing Nothing) `shouldNotBe` castSigner (SignerVault "p" (Just 4) Nothing Nothing)
            castSigner (SignerVault "p" (Just 3) Nothing Nothing) `shouldNotBe` castSigner (SignerVault "q" (Just 3) Nothing Nothing)
    forM_ entries $ \entry -> describe (entryName entry) $ do
        let line fx route = entryArgs entry fx <> signerArgs route <> providerArgs
            run fx route = runScripted (line fx route)
            external address path = Just (SignerExternal address path)
        describe "the typed signer the production parser produced, before anything is opened" $ do
            it "RED: --signing-key: exactly SignerKeyFile <path>" $
                withFixture $ \fx -> do
                    parsed <- parseInstructions (line fx (ByKeyFile (fxKeyFile fx))) >>= either (\e -> fail ("not parsed: " <> show e)) pure
                    signerParsed parsed `shouldBe` Just (SignerKeyFile (fxKeyFile fx))
            it "RED: --vault with --passphrase-fd: exactly SignerVault <path> (Just <fd>)" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    parsed <- parseInstructions (line fx (ByVault (fxVault fx) descriptor)) >>= either (\e -> fail ("not parsed: " <> show e)) pure
                    signerParsed parsed `shouldBe` Just (SignerVault (fxVault fx) (Just descriptor) Nothing Nothing)
            it "RED: --wallet-address with --bundle: exactly SignerExternal <address> <path>" $
                withFixture $ \fx -> do
                    parsed <- parseInstructions (line fx (ByBundle testnetPayer (freshBundle fx))) >>= either (\e -> fail ("not parsed: " <> show e)) pure
                    signerParsed parsed `shouldBe` external testnetPayer (freshBundle fx)
        when (entryName entry /= "registry deploy") $
            describe "the registry the line names is the one the command acts on" $
                it "RED: a syntactically valid token the resolver does not know is refused by name before any opener is reached" $
                    withFixture $ \fx -> do
                        let flipped = case T.unpack (fxToken fx) of
                                c : rest -> (if c == '0' then '1' else '0') : rest
                                [] -> []
                            strange = [if arg == T.unpack (fxToken fx) then flipped else arg | arg <- line fx (ByKeyFile (fxKeyFile fx))]
                        parsed <- parseInstructions strange
                        either (const False) (const True) parsed `shouldBe` True
                        ran <- runScripted strange
                        ranSeen ran `shouldBe` []
                        ranCode ran `shouldBe` ExitFailure 10
                        fmap (isInfixOf "registry-unresolved") (receiptField "reason" (ranOut ran)) `shouldBe` Just True
                        fmap (isInfixOf "is not the fixture's") (receiptField "reason" (ranOut ran)) `shouldBe` Just True
                        ranErr ran `shouldSatisfy` (not . isInfixOf "registry-unresolved")
        describe "the typed signer at the Koios opener (production parsing, real boundary)" $ do
            it "RED: --signing-key: Singular's Signer, SignerKeyFile <path>, with the provider inputs" $
                withFixture $ \fx -> do
                    ran <- run fx (ByKeyFile (fxKeyFile fx))
                    map seenSigner (ranSeen ran) `shouldBe` [Just (SignerKeyFile (fxKeyFile fx))]
                    map (\s -> (seenUrl s, seenMagic s)) (ranSeen ran) `shouldBe` [("http://koios.invalid", 42)]
            it "RED: --vault with --passphrase-fd: the vault and its descriptor as parsed, or the vault opened (corroboration only; the parse-stage equality above carries the path and the descriptor)" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    ran <- run fx (ByVault (fxVault fx) descriptor)
                    let unopened = Just (SignerVault (fxVault fx) (Just descriptor) Nothing Nothing)
                        opened = Just (SignerVaultOpened (OpenedVault (walletFromSignKey 42 keyA)))
                    map seenSigner (ranSeen ran) `shouldSatisfy` (\seen -> seen == [unopened] || seen == [opened])
            describe "--wallet-address with --bundle" $ do
                it "RED: the nominal run: exactly SignerExternal <the payer> <the bundle path>, with the provider inputs" $
                    withFixture $ \fx -> do
                        ran <- run fx (ByBundle testnetPayer (freshBundle fx))
                        map seenSigner (ranSeen ran) `shouldBe` [external testnetPayer (freshBundle fx)]
                        map seenPayer (ranSeen ran) `shouldBe` [testnetPayer]
                        map (\s -> (seenUrl s, seenMagic s)) (ranSeen ran) `shouldBe` [("http://koios.invalid", 42)]
                it "RED: wrong-address control: the nominal run first, then a different valid payment-key address with the same path, which is that address and not the nominal one" $
                    withFixture $ \fx -> do
                        nominal <- run fx (ByBundle testnetPayer (freshBundle fx))
                        map seenSigner (ranSeen nominal) `shouldBe` [external testnetPayer (freshBundle fx)]
                        changed <- run fx (ByBundle keyAAddress (freshBundle fx))
                        map seenSigner (ranSeen changed) `shouldBe` [external keyAAddress (freshBundle fx)]
                        map seenSigner (ranSeen changed) `shouldNotBe` map seenSigner (ranSeen nominal)
                it "RED: wrong-path control: the nominal run first, then the same address with a different path, which is that path and not the nominal one" $
                    withFixture $ \fx -> do
                        nominal <- run fx (ByBundle testnetPayer (freshBundle fx))
                        map seenSigner (ranSeen nominal) `shouldBe` [external testnetPayer (freshBundle fx)]
                        changed <- run fx (ByBundle testnetPayer (fxOut fx </> "other.bundle"))
                        map seenSigner (ranSeen changed) `shouldBe` [external testnetPayer (fxOut fx </> "other.bundle")]
                        map seenSigner (ranSeen changed) `shouldNotBe` map seenSigner (ranSeen nominal)
        describe "the removed spellings are refused by the shared reader's own diagnostic, one at a time, each against a control line that parses" $
            forM_ [("--signing-key-file", "payment.skey", "is not a flag ckeri reads"), ("--funding-address", T.unpack testnetPayer, "is not a flag ckeri reads"), ("--timeout-seconds", "5", "is not a flag ckeri reads"), ("--node-socket", "node.socket", "was removed")] $ \(option, value, diagnostic) ->
                it ("RED: " <> option) $
                    withFixture $ \fx -> do
                        let valid = line fx (ByKeyFile (fxKeyFile fx))
                        control <- parseInstructions valid
                        either (\errors -> "refused: " <> show errors) (const "accepted") control `shouldBe` "accepted"
                        parseInstructions (valid <> [option, value]) >>= (`shouldSatisfy` (\text -> option `isInfixOf` text && diagnostic `isInfixOf` text)) . refusalText
        describe "the refusals of the shared reader and of the entry, carried forward (RED: today the production parser refuses the line for another reason)" $ do
            let refusedWith extra text =
                    withFixture $ \fx -> do
                        parseInstructions (entryArgs entry fx <> extra <> providerArgs) >>= (`shouldSatisfy` isInfixOf text) . refusalText
            it "RED: no signer: Singular's no-signer refusal" $
                refusedWith [] "partially configured write: no signer"
            it "RED: a key file and a vault" $
                withFixture $ \fx ->
                    parseInstructions (entryArgs entry fx <> ["--signing-key", fxKeyFile fx, "--signing-key-vault", fxVault fx] <> providerArgs)
                        >>= (`shouldSatisfy` isInfixOf "Unrecognised args: --signing-key-vault") . refusalText
            it "RED: a key file and an address" $
                withFixture $ \fx ->
                    parseInstructions (entryArgs entry fx <> ["--signing-key", fxKeyFile fx, "--wallet-address", T.unpack testnetPayer, "--bundle", freshBundle fx] <> providerArgs)
                        >>= (`shouldSatisfy` isInfixOf "--wallet-address cannot be combined with --signing-key: a write takes exactly one signer") . refusalText
            it "RED: a vault and an address" $
                withFixture $ \fx ->
                    parseInstructions (entryArgs entry fx <> ["--signing-key-vault", fxVault fx, "--wallet-address", T.unpack testnetPayer, "--bundle", freshBundle fx] <> providerArgs)
                        >>= (`shouldSatisfy` isInfixOf "--signing-key-vault cannot be combined with --wallet-address: a write takes exactly one signer") . refusalText
            it "RED: a bundle beside a key file, or beside a vault, without the signer's address" $
                withFixture $ \fx -> do
                    withKey <- parseInstructions (entryArgs entry fx <> ["--signing-key", fxKeyFile fx, "--bundle", freshBundle fx] <> providerArgs)
                    refusalText withKey `shouldSatisfy` isInfixOf "--bundle is meaningless without --wallet-address: name the signer too"
                    withVault <- parseInstructions (entryArgs entry fx <> ["--signing-key-vault", fxVault fx, "--bundle", freshBundle fx] <> providerArgs)
                    refusalText withVault `shouldSatisfy` isInfixOf "--bundle is meaningless without --wallet-address: name the signer too"
            it "RED: a descriptor without a vault" $
                withFixture $ \fx ->
                    parseInstructions (entryArgs entry fx <> ["--signing-key", fxKeyFile fx, "--passphrase-fd", "3"] <> providerArgs)
                        >>= (`shouldSatisfy` isInfixOf "Unrecognised args: --passphrase-fd 3") . refusalText
            it "RED: an address that pays a script is refused with signerAddress's own words" $
                withFixture $ \fx -> do
                    let scriptAddress = "addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822"
                        words' = fromLeft "" (signerAddress 42 scriptAddress)
                    words' `shouldSatisfy` (/= "")
                    parseInstructions (entryArgs entry fx <> signerArgs (ByBundle scriptAddress (freshBundle fx)) <> providerArgs)
                        >>= (`shouldSatisfy` isInfixOf words') . refusalText
            it "RED: a vault beside a key file is refused before the vault is opened: the descriptor's line is still on it" $
                withFixture $ \fx -> withDescriptor $ \descriptor -> do
                    refused <- parseInstructions (entryArgs entry fx <> ["--signing-key", fxKeyFile fx, "--signing-key-vault", fxVault fx, "--passphrase-fd", show descriptor] <> providerArgs)
                    refusalText refused `shouldSatisfy` isInfixOf "Unrecognised args: --signing-key-vault"
                    still <- try @IOException (lineOn descriptor)
                    either (const Nothing) Just still `shouldBe` Just rightPassphrase
            it "RED: a bundle path that exists is refused before the opener, its bytes kept and nothing else created" $
                withFixture $ \fx -> do
                    let taken = fxOut fx </> "taken.bundle"
                    BS.writeFile taken "bytes of an earlier bundle"
                    listedBefore <- listDirectory (fxOut fx)
                    ran <- run fx (ByBundle testnetPayer taken)
                    ranCode ran `shouldBe` ExitFailure 10
                    ranOut ran `shouldSatisfy` isInfixOf (taken <> " already exists")
                    ranErr ran `shouldBe` ""
                    ranSeen ran `shouldBe` []
                    BS.readFile taken >>= (`shouldBe` "bytes of an earlier bundle")
                    listDirectory (fxOut fx) >>= (`shouldBe` listedBefore)
        describe "the network: the shared reader's rule by magic, and the kept address check" $ do
            forM_ ["a key file", "a vault", "an external signer"] $ \source ->
                it ("RED: the shared reader refuses the main-network magic for " <> source <> ", with its own text") $
                    withFixture $ \fx -> withDescriptor $ \descriptor -> do
                        let route = case source of
                                "a key file" -> ByKeyFile (fxKeyFile fx)
                                "a vault" -> ByVault (fxVault fx) descriptor
                                _ -> ByBundle testnetPayer (freshBundle fx)
                        parsed <- parseInstructions (entryArgs entry fx <> signerArgs route <> ["--koios-url", "http://koios.invalid", "--network-magic", "764824073"])
                        refusalText parsed `shouldSatisfy` isInfixOf "mainnet is not supported"
            it "RED: a main-network payment-key address on a test magic is refused by the shared reader, in its words naming --wallet-address and --network-magic" $
                withFixture $ \fx -> do
                    parsed <- parseInstructions (line fx (ByBundle mainnetPayer (freshBundle fx)))
                    refusalIsExact (line fx (ByBundle mainnetPayer (freshBundle fx))) parsed
            it "RED: and the shipped route ends there: the command is not run, no bundle written, nothing created" $
                withFixture $ \fx -> do
                    listedBefore <- treeOf (takeDirectory (fxOut fx))
                    entered <- newIORef False
                    refused <- try @IOException (runWith (const (enteringWriters entered)) (line fx (ByBundle mainnetPayer (freshBundle fx))))
                    either show (const "the command went on") refused `shouldSatisfy` isInfixOf "not parsed"
                    parseInstructions (line fx (ByBundle mainnetPayer (freshBundle fx))) >>= refusalIsExact (line fx (ByBundle mainnetPayer (freshBundle fx)))
                    readIORef entered >>= (`shouldBe` False)
                    doesPathExist (freshBundle fx) >>= (`shouldBe` False)
                    treeOf (takeDirectory (fxOut fx)) >>= (`shouldBe` listedBefore)
    retiredFoldOptions
    returnKeepsRequest

-- ---------------------------------------------------------------------
-- the supplied-state fold is retired with the node socket
-- ---------------------------------------------------------------------

-- | Every path under a directory, sorted, directories marked: the actual outputs of a command, whatever they are.
treeOf :: FilePath -> IO [FilePath]
treeOf root = sort <$> go ""
  where
    go relative = do
        names <- listDirectory (root </> relative)
        concat
            <$> mapM
                ( \name -> do
                    let path = relative </> name
                    isDirectory <- doesDirectoryExist (root </> path)
                    if isDirectory then ((path <> "/") :) <$> go path else pure [path]
                )
                names

retiredFoldOptions :: Spec
retiredFoldOptions = describe "registry fold: the supplied-state options no longer exist, each isolated against a public-history control line that parses" $
    forM_ [("--request", T.unpack requestText, "is not accepted by"), ("--snapshot", "snapshot.json", "is not a flag ckeri reads"), ("--snapshot-out", "snapshot-out.json", "is not a flag ckeri reads")] $ \(option, value, diagnostic) ->
        it ("RED: " <> option <> " is refused with the shared diagnostic") $
            withFixture $ \fx -> do
                let valid =
                        ["registry", "fold", "--blueprint", fxBlueprint fx]
                            <> registryArgs fx
                            <> ["--pending", T.unpack requestText]
                            <> signerArgs (ByKeyFile (fxKeyFile fx))
                            <> providerArgs
                control <- parseInstructions valid
                either (\errors -> "refused: " <> show errors) (const "accepted") control `shouldBe` "accepted"
                parseInstructions (valid <> [option, value]) >>= (`shouldSatisfy` (\text -> option `isInfixOf` text && diagnostic `isInfixOf` text)) . refusalText

-- | A fresh bundle path, never created by the fixture.
freshBundle :: Fixture -> FilePath
freshBundle fixture = fxOut fixture </> "fresh.bundle"

-- | `--request` leaves fold but stays a flag of `return` (it is retired from fold only).
returnKeepsRequest :: Spec
returnKeepsRequest = describe "registry return keeps --request" $
    it "RED: the line with --request parses for return (the same flag fold no longer takes)" $
        withFixture $ \fx -> do
            let returned =
                    ["registry", "return", "--blueprint", fxBlueprint fx]
                        <> registryArgs fx
                        <> ["--request", T.unpack requestText]
                        <> signerArgs (ByKeyFile (fxKeyFile fx))
                        <> providerArgs
            parsed <- parseInstructions returned
            either (\errors -> "refused: " <> show errors) (const "accepted") parsed `shouldBe` "accepted"
