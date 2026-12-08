{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Indexer.LocalWritePath.Fixtures
Description : The outputs, addresses and datums the local write-path specs build
-}
module Cardano.KERI.Indexer.LocalWritePath.Fixtures (
    LocalCapabilities (..),
    redCapabilities,
    inlineDatumOf,
    entrypointBoardAddressBytes,
    entrypointBoardIndexerAddress,
    testQueryHandle,
    countingRunner,
    payerCreate,
    parityCreate,
    parityTxIn,
    parityAddr,
    perturbedParityOutput,
    parityExpectedUtxo,
    parityReferenceScript,
    parityReferenceHash,
    parityReferenceTxIn,
    parityReferenceAddr,
    parityExpectedReference,
    exactOutputIndex,
    exactOutputTxIdHex,
    exactOutputLedgerTxIn,
    exactOutputStoredTxOut,
    exactOutputRow,
    perturbedExactOutputRow,
    datumHashOutputRow,
    bareScope,
    boardOnlyScope,
    OutputFacts (..),
    outputFacts,
    acquiredFacts,
    WritePathRunner (..),
    writePathRunner,
    parityExpectedReferenceWithDatum,
    perturbedReferenceFixtureDatum,
    perturbedParityReferenceScript,
    perturbedParityReferenceHash,
    parityCheckpointDatum,
    parityCheckpointAid,
    parityCheckpointLocator,
    parityCheckpointTxIn,
    parityCheckpointOutput,
    parityPendingOutput,
    perturbedParityCheckpointDatum,
    parityExpectedCheckpoint,
    schemaMalformedCheckpointOutput,
    flattenAcquisition,
    MalformedFamily (..),
    malformedFamilies,
    referenceCreateAt,
    referenceCreateAtWithoutDatum,
    referenceOutput,
    referenceFixtureDatum,
    referenceOutputAddressText,
    assetCreateAt,
    assetNameHexA,
    policyHexA,
    scriptA,
    hashA,
    scriptB,
    hashB,
    hashC,
    malformedTxOut,
    sampleTxIdHex,
    addrA,
    addrB,
    addrText,
    addrTestHrp,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (V2), KeyStateView (..), convictedOf, liveOfKeyState)
import Cardano.KERI.AID.Checkpoint.Message (deriveAidAssetName)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (Unweighted, Weighted), Weight (Weight))
import Cardano.KERI.ChainQuery.LedgerOutput (chainAssetUtxoToLedgerOutput)
import Cardano.KERI.ChainQuery.Program (
    ChainQuery,
    boardCatalog,
    boardCatalogWithOutputs,
    currentCheckpoint,
    liveCheckpoints,
    outputAt,
    payerUtxos,
    referenceScripts,
 )
import Cardano.KERI.ChainQuery.Settlement (SettlementObserver (..))
import Cardano.KERI.ChainQuery.Types (
    ActiveCheckpoint (..),
    BoardEntry (..),
    BoardLocator (..),
    ChainAsset (..),
    ChainAssetUtxo (..),
    ChainQueryError (..),
    ChainReference (..),
    ChainReferenceScript (..),
    CheckpointLocator (..),
    OutputLocator (..),
    QuerySnapshot (..),
 )
import Cardano.KERI.Deployment.EndpointBoardManifest (frozenEndpointBoardAddress, frozenEndpointBoardPolicyId)
import Cardano.KERI.Deployment.Script (computeScriptHash, mkCageScript, scriptHashText)
import Cardano.KERI.Indexer.ChainQuery (LocalQueryScope (..), localSettlementObserver, localTransactionSettled, runLocalQuery)
import Cardano.KERI.Indexer.Query.Tx (QueryHandle (..))
import Cardano.KERI.TestSupport.Indexer (sampleTxIn)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), binaryDataToData, dataToBinaryData)
import Cardano.Ledger.Api.Tx.Body (referenceScriptTxOutL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (Script, TxOut, eraProtVerLow, fromStrictMaybeL)
import Cardano.Ledger.Credential (Credential (KeyHashObj, ScriptHashObj), StakeReference (StakeRefNull))
import Cardano.Ledger.Hashes (KeyHash (..), ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.N2C.Reconnect (UpstreamStatus (UpstreamConnected))
import Cardano.Node.Client.UTxOIndexer.Columns (Cols)
import Cardano.Node.Client.UTxOIndexer.Follower (Readiness (..))
import Cardano.Node.Client.UTxOIndexer.Indexer (UtxoOp (..))
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Codec.Binary.Bech32 qualified as Bech32
import Control.Concurrent.STM (STM)
import Data.Aeson (Value, object, (.=))
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Function ((&))
import Data.Functor (void)
import Data.Functor.Identity (Identity (..), runIdentity)
import Data.IORef (IORef, atomicModifyIORef')
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Time.Calendar (fromGregorian)
import Data.Time.Clock (UTCTime (..))
import Data.Word (Word8)
import Database.KV.Transaction (RunTransaction (..))
import Lens.Micro ((.~), (^.))
import PlutusCore.Data qualified as PLC
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))

{- | Every local write-path capability T240-S1-03 owns, as one test-local
adapter. Both RED ('redCapabilities') and the eventual GREEN construction
share this exact shape; only field BODIES differ.
-}
data LocalCapabilities cf op = LocalCapabilities
    { capAtomicQuery ::
        forall a.
        LocalQueryScope cf op ->
        ChainQuery (Either ChainQueryError a) ->
        IO (Either ChainQueryError (QuerySnapshot a))
    {- ^ RQ-240-03\/04: one program, one store transaction, one watermark.

    A-262-02: the program argument now states its own failure channel,
    because the runner that accepted any @'ChainQuery' a@ is deleted. Every
    program this field is ever handed already had that shape -- each is
    built from a validating smart constructor -- so nothing was lifted and
    no property lost coverage; the change is that the type now says so.
    -}
    , capReferenceScripts ::
        LocalQueryScope cf op -> [Text] -> IO (Either ChainQueryError [ChainReference])
    -- ^ RQ-240-05\/DATA-INV-240-01: derived reference resolution.
    , capSettlementObserver :: LocalQueryScope cf op -> SettlementObserver IO
    -- ^ RQ-240-06: follower-backed asset settlement probe.
    , capTransactionSettled :: LocalQueryScope cf op -> TxId -> IO Bool
    -- ^ RQ-240-06: follower-backed exact-transaction settlement probe.
    , capOutputAt ::
        LocalQueryScope cf op -> Text -> Int -> IO (Either ChainQueryError ChainAssetUtxo)
    {- ^ \#262 RQ-262-01: one live output by exact @(txid,index)@ identity, as
    the provider-neutral spendable shape, resolved through the algebra and
    the local interpreter.

    The arguments are the locator's own two PIECES rather than a locator
    value, and the result is the EXISTING neutral output type, so this
    field's type is identical before and after implementation: RED closes it
    with a stand-in, GREEN eta-expands it onto the real operation, and no
    property body below changes between the two. That is the same
    type-stable adapter discipline N-008 fixed for \#240's four fields.
    -}
    , capBoardCatalogWithOutputs ::
        LocalQueryScope cf op ->
        Text ->
        Text ->
        IO (Either ChainQueryError [(BoardEntry, ChainAssetUtxo)])
    {- ^ \#262 RQ-262-02: every authenticated board entry paired with the
    complete neutral output from its own row, all-or-nothing. Arguments are
    the board locator's policy id and address pieces, for the same
    type-stability reason as 'capOutputAt'.
    -}
    }

{- | GREEN (T240-S1-06/07): every field is now the real exported
"Cardano.KERI.Indexer.ChainQuery" function, eta-expanded -- the property
bodies and fixtures below are byte-for-byte unchanged from RED, exactly the
"same adapter constructed solely by eta-expanding the real exported local
functions" N-008 specified. 'redCapabilities' keeps its RED name in this
committed history for continuity with the frozen RED-COMMIT and the
'it'\/'describe' text (still worded "RED against ..." to name the invariant
each property proves, not this adapter's current state); its own three
"closed test-local stand-in" field bodies from before implementation are
gone.

\#262 GREEN: 'capOutputAt' and 'capBoardCatalogWithOutputs' are now the real
operations, run through the real local interpreter -- their RED stand-ins
are gone and no property body changed, exactly as their type-stable shape
was designed to allow.

'capReferenceScripts' changed route in the same commit. \#240 bracketed the
raw @localReferenceScriptsTx@ reader directly, because write composition
called that reader directly; \#262 withdrew it, so this capability now goes
through the 'Cardano.KERI.ChainQuery.Program.referenceScripts' OPERATION,
which is the route production takes. Every reference-derivation property
above therefore now proves the algebra route rather than a reader that no
longer has a production caller -- and it proves it against the same
fixtures, so a regression in either the reader or its wiring is still
caught.

A-262-02: 'capAtomicQuery' moved to 'runLocalQuery' in the same commit that
deleted the generic local runner. That is not a mechanical substitution --
it is what keeps this adapter pointed at the route production uses, which is
the only reason the \#240 atomicity properties below still mean anything.
Its program argument now states its own failure channel, so
'snapshotValue' hands back the resolved value directly and each property
reads one 'Either' instead of two.
-}
redCapabilities :: LocalCapabilities cf op
redCapabilities =
    LocalCapabilities
        { capAtomicQuery = runLocalQuery
        , capReferenceScripts = \scope hashes ->
            fmap snapshotValue <$> runLocalQuery scope (referenceScripts hashes)
        , capSettlementObserver = localSettlementObserver
        , capTransactionSettled = localTransactionSettled
        , capOutputAt = \scope txIdHex index ->
            runWritePathQuery
                writePathRunner
                scope
                (outputAt (OutputLocator{outputLocatorTxId = txIdHex, outputLocatorIndex = index}))
        , capBoardCatalogWithOutputs = \scope policyId address ->
            runWritePathQuery
                writePathRunner
                scope
                ( boardCatalogWithOutputs
                    BoardLocator{boardLocatorPolicyId = policyId, boardLocatorAddress = address}
                )
        }

{- | The checkpoint-register script of the entrypoint manifests. Real script bytes, so the manifest
entry, the checkpoint policy, and the seeded reference output all derive from
ONE source rather than three independently-pinned constants that can drift
apart while every individual assertion still passes.
-}
entrypointCheckpointScriptBytes :: SBS.ShortByteString
entrypointCheckpointScriptBytes = SBS.toShort "s240-entrypoint-checkpoint-register"

entrypointCheckpointPolicy :: PolicyID
entrypointCheckpointPolicy = PolicyID (computeScriptHash entrypointCheckpointScriptBytes)

entrypointCheckpointLedgerAddress :: Addr
entrypointCheckpointLedgerAddress =
    let PolicyID policyScriptHash = entrypointCheckpointPolicy
     in Addr Testnet (ScriptHashObj policyScriptHash) StakeRefNull

entrypointCheckpointAddress :: Indexer.Address
entrypointCheckpointAddress = Indexer.Address (serialiseAddr entrypointCheckpointLedgerAddress)

-- | One inline datum, shared by every fixture below that seeds one.
inlineDatumOf :: PLC.Data -> Datum ConwayEra
inlineDatumOf plutus = Datum (dataToBinaryData (Data plutus))

{- | The frozen board address as the indexer stores it, decoded from
'frozenEndpointBoardAddress' by the SAME Bech32 route
'Cardano.KERI.Indexer.Config.decodeAddress' uses. Deriving the seeded row's
address bytes this way (rather than rebuilding an 'Addr' from the policy
hash and re-serialising it) is what guarantees the seeded row lies at
exactly the address the board verbs' own scope scans.
-}
entrypointBoardAddressBytes :: ByteString
entrypointBoardAddressBytes =
    case Bech32.decodeLenient frozenEndpointBoardAddress of
        Right (_hrp, dataPart)
            | Just bytes <- Bech32.dataPartToBytes dataPart -> bytes
        _ ->
            error "LocalWritePathSpec: frozenEndpointBoardAddress is not Bech32"

entrypointBoardIndexerAddress :: Indexer.Address
entrypointBoardIndexerAddress = Indexer.Address entrypointBoardAddressBytes

testQueryHandle :: RunTransaction IO cf Cols op -> QueryHandle cf op
testQueryHandle runner =
    QueryHandle
        { qhRunner = runner
        , qhCheckpointAddress = addrA
        , qhCheckpointPolicy = unusedCheckpointPolicy
        , qhBoardAddress = addrA
        , qhReadiness = unusedReadiness
        }

unusedCheckpointPolicy :: PolicyID
unusedCheckpointPolicy =
    PolicyID $
        ScriptHash $
            case hashFromBytes (BS.replicate 28 0x41) of
                Just h -> h
                Nothing -> error "LocalWritePathSpec: invalid checkpoint policy id width"

unusedReadiness :: STM Readiness
unusedReadiness =
    pure
        Readiness
            { rProcessedSlot = Nothing
            , rTipSlot = Nothing
            , rUpstream = UpstreamConnected
            , rUpdatedAt = UTCTime (fromGregorian 2026 1 1) 0
            }

countingRunner :: IORef Int -> RunTransaction IO cf Cols op -> RunTransaction IO cf Cols op
countingRunner counter runner =
    RunTransaction
        { runTransaction = \tx -> do
            atomicModifyIORef' counter (\n -> (n + 1, ()))
            runTransaction runner tx
        }

payerCreate :: Indexer.TxIn -> Indexer.Address -> UtxoOp
payerCreate txIn addr = UtxoCreate txIn addr (payerOutput addr)

payerOutput :: Indexer.Address -> Indexer.TxOut
payerOutput (Indexer.Address bytes) =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    keyHash = fromJust (hashFromBytes bytes)
    txOut :: TxOut ConwayEra
    txOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            (MaryValue (Coin 5_000_000) (MultiAsset mempty))

{- | A-013 finding 3 (INV-240-PARITY) fixture: the SAME payer output the
frozen-base worktree's proof-only 'koiosInterpreter' capture serves (as
Koios JSON, over a real Warp loopback server) -- same tx identity, address,
lovelace, and one native asset. 'parityExpectedUtxo' is the exact
'ChainAssetUtxo' the real, unmodified base interpreter decoded from it.
-}
parityCreate :: Indexer.TxIn -> Indexer.Address -> UtxoOp
parityCreate txIn addr = UtxoCreate txIn addr (parityOutput addr)

parityOutput :: Indexer.Address -> Indexer.TxOut
parityOutput (Indexer.Address bytes) =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    keyHash = fromJust (hashFromBytes bytes)
    txOut :: TxOut ConwayEra
    txOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            ( MaryValue
                (Coin 5_000_000)
                (MultiAsset (Map.singleton parityAssetPolicy (Map.singleton parityAssetName 1)))
            )

parityTxIn :: Indexer.TxIn
parityTxIn = Indexer.TxIn (BS.replicate 32 0x66) 0

parityAddr :: Indexer.Address
parityAddr = Indexer.Address (BS.replicate 28 0x77)

parityAssetPolicy :: PolicyID
parityAssetPolicy =
    PolicyID $
        ScriptHash $
            case hashFromBytes (BS.replicate 28 0x88) of
                Just h -> h
                Nothing -> error "LocalWritePathSpec: invalid parity asset policy id width"

parityAssetName :: AssetName
parityAssetName = AssetName (SBS.toShort (BS.pack [0x11, 0x22]))

{- | The permanent falsifier's negative fixture: 'parityOutput' with a
DIFFERENT lovelace value (one side's acquired value perturbed) -- the
decoded 'ChainAssetUtxo' must no longer equal 'parityExpectedUtxo'.
-}
perturbedParityOutput :: Indexer.Address -> Indexer.TxOut
perturbedParityOutput (Indexer.Address bytes) =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    keyHash = fromJust (hashFromBytes bytes)
    txOut :: TxOut ConwayEra
    txOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            ( MaryValue
                (Coin 4_999_999)
                (MultiAsset (Map.singleton parityAssetPolicy (Map.singleton parityAssetName 1)))
            )

{- | The exact value produced by running the REAL, unmodified frozen-base
(@5bf84982f837c0f5bdd16fd244ae31b31224d147@) 'Cardano.KERI.ChainQuery.Koios.koiosInterpreter'
against a real Warp loopback server serving 'parityCreate''s fixture as
Koios JSON -- captured once via a proof-only executable in a detached
worktree (never committed; N-071/evidence/a013-finding3), reproduced here
verbatim as this property's frozen comparison target. A change to either
side's acquisition/decode logic that stops producing this exact value is
exactly the drift INV-240-PARITY exists to catch.
-}
parityExpectedUtxo :: ChainAssetUtxo
parityExpectedUtxo =
    ChainAssetUtxo
        { chainAssetTxId = T.replicate 64 "6"
        , chainAssetIndex = 0
        , chainAssetAddress = "addr_test1vpmhwamhwamhwamhwamhwamhwamhwamhwamhwamhwamhwacunv2nq"
        , chainAssetLovelace = 5_000_000
        , chainAssetList =
            [ ChainAsset
                { chainAssetPolicy = T.replicate 56 "8"
                , chainAssetName = "1122"
                , chainAssetQuantity = 1
                }
            ]
        , chainAssetInlineDatum = Nothing
        , chainAssetReferenceScript = Nothing
        }

{- | A-015\/N-073 continuation: the SAME reference-script output the
frozen-base worktree's proof-only 'koiosInterpreter' capture served over
its real two-endpoint chain (@\/reference_script_utxos@ then
@\/utxo_info@) as Koios JSON -- same script identity, tx identity,
address, and lovelace. 'parityExpectedReference' is the exact
'ChainReference' the real, unmodified base interpreter decoded from it
(matches @evidence\/a013-finding3\/reference-scripts-capture-output.log@'s
@Happy@ mode verbatim).
-}
parityReferenceScriptBytes :: SBS.ShortByteString
parityReferenceScriptBytes = SBS.toShort "s240-a015-refscript"

parityReferenceScript :: Script ConwayEra
parityReferenceScript = mkCageScript parityReferenceScriptBytes

parityReferenceHash :: Text
parityReferenceHash = scriptHashText (computeScriptHash parityReferenceScriptBytes)

parityReferenceTxIn :: Indexer.TxIn
parityReferenceTxIn = Indexer.TxIn (BS.replicate 32 0x55) 0

parityReferenceAddr :: Indexer.Address
parityReferenceAddr = Indexer.Address (BS.replicate 28 0x99)

parityExpectedReference :: ChainReference
parityExpectedReference =
    ChainReference
        { chainReferenceScriptHash = "2411a1b88f1c639d7eedead150ee18d3701ddbb5aef3691cd579c588"
        , chainReferenceOutput =
            ChainAssetUtxo
                { chainAssetTxId = T.replicate 64 "5"
                , chainAssetIndex = 0
                , chainAssetAddress = "addr_test1vzvenxvenxvenxvenxvenxvenxvenxvenxvenxvenxvenxgkl7z82"
                , chainAssetLovelace = 100_000_000
                , chainAssetList = []
                , chainAssetInlineDatum = Nothing
                , chainAssetReferenceScript =
                    Just
                        ChainReferenceScript
                            { chainReferenceScriptHashField = "2411a1b88f1c639d7eedead150ee18d3701ddbb5aef3691cd579c588"
                            , chainReferenceScriptType = "PlutusV3"
                            , chainReferenceScriptBytes = "733234302d613031352d726566736372697074"
                            }
                }
        }

-- ---------------------------------------------------------------------------
-- #262 S262-1: the two acquisition families the free algebra was missing, and
-- the routing/disposition boundaries that keep them the only way in.
--
-- Every property below observes the LOCAL route end to end (seeded store row
-- in, provider-neutral value out) through 'capOutputAt'/
-- 'capBoardCatalogWithOutputs'. What it deliberately does NOT observe is the
-- eager rejection of an invalid locator BEFORE an interpreter is invoked:
-- that is a provider-neutral, interpreter-independent claim, and the only
-- instrument that can actually see it is a logging interpreter, which lives
-- in "Cardano.KERI.ChainQuery.ProgramSpec". Asserting it here against a real
-- store would prove only that an invalid locator finds no row -- which is
-- true of a lazily-validating implementation too, and is exactly the shape of
-- green that cannot fail.

{- | The exact identity every exact-output fixture below is stored at. The
index is deliberately NOT zero: an implementation that matched on the
transaction id alone, or that dropped the index, would still pass at index 0
and is caught here.
-}
exactOutputIndex :: Int
exactOutputIndex = 3

exactOutputTxIn :: Indexer.TxIn
exactOutputTxIn = Indexer.TxIn (BS.replicate 32 0xAB) (fromIntegral exactOutputIndex)

{- | Deliberately a transaction id containing hex LETTERS. The malformed-
locator table below upper-cases this value, and an all-digit id would
upper-case to itself: the case row would assert nothing while reporting a
pass. Observed for real -- the first version of this fixture used @0x91@ and
the upper-case row was silently degenerate. 'malformedExactLocators' now
carries a fixture control that fails if that ever comes back.
-}
exactOutputTxIdHex :: Text
exactOutputTxIdHex = sampleTxIdHex 0xAB

exactOutputLedgerTxIn :: TxIn
exactOutputLedgerTxIn =
    TxIn
        (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xAB)))))
        (TxIx (fromIntegral exactOutputIndex))

{- | A nested inline datum with a byte string, a negative integer, a list and
a map inside it -- so a reconstruction that flattened, truncated, or dropped
nesting is caught, not only one that dropped the datum outright.
-}
exactOutputDatum :: PLC.Data
exactOutputDatum =
    PLC.Constr
        0
        [ PLC.B (BS.replicate 4 0xAB)
        , PLC.I (-7)
        , PLC.List [PLC.I 1, PLC.B BS.empty]
        , PLC.Map [(PLC.I 2, PLC.B (BS.replicate 2 0xCD))]
        ]

{- | The exact ledger output this fixture puts on chain: a script address, a
native asset beside the lovelace, and the nested inline datum above. This
value -- not a re-decode of the bytes, and not a pinned literal transcribed
beside it -- is what every parity assertion below compares against, so the
comparison is against the output that was stored rather than against another
copy of the code under test.
-}
exactOutputStoredTxOut :: TxOut ConwayEra
exactOutputStoredTxOut =
    mkBasicTxOut
        entrypointCheckpointLedgerAddress
        ( MaryValue
            (Coin 5_000_000)
            ( MultiAsset $
                Map.singleton
                    entrypointCheckpointPolicy
                    (Map.singleton (AssetName (SBS.toShort (BS.replicate 8 0x5A))) 1)
            )
        )
        & datumTxOutL .~ inlineDatumOf exactOutputDatum

exactOutputRow :: UtxoOp
exactOutputRow =
    UtxoCreate
        exactOutputTxIn
        entrypointCheckpointAddress
        (Indexer.TxOut (serialize' (eraProtVerLow @ConwayEra) exactOutputStoredTxOut))

{- | The same output with ONE datum leaf changed two levels down and nothing
else touched. Both sides are acquired, so the control is genuinely able to
fail: a route that discards inline datums answers the identical value for
both stored rows and every assertion in the falsifier goes red at once.
-}
perturbedExactOutputDatum :: PLC.Data
perturbedExactOutputDatum =
    PLC.Constr
        0
        [ PLC.B (BS.replicate 4 0xAB)
        , PLC.I (-7)
        , PLC.List [PLC.I 1, PLC.B BS.empty]
        , PLC.Map [(PLC.I 2, PLC.B (BS.replicate 2 0xCE))]
        ]

perturbedExactOutputRow :: UtxoOp
perturbedExactOutputRow =
    UtxoCreate
        exactOutputTxIn
        entrypointCheckpointAddress
        ( Indexer.TxOut $
            serialize' (eraProtVerLow @ConwayEra) $
                exactOutputStoredTxOut & datumTxOutL .~ inlineDatumOf perturbedExactOutputDatum
        )

{- | The same output carrying a datum HASH instead of an inline datum. The
provider-neutral spendable shape has no field that can carry it, so a route
that answered this row at all would hand a builder an output whose datum had
silently become absent -- a wrong transaction, not a wrong read. The
operation must fail closed instead, and this is the named mutant for
REL-262-NEUTRAL-OUTPUT-LOSSLESS.
-}
datumHashOutputRow :: UtxoOp
datumHashOutputRow =
    UtxoCreate
        exactOutputTxIn
        entrypointCheckpointAddress
        ( Indexer.TxOut $
            serialize' (eraProtVerLow @ConwayEra) $
                exactOutputStoredTxOut
                    & datumTxOutL
                        .~ DatumHash
                            (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x44))))
        )

{- | A local scope carrying NEITHER a checkpoint nor a board identity. The
exact-output operation is identified wholly by its own locator, so it must
resolve against a scope that configures no address at all -- and a scope-
scoped implementation would fail every example below.
-}
bareScope :: RunTransaction IO cf Cols op -> LocalQueryScope cf op
bareScope runner =
    LocalQueryScope
        { localScopeRunner = runner
        , localScopeCheckpointIdentity = Nothing
        , localScopeBoardIdentity = Nothing
        }

-- | A local scope configured with the frozen board address, and nothing else.
boardOnlyScope :: RunTransaction IO cf Cols op -> LocalQueryScope cf op
boardOnlyScope runner =
    LocalQueryScope
        { localScopeRunner = runner
        , localScopeCheckpointIdentity = Nothing
        , localScopeBoardIdentity = Just entrypointBoardIndexerAddress
        }

{- | Everything a Conway transaction output carries, and therefore everything
a builder can consume from one: 'Cardano.Ledger.Babbage.TxBody.BabbageTxOut'
has exactly these four fields. Projecting them explicitly (rather than
comparing whole 'TxOut' values) states what "the same output" means and keeps
the comparison independent of memoised-CBOR representation, while still being
complete by the era's own shape.
-}
data OutputFacts = OutputFacts
    { factsAddress :: Addr
    , factsValue :: MaryValue
    , factsInlineDatum :: Maybe PLC.Data
    , factsReferenceScript :: Maybe (Script ConwayEra)
    }
    deriving stock (Show, Eq)

outputFacts :: TxOut ConwayEra -> OutputFacts
outputFacts txOut =
    OutputFacts
        { factsAddress = txOut ^. addrTxOutL
        , factsValue = txOut ^. valueTxOutL
        , factsInlineDatum = case txOut ^. datumTxOutL of
            Datum binaryDatum ->
                let Data plutus = binaryDataToData binaryDatum in Just plutus
            NoDatum -> Nothing
            DatumHash _ -> Nothing
        , factsReferenceScript = txOut ^. (referenceScriptTxOutL . fromStrictMaybeL)
        }

{- | Reconstruct a builder input from an acquired neutral output exactly the
way production does, through the shared pure conversion, and report the
result as facts. A lossy acquisition cannot be hidden behind this: the
conversion is the same one every migrated write verb calls.
-}
acquiredFacts :: ChainAssetUtxo -> Either ChainQueryError (TxIn, OutputFacts)
acquiredFacts utxo = do
    (txIn, txOut) <- chainAssetUtxoToLedgerOutput utxo
    pure (txIn, outputFacts txOut)

{- | The write path's own snapshot runner, behind one named field, so this
property is aimed at whatever production actually calls. The shipped
source-boundary property separately forbids write composition from naming
any other runner, which is what keeps this binding honest rather than
merely intended.
-}
newtype WritePathRunner = WritePathRunner
    { runWritePathQuery ::
        forall cf op a.
        LocalQueryScope cf op ->
        ChainQuery (Either ChainQueryError a) ->
        IO (Either ChainQueryError a)
    }

writePathRunner :: WritePathRunner
writePathRunner = WritePathRunner{runWritePathQuery = repairedWritePathQuery}

{- | The repaired write-path route: exactly what
@Cardano.KERI.Deployment.CLI.acquire@ calls, with only the final
@fail . show@ replaced by returning the error so a property can inspect it.
-}
repairedWritePathQuery ::
    LocalQueryScope cf op ->
    ChainQuery (Either ChainQueryError a) ->
    IO (Either ChainQueryError a)
repairedWritePathQuery scope program =
    fmap snapshotValue <$> runLocalQuery scope program

{- | A-018 finding 1 (DATA-INV-240-01 + the reference half of
INV-240-PARITY): the SAME captured reference output, now carrying an inline
datum. Its expected @chainAssetInlineDatum@ below is pinned as an
INDEPENDENT literal in the detailed JSON schema, never as
@plutusDataJson referenceFixtureDatum@ -- deriving both sides from one
expression is exactly how a comparison passes unconditionally in the case it
exists to catch.

The schema this literal is written in is not guesswork: it is the one
"Cardano.KERI.ChainQuery.PlutusJson" documents as "the detailed JSON shape
Koios's @inline_datum@ and this package's own manifests share", which the
frozen base provider reads verbatim out of @inline_datum.value@
('parseExtendedChainAssetUtxo') and which
'Cardano.KERI.ChainQuery.LedgerOutput.attachDatum' feeds back through
'plutusDataFromJson' when it rebuilds a builder input. The
'referenceDatumRoundTripsToTheSeededValue' property below closes the same
class over generated data through that real conversion, so this literal
pins the shape while the property pins the behaviour.
-}
parityExpectedReferenceDatum :: Value
parityExpectedReferenceDatum =
    object
        [ "constructor" .= (1 :: Integer)
        , "fields"
            .= [ object ["bytes" .= ("733234302d7265666572656e63652d646174756d" :: Text)]
               , object ["int" .= (-9 :: Integer)]
               , object
                    [ "list"
                        .= [ object ["int" .= (0 :: Integer)]
                           , object ["bytes" .= ("0102" :: Text)]
                           , object ["constructor" .= (0 :: Integer), "fields" .= ([] :: [Value])]
                           ]
                    ]
               , object
                    [ "map"
                        .= [ object
                                [ "k" .= object ["bytes" .= ("6b" :: Text)]
                                , "v" .= object ["list" .= [object ["int" .= (7 :: Integer)]]]
                                ]
                           ]
                    ]
               ]
        ]

{- | 'parityExpectedReference' with the datum dimension filled in -- the
comparison target for the datum-bearing row.
-}
parityExpectedReferenceWithDatum :: ChainReference
parityExpectedReferenceWithDatum =
    parityExpectedReference
        { chainReferenceOutput =
            (chainReferenceOutput parityExpectedReference)
                { chainAssetInlineDatum = Just parityExpectedReferenceDatum
                }
        }

{- | The MANDATORY one-sided datum perturbation (A-018 finding 1): the same
script, tx identity, address and lovelace, differing ONLY in the inline
datum. Before the repair this fixture was indistinguishable from
'referenceFixtureDatum' -- both decoded to 'Nothing' -- so this example is
the one that proves the datum dimension is now observed at all.
-}
perturbedReferenceFixtureDatum :: PLC.Data
perturbedReferenceFixtureDatum =
    PLC.Constr
        1
        [ PLC.B "s240-reference-datum"
        , PLC.I (-9)
        , PLC.List [PLC.I 0, PLC.B "\x01\x02", PLC.Constr 0 []]
        , -- the single perturbed leaf: 7 becomes 8, nested two levels deep
          PLC.Map [(PLC.B "k", PLC.List [PLC.I 8])]
        ]

{- | The permanent falsifier's negative fixture: DIFFERENT reference-script
bytes -- the family-specific field this continuation adds over
'payerUtxos'. The script hash is cryptographically bound to its bytes
(@hashScript@), so a real, honest bytes perturbation on the local side
necessarily changes the resolved hash too (the local path cannot
misreport hash independent of content the way an untrusted JSON payload
technically could) -- this falsifier therefore requests the PERTURBED
script's own (different) hash and asserts the result still fails to equal
the frozen value, catching either field, both real and both meaningful.
-}
perturbedParityReferenceScriptBytes :: SBS.ShortByteString
perturbedParityReferenceScriptBytes = SBS.toShort "s240-a015-refscript-PERTURBED"

perturbedParityReferenceScript :: Script ConwayEra
perturbedParityReferenceScript = mkCageScript perturbedParityReferenceScriptBytes

perturbedParityReferenceHash :: Text
perturbedParityReferenceHash = scriptHashText (computeScriptHash perturbedParityReferenceScriptBytes)

{- | A-015\/N-075 continuation (the dangerous one, INV-240-PARITY):
'currentCheckpoint' acquisition parity. The datum uses a __'Weighted'__
threshold, not 'Unweighted' -- the only shape exercising the 3-level
nested @Constr\/List\/Constr\/[I,I]@ structure where a JSON-detailed-Data
(provider) versus CBOR-native-Data (local) divergence would plausibly
hide (an 'Unweighted' threshold is a single flat @Constr 0 [I m]@ and
would pass even if the two 'Data' codecs disagreed about nested
@Constr@\/@List@ handling entirely).

Fixture reuses 'testQueryHandle''s own checkpoint identity
('unusedCheckpointPolicy', 'addrA') so 'capAtomicQuery' via
'queryHandleLocalScope' finds it without a bespoke scope. Carries exactly
ONE asset (its own checkpoint NFT) -- every real checkpoint output in
this system does; this is not merely convenient, it deliberately avoids a
provider-order-vs-local-key-sorted-order ordering question that does not
arise in genuine checkpoint data. If any later slice makes a checkpoint
output carry more than one asset, THAT comparison would need to answer
an ordering question this one does not (a note for whoever cuts that
slice, per A-016).
-}
parityCheckpointDatum :: KeyStateView
parityCheckpointDatum =
    KeyStateView
        { cdCesrAid = BS.replicate 32 0x71
        , cdCurKeys = [BS.replicate 32 0x11, BS.replicate 32 0x12]
        , cdCurThreshold = Weighted [[Weight 1 2, Weight 1 2]]
        , cdNextKeys = [BS.replicate 32 0x22]
        , cdNextThreshold = Unweighted 1
        , cdWitnesses = []
        , cdToad = 0
        , cdSeq = 0
        , cdNativeSn = 0
        }

{- | 'qb64Aid' of 'parityCheckpointDatum''s own @cdCesrAid@
(@BS.replicate 32 0x71@) -- both 'activeCheckpointAid' (requested,
echoed unchanged on both sides) and the datum's own recorded AID must
decode to this same identity for the acquisition to resolve at all.
-}
parityCheckpointAid :: Text
parityCheckpointAid = "EHFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFx"

parityCheckpointLocator :: CheckpointLocator
parityCheckpointLocator =
    CheckpointLocator
        { checkpointLocatorPolicyId = "41414141414141414141414141414141414141414141414141414141"
        , checkpointLocatorAddress = addrText addrA
        }

parityCheckpointTxIn :: Indexer.TxIn
parityCheckpointTxIn = Indexer.TxIn (BS.replicate 32 0x44) 0

{- | One live checkpoint output at 'addrA' carrying @datum@'s inline
Plutus datum and exactly the one checkpoint NFT under
'unusedCheckpointPolicy', named for @datum@'s own AID.
-}
parityCheckpointOutput :: KeyStateView -> Indexer.TxOut
parityCheckpointOutput datum =
    parityCheckpointOutputWith datum (V2 (liveOfKeyState "" 0 datum))

-- | The same output carrying another checkpoint datum for the same token.
parityCheckpointOutputWith :: KeyStateView -> CheckpointDatum -> Indexer.TxOut
parityCheckpointOutputWith datum body =
    Indexer.TxOut $
        serialize'
            (eraProtVerLow @ConwayEra)
            (baseTxOut & datumTxOutL .~ inlineDatum (plutusData body))
  where
    Indexer.Address addrABytes = addrA
    keyHash = fromJust (hashFromBytes addrABytes)
    assetName = AssetName (SBS.toShort (deriveAidAssetName (cdCesrAid datum)))
    baseTxOut :: TxOut ConwayEra
    baseTxOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            ( MaryValue
                (Coin 5_000_000)
                (MultiAsset (Map.singleton unusedCheckpointPolicy (Map.singleton assetName 1)))
            )
    inlineDatum :: PLC.Data -> Datum ConwayEra
    inlineDatum plutus = Datum (dataToBinaryData (Data plutus))
    plutusData :: (ToData a) => a -> PLC.Data
    plutusData value =
        let BuiltinData plutus = toBuiltinData value
         in plutus

{- | The permanent falsifier's negative fixture: 'parityCheckpointDatum'
with ONE 'Weight' numerator changed to another legal, canonically-reduced
weight (@1\/2 -> 1\/3@, still satisfies @canonicalWeight@: den > 0,
0 <= num <= den, gcd num den == 1) -- a well-formed-but-different value
inside the exact nested path identified above, never a decode rejection.
-}

-- | The output the conviction of the parity checkpoint leaves at its address.
parityPendingOutput :: Indexer.TxOut
parityPendingOutput =
    parityCheckpointOutputWith
        parityCheckpointDatum
        (V2 (fromJust (convictedOf (liveOfKeyState "" 0 parityCheckpointDatum))))

perturbedParityCheckpointDatum :: KeyStateView
perturbedParityCheckpointDatum =
    parityCheckpointDatum{cdCurThreshold = Weighted [[Weight 1 3, Weight 1 2]]}

{- | The exact value produced by running the REAL, unmodified frozen-base
(@5bf84982f837c0f5bdd16fd244ae31b31224d147@) 'Cardano.KERI.ChainQuery.Koios.koiosInterpreter'
against a real Warp loopback server serving 'parityCheckpointOutput'
'parityCheckpointDatum' as Koios @\/asset_utxos@ JSON (inline datum
rendered by the real, shared @plutusDataJson@ codec, never hand-written)
-- captured once via a proof-only executable in a detached worktree
(never committed; N-075\/evidence\/a013-finding3), reproduced here
verbatim as this property's frozen comparison target.

Two request-echo fields, not independently derived on either side:
'activeCheckpointAid' is the REQUESTED @aid@ text, and
'activeCheckpointAssetName' is the REQUESTED-derived asset-name hex
(@checkpointAssetName aid@ on the base side; independently RE-derived
from the stored output and cross-checked on the local side -- both equal
the same value for a well-formed fixture, but by a different route,
confirmed by direct source reading, not assumed).

One field is a genuine, confirmed asymmetry, not a coincidence:
'activeCheckpointAddress' is the PROVIDER's own reported row address on
the base side (checked equal to the locator, per
'resolveActiveCheckpointOne'), but on the LOCAL side it is
@renderIndexerAddress addr@ -- the QUERY SCOPE's own configured address,
never read off the stored @ledgerTxOut@ at all (confirmed by direct
source reading of 'decodeActiveCheckpoint'). The local side therefore
structurally relies on @scanAddressTx@ returning only rows at its
requested address; recorded under the advisory INV-240-SWEEP row per
A-016, not treated as a blocker.
-}
parityExpectedCheckpoint :: ActiveCheckpoint
parityExpectedCheckpoint =
    ActiveCheckpoint
        { activeCheckpointAid = "EHFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFx"
        , activeCheckpointAssetName = "50100c04b8b91223e65ecb9b4af5dae97ca65576fa7970dae91adc759711c230"
        , activeCheckpointTxId = T.replicate 64 "4"
        , activeCheckpointIndex = 0
        , activeCheckpointAddress = "addr_test15xs6rgdp5xs6rgdp5xs6rgdp5xs6rgdp5xs6rgdp5xs6zp6kz48"
        , activeCheckpointLovelace = 5_000_000
        , activeCheckpointAssets =
            [ ChainAsset
                { chainAssetPolicy = "41414141414141414141414141414141414141414141414141414141"
                , chainAssetName = "50100c04b8b91223e65ecb9b4af5dae97ca65576fa7970dae91adc759711c230"
                , chainAssetQuantity = 1
                }
            ]
        , activeCheckpointDatum = parityCheckpointDatum
        , activeCheckpointFacts = liveOfKeyState "" 0 parityCheckpointDatum
        }

{- | A checkpoint output that is well-formed at every level EXCEPT its
inline datum's schema: valid ledger 'TxOut' CBOR, at 'addrA', carrying the
one checkpoint NFT under 'unusedCheckpointPolicy', but whose inline datum
is @Constr 1 []@ -- valid 'PLC.Data', not the frozen V1 checkpoint schema.

This is the EXACT malformed shape the frozen base's own capture used
(@{"constructor":1,"fields":[]}@, see
@evidence\/a013-finding3\/A013AcquisitionCapture-currentCheckpoint.hs@'s
@malformedDatumJson@), so the two sides are compared on the same malformed
class rather than on two different ones. It is deliberately distinct from
'malformedTxOut', which is not a decodable ledger 'TxOut' at all: the two
fail at DIFFERENT decode steps, and a repair that closes only one of them
leaves the other open.
-}
schemaMalformedCheckpointOutput :: Indexer.TxOut
schemaMalformedCheckpointOutput =
    Indexer.TxOut $
        serialize'
            (eraProtVerLow @ConwayEra)
            (baseTxOut & datumTxOutL .~ Datum (dataToBinaryData (Data (PLC.Constr 1 []))))
  where
    Indexer.Address addrABytes = addrA
    keyHash = fromJust (hashFromBytes addrABytes)
    assetName = AssetName (SBS.toShort (deriveAidAssetName (cdCesrAid parityCheckpointDatum)))
    baseTxOut :: TxOut ConwayEra
    baseTxOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            ( MaryValue
                (Coin 5_000_000)
                (MultiAsset (Map.singleton unusedCheckpointPolicy (Map.singleton assetName 1)))
            )

{- | The board locator matching 'testQueryHandle''s own board identity
('addrA') and the frozen board policy every real manifest carries, so the
@boardCatalog@ family is genuinely reachable in this harness rather than
failing at 'boardLocatorOk' before any store read.
-}
parityBoardLocator :: BoardLocator
parityBoardLocator =
    BoardLocator
        { boardLocatorPolicyId = frozenEndpointBoardPolicyId
        , boardLocatorAddress = addrText addrA
        }

{- | Collapse an acquisition to "did this fail, and with which named error".

A-262-02: this used to unwrap TWO 'Either' layers, because the runner of the
day appended its own operation to the program and so reported an
interpreter-level failure outside the program's own result. The result-aware
runner flattens both layers itself -- a failure never carries a watermark it
never fetched -- so there is one layer to inspect and the family matrix
below cannot pass by looking at the wrong one.
-}
flattenAcquisition ::
    Either ChainQueryError (QuerySnapshot a) ->
    Either ChainQueryError ()
flattenAcquisition outcome = do
    _snapshot <- outcome
    pure ()

{- | One acquisition family, one malformed class, one required fail-closed
answer (INV-240-PARITY, A-017 ruling 4a).

The matrix is the module-wide property the ruling asked for rather than a
pair of point fixes: every family whose acquisition DECODES a stored output
appears here, in every malformed class that family can meet. Adding a sixth
decoding family without adding its row leaves a visibly incomplete table,
which is the point -- the fail-open shape must be hard to write by accident.

@storeWatermark@ is deliberately absent and this is its answer: it reads the
follower's own slot\/hash point and decodes no stored output, so it has no
malformed class to fail closed on. Every other family in
"Cardano.KERI.ChainQuery.Program" is covered.

Three families ('payerUtxos', 'referenceScripts', 'boardCatalog') already
fail closed by using 'traverse'; two ('currentCheckpoint',
'liveCheckpoints') used a @Right record <- [...]@ list-comprehension filter,
which silently drops an undecodable row and reports absence. Those two are
what this matrix turns red before the repair.
-}
data MalformedFamily = MalformedFamily
    { malformedFamilyName :: String
    , malformedFamilySeed :: [UtxoOp]
    , malformedFamilyAcquire ::
        forall cf op. LocalQueryScope cf op -> IO (Either ChainQueryError ())
    }

malformedFamilies :: [MalformedFamily]
malformedFamilies =
    [ MalformedFamily
        { malformedFamilyName =
            "currentCheckpoint fails closed on a schema-malformed inline datum"
        , malformedFamilySeed =
            [UtxoCreate parityCheckpointTxIn addrA schemaMalformedCheckpointOutput]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery
                    redCapabilities
                    scope
                    (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
        }
    , MalformedFamily
        { malformedFamilyName =
            "currentCheckpoint fails closed on an undecodable stored TxOut"
        , malformedFamilySeed = [UtxoCreate parityCheckpointTxIn addrA malformedTxOut]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery
                    redCapabilities
                    scope
                    (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
        }
    , MalformedFamily
        { malformedFamilyName =
            "liveCheckpoints fails closed on a schema-malformed inline datum"
        , malformedFamilySeed =
            [UtxoCreate parityCheckpointTxIn addrA schemaMalformedCheckpointOutput]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery redCapabilities scope (liveCheckpoints parityCheckpointLocator)
        }
    , MalformedFamily
        { malformedFamilyName =
            "liveCheckpoints fails closed on an undecodable stored TxOut"
        , malformedFamilySeed = [UtxoCreate parityCheckpointTxIn addrA malformedTxOut]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery redCapabilities scope (liveCheckpoints parityCheckpointLocator)
        }
    , MalformedFamily
        { malformedFamilyName =
            "payerUtxos fails closed on an undecodable stored TxOut"
        , malformedFamilySeed = [UtxoCreate (sampleTxIn 0x26) addrA malformedTxOut]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery redCapabilities scope (payerUtxos [addrText addrA])
        }
    , MalformedFamily
        { malformedFamilyName =
            "boardCatalog fails closed on an undecodable stored TxOut"
        , malformedFamilySeed = [UtxoCreate (sampleTxIn 0x27) addrA malformedTxOut]
        , malformedFamilyAcquire = \scope ->
            flattenAcquisition
                <$> capAtomicQuery redCapabilities scope (boardCatalog parityBoardLocator)
        }
    , MalformedFamily
        { malformedFamilyName =
            "referenceScripts fails closed on an undecodable stored TxOut it was not asked about"
        , malformedFamilySeed =
            [ referenceCreateAt (sampleTxIn 0x20) scriptA addrA
            , UtxoCreate (sampleTxIn 0x28) addrB malformedTxOut
            ]
        , malformedFamilyAcquire = \scope ->
            void <$> capReferenceScripts redCapabilities scope [hashA]
        }
    ]

{- | One live output at @addr@ carrying @script@ as its reference script AND
the shared non-degenerate inline datum.

A-018 finding 1: every reference fixture used to be datum-free, and the
production decoder hard-coded @chainAssetInlineDatum = Nothing@, so the two
sides agreed vacuously in exactly the dimension the decoder discarded. The
default is now datum-BEARING, so the whole reference family -- ordering,
absence, duplicates, hash mismatch, malformed rows, mixed requests, and
every entrypoint's manifest reference seed -- carries a datum that a lossy
decoder would drop.
-}
referenceCreateAt :: Indexer.TxIn -> Script ConwayEra -> Indexer.Address -> UtxoOp
referenceCreateAt txIn script addr =
    UtxoCreate txIn addr (referenceOutput script (Just referenceFixtureDatum) addr)

{- | The datum-FREE shape, kept for the frozen-base parity row that was
captured against a datum-free output ('parityExpectedReference'). Changing
that row's fixture would invalidate a capture this seat cannot re-run.
-}
referenceCreateAtWithoutDatum ::
    Indexer.TxIn -> Script ConwayEra -> Indexer.Address -> UtxoOp
referenceCreateAtWithoutDatum txIn script addr =
    UtxoCreate txIn addr (referenceOutput script Nothing addr)

referenceOutput ::
    Script ConwayEra -> Maybe PLC.Data -> Indexer.Address -> Indexer.TxOut
referenceOutput script datum (Indexer.Address bytes) =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    keyHash = fromJust (hashFromBytes bytes)
    plain :: TxOut ConwayEra
    plain =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            (MaryValue (Coin 100_000_000) (MultiAsset mempty))
    withScript :: TxOut ConwayEra
    withScript =
        runIdentity $
            (referenceScriptTxOutL . fromStrictMaybeL) (\_ -> Identity (Just script)) plain
    txOut :: TxOut ConwayEra
    txOut =
        case datum of
            Nothing -> withScript
            Just plutus -> withScript & datumTxOutL .~ inlineDatumOf plutus

{- | The shared reference-fixture datum: a nested value exercising every
'PLC.Data' arm a legal inline datum can carry -- a constructor wrapping
bytes, an integer, a list, and a map whose own key and value are themselves
compound. A single flat @Constr 0 []@ would be preserved by several lossy
decoders that mangle nesting.
-}
referenceFixtureDatum :: PLC.Data
referenceFixtureDatum =
    PLC.Constr
        1
        [ PLC.B "s240-reference-datum"
        , PLC.I (-9)
        , PLC.List [PLC.I 0, PLC.B "\x01\x02", PLC.Constr 0 []]
        , PLC.Map [(PLC.B "k", PLC.List [PLC.I 7])]
        ]

{- | Finding-2 full-output-identity assertions: the exact
'chainAssetAddress' text 'toChainAssetUtxo' reports for a
'referenceOutput'\/'payerOutput'-style fixture -- re-derives the SAME
ledger address ('referenceOutput''s own key-hash-credentialled 'Addr',
never a bare bech32 encoding of the indexer address bytes) and renders it
the identical way (@serialiseAddr@ then bech32), so this is the row's own
recorded address, not a coincidentally-matching guess.
-}
referenceOutputAddressText :: Indexer.Address -> Text
referenceOutputAddressText (Indexer.Address bytes) =
    addrText (Indexer.Address (serialiseAddr (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)))
  where
    keyHash = fromJust (hashFromBytes bytes)

{- | One live output at @addr@ carrying exactly one unit of a fixed
(policy, asset name) native asset -- 'policyHexA'\/'assetNameHexA'.
-}
assetCreateAt :: Indexer.TxIn -> Indexer.Address -> UtxoOp
assetCreateAt txIn addr = UtxoCreate txIn addr (assetOutput addr)

assetOutput :: Indexer.Address -> Indexer.TxOut
assetOutput (Indexer.Address bytes) =
    Indexer.TxOut $ serialize' (eraProtVerLow @ConwayEra) txOut
  where
    keyHash = fromJust (hashFromBytes bytes)
    txOut :: TxOut ConwayEra
    txOut =
        mkBasicTxOut
            (Addr Testnet (KeyHashObj (KeyHash keyHash)) StakeRefNull)
            ( MaryValue
                (Coin 2_000_000)
                (MultiAsset (Map.singleton assetPolicyA (Map.singleton (AssetName (SBS.toShort assetNameA)) 1)))
            )

assetPolicyA :: PolicyID
assetPolicyA = PolicyID (computeScriptHash scriptABytes)

assetNameA :: BS.ByteString
assetNameA = "s240-red-asset"

assetNameHexA :: Text
assetNameHexA = TE.decodeUtf8 (convertToBase Base16 assetNameA)

policyHexA :: Text
policyHexA = hashA

scriptABytes :: SBS.ShortByteString
scriptABytes = SBS.toShort "s240-red-synthetic-script-a"

scriptA :: Script ConwayEra
scriptA = mkCageScript scriptABytes

hashA :: Text
hashA = scriptHashText (computeScriptHash scriptABytes)

{- | Finding-2 (DATA-INV-240-01) reference-edge coverage: a SECOND
distinct live reference, at a distinct hash and address, so a multi-hash
request has genuinely distinct rows to preserve caller-order over --
never a repeat of 'scriptA'\/'hashA'\/'addrA' under another name.
-}
scriptBBytes :: SBS.ShortByteString
scriptBBytes = SBS.toShort "s240-red-synthetic-script-b"

scriptB :: Script ConwayEra
scriptB = mkCageScript scriptBBytes

hashB :: Text
hashB = scriptHashText (computeScriptHash scriptBBytes)

{- | A THIRD hash that is never seeded by any fixture -- the absence\/
mismatch controls' requested hash.
-}
hashC :: Text
hashC = scriptHashText (computeScriptHash (SBS.toShort "s240-red-synthetic-script-c-never-seeded"))

{- | A stored row whose raw bytes are not a decodable ledger 'TxOut' at
all -- 'toChainAssetUtxo' (every reference-resolution row's own first
decode step) must fail on it, regardless of which hash was requested.
-}
malformedTxOut :: Indexer.TxOut
malformedTxOut = Indexer.TxOut "not a valid ledger TxOut CBOR encoding"

{- | The exact hex text 'chainAssetTxId' renders for 'sampleTxIn' 's own
identity byte, independent of any 'Cardano.KERI.Indexer.ChainQuery'
internals -- so the full-output-identity assertion is not circular.
-}
sampleTxIdHex :: Word8 -> Text
sampleTxIdHex byte = TE.decodeUtf8 (convertToBase Base16 (BS.replicate 32 byte))

addrA :: Indexer.Address
addrA = Indexer.Address (BS.replicate 28 0xA1)

addrB :: Indexer.Address
addrB = Indexer.Address (BS.replicate 28 0xB2)

addrText :: Indexer.Address -> Text
addrText (Indexer.Address bytes) =
    Bech32.encodeLenient addrTestHrp (Bech32.dataPartFromBytes bytes)

addrTestHrp :: Bech32.HumanReadablePart
addrTestHrp = either (error . show) id (Bech32.humanReadablePartFromText "addr_test")
