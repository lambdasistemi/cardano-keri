{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.AttestationReplies
Description : Witness-signed key-state replies made from seeds a test holds (#731)

A witness answers a key-state request with a keripy @rpy@ on route @\/ksn\/\<witness\>@, signed by its non-transferable key
as the exact bytes of the body; the answer follows its body in a CESR stream as one receipt couple. The registered
witnesses of the journeys are named by a seed (a seed byte of "Cardano.KERI.Deployment.KelFixtures", or the 32 bytes of a
fixture), so their replies can be produced here for any state of an identifier whose facts a test states in keripy's own
spelling.

The facts are written here from the text the inception was made from, never read back from a library reader.
-}
module Cardano.KERI.Deployment.AttestationReplies (
    State (..),
    stateOfInception,
    stateOfEvent,
    replyStream,
    replyStreamOfSeed,
    witnessText,
    witnessTextOfSeed,
) where

import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Freshness.Mint (dateText)
import Cardano.KERI.AID.Freshness.Reply (Carried (..), ReplyParts (..), rebuildBody)
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rule (..), commitment, keyText)
import Crypto.Error (CryptoFailable (..))
import Crypto.PubKey.Ed25519 qualified as Ed
import Data.Aeson (Value (..), encode)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray (convert)
import Data.ByteArray.Encoding (Base (Base64URLUnpadded), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Foldable (toList)
import Data.Maybe (fromMaybe)
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import KERI.CESR.Qualified (codeB, codeD, codeE, qualify)

-- | The key state of an identifier as a witness reports it, in keripy's own spelling.
data State = State
    { stAid :: ByteString
    , stCarried :: Carried
    }

{- | The state a witnessed inception leaves, from the text the inception was made from. The threshold texts are the quoted
hexadecimal counts keripy writes.
-}
stateOfInception :: Inception -> Made -> State
stateOfInception spec made =
    State
        { stAid = madeAid made
        , stCarried =
            Carried
                { cdS = "0"
                , cdP = ""
                , cdD = madeDigest made
                , cdEt = "icp"
                , cdKt = thresholdOf (icpThreshold spec)
                , cdK = map (keyText codeD) (icpKeys spec)
                , cdNt = thresholdOf (icpNextThreshold spec)
                , cdN = map commitment (icpNext spec)
                , cdBt = B8.pack (show (icpToad spec))
                , cdB = map witnessText (icpWitnesses spec)
                , cdC = ""
                , cdEeS = "0"
                , cdEeD = madeDigest made
                , cdBr = ""
                , cdBa = ""
                , cdDi = ""
                }
        }
  where
    thresholdOf = \case
        Count n -> B8.pack ("\"" <> show n <> "\"")
        Weights weights -> "[" <> BS.intercalate "," [B8.concat ["\"", w, "\""] | w <- weights] <> "]"
        Raw spelling -> spelling

{- | The state an inception event leaves, from its key event dictionary (the fields @d@, @i@, @kt@, @k@, @nt@, @n@, @bt@, @b@ as the event
states them): nothing but the event's own text.
-}
stateOfEvent :: Value -> Either String State
stateOfEvent (Object ked) = do
    said <- textOf "d"
    aid <- textOf "i"
    kt <- jsonOf "kt"
    k <- listOf "k"
    nt <- jsonOf "nt"
    n <- listOf "n"
    bt <- textOf "bt"
    b <- listOf "b"
    pure
        State
            { stAid = aid
            , stCarried =
                Carried
                    { cdS = "0"
                    , cdP = ""
                    , cdD = said
                    , cdEt = "icp"
                    , cdKt = kt
                    , cdK = k
                    , cdNt = nt
                    , cdN = n
                    , cdBt = bt
                    , cdB = b
                    , cdC = ""
                    , cdEeS = "0"
                    , cdEeD = said
                    , cdBr = ""
                    , cdBa = ""
                    , cdDi = ""
                    }
            }
  where
    field name = maybe (Left (name <> " is missing from the event")) Right (KeyMap.lookup (Key.fromString name) ked)
    textOf name =
        field name >>= \case
            String t -> Right (TE.encodeUtf8 t)
            _ -> Left (name <> " is not a text")
    jsonOf name = BL.toStrict . encode <$> field name
    listOf name =
        field name >>= \case
            Array items -> traverse (\case String t -> Right (TE.encodeUtf8 t); _ -> Left (name <> " holds a non-text")) (toList items)
            _ -> Left (name <> " is not a list")
stateOfEvent _ = Left "the event is not a dictionary"

-- | The qualified text of a witness named by a seed byte, as the route of its reply and the checkpoint's list spell it.
witnessText :: Word8 -> ByteString
witnessText = keyText codeB

secretOfSeed :: ByteString -> Ed.SecretKey
secretOfSeed seed = case Ed.secretKey seed of
    CryptoPassed secret -> secret
    CryptoFailed failure -> error ("seed refused: " <> show failure)

-- | The qualified text of a witness named by its 32-byte seed.
witnessTextOfSeed :: ByteString -> ByteString
witnessTextOfSeed seed = qualify codeB (convert (Ed.toPublic (secretOfSeed seed)))

{- | One witness's reply for a state, answered at a date in POSIX milliseconds (the microseconds zero), the state first seen by the
witness at another: the CESR stream of the body and its receipt couple.
-}
replyStream :: State -> Word8 -> Integer -> Integer -> ByteString
replyStream state witness = replyStreamOfSeed state (BS.replicate 32 witness)

-- | The same for a witness named by its 32-byte seed.
replyStreamOfSeed :: State -> ByteString -> Integer -> Integer -> ByteString
replyStreamOfSeed State{stAid, stCarried} seed answeredMs firstSeenMs =
    body <> "-CAB" <> verfer <> cigar
  where
    text ms = fromMaybe (error "a date outside the years the replies spell") (dateText ms)
    verfer = witnessTextOfSeed seed
    parts =
        ReplyParts
            { rpPosition = 0
            , rpWitness = verfer
            , rpSaid = qualify codeE (blake3Hash (B8.pack ("reply:" <> show seed <> ":" <> show answeredMs)))
            , rpDt = text answeredMs
            , rpF = "0"
            , rpAdt = text firstSeenMs
            , rpSignature = BS.empty
            }
    body = rebuildBody stAid stCarried parts
    secret = secretOfSeed seed
    signature = convert (Ed.sign secret (Ed.toPublic secret) body) :: ByteString
    cigar = convertToBase Base64URLUnpadded (BS.pack [0xd0, 0x10] <> signature)
