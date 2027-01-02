{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.CLI
Description : Production @ckeri@ command composition

The top-level 'Instructions' parser/dispatcher: the two reads, @status@ and
@checkpoint@, which read the registry through the ledger provider, and the
six registry commands, which Singular's reader reads before opt-env-conf.
-}
module Cardano.KERI.CLI (
    Instructions (..),
    runInstructions,
    runInstructionsWith,
    declaredSwitches,
    parseInstructionsFor,
    runReadLine,
    sharedReadArgs,
    runWalletMount,
    versionRows,
    registryRefusalLines,
    registryRefusalOutcome,
) where

import Cardano.KERI.CLI.Backend (
    ReadSettings (..),
    readSettingsParser,
 )
import Cardano.KERI.CLI.SharedSettings (readCommands, readFlagNames, sharedSettingsArgs)
import Cardano.KERI.Deployment.Registry.Addresses (hidingAddresses, shownArgument, withoutSecrets)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings, runRegistryAdvance)
import Cardano.KERI.Deployment.Registry.Command.Attestation (AttestationBurnSettings, AttestationMintSettings, AttestationPublishSettings, AttestationReadSettings, runAttestationBurn, runAttestationMint, runAttestationPublish, runAttestationRead)
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings, runRegistryClaim)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, productionResolver)
import Cardano.KERI.Deployment.Registry.Command.Deploy (
    RegistryDeploySettings,
    runRegistryDeploy,
 )
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings, runRegistryFold)
import Cardano.KERI.Deployment.Registry.Command.Lift (runRegistryLift)
import Cardano.KERI.Deployment.Registry.Command.Line (
    RegistryRequest (..),
    RegistrySettings (..),
    ckeriBinary,
    ckeriIdentityLine,
    readRegistryRequestIn,
    refusalExit,
    refusalLines,
    registrySettingsOf,
    renderRefusal,
    retiredRefusal,
    settingsNameRefusal,
 )
import Cardano.KERI.Deployment.Registry.Command.Overlay (RegistryOverlaySettings, runRegistryOverlayWith)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener, RegistryReadFlags (..), RegistryReadMode (..), openRegistryProviderRead, registryReadFlagsParser, registryReadMode, runRegistryReadbackOver)
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings, runRegistryRegister)
import Cardano.KERI.Deployment.Registry.Command.Return (RegistryReturnSettings, runRegistryReturn)
import Cardano.KERI.Deployment.Registry.Command.RulesPackage (RegistryRulesPackageSettings, runRegistryRulesPackageWith)
import Cardano.KERI.Deployment.Registry.Command.Settle (RegistrySettleSettings, runRegistrySettle)
import Cardano.KERI.Deployment.Registry.Command.Use (RegistryUseSettings, runRegistryUse)
import Control.Applicative ((<|>))
import Data.List (dropWhileEnd, find, intercalate, isPrefixOf, nub, stripPrefix)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NE
import Data.Maybe (isJust)
import Data.Text qualified as T
import Data.Version (Version)
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs, renderDashed)
import OptEnvConf.Capability (Capabilities, Capability (..), allCapabilities, disableCapability, enableCapability)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Error (ParseError (..), ParseErrorMessage (..), renderErrors)
import OptEnvConf.Main (internalParser)
import OptEnvConf.Parser qualified as Declared
import OptEnvConf.Run (runParserOn)
import OptEnvConf.Setting qualified as Setting
import OptEnvConf.Terminal (getTerminalCapabilitiesFromHandle)
import Singular.CLI.Command (CLIError (..), InvocationBinary (..), refuseRetiredSettings, renderCLIErrorFor)
import Singular.CLI.WalletMount (runWalletTree, walletIdentityLine)
import Singular.Registry.ProviderAddress (shownWord)
import System.Environment (getEnvironment, withArgs)
import System.Exit (ExitCode, exitFailure)
import System.IO (hPutStrLn, stderr)
import Text.Colour (renderChunksText)

data Instructions
    = Status !ReadSettings !RegistryReadFlags
    | Checkpoint !ReadSettings !RegistryReadFlags
    | RegistryDeploy !RegistryDeploySettings
    | RegistryRegister !RegistryRegisterSettings
    | RegistryAdvance !RegistryAdvanceSettings
    | RegistryLift !RegistryAdvanceSettings
    | RegistryClaim !RegistryClaimSettings
    | RegistrySettle !RegistrySettleSettings
    | RegistryFold !RegistryFoldSettings
    | RegistryReturn !RegistryReturnSettings
    | AttestationPublish !AttestationPublishSettings
    | AttestationMint !AttestationMintSettings
    | AttestationRead !AttestationReadSettings
    | AttestationBurn !AttestationBurnSettings
    | RegistryOverlay !RegistryOverlaySettings
    | RegistryRulesPackage !RegistryRulesPackageSettings
    | RegistryUse !RegistryUseSettings
    | -- | the page a registry request for help or for the version asks for, printed as it stands
      RegistryHelp !String

instance Opt.HasParser Instructions where
    settingsParser =
        Opt.withYamlConfig
            ( Opt.optional $
                Opt.filePathSetting
                    [ Opt.option
                    , Opt.long "config-file"
                    , Opt.env "CKERI_CONFIG_FILE"
                    , Opt.help "Path to the ckeri YAML configuration file"
                    ]
            )
            $ Opt.commands
                [ Opt.command
                    "status"
                    "Report an identifier as the registry holds it: its status (checkpoint-live, checkpoint-claimed, checkpoint-suspended, checkpoint-convicted, key-terminal, never-registered or read-unavailable, the last with exit 17 or 18), keys, sequence number, witnesses and fault bound"
                    (Opt.subConfig "status" (Status <$> readSettingsParser <*> registryReadFlagsParser))
                , Opt.command
                    "checkpoint"
                    "Report the status of an identifier and the checkpoint output to spend; unavailable exits 17 (the provider did not give all that is needed) or 18 (what was read contradicts itself)"
                    (Opt.subConfig "checkpoint" (Checkpoint <$> readSettingsParser <*> registryReadFlagsParser))
                , Opt.command
                    "wallet"
                    "Create a vault, pay, sign and submit: the wallet command tree of cardano-wallet-tools, see ckeri wallet --help"
                    (Opt.checkMapIO (\() -> pure (Left "ckeri wallet is run by the wallet library before opt-env-conf; this entry only lists it")) (pure ()))
                , Opt.command
                    "registry"
                    "Operate a registry: deploy, register, advance, lift, claim, settle, fold, return, overlay, rules-package, use; each is read by Singular's reader, see ckeri registry <command>"
                    (Opt.checkMapIO (\() -> pure (Left "ckeri registry <command> is read by Singular's reader before opt-env-conf; this entry only lists it")) (pure ()))
                , Opt.command
                    "attestation"
                    "Attest the freshness of a checkpoint: publish, mint, read, burn; each is read by Singular's reader, see ckeri attestation <command>"
                    (Opt.checkMapIO (\() -> pure (Left "ckeri attestation <command> is read by Singular's reader before opt-env-conf; this entry only lists it")) (pure ()))
                ]

runInstructions :: Instructions -> IO ()
runInstructions = runInstructionsWith openRegistryProviderRead productionResolver

-- | The commands, with the way the registry's provider is opened and the way its deployment is derived from the chain given.
runInstructionsWith :: ProviderReadOpener -> RegistryResolver -> Instructions -> IO ()
runInstructionsWith opener resolver = \case
    Status settings flags -> readRegistry opener resolver flags settings
    Checkpoint settings flags -> readRegistry opener resolver flags settings
    RegistryDeploy settings -> runRegistryDeploy settings
    RegistryRegister settings -> runRegistryRegister settings
    RegistryAdvance settings -> runRegistryAdvance settings
    RegistryLift settings -> runRegistryLift settings
    RegistryClaim settings -> runRegistryClaim settings
    RegistrySettle settings -> runRegistrySettle settings
    RegistryFold settings -> runRegistryFold settings
    RegistryReturn settings -> runRegistryReturn settings
    AttestationPublish settings -> runAttestationPublish settings
    AttestationMint settings -> runAttestationMint settings
    AttestationRead settings -> runAttestationRead settings
    AttestationBurn settings -> runAttestationBurn settings
    RegistryOverlay settings -> runRegistryOverlayWith resolver settings
    RegistryRulesPackage settings -> runRegistryRulesPackageWith resolver settings
    RegistryUse settings -> runRegistryUse settings
    RegistryHelp page -> putStr page

{- | The registry is read through the ledger provider, by the identifier as
signed. Both entry points, @status@ and @checkpoint@, come here. A line that
names no registry is refused by 'registryReadMode'.
-}
readRegistry :: ProviderReadOpener -> RegistryResolver -> RegistryReadFlags -> ReadSettings -> IO ()
readRegistry opener resolver flags settings =
    case registryReadMode flags of
        Left refusal -> dieConcisely refusal
        Right (ReadRegistry token blueprint magic) ->
            runRegistryReadbackOver resolver opener flags{rrNetworkMagic = Just magic} token blueprint (readKoiosUrl settings) (readAid settings)

dieConcisely :: String -> IO a
dieConcisely message = do
    hPutStrLn stderr ("ckeri: " <> message)
    exitFailure

{- | The one entry that reads a command line into 'Instructions', shared by the shipped command and the tests. A line of
the registry commands that spend or read (@registry deploy|register|advance|lift|claim|settle|fold|return@) is read by Singular's reader with ckeri's
declaration, outside opt-env-conf: its refusal comes back as one error carrying the text the reader prints, behind the program
name, with the usage and the hint. Every other line is read by 'readByOptEnvConf', a refusal ckeri says itself carried the same way.
-}
parseInstructionsFor :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseInstructionsFor args = case args of
    group : _ | group `elem` ["registry", "attestation"] -> do
        environment <- getEnvironment
        request <- maybe (readRegistryRequestIn environment args) (pure . Left) (switchValueRefusal args)
        pure (registryInstructions environment args request)
    _ -> do
        shared <- sharedReadArgs args
        case shared of
            Left errors -> pure (Left errors)
            Right readArgs -> either (Left . carried) Right <$> readByOptEnvConf readArgs
  where
    carried (errors, said) = maybe errors (\text -> ParseError Nothing (ParseErrorCheckFailed False text) :| []) said

{- | The line of @checkpoint@, @status@ or of no command, as opt-env-conf reads it, given the arguments 'sharedReadArgs' made of it. A refused line
comes with the library's errors and, where ckeri says the refusal in place of the library, the text it says; the status stays the library's, 1.
'runReadLine' and 'parseInstructionsFor' both read through this.
-}
readByOptEnvConf :: [String] -> IO (Either (NonEmpty ParseError, Maybe String) Instructions)
readByOptEnvConf readArgs = do
    environment <- getEnvironment
    let (capabilities, words') = takeCapabilities readArgs
    parsed <-
        runParserOn
            capabilities
            Nothing
            (Opt.settingsParser :: Opt.Parser Instructions)
            (parseArgs words')
            (EnvMap.parse environment)
            Nothing
    case parsed of
        Right instructions -> pure (Right instructions)
        Left errors -> Left . (,) errors <$> saidByCkeri readArgs errors

{- | The capabilities a line's switches leave, and the line without those switches: opt-env-conf takes them out of a line before it reads the rest, and
ckeri reads a line as it does.
-}
takeCapabilities :: [String] -> (Capabilities, [String])
takeCapabilities = go allCapabilities
  where
    go capabilities = \case
        [] -> (capabilities, [])
        word : rest
            | Just name <- stripPrefix "--settings-capabilities-disable-" word -> go (disableCapability (Capability (T.pack name)) capabilities) rest
            | Just name <- stripPrefix "--settings-capabilities-enable-" word -> go (enableCapability (Capability (T.pack name)) capabilities) rest
            | otherwise -> (word :) <$> go capabilities rest

{- | Run the line of @checkpoint@, @status@ or of no command, given the arguments 'sharedReadArgs' made of it. A line ckeri reads is run from that
reading, and a refusal ckeri says itself is printed and ends with the library's status, 1. Any other line is the library's, its pages, its refusals
and its diagnostic switches: it reads the line with each argument as 'shownArgument' shows it, so that nothing it prints holds a secret part of an
address, and where that differs from the line as typed, what it read is never run.
-}
runReadLine :: Version -> String -> [String] -> IO ()
runReadLine version description readArgs =
    readByOptEnvConf readArgs >>= \case
        Right instructions | not (any takenByLibrary readArgs) -> runInstructions instructions
        Left (_, Just refusal) -> refused refusal
        _ -> do
            instructions <- withArgs shown (Opt.runSettingsParser version description)
            if shown == readArgs
                then runInstructions instructions
                else refused "ckeri: not run: an address on this line holds parts that are not repeated; run it without the diagnostic switch"
  where
    shown = map shownArgument readArgs
    refused sentence = hPutStrLn stderr sentence >> exitFailure

{- | What ckeri says of a refused line where the library would repeat its words. Words it did not take, and a word in the command's place, are said in
the registry commands' sentences; any other refusal that would repeat a part of an address is the library's own without it. 'Nothing' leaves the line to
the library, its help pages among them.
-}
saidByCkeri :: [String] -> NonEmpty ParseError -> IO (Maybe String)
saidByCkeri readArgs errors
    | any (`elem` ["--help", "-h"]) readArgs = pure Nothing
    | otherwise = do
        capabilities <- getTerminalCapabilitiesFromHandle stderr
        let printed = dropWhileEnd (== '\n') . T.unpack . renderChunksText capabilities . renderErrors
            library = printed errors
            safe = withoutSecrets readArgs library
        pure $ case parseErrorMessage (NE.head errors) of
            -- the library's list of the commands stays as it prints it, under ckeri's sentence in place of its first line
            ParseErrorUnrecognisedCommand word commands ->
                let list = drop 1 (lines (printed (ParseError Nothing (ParseErrorUnrecognisedCommand "" commands) :| [])))
                 in Just (intercalate "\n" (sentence (UnknownCommand [shownWord word]) : list))
            ParseErrorUnrecognised leftovers
                | Just refusal <- strayWords readArgs (NE.toList leftovers) -> Just (sentence refusal)
            _ -> if safe == library then Nothing else Just safe
  where
    sentence refusal = withoutSecrets readArgs ("ckeri: " <> renderCLIErrorFor "ckeri" refusal)

{- | Why the words opt-env-conf did not take are refused: an option the command does not take, or one given twice, and otherwise words that are no
command of ckeri. 'Nothing' for an option the command takes, given once: that refusal is the library's. No value of an option is repeated.
-}
strayWords :: [String] -> [String] -> Maybe CLIError
strayWords readArgs leftovers = case filter ("-" `isPrefixOf`) leftovers of
    [] -> Just (UnknownCommand (map shownWord (take 1 (filter (`elem` readCommands) readArgs) <> leftovers)))
    flag : _
        | name `notElem` (readFlagNames <> pageSwitches), not (takenByLibrary name) -> Just (BadValue (shownWord name) "is not a flag ckeri reads")
        | length [() | argument <- readArgs, takeWhile (/= '=') argument == name] > 1 -> Just (BadValue name "is given twice: give it once")
        | otherwise -> Nothing
      where
        name = takeWhile (/= '=') flag

-- | Whether a word is a switch that hands the whole line to opt-env-conf: its help, its trace and its check of the settings.
takenByLibrary :: String -> Bool
takenByLibrary = (`elem` libraryWords)

-- | The switches opt-env-conf takes by their exact words, before any parser reads the line.
libraryWords :: [String]
libraryWords = ["--help", "-h", "--debug-optparse", "--run-settings-check"]

{- | Every switch ckeri reads, taken from where it is declared: those Singular's reader is told of, those of the parser
opt-env-conf reads @status@ and @checkpoint@ with, its own among them, and 'libraryWords'.
-}
declaredSwitches :: [String]
declaredSwitches =
    nub (binarySwitches ckeriBinary <> libraryWords <> dashedOf (isJust . Setting.settingSwitchValue) readLineParser)
  where
    readLineParser = internalParser (Opt.settingsParser :: Opt.Parser Instructions)

-- | The flags that take the word after them as their value.
declaredValued :: [String]
declaredValued = nub (binaryValued ckeriBinary <> dashedOf Setting.settingTryOption (internalParser (Opt.settingsParser :: Opt.Parser Instructions)))

-- | The spellings of the settings of a parser that are of the kind asked for.
dashedOf :: (forall b. Setting.Setting b -> Bool) -> Declared.Parser a -> [String]
dashedOf wanted = \case
    Declared.ParserPure _ -> []
    Declared.ParserAp f a -> dashedOf wanted f <> dashedOf wanted a
    Declared.ParserSelect e f -> dashedOf wanted e <> dashedOf wanted f
    Declared.ParserEmpty _ -> []
    Declared.ParserAlt a b -> dashedOf wanted a <> dashedOf wanted b
    Declared.ParserMany _ p -> dashedOf wanted p
    Declared.ParserSome _ p -> dashedOf wanted p
    Declared.ParserAllOrNothing _ p -> dashedOf wanted p
    Declared.ParserCheck _ _ _ _ p -> dashedOf wanted p
    Declared.ParserCommands _ _ cs -> concatMap (\Declared.Command{Declared.commandParser = p} -> dashedOf wanted p) cs
    Declared.ParserWithConfig _ c p -> dashedOf wanted c <> dashedOf wanted p
    Declared.ParserSetting _ setting
        | wanted setting -> map renderDashed (Setting.settingDasheds setting)
        | otherwise -> []

{- | The refusal of a line that gives a switch a value: after an equals sign, or glued on to a one-letter switch. Singular's
reader drops such a value, so @--replace=no@ would be read as @--replace@. A word that is the value of a flag is not
looked at, and the value given to the switch, which may be an address, is not repeated.
-}
switchValueRefusal :: [String] -> Maybe CLIError
switchValueRefusal = go
  where
    switches = declaredSwitches
    valued = declaredValued
    go = \case
        [] -> Nothing
        word : rest
            | word `elem` valued -> go (drop 1 rest)
            | Just name <- givenTo word -> Just (BadValue name "takes no value")
            | otherwise -> go rest
    givenTo word = case break (== '=') word of
        (name, '=' : _)
            | name `elem` switches -> Just name
            | Just family <- find (`isPrefixOf` name) capabilityPrefixes -> Just (family <> "NAME")
        _ -> find (\switch -> length switch == 2 && switch `isPrefixOf` word && switch /= word) switches

-- | The beginnings of the two switches that carry a capability's name glued on.
capabilityPrefixes :: [String]
capabilityPrefixes = ["--settings-capabilities-disable-", "--settings-capabilities-enable-"]

-- | The switches opt-env-conf reads beside the commands' settings, for its pages and its completion.
pageSwitches :: [String]
pageSwitches =
    [ "--version"
    , "--render-man-page"
    , "--render-reference-documentation"
    , "--render-nix-options"
    , "--bash-completion-script"
    , "--zsh-completion-script"
    , "--fish-completion-script"
    , "--query-opt-env-conf-completion"
    ]

{- | The arguments opt-env-conf reads for a line: for @checkpoint@ and @status@ the line with the settings Singular's reader gives (the variables
@SINGULAR_*@ and the file @singular.json@, @--config@ or @SINGULAR_CONFIG@) added as flags and @CKERI_BLUEPRINT@ as the blueprint's last resort; for every other line, the
line. A refusal of the shared reading (a file that cannot be used, a passphrase in it, a setting that conflicts) is said as the registry commands' refusals
are, and ends with status 2.
-}
sharedReadArgs :: [String] -> IO (Either (NonEmpty ParseError) [String])
sharedReadArgs args = do
    environment <- getEnvironment
    shared <- maybe (sharedSettingsArgs environment args) (pure . Left) (switchValueRefusal args <|> retiredRefusal environment args)
    pure $ case shared of
        Left err -> Left (ParseError Nothing (ParseErrorCheckFailed False (hidingAddresses environment args (intercalate "\n" (refusalLines args err)))) :| [])
        Right readArgs -> Right readArgs

-- | A registry command line, read by the shared reader: the command's settings, or the refusal as the reader prints it.
registryInstructions :: [(String, String)] -> [String] -> Either CLIError RegistryRequest -> Either (NonEmpty ParseError) Instructions
registryInstructions environment args request = case request of
    Left err -> refused err
    Right (AskedHelp page) -> Right (RegistryHelp page)
    Right (RunUse s) -> Right (RegistryUse s)
    Right (RunLine line) -> either refused (Right . instructionOf) (registrySettingsOf line)
  where
    refused err = Left (ParseError Nothing (ParseErrorCheckFailed False (said err)) :| [])
    -- a line refusal hides the addresses of its words; those a variable holds are hidden here
    said = hidingAddresses environment args . intercalate "\n" . refusalLines args
    instructionOf = \case
        DeploySettingsOf s -> RegistryDeploy s
        RegisterSettingsOf s -> RegistryRegister s
        AdvanceSettingsOf s -> RegistryAdvance s
        LiftSettingsOf s -> RegistryLift s
        ClaimSettingsOf s -> RegistryClaim s
        SettleSettingsOf s -> RegistrySettle s
        FoldSettingsOf s -> RegistryFold s
        ReturnSettingsOf s -> RegistryReturn s
        PublishSettingsOf s -> AttestationPublish s
        MintSettingsOf s -> AttestationMint s
        ReadSettingsOf s -> AttestationRead s
        BurnSettingsOf s -> AttestationBurn s
        OverlaySettingsOf s -> RegistryOverlay s
        RulesPackageSettingsOf s -> RegistryRulesPackage s

-- | What a refused registry command line ends with: the exit status of a refused line and the lines it prints, as 'registryInstructions' carried them.
registryRefusalOutcome :: NonEmpty ParseError -> (ExitCode, [String])
registryRefusalOutcome errors =
    (refusalExit, concat [lines text | ParseError _ (ParseErrorCheckFailed _ text) <- foldr (:) [] errors])

-- | The lines a refused registry command line prints.
registryRefusalLines :: NonEmpty ParseError -> [String]
registryRefusalLines = snd . registryRefusalOutcome

{- | @ckeri wallet …@: the wallet command tree of cardano-wallet-tools, mounted unchanged under @wallet@ and run by Singular's mount over this program's name. The
line is handed to the library as it stands; the one thing read first is the names the shared settings replaced, which are refused by name, with the setting
that replaces each, before the library reads anything (the variables and the flags of ckeri and Singular, and the keys of @singular.json@). A settings file named
by an address is refused before that reading. A line that holds @--help@, @-h@ or @--version@ before any lone @--@ goes to the library with the settings
file left unread, whatever the file holds: the library prints the page of a request for help, and has no page of the version for a wallet command. After
a lone @--@ the library runs the command for @--version@, and still prints its page for @--help@ and @-h@ wherever they stand; ckeri reads such a line as
any other, and refuses all three there beside a settings file it refuses, as 0.15.0 does. The status of the run is the library's.
-}
runWalletMount :: [(String, String)] -> [String] -> IO ExitCode
runWalletMount environment args = case retiredRefusal environment args of
    Just err -> refused (renderRefusal err)
    Nothing
        -- the library runs no command for a line that asks, so no setting of the file is at stake
        | asks -> runWalletTree "ckeri" environment args
        | otherwise ->
            -- no wallet command takes --config: the file is the variable's, or singular.json
            settingsNameRefusal environment [] >>= \case
                Just err -> refused (renderRefusal err)
                Nothing ->
                    refuseRetiredSettings environment >>= \case
                        Left err -> refused (renderRefusal err)
                        Right () -> runWalletTree "ckeri" environment args
  where
    refused sentence = hPutStrLn stderr ("ckeri: " <> sentence) >> pure refusalExit
    -- only a word before a lone -- asks: after it the library runs the command for --version (it still prints its page for --help and -h)
    asks = any (`elem` ["--help", "-h", "--version"]) (takeWhile (/= "--") args)

-- | What @ckeri --version@ prints: the version of ckeri and the commit it was built from (the commit the packaging stamped into the executable, @unknown@ for a build nobody stamped), then the wallet library the program embeds, its release and the commit it was built from, as Singular's own @--version@ does.
versionRows :: Version -> [String]
versionRows version = [ckeriIdentityLine version, walletIdentityLine]
