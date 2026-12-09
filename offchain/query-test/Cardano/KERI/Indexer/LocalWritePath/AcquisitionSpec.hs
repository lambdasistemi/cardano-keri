{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Indexer.LocalWritePath.AcquisitionSpec
Description : Acquisition of exact outputs and board outputs through the local interpreter, and the parity of what is acquired with what is stored
-}
module Cardano.KERI.Indexer.LocalWritePath.AcquisitionSpec (
    entrypointWitnessRecords,
    entrypointBoardCatalogSeedWithout,
    exactOutputAcquisition,
    boardOutputAcquisition,
    referenceDatumRoundTripsToTheSeededValue,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.ChainQuery.LedgerOutput (chainReferenceToLedgerOutput)
import Cardano.KERI.ChainQuery.Types (BoardEntry (..), ChainAssetUtxo (..), ChainQueryError (..))
import Cardano.KERI.Deployment.EndpointBoard (
    EndpointRecord (..),
    parseEndpointRecord,
 )
import Cardano.KERI.Deployment.EndpointBoardManifest (frozenEndpointBoardAddress, frozenEndpointBoardPolicyId)
import Cardano.KERI.Indexer.ChainQuery (queryHandleLocalScope)
import Cardano.KERI.Indexer.LocalWritePath.Fixtures
import Cardano.KERI.TestSupport.Indexer (blockHash, sampleTxIn)
import Cardano.Ledger.Address (Addr (..), decodeAddr)
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), binaryDataToData)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (TxOut, eraProtVerLow)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Node.Client.UTxOIndexer.Indexer (
    IndexerHandle (..),
    UtxoOp (..),
    withInMemoryIndexerRunner,
 )
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (for_)
import Data.Function ((&))
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Lens.Micro ((.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldNotBe)
import Test.QuickCheck (
    Gen,
    Property,
    arbitraryBoundedIntegral,
    arbitrarySizedIntegral,
    chooseInt,
    forAll,
    ioProperty,
    oneof,
    vectorOf,
 )

-- | 'frozenEndpointBoardPolicyId' as its raw 28-byte script hash.
entrypointBoardScriptHash :: ScriptHash
entrypointBoardScriptHash =
    case convertFromBase Base16 (TE.encodeUtf8 frozenEndpointBoardPolicyId) of
        Right bytes
            | Just hash <- hashFromBytes bytes -> ScriptHash hash
        _ ->
            error
                "LocalWritePathSpec: frozenEndpointBoardPolicyId is not a 28-byte hash"

entrypointBoardPolicy :: PolicyID
entrypointBoardPolicy = PolicyID entrypointBoardScriptHash

entrypointBoardLedgerAddress :: Addr
entrypointBoardLedgerAddress =
    case decodeAddr entrypointBoardAddressBytes :: Maybe Addr of
        Just addr -> addr
        Nothing ->
            error
                "LocalWritePathSpec: frozenEndpointBoardAddress is not a ledger address"

{- | The 28-byte payment key hash 'entrypointFundingLedgerAddress' carries.
'BoardTx.mkBoardUpdatePlan'\/'mkBoardRetirePlan' both require the funding
address's payment key to EQUAL the selected catalog row's own owner field,
so the seeded datum's owner and the funding address must be one value, not
two that happen to agree.
-}
entrypointOwnerKeyHash :: ByteString
entrypointOwnerKeyHash = BS.replicate 28 0x53

{- | One AUTHENTICATED board catalog row for @record@: the frozen board
marker asset (policy 'frozenEndpointBoardPolicyId', asset name the witness's
own 32-byte key, quantity 1) at the frozen board address, with the inline
datum shape 'Cardano.KERI.Deployment.EndpointBoardTransaction.endpointDatum'
itself writes. 'resolveBoardCatalog' re-verifies the datum's signature over
its own event bytes and re-derives the SAID, so a fabricated row cannot
enter the catalog -- the witness OOBI fixtures supply real signed events.
-}
entrypointBoardCatalogSeed :: Word8 -> EndpointRecord -> UtxoOp
entrypointBoardCatalogSeed marker record =
    UtxoCreate
        (sampleTxIn marker)
        entrypointBoardIndexerAddress
        (Indexer.TxOut (serialize' (eraProtVerLow @ConwayEra) txOut))
  where
    txOut :: TxOut ConwayEra
    txOut = baseTxOut & datumTxOutL .~ inlineDatumOf datum
    baseTxOut :: TxOut ConwayEra
    baseTxOut =
        mkBasicTxOut
            entrypointBoardLedgerAddress
            ( MaryValue
                (Coin 2_000_000)
                ( MultiAsset $
                    Map.singleton
                        entrypointBoardPolicy
                        ( Map.singleton
                            (AssetName . SBS.toShort $ endpointWitnessKey record)
                            1
                        )
                )
            )
    datum =
        PLC.Constr
            0
            [ PLC.B (endpointWitnessKey record)
            , PLC.B (endpointEventBytes record)
            , PLC.B (endpointSignature record)
            , PLC.B entrypointOwnerKeyHash
            ]

{- | The three frozen witness OOBI fixtures, parsed by the real
'parseEndpointRecord' ("Cardano.KERI.Deployment.EndpointBoardSpec" already
proves they parse). Their witness keys are exactly the three @b@ entries the
frozen inception export declares, so a catalog seeded from all three is what
lets registration's watchability preflight pass WITHOUT
@--allow-unlisted-witnesses@ -- and withholding one is what makes it fail.
-}
entrypointWitnessRecords :: IO [EndpointRecord]
entrypointWitnessRecords =
    traverse
        readRecord
        [ "witness-1-oobi.cesr"
        , "witness-2-oobi.cesr"
        , "witness-3-oobi.cesr"
        ]
  where
    readRecord name = do
        path <- getDataFileName ("deployment-test/fixtures/" <> name)
        bytes <- BS.readFile path
        either fail pure (parseEndpointRecord bytes)

{- | The complete authenticated catalog, or the same catalog minus exactly
one row -- the single knob every board\/registration negative control turns.
-}
entrypointBoardCatalogSeedWithout :: Maybe Int -> [EndpointRecord] -> [UtxoOp]
entrypointBoardCatalogSeedWithout withheld records =
    [ entrypointBoardCatalogSeed (0x70 + fromIntegral index) record
    | (index, record) <- zip [0 :: Int ..] records
    , Just index /= withheld
    ]

{- | \#262 RQ-262-01\/DATA-INV-262-02\/INV-262-NO-REGRESSION: the exact-output
operation resolves one live row by its own @(txid,index)@ identity, hands
back the provider-neutral spendable shape, and that shape reconstructs to the
output that is actually stored -- address, value, inline datum, and reference
script alike. Absence and an unrepresentable row both fail closed with a
named error rather than a reduced answer.
-}
exactOutputAcquisition :: Spec
exactOutputAcquisition =
    describe
        "#262 RQ-262-01 -- exact output by (txid,index) through the algebra, \
        \RED against the closed test-local stand-in"
        $ do
            it "resolves the one live row at the exact identity and preserves every field a builder consumes (DATA-INV-262-02)" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [exactOutputRow]
                    result <-
                        capOutputAt
                            redCapabilities
                            (bareScope runner)
                            exactOutputTxIdHex
                            exactOutputIndex
                    case result of
                        Left err ->
                            expectationFailure
                                ("expected the stored output to resolve, got " <> show err)
                        Right utxo -> do
                            chainAssetTxId utxo `shouldBe` exactOutputTxIdHex
                            chainAssetIndex utxo `shouldBe` exactOutputIndex
                            acquiredFacts utxo
                                `shouldBe` Right
                                    ( exactOutputLedgerTxIn
                                    , outputFacts exactOutputStoredTxOut
                                    )

            it "rejects a one-side acquired-value perturbation -- two rows differing ONLY in a datum leaf two levels down acquire to different builder inputs (mandatory falsifier)" $ do
                let acquire row =
                        withInMemoryIndexerRunner $ \handle runner -> do
                            applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [row]
                            capOutputAt
                                redCapabilities
                                (bareScope runner)
                                exactOutputTxIdHex
                                exactOutputIndex
                honest <- acquire exactOutputRow
                perturbed <- acquire perturbedExactOutputRow
                case (honest, perturbed) of
                    (Right honestUtxo, Right perturbedUtxo) -> do
                        perturbedUtxo `shouldNotBe` honestUtxo
                        fmap (fmap factsInlineDatum) (acquiredFacts perturbedUtxo)
                            `shouldNotBe` fmap (fmap factsInlineDatum) (acquiredFacts honestUtxo)
                        -- and the perturbation is confined to the datum
                        chainAssetTxId perturbedUtxo `shouldBe` chainAssetTxId honestUtxo
                        chainAssetIndex perturbedUtxo `shouldBe` chainAssetIndex honestUtxo
                        chainAssetAddress perturbedUtxo `shouldBe` chainAssetAddress honestUtxo
                        chainAssetLovelace perturbedUtxo `shouldBe` chainAssetLovelace honestUtxo
                        chainAssetList perturbedUtxo `shouldBe` chainAssetList honestUtxo
                    other ->
                        expectationFailure
                            ("expected both stored rows to acquire, got " <> show other)

            it "does not answer a different index at the same transaction id" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [exactOutputRow]
                    result <-
                        capOutputAt
                            redCapabilities
                            (bareScope runner)
                            exactOutputTxIdHex
                            (exactOutputIndex + 1)
                    case result of
                        Left (DecodingFailure _) -> pure ()
                        other ->
                            expectationFailure
                                ("expected a named absence failure, got " <> show other)

            it "fails closed on absence rather than answering an empty or invented output" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) []
                    result <-
                        capOutputAt
                            redCapabilities
                            (bareScope runner)
                            exactOutputTxIdHex
                            exactOutputIndex
                    case result of
                        Left (DecodingFailure _) -> pure ()
                        other ->
                            expectationFailure
                                ("expected a named absence failure, got " <> show other)

            it "fails closed on a row the neutral shape cannot carry -- a datum HASH must never reconstruct as a datum-less builder input (REL-262-NEUTRAL-OUTPUT-LOSSLESS)" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [datumHashOutputRow]
                    result <-
                        capOutputAt
                            redCapabilities
                            (bareScope runner)
                            exactOutputTxIdHex
                            exactOutputIndex
                    case result of
                        Left (DecodingFailure _) -> pure ()
                        Right utxo ->
                            expectationFailure
                                ( "expected the unrepresentable row to fail closed, but it \
                                  \acquired as "
                                    <> show utxo
                                )
                        other ->
                            expectationFailure
                                ("expected a named DecodingFailure, got " <> show other)

            it "rejects a malformed locator through the local route instead of scanning for it (RQ-262-03)" $
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot handle (Indexer.SlotNo 10) (blockHash 0x01) [exactOutputRow]
                    -- fixture control: the upper-case row below can only test
                    -- anything if upper-casing actually CHANGES the id. An
                    -- all-digit fixture upper-cases to itself and the row
                    -- passes while asserting nothing.
                    T.toUpper exactOutputTxIdHex `shouldNotBe` exactOutputTxIdHex
                    for_ malformedExactLocators $ \(label, txIdHex, index) -> do
                        result <- capOutputAt redCapabilities (bareScope runner) txIdHex index
                        case result of
                            Left (InvalidLocator _) -> pure ()
                            other ->
                                expectationFailure
                                    ( "expected "
                                        <> label
                                        <> " to be rejected as an invalid locator, got "
                                        <> show other
                                    )

{- | Every shape a concrete exact-output locator can be wrong in. The
uppercase case matters on its own: hex decoding accepts it, so a check
written only as "decodes to 32 bytes" would admit a non-canonical identity
that no stored row's own lowercase rendering can ever equal -- an absence
reported as a locator that simply never matches.
-}
malformedExactLocators :: [(String, Text, Int)]
malformedExactLocators =
    [ ("a non-hexadecimal transaction id", T.replicate 64 "z", exactOutputIndex)
    , ("a short transaction id", T.replicate 62 "9", exactOutputIndex)
    , ("a long transaction id", T.replicate 66 "9", exactOutputIndex)
    , ("an upper-case transaction id", T.toUpper exactOutputTxIdHex, exactOutputIndex)
    , ("an empty transaction id", "", exactOutputIndex)
    , ("a negative output index", exactOutputTxIdHex, -1)
    , ("an output index outside the ledger range", exactOutputTxIdHex, 65_536)
    ]

{- | \#262 RQ-262-02\/DATA-INV-262-03: the board catalog and the complete
neutral output of each entry's own row arrive together, identity-consistent,
as one all-or-nothing observation.
-}
boardOutputAcquisition :: Spec
boardOutputAcquisition =
    describe
        "#262 RQ-262-02 -- authenticated board entries paired with their own \
        \outputs, RED against the closed test-local stand-in"
        $ do
            it "pairs every authenticated entry with the output from its own row, identities equal (DATA-INV-262-03)" $ do
                records <- entrypointWitnessRecords
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        (entrypointBoardCatalogSeedWithout Nothing records)
                    result <-
                        capBoardCatalogWithOutputs
                            redCapabilities
                            (boardOnlyScope runner)
                            frozenEndpointBoardPolicyId
                            frozenEndpointBoardAddress
                    case result of
                        Left err ->
                            expectationFailure
                                ("expected the paired catalog to resolve, got " <> show err)
                        Right pairs -> do
                            length pairs `shouldBe` length records
                            for_ pairs $ \(entry, utxo) -> do
                                chainAssetTxId utxo `shouldBe` boardTxId entry
                                chainAssetIndex utxo `shouldBe` boardIndex entry
                                chainAssetLovelace utxo `shouldBe` boardLovelace entry

            it "reconstructs each paired output into the builder input the row actually stores" $ do
                records <- entrypointWitnessRecords
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        (entrypointBoardCatalogSeedWithout Nothing records)
                    result <-
                        capBoardCatalogWithOutputs
                            redCapabilities
                            (boardOnlyScope runner)
                            frozenEndpointBoardPolicyId
                            frozenEndpointBoardAddress
                    case result of
                        Left err ->
                            expectationFailure
                                ("expected the paired catalog to resolve, got " <> show err)
                        Right pairs ->
                            for_ pairs $ \(entry, utxo) ->
                                case ( acquiredFacts utxo
                                     , find ((== boardWitnessKey entry) . endpointWitnessKey) records
                                     ) of
                                    (Left err, _) ->
                                        expectationFailure
                                            ("expected the paired output to convert, got " <> show err)
                                    (_, Nothing) ->
                                        expectationFailure
                                            "the resolved catalog names a witness key no seeded record carries"
                                    (Right (_txIn, facts), Just record) -> do
                                        factsAddress facts `shouldBe` entrypointBoardLedgerAddress
                                        factsInlineDatum facts
                                            `shouldBe` Just (entrypointBoardDatum record)

            it "fails the WHOLE operation on one undecodable row at the board address -- never a partial catalog" $ do
                records <- entrypointWitnessRecords
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        ( entrypointBoardCatalogSeedWithout Nothing records
                            <> [UtxoCreate (sampleTxIn 0x7F) entrypointBoardIndexerAddress malformedTxOut]
                        )
                    result <-
                        capBoardCatalogWithOutputs
                            redCapabilities
                            (boardOnlyScope runner)
                            frozenEndpointBoardPolicyId
                            frozenEndpointBoardAddress
                    case result of
                        Left (DecodingFailure _) -> pure ()
                        Right pairs ->
                            expectationFailure
                                ( "expected the whole operation to fail closed, got a partial \
                                  \catalog of length "
                                    <> show (length pairs)
                                )
                        other ->
                            expectationFailure
                                ("expected a named DecodingFailure, got " <> show other)

            it "fails closed when the write command has no board identity configured at all" $ do
                records <- entrypointWitnessRecords
                withInMemoryIndexerRunner $ \handle runner -> do
                    applyAtSlot
                        handle
                        (Indexer.SlotNo 10)
                        (blockHash 0x01)
                        (entrypointBoardCatalogSeedWithout Nothing records)
                    result <-
                        capBoardCatalogWithOutputs
                            redCapabilities
                            (bareScope runner)
                            frozenEndpointBoardPolicyId
                            frozenEndpointBoardAddress
                    case result of
                        Left (InvalidLocator _) -> pure ()
                        other ->
                            expectationFailure
                                ("expected a named InvalidLocator, got " <> show other)

{- | The inline datum a seeded board row carries, spelled exactly as
'entrypointBoardCatalogSeed' writes it. The assertion above looks the record
up by the WITNESS KEY the resolved entry carries, so an implementation that
paired an entry with a different entry's row acquires a datum naming the
wrong key and is caught -- the identity check and the value check are the
same check.
-}
entrypointBoardDatum :: EndpointRecord -> PLC.Data
entrypointBoardDatum record =
    PLC.Constr
        0
        [ PLC.B (endpointWitnessKey record)
        , PLC.B (endpointEventBytes record)
        , PLC.B (endpointSignature record)
        , PLC.B entrypointOwnerKeyHash
        ]

{- | A-018 finding 1, the property class rather than one more fixture: for
ANY legal inline datum, acquiring the reference output and converting it the
way production actually converts it -- 'chainReferenceToLedgerOutput', the
same function every write verb's @referenceOutputsTx@ calls, whose
'Cardano.KERI.ChainQuery.LedgerOutput.attachDatum' rebuilds the datum from
@chainAssetInlineDatum@ -- must yield back exactly the datum that was
stored.

This crosses the seam the finding is about. A lossy acquisition cannot pass
it for any datum at all: with @chainAssetInlineDatum = Nothing@ the rebuilt
output carries 'NoDatum' and the property fails on the first generated
value. It is also not vacuous in the other direction -- the generator emits
nested constructors, maps, lists, negative integers, and empty and
non-empty byte strings, so a decoder that flattened or truncated nesting
would be caught too.
-}
referenceDatumRoundTripsToTheSeededValue :: Property
referenceDatumRoundTripsToTheSeededValue =
    forAll genPlutusData $ \datum -> ioProperty $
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
            result <-
                capReferenceScripts
                    redCapabilities
                    (queryHandleLocalScope (testQueryHandle runner))
                    [parityReferenceHash]
            case result of
                Left err ->
                    expectationFailure
                        ("expected the datum-bearing reference to resolve, got " <> show err)
                Right [reference] ->
                    case chainReferenceToLedgerOutput reference of
                        Left err ->
                            expectationFailure
                                ("expected the acquired reference to convert to a builder input, got " <> show err)
                        Right (_txIn, ledgerTxOut) ->
                            rebuiltDatum ledgerTxOut `shouldBe` Just datum
                Right other ->
                    expectationFailure
                        ("expected exactly one resolved reference, got " <> show (length other))
  where
    rebuiltDatum :: TxOut ConwayEra -> Maybe PLC.Data
    rebuiltDatum ledgerTxOut =
        case ledgerTxOut ^. datumTxOutL of
            Datum binaryDatum ->
                let Data plutus = binaryDataToData binaryDatum
                 in Just plutus
            NoDatum -> Nothing
            DatumHash _ -> Nothing

{- | Explicit generator (no 'Arbitrary' instance, per this codebase's
convention): every 'PLC.Data' arm, bounded in depth so the fixture stays a
legal inline datum rather than an unbounded tree.
-}
genPlutusData :: Gen PLC.Data
genPlutusData = go (3 :: Int)
  where
    go depth
        | depth <= 0 = oneof [leafInteger, leafBytes]
        | otherwise =
            oneof
                [ leafInteger
                , leafBytes
                , PLC.Constr <$> genConstructorTag <*> listOf' (go (depth - 1))
                , PLC.List <$> listOf' (go (depth - 1))
                , PLC.Map <$> listOf' ((,) <$> go (depth - 1) <*> go (depth - 1))
                ]
    leafInteger = PLC.I <$> arbitrarySizedIntegral
    leafBytes = PLC.B . BS.pack <$> listOf' arbitraryBoundedIntegral
    genConstructorTag = fromIntegral <$> chooseInt (0, 5)
    -- bounded width as well as depth: an unbounded list at depth 3 makes a
    -- single example seconds long for no additional coverage.
    listOf' generator = chooseInt (0, 3) >>= \n -> vectorOf n generator
