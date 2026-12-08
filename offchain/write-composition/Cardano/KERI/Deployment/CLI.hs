{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Deployment.CLI
Description : opt-env-conf command surface and execution of the endpoint-board write commands (@board deploy@, @post@, @update@, @retire@)
-}
module Cardano.KERI.Deployment.CLI (
    DeploySettings (..),
    BoardInstructions (..),
    BoardTransactionSettings (..),
    BoardPostSettings (..),
    BoardUpdateSettings (..),
    BoardRetireSettings (..),
    registerPreflight,

    -- * Reused by "Cardano.KERI.CLI" to compose the top-level and board

    -- command trees (#240: "Cardano.KERI.CLI" also composes
    -- "Cardano.KERI.Deployment.Verify"'s read-only leaves alongside these;
    -- this module has no edge to that provider-owning module, EDGE-240-04).
    deploySettingsParserWithOut,
    boardPostSettingsParser,
    boardUpdateSettingsParser,
    boardRetireSettingsParser,
    runBoard,
    runBoardDeploy,
    runBoardDeployWith,
    runBoardPost,
    runBoardPostWith,
    runBoardUpdate,
    runBoardUpdateWith,
    runBoardRetire,
    runBoardRetireWith,

    -- * A-013 repair: the swappable local\/live brackets (T240-S1-14 audit

    -- finding 1), reused by "Cardano.KERI.Indexer.LocalWritePathSpec"'s
    -- production-entrypoint proof.
    LocalOpener,
    LiveOpener,
) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..))
import Cardano.KERI.ChainQuery (
    BoardLocator (..),
    ChainAssetUtxo (..),
    ChainQuery,
    ChainQueryError (..),
    QuerySnapshot (..),
    boardCatalogWithOutputs,
    payerUtxos,
    referenceScripts,
 )
import Cardano.KERI.ChainQuery.LedgerOutput (
    chainAssetUtxoToLedgerOutput,
    chainReferenceToLedgerOutput,
 )
import Cardano.KERI.Deployment.EndpointBoard (
    BoardEntry (..),
    EndpointRecord (..),
    missingBoardWitnesses,
    parseEndpointRecord,
    parseWitnessKey,
 )
import Cardano.KERI.Deployment.EndpointBoardManifest (
    EndpointBoardInfo (..),
    EndpointBoardManifest (..),
    mkEndpointBoardManifest,
    readEndpointBoardManifest,
    writeEndpointBoardManifestAtomic,
 )
import Cardano.KERI.Deployment.EndpointBoardTransaction qualified as BoardTx
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
 )
import Cardano.KERI.Deployment.LiveRuntime (
    LiveConfig (..),
    LiveContext (..),
    decodePaymentAddress,
    withLiveContext,
 )
import Cardano.KERI.Deployment.Manifest (
    Reference (..),
    blueprintSha256,
 )
import Cardano.KERI.Deployment.Publisher (
    PublishConfig (..),
    publishScripts,
 )
import Cardano.KERI.Deployment.Script (
    ScriptArtifact (..),
    deriveBoardV0Script,
    loadBlueprint,
 )
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.KERI.Indexer.ChainQuery (
    LocalQueryScope,
    LocalSettings (..),
    localReferenceObservation,
    localTransactionSettled,
    runLocalQuery,
    withLocalQueryScope,
 )
import Cardano.KERI.Indexer.Config (decodeAddress)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (TxOut)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Concurrent (threadDelay)
import Control.Exception (SomeException, try)
import Control.Monad (unless, when, (>=>))
import Data.ByteString qualified as BS
import Data.Char (isHexDigit)
import Data.List (find)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Time.Clock (diffUTCTime, getCurrentTime)
import Data.Time.Format (defaultTimeLocale, formatTime)
import OptEnvConf qualified as Opt
import System.Directory (doesDirectoryExist)

{- | A-013 repair (T240-S1-14 audit finding 1): the local-store bracket
every write verb's @run*With@ entrypoint takes as a swappable parameter,
matching 'Cardano.KERI.Indexer.ChainQuery.withLocalQueryScope''s own type
exactly -- production passes 'withLocalQueryScope' itself
(@run* = run*With withLocalQueryScope withLiveContext@, as 'runBoardPost'\/'runBoardPostWith'
do); a compiled test
passes an in-memory, counting-runner substitute instead, so it can observe
how many times the REAL production entrypoint's underlying transaction
runner fires -- not a helper the entrypoint merely happens to also call,
which cannot detect a bypass, a raw second acquisition, or a dropped call.
-}
type LocalOpener =
    forall a. LocalSettings -> (forall cf op. LocalQueryScope cf op -> IO a) -> IO a

{- | A-013 repair: the live-node bracket every submitting write verb's
@run*With@ entrypoint takes as a swappable parameter, matching
'Cardano.KERI.Deployment.LiveRuntime.withLiveContext''s own type exactly --
production passes 'withLiveContext' itself; a compiled test passes a stub
that never dials a socket, reaches its own callback with a minimal
'LiveContext', and lets the test observe that the LOCAL acquisition (which
runs strictly before this bracket opens) already completed, and how many
times.
-}
type LiveOpener =
    forall a. LiveConfig -> (TxId -> IO ()) -> (LiveContext -> IO a) -> IO a

{- | #240: no 'ManifestVerify'\/'BoardList' constructor here (moved to
"Cardano.KERI.Deployment.Verify", the provider-owning module) -- every
constructor left is a write verb. "Cardano.KERI.CLI" composes this with
'Cardano.KERI.Deployment.Verify.runVerify' itself; this module never
imports that module (EDGE-240-04: no write-composition -> provider-owning
edge).
-}
data BoardInstructions
    = BoardDeploy DeploySettings
    | BoardPost BoardPostSettings
    | BoardUpdate BoardUpdateSettings
    | BoardRetire BoardRetireSettings
    deriving stock (Show, Eq)

data DeploySettings = DeploySettings
    { deployNetwork :: Text
    , deployNetworkMagic :: Int
    , deployBlueprint :: FilePath
    , deployNodeSocket :: FilePath
    , deployFundingAddress :: Text
    , deploySigningKeyFile :: FilePath
    , deploySourceRepo :: FilePath
    , deploySourceRepositoryUrl :: Text
    , deploySourceCommit :: Maybe Text
    , deployOut :: FilePath
    , deployReferenceLovelace :: Integer
    , deployStorePath :: FilePath
    , deployTimeoutSeconds :: Int
    }
    deriving stock (Show, Eq)

data BoardTransactionSettings = BoardTransactionSettings
    { boardTransactionNetwork :: !Text
    , boardTransactionNetworkMagic :: !Int
    , boardTransactionPayer :: !FilePath
    , boardTransactionNodeSocket :: !FilePath
    , boardTransactionFundingAddress :: !Text
    , boardTransactionChangeAddress :: !(Maybe Text)
    , boardTransactionManifest :: !FilePath
    , boardTransactionStorePath :: !FilePath
    , boardTransactionTimeoutSeconds :: !Int
    }
    deriving stock (Show, Eq)

data BoardPostSettings = BoardPostSettings
    { boardPostEndpointRecord :: !FilePath
    , boardPostDepositLovelace :: !Integer
    , boardPostTransaction :: !BoardTransactionSettings
    }
    deriving stock (Show, Eq)

data BoardUpdateSettings = BoardUpdateSettings
    { boardUpdateEndpointRecord :: !FilePath
    , boardUpdateOutReference :: !(Maybe Text)
    , boardUpdateTransaction :: !BoardTransactionSettings
    }
    deriving stock (Show, Eq)

data BoardRetireSettings = BoardRetireSettings
    { boardRetireWitness :: !Text
    , boardRetireOutReference :: !(Maybe Text)
    , boardRetireTo :: !Text
    , boardRetireTransaction :: !BoardTransactionSettings
    }
    deriving stock (Show, Eq)

deploySettingsParserWithOut :: FilePath -> Opt.Parser DeploySettings
deploySettingsParserWithOut defaultOut = do
    deployNetwork <-
        textSetting
            "network"
            "CKERI_NETWORK"
            "network"
            "Cardano network name"
            (Just "preprod")
    deployNetworkMagic <-
        intSetting
            "network-magic"
            "CKERI_NETWORK_MAGIC"
            "network-magic"
            "Cardano testnet network magic"
            (Just 1)
    deployBlueprint <-
        stringSetting
            "blueprint"
            "CKERI_BLUEPRINT"
            "blueprint"
            "Immutable Aiken plutus.json"
            Nothing
    deployNodeSocket <-
        stringSetting
            "node-socket"
            "CKERI_NODE_SOCKET"
            "node-socket"
            "Cardano node socket"
            Nothing
    deployFundingAddress <-
        textSetting
            "funding-address"
            "CKERI_FUNDING_ADDRESS"
            "funding-address"
            "Bech32 payment address funding publication"
            Nothing
    deploySigningKeyFile <-
        stringSetting
            "signing-key-file"
            "CKERI_SIGNING_KEY_FILE"
            "signing-key-file"
            "Cardano payment signing-key envelope"
            Nothing
    deploySourceRepo <-
        stringSetting
            "source-repo"
            "CKERI_SOURCE_REPO"
            "source-repo"
            "Checkout used for source provenance"
            (Just ".")
    deploySourceRepositoryUrl <-
        textSetting
            "source-repository-url"
            "CKERI_SOURCE_REPOSITORY_URL"
            "source-repository-url"
            "Repository URL recorded in the manifest"
            (Just "https://github.com/lambdasistemi/cardano-keri")
    deploySourceCommit <-
        Opt.optional $
            textSetting
                "source-commit"
                "CKERI_SOURCE_COMMIT"
                "source-commit"
                "Source commit (defaults to the checkout HEAD)"
                Nothing
    deployOut <-
        stringSetting
            "out"
            "CKERI_OUT"
            "out"
            "Output manifest path"
            (Just defaultOut)
    deployReferenceLovelace <-
        integerSetting
            "reference-lovelace"
            "CKERI_REFERENCE_LOVELACE"
            "reference-lovelace"
            "Lovelace held in each reference-script output"
            (Just 100_000_000)
    deployStorePath <-
        stringSetting
            "store"
            "CKERI_STORE"
            "store"
            "Local follower RocksDB store path"
            Nothing
    deployTimeoutSeconds <-
        intSetting
            "timeout-seconds"
            "CKERI_TIMEOUT_SECONDS"
            "timeout-seconds"
            "Settlement timeout per script"
            (Just 600)
    pure DeploySettings{..}

{- | #240: this module builds no combined \"board\" command parser of its
own any more -- "Cardano.KERI.CLI" composes the four write leaves below
('deploySettingsParserWithOut', 'boardPostSettingsParser',
'boardUpdateSettingsParser', 'boardRetireSettingsParser') together with
"Cardano.KERI.Deployment.Verify"'s read-only \"list\" leaf under the one
installed @board@ command tree, so no provider edge is needed here
(EDGE-240-04).
-}
boardTransactionSettingsParser :: Opt.Parser BoardTransactionSettings
boardTransactionSettingsParser = do
    boardTransactionNetwork <-
        textSetting
            "network"
            "CKERI_NETWORK"
            "network"
            "Cardano network name"
            (Just "preprod")
    boardTransactionNetworkMagic <-
        intSetting
            "network-magic"
            "CKERI_NETWORK_MAGIC"
            "network-magic"
            "Cardano testnet network magic"
            (Just 1)
    boardTransactionPayer <-
        stringSetting
            "payer"
            "CKERI_PAYER"
            "payer"
            "Cardano payment signing-key file for the board owner"
            Nothing
    boardTransactionNodeSocket <-
        stringSetting
            "node-socket"
            "CKERI_NODE_SOCKET"
            "node-socket"
            "Cardano node socket"
            Nothing
    boardTransactionFundingAddress <-
        textSetting
            "funding-address"
            "CKERI_FUNDING_ADDRESS"
            "funding-address"
            "Bech32 payment address funding and owning the board record"
            Nothing
    boardTransactionChangeAddress <-
        Opt.optional $
            textSetting
                "change-address"
                "CKERI_CHANGE_ADDRESS"
                "change-address"
                "Fee change address (must differ from an identical retire target)"
                Nothing
    boardTransactionManifest <-
        stringSetting
            "board-manifest"
            "CKERI_BOARD_MANIFEST"
            "board-manifest"
            "Endpoint-board preprod deployment manifest"
            (Just "deploy/preprod/board-manifest.json")
    boardTransactionStorePath <-
        stringSetting
            "store"
            "CKERI_STORE"
            "store"
            "Local follower RocksDB store path"
            Nothing
    boardTransactionTimeoutSeconds <-
        intSetting
            "timeout-seconds"
            "CKERI_TIMEOUT_SECONDS"
            "timeout-seconds"
            "Settlement timeout"
            (Just 600)
    pure BoardTransactionSettings{..}

boardPostSettingsParser :: Opt.Parser BoardPostSettings
boardPostSettingsParser = do
    boardPostEndpointRecord <-
        stringSetting
            "endpoint-record"
            "CKERI_ENDPOINT_RECORD"
            "endpoint-record"
            "Binary-safe path to a witness-signed KERI OOBI stream"
            Nothing
    boardPostDepositLovelace <-
        integerSetting
            "deposit-lovelace"
            "CKERI_BOARD_DEPOSIT_LOVELACE"
            "deposit-lovelace"
            "Exact lovelace deposit carried by the record"
            (Just 4_000_000)
    boardPostTransaction <- boardTransactionSettingsParser
    pure BoardPostSettings{..}

boardUpdateSettingsParser :: Opt.Parser BoardUpdateSettings
boardUpdateSettingsParser = do
    boardUpdateEndpointRecord <-
        stringSetting
            "endpoint-record"
            "CKERI_ENDPOINT_RECORD"
            "endpoint-record"
            "Binary-safe path to the replacement witness-signed KERI OOBI stream"
            Nothing
    boardUpdateOutReference <-
        Opt.optional $
            textSetting
                "board-out-ref"
                "CKERI_BOARD_OUT_REF"
                "board-out-ref"
                "Exact TXID#INDEX to select when duplicate records exist"
                Nothing
    boardUpdateTransaction <- boardTransactionSettingsParser
    pure BoardUpdateSettings{..}

boardRetireSettingsParser :: Opt.Parser BoardRetireSettings
boardRetireSettingsParser = do
    boardRetireWitness <-
        textSetting
            "witness"
            "CKERI_WITNESS"
            "witness"
            "44-character KERI B-code witness identifier"
            Nothing
    boardRetireOutReference <-
        Opt.optional $
            textSetting
                "board-out-ref"
                "CKERI_BOARD_OUT_REF"
                "board-out-ref"
                "Exact TXID#INDEX to select when duplicate records exist"
                Nothing
    boardRetireTo <-
        textSetting
            "to"
            "CKERI_TO"
            "to"
            "Preprod payment address receiving the complete board deposit"
            Nothing
    boardRetireTransaction <- boardTransactionSettingsParser
    pure BoardRetireSettings{..}

stringSetting ::
    String ->
    String ->
    String ->
    String ->
    Maybe String ->
    Opt.Parser String
stringSetting optionName environmentName configName description defaultValue =
    withMaybeDefault defaultValue $
        Opt.setting
            [ Opt.reader Opt.str
            , Opt.option
            , Opt.long optionName
            , Opt.env environmentName
            , Opt.conf configName
            , Opt.metavar "VALUE"
            , Opt.help description
            ]

textSetting ::
    String ->
    String ->
    String ->
    String ->
    Maybe Text ->
    Opt.Parser Text
textSetting optionName environmentName configName description defaultValue =
    T.pack
        <$> stringSetting
            optionName
            environmentName
            configName
            description
            (T.unpack <$> defaultValue)

intSetting ::
    String ->
    String ->
    String ->
    String ->
    Maybe Int ->
    Opt.Parser Int
intSetting optionName environmentName configName description defaultValue =
    withMaybeDefault defaultValue $
        Opt.setting
            [ Opt.reader Opt.auto
            , Opt.option
            , Opt.long optionName
            , Opt.env environmentName
            , Opt.conf configName
            , Opt.metavar "VALUE"
            , Opt.help description
            ]

integerSetting ::
    String ->
    String ->
    String ->
    String ->
    Maybe Integer ->
    Opt.Parser Integer
integerSetting optionName environmentName configName description defaultValue =
    withMaybeDefault defaultValue $
        Opt.setting
            [ Opt.reader Opt.auto
            , Opt.option
            , Opt.long optionName
            , Opt.env environmentName
            , Opt.conf configName
            , Opt.metavar "VALUE"
            , Opt.help description
            ]

withMaybeDefault :: (Show a) => Maybe a -> Opt.Parser a -> Opt.Parser a
withMaybeDefault defaultValue parser =
    maybe parser (`Opt.withDefault` parser) defaultValue

{- | #240: no 'ManifestVerify'\/'BoardList' case -- both moved to
"Cardano.KERI.Deployment.Verify"; "Cardano.KERI.CLI" dispatches them
directly, never through this function.
-}
runBoard :: BoardInstructions -> IO ()
runBoard = \case
    BoardDeploy settings -> runBoardDeploy settings
    BoardPost settings -> runBoardPost settings
    BoardUpdate settings -> runBoardUpdate settings
    BoardRetire settings -> runBoardRetire settings

runBoardDeploy :: DeploySettings -> IO ()
runBoardDeploy = runBoardDeployWith withLocalQueryScope withLiveContext

-- | A-013 repair (T240-S1-14 audit finding 1): see 'LocalOpener' and 'LiveOpener'.
runBoardDeployWith :: LocalOpener -> LiveOpener -> DeploySettings -> IO ()
runBoardDeployWith openLocalScope openLiveContext settings = do
    unless
        (deployNetwork settings == "preprod" && deployNetworkMagic settings == 1)
        (fail "M1 endpoint-board deployment supports only preprod network magic 1")
    when (deployReferenceLovelace settings <= 0) $
        fail "reference-lovelace must be positive"
    when (deployTimeoutSeconds settings <= 0) $
        fail "timeout-seconds must be positive"
    blueprint <-
        loadBlueprint (deployBlueprint settings) >>= either fail pure
    artifact <- either fail pure (deriveBoardV0Script blueprint)
    digest <- blueprintSha256 (deployBlueprint settings)
    commit <- resolveSourceCommit settings
    verifySourceTree (deploySourceRepo settings) commit
    let localSettings = deployLocalSettingsFor (deployStorePath settings)
    references <-
        openLocalScope localSettings $ \scope ->
            openLiveContext
                (deployLiveConfig settings)
                (awaitLocalTransaction scope (deployTimeoutSeconds settings))
                $ \context ->
                    publishArtifactsLive scope settings context [artifact]
    reference <-
        case references of
            [("endpoint-board", settled)] -> pure settled
            _ ->
                fail
                    "publisher did not return exactly the endpoint-board reference"
    publishedAt <- publicationTimestamp
    manifest <-
        either fail pure $
            mkEndpointBoardManifest
                (deploySourceRepositoryUrl settings)
                commit
                digest
                publishedAt
                artifact
                reference
    writeEndpointBoardManifestAtomic (deployOut settings) manifest
    putStrLn ("board manifest: " <> deployOut settings)

runBoardPost :: BoardPostSettings -> IO ()
runBoardPost = runBoardPostWith withLocalQueryScope withLiveContext

-- | A-013 repair (T240-S1-14 audit finding 1): see 'LocalOpener' and 'LiveOpener'.
runBoardPostWith :: LocalOpener -> LiveOpener -> BoardPostSettings -> IO ()
runBoardPostWith openLocalScope openLiveContext settings = do
    let transaction = boardPostTransaction settings
    validateBoardTransactionSettings transaction
    endpointBytes <- BS.readFile (boardPostEndpointRecord settings)
    record <- either fail pure (parseEndpointRecord endpointBytes)
    manifest <- readBoardTransactionManifest transaction
    plan <-
        either fail pure $
            BoardTx.mkBoardPostPlan
                manifest
                (boardTransactionFundingAddress transaction)
                (boardPostDepositLovelace settings)
                record
    let info = endpointBoardManifestInfo manifest
    localSettings <-
        either fail pure $
            boardLocalSettingsFor (boardTransactionStorePath transaction) info
    openLocalScope localSettings $ \scope -> do
        (reference, funding) <-
            acquire scope (boardWriteProgram info (boardTransactionFundingAddress transaction))
        withBoardContext openLiveContext scope transaction [reference] $ \_context config -> do
            result <-
                BoardTx.runBoardPostTransaction config plan funding
                    >>= either (fail . show) pure
            putStrLn $
                "board txid: "
                    <> T.unpack
                        (renderTransactionId $ BoardTx.boardResultTxId result)
                    <> " deposit: "
                    <> show (boardPostDepositLovelace settings `div` 1_000_000)
                    <> " tADA"

runBoardUpdate :: BoardUpdateSettings -> IO ()
runBoardUpdate = runBoardUpdateWith withLocalQueryScope withLiveContext

-- | A-013 repair (T240-S1-14 audit finding 1): see 'LocalOpener' and 'LiveOpener'.
runBoardUpdateWith :: LocalOpener -> LiveOpener -> BoardUpdateSettings -> IO ()
runBoardUpdateWith openLocalScope openLiveContext settings = do
    let transaction = boardUpdateTransaction settings
    validateBoardTransactionSettings transaction
    endpointBytes <- BS.readFile (boardUpdateEndpointRecord settings)
    record <- either fail pure (parseEndpointRecord endpointBytes)
    manifest <- readBoardTransactionManifest transaction
    let info = endpointBoardManifestInfo manifest
    localSettings <-
        either fail pure $
            boardLocalSettingsFor (boardTransactionStorePath transaction) info
    openLocalScope localSettings $ \scope -> do
        (reference, catalogWithOutputs, funding) <-
            acquire scope (boardCatalogProgram info (boardTransactionFundingAddress transaction))
        entry <-
            either fail pure $
                BoardTx.selectBoardEntry
                    (boardUpdateOutReference settings)
                    (endpointWitnessKey record)
                    (map fst catalogWithOutputs)
        boardInput <- either fail pure (pairedBoardOutput entry catalogWithOutputs)
        plan <-
            either fail pure $
                BoardTx.mkBoardUpdatePlan
                    manifest
                    (boardTransactionFundingAddress transaction)
                    entry
                    record
        withBoardContext openLiveContext scope transaction [reference] $ \_context config -> do
            result <-
                BoardTx.runBoardUpdateTransaction config plan funding boardInput
                    >>= either (fail . show) pure
            putStrLn $
                "board update txid: "
                    <> T.unpack
                        (renderTransactionId $ BoardTx.boardResultTxId result)
            putStrLn $
                "replaced: "
                    <> T.unpack (BoardTx.boardUpdateSpentReference plan)

runBoardRetire :: BoardRetireSettings -> IO ()
runBoardRetire = runBoardRetireWith withLocalQueryScope withLiveContext

-- | A-013 repair (T240-S1-14 audit finding 1): see 'LocalOpener' and 'LiveOpener'.
runBoardRetireWith :: LocalOpener -> LiveOpener -> BoardRetireSettings -> IO ()
runBoardRetireWith openLocalScope openLiveContext settings = do
    let transaction = boardRetireTransaction settings
    validateBoardTransactionSettings transaction
    witness <- either fail pure (parseWitnessKey $ boardRetireWitness settings)
    manifest <- readBoardTransactionManifest transaction
    let info = endpointBoardManifestInfo manifest
    localSettings <-
        either fail pure $
            boardLocalSettingsFor (boardTransactionStorePath transaction) info
    openLocalScope localSettings $ \scope -> do
        (reference, catalogWithOutputs, funding) <-
            acquire scope (boardCatalogProgram info (boardTransactionFundingAddress transaction))
        entry <-
            either fail pure $
                BoardTx.selectBoardEntry
                    (boardRetireOutReference settings)
                    witness
                    (map fst catalogWithOutputs)
        boardInput <- either fail pure (pairedBoardOutput entry catalogWithOutputs)
        plan <-
            either fail pure $
                BoardTx.mkBoardRetirePlan
                    manifest
                    (boardTransactionFundingAddress transaction)
                    (boardRetireTo settings)
                    entry
        withBoardContext openLiveContext scope transaction [reference] $ \_context config -> do
            result <-
                BoardTx.runBoardRetireTransaction config plan funding boardInput
                    >>= either (fail . show) pure
            putStrLn $
                "board retire txid: "
                    <> T.unpack
                        (renderTransactionId $ BoardTx.boardResultTxId result)
            putStrLn $
                "refunded: "
                    <> show
                        (BoardTx.boardRetireRefundLovelace plan `div` 1_000_000)
                    <> " tADA to "
                    <> T.unpack (boardRetireTo settings)

validateBoardTransactionSettings :: BoardTransactionSettings -> IO ()
validateBoardTransactionSettings settings = do
    unless
        ( boardTransactionNetwork settings == "preprod"
            && boardTransactionNetworkMagic settings == 1
        )
        (fail "M1 endpoint-board transactions support only preprod network magic 1")
    when (boardTransactionTimeoutSeconds settings <= 0) $
        fail "timeout-seconds must be positive"

readBoardTransactionManifest ::
    BoardTransactionSettings ->
    IO EndpointBoardManifest
readBoardTransactionManifest settings =
    readEndpointBoardManifest (boardTransactionManifest settings)
        >>= either fail pure

{- | #240 (N-022): the 'LiveContext' bracket and 'BoardTx.BoardConfig'
build only -- 'references' arrives already resolved by the phase's own
combined local snapshot (never N2C\/'resolveBoardReference' here).
-}
withBoardContext ::
    LiveOpener ->
    LocalQueryScope cf op ->
    BoardTransactionSettings ->
    [(TxIn, TxOut ConwayEra)] ->
    (LiveContext -> BoardTx.BoardConfig -> IO a) ->
    IO a
withBoardContext openLiveContext scope settings references action =
    openLiveContext
        (boardLiveConfig settings)
        (awaitLocalTransaction scope (boardTransactionTimeoutSeconds settings))
        $ \context -> do
            changeAddress <-
                either fail pure $
                    decodePaymentAddress $
                        fromMaybe
                            (boardTransactionFundingAddress settings)
                            (boardTransactionChangeAddress settings)
            action
                context
                BoardTx.BoardConfig
                    { BoardTx.boardRuntime = liveTransactionRuntime context
                    , BoardTx.boardReferenceUtxos = references
                    , BoardTx.boardFundingAddress = liveFundingAddress context
                    , BoardTx.boardChangeAddress = changeAddress
                    }

{- | #262 (RQ-262-04): run one build phase's whole composed program through
the local interpreter, exactly once, and hand back the resolved value.

Every way the phase can fail -- a rejected locator, an operation failure, or
a returned candidate that will not reconstruct into a builder input --
arrives as one 'ChainQueryError' and stops the command. None of them is
recoverable at this layer: a write verb that cannot read the state it is
about to spend must not build a transaction, so none becomes a default
value.

A-262-01: this runs through
'Cardano.KERI.Indexer.ChainQuery.runLocalQuery', never a generic snapshot
runner, and the difference is the whole audit finding. A generic runner
appends a watermark read to EVERY program, so a locator rejected before any
operation node existed still opened a store transaction and dispatched a
handler -- eager validation that touches the store is not eager validation.
An executing source property forbids this module from naming the generic
runners, so the choice cannot quietly revert.
-}
acquire ::
    LocalQueryScope cf op -> ChainQuery (Either ChainQueryError a) -> IO a
acquire scope program = do
    envelope <- runLocalQuery scope program >>= either (fail . show) pure
    pure (snapshotValue envelope)

{- | Sequence two acquisition steps inside ONE program, so a failure in the
first is never followed by the second.

This is 'Control.Monad.Trans.Except.ExceptT''s bind, written out once rather
than taken as a dependency this component does not otherwise need. It is what
makes every program below short-circuiting: an unresolvable reference script
stops the phase before the payer read is dispatched, exactly as
'Cardano.KERI.ChainQuery.Registration.registrationSnapshotProgram' already
establishes for the register verb.
-}
andThen ::
    ChainQuery (Either ChainQueryError a) ->
    (a -> ChainQuery (Either ChainQueryError b)) ->
    ChainQuery (Either ChainQueryError b)
andThen step continue = do
    outcome <- step
    case outcome of
        Left err -> pure (Left err)
        Right value -> continue value

{- | #262 (N-022\/N-025 unchanged in substance): script hashes resolved
through the provider-neutral reference-output operation and converted
straight to ledger inputs, preserving the real inline datum -- never N2C.
Conversion happens INSIDE the program, so a candidate that will not
reconstruct rejects before any later operation runs.
-}
referenceOutputsProgram ::
    [Text] -> ChainQuery (Either ChainQueryError [(TxIn, TxOut ConwayEra)])
referenceOutputsProgram hashes =
    referenceScripts hashes
        `andThen` (pure . traverse chainReferenceToLedgerOutput)

{- | #240 (N-025): the endpoint-board's own reference script,
hash-resolved exactly like a manifest script ('endpointBoardPolicyId' IS
the board artifact's deployed script hash, set from @artifactScriptHash@
by 'mkEndpointBoardManifest' and cross-validated by
'endpointBoardManifestValidationErrors' -- not a distinct minting-policy
concept, despite the field name). The resolved output's own identity is
additionally checked against the manifest's recorded 'endpointBoardReference'
locator, defense in depth against a stale\/mismatched manifest.
-}
boardReferenceOutputProgram ::
    EndpointBoardInfo -> ChainQuery (Either ChainQueryError (TxIn, TxOut ConwayEra))
boardReferenceOutputProgram info =
    referenceOutputsProgram [endpointBoardPolicyId info] `andThen` (pure . checkLocator)
  where
    checkLocator outputs =
        case outputs of
            [output@(TxIn txId (TxIx index), _)]
                | renderTransactionId txId == referenceTxId reference
                    && fromIntegral index == referenceIndex reference ->
                    Right output
                | otherwise ->
                    Left
                        ( DecodingFailure
                            "board reference output does not match the manifest's recorded locator"
                        )
            _ ->
                Left
                    ( AmbiguousCurrentState
                        "board reference script hash did not resolve to exactly one output"
                    )
    reference = endpointBoardReference info

{- | #240 (RQ-240-03\/DATA-INV-240-01, N-021\/N-022): enumerate the funding
address through the local reference algebra and convert every returned row
directly with 'chainAssetUtxoToLedgerOutput' -- the local snapshot already
carries the complete follower-held output, so payer selection and values
both come from that SAME snapshot; N2C\/'LiveContext' never substitutes for
a stored row (relocated from the former Koios @indexedFundingUtxos@,
provider dependency dropped; #257 MOD-257-COMPOSITION's N2C half is gone
with it).
-}
fundingOutputsProgram ::
    Text -> ChainQuery (Either ChainQueryError [(TxIn, TxOut ConwayEra)])
fundingOutputsProgram address =
    payerUtxos [address] `andThen` (pure . convertFunding)
  where
    convertFunding indexed = do
        unless (all ((== address) . chainAssetAddress) indexed) $
            Left (DecodingFailure "indexer returned a payer output at a different address")
        traverse chainAssetUtxoToLedgerOutput indexed

{- | #262 (FUN-262-PUBLISH-PROGRAM): the publish phase's whole read set. One
address, one operation -- named as its own program because a publish phase's
acquisition IS its funding, and naming it keeps every build phase in this
module a program rather than leaving one caller reaching for an operation
directly.
-}
publishProgram :: Text -> ChainQuery (Either ChainQueryError [(TxIn, TxOut ConwayEra)])
publishProgram = fundingOutputsProgram

{- | #262: find the paired output the board\/output operation already
resolved for one PURE-selected 'BoardEntry', and reconstruct it -- never a
second acquisition just to spend the entry 'BoardTx.selectBoardEntry'
picked.
-}
pairedBoardOutput ::
    BoardEntry -> [(BoardEntry, ChainAssetUtxo)] -> Either String (TxIn, TxOut ConwayEra)
pairedBoardOutput entry catalogWithOutputs =
    case find ((== entry) . fst) catalogWithOutputs of
        Nothing -> Left "board catalog entry has no matching acquired output"
        Just (_entry, utxo) ->
            either (Left . show) Right (chainAssetUtxoToLedgerOutput utxo)

{- | #262 (FUN-262-BOARD-WRITE-PROGRAM): board post's whole phase read set as
one program -- the board's own reference output plus funding (post never
reads the catalog: it creates a NEW entry, it does not select an existing
one).
-}
boardWriteProgram ::
    EndpointBoardInfo ->
    Text ->
    ChainQuery
        (Either ChainQueryError ((TxIn, TxOut ConwayEra), [(TxIn, TxOut ConwayEra)]))
boardWriteProgram info fundingAddress =
    boardReferenceOutputProgram info
        `andThen` \ref -> fmap ((,) ref <$>) (fundingOutputsProgram fundingAddress)

{- | #262 (FUN-262-BOARD-CATALOG-PROGRAM): board update\/retire's whole phase
read set as one program -- the board's own reference output, the complete
catalog paired with each entry's own acquired output, and funding.

The catalog and the outputs arrive from ONE operation
('Cardano.KERI.ChainQuery.Program.boardCatalogWithOutputs'), so selecting an
entry afterward is pure and needs no second acquisition. \#240 achieved the
same thing by composing two raw store reads by hand; the difference is that
the identity agreement between an entry and its output is now the
operation's guarantee rather than this module's.
-}
boardCatalogProgram ::
    EndpointBoardInfo ->
    Text ->
    ChainQuery
        ( Either
            ChainQueryError
            ( (TxIn, TxOut ConwayEra)
            , [(BoardEntry, ChainAssetUtxo)]
            , [(TxIn, TxOut ConwayEra)]
            )
        )
boardCatalogProgram info fundingAddress =
    boardReferenceOutputProgram info
        `andThen` \ref ->
            boardCatalogWithOutputs (boardLocatorFor info)
                `andThen` \catalog ->
                    fmap ((,,) ref catalog <$>) (fundingOutputsProgram fundingAddress)

{- | The board locator every board write verb resolves against: the
manifest's own board identity.

Safe to take from the manifest rather than from the frozen constants because
'readEndpointBoardManifest' rejects a manifest whose board policy or address
differs from them (@consumerErrors@) before any verb reaches this point --
declared as REL-262-BOARD-FROZEN-IDENTITY. The local interpreter re-checks
the policy against the frozen value anyway, so a manifest that somehow
carried another identity fails closed rather than reading someone else's
board.
-}
boardLocatorFor :: EndpointBoardInfo -> BoardLocator
boardLocatorFor info =
    BoardLocator
        { boardLocatorPolicyId = endpointBoardPolicyId info
        , boardLocatorAddress = endpointBoardAddress info
        }

{- | #240 (N-026\/N-027\/DAT-240-LOCAL-SETTINGS): every board write verb
dispatches neither 'currentCheckpoint' nor 'liveCheckpoints' -- the
checkpoint identity is genuinely 'Nothing', never a fabricated value. The
board address is real and validated ('Just').
-}
boardLocalSettingsFor :: FilePath -> EndpointBoardInfo -> Either String LocalSettings
boardLocalSettingsFor storePath info = do
    boardAddr <- decodeAddress (endpointBoardAddress info)
    pure
        LocalSettings
            { localStorePath = storePath
            , localCheckpointIdentity = Nothing
            , localBoardIdentity = Just boardAddr
            }

{- | #240 (N-026\/N-027\/DAT-240-LOCAL-SETTINGS): 'deploy'\/'board deploy'
dispatch neither 'currentCheckpoint'\/'liveCheckpoints' nor 'boardCatalog'
(there is no manifest yet to source either identity from -- deploy
PRODUCES the manifest) -- both identities are genuinely 'Nothing', never a
fabricated value.
-}
deployLocalSettingsFor :: FilePath -> LocalSettings
deployLocalSettingsFor storePath =
    LocalSettings
        { localStorePath = storePath
        , localCheckpointIdentity = Nothing
        , localBoardIdentity = Nothing
        }

{- | #240 (RQ-240-06): constructs 'withLiveContext''s observation
capability from the SAME already-open local 'scope'
('Cardano.KERI.Indexer.ChainQuery.localTransactionSettled', a fresh
temporal probe on the held-open runner, N-017), never a fresh store
bracket per poll.
-}
awaitLocalTransaction :: LocalQueryScope cf op -> Int -> TxId -> IO ()
awaitLocalTransaction scope timeoutSeconds txId = do
    started <- getCurrentTime
    let loop = do
            observed <- try (localTransactionSettled scope txId)
            case observed of
                Right True -> pure ()
                Right False -> retry started
                Left (_ :: SomeException) -> retry started
        retry startedAt = do
            now <- getCurrentTime
            if diffUTCTime now startedAt >= fromIntegral timeoutSeconds
                then fail $ "transaction settlement timed out: " <> T.unpack (renderTransactionId txId)
                else threadDelay 2_000_000 >> loop
    loop

deployLiveConfig :: DeploySettings -> LiveConfig
deployLiveConfig settings =
    LiveConfig
        { liveNetworkMagic = deployNetworkMagic settings
        , liveNodeSocket = deployNodeSocket settings
        , liveSigningKeyFile = deploySigningKeyFile settings
        , liveFundingAddressText = deployFundingAddress settings
        , liveTimeoutSeconds = deployTimeoutSeconds settings
        }

boardLiveConfig :: BoardTransactionSettings -> LiveConfig
boardLiveConfig settings =
    LiveConfig
        { liveNetworkMagic = boardTransactionNetworkMagic settings
        , liveNodeSocket = boardTransactionNodeSocket settings
        , liveSigningKeyFile = boardTransactionPayer settings
        , liveFundingAddressText = boardTransactionFundingAddress settings
        , liveTimeoutSeconds = boardTransactionTimeoutSeconds settings
        }

{- | #240 (N-022\/N-023): each artifact's funding is its own phase snapshot
-- publishing artifact N changes the payer's live UTxOs before artifact
N+1's funding can be read, a genuine causal separation, never a needless sequence of
otherwise-simultaneous reads. 'publishQueryReferences' stays a fresh
per-poll local settlement probe ('localReferenceObservation'), exactly
like every other post-submit temporal observation in this module.
-}
publishArtifactsLive ::
    LocalQueryScope cf op ->
    DeploySettings ->
    LiveContext ->
    [ScriptArtifact] ->
    IO [(Text, Reference)]
publishArtifactsLive scope settings context = traverse publishArtifact
  where
    publishArtifact artifact = do
        funding <-
            acquire scope (publishProgram (liveFundingAddressText (liveConfig context)))
        published <-
            publishScripts
                PublishConfig
                    { publishRuntime = liveTransactionRuntime context
                    , publishInputUtxos = funding
                    , publishFundingAddress = liveFundingAddress context
                    , publishReferenceLovelace =
                        deployReferenceLovelace settings
                    , publishQueryReferences =
                        localReferenceObservation scope
                            >=> either (fail . show) pure
                    , publishTimeoutSeconds =
                        deployTimeoutSeconds settings
                    }
                [artifact]
        case published of
            [reference] -> pure reference
            _ -> fail "single-artifact publisher returned an impossible cardinality"

resolveSourceCommit :: DeploySettings -> IO Text
resolveSourceCommit settings =
    case deploySourceCommit settings of
        Nothing ->
            fail
                "--source-commit is required; production composition does not inspect Git through a subprocess"
        Just commit -> pure (T.toLower commit)

publicationTimestamp :: IO Text
publicationTimestamp =
    T.pack . formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ"
        <$> getCurrentTime

registerPreflight ::
    Text ->
    Int ->
    Bool ->
    Bool ->
    Int ->
    [BoardEntry] ->
    InceptionExport ->
    Either String ()
registerPreflight network networkMagic allowUnlisted allowExisting existingCount catalog inception = do
    unless (network == "preprod" && networkMagic == 1) $
        Left "M1 V1 registration supports only preprod network magic 1"
    when (existingCount < 0) $
        Left "checkpoint discovery count cannot be negative"
    when (not allowExisting && existingCount == 1) $
        Left "checkpoint already registered; refusing before premint"
    when (not allowExisting && existingCount > 1) $
        Left "checkpoint discovery is ambiguous; refusing before premint"
    let witnesses = cdWitnesses (inceptionDatum inception)
        missing = missingBoardWitnesses witnesses catalog
    when (not allowUnlisted && not (null missing)) $
        Left $
            show (length missing)
                <> "/"
                <> show (length witnesses)
                <> " declared witnesses are absent from the verified board; pass \
                   \--allow-unlisted-witnesses to acknowledge reduced watchability"

verifySourceTree :: FilePath -> Text -> IO ()
verifySourceTree repository commit = do
    unless
        (T.length commit == 40 && T.all isHexDigit commit)
        (fail "source commit must be exactly 40 hexadecimal characters")
    sourcePresent <- doesDirectoryExist (repository <> "/onchain")
    unless sourcePresent $
        fail "source repository has no onchain/ directory"
