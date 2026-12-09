{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Indexer.LocalWritePath.EntrypointSpec
Description : The board commands run through the local write path against an in-memory store
-}
module Cardano.KERI.Indexer.LocalWritePath.EntrypointSpec (
    expectCompletePhase,
    expectIncompletePhase,
    expectLocatorDisagreement,
    entrypointFundingSeedWithout,
    entrypointFundingSeed,
    entrypointBoardReferenceSeed,
    entrypointBoardReferenceSeedAtWrongLocator,
    entrypointFirstWitnessIdentifier,
    withBoundaryProbe,
    entrypointBoardDeploy,
    entrypointBoardPost,
    entrypointBoardUpdate,
    entrypointBoardRetire,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.Deployment.CLI (
    BoardPostSettings (..),
    BoardRetireSettings (..),
    BoardTransactionSettings (..),
    BoardUpdateSettings (..),
    DeploySettings (..),
    LiveOpener,
    LocalOpener,
    runBoardDeployWith,
    runBoardPostWith,
    runBoardRetireWith,
    runBoardUpdateWith,
 )
import Cardano.KERI.Deployment.EndpointBoard (EndpointRecord (..))
import Cardano.KERI.Deployment.EndpointBoardManifest (
    EndpointBoardInfo (..),
    EndpointBoardManifest (..),
    frozenEndpointBoardAddress,
    frozenEndpointBoardPolicyId,
    writeEndpointBoardManifestAtomic,
 )
import Cardano.KERI.Deployment.LiveRuntime (LiveContext (..))
import Cardano.KERI.Deployment.Manifest (
    BlueprintInfo (..),
    NetworkInfo (..),
    Reference (..),
    SourceInfo (..),
 )
import Cardano.KERI.Deployment.Script (ScriptArtifact (artifactProgram), deriveBoardV0Script, loadBlueprint, mkCageScript)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.KERI.Indexer.ChainQuery (LocalQueryScope (..), LocalSettings (..))
import Cardano.KERI.Indexer.LocalWritePath.Fixtures
import Cardano.KERI.TestSupport.Indexer (blockHash, sampleTxIn)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script, TxOut, eraProtVerLow)
import Cardano.Ledger.Credential (Credential (KeyHashObj), StakeReference (StakeRefNull))
import Cardano.Ledger.Hashes (KeyHash (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Node.Client.UTxOIndexer.Columns (Cols)
import Cardano.Node.Client.UTxOIndexer.Indexer (
    IndexerHandle (..),
    UtxoOp (..),
    withInMemoryIndexerRunner,
 )
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Codec.Binary.Bech32 qualified as Bech32
import Control.Exception (Exception, SomeException, throwIO, try)
import Data.Aeson (encode, object, (.=))
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word8)
import Database.KV.Transaction (RunTransaction (..))
import System.Directory (createDirectoryIfMissing)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (expectationFailure, shouldBe)

{- | Marks that a production entrypoint reached the point where acquired
values are handed to the transaction builder, and carries the acquisition
count observed AT that moment -- so "one acquisition for the whole phase"
and "no acquisition after the boundary" are two separate, separately
falsifiable readings rather than one number read at the end.
-}
data BoundaryProbe = BoundaryProbe
    { probeAcquisitions :: IORef Int
    , probeAtBoundary :: IORef (Maybe Int)
    }

newBoundaryProbe :: IO BoundaryProbe
newBoundaryProbe = BoundaryProbe <$> newIORef 0 <*> newIORef Nothing

markBoundary :: BoundaryProbe -> IO ()
markBoundary probe =
    readIORef (probeAcquisitions probe)
        >>= writeIORef (probeAtBoundary probe) . Just

{- | Thrown the instant a production entrypoint reaches its builder
boundary. The live bracket is NOT universally that boundary: for the two
publish verbs it opens BEFORE the acquisition, so using it as one would
prove nothing -- 'publishBoundaryLiveOpener' exists for exactly that case.
-}
data ReachedBuilderBoundary = ReachedBuilderBoundary
    deriving stock (Show, Eq)

instance Exception ReachedBuilderBoundary

{- | The real 'LocalOpener' every entrypoint under test receives. Unlike
'entrypointCountingLocalOpener' it honours the 'LocalSettings' the
production entrypoint computed -- the board verbs' acquisition calls
'localBoardCatalogWithOutputs', which fails closed on a 'Nothing' board
identity, so hard-coding 'Nothing' would stop those phases inside the
acquisition and re-create the degeneracy this harness removes.
-}
boundaryLocalOpener :: BoundaryProbe -> RunTransaction IO cf Cols op -> LocalOpener
boundaryLocalOpener probe runner settings action =
    action
        LocalQueryScope
            { localScopeRunner = countingRunner (probeAcquisitions probe) runner
            , localScopeCheckpointIdentity = localCheckpointIdentity settings
            , localScopeBoardIdentity = localBoardIdentity settings
            }

{- | The builder boundary for the three verbs that acquire BEFORE opening the
live bracket (board post\/update\/retire): the
bracket itself. Records the count first, then throws, so the acquisition
total is captured at the boundary rather than after unwinding.
-}
boundaryLiveOpener :: BoundaryProbe -> LiveOpener
boundaryLiveOpener probe _config _observeTransaction _action = do
    markBoundary probe
    throwIO ReachedBuilderBoundary

{- | The builder boundary for the board publish verb
(@runBoardDeployWith@), whose local acquisition runs INSIDE the live
bracket's own callback ('publishArtifactsLive' needs the live funding
address, which only 'LiveConfig' supplies). Their boundary is the first
'TransactionRuntime' operation 'publishScripts' performs, so the bracket is
entered for real and the stand-in runtime marks the boundary.
-}
publishBoundaryLiveOpener :: BoundaryProbe -> Addr -> LiveOpener
publishBoundaryLiveOpener probe fundingAddress config _observeTransaction action =
    action
        LiveContext
            { liveTransactionRuntime = boundaryRuntime probe
            , liveProvider = boundaryProvider probe
            , liveFundingAddress = fundingAddress
            , liveConfig = config
            }

{- | A stand-in N2C 'Provider' whose every query marks the builder boundary
and stops. 'LiveContext''s provider field is STRICT, so an @error@ thunk
there is forced the moment the context is constructed -- before the local
acquisition this property observes has even run, which would make the
publish verbs unprovable for a reason that has nothing to do with them.
Every field is a function or an action, so the record itself is a perfectly
ordinary value; only USING it stops, which is the honest reading: the
publish path must reach its builder before it ever needs a node.
-}
boundaryProvider :: BoundaryProbe -> Provider IO
boundaryProvider probe =
    Provider
        { withAcquired = const stop
        , queryUTxOs = const stop
        , queryUTxOByTxIn = const stop
        , queryProtocolParams = stop
        , queryLedgerSnapshot = stop
        , queryStakeRewards = const stop
        , queryRewardAccounts = const stop
        , queryVoteDelegatees = const stop
        , queryTreasury = stop
        , queryGovernanceState = stop
        , evaluateTx = const stop
        , posixMsToSlot = const stop
        , posixMsCeilSlot = const stop
        , queryUpperBoundSlot = const stop
        }
  where
    stop :: IO a
    stop = markBoundary probe >> throwIO ReachedBuilderBoundary

{- | A stand-in 'TransactionRuntime' whose every operation marks the builder
boundary and stops. Any of the five is a genuine "the builder was handed the
acquired values" signal; which one fires first is an implementation detail of
'publishScripts' this property deliberately does not pin.
-}
boundaryRuntime :: BoundaryProbe -> TransactionRuntime IO
boundaryRuntime probe =
    TransactionRuntime
        { trQueryProtocolParams = stop
        , trEvaluate = const stop
        , trSign = const stop
        , trSubmit = const stop
        , trObserve = const stop
        }
  where
    stop :: IO a
    stop = markBoundary probe >> throwIO ReachedBuilderBoundary

{- | The positive reading, shared by all eight entrypoints: the phase reached
its builder boundary, having performed EXACTLY one local store transaction,
and performed none afterwards.

@reachedBoundary@ being 'Just' is the non-degeneracy proof: every acquisition
step in every one of these phases fails closed before the boundary, so a
placeholder-shaped fixture -- the exact defect being repaired -- cannot
produce it.
-}
expectCompletePhase :: BoundaryProbe -> Either SomeException () -> IO ()
expectCompletePhase probe outcome = do
    atBoundary <- readIORef (probeAtBoundary probe)
    total <- readIORef (probeAcquisitions probe)
    case atBoundary of
        Nothing ->
            expectationFailure
                ( "the entrypoint never reached its builder boundary, so its read set did not \
                  \complete; outcome was "
                    <> show outcome
                )
        Just observed -> do
            -- exactly one local transaction for the whole build phase
            observed `shouldBe` 1
            -- and no acquisition after the boundary
            total `shouldBe` observed

{- | The negative control, shared by all eight: with one required row
withheld, the phase must NOT reach its builder boundary. This is what makes
'expectCompletePhase' a check that has been seen to fail, rather than a
green that happens to be true.
-}
expectIncompletePhase :: BoundaryProbe -> Either SomeException () -> IO ()
expectIncompletePhase probe outcome = do
    atBoundary <- readIORef (probeAtBoundary probe)
    case atBoundary of
        Nothing -> pure ()
        Just observed ->
            expectationFailure
                ( "the entrypoint reached its builder boundary at acquisition "
                    <> show observed
                    <> " despite a required row being withheld, so reaching the boundary does not \
                       \depend on the complete read set; outcome was "
                    <> show outcome
                )

{- | #263 (CORRECTION-001, REL-263-LOCATOR-AGREEMENT): the wrong-locator
control shared by all three board write verbs.

'boardReferenceOutputProgram' does two things, and only one of them is
observed by the positive readings above: it resolves the frozen board policy
to a live reference output, AND it requires that output's own @TxIn@ to equal
the transaction id and index the manifest's 'endpointBoardReference' records.
The second half is defence in depth against a stale or substituted manifest,
and nothing else in this suite would notice its removal -- a resolvable
reference row would satisfy every other assertion here.

So this control seeds the EXACT recovered deployed script -- the same bytes,
through the same production derivation, as the positive readings -- at a
transaction the manifest does not name, and requires three things:

  * the builder boundary was NOT reached;
  * exactly ONE acquisition ran, so the phase genuinely opened its local scope
    and got as far as resolving the reference (a manifest rejected at count 0
    would otherwise report the same absent boundary and prove nothing);
  * the failure names the locator disagreement specifically, not merely "some
    failure" -- an unresolvable hash produces a DIFFERENT message and would not
    satisfy this.

Delete the tx-id\/index equality from 'boardReferenceOutputProgram' and all
three examples go red: the row resolves, the phase reaches its boundary, and
both the boundary and the message assertions fail.
-}
expectLocatorDisagreement ::
    BoundaryProbe -> Either SomeException () -> IO ()
expectLocatorDisagreement probe outcome = do
    atBoundary <- readIORef (probeAtBoundary probe)
    total <- readIORef (probeAcquisitions probe)
    atBoundary `shouldBe` Nothing
    total `shouldBe` 1
    case outcome of
        Left err
            | locatorFailure `T.isInfixOf` T.pack (show err) -> pure ()
        _ ->
            expectationFailure
                ( "expected the phase to fail closed inside \
                  \boardReferenceOutputProgram naming the manifest locator \
                  \disagreement, got "
                    <> show outcome
                )
  where
    locatorFailure =
        "board reference output does not match the manifest's recorded locator"

{- | A board manifest carrying the SAME 'frozenEndpointBoardPolicyId'\/
'frozenEndpointBoardAddress' every real manifest must (every board plan
builder checks the manifest's own board identity against these frozen
constants BEFORE the acquisition step is ever reached -- an arbitrary
identity fails closed there, at count 0, before proving anything), and a
well-formed reference locator.

\#263: that locator is now ANSWERED. 'entrypointBoardReferenceSeed' seeds the
recovered deployed script at exactly @sampleTxIn 0x63@ index 0, so
'boardReferenceOutputProgram' -- every board verb's first acquisition step --
both resolves the frozen policy and agrees with this recorded locator. The
manifest itself is unchanged and is still accepted only because
@consumerErrors@ validates its identity and its locator's shape.
-}
entrypointBoardManifest :: EndpointBoardManifest
entrypointBoardManifest =
    EndpointBoardManifest
        { endpointBoardManifestSchemaVersion = "cardano-keri/m1-endpoint-board-manifest/v1"
        , endpointBoardManifestNetwork = NetworkInfo{networkName = "preprod", networkMagic = 1}
        , endpointBoardManifestSource = SourceInfo{sourceRepository = "unused", sourceCommit = T.replicate 40 "0"}
        , endpointBoardManifestBlueprint = BlueprintInfo{blueprintDigestSha256 = T.replicate 64 "0"}
        , endpointBoardManifestInfo =
            EndpointBoardInfo
                { endpointBoardPolicyId = frozenEndpointBoardPolicyId
                , endpointBoardAddress = frozenEndpointBoardAddress
                , endpointBoardProgramBytes = 1
                , endpointBoardReference =
                    Reference{referenceTxId = sampleTxIdHex 0x63, referenceIndex = 0}
                }
        , endpointBoardManifestPublishedAt = "2026-01-01T00:00:00Z"
        }

{- | A well-formed, payment-key-credentialled (never script-credentialled)
testnet address -- 'BoardTx.mkBoardPostPlan' requires "board ownership"
(a Cardano payment verification key) BEFORE this property's acquisition
step is ever reached (board-post's plan is built before the local scope
opens, unlike update\/retire's), so 'entrypointCheckpointAddressText' (a
script address) or an arbitrary non-Bech32 placeholder both fail closed
at count 0, before proving anything.
-}
entrypointFundingLedgerAddress :: Addr
entrypointFundingLedgerAddress =
    Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull
  where
    keyHash = fromJust (hashFromBytes (BS.replicate 28 0x53))

entrypointFundingAddressText :: Text
entrypointFundingAddressText =
    Bech32.encodeLenient
        addrTestHrp
        (Bech32.dataPartFromBytes (serialiseAddr entrypointFundingLedgerAddress))

{- | The SAME address as stored-row bytes. 'fundingOutputsTx' re-derives each
returned row's address from its own ledger @TxOut@ and rejects any that does
not equal the requested text, so the seeded row, the requested selector, and
the manifest's funding address must all be this one value.
-}
entrypointFundingIndexerAddress :: Indexer.Address
entrypointFundingIndexerAddress =
    Indexer.Address (serialiseAddr entrypointFundingLedgerAddress)

{- | A live output at an EXACT ledger address. 'payerOutput' cannot serve
here: it derives a key-hash address from 28 raw indexer bytes, while a real
funding row is stored under a 29-byte serialised address.
-}
outputAtLedgerAddress :: Addr -> Integer -> Indexer.TxOut
outputAtLedgerAddress addr lovelace =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    txOut :: TxOut ConwayEra
    txOut = mkBasicTxOut addr (MaryValue (Coin lovelace) (MultiAsset mempty))

{- | The funding rows every submitting verb's acquisition must resolve.

TWO rows, not one, and both are genuinely required: the publish path's
@selectFundingPair@ reserves a SEPARATE collateral input, so a single row
fails closed with @PublishFundingSelectionFailed MissingCollateral@ before
any transaction-runtime operation -- which is exactly what makes
'entrypointFundingSeedWithout' a one-row negative control rather than an
all-or-nothing one.
-}
entrypointFundingSeedWithout :: Maybe Int -> [UtxoOp]
entrypointFundingSeedWithout withheld =
    [ UtxoCreate
        (sampleTxIn marker)
        entrypointFundingIndexerAddress
        (outputAtLedgerAddress entrypointFundingLedgerAddress 100_000_000)
    | (index, marker) <- zip [0 :: Int ..] [0x62, 0x66]
    , Just index /= withheld
    ]

-- | The complete funding read set.
entrypointFundingSeed :: [UtxoOp]
entrypointFundingSeed = entrypointFundingSeedWithout Nothing

entrypointBoardTransactionSettings :: FilePath -> BoardTransactionSettings
entrypointBoardTransactionSettings manifestPath =
    BoardTransactionSettings
        { boardTransactionNetwork = "preprod"
        , boardTransactionNetworkMagic = 1
        , boardTransactionPayer = "unused-payer"
        , boardTransactionNodeSocket = "unused-node-socket"
        , boardTransactionFundingAddress = entrypointFundingAddressText
        , boardTransactionChangeAddress = Nothing
        , boardTransactionManifest = manifestPath
        , boardTransactionStorePath = "unused-store-path"
        , boardTransactionTimeoutSeconds = 30
        }

{- | A blueprint JSON with exactly the one validator
'Cardano.KERI.Deployment.Script.deriveBoardV0Script' requires
(@endpoint_board.endpoint_board.mint@). Unlike the five-validator
'Cardano.KERI.Deployment.Script.deriveV1Scripts' path (which APPLIES
parameters through 'PlutusLedgerApi.V3.uncheckedDeserialiseUPLC', needing
genuinely valid compiled UPLC), 'deriveBoardV0Script' only extracts and
hashes the raw bytes -- an arbitrary even-length hex string decodes fine.
-}
entrypointBoardBlueprintJson :: BSL.ByteString
entrypointBoardBlueprintJson =
    encode $
        object
            [ "validators"
                .= [ object
                        [ "title" .= ("endpoint_board.endpoint_board.mint" :: Text)
                        , "hash" .= ("00" :: Text)
                        , "compiledCode" .= ("deadbeef" :: Text)
                        ]
                   ]
            ]

-- ---------------------------------------------------------------------------
-- The complete read sets: the real board artifact, the authenticated board
-- catalog and the checkpoint manifest.
--
-- Every value below exists so that ONE production entrypoint's acquisition
-- can run to completion against real fixtures. Nothing here weakens a
-- production check: the board script is the real compiled artifact and the
-- catalog rows carry genuinely signed witness endpoint events.

{- | #263 (DAT-263-BOARD-BINDING): the recovered deployed board artifact's own
path, from its OWN required binding. Never @KERI_CHECKPOINT_BLUEPRINT@: that
blueprint is the current source build, whose endpoint-board validator hashes
to @398a358a…@ rather than the deployed @54494f8a…@ and could not seed these
reference rows. Fails closed on an unset or empty binding rather than falling
back to it -- the substitution this ticket exists to make impossible.
-}
entrypointBoardBlueprintPath :: IO FilePath
entrypointBoardBlueprintPath = do
    value <- lookupEnv "KERI_BOARD_BLUEPRINT"
    case value of
        Just path | not (null path) -> pure path
        _ ->
            fail
                "KERI_BOARD_BLUEPRINT is unset or empty; the board \
                \post/update/retire read-set proofs cannot run"

{- | #263: the exact deployed board program as a ledger 'Script', obtained
through the REAL production loader and derivation
('Cardano.KERI.Deployment.Script.loadBlueprint' then 'deriveBoardV0Script'),
never a hand-assembled fixture. Its hash is therefore whatever those functions
produce from the checked-in bytes; if that is not
'frozenEndpointBoardPolicyId', the seeded row does not answer the verbs'
reference lookup and every positive reading below fails closed rather than
quietly passing.
-}
entrypointRecoveredBoardScript :: IO (Script ConwayEra)
entrypointRecoveredBoardScript = do
    path <- entrypointBoardBlueprintPath
    blueprint <- loadBlueprint path >>= either fail pure
    artifact <- either fail pure (deriveBoardV0Script blueprint)
    pure (mkCageScript (artifactProgram artifact))

{- | The recovered board reference output, seeded at an arbitrary marker.

Its address is deliberately an ordinary key-hash address rather than the board
address: 'localReferenceScriptsTx' scans every live row with no address
scoping, and keeping the reference row off both the funding address and the
board catalog address is what stops it from perturbing the OTHER two families
in these verbs' read sets.
-}
entrypointBoardReferenceSeedAt :: Word8 -> IO [UtxoOp]
entrypointBoardReferenceSeedAt marker = do
    script <- entrypointRecoveredBoardScript
    pure [referenceCreateAt (sampleTxIn marker) script addrA]

{- | The reference row at exactly the locator 'entrypointBoardManifest'
records (@sampleTxIn 0x63@, index 0), so 'boardReferenceOutputProgram' 's
locator check agrees.
-}
entrypointBoardReferenceSeed :: IO [UtxoOp]
entrypointBoardReferenceSeed = entrypointBoardReferenceSeedAt 0x63

{- | CORRECTION-001: the SAME recovered script at a transaction id the
manifest's locator does not name. Marker @0x6A@ collides with no other seeded
row in this suite. Paired with 'expectLocatorDisagreement'.
-}
entrypointBoardReferenceSeedAtWrongLocator :: IO [UtxoOp]
entrypointBoardReferenceSeedAtWrongLocator = entrypointBoardReferenceSeedAt 0x6A

{- | The qb64 witness identifier the FIRST seeded catalog row carries, taken
from that row's own parsed record rather than pinned beside it:
'validateEndpointEvent' requires the endpoint event's @eid@ to equal the
marker asset's witness key, so this is by construction the identifier
@BoardTx.selectBoardEntry@ must match when board retire is asked to retire
that row.
-}
entrypointFirstWitnessIdentifier :: [EndpointRecord] -> IO Text
entrypointFirstWitnessIdentifier records =
    case records of
        record : _ -> pure (endpointAid record)
        [] -> fail "LocalWritePathSpec: no witness OOBI fixture was parsed"

{- | Run one production entrypoint against a fresh probe and a complete (or
deliberately incomplete) seeded read set, and hand the caller both the probe
and the entrypoint's own outcome. Every one of the nineteen examples above is
this shape, so a verb's positive case and its negative control differ in
exactly one thing: which rows were seeded.
-}
withBoundaryProbe ::
    [UtxoOp] ->
    (forall cf op. BoundaryProbe -> RunTransaction IO cf Cols op -> IO ()) ->
    (BoundaryProbe -> Either SomeException () -> IO ()) ->
    IO ()
withBoundaryProbe seed entrypoint expectation =
    withInMemoryIndexerRunner $ \handle runner -> do
        applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) seed
        probe <- newBoundaryProbe
        outcome <-
            try (entrypoint probe runner) :: IO (Either SomeException ())
        expectation probe outcome

-- ---------------------------------------------------------------------------
-- The eight production entrypoints, each driven through the boundary
-- harness, and each verb's complete seeded read set.
--
-- Every runner below calls the REAL exported production entrypoint with the
-- real settings a real invocation would carry; only the two brackets (local
-- scope, live node) are the harness's, and both are real 'LocalOpener'/
-- 'LiveOpener' values, never re-implementations of the entrypoint's body.

entrypointBoardDeploy ::
    BoundaryProbe ->
    RunTransaction IO cf Cols op ->
    IO ()
entrypointBoardDeploy probe runner =
    withSystemTempDirectory "ckeri-board-deploy-entrypoint" $ \dir -> do
        let blueprintPath = dir </> "blueprint.json"
            sourceRepo = dir </> "source-repo"
        createDirectoryIfMissing True (sourceRepo </> "onchain")
        BSL.writeFile blueprintPath entrypointBoardBlueprintJson
        runBoardDeployWith
            (boundaryLocalOpener probe runner)
            (publishBoundaryLiveOpener probe entrypointFundingLedgerAddress)
            ( entrypointDeploySettings
                blueprintPath
                sourceRepo
                (dir </> "board-manifest.json")
            )

-- | The settings of the board publish verb.
entrypointDeploySettings :: FilePath -> FilePath -> FilePath -> DeploySettings
entrypointDeploySettings blueprintPath sourceRepo outPath =
    DeploySettings
        { deployNetwork = "preprod"
        , deployNetworkMagic = 1
        , deployBlueprint = blueprintPath
        , deployNodeSocket = "unused-node-socket"
        , deployFundingAddress = entrypointFundingAddressText
        , deploySigningKeyFile = "unused-signing-key"
        , deploySourceRepo = sourceRepo
        , deploySourceRepositoryUrl = "unused-repo-url"
        , deploySourceCommit = Just (T.replicate 40 "a")
        , deployOut = outPath
        , deployReferenceLovelace = 5_000_000
        , deployStorePath = "unused-store-path"
        , deployTimeoutSeconds = 30
        }

entrypointBoardPost ::
    FilePath ->
    BoundaryProbe ->
    RunTransaction IO cf Cols op ->
    IO ()
entrypointBoardPost endpointRecordPath probe runner =
    withSystemTempDirectory "ckeri-board-post-entrypoint" $ \dir -> do
        let manifestPath = dir </> "board-manifest.json"
        writeEndpointBoardManifestAtomic manifestPath entrypointBoardManifest
        runBoardPostWith
            (boundaryLocalOpener probe runner)
            (boundaryLiveOpener probe)
            BoardPostSettings
                { boardPostEndpointRecord = endpointRecordPath
                , boardPostDepositLovelace = 2_000_000
                , boardPostTransaction = entrypointBoardTransactionSettings manifestPath
                }

entrypointBoardUpdate ::
    FilePath ->
    BoundaryProbe ->
    RunTransaction IO cf Cols op ->
    IO ()
entrypointBoardUpdate endpointRecordPath probe runner =
    withSystemTempDirectory "ckeri-board-update-entrypoint" $ \dir -> do
        let manifestPath = dir </> "board-manifest.json"
        writeEndpointBoardManifestAtomic manifestPath entrypointBoardManifest
        runBoardUpdateWith
            (boundaryLocalOpener probe runner)
            (boundaryLiveOpener probe)
            BoardUpdateSettings
                { boardUpdateEndpointRecord = endpointRecordPath
                , boardUpdateOutReference = Nothing
                , boardUpdateTransaction = entrypointBoardTransactionSettings manifestPath
                }

entrypointBoardRetire ::
    Text ->
    BoundaryProbe ->
    RunTransaction IO cf Cols op ->
    IO ()
entrypointBoardRetire witness probe runner =
    withSystemTempDirectory "ckeri-board-retire-entrypoint" $ \dir -> do
        let manifestPath = dir </> "board-manifest.json"
        writeEndpointBoardManifestAtomic manifestPath entrypointBoardManifest
        runBoardRetireWith
            (boundaryLocalOpener probe runner)
            (boundaryLiveOpener probe)
            BoardRetireSettings
                { boardRetireWitness = witness
                , boardRetireOutReference = Nothing
                , boardRetireTo = entrypointFundingAddressText
                , boardRetireTransaction = entrypointBoardTransactionSettings manifestPath
                }

-- ---------------------------------------------------------------------------
-- Helpers -- per-spec copies of Cardano.KERI.Indexer.ChainQuerySpec's proven
-- shapes, plus new reference-script/asset output builders for this spec.
