{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE RankNTypes #-}

{- |
Module      : Cardano.KERI.Indexer.LocalWritePathSpec
Description : T240-S1-03/06/07 -- local write-path atomicity, reference derivation, settlement

Proves T240-S1-03's three blocking properties (RQ-240-03\/04\/05\/06) through
one test-local typed adapter, 'LocalCapabilities', rather than importing
"Cardano.KERI.Indexer.ChainQuery" symbols directly into every assertion
(N-007\/N-008): while any of the four capabilities were not yet implemented,
a missing exported symbol would have made this WHOLE suite fail to compile,
silently stopping the base-oracle capture suites in the same combined proof
run from ever executing.

GREEN state (post T240-S1-06\/07): 'redCapabilities' is now every field
eta-expanded straight to the real exported "Cardano.KERI.Indexer.ChainQuery"
function -- 'runLocalQuery', 'localReferenceScriptsTx' (via the small
'IO'-bracketing wrapper 'localReferenceScriptsTxViaHandle'),
'localSettlementObserver', 'localTransactionSettled'. Retained under its
original name for continuity with the frozen RED-COMMIT (@1126a58@) and this
file's own 'it'\/'describe' text, which still names each invariant as "RED
against ..." to describe what the property PROVES, not this adapter's
current state. Every property body and every fixture below is
byte-for-byte identical to the RED bundle: only the four field bodies inside
'redCapabilities' changed, exactly the "same adapter constructed solely by
eta-expanding the real exported local functions" N-008 specified. Before
implementation this suite reported build 8's evidence (5 base-oracle
suites GREEN, this suite's atomicity example GREEN, its other three
examples RED for exactly their named reasons); now every example proves
the real local capability.

Reuses the exact proven in-memory harness and helper shapes from
"Cardano.KERI.Indexer.ChainQuerySpec" ('withInMemoryIndexerRunner',
'countingRunner', 'UtxoCreate'\/'applyAtSlot', 'testQueryHandle') rather than
inventing a new one. The fixtures every copy of which was the same, such as
sampleTxIn, blockHash and the in-memory chain helpers, are shared through
Cardano.KERI.TestSupport.Indexer; the helpers below that differ from other
specs' copies stay here.
-}
module Cardano.KERI.Indexer.LocalWritePathSpec (
    spec,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.ChainQuery.Program (currentCheckpoint, liveCheckpoints, payerUtxos)
import Cardano.KERI.ChainQuery.Settlement (SettlementObserver (..))
import Cardano.KERI.ChainQuery.Types (ChainAssetUtxo (..), ChainQueryError (..), ChainReference (..), QuerySnapshot (..))
import Cardano.KERI.Indexer.ChainQuery (queryHandleLocalScope)
import Cardano.KERI.Indexer.LocalWritePath.AcquisitionSpec
import Cardano.KERI.Indexer.LocalWritePath.BoundarySpec
import Cardano.KERI.Indexer.LocalWritePath.EntrypointSpec
import Cardano.KERI.Indexer.LocalWritePath.Fixtures
import Cardano.KERI.TestSupport.Indexer (blockHash, sampleTxIn)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..))
import Cardano.Node.Client.UTxOIndexer.Indexer (
    IndexerHandle (..),
    UtxoOp (..),
    withInMemoryIndexerRunner,
 )
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Data.ByteString qualified as BS
import Data.Foldable (for_)
import Data.IORef (newIORef, readIORef)
import Data.Maybe (fromJust)
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldNotBe)
import Test.Hspec.QuickCheck (prop)

spec :: Spec
spec = describe "Cardano.KERI.Indexer.ChainQuery local write-path capabilities (#240 S240-1)" $ do
    describe "RQ-240-03/04 -- atomic local runner, one transaction per program" $
        it "capAtomicQuery invokes the transaction runner exactly once for a whole program" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [payerCreate (sampleTxIn 0x10) addrA]
                counter <- newIORef (0 :: Int)
                let scope = queryHandleLocalScope (testQueryHandle (countingRunner counter runner))
                result <- capAtomicQuery redCapabilities scope (payerUtxos [addrText addrA])
                count <- readIORef counter
                count `shouldBe` 1
                case result of
                    Right snapshot -> length (snapshotValue snapshot) `shouldBe` 1
                    Left err -> fail ("expected a resolved payer list, got " <> show err)

    describe "RQ-240-05 -- derived reference resolution (DATA-INV-240-01), RED against the existing local interpreter" $ do
        it "should derive the live reference output instead of reporting UnsupportedOperation" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [referenceCreateAt (sampleTxIn 0x20) scriptA addrA]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashA]
                case result of
                    Right [ref] -> chainReferenceScriptHash ref `shouldBe` hashA
                    Right other -> expectationFailure ("expected exactly one resolved reference, got " <> show (length other))
                    Left err ->
                        expectationFailure
                            ("RED: the local interpreter does not yet derive references from live stored outputs: " <> show err)

        it
            "resolves a multi-hash request in the caller's own (non-sorted) order, with the exact full output identity, not just the hash (DATA-INV-240-01)"
            $ withInMemoryIndexerRunner
            $ \handle runner -> do
                applyAtSlot
                    handle
                    (Indexer.SlotNo 10)
                    (blockHash 0x01)
                    [ referenceCreateAt (sampleTxIn 0x20) scriptA addrA
                    , referenceCreateAt (sampleTxIn 0x22) scriptB addrB
                    ]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashB, hashA]
                case result of
                    Right [refB, refA] -> do
                        -- caller-order preserved (requested [hashB, hashA], not sorted)
                        chainReferenceScriptHash refB `shouldBe` hashB
                        chainReferenceScriptHash refA `shouldBe` hashA
                        -- full output identity, not merely the hash field
                        chainAssetTxId (chainReferenceOutput refB) `shouldBe` sampleTxIdHex 0x22
                        chainAssetIndex (chainReferenceOutput refB) `shouldBe` 0
                        chainAssetAddress (chainReferenceOutput refB) `shouldBe` referenceOutputAddressText addrB
                        chainAssetLovelace (chainReferenceOutput refB) `shouldBe` 100_000_000
                        chainAssetTxId (chainReferenceOutput refA) `shouldBe` sampleTxIdHex 0x20
                        chainAssetIndex (chainReferenceOutput refA) `shouldBe` 0
                        chainAssetAddress (chainReferenceOutput refA) `shouldBe` referenceOutputAddressText addrA
                    Right other -> expectationFailure ("expected exactly the 2 requested references in order, got " <> show (length other))
                    Left err -> expectationFailure ("expected both references to resolve, got " <> show err)

        it "fails closed on a wholly absent hash -- no live output carries any reference script at all (DATA-INV-240-01)" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [payerCreate (sampleTxIn 0x23) addrA]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashA]
                case result of
                    Left (DecodingFailure _) -> pure ()
                    other -> expectationFailure ("expected a named DecodingFailure for the absent hash, got " <> show other)

        it "fails closed on a hash that mismatches every live reference, even when other references exist (DATA-INV-240-01)" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot
                    handle
                    (Indexer.SlotNo 10)
                    (blockHash 0x01)
                    [ referenceCreateAt (sampleTxIn 0x20) scriptA addrA
                    , referenceCreateAt (sampleTxIn 0x22) scriptB addrB
                    ]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashC]
                case result of
                    Left (DecodingFailure _) -> pure ()
                    other -> expectationFailure ("expected a named DecodingFailure for the mismatched hash, got " <> show other)

        it "fails closed on duplicate live reference rows for the same hash, never picks one arbitrarily (DATA-INV-240-01)" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot
                    handle
                    (Indexer.SlotNo 10)
                    (blockHash 0x01)
                    [ referenceCreateAt (sampleTxIn 0x20) scriptA addrA
                    , referenceCreateAt (sampleTxIn 0x24) scriptA addrB
                    ]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashA]
                case result of
                    Left (AmbiguousCurrentState _) -> pure ()
                    other -> expectationFailure ("expected a named AmbiguousCurrentState for the duplicate rows, got " <> show other)

        it
            "fails closed on a malformed stored row even when the requested hash does not involve it -- no row is silently skipped (DATA-INV-240-01)"
            $ withInMemoryIndexerRunner
            $ \handle runner -> do
                applyAtSlot
                    handle
                    (Indexer.SlotNo 10)
                    (blockHash 0x01)
                    [ referenceCreateAt (sampleTxIn 0x20) scriptA addrA
                    , UtxoCreate (sampleTxIn 0x25) addrB malformedTxOut
                    ]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashA]
                case result of
                    Left (DecodingFailure _) -> pure ()
                    other -> expectationFailure ("expected a named DecodingFailure from the malformed row, got " <> show other)

        it "fails closed on a mixed good/bad request -- never a partial list, all-or-nothing (DATA-INV-240-01)" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [referenceCreateAt (sampleTxIn 0x20) scriptA addrA]
                result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [hashA, hashC]
                case result of
                    Left (DecodingFailure _) -> pure ()
                    Right partial ->
                        expectationFailure
                            ("expected the whole mixed request to fail closed, got a partial result of length " <> show (length partial))
                    other -> expectationFailure ("expected a named DecodingFailure, got " <> show other)

    describe
        "A-013 finding 3: candidate local-interpreter acquisition matches the real \
        \frozen-base provider's acquisition, byte for byte (INV-240-PARITY)"
        $ do
            it
                "capAtomicQuery's payerUtxos decode of the shared fixture is byte-identical to the real koiosInterpreter's decode of the same fixture"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [parityCreate parityTxIn parityAddr]
                    result <- capAtomicQuery redCapabilities (queryHandleLocalScope (testQueryHandle runner)) (payerUtxos [addrText parityAddr])
                    case result of
                        Right snapshot -> snapshotValue snapshot `shouldBe` [parityExpectedUtxo]
                        Left err -> expectationFailure ("expected the acquired payer utxo, got " <> show err)

            it
                "rejects a one-side acquired-value perturbation -- a changed local lovelace no longer matches the frozen base-provider value (permanent falsifier)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [UtxoCreate parityTxIn parityAddr (perturbedParityOutput parityAddr)]
                    result <- capAtomicQuery redCapabilities (queryHandleLocalScope (testQueryHandle runner)) (payerUtxos [addrText parityAddr])
                    case result of
                        Right snapshot ->
                            snapshotValue snapshot
                                `shouldNotBe` [parityExpectedUtxo]
                        Left err -> expectationFailure ("expected the perturbed payer utxo to still decode, got " <> show err)

            it
                "capReferenceScripts's decode of the shared reference fixture is byte-identical to the real koiosInterpreter's two-endpoint (/reference_script_utxos then /utxo_info) decode of the same fixture"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [referenceCreateAtWithoutDatum parityReferenceTxIn parityReferenceScript parityReferenceAddr]
                    result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [parityReferenceHash]
                    case result of
                        Right refs -> refs `shouldBe` [parityExpectedReference]
                        Left err -> expectationFailure ("expected the acquired reference, got " <> show err)

            it
                "preserves a datum-bearing reference output's COMPLETE value: the acquired inline datum equals the frozen base-provider result, in the schema both interpreters share (A-018 finding 1, DATA-INV-240-01 + INV-240-PARITY)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [ UtxoCreate
                            parityReferenceTxIn
                            parityReferenceAddr
                            ( referenceOutput
                                parityReferenceScript
                                (Just referenceFixtureDatum)
                                parityReferenceAddr
                            )
                        ]
                    result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [parityReferenceHash]
                    case result of
                        Right refs -> refs `shouldBe` [parityExpectedReferenceWithDatum]
                        Left err -> expectationFailure ("expected the acquired datum-bearing reference, got " <> show err)

            it
                "rejects a one-side acquired-value perturbation -- two outputs differing ONLY in a datum leaf nested two levels deep acquire to different values, and differ in nothing else (MANDATORY falsifier, A-018 finding 1)"
                $ do
                    let acquire datum =
                            withInMemoryIndexerRunner $ \handle runner -> do
                                applyAtSlot
                                    handle
                                    (Indexer.SlotNo 10)
                                    (blockHash 0x01)
                                    [ UtxoCreate
                                        parityReferenceTxIn
                                        parityReferenceAddr
                                        (referenceOutput parityReferenceScript (Just datum) parityReferenceAddr)
                                    ]
                                capReferenceScripts
                                    redCapabilities
                                    (queryHandleLocalScope (testQueryHandle runner))
                                    [parityReferenceHash]
                    honest <- acquire referenceFixtureDatum
                    perturbed <- acquire perturbedReferenceFixtureDatum
                    case (honest, perturbed) of
                        (Right [honestRef], Right [perturbedRef]) -> do
                            -- Both sides are ACQUIRED, so this control is genuinely
                            -- able to fail: a decoder that discards inline datums
                            -- returns the identical value for both stored outputs
                            -- and every assertion below goes red at once. Comparing
                            -- the perturbed acquisition against a pinned literal
                            -- could not do that -- it would differ either way.
                            perturbedRef `shouldNotBe` honestRef
                            chainAssetInlineDatum (chainReferenceOutput perturbedRef)
                                `shouldNotBe` chainAssetInlineDatum (chainReferenceOutput honestRef)
                            -- and the perturbation is confined to the datum
                            chainReferenceScriptHash perturbedRef
                                `shouldBe` chainReferenceScriptHash honestRef
                            chainAssetTxId (chainReferenceOutput perturbedRef)
                                `shouldBe` chainAssetTxId (chainReferenceOutput honestRef)
                            chainAssetAddress (chainReferenceOutput perturbedRef)
                                `shouldBe` chainAssetAddress (chainReferenceOutput honestRef)
                            chainAssetLovelace (chainReferenceOutput perturbedRef)
                                `shouldBe` chainAssetLovelace (chainReferenceOutput honestRef)
                            chainAssetReferenceScript (chainReferenceOutput perturbedRef)
                                `shouldBe` chainAssetReferenceScript (chainReferenceOutput honestRef)
                            -- and only the honest one matches the frozen value
                            honestRef `shouldBe` parityExpectedReferenceWithDatum
                        other ->
                            expectationFailure
                                ("expected exactly one resolved reference on each side, got " <> show other)

            prop
                "for ANY legal Plutus datum, the acquired reference output round-trips back to exactly the seeded datum through the real builder conversion (A-018 finding 1, the whole property class)"
                referenceDatumRoundTripsToTheSeededValue

            it
                "rejects a one-side acquired-value perturbation -- a changed local reference-script BYTES value no longer matches the frozen base-provider value (permanent falsifier, family-specific field)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [referenceCreateAtWithoutDatum parityReferenceTxIn perturbedParityReferenceScript parityReferenceAddr]
                    result <- capReferenceScripts redCapabilities (queryHandleLocalScope (testQueryHandle runner)) [perturbedParityReferenceHash]
                    case result of
                        Right refs -> refs `shouldNotBe` [parityExpectedReference]
                        Left err -> expectationFailure ("expected the perturbed reference to still decode, got " <> show err)

            it
                "capAtomicQuery's currentCheckpoint decode of the shared checkpoint fixture (nested Weighted-threshold datum) is byte-identical to the real koiosInterpreter's inline-datum-JSON decode of the same fixture"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [UtxoCreate parityCheckpointTxIn addrA (parityCheckpointOutput parityCheckpointDatum)]
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    case result of
                        Right snapshot -> case snapshotValue snapshot of
                            Just checkpoint -> checkpoint `shouldBe` parityExpectedCheckpoint
                            Nothing -> expectationFailure "expected the acquired checkpoint, got Nothing"
                        Left err -> expectationFailure ("expected the acquired checkpoint, got " <> show err)

            it
                "rejects a one-side acquired-value perturbation -- a changed local Weight numerator (inside the nested Weighted threshold) no longer matches the frozen base-provider value (permanent falsifier, family-specific field)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [UtxoCreate parityCheckpointTxIn addrA (parityCheckpointOutput perturbedParityCheckpointDatum)]
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    case result of
                        Right snapshot -> case snapshotValue snapshot of
                            Just checkpoint -> checkpoint `shouldNotBe` parityExpectedCheckpoint
                            Nothing -> expectationFailure "expected the perturbed checkpoint to still decode, got Nothing"
                        Left err -> expectationFailure ("expected the perturbed checkpoint to still decode, got " <> show err)

            it "a convicted checkpoint (termination pending) is no current checkpoint on both acquisition paths" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [UtxoCreate parityCheckpointTxIn addrA parityPendingOutput]
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    case result of
                        Right snapshot -> snapshotValue snapshot `shouldBe` Nothing
                        Left err -> expectationFailure ("expected no current checkpoint, got " <> show err)

            it "a convicted checkpoint is not among the live checkpoints on both acquisition paths" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [UtxoCreate parityCheckpointTxIn addrA parityPendingOutput]
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (liveCheckpoints parityCheckpointLocator)
                    case result of
                        Right snapshot -> snapshotValue snapshot `shouldBe` []
                        Left err -> expectationFailure ("expected no live checkpoint, got " <> show err)

            it "fails closed the same way on absence: no live checkpoint output for this AID at all (currentCheckpoint, both acquisition paths report no error)" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) []
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    case result of
                        Right snapshot -> snapshotValue snapshot `shouldBe` Nothing
                        Left err -> expectationFailure ("expected a snapshot, got " <> show err)

            it
                "fails closed the same way on ambiguity: two live checkpoint outputs for the same AID -- byte-identical AmbiguousCurrentState text on both acquisition paths (confirmed by direct comparison, not assumed)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [ UtxoCreate parityCheckpointTxIn addrA (parityCheckpointOutput parityCheckpointDatum)
                        , UtxoCreate (Indexer.TxIn (BS.replicate 32 0x75) 0) addrA (parityCheckpointOutput parityCheckpointDatum)
                        ]
                    -- Unlike absence (a genuine Right Nothing, no short-circuit),
                    -- an interpreter-level AmbiguousCurrentState short-circuits
                    -- the whole free-algebra computation and surfaces at
                    -- capAtomicQuery's own outer Either, never nested inside
                    -- snapshotValue -- confirmed by this example itself, not
                    -- assumed.
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    result `shouldBe` Left (AmbiguousCurrentState "more than one live checkpoint output for this AID")

            it
                "fails closed the same way on a schema-malformed datum: the frozen base answers Left (DecodingFailure \"checkpoint inline datum is not the frozen V1 schema\") for its single malformed row, so the local path must report a DecodingFailure too -- never the Right Nothing its list-comprehension filter used to produce (A-013 finding 3 / NOTE-014 rule 3; the superseded example asserted the divergence instead of rejecting it)"
                $ withInMemoryIndexerRunner
                $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        [UtxoCreate parityCheckpointTxIn addrA schemaMalformedCheckpointOutput]
                    result <-
                        capAtomicQuery
                            redCapabilities
                            (queryHandleLocalScope (testQueryHandle runner))
                            (currentCheckpoint parityCheckpointLocator parityCheckpointAid)
                    case flattenAcquisition result of
                        Left (DecodingFailure _) -> pure ()
                        other ->
                            expectationFailure
                                ( "expected the local path to fail closed with a DecodingFailure, matching the frozen \
                                  \base's MalformedSchema mode, got "
                                    <> show other
                                )

            describe
                "every acquisition family fails closed on malformed storage, in both malformed \
                \classes -- the module-wide property, not two coincidental point fixes (A-017 \
                \ruling 4a/5)"
                $ for_ malformedFamilies
                $ \family ->
                    it (malformedFamilyName family) $
                        withInMemoryIndexerRunner $ \handle runner -> do
                            applyAtSlot
                                handle
                                (Indexer.SlotNo 10)
                                (blockHash 0x01)
                                (malformedFamilySeed family)
                            result <-
                                malformedFamilyAcquire
                                    family
                                    (queryHandleLocalScope (testQueryHandle runner))
                            case result of
                                Left (DecodingFailure _) -> pure ()
                                other ->
                                    expectationFailure
                                        ( "expected this acquisition family to fail closed with a named \
                                          \DecodingFailure on a malformed stored row, got "
                                            <> show other
                                        )

    exactOutputAcquisition

    boardOutputAcquisition

    writeCompositionRouteBoundary

    eagerRejectionOpensNoStoreTransaction

    describe "RQ-240-06 -- follower-backed temporal settlement, RED against the closed test-local stand-in" $ do
        it "capSettlementObserver's probe should reflect a live matching asset output, not a closed empty stand-in" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [assetCreateAt (sampleTxIn 0x40) addrA]
                let observer = capSettlementObserver redCapabilities (queryHandleLocalScope (testQueryHandle runner))
                matches <- probeSettlement observer policyHexA assetNameHexA
                case matches of
                    [_one] -> pure ()
                    other -> expectationFailure ("RED: expected the one live matching asset output, got " <> show (length other))

        it "capTransactionSettled should reflect a live tracked output of the exact tx id, not the closed False stand-in" $
            withInMemoryIndexerRunner $ \handle runner -> do
                applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [payerCreate targetTxIn addrA]
                settled <- capTransactionSettled redCapabilities (queryHandleLocalScope (testQueryHandle runner)) targetTxId
                settled `shouldBe` True

    describe
        "A-017 ruling 4b / A-002 ruling 1: every production write-verb entrypoint \
        \completes its WHOLE local read set in exactly one store transaction, and \
        \reaching that point genuinely depends on the complete read set \
        \(T240-S1-14 audit findings 1 and 2, INV-240-SNAPSHOT). This proves \
        \acquisition COUNT and read-set completeness only; it says nothing \
        \about which reads route through the free algebra"
        $ do
            it
                "runBoardDeployWith's publish phase reaches its builder boundary having acquired exactly once"
                $ withBoundaryProbe
                    entrypointFundingSeed
                    entrypointBoardDeploy
                    expectCompletePhase

            it
                "runBoardDeployWith does NOT reach its builder boundary when one funding row is withheld"
                $ withBoundaryProbe
                    (entrypointFundingSeedWithout (Just 1))
                    entrypointBoardDeploy
                    expectIncompletePhase

            -- #263 (RQ-263-06, T263-S1-05/06/07). #240's three residual
            -- readings are gone. Their obstacle was real and is now removed:
            -- the frozen board policy had no script preimage in this
            -- repository, so no fixture could seed the live reference output
            -- these verbs resolve first. The recovered artifact IS that
            -- preimage, so each verb below now proves the SAME complete
            -- statement as the other five: it reaches its real builder
            -- boundary having performed exactly one local acquisition.
            --
            -- Every board reference row below carries the exact recovered
            -- deployed script, seeded through the production
            -- loader/derivation -- never a hand-built hash and never a
            -- weakened manifest, resolution, or expectation.
            it
                "runBoardPostWith's phase reaches its builder boundary having acquired exactly once"
                $ do
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    reference <- entrypointBoardReferenceSeed
                    withBoundaryProbe
                        (reference <> entrypointFundingSeed)
                        (entrypointBoardPost recordPath)
                        expectCompletePhase

            it
                "runBoardPostWith does NOT reach its builder boundary when the recovered reference row is withheld"
                $ do
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    withBoundaryProbe
                        entrypointFundingSeed
                        (entrypointBoardPost recordPath)
                        expectIncompletePhase

            it
                "runBoardPostWith does NOT reach its builder boundary when the recovered script sits at a transaction the manifest locator does not name"
                $ do
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    reference <- entrypointBoardReferenceSeedAtWrongLocator
                    withBoundaryProbe
                        (reference <> entrypointFundingSeed)
                        (entrypointBoardPost recordPath)
                        expectLocatorDisagreement

            it
                "runBoardUpdateWith's phase reaches its builder boundary having acquired exactly once"
                $ do
                    records <- entrypointWitnessRecords
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    reference <- entrypointBoardReferenceSeed
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout Nothing records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardUpdate recordPath)
                        expectCompletePhase

            it
                "runBoardUpdateWith does NOT reach its builder boundary when the catalog row it must replace is withheld"
                $ do
                    records <- entrypointWitnessRecords
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    reference <- entrypointBoardReferenceSeed
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout (Just 0) records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardUpdate recordPath)
                        expectIncompletePhase

            it
                "runBoardUpdateWith does NOT reach its builder boundary when the recovered script sits at a transaction the manifest locator does not name"
                $ do
                    records <- entrypointWitnessRecords
                    recordPath <-
                        getDataFileName "deployment-test/fixtures/witness-1-oobi.cesr"
                    reference <- entrypointBoardReferenceSeedAtWrongLocator
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout Nothing records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardUpdate recordPath)
                        expectLocatorDisagreement

            it
                "runBoardRetireWith's phase reaches its builder boundary having acquired exactly once"
                $ do
                    records <- entrypointWitnessRecords
                    witness <- entrypointFirstWitnessIdentifier records
                    reference <- entrypointBoardReferenceSeed
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout Nothing records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardRetire witness)
                        expectCompletePhase

            it
                "runBoardRetireWith does NOT reach its builder boundary when the catalog row it must retire is withheld"
                $ do
                    records <- entrypointWitnessRecords
                    witness <- entrypointFirstWitnessIdentifier records
                    reference <- entrypointBoardReferenceSeed
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout (Just 0) records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardRetire witness)
                        expectIncompletePhase

            it
                "runBoardRetireWith does NOT reach its builder boundary when the recovered script sits at a transaction the manifest locator does not name"
                $ do
                    records <- entrypointWitnessRecords
                    witness <- entrypointFirstWitnessIdentifier records
                    reference <- entrypointBoardReferenceSeedAtWrongLocator
                    withBoundaryProbe
                        ( reference
                            <> entrypointBoardCatalogSeedWithout Nothing records
                            <> entrypointFundingSeed
                        )
                        (entrypointBoardRetire witness)
                        expectLocatorDisagreement
  where
    targetTxIn = sampleTxIn 0x30
    targetTxId = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x30))))

-- ---------------------------------------------------------------------------
-- A-013 repair helpers (T240-S1-14 audit finding 1): builds a REAL
-- 'LocalOpener' from a counting in-memory runner and calls the real,
-- unmodified production board entrypoints -- never a re-implementation or a
-- helper the entrypoint merely happens to also call -- so a production
-- regression that stops calling the composed acquisition, calls a raw runner
-- beside it, or invokes it twice changes what these examples observe. The
-- live bracket is stubbed (throws a named sentinel rather than dialing a
-- socket); reaching that sentinel, or a clean failure after the one
-- acquisition, is evidence that the local acquisition ran to completion
-- exactly once (the audited property is acquisition COUNT, not full
-- submission success).
