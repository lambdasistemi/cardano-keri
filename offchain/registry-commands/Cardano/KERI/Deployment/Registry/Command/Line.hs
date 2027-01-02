{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE MultiWayIf #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Line
Description : The command line of the registry and attestation commands, read by Singular's own reader

ckeri is a registry binary in the sense of "Singular.CLI.FlagGroup": the arguments after @registry <verb>@ are not parsed by opt-env-conf. They go
through Singular's reading, composed as "Singular.CLI.Command" composes it for its own binary: the tracing strip, the flat reading over the
common valued flags and the flags the command owns, the provider reader and the write reader, with Singular's refusal type and texts. A refusal is
said as Singular's binary says it: @ckeri: <text>@, then the usage of the command and the @Try@ hint, from a ckeri 'Program' declared for Singular's
renderers, and the status is 2.

The module reads the line and refuses what it cannot read, and builds the settings of the command from the result ('registrySettingsOf').
-}
module Cardano.KERI.Deployment.Registry.Command.Line (
    Verb (..),
    verbName,
    verbGroup,
    registryVerbs,
    attestationVerbs,
    signingVerbs,
    RegistryLine (..),
    RegistryRequest (..),
    readRegistryLine,
    readRegistryLineFrom,
    readRegistryLineIn,
    settingsNameRefusal,
    readRegistryRequestIn,
    ckeriBinary,
    retiredSources,
    refusalLines,
    refusalOutcome,
    refusalExit,
    renderRefusal,
    retiredRefusal,
    RegistrySettings (..),
    registrySettingsOf,
    ckeriProgram,
    ckeriIdentityLine,
    ownFlags,
    traceDefaultStated,
) where

import Cardano.KERI.Deployment.Registry.Addresses (refusedAsAddress, withoutSecrets)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationBurnSettings (..), AttestationMintSettings (..), AttestationPublishSettings (..), AttestationReadSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Common (attestationNameOf, notAnAttestationName)
import Cardano.KERI.Deployment.Registry.Command.Deploy (RegistryDeploySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Overlay (RegistryOverlaySettings (..))
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Retired (retiredName, retiredSentence, retiredVariableNames)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings (..))
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (RegistryRulesPackageSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Use (RegistryUseSettings (..), leadsToAddress)
import Cardano.KERI.Deployment.Registry.Provider (networkTimeNeedsValue, nonEmptyDirectory)
import Control.Applicative ((<|>))
import Control.Monad (forM_, join, unless, when)
import Data.Bifunctor (first)
import Data.Either (isRight)
import Data.List (find, isInfixOf, stripPrefix, (\\))
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe, mapMaybe)
import Data.Text qualified as T
import Data.Version (Version)
import Data.Word (Word32)
import Paths_cardano_keri (version)
import Singular.CLI.Command (CLIError (..), InvocationBinary (..), loadInvocationSourcesFor, readInvocationFrom, refusalHint, renderCLIErrorFor, retiredEnvironment)
import Singular.CLI.Declared (blueprint, nodeShape, registryShape, signerShape, traceFormat, traceLevel, traceTo)
import Singular.CLI.FlagGroup (
    Signer (..),
    commonFlagGroup,
    commonSwitches,
    parseFlagGroup,
    readProviderSettings,
    signerAddress,
    traceFlags,
 )
import Singular.CLI.Options (
    Flag (..),
    Leaf (..),
    Node (..),
    Program (..),
    Raw (..),
    Shape (..),
    defaultConfigFile,
    helpText,
    hintLines,
    identityLine,
    resolvePath,
    switch',
    valued,
 )
import Singular.CLI.RegistryReading (RegistryRefusal (..), completeRegistry)
import Singular.CLI.Sources (Sources (..), configPath, noSources)
import Singular.CLI.Trace (TraceRequest, noTraceRequest)
import Singular.CLI.Version (builtCommit, stampedEnvironment)
import Singular.CLI.WalletMount (walletIdentityLine)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderAddress (shownWord)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Exit (ExitCode (..))
import Text.Read (readMaybe)

-- | The commands this reader reads: those of the registry, and those of the freshness attestation.
data Verb = Deploy | Register | Advance | Lift | Claim | Settle | Fold | Return | Publish | Mint | ReadAttestation | Burn | Overlay | RulesPackage
    deriving stock (Eq, Show, Enum, Bounded)

verbName :: Verb -> String
verbName = \case
    Deploy -> "deploy"
    Register -> "register"
    Advance -> "advance"
    Lift -> "lift"
    Claim -> "claim"
    Settle -> "settle"
    Fold -> "fold"
    Return -> "return"
    Publish -> "publish"
    Mint -> "mint"
    ReadAttestation -> "read"
    Burn -> "burn"
    Overlay -> "overlay"
    RulesPackage -> "rules-package"

-- | The group of the command line a verb is in: @ckeri <group> <verb>@.
verbGroup :: Verb -> String
verbGroup = \case
    Publish -> "attestation"
    Mint -> "attestation"
    ReadAttestation -> "attestation"
    Burn -> "attestation"
    _ -> "registry"

-- | The commands of the registry group.
registryVerbs :: [Verb]
registryVerbs = [verb | verb <- [minBound .. maxBound], verbGroup verb == "registry"]

-- | Whether a command spends, and so takes a signer: every one but the two that only read.
spends :: Verb -> Bool
spends verb = verb `notElem` [ReadAttestation, Overlay, RulesPackage]

-- | The commands that spend.
signingVerbs :: [Verb]
signingVerbs = filter spends [minBound .. maxBound]

-- | The commands of the attestation group.
attestationVerbs :: [Verb]
attestationVerbs = [verb | verb <- [minBound .. maxBound], verbGroup verb == "attestation"]

-- | What a registry command line reads to: the verb, the shared settings, and the flags the command owns, in the order given.
data RegistryLine = RegistryLine
    { lineVerb :: Verb
    , lineProvider :: ProviderSettings
    , lineSigner :: Maybe Signer
    -- ^ the signer a spending command was given; none for the one that reads
    , lineConfirmTimeout :: Maybe Int
    , lineTrace :: TraceRequest
    -- ^ the tracing the line asked for, validated
    , lineFlags :: [(String, Maybe String)]
    -- ^ every flag the command line carried, tracing flags removed
    }
    deriving stock (Show)

{- | The flags a command owns beyond the common group: its ckeri-owned extras. The common group's flags the command takes (the signer and the provider
flags, and those of the common group it reads under its own meaning) are in 'commonFlagGroup'.
-}
ownFlags :: Verb -> [String]
ownFlags = \case
    Deploy ->
        [ "--release-identity-out"
        , "--reference-record-out"
        , "--registration-cost"
        , "--minimum-tip"
        , "--booking-width"
        , "--max-equivocators"
        , "--reference-lovelace"
        ]
    Register -> ["--kli-export"]
    Advance -> ["--aid", "--rotation-export"]
    Lift -> ["--aid", "--rotation-export"]
    Claim -> ["--aid", "--rotation-export"]
    Settle -> ["--aid"]
    Fold -> ["--pending"]
    Return -> []
    Publish -> ["--attestation-reference-out"]
    Mint -> ["--aid", "--replies", "--attestation-reference"]
    ReadAttestation -> ["--aid"]
    Burn -> ["--token-name", "--attestation-reference"]
    Overlay -> ["--burn-attestation", "--payer", "--overlay-out"]
    RulesPackage -> ["--burn-attestation", "--rules", "--package-out"]

-- | Every valued flag any command owns.
allOwn :: [String]
allOwn = foldr (\v acc -> acc <> (ownFlags v \\ acc)) [] [minBound .. maxBound]

{- | The flags of the common group a command takes under Singular's meaning (the signer and the provider) or its own: the others are refused by
name, as Singular's binary refuses a flag the command does not accept.
-}
commonTaken :: Verb -> [String]
commonTaken verb =
    [ "--koios-url"
    , "--koios-token-file"
    , "--network-time"
    , "--network-magic"
    , "--blueprint"
    ]
        <> [flag | spends verb, flag <- ["--signing-key", "--signing-key-vault", "--vault-identity", "--wallet-address", "--bundle", "--passphrase-fd"]]
        <> case verb of
            Deploy -> ["--process-time"]
            Register -> ["--deposit"] <> registrySelectors
            Return -> ["--request"] <> registrySelectors
            Advance -> registrySelectors
            Lift -> registrySelectors
            Claim -> registrySelectors
            Settle -> registrySelectors
            Fold -> registrySelectors
            Publish -> registrySelectors
            Mint -> registrySelectors
            ReadAttestation -> registrySelectors
            Burn -> registrySelectors
            Overlay -> registrySelectors
            RulesPackage -> registrySelectors

-- | How the commands that act on a registry name it, in Singular's own spellings: its address, or its state token with the network.
registrySelectors :: [String]
registrySelectors = ["--registry", "--state-token"]

{- | What ckeri tells the shared invocation reader about itself: its program (the standing settings its commands declare, which the environment and the
configuration file may give as Singular's own commands' do), the valued flags and the switches it reads, and the sources it has retired, each refused by
name as a removed setting.
-}
ckeriBinary :: InvocationBinary
ckeriBinary =
    InvocationBinary
        { binaryProgram = ckeriProgram
        , binaryValued = commonFlagGroup <> allOwn <> traceFlags <> ["--config", "--wallet-config"]
        , binarySwitches = commonSwitches <> ["--version", "--replace", "--yes"]
        , binaryRetiredEnvironment = retiredSources
        }

-- | The environment variables the registry commands used to read, and those Singular retired: the commands read the shared wallet settings, so these are refused by name rather than ignored.
retiredSources :: [String]
retiredSources = retiredVariableNames <> retiredEnvironment

{- | Read the arguments of a registry command line in Singular's packaged order, over the sources given: the line is read, the sources are
checked against it and applied, the tracing values are judged, a retired variable is refused by name, then the command is read.
-}
readRegistryLineFrom :: Sources -> [String] -> Either CLIError RegistryLine
readRegistryLineFrom sources args = do
    -- a removed flag is refused by name before the line is read: the reader would take it for a flag it does not read
    forM_ (retiredName [] args) (Left . RemovedSetting)
    (line, tracing) <- readInvocationFrom ckeriBinary decide (const False) sources args
    pure line{lineTrace = tracing}
  where
    decide (Raw ws flags) = do
        verb <- case ws of
            ["registry", "deploy"] -> Right Deploy
            ["registry", "register"] -> Right Register
            ["registry", "advance"] -> Right Advance
            ["registry", "lift"] -> Right Lift
            ["registry", "claim"] -> Right Claim
            ["registry", "settle"] -> Right Settle
            ["registry", "fold"] -> Right Fold
            ["registry", "return"] -> Right Return
            ["attestation", "publish"] -> Right Publish
            ["attestation", "mint"] -> Right Mint
            ["attestation", "read"] -> Right ReadAttestation
            ["attestation", "burn"] -> Right Burn
            ["registry", "overlay"] -> Right Overlay
            ["registry", "rules-package"] -> Right RulesPackage
            -- a word may be an address pasted out of its flag: it is repeated as Singular repeats one
            _ -> Left (UnknownCommand (map shownWord ws))
        let accepted = commonTaken verb <> ownFlags verb <> ["--yes" | isJust (yesHelp verb)] <> commonSwitches <> ["--config", "--wallet-config"]
        forM_ flags $ \(flag, _) ->
            unless (flag `elem` accepted) $
                Left (BadValue flag ("is not accepted by " <> verbGroup verb <> " " <> verbName verb))
        -- the directory of the network time is a named directory or nothing: an empty one, from the option, the variable or the configuration file (the line is read after
        -- the sources filled it), is refused by name before any file is read, by the rule that every provider command of ckeri shares
        forM_ [directory | ("--network-time", Just directory) <- flags] $ \directory ->
            either (const (Left (BadValue "--network-time" networkTimeNeedsValue))) (const (Right ())) (nonEmptyDirectory directory)
        -- the commands that act on a registry read the registry as Singular's commands read it: the address, or the token and the network,
        -- completed once before the other flags are read, a token beside an address that names another registry refused, none at all refused
        named <-
            if verb == Deploy
                then Right flags
                else do
                    completed <- first registryBad (completeRegistry [] flags)
                    case lookup "--state-token" completed of
                        Just (Just _) -> Right completed
                        _ -> Left (MissingFlag "--state-token")
        if not (spends verb)
            then readOnlyLine verb named
            else
                first (shortNetworkRefusal named) $
                    parseFlagGroup
                        MissingFlag
                        BadValue
                        UnsafeSettings
                        (\provider signer confirm -> RegistryLine verb provider (Just signer) confirm noTraceRequest named)
                        (sourceEnvironment sources)
                        named

-- | The line of a command that spends nothing: the provider and no signer. The main network is refused as it is for a write, before anything is read.
readOnlyLine :: Verb -> [(String, Maybe String)] -> Either CLIError RegistryLine
readOnlyLine verb named = do
    provider <- readProviderSettings MissingFlag BadValue named
    when (providerMagic provider == 764824073) $
        Left (UnsafeSettings "mainnet is not supported")
    pure (RegistryLine verb provider Nothing Nothing noTraceRequest named)

{- | A line read with no environment and no configuration file: what the line itself says. The shipped command reads its sources through
'readRegistryLineIn'; the examples that name only the line use this.
-}
readRegistryLine :: [String] -> Either CLIError RegistryLine
readRegistryLine = readRegistryLineFrom (noSources [])

{- | A line read with the environment and the configuration file it names, as Singular's own commands read theirs: a setting the line leaves out
is given by the environment, then by the file, and a retired variable is refused by name.
-}
readRegistryLineIn :: [(String, String)] -> [String] -> IO (Either CLIError RegistryLine)
readRegistryLineIn environment args = do
    sources <- loadInvocationSourcesFor ckeriBinary environment args
    pure (withEnvironmentConfig environment . withEnvironmentRules environment . withEnvironmentBlueprint environment <$> readRegistryLineFrom sources args)

-- | What a registry command line asks for: a page to print, or a line to run.
data RegistryRequest
    = -- | the page of a request for help or for the version: the answer, with nothing run
      AskedHelp String
    | -- | a line the command is read from
      RunLine RegistryLine
    | -- | @ckeri registry use@, which reads no chain and takes no signer
      RunUse RegistryUseSettings
    deriving stock (Show)

{- | The shipped command's reading of a registry command line. A request for help (@--help@, @-h@) or for the version (@--version@) is answered before any source is read: no configuration file is opened, no
variable is consulted, and nothing of the line but the request matters, as in Singular's own binary. Every other line is read by 'readRegistryLineIn'.
-}
readRegistryRequestIn :: [(String, String)] -> [String] -> IO (Either CLIError RegistryRequest)
readRegistryRequestIn environment args = case askedFor args of
    Just page -> pure (Right (AskedHelp page))
    Nothing -> case retiredRefusal environment args of
        Just refused -> pure (Left refused)
        Nothing ->
            settingsNameRefusal environment args >>= \case
                Just refused -> pure (Left refused)
                Nothing -> case readUse environment args of
                    Just used -> pure (RunUse <$> used)
                    Nothing -> fmap RunLine <$> readRegistryLineIn environment args

{- | The refusal of a settings file named by an address, or by a link that leads to one, for every command that reads a
settings file. The name is the one @--config@ gives among these words, else the one @SINGULAR_CONFIG@ holds, else
@singular.json@; a command with no @--config@ is given no words. It opens no file and says nothing of the address.
-}
settingsNameRefusal :: [(String, String)] -> [String] -> IO (Maybe CLIError)
settingsNameRefusal environment args = do
    byFlag <- or <$> mapM (refusedAsAddress "") typed
    byVariable <- if null typed then maybe (pure False) (refusedAsAddress "") variable else pure False
    if
        | byFlag -> refused "--config"
        | byVariable -> refused "SINGULAR_CONFIG"
        | otherwise -> firstLeading (if null typed then [fromMaybe defaultConfigFile variable] else typed)
  where
    refused name = pure (Just (BadValue name "names an address, not a settings file"))
    typed = configsOf args
    variable = configPath environment (Raw [] [])
    -- read from the words themselves, so that a line refused for anything else is judged too
    configsOf = \case
        "--config" : path : rest -> path : configsOf rest
        word : rest -> maybe id (:) (stripPrefix "--config=" word) (configsOf rest)
        [] -> []
    firstLeading = \case
        [] -> pure Nothing
        path : rest ->
            leadsToAddress path >>= \leads ->
                if leads then pure (Just (BadValue path "is a link that leads to an address")) else firstLeading rest

{- | The settings of @ckeri registry use@, when the line is one. It takes no chain and no signer, and no file or variable fills it: of its
surroundings it reads only the name of the settings file, so a file that does not exist yet is no refusal.
-}
readUse :: [(String, String)] -> [String] -> Maybe (Either CLIError RegistryUseSettings)
readUse environment args = case readInvocationFrom ckeriBinary Right (const False) (noSources stampedOnly) args of
    Right (raw@(Raw ["registry", "use"] _), tracing) -> Just (traceRefused tracing >> settings raw)
    _ -> Nothing
  where
    refuse flag = Left (BadValue flag "is not accepted by registry use")
    traceRefused tracing = unless (tracing == noTraceRequest) $ refuse (fromMaybe "--trace" (find (`elem` traceFlags) args))
    settings raw@(Raw _ flags) = do
        forM_ flags $ \(flag, _) -> unless (flag `elem` ["--state-token", "--replace", "--config"]) $ refuse flag
        spelling <- maybe (Left (MissingFlag "--state-token")) Right (join (lookup "--state-token" flags))
        token <- first (BadValue "--state-token" . T.unpack) (parseStateToken (T.pack spelling))
        pure
            RegistryUseSettings
                { ruStateToken = token
                , ruSettingsFile = fromMaybe defaultConfigFile (configPath environment raw)
                , ruReplace = isJust (lookup "--replace" flags)
                }

{- | The page a line asks for, if it asks for one: the help page of the command or group it names (the nearest group when it names none that exists) for @--help@ or @-h@, the identity line for
@--version@. The line is read over no source; a line that cannot be read, or that asks for neither, is left to the full reading.
-}
askedFor :: [String] -> Maybe String
askedFor args = case readInvocationFrom ckeriBinary decide isJust (noSources stampedOnly) args of
    Right (page, _) -> page
    Left _ -> Nothing
  where
    decide (Raw ws flags)
        | any ((`elem` ["--help", "-h"]) . fst) flags = Right (Just (helpText ckeriProgram stampedOnly (fst (resolvePath ckeriProgram ws))))
        | any ((== "--version") . fst) flags = Right (Just (ckeriIdentityLine version <> "\n" <> walletIdentityLine <> "\n"))
        | otherwise = Right Nothing

{- | The blueprint of a line that names none by flag, by SINGULAR_BLUEPRINT or by the configuration file is the file CKERI_BLUEPRINT names: the
sources of Singular's reader come first, so a setting already given is never replaced, and the packaged command's own default of that variable stays the last resort.
-}
withEnvironmentBlueprint :: [(String, String)] -> RegistryLine -> RegistryLine
withEnvironmentBlueprint environment line = case (join (lookup "--blueprint" (lineFlags line)), lookup "CKERI_BLUEPRINT" environment) of
    (Nothing, Just path) | not (null path) -> line{lineFlags = lineFlags line <> [("--blueprint", Just path)]}
    _ -> line

-- | The folder of the shipped rules of a line that names none by flag is the one CKERI_RULES names; the packaged command exports it, as it exports CKERI_BLUEPRINT.
withEnvironmentRules :: [(String, String)] -> RegistryLine -> RegistryLine
withEnvironmentRules environment line = case (join (lookup "--rules" (lineFlags line)), lookup "CKERI_RULES" environment) of
    (Nothing, Just path) | not (null path), lineVerb line == RulesPackage -> line{lineFlags = lineFlags line <> [("--rules", Just path)]}
    _ -> line

-- | The settings file of a deploy that names none by flag is the one SINGULAR_CONFIG names, where it records the registry it makes.
withEnvironmentConfig :: [(String, String)] -> RegistryLine -> RegistryLine
withEnvironmentConfig environment line = case configPath environment (Raw [] (lineFlags line)) of
    Just path | lineVerb line == Deploy, isNothing (lookup "--config" (lineFlags line)) -> line{lineFlags = lineFlags line <> [("--config", Just path)]}
    _ -> line

-- | What a refused line ends with: the exit status of the class Singular gives a refused command line, and the lines printed.
refusalOutcome :: [String] -> CLIError -> (ExitCode, [String])
refusalOutcome args err = (refusalExit, refusalLines args err)

-- | The exit status of a refused registry command line: the class Singular gives a command line it refuses.
refusalExit :: ExitCode
refusalExit = ExitFailure 2

-- | The first removed name a command line holds, as the refusal that names it: the names of ckeri, and those Singular retired.
retiredRefusal :: [(String, String)] -> [String] -> Maybe CLIError
retiredRefusal environment args =
    RemovedSetting <$> (retiredName environment args <|> listToMaybe [name | name <- retiredEnvironment, isJust (lookup name environment)])

-- | A refusal said as Singular says it, except a removed name, which says what replaces it in the words of ckeri.
renderRefusal :: CLIError -> String
renderRefusal = \case
    RemovedSetting name | Just sentence <- retiredSentence name -> sentence
    err -> renderCLIErrorFor "ckeri" err

-- | A refusal as Singular's binary prints it: the text behind the program name, then the hints the command line earns.
refusalLines :: [String] -> CLIError -> [String]
refusalLines args err =
    map (withoutSecrets args) $
        ("ckeri: " <> renderRefusal (givenTwice args err)) : elsewhere <> blueprintVariableHint err <> hintLines ckeriProgram args
  where
    -- where else a missing setting may be given; registry use reads its line alone, so it is offered nowhere else
    elsewhere
        | ["registry", "use"] `isInfixOf` args = []
        | otherwise = refusalHint err

{- | The shared wallet reading takes a setting once and names a second one as words it did not read, with its value. An option the line holds twice is said
as that, with no value; any other such refusal, two signers among them, stands.
-}
givenTwice :: [String] -> CLIError -> CLIError
givenTwice args = \case
    ConfigRefused why
        | Just (name : _) <- words <$> stripPrefix "Unrecognised args: " why
        , length [() | argument <- args, takeWhile (/= '=') argument == name] > 1 ->
            BadValue name "is given twice: give it once"
    err -> err

{- | The line every help page of ckeri opens with and the first row of @ckeri --version@: the version given and the commit stamped into
the executable, or @unknown@ in a build nobody stamped.
-}
ckeriIdentityLine :: Version -> String
ckeriIdentityLine release = identityLine ckeriProgram{programVersion = release} stampedOnly

-- | The environment the identity line reads: the stamped commit and nothing of the person's, so no variable changes what a build says it is.
stampedOnly :: [(String, String)]
stampedOnly = stampedEnvironment builtCommit []

-- | A missing blueprint also names the variable ckeri reads it from.
blueprintVariableHint :: CLIError -> [String]
blueprintVariableHint = \case
    MissingFlag "--blueprint" -> ["ckeri also reads the blueprint from the variable CKERI_BLUEPRINT."]
    MissingFlag "--rules" -> ["ckeri also reads the folder of the rules from the variable CKERI_RULES."]
    _ -> []

{- | ckeri's registry commands, declared for Singular's renderers and its sources: the name, the groups and their commands with the settings they
take, built from Singular's own declarations of the shared settings so that a flag reads the same, and has the same environment variable and
configuration key, as in Singular's commands.
-}
ckeriProgram :: Program
ckeriProgram =
    Program
        { programName = "ckeri"
        , programSummary = "Register and rotate KERI identities on Cardano."
        , programVersion = version
        , programNodes =
            [ Group "registry" "Create and use a registry of KERI identities" [] (map leaf registryVerbs <> [useLeaf])
            , Group "attestation" "Attest the freshness of a checkpoint, and read, and burn, the attestations" [] (map leaf attestationVerbs)
            ]
        , programFooter = []
        }
  where
    leaf verb =
        Runs
            Leaf
                { leafName = verbName verb
                , leafSummary = summary verb
                , leafDescription = described verb
                , leafShape = Each (([signerShape | spends verb]) <> [nodeShape, Takes blueprint] <> [registryShape | verb /= Deploy] <> map (own verb) (ownShapes verb) <> [Takes (switch' "--yes" said) | Just said <- [yesHelp verb]] <> [tracingShape])
                , leafWord = Nothing
                , leafEnvironment = []
                , leafExamples =
                    ["ckeri registry " <> verbName verb <> " --aid \"$AID\" --rotation-export rotation.cesr --signing-key-vault alice.vault" | verb `elem` [Lift, Claim]]
                        <> ["ckeri registry settle --aid \"$AID\" --signing-key-vault alice.vault" | verb == Settle]
                , leafNotes = notes verb
                }
    useLeaf =
        Runs
            Leaf
                { leafName = "use"
                , leafSummary = "Record a registry's state token in the settings file"
                , leafDescription =
                    [ "Writes state-token to the settings file, so that the commands after it need no --state-token."
                    , "The file is the one --config names, else SINGULAR_CONFIG, else singular.json in the current folder."
                    , "It is created when there is none, and its other keys stay. No chain is read and nothing is signed."
                    ]
                , leafShape =
                    Each
                        [ Needs (valued "--state-token" "POLICY.NAME" "The registry, by the state token its deploy printed")
                        , Takes (switch' "--replace" "Replace the other registry the file names; without it such a file is not changed")
                        ]
                , leafWord = Nothing
                , leafEnvironment = []
                , leafExamples = ["ckeri registry use --state-token POLICY.NAME"]
                , leafNotes = ["Exit status 0: the file names the registry. Exit status 10: the file was not written, and the message says why."]
                }
    notes verb =
        ["With --signing-key-vault the passphrase is asked for at the terminal, once, with the echo off; --passphrase-fd N reads it from a descriptor, for scripts." | spends verb]
            <> ["--blueprint is the compiled validators (plutus.json) of the release; when it is not given the variable CKERI_BLUEPRINT names it."]
            <> ["Once the registry is on the chain its state token is written to the settings file (--config, else SINGULAR_CONFIG, else singular.json here), where the next commands read it; a file that names another registry is not changed." | verb == Deploy]
    described = \case
        Advance -> ["If a claim is open on the checkpoint, an accepted advance refutes it, and the wallet that sends it is", "paid part of the claim's stake. On a suspended checkpoint use ckeri registry lift."]
        Lift ->
            [ "Lift a suspension with the rotation it was settled on, once that rotation has its receipts."
            , "No other rotation can. The checkpoint moves to it and can be relied on again. The wallet that"
            , "sends it puts the freeze bond (5 ADA on a release registry) back into the checkpoint, and is"
            , "paid the premium when the checkpoint's pool holds it. Anyone can do it, at any time."
            ]
        Claim ->
            [ "Open a claim on a checkpoint: a later rotation exists that the registry cannot follow."
            , "It locks the registry's stake (22 ADA on a release registry). If nobody refutes the claim in the"
            , "registry's window (7 days), anyone can settle it: the checkpoint is suspended, and you are paid"
            , "the stake and the checkpoint's freeze bond (5 ADA). If somebody refutes it you lose the stake."
            , "From this moment nobody should rely on the checkpoint's keys. While your claim is open,"
            , "ckeri registry advance can refute it."
            ]
        Settle ->
            [ "Settle a claim that nobody refuted in time. The checkpoint is suspended. Anyone can send"
            , "it and pays only the fee; the stake and the freeze bond go to the claimant, not to you."
            , "Before the time has come it says how long is left and sends nothing."
            , "Under the rules package of ckeri registry rules-package it passes only when the claimant signs it."
            ]
        _ -> []
    summary = \case
        Deploy -> "Create a fresh registry"
        Register -> "Book a registration"
        Advance -> "Advance a live checkpoint"
        Lift -> "Lift a suspension of a checkpoint"
        Claim -> "Open a claim on a checkpoint"
        Settle -> "Settle a claim nobody refuted"
        Fold -> "Fold booked registrations, from public history"
        Return -> "Return a booked request after its deadline"
        Publish -> "Publish the attestation policy as a reference script"
        Mint -> "Mint the attestation of the replies of an identifier's witnesses"
        ReadAttestation -> "Read the attestations of an identifier's checkpoint"
        Burn -> "Burn an attestation the wallet holds"
        Overlay -> "Write the rule checker's overlay of a registry"
        RulesPackage -> "Write the rule set package of a registry, the same for every signer, for the wallet"
    own verb = \case
        (True, name) | verb == Lift, Just (metavar, said) <- lookup name liftOptions -> Needs (valued name metavar said)
        (True, name) | verb == Claim, Just (metavar, said) <- lookup name claimOptions -> Needs (valued name metavar said)
        (True, "--aid") | verb == Settle -> Needs (valued "--aid" "AID" "the identifier whose claim is settled")
        (True, name) -> Needs (valued name "VALUE" "")
        (False, name) | Just (metavar, said) <- lookup name optionalFiles -> Takes (valued name metavar said)
        (False, name) -> Takes (valued name "VALUE" "")
    -- Singular's own declaration of the three trace controls, with the one default these commands differ in: what a terminal says when no flag is given ('withCommandTracing')
    tracingShape = Each [Takes traceLevel{flagDefault = Just traceDefaultStated}, Takes traceTo, Takes traceFormat]

-- | What the help of @registry lift@ says of its two options.
liftOptions :: [(String, (String, String))]
liftOptions =
    [ ("--aid", ("AID", "the identifier whose checkpoint is suspended"))
    , ("--rotation-export", ("FILE", "a KERI export that holds the rotation and its witnesses' receipts"))
    ]

-- | What the help of @registry claim@ says of its two valued options.
claimOptions :: [(String, (String, String))]
claimOptions =
    [ ("--aid", ("AID", "the identifier whose checkpoint is claimed"))
    , ("--rotation-export", ("FILE", "your KERI export, with the rotation; its receipts are not needed"))
    ]

-- | The commands that ask a question, each with what its help says of the flag that answers it.
yesHelp :: Verb -> Maybe String
yesHelp = \case
    Register -> Just "Book although a booking is already pending for the identifier, without being asked"
    Claim -> Just "open the claim without the question"
    _ -> Nothing

-- | What the help of every registry command states as the default of @--trace@.
traceDefaultStated :: String
traceDefaultStated = "off; on a terminal, one line for each transaction sent; from a vault, one line before they are sent"

-- | The options that name a file the deploy writes only when asked: the metavariable and what the help says of the option, which is that it is optional and what happens without it.
optionalFiles :: [(String, (String, String))]
optionalFiles =
    [ ("--release-identity-out", ("FILE", "Write the release identity to FILE, which must not exist; without it no file is written and the receipt holds the identity under releaseIdentity (a deploy staged with --bundle writes no file and its receipt holds neither this nor the record; it names the registry under expected)"))
    , ("--reference-record-out", ("FILE", "Write the reference-output record to FILE, which must not exist; without it no file is written and the receipt holds the record under referenceOutputs (a deploy staged with --bundle writes no file and its receipt holds neither this nor the identity)"))
    ]

-- | The flags a command owns, each with whether the command needs it.
ownShapes :: Verb -> [(Bool, String)]
ownShapes = \case
    Deploy ->
        [(True, "--registration-cost"), (True, "--minimum-tip"), (True, "--process-time"), (True, "--booking-width"), (True, "--max-equivocators")]
            <> [(False, "--release-identity-out"), (False, "--reference-record-out"), (False, "--reference-lovelace")]
    Register -> [(True, "--kli-export"), (False, "--deposit")]
    Advance -> [(True, "--aid"), (True, "--rotation-export")]
    Lift -> [(True, "--aid"), (True, "--rotation-export")]
    Claim -> [(True, "--aid"), (True, "--rotation-export")]
    Settle -> [(True, "--aid")]
    Fold -> [(False, "--pending")]
    Return -> [(True, "--request")]
    Publish -> [(True, "--attestation-reference-out")]
    Mint -> [(True, "--aid"), (True, "--replies"), (True, "--attestation-reference")]
    ReadAttestation -> [(True, "--aid")]
    Burn -> [(True, "--token-name"), (True, "--attestation-reference")]
    Overlay -> [(True, "--overlay-out"), (False, "--burn-attestation"), (False, "--payer")]
    RulesPackage -> [(True, "--package-out"), (False, "--burn-attestation"), (False, "--rules")]

{- | An external signer's address must be of the network of the run: the shared reader refuses one of the other kind of network in a longer
sentence, and ckeri says it in its own short one. The reader refuses the main-network magic before it looks at the address, so the other kind here
is the main network. Any other refusal is the reader's. Key-file and vault routes derive their address from the wallet and have nothing to check.
-}
shortNetworkRefusal :: [(String, Maybe String)] -> CLIError -> CLIError
shortNetworkRefusal flags = \case
    BadValue "--wallet-address" _
        | Right provider <- readProviderSettings MissingFlag BadValue flags
        , Just (Just address) <- lookup "--wallet-address" flags
        , Left _ <- signerAddress (providerMagic provider) (T.pack address)
        , ofMainNetwork address ->
            BadValue "--wallet-address" (mainNetworkAddress (providerMagic provider) address)
    refusal -> refusal

-- | Whether a text is a payment-key address of the main network, by the reader's own rule asked for the main-network magic.
ofMainNetwork :: String -> Bool
ofMainNetwork = isRight . signerAddress 764824073 . T.pack

-- | What is said of a main-network address given to a run of a test network.
mainNetworkAddress :: Word32 -> String -> String
mainNetworkAddress magic address = address <> " is a main-network address, but --network-magic " <> show magic <> " names a test network"

-- | A registry that cannot be read, in Singular's words.
registryBad :: RegistryRefusal -> CLIError
registryBad = \case
    RegistryMissing flag -> MissingFlag flag
    RegistryBad flag why -> BadValue flag why

-- | The state token a line names, parsed: the line is read by 'readRegistryLineFrom', which has completed and checked it.
lineRegistry :: RegistryLine -> Either CLIError Asset
lineRegistry line = case lookup "--state-token" (lineFlags line) of
    Just (Just spelling) -> first (BadValue "--state-token" . T.unpack) (parseStateToken (T.pack spelling))
    _ -> Left (MissingFlag "--state-token")

-- | The settings of the command a line names: that command's own record, with the provider, and the signer of one that spends, the reader gave.
data RegistrySettings
    = DeploySettingsOf !RegistryDeploySettings
    | RegisterSettingsOf !RegistryRegisterSettings
    | AdvanceSettingsOf !RegistryAdvanceSettings
    | LiftSettingsOf !RegistryAdvanceSettings
    | ClaimSettingsOf !RegistryClaimSettings
    | SettleSettingsOf !RegistrySettleSettings
    | FoldSettingsOf !RegistryFoldSettings
    | ReturnSettingsOf !RegistryReturnSettings
    | PublishSettingsOf !AttestationPublishSettings
    | MintSettingsOf !AttestationMintSettings
    | ReadSettingsOf !AttestationReadSettings
    | BurnSettingsOf !AttestationBurnSettings
    | OverlaySettingsOf !RegistryOverlaySettings
    | RulesPackageSettingsOf !RegistryRulesPackageSettings
    deriving stock (Show, Eq)

{- | The command's settings from the line the shared reader read: its own flags are looked up by name, a required one that is
missing is refused as the reader refuses a missing flag, and a number that is not one is refused naming the flag.
-}
registrySettingsOf :: RegistryLine -> Either CLIError RegistrySettings
registrySettingsOf line = case lineVerb line of
    Deploy ->
        fmap DeploySettingsOf $
            RegistryDeploySettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> optionalInteger "--reference-lovelace"
                <*> pure (value "--release-identity-out")
                <*> pure (value "--reference-record-out")
                <*> requiredInteger "--registration-cost"
                <*> requiredInteger "--minimum-tip"
                <*> requiredInteger "--process-time"
                <*> requiredInteger "--booking-width"
                <*> (fromInteger <$> requiredInteger "--max-equivocators")
                <*> pure (fromMaybe defaultConfigFile (value "--config"))
    Register ->
        fmap RegisterSettingsOf $
            RegistryRegisterSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> required "--kli-export"
                <*> optionalInteger "--deposit"
                <*> pure (isJust (lookup "--yes" (lineFlags line)))
    Advance -> AdvanceSettingsOf <$> rotating
    Lift -> LiftSettingsOf <$> rotating
    Claim -> ClaimSettingsOf <$> (RegistryClaimSettings <$> rotating <*> pure (isJust (lookup "--yes" (lineFlags line))))
    Settle ->
        fmap SettleSettingsOf $
            RegistrySettleSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> fmap T.pack (required "--aid")
    Fold ->
        fmap FoldSettingsOf $
            RegistryFoldSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> pure (map T.pack (mapMaybe (\(name, v) -> if name == "--pending" then v else Nothing) (lineFlags line)))
    Return ->
        fmap ReturnSettingsOf $
            RegistryReturnSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> fmap T.pack (required "--request")
    Publish ->
        fmap PublishSettingsOf $
            AttestationPublishSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> required "--attestation-reference-out"
    Mint ->
        fmap MintSettingsOf $
            AttestationMintSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> fmap T.pack (required "--aid")
                <*> required "--replies"
                <*> required "--attestation-reference"
    ReadAttestation ->
        fmap ReadSettingsOf $
            AttestationReadSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> fmap T.pack (required "--aid")
    Burn ->
        fmap BurnSettingsOf $
            AttestationBurnSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> signerOf line
                <*> pure (lineConfirmTimeout line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> fmap T.pack (required "--token-name")
                <*> required "--attestation-reference"
    Overlay ->
        fmap OverlaySettingsOf $
            RegistryOverlaySettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> burnName
                <*> payerAddress
                <*> required "--overlay-out"
    RulesPackage ->
        fmap RulesPackageSettingsOf $
            RegistryRulesPackageSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineTrace line)
                <*> lineRegistry line
                <*> burnName
                <*> required "--rules"
                <*> required "--package-out"
  where
    rotating =
        RegistryAdvanceSettings
            <$> required "--blueprint"
            <*> pure (lineProvider line)
            <*> signerOf line
            <*> pure (lineConfirmTimeout line)
            <*> pure (lineTrace line)
            <*> lineRegistry line
            <*> fmap T.pack (required "--aid")
            <*> required "--rotation-export"
    value name = join (lookup name (lineFlags line))
    payerAddress = case value "--payer" of
        Nothing -> Right Nothing
        Just text -> case signerAddress (providerMagic (lineProvider line)) (T.pack text) of
            Left why
                | ofMainNetwork text -> Left (BadValue "--payer" (mainNetworkAddress (providerMagic (lineProvider line)) text))
                | otherwise -> Left (BadValue "--payer" why)
            Right address -> Right (Just address)
    burnName = case value "--burn-attestation" of
        Nothing -> Right Nothing
        Just text -> maybe (Left (BadValue "--burn-attestation" notAnAttestationName)) (Right . Just) (attestationNameOf (T.pack text))
    signerOf l = maybe (Left (MissingFlag "--signing-key")) Right (lineSigner l)
    required name = maybe (Left (MissingFlag name)) Right (value name)
    optionalInteger name = case value name of
        Nothing -> Right Nothing
        Just text -> maybe (Left (BadValue name "is not a non-negative integer")) (Right . Just) (nonNegative text)
    requiredInteger name = required name >>= maybe (Left (BadValue name "is not a non-negative integer")) Right . nonNegative
    nonNegative text = case readMaybe text :: Maybe Integer of
        Just n | n >= 0 -> Just n
        _ -> Nothing
