{- |
Module      : Cardano.KERI.AID.Blake3.ChunksSpec
Description : Chunk values, tree roots and certificate names, against the digests keripy wrote

An event over 1,024 bytes is hashed as a tree of 1,024-byte chunks. The oracle is the event itself: its @d@ field is the digest keripy
computed over the preimage, so the root combined from the chunk values must be that digest. The certificate name is checked against
its plain definition, @blake2b_256(index ‖ chunk ‖ value)@ with the index as eight big-endian bytes.
-}
module Cardano.KERI.AID.Blake3.ChunksSpec (spec) where

import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Blake3.Chunks (
    chunkCertificateName,
    chunkValue,
    rootFromChunkValues,
 )
import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
    decodeEstablishmentEvent,
 )
import Cardano.KERI.AID.Checkpoint.FixtureLoader (digestRaw)
import Control.Exception (ErrorCall, evaluate, try)
import Data.Bits (shiftR)
import Data.ByteArray qualified as BA
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Text.Encoding qualified as TE
import Data.Word (Word64)
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

-- | The committed public inceptions: the 1,050-byte group and the 1,181-byte GLEIF Root.
realEvents :: [(String, FilePath)]
realEvents =
    [ ("the 1,050-byte group inception", "test/keri-fixtures/fixtures/group-2of3-12-witnesses.icp")
    , ("the 1,181-byte GLEIF Root inception", "test/keri-fixtures/fixtures/gleif-root.icp")
    ]

cut :: ByteString -> [ByteString]
cut bytes
    | BS.null bytes = []
    | otherwise = BS.take 1024 bytes : cut (BS.drop 1024 bytes)

indexBytes :: Word64 -> ByteString
indexBytes i = BS.pack [fromIntegral (i `shiftR` (8 * k)) | k <- [7, 6 .. 0]]

spec :: Spec
spec = describe "BLAKE3 chunk values and certificate names" $ do
    mapM_ eventSpec realEvents
    describe "the chunk value" $ do
        it "is not the digest of the chunk: it is a non-root chaining value" $ do
            let chunk = BS.replicate 1024 7
            chunkValue 0 chunk `shouldNotBe` blake3Hash chunk
        it "depends on the index" $ do
            let chunk = BS.replicate 1024 7
            chunkValue 0 chunk `shouldNotBe` chunkValue 1 chunk
        it "is 32 bytes for a partial chunk" $
            BS.length (chunkValue 1 "abc") `shouldBe` 32
        it "refuses an empty chunk" $
            (try (evaluate (chunkValue 0 "")) :: IO (Either ErrorCall ByteString))
                >>= (`shouldSatisfy` either (const True) (const False))
        it "refuses a chunk over 1,024 bytes" $
            (try (evaluate (chunkValue 0 (BS.replicate 1025 0))) :: IO (Either ErrorCall ByteString))
                >>= (`shouldSatisfy` either (const True) (const False))
    describe "the certificate name" $ do
        it "is the plain definition on a full chunk at index 0" $ do
            let chunk = BS.replicate 1024 1
                value = chunkValue 0 chunk
            chunkCertificateName 0 chunk value
                `shouldBe` BA.convert (blake2b_256 (indexBytes 0 <> chunk <> value))
        it "is the plain definition on a one-byte chunk at a high index" $ do
            let chunk = "z"
                value = chunkValue 300 chunk
            chunkCertificateName 300 chunk value
                `shouldBe` BA.convert (blake2b_256 (indexBytes 300 <> chunk <> value))
        it "spells the index as eight bytes: the largest index" $ do
            let chunk = "z"
                value = BS.replicate 32 9
            chunkCertificateName maxBound chunk value
                `shouldBe` BA.convert (blake2b_256 (BS.replicate 8 255 <> chunk <> value))
        it "differs when only the index differs" $
            chunkCertificateName 0 "z" (BS.replicate 32 9)
                `shouldNotBe` chunkCertificateName 1 "z" (BS.replicate 32 9)
  where
    eventSpec (label, path) = do
        it ("hashes to the digest keripy wrote, whole: " <> label) $ do
            raw <- getDataFileName path >>= BS.readFile
            decoded <- either (fail . show) pure (decodeEstablishmentEvent raw)
            digest <- either fail pure (digestRaw (TE.decodeUtf8 (deeSaid decoded)))
            blake3Hash (deeSaidPreimage decoded) `shouldBe` digest
        it ("combines to the digest keripy wrote: " <> label) $ do
            raw <- getDataFileName path >>= BS.readFile
            decoded <- either (fail . show) pure (decodeEstablishmentEvent raw)
            digest <- either fail pure (digestRaw (TE.decodeUtf8 (deeSaid decoded)))
            let chunks = cut (deeSaidPreimage decoded)
                values = zipWith chunkValue [0 ..] chunks
            length chunks `shouldBe` 2
            rootFromChunkValues values `shouldBe` digest
