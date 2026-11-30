{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.WrongCommitmentRotation
Description : A rotation export that is signed and witnessed in full and reveals keys no commitment names

The matched export (an inception and its first rotation) is the positive. This module makes its negative: the
same inception, and a rotation of it whose current keys are other keys than the inception's next-key commitments
name. Everything else is as a controller's tool writes it: the event's own digest is the blake3 digest of the
event with its digest field dressed, the version string states the event's size, every controller key signed the
event and the witnesses the rotation adds receipted it, in the indexed signature spelling of the stream. The
controller's keys and the witnesses are derived from fixed seeds, so the export is the same each time it is made.

The previous next-key commitment is therefore the only thing the export fails: the signatures and the receipts
verify over the exact event bytes (the tests check them independently of the importer).
-}
module Cardano.KERI.Deployment.WrongCommitmentRotation (
    wrongCommitmentRotation,
    controllerPublics,
    witnessPublics,
    controllerSeeds,
    witnessSeeds,
) where

import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Qualified (codeB, codeD, codeE, qualify)
import Crypto.Error (CryptoFailable (..))
import Crypto.PubKey.Ed25519 qualified as Ed
import Data.ByteArray (convert)
import Data.ByteArray.Encoding (Base (Base16, Base64URLUnpadded), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8

-- | The seeds of the five current keys the rotation reveals.
controllerSeeds :: [ByteString]
controllerSeeds = [BS.replicate 32 (0x40 + n) | n <- [0 .. 4]]

-- | The seeds of the three witnesses the rotation adds.
witnessSeeds :: [ByteString]
witnessSeeds = [BS.replicate 32 (0x60 + n) | n <- [0 .. 2]]

secretOf :: ByteString -> Either String (Ed.SecretKey, Ed.PublicKey)
secretOf seed = case Ed.secretKey seed of
    CryptoPassed secret -> Right (secret, Ed.toPublic secret)
    CryptoFailed failure -> Left ("seed refused: " <> show failure)

-- | The indexed signature spelling of the stream: code @A@, the index, then the 86 characters of the signature.
indexedSignature :: Int -> ByteString -> ByteString
indexedSignature index signature =
    B8.singleton 'A' <> B8.singleton (digit index) <> BS.drop 2 (convertToBase Base64URLUnpadded (BS.pack [0, 0] <> signature))

digit :: Int -> Char
digit n = (['A' .. 'Z'] <> ['a' .. 'z'] <> ['0' .. '9'] <> "-_") !! n

counter :: ByteString -> Int -> ByteString
counter code n = code <> B8.pack [digit (n `div` 64), digit (n `mod` 64)]

{- | The negative export of a matched export: its inception message as it is, and the rotation that reveals other
keys, cuts the inception's witnesses and adds the three of 'witnessSeeds'.
-}
wrongCommitmentRotation :: ByteString -> Either String ByteString
wrongCommitmentRotation matched = do
    let marker = "{\"v\":\"KERI10JSON"
        (inceptionMessage, rotationMessage) = splitAtSecond marker matched
    if BS.null rotationMessage then Left "the export has no rotation" else Right ()
    let inceptionRaw = BS.take (sizeOf inceptionMessage) inceptionMessage
        aid = valueOf "i" inceptionRaw
        priorDigest = aid
        oldWitnesses = arrayOf "b" inceptionRaw
        nextCommitments = arrayOf "n" (BS.take (sizeOf rotationMessage) rotationMessage)
    controllers <- traverse secretOf controllerSeeds
    witnesses <- traverse secretOf witnessSeeds
    let keyText code = qualify code . convert
        currentKeys = [keyText codeD public | (_, public) <- controllers]
        addedWitnesses = [keyText codeB public | (_, public) <- witnesses]
        event sizeText said =
            B8.concat
                [ "{\"v\":\"KERI10JSON"
                , sizeText
                , "_\",\"t\":\"rot\",\"d\":\""
                , said
                , "\",\"i\":\""
                , aid
                , "\",\"s\":\"1\",\"p\":\""
                , priorDigest
                , "\",\"kt\":\"2\",\"k\":"
                , list currentKeys
                , ",\"nt\":\"2\",\"n\":"
                , list nextCommitments
                , ",\"bt\":\"2\",\"br\":"
                , list oldWitnesses
                , ",\"ba\":"
                , list addedWitnesses
                , ",\"a\":[]}"
                ]
        dummy = B8.replicate 44 '#'
        size = BS.length (event "000000" dummy)
        versionSize = B8.pack (hex6 size)
        digest = qualify codeE (blake3Hash (event versionSize dummy))
        raw = event versionSize digest
        controllerGroup = counter "-A" 5 <> BS.concat [indexedSignature i (convert (Ed.sign secret public raw)) | (i, (secret, public)) <- zip [0 ..] controllers]
        witnessGroup = counter "-B" 3 <> BS.concat [indexedSignature i (convert (Ed.sign secret public raw)) | (i, (secret, public)) <- zip [0 ..] witnesses]
        attachments = controllerGroup <> witnessGroup
    pure (inceptionMessage <> raw <> counter "-V" (BS.length attachments `div` 4) <> attachments)
  where
    list values = "[" <> BS.intercalate "," [B8.concat ["\"", v, "\""] | v <- values] <> "]"

-- | Everything before the second message of the stream, and the second message with what follows.
splitAtSecond :: ByteString -> ByteString -> (ByteString, ByteString)
splitAtSecond marker stream =
    let (first, rest) = BS.breakSubstring marker (BS.drop (BS.length marker) stream)
     in (BS.take (BS.length marker) stream <> first, rest)

-- | The size the version string of the event at the start of the bytes states.
sizeOf :: ByteString -> Int
sizeOf message = read ("0x" <> B8.unpack (BS.take 6 (BS.drop 16 message)))

hex6 :: Int -> String
hex6 n = let s = B8.unpack (convertToBase Base16 (BS.pack [fromIntegral (n `div` 65536), fromIntegral (n `div` 256), fromIntegral n])) in s

-- | The text value of a field of the compact JSON event.
valueOf :: ByteString -> ByteString -> ByteString
valueOf field raw =
    let marker = "\"" <> field <> "\":\""
        (_, rest) = BS.breakSubstring marker raw
     in BS.takeWhile (/= 0x22) (BS.drop (BS.length marker) rest)

-- | The text values of an array field of the compact JSON event.
arrayOf :: ByteString -> ByteString -> [ByteString]
arrayOf field raw =
    let marker = "\"" <> field <> "\":["
        (_, rest) = BS.breakSubstring marker raw
        body = BS.takeWhile (/= 0x5d) (BS.drop (BS.length marker) rest)
     in [BS.filter (/= 0x22) item | item <- B8.split ',' body, not (BS.null item)]

-- | The public keys of the seeds, in order.
controllerPublics, witnessPublics :: [ByteString]
controllerPublics = [convert (Ed.toPublic secret) | seed <- controllerSeeds, Right (secret, _) <- [secretOf seed]]
witnessPublics = [convert (Ed.toPublic secret) | seed <- witnessSeeds, Right (secret, _) <- [secretOf seed]]
