{-# LANGUAGE GADTs #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.ScriptCensus
Description : The source census of version remnants, its self-test and the emission of the register's identity
-}
module Cardano.KERI.Deployment.ScriptCensus (
    emitRegisterIdentity,
    derivedControlMain,
) where

import Cardano.KERI.Deployment.Script (ScriptArtifact (..), Validator (..), scriptHashText)
import Cardano.KERI.Deployment.ScriptArityFixture
import Control.Exception (SomeException, displayException, try)
import Crypto.Hash (Digest, SHA256, hash)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Data qualified as SYB
import Data.Either (lefts, rights)
import Data.Foldable (forM_)
import Data.List (isInfixOf, isPrefixOf, isSuffixOf, nub, sort, tails)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GHC.Data.EnumSet qualified as EnumSet
import GHC.Data.FastString (mkFastString)
import GHC.Data.StringBuffer (stringToStringBuffer)
import GHC.Hs.Expr (HsExpr (HsApp, HsVar))
import GHC.Hs.Extension (GhcPs)
import GHC.LanguageExtensions.Type (Extension)
import GHC.Parser (parseModule)
import GHC.Parser.Lexer (
    ParseResult (PFailed, POk),
    ParserOpts,
    initParserState,
    mkParserOpts,
    unP,
 )
import GHC.Types.Name.Occurrence (occNameString)
import GHC.Types.Name.Reader (RdrName, rdrNameOcc)
import GHC.Types.SrcLoc (GenLocated (L), mkRealSrcLoc)
import GHC.Utils.Error (emptyDiagOpts)
import System.Directory (
    createDirectoryIfMissing,
    doesDirectoryExist,
    doesFileExist,
    listDirectory,
 )
import System.Environment (setEnv)
import System.Exit (ExitCode (..), exitSuccess, exitWith)
import System.FilePath (takeExtension, (</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.IO (closeFd, createFile, dupTo, stdError, stdOutput)
import System.Posix.Process (
    ProcessStatus (..),
    executeFile,
    exitImmediately,
    forkProcess,
    getProcessStatus,
 )

{- | Emit the corrected register's deployment identity for the M8 compiled
target recipe.

Every field is computed here, from the live blueprint and the production
derivation, so the recipe prints the identity the deployment would actually
publish rather than a value restated beside it.  The program digest is the
SHA-256 of the exact @compiledCode@ hex the blueprint carries, which is how the
flake extracts the program the Lean CEK executes; the recipe requires the two
digests to be equal, so the announced identity and the executed program cannot
be different validators.
-}
emitRegisterIdentity :: IO ()
emitRegisterIdentity = do
    fixture <- withFixture
    validator <- blueprintValidator fixture registerTitle
    hex <-
        maybe
            (fail "the register carries no compiled code")
            pure
            (vCompiledCode validator)
    artifact <- registerArtifact fixture
    applied <- registerArguments fixture
    putStrLn $
        "register-identity title="
            <> T.unpack registerTitle
            <> " program_sha256="
            <> T.unpack (sha256Hex (TE.encodeUtf8 hex))
            <> " script_hash="
            <> T.unpack (scriptHashText (artifactScriptHash artifact))
            <> " declared_args="
            <> show (length (vParameters validator))
            <> " applied_args="
            <> show (length applied)

sha256Hex :: ByteString -> Text
sha256Hex bytes =
    TE.decodeUtf8 (convertToBase Base16 (hash bytes :: Digest SHA256))

{- | Constructor internals the PublishedBy path actually uses.

These are not a parallel 'AppliedBy' list.  Names declared by
'groupBoundaries' enter 'applierNames' by derivation.
-}
primitiveHeads :: [String]
primitiveHeads =
    [ "applyDataArgs"
    , "applyProgram"
    , "mkAppliedArtifact"
    , "runProgram"
    ]

{- | The production appliers whose application expressions the census
inventories.

These are identifier names, not source patterns.  The census asks the syntax
tree which expressions apply a function whose head is one of these names, so a
call spelled across three lines, wrapped in parentheses, carrying a type
annotation, or sharing a line with another call is the same one row as a call
spelled plainly — which is exactly the class of question the rejected
source-text control could not answer.

The set is the constructor internals plus every 'AppliedBy' name.  A
hand-maintained parallel list is the defect this derivation closes.
-}
applierNames :: [String]
applierNames = nub (primitiveHeads ++ appliedByNames)

{- | Directory names the walk never descends into.

Build output is not source: a generated module inside @dist-newstyle@ is not a
production applier and its presence must not be able to move a census count.
The list is skipped by name rather than by content, so it cannot be used to
excuse a tracked source file.
-}
skippedDirectories :: [FilePath]
skippedDirectories =
    [ ".git"
    , ".lake"
    , ".stack-work"
    , "dist-newstyle"
    , "node_modules"
    , "result"
    ]

{- | The two source paths the self-test mutates, named once.

They are the production surfaces the frozen gate's probes edit: the deployment
script module that carries the version-shaped deployment constants, and the
Cage transaction builder that is the one production applier outside
@offchain/deployment@.
-}
deploymentScriptPath :: FilePath
deploymentScriptPath = deploymentModule "Script"

{- | A module of the censused deployment library, by its module name.

The census tables below name several of these, and spelling the shared prefix
once keeps a table row from silently naming a path that does not exist: a
misspelled path would appear as a @missing@ row rather than as a typo.
-}
deploymentModule :: String -> FilePath
deploymentModule name =
    "offchain/deployment/Cardano/KERI/Deployment/" <> name <> ".hs"

{- | A module of the registry builders, by its module name: the registry's scripts, terms and record files moved there from the deployment library, with the
builders, and the census follows them.
-}
registryBuildersModule :: String -> FilePath
registryBuildersModule name =
    "offchain/registry-builders/Cardano/KERI/Deployment/" <> name <> ".hs"

-- | The single declared production applier outside the deployment directory.
cageBuilderPath :: FilePath
cageBuilderPath = "offchain/e2e/CageTxBuilder.hs"

{- | Deployment proof that drives production appliers as a test.

It is not a production application surface, but it necessarily mentions
'AppliedBy' names.  The discovery sweep would otherwise treat those
mentions as an incomplete horizon.
-}
entitlementSpecPath :: FilePath
entitlementSpecPath =
    "offchain/deployment-test/Cardano/KERI/Deployment/BountyEntitlementSpec.hs"

{- | The registry derivation specification, which applies parameters to the compiled programs on its own, apart from the
production derivation, to compare the artifacts the derivation produces. It is a test that applies, so it is counted
beside the production appliers and its applications are declared.
-}
registryScriptsSpecPath :: FilePath
registryScriptsSpecPath =
    "offchain/deployment-test/Cardano/KERI/Deployment/RegistryScriptsSpec.hs"

{- | The checkpoint E2E driver, which applies the #271 commitment parameters to
deploy that program on a throwaway devnet (#280).

Like 'entitlementSpecPath' it DRIVES the stable production applier as a test:
it publishes no manifest, address or release identity, so it is excluded rather
than declared beside 'cageBuilderPath'.  The
@checkpoint-e2e-exclusion-removed@ leg proves that exclusion load-bearing.
-}
checkpointE2EDriverPath :: FilePath
checkpointE2EDriverPath = "offchain/e2e/CheckpointTxBuilder.hs"

{- | The module of the checkpoint E2E driver that holds its devnet bring-up and
the deployment of the commitment program, split from the driver; excluded like it.
-}
checkpointE2EDevnetPath :: FilePath
checkpointE2EDevnetPath = "offchain/e2e/E2E/Checkpoint/Devnet.hs"

{- | The consumer E2E specification, which applies the consumer context and
parameters to the example consumer validator to deploy it on a throwaway
devnet (#343).  It publishes no deployment identity, so it is excluded from
the horizon like the checkpoint E2E driver.
-}
consumerE2ESpecPath :: FilePath
consumerE2ESpecPath = "offchain/e2e/ConsumerE2ESpec.hs"

{- | One census row: a module, an identifier, and how many times that identifier
occurs in that module's syntax tree.

The count is an occurrence count over AST nodes, never over lines or matches,
so two occurrences on one line are two and a mention inside a comment or a
string literal is none.
-}
data CensusRow = CensusRow FilePath String Int
    deriving stock (Eq, Ord, Show)

-- | A census row in the form the control prints when it disagrees.
renderRow :: CensusRow -> String
renderRow (CensusRow path name count) =
    path <> ":" <> name <> "=" <> show count

{- | Where the census looks, as a value rather than as a constant.

It is a value so that every skip and exclusion the control relies on can be
perturbed by the self-test and shown to be load-bearing.  An exclusion that
cannot be shown to matter is indistinguishable from a suppression.
-}
data ScanConfig = ScanConfig
    { scanRoot :: FilePath
    , scanHorizonRoots :: [FilePath]
    , scanHorizonExtras :: [FilePath]
    , scanExclusions :: [FilePath]
    }

{- | The censused horizon at this candidate.

@offchain/deployment@ and @offchain/registry-builders@ enter by directory walk, so a new production deployment
module is covered automatically and cannot rot out of the horizon.  The Cage
builder is hand-declared because it is the one production applier outside that
directory, and a hand-declared path is guarded twice: it must exist, and the
discovery sweep independently fails if any other module mentions an applier.

The three exclusions are this module, which necessarily names every applier;
'BountyEntitlementSpec', which drives production appliers as a test; and the
checkpoint E2E driver, which drives one on a throwaway devnet.  Leaving this
module inside the horizon would make the control a census of itself, and
leaving either test driver in the discovery sweep would report a harness
exercising the production applier as an undeclared application surface.  Each
exclusion is proved load-bearing by its own falsification leg.
-}
defaultScanConfig :: FilePath -> ScanConfig
defaultScanConfig root =
    ScanConfig
        { scanRoot = root
        , scanHorizonRoots = ["offchain/deployment", "offchain/registry-builders"]
        , scanHorizonExtras = [cageBuilderPath, registryScriptsSpecPath]
        , scanExclusions =
            [ "offchain/deployment-test/Cardano/KERI/Deployment/ScriptAritySpec.hs"
            , "offchain/deployment-test/Cardano/KERI/Deployment/ScriptArityFixture.hs"
            , "offchain/deployment-test/Cardano/KERI/Deployment/ScriptCensus.hs"
            , entitlementSpecPath
            , checkpointE2EDriverPath
            , checkpointE2EDevnetPath
            , consumerE2ESpecPath
            ]
        }

{- | What one scan concluded.

The three outcomes are deliberately distinct exit codes.  A broken instrument
must never be readable as a catch: if the parser fails, an exclusion is stale,
or the blueprint cannot be loaded, the control reports 2 and no caller can
mistake that for the 1 it returns when the census genuinely disagrees.
-}
data ScanVerdict
    = -- | applications, version occurrences, blueprint groups, removed, kept
      ScanClean Int Int Int Int Int
    | -- | the census disagrees with what this control declares
      ScanCatch [String]
    | -- | the instrument could not answer, and says so instead of passing
      ScanBroken String

-- | 0 clean, 1 census catch, 2 broken instrument.
verdictCode :: ScanVerdict -> Int
verdictCode ScanClean{} = 0
verdictCode ScanCatch{} = 1
verdictCode ScanBroken{} = 2

{- | Every Haskell module under one relative directory, as paths relative to the
scan root, sorted.
-}
haskellFiles :: FilePath -> FilePath -> IO [FilePath]
haskellFiles root relative = do
    isDirectory <- doesDirectoryExist (root </> relative)
    if not isDirectory
        then pure []
        else do
            entries <- listDirectory (root </> relative)
            fmap (sort . concat) (mapM descend entries)
  where
    descend entry
        | entry `elem` skippedDirectories = pure []
        | otherwise = do
            let child = if null relative then entry else relative </> entry
            isDirectory <- doesDirectoryExist (root </> child)
            if isDirectory
                then haskellFiles root child
                else pure [child | takeExtension child == ".hs"]

{- | The exact module list the census observes, or the reason it cannot be
built.

Every failure here is fail-closed.  A declared extra that no longer exists, an
exclusion that no longer names a file, or a horizon walk that found nothing are
all reported as a broken instrument, because each of them is a way for a census
to report success while observing less than it claims.
-}
resolveHorizon :: ScanConfig -> IO (Either String [FilePath])
resolveHorizon config = do
    perRoot <- mapM (haskellFiles (scanRoot config)) (scanHorizonRoots config)
    let walked = concat perRoot
    missingExtras <- absentPaths (scanHorizonExtras config)
    staleExclusions <- absentPaths (scanExclusions config)
    let horizon = sort (nub (walked <> scanHorizonExtras config))
        kept = filter (`notElem` scanExclusions config) horizon
    pure $ case () of
        ()
            | not (null missingExtras) ->
                Left ("declared horizon paths absent: " <> show missingExtras)
            | not (null staleExclusions) ->
                Left ("declared exclusions absent: " <> show staleExclusions)
            | any null perRoot ->
                Left ("no modules under one of " <> show (scanHorizonRoots config))
            | null kept ->
                Left "every horizon module is excluded"
            | otherwise -> Right kept
  where
    absentPaths = fmap concat . mapM check
    check path = do
        present <- doesFileExist (scanRoot config </> path)
        pure [path | not present]

{- | The conservative discovery sweep over everything the census does not
observe.

This is a substring sweep, and that is deliberate: it decides /routing/, never
/admission/.  Admission is the syntax tree's job.  A substring sweep can only
over-report, and over-reporting fails the scan, so the failure mode it has is
the safe one.  Its purpose is that the hand-declared half of the horizon cannot
silently stop being complete — the exact rot that falsified this slice's earlier
source-text controls three times.
-}
discoverySweep :: ScanConfig -> [FilePath] -> IO (Either String ())
discoverySweep config horizon = do
    everything <- haskellFiles (scanRoot config) ""
    let outside =
            [ path
            | path <- everything
            , path `notElem` horizon
            , path `notElem` scanExclusions config
            ]
    mentions <- mapM mentioning outside
    pure $ case sort (concat mentions) of
        [] -> Right ()
        found ->
            Left ("appliers mentioned outside the horizon: " <> show found)
  where
    mentioning path = do
        source <- readSource (scanRoot config </> path)
        pure [path | any (`isInfixOf` source) applierNames]

{- | Observe every module in the horizon, or fail on the first module the
parser cannot answer for.

A parse error is a scan failure, never a skip and never a catch.  A parser that
failed open would censuse nothing while reporting success.
-}
observeHorizon ::
    ScanConfig ->
    [FilePath] ->
    IO (Either String ([CensusRow], [CensusRow]))
observeHorizon config horizon = do
    observations <- mapM observe horizon
    pure $ case lefts observations of
        (reason : _) -> Left reason
        [] ->
            let pairs = rights observations
             in Right
                    ( sort (concatMap fst pairs)
                    , sort (concatMap snd pairs)
                    )
  where
    observe path = do
        source <- readSource (scanRoot config </> path)
        pure (observeModule path source)

{- | The Haskell dialect this control parses.

'GHC.Parser' is given its permitted extension set explicitly; it does not read a
module's own @LANGUAGE@ pragmas, because in a real compilation the driver does
that.  The dialect is therefore declared here rather than discovered, and a
module outside it is a scan /failure/, never a silent skip.  Measured at the
repair base: the horizon's own pragmas are @DataKinds@, @NumericUnderscores@,
@OverloadedStrings@, @ScopedTypeVariables@ and @TypeApplications@, and the rest
is @GHC2021@ plus the package's @default-extensions@.
-}
declaredDialect :: [String]
declaredDialect =
    [ "BangPatterns"
    , "BinaryLiterals"
    , "DataKinds"
    , "DerivingStrategies"
    , "DerivingVia"
    , "DuplicateRecordFields"
    , "EmptyCase"
    , "ExistentialQuantification"
    , "ExplicitForAll"
    , "ExplicitNamespaces"
    , "FlexibleContexts"
    , "FlexibleInstances"
    , "GADTs"
    , "GADTSyntax"
    , "HexFloatLiterals"
    , "ImportQualifiedPost"
    , "InstanceSigs"
    , "KindSignatures"
    , "LambdaCase"
    , "MultiParamTypeClasses"
    , "MultiWayIf"
    , "NamedFieldPuns"
    , "NamedWildCards"
    , "NumericUnderscores"
    , "OverloadedStrings"
    , "PatternSynonyms"
    , "PolyKinds"
    , "PostfixOperators"
    , "RankNTypes"
    , "RecordWildCards"
    , "ScopedTypeVariables"
    , "StandaloneDeriving"
    , "StandaloneKindSignatures"
    , "StarIsType"
    , "StrictData"
    , "TupleSections"
    , "TypeApplications"
    , "TypeFamilies"
    , "TypeOperators"
    , "ViewPatterns"
    ]

{- | Resolve the declared dialect against the parser's own extension
enumeration.

The names are checked against @[minBound .. maxBound]@ rather than trusted, so a
name this parser does not know is reported instead of quietly contributing no
extension and leaving the dialect narrower than it reads.
-}
dialect :: Either String (EnumSet.EnumSet Extension)
dialect =
    case filter (`notElem` map show universe) declaredDialect of
        [] ->
            Right
                (EnumSet.fromList [e | e <- universe, show e `elem` declaredDialect])
        unknown ->
            Left ("the declared dialect names unknown extensions: " <> show unknown)
  where
    universe = [minBound .. maxBound] :: [Extension]

{- | Parser options for the declared dialect.

Comments and Haddock are deliberately not kept.  That is what makes the two
@FALSE-POSITIVE → IGNORE@ legs hold structurally: a version-shaped word inside a
comment contributes no node to the tree, so there is no suppression rule here
that could be relaxed later.
-}
parserOptions :: EnumSet.EnumSet Extension -> ParserOpts
parserOptions extensions =
    mkParserOpts extensions emptyDiagOpts [] False False False True

{- | Derive one module's application sites and version-shaped identifier
occurrences from its syntax tree.

A parse failure is 'Left', which the scan reports as a broken instrument (exit
2).  Neither the baseline probe (expects 0) nor any catch probe (expects 1)
accepts that, so a parser that stopped working cannot be mistaken for either a
clean tree or a catch.
-}
observeModule :: FilePath -> String -> Either String ([CensusRow], [CensusRow])
observeModule path source = do
    extensions <- dialect
    let state =
            initParserState
                (parserOptions extensions)
                (stringToStringBuffer source)
                (mkRealSrcLoc (mkFastString path) 1 1)
    case unP parseModule state of
        PFailed _ ->
            Left ("GHC.Parser rejected " <> path <> "; a horizon module must parse")
        POk _ parsed ->
            Right (tally (applicationSites parsed), tally (versionOccurrences parsed))
  where
    tally occurrences =
        [ CensusRow path occurrence count
        | (occurrence, count) <-
            Map.toList (Map.fromListWith (+) [(o, 1 :: Int) | o <- occurrences])
        ]

{- | Every application expression whose function spine ends in an applier.

This counts syntax-tree nodes, not lines and not tokens.  @f a b c@ is one
'HsApp' spine and therefore one site however it is laid out, which is why two
applications on one line are two sites and an application split across lines is
still one.  The spine head must be an 'HsVar': a parenthesised or annotated
application is reached by ordinary recursion instead, so it is counted exactly
once rather than once per enclosing wrapper.

Recursion continues into the arguments of a recorded site, so an applier applied
inside another applier's argument is its own site.
-}
applicationSites :: (SYB.Data a) => a -> [String]
applicationSites node = case SYB.cast node :: Maybe (HsExpr GhcPs) of
    Just expression
        | (Just applier, arguments) <- peel expression [] ->
            applier : concatMap applicationSites arguments
    _ -> concat (SYB.gmapQ applicationSites node)
  where
    peel (HsApp _ (L _ function) argument) arguments =
        peel function (argument : arguments)
    peel (HsVar _ (L _ identifier)) arguments
        | named <- occNameString (rdrNameOcc identifier)
        , named `elem` applierNames =
            (Just named, arguments)
    peel _ arguments = (Nothing, arguments)

{- | Every version-shaped name occurrence in the syntax tree.

The census is over 'RdrName' nodes, so it sees a binder, a use, and a record
field alike, and it sees them wherever the layout puts them.  It cannot see a
comment or a string literal, because neither contributes an 'RdrName'.
-}
versionOccurrences :: (SYB.Data a) => a -> [String]
versionOccurrences node = case SYB.cast node :: Maybe RdrName of
    Just identifier
        | named <- occNameString (rdrNameOcc identifier)
        , isVersionShaped (T.pack named) ->
            [named]
    _ -> concat (SYB.gmapQ versionOccurrences node)

{- | The application sites this candidate declares.

Measured from the syntax trees of the horizon at the repair base, and again after the chunk-certificate policy, a tenth
artifact of the deployment module (parameter-free: the premint is applied to its hash), and again after the transaction
builder of the freshness attestation, which applies that policy to the release's two constants (one site, no published identity).  Both
directions of 'reconcile' are checked, so a site appearing and a site
disappearing are equally a catch.
-}
declaredApplications :: [CensusRow]
declaredApplications =
    [ CensusRow deploymentScriptPath "applyCommitmentParams" 1
    , CensusRow deploymentScriptPath "applyDataArgs" 3
    , CensusRow deploymentScriptPath "applyProgram" 1
    , CensusRow deploymentScriptPath "mkAppliedArtifact" 9
    , CensusRow (registryBuildersModule "AdvanceAttestationScripts") "mkAppliedArtifact" 3
    , CensusRow (registryBuildersModule "Registry") "mkAppliedArtifact" 1
    , CensusRow (registryBuildersModule "Registry/Transaction/Attestation") "mkAppliedArtifact" 1
    , CensusRow cageBuilderPath "applyParams" 1
    , CensusRow registryScriptsSpecPath "applyDataArgs" 4
    ]

{- | The version-shaped name occurrences this candidate declares.

Every row is a name the corrected tree still uses, and each is a use rather
than a residue: the manifest, endpoint-board, registry record, attestation policy record and snapshot
schema versions are published fields, @BadVersionString@ is the codec error the attestation commands name in words, @v1CheckpointVersion@ is the surviving checkpoint-family constant the
register no longer applies, and @cageVersion@ belongs to the cage harness.  A
row disappearing is as much a catch as a row appearing, so cutting one of these
without amending this table fails the control.
-}
declaredVersions :: [CensusRow]
declaredVersions =
    [ CensusRow (registryBuildersModule "AdvanceAttestationScripts") "v1CheckpointVersion" 4
    , CensusRow (registryBuildersModule "Registry/Attestation") "BadVersionString" 1
    , CensusRow (registryBuildersModule "Registry/Files") "RecordUnknownSchemaVersion" 3
    , CensusRow (registryBuildersModule "Registry/Files") "legacySchemaVersion" 4
    , CensusRow (registryBuildersModule "Registry/Files") "attestationRecordVersion" 5
    , CensusRow (registryBuildersModule "Registry/Files") "recordSchemaVersion" 6
    , CensusRow (registryBuildersModule "Registry/Files") "version" 7
    , CensusRow deploymentScriptPath "v1CheckpointVersion" 7
    , CensusRow deploymentScriptPath "version" 8
    , CensusRow deploymentScriptPath "versionTag" 2
    , CensusRow cageBuilderPath "cageVersion" 4
    ]

{- | The facts the compiled blueprint proves about the corrected register, and
how many validator groups it classifies.

Nothing here reads source text of any language.  The declared arity comes from
the blueprint JSON, the applied arity is recovered from the artifact's own
bytes by 'appliedArguments' (which proves its recovery by re-application), and
the argument list is compared against the sibling identities this same
derivation published.  That is why the sweep's @removed@ count is a count of
proved facts rather than of deleted lines.
-}
blueprintFacts :: IO (Either String (Int, Int))
blueprintFacts = do
    outcome <- try attempt
    pure $ case outcome of
        Left err -> Left (displayException (err :: SomeException))
        Right facts -> facts
  where
    attempt = do
        fixture <- withFixture
        applied <- registerArguments fixture
        expected <- expectedRegisterArguments fixture
        let declared = declaredFor fixture registerTitle
            proved :: [(String, Bool)]
            proved =
                [ ("register declares no version-shaped parameter", not (any isVersionShaped declared))
                , ("register applies exactly its declared parameters", length applied == length declared)
                , ("register applies this derivation's own arguments", applied == expected)
                ]
        pure $ case inventoryOf (fixtureTitles fixture) of
            Left reason -> Left reason
            Right inventory -> case [name | (name, held) <- proved, not held] of
                [] -> Right (length inventory, length proved)
                unproved -> Left ("blueprint facts unproved: " <> show unproved)

{- | Compare what this control declares against what the syntax trees say.

Both directions are reported.  A census that only notices additions cannot see
an application site or a version-shaped identifier disappearing, and a
disappearance is how a control quietly stops observing the thing it exists for.
-}
reconcile :: String -> [CensusRow] -> [CensusRow] -> [String]
reconcile label declared observed =
    [ label <> " unexpected " <> renderRow row
    | row <- observed
    , row `notElem` declared
    ]
        <> [ label <> " missing " <> renderRow row
           | row <- declared
           , row `notElem` observed
           ]

{- | One scan of one tree.

The order is deliberate: horizon, then discovery sweep, then parse, then
blueprint, then reconciliation.  Everything that could make the instrument
unable to answer is settled before any verdict about the tree is formed, so a
catch is always a statement about the tree and never about the control.
-}
runScan :: ScanConfig -> IO ScanVerdict
runScan config = do
    resolved <- resolveHorizon config
    case resolved of
        Left reason -> pure (ScanBroken reason)
        Right horizon -> do
            swept <- discoverySweep config horizon
            case swept of
                Left reason -> pure (ScanBroken reason)
                Right () -> do
                    observed <- observeHorizon config horizon
                    case observed of
                        Left reason -> pure (ScanBroken reason)
                        Right (applications, versions) ->
                            conclude applications versions <$> blueprintFacts
  where
    conclude applications versions facts
        | Left reason <- facts = ScanBroken reason
        | null applications =
            ScanBroken "the horizon contains no application sites"
        | null versions =
            ScanBroken "the horizon contains no version-shaped identifiers"
        | Right (groups, removed) <- facts =
            case reconcile "application" declaredApplications applications
                <> reconcile "version" declaredVersions versions of
                [] ->
                    ScanClean
                        (sum [count | CensusRow _ _ count <- applications])
                        (sum [count | CensusRow _ _ count <- versions])
                        groups
                        removed
                        (length versions)
                differences -> ScanCatch differences

{- | Print the scan verdict.

The passing case carries its own quantities, so a pass that observed nothing is
distinguishable from a pass that observed the tree.  The @kept@ count is the
number of version-shaped identifier occurrences the census retains as declared,
and @removed@ is the number of blueprint facts proved about the corrected
register.
-}
emitScan :: ScanVerdict -> IO ()
emitScan (ScanClean applications versions groups removed kept) = do
    putStrLn $
        "S254R_DERIVED_CONTROL source=ghc-lib-parser applications="
            <> show applications
            <> " versions="
            <> show versions
            <> " blueprint_groups="
            <> show groups
    putStrLn $
        "S254-R version-remnant-sweep: PASS removed="
            <> show removed
            <> " kept="
            <> show kept
emitScan (ScanCatch differences) = do
    forM_ differences (hPutStrLn stderr)
    hPutStrLn
        stderr
        "S254-R version-remnant-sweep: FAIL the derived census disagrees"
emitScan (ScanBroken reason) =
    hPutStrLn stderr ("S254-R version-remnant-sweep: BROKEN " <> reason)

{- | The derived control's command line.

@scan@ is the production verdict; @self-test@ is the permanent RED-to-GREEN
demonstration that the frozen source-text control misses what this one catches
and cries wolf where this one is silent.
-}
derivedControlMain :: [String] -> IO ()
derivedControlMain arguments = case arguments of
    ("scan" : rest) -> case flagValue "--root" rest of
        Nothing -> usage
        Just root -> do
            verdict <- runScan (defaultScanConfig root)
            emitScan verdict
            finish (verdictCode verdict)
    ("self-test" : rest) -> case flagValue "--repo-root" rest of
        Nothing -> usage
        Just root -> do
            code <- runSelfTest root (flagValue "--legacy-ref" rest)
            finish code
    _ -> usage
  where
    usage = do
        hPutStrLn
            stderr
            "usage: scan --root DIR | self-test --repo-root DIR [--legacy-ref REF]"
        finish 2

-- | Exit with a scan verdict code.
finish :: Int -> IO ()
finish 0 = exitSuccess
finish code = exitWith (ExitFailure code)

-- | The value of a @--flag value@ pair, if it is present.
flagValue :: String -> [String] -> Maybe String
flagValue flag arguments = case dropWhile (/= flag) arguments of
    (_ : value : _) -> Just value
    _ -> Nothing

{- | One permanent RED-to-GREEN case.

@caseCatchable@ says which way round the two controls must come out.  The
frozen control must miss a catchable mutation and must cry wolf on a benign
one; the derived control must do the opposite in both directions.  Either half
failing fails the self-test, so this cannot degrade into a demonstration that
only ever shows the new control passing.
-}
data SelfTestCase = SelfTestCase
    { caseName :: String
    , caseCatchable :: Bool
    , caseEvidence :: String
    , caseMutate :: FilePath -> IO (Either String ())
    }

-- | The marker the frozen control prints when it ran to a clean conclusion.
legacyPassMarker :: String
legacyPassMarker = "S254-R version-remnant-sweep: PASS"

{- | The five challenges this slice was rejected for not answering.

Three are real defects the frozen control cannot see because it reasons about
lines: a second application on a line it already matched, a version-shaped
identifier introduced inside an existing line, and an application wearing a
type annotation.  Two are non-defects it reports anyway, because a comment and
a string literal look like source text to a source-text control and are simply
not present in a syntax tree.
-}
selfTestCases :: [SelfTestCase]
selfTestCases =
    [ SelfTestCase
        { caseName = "same-line-application"
        , caseCatchable = True
        , caseEvidence = legacyPassMarker
        , caseMutate = mutateSameLineApplication
        }
    , SelfTestCase
        { caseName = "same-line-version"
        , caseCatchable = True
        , caseEvidence = legacyPassMarker
        , caseMutate = mutateSameLineVersion
        }
    , SelfTestCase
        { caseName = "annotated-application"
        , caseCatchable = True
        , caseEvidence = legacyPassMarker
        , caseMutate = mutateAnnotatedApplication
        }
    , SelfTestCase
        { caseName = "comment-only-version"
        , caseCatchable = False
        , caseEvidence = "v1CommentOnlyVersion"
        , caseMutate = mutateCommentOnly
        }
    , SelfTestCase
        { caseName = "string-only-version"
        , caseCatchable = False
        , caseEvidence = "v1StringOnlyVersion"
        , caseMutate = mutateStringOnly
        }
    ]

{- | One falsification leg: a perturbation of the control's own configuration
or surroundings that must make it report a broken instrument.

Each leg also requires the same tree to scan clean unperturbed, so a leg cannot
pass because everything is broken.  That requirement is what makes the legs
report RED while the syntax-tree seam is missing rather than passing vacuously.
-}
data SelfTestLeg = SelfTestLeg
    { legName :: String
    , legPerturb :: FilePath -> ScanConfig -> IO (Either String ScanConfig)
    }

{- | A hidden rebinding of one 'AppliedBy' name outside the scan horizon.

Generated from 'appliedByNames', so a newly declared applier cannot enter
the census without this control covering it.  The plant is a source-only
binding: discovery must refuse it, which is how a name the scanner cannot
see is distinguished from one it can.
-}
hiddenRebindingLeg :: String -> SelfTestLeg
hiddenRebindingLeg name =
    SelfTestLeg ("hidden-rebinding-" <> name) $ \tree config -> do
        present <- doesDirectoryExist (tree </> "offchain")
        if not present
            then pure (Left "offchain is absent from the materialized tree")
            else do
                writeSource
                    (tree </> "offchain/S254RHidden" <> name <> ".hs")
                    ( unlines
                        [ "module S254RHidden" <> name <> " where"
                        , "s254r_hidden_" <> name <> " = " <> name
                        ]
                    )
                pure (Right config)

{- | Every derived skip, exclusion and fail-closed branch, each shown to be
load-bearing.

An exclusion nobody can show mattering is a suppression; a skip nobody can show
mattering is a hole.  The hidden-rebinding legs close the class that a
census row can name an applier the scanner cannot see.
-}
selfTestLegs :: [SelfTestLeg]
selfTestLegs =
    [ SelfTestLeg "exclusion-removed" $ \_ config ->
        pure (Right config{scanExclusions = []})
    , SelfTestLeg "entitlement-spec-exclusion-removed" $ \_ config ->
        pure
            ( Right
                config
                    { scanExclusions =
                        filter
                            (/= entitlementSpecPath)
                            (scanExclusions config)
                    }
            )
    , SelfTestLeg "checkpoint-e2e-exclusion-removed" $ \_ config ->
        pure
            ( Right
                config
                    { scanExclusions =
                        filter
                            (`notElem` [checkpointE2EDriverPath, checkpointE2EDevnetPath])
                            (scanExclusions config)
                    }
            )
    , SelfTestLeg "stale-exclusion" $ \_ config ->
        pure
            ( Right
                config
                    { scanExclusions =
                        scanExclusions config <> ["offchain/deployment/Absent.hs"]
                    }
            )
    , SelfTestLeg "registry-scripts-spec-extra-removed" $ \_ config ->
        pure
            ( Right
                config
                    { scanHorizonExtras =
                        filter
                            (/= registryScriptsSpecPath)
                            (scanHorizonExtras config)
                    }
            )
    , SelfTestLeg "declared-extra-absent" $ \_ config ->
        pure (Right config{scanHorizonExtras = ["offchain/e2e/Absent.hs"]})
    , SelfTestLeg "vacuous-horizon" $ \_ config ->
        pure (Right config{scanHorizonRoots = ["offchain/no-such-horizon"]})
    , SelfTestLeg "undeclared-applier-surface" $ \tree config -> do
        present <- doesDirectoryExist (tree </> "offchain")
        if not present
            then pure (Left "offchain is absent from the materialized tree")
            else do
                writeSource
                    (tree </> "offchain/S254RUndeclared.hs")
                    (unlines ["module S254RUndeclared where", "u = applyParams"])
                pure (Right config)
    , SelfTestLeg "unparseable-horizon" $ \tree config -> do
        let path = tree </> deploymentScriptPath
        source <- readSource path
        writeSource path (source <> "\ns254rUnparseable = (\n")
        pure (Right config)
    ]
        <> map hiddenRebindingLeg appliedByNames

{- | Run the self-test.

With @--legacy-ref@ the frozen control runs beside the derived one and the
markers carry both verdicts; that is the form the frozen gate consumes.
Without it only the derived half runs, so the launcher can execute the same
demonstration in CI without depending on a particular commit staying
reachable.
-}
runSelfTest :: FilePath -> Maybe String -> IO Int
runSelfTest repoRoot legacyRef = do
    caseResults <- mapM reportCase selfTestCases
    legResults <- mapM reportLeg selfTestLegs
    if and (caseResults <> legResults)
        then do
            putStrLn "S254R_DERIVED_SELFTEST selftest=pass"
            pure 0
        else do
            hPutStrLn stderr "S254R_DERIVED_SELFTEST selftest=fail"
            pure 1
  where
    reportCase testCase = do
        (line, held) <- runSelfTestCase repoRoot legacyRef testCase
        putStrLn line
        pure held
    reportLeg leg = do
        (line, held) <- runSelfTestLeg repoRoot legacyRef leg
        putStrLn line
        pure held

{- | Materialize the candidate, mutate it, and read both controls' verdicts.

The derived half always scans HEAD.  Declared census rows are measured
from this candidate; materializing the frozen source-text sweep's tree
would make every IGNORE case fail for stale counts rather than for the
parser property under test.

The frozen half, when requested, materializes the legacy ref separately
so it still runs the historical source-text sweep against that tree.
-}
runSelfTestCase ::
    FilePath -> Maybe String -> SelfTestCase -> IO (String, Bool)
runSelfTestCase repoRoot legacyRef testCase =
    withSystemTempDirectory "s254r-case" $ \scratch -> do
        let derivedTree = scratch </> "derived"
        materialized <- materializeRef repoRoot "HEAD" derivedTree
        case materialized of
            Left reason -> pure (harness reason)
            Right () -> do
                mutated <- caseMutate testCase derivedTree
                case mutated of
                    Left reason -> pure (harness reason)
                    Right () -> do
                        verdict <- runScan (defaultScanConfig derivedTree)
                        let derived = newLabel testCase (verdictCode verdict)
                        case legacyRef of
                            Nothing ->
                                pure
                                    ( marker <> " new=" <> derived
                                    , derived == expectedNew testCase
                                    )
                            Just ref ->
                                runFrozenHalf scratch ref derived
  where
    marker = "S254R_DERIVED_SELFTEST case=" <> caseName testCase
    harness reason = (marker <> " harness=broken reason=" <> show reason, False)
    runFrozenHalf scratch ref derived = do
        let frozenTree = scratch </> "frozen"
        materialized <- materializeRef repoRoot ref frozenTree
        case materialized of
            Left reason -> pure (harness reason)
            Right () -> do
                mutated <- caseMutate testCase frozenTree
                case mutated of
                    Left reason -> pure (harness reason)
                    Right () -> do
                        (code, output) <- runLegacy scratch frozenTree
                        let frozen = oldLabel testCase code output
                        pure
                            ( marker
                                <> " old="
                                <> frozen
                                <> " new="
                                <> derived
                            , frozen == expectedOld testCase
                                && derived == expectedNew testCase
                            )

{- | Run one falsification leg against the candidate tree.

Legs prove the current control's configuration is load-bearing, so they
materialize HEAD rather than the frozen source-text sweep's tree.
Both halves are required: unperturbed the tree must scan clean, perturbed it
must report a broken instrument.
-}
runSelfTestLeg :: FilePath -> Maybe String -> SelfTestLeg -> IO (String, Bool)
runSelfTestLeg repoRoot _legacyRef leg =
    withSystemTempDirectory "s254r-leg" $ \scratch -> do
        let tree = scratch </> "tree"
        materialized <- materializeRef repoRoot "HEAD" tree
        case materialized of
            Left reason -> pure (harness reason)
            Right () -> do
                clean <- runScan (defaultScanConfig tree)
                perturbed <- legPerturb leg tree (defaultScanConfig tree)
                case perturbed of
                    Left reason -> pure (harness reason)
                    Right config -> do
                        broken <- runScan config
                        pure
                            ( report (verdictCode clean) (verdictCode broken)
                            , verdictCode clean == 0 && verdictCode broken == 2
                            )
  where
    marker = "S254R_DERIVED_LEG name=" <> legName leg
    report clean broken =
        marker <> " unperturbed=" <> show clean <> " perturbed=" <> show broken
    harness reason = (marker <> " harness=broken reason=" <> show reason, False)

-- | What the frozen control must do with a mutation.
expectedOld :: SelfTestCase -> String
expectedOld testCase
    | caseCatchable testCase = "MISS"
    | otherwise = "FALSE-POSITIVE"

-- | What the derived control must do with the same mutation.
expectedNew :: SelfTestCase -> String
expectedNew testCase
    | caseCatchable testCase = "CATCH"
    | otherwise = "IGNORE"

{- | What the frozen control did, with its own output required as evidence that
it ran at all.

Without the evidence check, a frozen control that died before reaching its
first surface would exit non-zero and be recorded as a faithful
@FALSE-POSITIVE@, and one whose external tools were missing from a strict PATH
could exit zero and be recorded as a faithful @MISS@.  Both would make the
demonstration pass for the wrong reason, so neither label is available without
the frozen control's own marker in its own output.
-}
oldLabel :: SelfTestCase -> Int -> String -> String
oldLabel testCase code output
    | not (caseEvidence testCase `isInfixOf` output) = "NO-EVIDENCE"
    | caseCatchable testCase = if code == 0 then "MISS" else "CAUGHT-" <> show code
    | otherwise = if code /= 0 then "FALSE-POSITIVE" else "QUIET"

-- | What the derived control did with the same mutation.
newLabel :: SelfTestCase -> Int -> String
newLabel testCase code
    | code == 2 = "BROKEN"
    | caseCatchable testCase = if code == 1 then "CATCH" else "MISS"
    | otherwise = if code == 0 then "IGNORE" else "FALSE-POSITIVE"

{- | Run the frozen source-text control this slice replaces, against a
materialized tree.

The working directory is deliberately left alone: the frozen script reads its
surfaces from @S254R_SWEEP_ROOT@ and this is exactly how the frozen gate
invokes it, so its verdicts here are the same already-frozen facts the gate
recorded and not behaviour this slice can influence.
-}
runLegacy :: FilePath -> FilePath -> IO (Int, String)
runLegacy scratch tree = do
    let record = scratch </> "legacy.log"
        script = tree </> "scripts/check-version-remnant-sweep.sh"
    code <- spawnCapture script [] [("S254R_SWEEP_ROOT", tree)] record
    present <- doesFileExist record
    output <- if present then readSource record else pure ""
    pure (code, output)

{- | Materialize a committed tree without touching any working copy.

@git archive@ writes to a file rather than a pipe so the whole materialization
is two ordinary spawns, and the result is proved non-empty by requiring the
frozen control's own script to be present before any probe runs on it.
-}
materializeRef :: FilePath -> String -> FilePath -> IO (Either String ())
materializeRef repoRoot ref target = do
    createDirectoryIfMissing True target
    let archive = target <> ".tar"
        record = target <> ".log"
    archived <-
        spawnCapture
            "git"
            ["-C", repoRoot, "archive", "--format=tar", "-o", archive, ref]
            []
            record
    if archived /= 0
        then pure (Left ("git archive " <> ref <> " exited " <> show archived))
        else do
            extracted <-
                spawnCapture "tar" ["-x", "-f", archive, "-C", target] [] record
            if extracted /= 0
                then pure (Left ("tar exited " <> show extracted))
                else do
                    present <-
                        doesFileExist
                            (target </> "scripts/check-version-remnant-sweep.sh")
                    pure $
                        if present
                            then Right ()
                            else Left (ref <> " materialized without a sweep script")

{- | Run a program with extra environment, capture its combined output, and
return its exit code.

An exec that fails exits 127 rather than falling through into the parent's
runtime, so a missing tool is a visible failure instead of a duplicated
process.
-}
spawnCapture :: FilePath -> [String] -> [(String, String)] -> FilePath -> IO Int
spawnCapture program arguments environment output = do
    child <- forkProcess $ do
        descriptor <- createFile output 0o644
        _ <- dupTo descriptor stdOutput
        _ <- dupTo descriptor stdError
        closeFd descriptor
        forM_ environment (uncurry setEnv)
        attempt <- try (executeFile program True arguments Nothing)
        case attempt of
            Left err -> hPutStrLn stderr (displayException (err :: SomeException))
            Right () -> pure ()
        exitImmediately (ExitFailure 127)
    status <- getProcessStatus True False child
    pure $ case status of
        Just (Exited ExitSuccess) -> 0
        Just (Exited (ExitFailure code)) -> code
        Just _ -> 128
        Nothing -> 129

{- | Apply one mutation and prove it materialized before any verdict is read.

The proof is a count of occurrences in the file as written back, not a claim
that the edit was attempted.  A mutation whose anchor has moved reports the
anchor as absent instead of silently doing nothing.
-}
mutateFile ::
    FilePath ->
    FilePath ->
    (String -> Maybe String) ->
    [(String, Int)] ->
    IO (Either String ())
mutateFile tree relative transform expectations = do
    let path = tree </> relative
    present <- doesFileExist path
    if not present
        then pure (Left (relative <> " is absent from the materialized tree"))
        else do
            source <- readSource path
            case transform source of
                Nothing ->
                    pure (Left ("the mutation anchor is absent from " <> relative))
                Just mutated -> do
                    writeSource path mutated
                    written <- readSource path
                    pure $ case [ name <> "=" <> show seen <> " want " <> show want
                                | (name, want) <- expectations
                                , let seen = countOccurrences name written
                                , seen /= want
                                ] of
                        [] -> Right ()
                        wrong -> Left (relative <> ": " <> show wrong)

-- | A second application of an applier on a line that already carries one.
mutateSameLineApplication :: FilePath -> IO (Either String ())
mutateSameLineApplication tree =
    mutateFile
        tree
        cageBuilderPath
        (replaceLineSuffix anchor (anchor <> " `seq` " <> call))
        [(call, 2)]
  where
    call = "applyParams cageVersion predecessorPolicy cageCode"
    anchor = "applied = " <> call

-- | A version-shaped identifier introduced inside an existing line.
mutateSameLineVersion :: FilePath -> IO (Either String ())
mutateSameLineVersion tree =
    mutateFile
        tree
        deploymentScriptPath
        (replaceWholeLine "v1CheckpointVersion = 0" replacement)
        [("v1InjectedVersionRemnant", 2)]
  where
    replacement =
        "v1CheckpointVersion = let v1InjectedVersionRemnant = 1 \
        \in v1InjectedVersionRemnant - 1"

-- | An application wearing a type annotation.
mutateAnnotatedApplication :: FilePath -> IO (Either String ())
mutateAnnotatedApplication tree =
    mutateFile
        tree
        cageBuilderPath
        (appendLines added)
        [("s254rAnnotatedApplication", 2), (annotated, 1)]
  where
    annotated =
        "(applyParams cageVersion predecessorPolicy cageCode \
        \:: SBS.ShortByteString)"
    added =
        [ ""
        , "s254rAnnotatedApplication :: SBS.ShortByteString -> SBS.ShortByteString"
        , "s254rAnnotatedApplication cageCode ="
        , "    " <> annotated
        ]

-- | A version-shaped word that exists only inside a comment.
mutateCommentOnly :: FilePath -> IO (Either String ())
mutateCommentOnly tree =
    mutateFile
        tree
        deploymentScriptPath
        ( replaceWholeLine
            "v1NetworkDiscriminator = 0"
            "v1NetworkDiscriminator = 0 -- v1CommentOnlyVersion"
        )
        [("v1CommentOnlyVersion", 1)]

-- | A version-shaped word that exists only inside a string literal.
mutateStringOnly :: FilePath -> IO (Either String ())
mutateStringOnly tree =
    mutateFile
        tree
        deploymentScriptPath
        (appendLines ["", "s254rStringOnly = \"v1StringOnlyVersion\""])
        [("v1StringOnlyVersion", 1)]

-- | Replace an exact line suffix wherever it ends a line.
replaceLineSuffix :: String -> String -> String -> Maybe String
replaceLineSuffix suffix replacement source
    | not (any (suffix `isSuffixOf`) sourceLines) = Nothing
    | otherwise = Just (unlines (map rewrite sourceLines))
  where
    sourceLines = lines source
    rewrite line
        | suffix `isSuffixOf` line =
            take (length line - length suffix) line <> replacement
        | otherwise = line

-- | Replace an exact whole line wherever it occurs.
replaceWholeLine :: String -> String -> String -> Maybe String
replaceWholeLine target replacement source
    | target `notElem` sourceLines = Nothing
    | otherwise = Just (unlines (map rewrite sourceLines))
  where
    sourceLines = lines source
    rewrite line
        | line == target = replacement
        | otherwise = line

-- | Append lines to a module.
appendLines :: [String] -> String -> Maybe String
appendLines added source = Just (unlines (lines source <> added))

-- | How many times one string occurs in another, overlaps included.
countOccurrences :: String -> String -> Int
countOccurrences needle haystack =
    length [() | candidate <- tails haystack, needle `isPrefixOf` candidate]

{- | Read a source file as text without depending on the process locale.

The control runs inside build sandboxes whose locale is @C@, where a
locale-sensitive read would throw on the first non-ASCII byte and a fail-closed
scan would report a broken instrument for an unrelated reason.
-}
readSource :: FilePath -> IO String
readSource path = T.unpack . TE.decodeUtf8 <$> BS.readFile path

-- | Write a source file as UTF-8, for the same reason.
writeSource :: FilePath -> String -> IO ()
writeSource path = BS.writeFile path . TE.encodeUtf8 . T.pack
