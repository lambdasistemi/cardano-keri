{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.KelFixtures
Description : Signed KERI events made from seeds a test holds: an inception, rotations that reveal any subset, interactions

The matched export of the repository (a keripy inception and its rotation) can be read but not extended: its
seeds are not here. A partial reveal, a later sequence, the rotation of a rotation and the quorum failures all
need events signed by keys the test controls. Each event here is written as a controller's tool writes it: compact
JSON in keripy's field order, the version string stating the event's size, the digest the blake3 of the event with
its digest field dressed, and the indexed signatures and receipts of the stream over the exact bytes. The keys,
next-key commitments and witnesses are named by a seed byte, so each fixture is the same every time it is made.
-}
module Cardano.KERI.Deployment.KelFixtures (
    Inception (..),
    Rotation (..),
    Interaction (..),
    Made (..),
    Rule (..),
    inception,
    rotation,
    rotationBig,
    rotationCurrentOnly,
    rotationSealing,
    rotationAnchoring,
    alsoReceiptedBy,
    interaction,
    stream,
    commitment,
    keyText,
    publicRaw,
) where

import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Crypto.Error (CryptoFailable (..))
import Crypto.PubKey.Ed25519 qualified as Ed
import Data.ByteArray (convert)
import Data.ByteArray.Encoding (Base (Base16, Base64URLUnpadded), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.List (elemIndex)
import Data.Word (Word8)
import KERI.CESR (qb64Verkey)
import KERI.CESR.Qualified (codeB, codeD, codeE, qualify)

-- | The inception of an identifier: its keys, the commitments to its next keys and its witnesses, by seed byte.
data Inception = Inception
    { icpKeys :: [Word8]
    , icpThreshold :: Rule
    , icpNext :: [Word8]
    , icpNextThreshold :: Rule
    , icpWitnesses :: [Word8]
    , icpToad :: Int
    , icpTraits :: [ByteString]
    -- ^ the configuration traits: they change the event and its digest, and nothing of the key state
    }

-- | A rotation: its sequence, the digest of the event before it, the keys it reveals and who signs it.
data Rotation = Rotation
    { rotAid :: ByteString
    , rotSn :: Int
    , rotPrior :: ByteString
    , rotPriorNext :: [ByteString]
    -- ^ the next-key commitments of the event before it: the positions the signatures of the keys that open them name
    , rotKeys :: [Word8]
    , rotThreshold :: Rule
    , rotNext :: [Word8]
    , rotNextThreshold :: Rule
    , rotCuts :: [Word8]
    , rotAdds :: [Word8]
    , rotToad :: Int
    , rotSigners :: [Word8]
    -- ^ the seeds that sign, by the keys they are
    , rotWitnesses :: [Word8]
    -- ^ the witnesses of the rotated set, in order: each one receipts
    }

-- | An interaction event: no keys change.
data Interaction = Interaction
    { ixnAid :: ByteString
    , ixnSn :: Int
    , ixnPrior :: ByteString
    , ixnNext :: [ByteString]
    -- ^ the next-key commitments in force, which an interaction leaves as they are
    , ixnKeys :: [Word8]
    -- ^ the current keys, in order: the positions of the signatures
    , ixnSigners :: [Word8]
    }

-- | An event made: the identifier and digest it names, and its message with its attachments.
data Made = Made
    { madeAid :: ByteString
    , madeDigest :: ByteString
    , madeNext :: [ByteString]
    -- ^ the next-key commitments the event leaves in force
    , madeEvent :: ByteString
    -- ^ the exact event bytes, without its attachments
    , madeMessage :: ByteString
    }

secretOf :: Word8 -> Ed.SecretKey
secretOf seed = case Ed.secretKey (BS.replicate 32 seed) of
    CryptoPassed secret -> secret
    CryptoFailed failure -> error ("seed refused: " <> show failure)

publicRaw :: Word8 -> ByteString
publicRaw = publicOf

publicOf :: Word8 -> ByteString
publicOf = convert . Ed.toPublic . secretOf

-- | The qualified text of a key (code D) or a witness (code B).
keyText :: Word8 -> Word8 -> ByteString
keyText code seed = qualify code (publicOf seed)

-- | The commitment to the key of a seed: the blake3 digest of its qualified key, spelled as a digest.
commitment :: Word8 -> ByteString
commitment seed = qualify codeE (blake3Hash (qb64Verkey (publicOf seed)))

digit :: Int -> Char
digit n = (['A' .. 'Z'] <> ['a' .. 'z'] <> ['0' .. '9'] <> "-_") !! n

counter :: ByteString -> Int -> ByteString
counter code n = code <> B8.pack [digit (n `div` 64), digit (n `mod` 64)]

{- | An indexed signature as keripy writes it: the small code @A@ when the key stands at the same position in the current list and in
the prior event's next-key list, the big code @2A@ with both indices when it does not, and the code of the current list alone
(@B@, or @2B@ in the big form) for a key the prior commitments do not name. The big form writes every code in its big spelling.
-}
indexed :: Bool -> Int -> Maybe Int -> ByteString -> ByteString
indexed big index priorNext signature = code <> body
  where
    body = BS.drop 2 (convertToBase Base64URLUnpadded (BS.pack [0, 0] <> signature))
    two n = B8.pack [digit (n `div` 64), digit (n `mod` 64)]
    code = case priorNext of
        Just position
            | position == index && not big -> "A" <> B8.singleton (digit index)
            | otherwise -> "2A" <> two index <> two position
        Nothing
            | big -> "2B" <> two index <> "AA"
            | otherwise -> "B" <> B8.singleton (digit index)

signed :: ByteString -> Word8 -> ByteString
signed raw seed = let secret = secretOf seed in convert (Ed.sign secret (Ed.toPublic secret) raw)

list :: [ByteString] -> ByteString
list values = "[" <> BS.intercalate "," [B8.concat ["\"", v, "\""] | v <- values] <> "]"

hex6 :: Int -> ByteString
hex6 n = convertToBase Base16 (BS.pack [fromIntegral (n `div` 65536), fromIntegral (n `div` 256), fromIntegral n])

{- | The event and its digest: the version size is the event's own length and the digest is that of the event with
its digest field (and, for an inception, its identifier) dressed.
-}
sealed :: Bool -> (ByteString -> ByteString -> ByteString -> ByteString) -> (ByteString, ByteString)
sealed selfAddressed render =
    let dummy = B8.replicate 44 '#'
        build sizeText digestText = render sizeText digestText (if selfAddressed then digestText else dummy)
        size = hex6 (BS.length (build "000000" dummy))
        said = qualify codeE (blake3Hash (build size dummy))
     in (said, build size said)

attach :: Bool -> ByteString -> [(Int, Maybe Int, Word8)] -> [(Int, Word8)] -> ByteString
attach big raw controllers receipts =
    let group code members = counter code (length members) <> BS.concat [indexed big i o (signed raw s) | (i, o, s) <- members]
        body = group "-A" controllers <> (if null receipts then "" else group "-B" [(i, Just i, s) | (i, s) <- receipts])
     in counter "-V" (BS.length body `div` 4) <> body

inception :: Inception -> Made
inception spec =
    let render sizeText digestText aidText =
            B8.concat
                [ "{\"v\":\"KERI10JSON"
                , sizeText
                , "_\",\"t\":\"icp\",\"d\":\""
                , digestText
                , "\",\"i\":\""
                , aidText
                , "\",\"s\":\"0\",\"kt\":"
                , rule (icpThreshold spec)
                , ",\"k\":"
                , list (map (keyText codeD) (icpKeys spec))
                , ",\"nt\":"
                , rule (icpNextThreshold spec)
                , ",\"n\":"
                , list (map commitment (icpNext spec))
                , ",\"bt\":\""
                , B8.pack (hexOf (icpToad spec))
                , "\",\"b\":"
                , list (map (keyText codeB) (icpWitnesses spec))
                , ",\"c\":"
                , list (icpTraits spec)
                , ",\"a\":[]}"
                ]
        (said, raw) = sealed True render
        controllers = [(i, Just i, s) | (i, s) <- zip [0 ..] (icpKeys spec)]
        receipts = zip [0 ..] (icpWitnesses spec)
     in Made said said (map commitment (icpNext spec)) raw (raw <> attach False raw controllers receipts)

rotation :: Rotation -> Made
rotation = rotationIn False [] "[]"

-- | A rotation whose signatures are written in the big codes (@2A@, @2B@), as keripy writes them past index 63.
rotationBig :: Rotation -> Made
rotationBig = rotationIn True [] "[]"

{- | A rotation in which the signatures of the seeds given are written as keripy writes a signature of the current list alone:
the code @B@ in the small form, @2B@ in the big one, with the key's current index and, in the big form, a zero other index.
The signature is the same; only the code and the lists it counts in differ.
-}
rotationCurrentOnly :: Bool -> [Word8] -> Rotation -> Made
rotationCurrentOnly big currentOnly = rotationIn big currentOnly "[]"

{- | A rotation that anchors as many seals as given, each naming an event of the identifier, as a delegator's rotation
does: the event is longer, and every program that reads it costs more.
-}
rotationSealing :: Int -> Rotation -> Made
rotationSealing seals spec = rotationIn False [] ("[" <> B8.intercalate "," (replicate seals seal) <> "]") spec
  where
    seal = B8.concat ["{\"i\":\"", rotAid spec, "\",\"s\":\"0\",\"d\":\"", rotPrior spec, "\"}"]

-- | A rotation whose anchors are the JSON text given, which need not be a list.
rotationAnchoring :: ByteString -> Rotation -> Made
rotationAnchoring = rotationIn False []

rotationIn :: Bool -> [Word8] -> ByteString -> Rotation -> Made
rotationIn big currentOnly anchors spec =
    let render sizeText digestText _ =
            B8.concat
                [ "{\"v\":\"KERI10JSON"
                , sizeText
                , "_\",\"t\":\"rot\",\"d\":\""
                , digestText
                , "\",\"i\":\""
                , rotAid spec
                , "\",\"s\":\""
                , B8.pack (hexOf (rotSn spec))
                , "\",\"p\":\""
                , rotPrior spec
                , "\",\"kt\":"
                , rule (rotThreshold spec)
                , ",\"k\":"
                , list (map (keyText codeD) (rotKeys spec))
                , ",\"nt\":"
                , rule (rotNextThreshold spec)
                , ",\"n\":"
                , list (map commitment (rotNext spec))
                , ",\"bt\":\""
                , B8.pack (hexOf (rotToad spec))
                , "\",\"br\":"
                , list (map (keyText codeB) (rotCuts spec))
                , ",\"ba\":"
                , list (map (keyText codeB) (rotAdds spec))
                , ",\"a\":"
                , anchors
                , "}"
                ]
        (said, raw) = sealed False render
        controllers = [(i, if s `elem` currentOnly then Nothing else elemIndex (commitment s) (rotPriorNext spec), s) | (i, s) <- zip [0 ..] (rotKeys spec), s `elem` rotSigners spec]
        receipts = zip [0 ..] (rotWitnesses spec)
     in Made (rotAid spec) said (map commitment (rotNext spec)) raw (raw <> attach big raw controllers receipts)

{- | The message with non-transferable receipt couples added behind its attachments: each witness named receipts the
event as one that leaves the set does, naming its key, since it has no position in the new set.
-}
alsoReceiptedBy :: [Word8] -> Made -> Made
alsoReceiptedBy [] made = made
alsoReceiptedBy seeds made = made{madeMessage = raw <> counter "-V" (BS.length body `div` 4) <> body}
  where
    raw = madeEvent made
    couple seed = keyText codeB seed <> "0B" <> BS.drop 2 (convertToBase Base64URLUnpadded (BS.pack [0, 0] <> signed raw seed))
    -- what follows the group counter of the attachments, then the couples' own group
    body = BS.drop (BS.length raw + 4) (madeMessage made) <> counter "-C" (length seeds) <> BS.concat (map couple seeds)

interaction :: Interaction -> Made
interaction spec =
    let render sizeText digestText _ =
            B8.concat
                [ "{\"v\":\"KERI10JSON"
                , sizeText
                , "_\",\"t\":\"ixn\",\"d\":\""
                , digestText
                , "\",\"i\":\""
                , ixnAid spec
                , "\",\"s\":\""
                , B8.pack (hexOf (ixnSn spec))
                , "\",\"p\":\""
                , ixnPrior spec
                , "\",\"a\":[]}"
                ]
        (said, raw) = sealed False render
        controllers = [(i, Just i, s) | (i, s) <- zip [0 ..] (ixnKeys spec), s `elem` ixnSigners spec]
     in Made (ixnAid spec) said (ixnNext spec) raw (raw <> attach False raw controllers [])

hexOf :: Int -> String
hexOf n = let s = showHex' n in s
  where
    showHex' 0 = "0"
    showHex' k = reverse (go k)
    go 0 = ""
    go k = ("0123456789abcdef" !! (k `mod` 16)) : go (k `div` 16)

-- | The messages one after the other, as an export is.
stream :: [Made] -> ByteString
stream = BS.concat . map madeMessage

{- | A signing rule as an event spells it: a count, the weights of one clause over the keys in order, or the spelling as
it is (a group of keys, keripy's nested weight, which the other two cannot spell).
-}
data Rule = Count Int | Weights [ByteString] | Raw ByteString

rule :: Rule -> ByteString
rule = \case
    Count n -> B8.pack ("\"" <> show n <> "\"")
    Weights weights -> list weights
    Raw spelling -> spelling
