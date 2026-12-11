{- |
Module      : Main
Description : Vectors for the chunk certificates, the multi-chunk premint and the 2,048-byte event bound (#706)

The single Haskell computation behind @onchain\/lib\/cardano_keri\/checkpoint\/multi_chunk_vectors.ak@. It reads two committed public
inceptions (the 1,050-byte group and the 1,181-byte GLEIF Root, under @test\/keri-fixtures\/fixtures@), computes with the library's
own BLAKE3 chunk values, tree roots, certificate names and event decoder, and writes:

* for each real event and for two inceptions at the bound (2,048 and 2,049 bytes, each carrying its own digest): the dressed
  preimage, the digest, the chunk values and the certificate names;
* certificate names for chosen (index, chunk, value) triples, including the extreme indexes and chunk sizes;
* the verdict of the Haskell decoder on boundary sizes and on the real events.

The Aiken tests assert that the validators reproduce these bytes and verdicts. @just check-multi-chunk-vectors@ forbids the
committed copy from drifting from a regenerate.

Invocation: @gen-multi-chunk-vectors [FIXTURES_DIR] [OUT_PATH]@; with no path the module is printed.
-}
module Main (main) where

import Cardano.KERI.AID.Blake3.Chunks (
    chunkCertificateName,
    chunkSize,
    chunkValue,
    rootFromChunkValues,
 )
import Cardano.KERI.AID.Checkpoint.EventDecoder (
    AnchorItem (..),
    DecodedEstablishmentEvent (..),
    EventDecodeError (..),
    decodeEstablishmentEvent,
    maxEventSize,
 )
import Cardano.KERI.AID.Checkpoint.Registration (hex6)
import Data.ByteArray.Encoding (
    Base (Base16, Base64URLUnpadded),
    convertFromBase,
    convertToBase,
 )
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.List (intercalate)
import Data.Word (Word64)
import System.Environment (getArgs)

-- ---------------------------------------------------------
-- Events
-- ---------------------------------------------------------

-- | The empty anchor @[]@ of an event replaced by one string of filler, to the size asked, with its version size respelled.
padAnchor :: Int -> ByteString -> ByteString
padAnchor size raw
    | BS.drop (n - 3) raw /= "[]}" = error "padAnchor: the event does not end in an empty anchor"
    | size < n + 2 = error "padAnchor: no room for the filler"
    | otherwise =
        BS.take 16 body
            <> hex6 size
            <> BS.drop 22 body
            <> "[\""
            <> BS.replicate (size - n - 2) 120
            <> "\"]}"
  where
    n = BS.length raw
    body = BS.take (n - 3) raw

-- | The qualified @E@-code spelling of a raw 32-byte digest.
qualifyDigest :: ByteString -> ByteString
qualifyDigest raw = BS.cons 0x45 (BS.drop 1 (convertToBase Base64URLUnpadded (BS.cons 0x00 raw)))

-- | The raw payload of a qualified self-addressing digest.
unqualifyDigest :: ByteString -> ByteString
unqualifyDigest qb64 =
    either (error . ("unqualifyDigest: " <>)) (BS.drop 1) $
        convertFromBase Base64URLUnpadded (BS.cons 0x41 (BS.drop 1 qb64))

-- | One event with its own digest, chunked: everything the Aiken tests need about it.
data Case = Case
    { caseEvent :: ByteString
    , caseAid :: ByteString
    , caseDigest :: ByteString
    , casePreimage :: ByteString
    , caseValues :: [ByteString]
    , caseNames :: [ByteString]
    }

cut :: ByteString -> [ByteString]
cut raw
    | BS.null raw = []
    | otherwise = BS.take (fromIntegral chunkSize) raw : cut (BS.drop (fromIntegral chunkSize) raw)

-- | A real event: its digest is the one keripy wrote, the oracle the computed root must reproduce.
realCase :: String -> ByteString -> Case
realCase label raw = case decodeEstablishmentEvent raw of
    Left err -> error (label <> ": the event does not decode: " <> show err)
    Right decoded ->
        let digest = unqualifyDigest (deeSaid decoded)
            built = chunked raw (deeAid decoded) digest (deeSaidPreimage decoded)
         in if rootFromChunkValues (caseValues built) == digest
                then built
                else error (label <> ": the chunk values do not combine to the digest of the event")

chunked :: ByteString -> ByteString -> ByteString -> ByteString -> Case
chunked event aid digest preimage =
    Case
        { caseEvent = event
        , caseAid = unqualifyDigest aid
        , caseDigest = digest
        , casePreimage = preimage
        , caseValues = values
        , caseNames = zipWith3 chunkCertificateName [0 ..] chunks values
        }
  where
    chunks = cut preimage
    values = zipWith chunkValue [0 ..] chunks

-- | An inception of the size asked whose @d@ and @i@ are its own digest, built from the group inception.
selfAddressed :: Int -> ByteString -> Case
selfAddressed size template =
    chunked event (BS.take 44 (BS.drop 91 event)) digest preimage
  where
    padded = padAnchor size template
    blank = dress padded
    preimage = blank
    digest = rootFromChunkValues (zipWith chunkValue [0 ..] (cut preimage))
    qb64 = qualifyDigest digest
    event =
        BS.take 40 padded <> qb64 <> BS.take 7 (BS.drop 84 padded) <> qb64 <> BS.drop 135 padded
    -- the digest preimage of a self-addressing identifier: both spans dressed
    dress raw = BS.take 40 raw <> hashes <> BS.take 7 (BS.drop 84 raw) <> hashes <> BS.drop 135 raw
    hashes = BS.replicate 44 0x23

-- ---------------------------------------------------------
-- Certificate names
-- ---------------------------------------------------------

data NameCase = NameCase Word64 ByteString

nameCases :: [NameCase]
nameCases =
    [ NameCase 0 (BS.pack (take 1024 (cycle [0 .. 250])))
    , NameCase 1 (BS.pack [7])
    , NameCase 1 (BS.pack (take 26 (cycle [3, 1, 4])))
    , NameCase 255 (BS.pack (take 512 (cycle [9, 8, 7])))
    , NameCase 256 (BS.pack (take 1024 (cycle [1, 2, 3, 5, 8])))
    , NameCase 65535 (BS.pack [0, 0, 0])
    , NameCase 4294967296 (BS.replicate 700 42)
    , NameCase maxBound (BS.pack [255, 254])
    ]

-- ---------------------------------------------------------
-- Decoder verdicts
-- ---------------------------------------------------------

errorIndex :: EventDecodeError -> Int
errorIndex = \case
    ErrLengthBound -> 0
    ErrVersionPrefix -> 1
    ErrVersionSize -> 2
    ErrFraming -> 3
    ErrFieldOrder -> 4
    ErrValueShape -> 5
    ErrUnsupportedType -> 6
    ErrTrailing -> 7

-- | A verdict as the Aiken tests spell it: the refusal's index in one byte, or @ff@ and the protected spellings.
projection :: ByteString -> ByteString
projection raw = case decodeEstablishmentEvent raw of
    Left err -> BS.singleton (fromIntegral (errorIndex err))
    Right e -> BS.concat (BS.singleton 0xff : deeSaid e : deeAid e : deeSeq e : map aiRaw (deeAnchorItems e))

decoderCases :: ByteString -> ByteString -> ByteString -> [(String, ByteString)]
decoderCases group gleif template =
    [ ("empty", "")
    , ("one byte", "{")
    , ("text that is not an event", "hello, this is not an event")
    , ("a version prefix of another protocol", "{\"v\":\"ACDC10JSON000067_\",\"t\":\"icp\"}")
    , ("the 1,050-byte group inception", group)
    , ("the 1,181-byte GLEIF Root inception", gleif)
    , ("the group inception stretched to 1,052 bytes", padAnchor 1052 template)
    , ("the group inception stretched to 1,500 bytes", padAnchor 1500 template)
    , ("the group inception stretched to 2,047 bytes", padAnchor 2047 template)
    , ("the group inception stretched to 2,048 bytes", padAnchor maxEventSize template)
    , ("the group inception stretched to 2,049 bytes", padAnchor (maxEventSize + 1) template)
    , ("3,000 bytes of braces", BS.replicate 3000 0x7b)
    , ("a version string that names another size", BS.take 16 group <> "000419" <> BS.drop 22 group)
    ]

-- ---------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------

hex :: ByteString -> String
hex = BC.unpack . convertToBase Base16

bytes :: ByteString -> String
bytes b = "#\"" <> hex b <> "\""

list :: [String] -> String
list xs = "[" <> intercalate ", " xs <> "]"

caseConst :: String -> Case -> String
caseConst name c =
    unlines
        [ "pub const " <> name <> ": MultiChunkCase ="
        , "  MultiChunkCase {"
        , "    event: " <> bytes (caseEvent c) <> ","
        , "    aid: " <> bytes (caseAid c) <> ","
        , "    digest: " <> bytes (caseDigest c) <> ","
        , "    preimage: " <> bytes (casePreimage c) <> ","
        , "    values: " <> list (map bytes (caseValues c)) <> ","
        , "    names: " <> list (map bytes (caseNames c)) <> ","
        , "  }"
        ]

render :: Case -> Case -> Case -> Case -> ByteString -> ByteString -> ByteString -> String
render group gleif atBound overBound groupRaw gleifRaw template =
    unlines
        [ "//// Generated by `just gen-multi-chunk-vectors` from offchain/app/GenMultiChunkVectors.hs: do not edit."
        , "////"
        , "//// Chunk values, tree roots and certificate names of the real 1,050-byte group and 1,181-byte GLEIF Root inceptions and of"
        , "//// two inceptions at the size bound, and the verdict of the Haskell event decoder on boundary sizes."
        , ""
        , "/// One inception, its own digest and the chunks of its digest preimage."
        , "pub type MultiChunkCase {"
        , "  event: ByteArray,"
        , "  /// The raw 32-byte payload of the identifier."
        , "  aid: ByteArray,"
        , "  digest: ByteArray,"
        , "  /// The event with `d`, and `i` as well when the identifier is a digest, dressed."
        , "  preimage: ByteArray,"
        , "  /// The chaining value of each 1,024-byte chunk of the preimage, in order."
        , "  values: List<ByteArray>,"
        , "  /// The certificate name of each (index, chunk, value)."
        , "  names: List<ByteArray>,"
        , "}"
        , ""
        , "pub type NameCase {"
        , "  index: Int,"
        , "  chunk: ByteArray,"
        , "  value: ByteArray,"
        , "  name: ByteArray,"
        , "}"
        , ""
        , "pub type DecoderCase {"
        , "  label: ByteArray,"
        , "  bytes: ByteArray,"
        , "  /// The refusal index in one byte (0 is the length error), or `ff` and the said, the identifier, the sequence number and the anchors."
        , "  expected: ByteArray,"
        , "}"
        , ""
        , caseConst "group" group
        , caseConst "gleif" gleif
        , caseConst "at_bound" atBound
        , caseConst "over_bound" overBound
        , "pub const name_cases: List<NameCase> ="
        , "  " <> list (map nameCase nameCases)
        , ""
        , "pub const decoder_cases: List<DecoderCase> ="
        , "  " <> list [decoderCase label b | (label, b) <- decoderCases groupRaw gleifRaw template]
        ]
  where
    nameCase (NameCase index chunk) =
        let value = chunkValue index chunk
         in "NameCase { index: "
                <> show index
                <> ", chunk: "
                <> bytes chunk
                <> ", value: "
                <> bytes value
                <> ", name: "
                <> bytes (chunkCertificateName index chunk value)
                <> " }"
    decoderCase label b =
        "DecoderCase { label: \"" <> label <> "\", bytes: " <> bytes b <> ", expected: " <> bytes (projection b) <> " }"

main :: IO ()
main = do
    args <- getArgs
    let (dir, out) = case args of
            [] -> ("test/keri-fixtures/fixtures", Nothing)
            [d] -> (d, Nothing)
            d : o : _ -> (d, Just o)
    groupRaw <- BS.readFile (dir <> "/group-2of3-12-witnesses.icp")
    gleifRaw <- BS.readFile (dir <> "/gleif-root.icp")
    let group = realCase "the group inception" groupRaw
        gleif = realCase "the GLEIF Root inception" gleifRaw
        atBound = selfAddressed maxEventSize groupRaw
        overBound = selfAddressed (maxEventSize + 1) groupRaw
        rendered = render group gleif atBound overBound groupRaw gleifRaw groupRaw
    maybe (putStr rendered) (`writeFile` rendered) out
