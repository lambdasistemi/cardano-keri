{- |
Module      : Cardano.KERI.AID.Blake3.Chunks
Description : BLAKE3 chunk values, tree roots and chunk-certificate names

An event over 1,024 bytes is hashed as a tree of 1,024-byte chunks. The chaining value of one chunk is computed from its bytes and its
index, the BLAKE3 chunk counter; the values combine pairwise, left to right, into the digest. The chunk-certificate policy mints a
token named by one (index, chunk, value) triple; the builders put these values and names in redeemers and token names, and the
generated vectors keep them equal to the Aiken computation in @blake3_stream.ak@ and @chunk_certificate_name.ak@.
-}
module Cardano.KERI.AID.Blake3.Chunks (
    chunkSize,
    chunkValue,
    rootFromChunkValues,
    chunkCertificateName,
) where

import Cardano.KERI.AID.Blake3.Checkpoint (
    chunkChainingValue,
    parentChainingValue,
    parentRootDigest,
 )
import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Data.Bits (shiftR)
import Data.ByteArray qualified as BA
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Word (Word64)

-- | The width of one BLAKE3 chunk in bytes.
chunkSize :: Int
chunkSize = 1024

-- | The chaining value of one chunk of 1 to 1,024 bytes at a chunk counter: the 32 bytes a tree combines, not a digest.
chunkValue :: Word64 -> ByteString -> ByteString
chunkValue = chunkChainingValue

{- | The digest combined from the chunk values of two or more chunks, in order: neighbours are paired from the left, an unmatched
right edge advances one level, and the last pair is the root.
-}
rootFromChunkValues :: [ByteString] -> ByteString
rootFromChunkValues = \case
    [left, right] -> parentRootDigest left right
    left : right : rest -> rootFromChunkValues (parentChainingValue left right : nextLevel rest)
    _ -> error "rootFromChunkValues: a tree needs two or more chunk values"
  where
    nextLevel (left : right : rest) = parentChainingValue left right : nextLevel rest
    nextLevel nodes = nodes

{- | The name of the certificate for a chunk: @blake2b_256(index ‖ chunk ‖ value)@, the index as eight big-endian bytes and the
value as the 32 bytes of 'chunkValue'.
-}
chunkCertificateName :: Word64 -> ByteString -> ByteString -> ByteString
chunkCertificateName index chunk value =
    BA.convert (blake2b_256 (indexBytes <> chunk <> value))
  where
    indexBytes = BS.pack [fromIntegral (index `shiftR` (8 * k)) | k <- [7, 6 .. 0]]
