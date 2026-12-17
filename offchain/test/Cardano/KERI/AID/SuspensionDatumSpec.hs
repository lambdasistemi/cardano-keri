{- |
Module      : Cardano.KERI.AID.SuspensionDatumSpec
Description : The claimed and suspended datums against the Lean vectors

The library's recorded read, its two consumer verdicts and its datum writer,
checked against the rows of @lean\/checkpoint-suspension-datum-vectors.json@
(restated in "Cardano.KERI.AID.SuspensionDatumVectors").

The stories: a claimed checkpoint serves its anchored content but no keys, a
suspended one serves neither, and a reader of the version 2 datum refuses both.
-}
module Cardano.KERI.AID.SuspensionDatumSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (checkpointDatumFromData)
import Cardano.KERI.AID.Checkpoint.Suspension (
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Consumer (
    CheckpointRecord (..),
    Clause (..),
    consumableAnchorHolding,
    consumableHolding,
    decodeCheckpoint,
    decodeRecordedCheckpoint,
 )
import Cardano.KERI.AID.ConsumerVectorsSpec (
    contextOf,
    environmentOf,
    holdingOf,
    identityOf,
    maturityWindow,
    unhex,
 )
import Cardano.KERI.AID.SuspensionDatumVectors (
    SuspensionRow (..),
    suspensionRows,
 )
import Codec.CBOR.Read (deserialiseFromBytes)
import Codec.Serialise (decode, serialise)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.Maybe (isJust)
import PlutusCore.Data (Data)
import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
 )

spec :: Spec
spec = describe "Claimed and suspended datums against the Lean vectors" $ do
    it "has accepted rows of both new forms" $ do
        let records = [r | Just (_, r) <- map srDecoded suspensionRows]
        length [() | OpenClaim _ <- records] `shouldBe` 5
        length [() | SettledClaim _ <- records] `shouldBe` 2
    mapM_ rowCase suspensionRows

rowCase :: SuspensionRow -> Spec
rowCase r = describe (srId r) $ do
    let bytes = unhex (srDatum r)
        identity = identityOf (srAid r)
        cx = contextOf identity
        refusals read' =
            read'
                maturityWindow
                (srNow r)
                (environmentOf cx)
                cx
                (holdingOf identity bytes)
    it "is read as the vector says" $
        decodeRecordedCheckpoint bytes `shouldBe` srDecoded r
    it "has the vector's verdict on keys" $
        null (refusals consumableHolding) `shouldBe` srKeys r
    it "has the vector's verdict on anchored content" $
        null (refusals consumableAnchorHolding) `shouldBe` srAnchors r
    it "names the open or settled claim among the failed clauses" $
        filter (`elem` recordClauses) (refusals consumableHolding)
            `shouldBe` case fmap snd (srDecoded r) of
                Just (OpenClaim _) -> [CheckpointClaimOpen]
                Just (SettledClaim _) -> [CheckpointSuspended]
                _ -> []
    case srDecoded r of
        Nothing -> pure ()
        Just (_, record) -> do
            it "is read by the version 2 reader only when nothing is recorded" $
                decodeCheckpoint bytes
                    `shouldBe` case record of
                        NoRecord -> fmap fst (srDecoded r)
                        _ -> Nothing
            it "is written back byte for byte by the library's writer" $ do
                let written =
                        wholeData bytes >>= recordedDatumFromData
                fmap (encoded . recordedDatumToData) written
                    `shouldBe` Just bytes
            it "is refused by the version 2 wire codec when claimed or suspended" $
                isJust (wholeData bytes >>= checkpointDatumFromData)
                    `shouldBe` (record == NoRecord)
  where
    recordClauses = [CheckpointClaimOpen, CheckpointSuspended]

encoded :: Data -> ByteString
encoded = BL.toStrict . serialise

wholeData :: ByteString -> Maybe Data
wholeData bytes =
    case deserialiseFromBytes decode (BL.fromStrict bytes) of
        Right (rest, datum) | BL.null rest -> Just datum
        _ -> Nothing
