{-# LANGUAGE ApplicativeDo #-}

{- |
Module      : Cardano.KERI.CLI
Description : Production @ckeri@ command composition

The top-level 'Instructions' parser/dispatcher. Six commands
(@deploy@\/@manifest verify@\/@register@\/@advance@\/@freeze@\/@top-up@\/@board@) are
unchanged, reusing "Cardano.KERI.Deployment.CLI"'s existing settings/parsers/
runners; only @status@ is new, routed through the #177 backend seam
("Cardano.KERI.CLI.Backend") via the same 'resolveBackend' dispatch table
'Cardano.KERI.CLI.Backend.DispatchSpec' exercises.
-}
module Cardano.KERI.CLI (
    Instructions (..),
    runInstructions,
    runInstructionsWith,
    parseInstructionsFor,
    registryRefusalLines,
    registryRefusalOutcome,
) where

import Cardano.KERI.CLI.Backend (
    BackendCommonSettings (..),
    BackendSettings (..),
    CheckpointListView (..),
    CheckpointSettings (..),
    CheckpointView (..),
    ListSettings (..),
    PayerSettings (..),
    PayerView (..),
    QueryBackend (..),
    SelectedBackend (..),
    backendCommonSettings,
    backendSettingsParser,
    checkpointSettingsParser,
    listSettingsParser,
    payerSettingsParser,
    renderBackendError,
    renderCheckpointListView,
    renderCheckpointView,
    renderPayerView,
    renderStatusView,
    resolveBackend,
    runBackendCheckpointByAid,
    runBackendListCheckpoints,
    runBackendPayerUtxos,
    runBackendStatus,
    selectCommonBackend,
 )
import Cardano.KERI.CLI.Backend.Endpoint (mkEndpointBackend)
import Cardano.KERI.CLI.Backend.Koios (mkKoiosBackend)
import Cardano.KERI.CLI.Backend.Local (openLocalBackend)
import Cardano.KERI.Deployment.CLI (
    AdvanceSettings,
    BoardInstructions (..),
    DeploySettings,
    FreezeSettings,
    RegisterSettings,
    TopUpSettings,
    advanceSettingsParser,
    boardPostSettingsParser,
    boardRetireSettingsParser,
    boardUpdateSettingsParser,
    deploySettingsParser,
    deploySettingsParserWithOut,
    freezeSettingsParser,
    registerSettingsParser,
    runAdvance,
    runBoard,
    runDeploy,
    runFreeze,
    runRegister,
    runTopUp,
    topUpSettingsParser,
 )
import Cardano.KERI.Deployment.EndpointBoardManifest (
    EndpointBoardManifest,
    readEndpointBoardManifest,
 )
import Cardano.KERI.Deployment.Manifest (Manifest, readManifest)
import Cardano.KERI.Deployment.RegistryBookingCommand (
    KoiosReadOpener,
    RegistryAdvanceSettings,
    RegistryFoldSettings,
    RegistryReadFlags (..),
    RegistryReadMode (..),
    RegistryRegisterSettings,
    RegistryResolver,
    RegistryReturnSettings,
    openRegistryKoiosRead,
    productionResolver,
    registryReadFlagsParser,
    registryReadMode,
    runRegistryAdvance,
    runRegistryFold,
    runRegistryReadbackOver,
    runRegistryRegister,
    runRegistryReturn,
 )
import Cardano.KERI.Deployment.RegistryCommand (
    RegistryDeploySettings,
    runRegistryDeploy,
 )
import Cardano.KERI.Deployment.RegistryCommandLine (
    RegistryLine,
    RegistrySettings (..),
    readRegistryLineIn,
    refusalExit,
    refusalLines,
    registrySettingsOf,
 )
import Cardano.KERI.Deployment.Verify (
    BoardListSettings,
    VerifySettings,
    boardListSettingsParser,
    runBoardList,
    runVerify,
    verifySettingsParser,
 )
import Control.Exception (IOException, try)
import Data.List (intercalate)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text qualified as T
import OptEnvConf qualified as Opt
import OptEnvConf.Args (parseArgs)
import OptEnvConf.Capability (allCapabilities)
import OptEnvConf.EnvMap qualified as EnvMap
import OptEnvConf.Error (ParseError (..), ParseErrorMessage (..))
import OptEnvConf.Run (runParserOn)
import Singular.CLI.Command (CLIError)
import System.Environment (getEnvironment)
import System.Exit (ExitCode, exitFailure)
import System.IO (hPutStrLn, stderr)

data Instructions
    = Deploy !DeploySettings
    | ManifestVerify !VerifySettings
    | Register !RegisterSettings
    | Advance !AdvanceSettings
    | Freeze !FreezeSettings
    | TopUp !TopUpSettings
    | Status !BackendSettings !RegistryReadFlags
    | List !ListSettings
    | Checkpoint !CheckpointSettings !RegistryReadFlags
    | Payer !PayerSettings
    | Board !BoardCommand
    | RegistryDeploy !RegistryDeploySettings
    | RegistryRegister !RegistryRegisterSettings
    | RegistryAdvance !RegistryAdvanceSettings
    | RegistryFold !RegistryFoldSettings
    | RegistryReturn !RegistryReturnSettings

{- | #240: this repository's own combined board command sum -- the write
four ("Cardano.KERI.Deployment.CLI") and the read-only \"list\"
("Cardano.KERI.Deployment.Verify") were one type before this ticket
(EDGE-240-04 now forbids that: 'BoardListSettings' carries a Koios token,
so write-composition cannot type it, let alone dispatch it). Composed here,
exactly as the top-level 'Instructions'\/'Opt.HasParser' block just above
already composes the top-level command list from several modules' leaf
parsers/runners -- this is the same composition, one level deeper, not a
new mechanism.
-}
data BoardCommand
    = BoardWrite !BoardInstructions
    | BoardList !BoardListSettings

runBoardCommand :: BoardCommand -> IO ()
runBoardCommand = \case
    BoardWrite instructions -> runBoard instructions
    BoardList settings -> runBoardList settings

boardCommandParser :: Opt.Parser BoardCommand
boardCommandParser =
    Opt.commands
        [ Opt.command
            "deploy"
            "Publish the frozen endpoint-board reference script"
            ( BoardWrite . BoardDeploy
                <$> Opt.subConfig
                    "deploy"
                    (deploySettingsParserWithOut "deploy/preprod/board-manifest.json")
            )
        , Opt.command
            "list"
            "List the exact verified current endpoint catalog"
            (BoardList <$> Opt.subConfig "list" boardListSettingsParser)
        , Opt.command
            "post"
            "Post one witness-signed endpoint record"
            (BoardWrite . BoardPost <$> Opt.subConfig "post" boardPostSettingsParser)
        , Opt.command
            "update"
            "Spend and recreate one owned endpoint record"
            (BoardWrite . BoardUpdate <$> Opt.subConfig "update" boardUpdateSettingsParser)
        , Opt.command
            "retire"
            "Burn one owned marker and refund its complete deposit"
            (BoardWrite . BoardRetire <$> Opt.subConfig "retire" boardRetireSettingsParser)
        ]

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
                    "deploy"
                    "Publish the M1 V1 reference scripts"
                    (Deploy <$> Opt.subConfig "deploy" deploySettingsParser)
                , Opt.command
                    "manifest"
                    "Operate on a release manifest"
                    ( Opt.commands
                        [ Opt.command
                            "verify"
                            "Rebuild and verify source, hashes, and live references"
                            ( ManifestVerify
                                <$> Opt.subConfig
                                    "manifest"
                                    (Opt.subConfig "verify" verifySettingsParser)
                            )
                        ]
                    )
                , Opt.command
                    "register"
                    "Register a kli inception KEL on preprod"
                    (Register <$> Opt.subConfig "register" registerSettingsParser)
                , Opt.command
                    "advance"
                    "Advance a live checkpoint from a witnessed kli rotation"
                    (Advance <$> Opt.subConfig "advance" advanceSettingsParser)
                , Opt.command
                    "freeze"
                    "Freeze a live checkpoint on the controller's own later witnessed rotation"
                    (Freeze <$> Opt.subConfig "freeze" freezeSettingsParser)
                , Opt.command
                    "top-up"
                    "Add at least one premium to the pool of a live checkpoint, once per key state"
                    (TopUp <$> Opt.subConfig "top-up" topUpSettingsParser)
                , Opt.command
                    "status"
                    "Report an AID's checkpoint from a selected backend"
                    (Opt.subConfig "status" (Status <$> backendSettingsParser <*> registryReadFlagsParser))
                , Opt.command
                    "list"
                    "List live checkpoints from a selected backend"
                    (List <$> Opt.subConfig "list" listSettingsParser)
                , Opt.command
                    "checkpoint"
                    "Report one checkpoint from a selected backend"
                    (Opt.subConfig "checkpoint" (Checkpoint <$> checkpointSettingsParser <*> registryReadFlagsParser))
                , Opt.command
                    "payer"
                    "List current payer UTxOs from a selected backend"
                    (Payer <$> Opt.subConfig "payer" payerSettingsParser)
                , Opt.command
                    "board"
                    "Operate the current on-chain endpoint catalog"
                    (Board <$> Opt.subConfig "board" boardCommandParser)
                , Opt.command
                    "registry"
                    "Operate a registry: deploy, register, advance, fold, return; each is read by Singular's reader, see ckeri registry <command>"
                    (Opt.checkMapIO (\() -> pure (Left "ckeri registry <command> is read by Singular's reader before opt-env-conf; this entry only lists it")) (pure ()))
                ]

runInstructions :: Instructions -> IO ()
runInstructions = runInstructionsWith openRegistryKoiosRead productionResolver

-- | The commands, with the way the rebuilt registry's provider is opened and the way its deployment is derived from the chain given.
runInstructionsWith :: KoiosReadOpener -> RegistryResolver -> Instructions -> IO ()
runInstructionsWith opener resolver = \case
    Deploy settings -> runDeploy settings
    ManifestVerify settings -> runVerify settings
    Register settings -> runRegister settings
    Advance settings -> runAdvance settings
    Freeze settings -> runFreeze settings
    TopUp settings -> runTopUp settings
    Status settings flags -> withRegistryMode opener resolver flags (backendCommonSettings settings) (backendAid settings) (runBackendStatusCLI settings)
    List settings -> runBackendListCLI settings
    Checkpoint settings flags -> withRegistryMode opener resolver flags (checkpointBackendSettings settings) (checkpointAid settings) (runBackendCheckpointCLI settings)
    Payer settings -> runBackendPayerCLI settings
    Board command -> runBoardCommand command
    RegistryDeploy settings -> runRegistryDeploy settings
    RegistryRegister settings -> runRegistryRegister settings
    RegistryAdvance settings -> runRegistryAdvance settings
    RegistryFold settings -> runRegistryFold settings
    RegistryReturn settings -> runRegistryReturn settings

{- | The rebuilt registry is read through the ledger provider, by the identifier as
signed; every other invocation reads the first deployment on its pinned codecs.
Both entry points, @status@ and @checkpoint@, come here. The rebuilt registry's
design has no local store, no hosted endpoint and no manifest of the first
deployment, so a flag for any of them is refused rather than ignored.
-}
withRegistryMode ::
    KoiosReadOpener -> RegistryResolver -> RegistryReadFlags -> BackendCommonSettings -> T.Text -> IO () -> IO ()
withRegistryMode opener resolver flags common aid firstDeployment =
    case registryReadMode flags of
        Left refusal -> dieConcisely refusal
        Right ReadFirstDeployment -> firstDeployment
        Right (ReadRegistry token blueprint magic) ->
            case selectCommonBackend common of
                Right (SelectedKoios url Nothing) ->
                    runRegistryReadbackOver resolver opener flags{rrNetworkMagic = Just magic} token blueprint url aid
                _ -> refused
  where
    refused =
        dieConcisely
            "registry-read-needs-the-provider: the rebuilt registry is read through the ledger provider (--koios-url, with --koios-token-file); --endpoint, --store, --backend local or endpoint and --koios-token do not apply"

{- | Select exactly one backend (FR-5) and render its answer or its closed
error. Checkpoint\/board manifest loading is deferred into the local\/Koios
constructor closures alone: the installed @--endpoint@ shortcut needs
neither file and must not require a checkout to run (NOTE-032).
-}
runBackendStatusCLI :: BackendSettings -> IO ()
runBackendStatusCLI settings = do
    backend <- resolveConfiguredBackend (backendCommonSettings settings)
    result <- runBackendStatus backend (backendAid settings)
    case result of
        Left err -> dieConcisely (T.unpack (renderBackendError err))
        Right view -> putStrLn (T.unpack (renderStatusView view))

runBackendListCLI :: ListSettings -> IO ()
runBackendListCLI (ListSettings settings) = do
    backend <- resolveConfiguredBackend settings
    result <- runBackendListCheckpoints backend
    case result of
        Left err -> dieConcisely (T.unpack (renderBackendError err))
        Right (freshness, checkpoints) ->
            putStrLn $
                T.unpack $
                    renderCheckpointListView
                        CheckpointListView
                            { clvSource = qbSourceLabel backend
                            , clvFreshness = freshness
                            , clvCheckpoints = checkpoints
                            }

runBackendCheckpointCLI :: CheckpointSettings -> IO ()
runBackendCheckpointCLI (CheckpointSettings aid settings) = do
    backend <- resolveConfiguredBackend settings
    result <- runBackendCheckpointByAid backend aid
    case result of
        Left err -> dieConcisely (T.unpack (renderBackendError err))
        Right (freshness, checkpoint) ->
            putStrLn $
                T.unpack $
                    renderCheckpointView
                        CheckpointView
                            { cvSource = qbSourceLabel backend
                            , cvFreshness = freshness
                            , cvAid = aid
                            , cvCheckpoint = checkpoint
                            }

runBackendPayerCLI :: PayerSettings -> IO ()
runBackendPayerCLI (PayerSettings address settings) = do
    backend <- resolveConfiguredBackend settings
    result <- runBackendPayerUtxos backend address
    case result of
        Left err -> dieConcisely (T.unpack (renderBackendError err))
        Right (freshness, utxos) ->
            putStrLn $
                T.unpack $
                    renderPayerView
                        PayerView
                            { pvSource = qbSourceLabel backend
                            , pvFreshness = freshness
                            , pvAddress = address
                            , pvUtxos = utxos
                            }

resolveConfiguredBackend :: BackendCommonSettings -> IO QueryBackend
resolveConfiguredBackend settings =
    case selectCommonBackend settings of
        Left err -> dieConcisely (T.unpack (renderBackendError err))
        Right selected ->
            resolveBackend
                ( \store -> do
                    (manifest, boardManifest) <- loadManifests settings
                    openLocalBackend manifest boardManifest store
                )
                (pure . mkEndpointBackend)
                ( \url token -> do
                    (manifest, boardManifest) <- loadManifests settings
                    pure (mkKoiosBackend manifest boardManifest url token)
                )
                selected

-- | Read and validate both manifests, dying concisely on either failure.
loadManifests :: BackendCommonSettings -> IO (Manifest, EndpointBoardManifest)
loadManifests settings = do
    manifest <-
        loadConfiguredManifest
            "--manifest"
            (commonBackendManifest settings)
            readManifest
    boardManifest <-
        loadConfiguredManifest
            "--board-manifest"
            (commonBackendBoardManifest settings)
            readEndpointBoardManifest
    pure (manifest, boardManifest)

loadConfiguredManifest ::
    String ->
    FilePath ->
    (FilePath -> IO (Either String manifest)) ->
    IO manifest
loadConfiguredManifest option path readConfiguredManifest = do
    result <- try @IOException (readConfiguredManifest path)
    case result of
        Left _ ->
            dieConcisely $
                "cannot open "
                    <> option
                    <> " path "
                    <> path
                    <> "; pass "
                    <> option
                    <> " with a readable path"
        Right decoded -> either dieConcisely pure decoded

dieConcisely :: String -> IO a
dieConcisely message = do
    hPutStrLn stderr ("ckeri: " <> message)
    exitFailure

{- | The one entry that reads a command line into 'Instructions', shared by the shipped command and the tests. A line of
the five registry commands (@registry deploy|register|advance|fold|return@) is read by Singular's reader with ckeri's
declaration, outside opt-env-conf: its refusal comes back as one error carrying the text the reader prints, behind the program
name, with the usage and the hint. Every other line is read by opt-env-conf as it always was.
-}
parseInstructionsFor :: [String] -> IO (Either (NonEmpty ParseError) Instructions)
parseInstructionsFor args = case args of
    "registry" : _ -> do
        environment <- getEnvironment
        line <- readRegistryLineIn environment args
        pure (registryInstructions args line)
    _ -> do
        environment <- getEnvironment
        runParserOn
            allCapabilities
            Nothing
            (Opt.settingsParser :: Opt.Parser Instructions)
            (parseArgs args)
            (EnvMap.parse environment)
            Nothing

-- | A registry command line, read by the shared reader: the command's settings, or the refusal as the reader prints it.
registryInstructions :: [String] -> Either CLIError RegistryLine -> Either (NonEmpty ParseError) Instructions
registryInstructions args line = case line >>= registrySettingsOf of
    Left err -> Left (ParseError Nothing (ParseErrorCheckFailed False (intercalate "\n" (refusalLines args err))) :| [])
    Right settings -> Right $ case settings of
        DeploySettingsOf s -> RegistryDeploy s
        RegisterSettingsOf s -> RegistryRegister s
        AdvanceSettingsOf s -> RegistryAdvance s
        FoldSettingsOf s -> RegistryFold s
        ReturnSettingsOf s -> RegistryReturn s

-- | What a refused registry command line ends with: the exit status of a refused line and the lines it prints, as 'registryInstructions' carried them.
registryRefusalOutcome :: NonEmpty ParseError -> (ExitCode, [String])
registryRefusalOutcome errors =
    (refusalExit, concat [lines text | ParseError _ (ParseErrorCheckFailed _ text) <- foldr (:) [] errors])

-- | The lines a refused registry command line prints.
registryRefusalLines :: NonEmpty ParseError -> [String]
registryRefusalLines = snd . registryRefusalOutcome
