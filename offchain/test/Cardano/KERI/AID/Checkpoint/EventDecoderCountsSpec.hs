{- |
Module      : Cardano.KERI.AID.Checkpoint.EventDecoderCountsSpec
Description : a JSON number is a spelling of a count, in the four count fields only

keripy admits a sequence number, a threshold or a witness threshold written as a JSON number. The decoder keeps such a value as its
decimal digits and names the field in 'deeNumbers'; a number in any other field (the digest, the identifier, the keys, the next
digests, the witnesses, the configuration traits and the anchors, which an inception holds as arrays and strings) is a shape error, as
it was before numbers were read at all.
-}
module Cardano.KERI.AID.Checkpoint.EventDecoderCountsSpec (spec) where

import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
    EventDecodeError (..),
    decodeEstablishmentEvent,
 )
import Cardano.KERI.AID.Checkpoint.Registration (hex6)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Maybe (fromMaybe)
import Test.Hspec (Spec, describe, it, shouldBe)

-- | An inception whose fields are the ones given: the member names in the order of the schema, each with its value text as written.
inceptionWith :: [(ByteString, ByteString)] -> ByteString
inceptionWith overrides = BS.take 16 sized <> hex6 (BS.length sized) <> BS.drop 22 sized
  where
    said = B8.replicate 44 'E'
    key = "D" <> B8.replicate 43 'K'
    defaults =
        [ ("v", "\"KERI10JSON000000_\"")
        , ("t", "\"icp\"")
        , ("d", "\"" <> said <> "\"")
        , ("i", "\"" <> said <> "\"")
        , ("s", "\"0\"")
        , ("kt", "\"1\"")
        , ("k", "[\"" <> key <> "\"]")
        , ("nt", "\"0\"")
        , ("n", "[]")
        , ("bt", "\"0\"")
        , ("b", "[]")
        , ("c", "[]")
        , ("a", "[]")
        ]
    fields = [(name, fromMaybe value (lookup name overrides)) | (name, value) <- defaults]
    sized = "{" <> BS.intercalate "," ["\"" <> name <> "\":" <> value | (name, value) <- fields] <> "}"

spec :: Spec
spec = describe "a JSON number in an establishment event" $ do
    it "is read as a count in the four count fields, and the fields are named" $
        fmap deeNumbers (decodeEstablishmentEvent (inceptionWith [("s", "0"), ("kt", "1"), ("nt", "0"), ("bt", "0")]))
            `shouldBe` Right ["s", "kt", "nt", "bt"]
    it "names no field when the counts are strings" $
        fmap deeNumbers (decodeEstablishmentEvent (inceptionWith [])) `shouldBe` Right []
    it "keeps the digits of a number as its spelling" $
        fmap deeKt (decodeEstablishmentEvent (inceptionWith [("kt", "12")])) `shouldBe` Right "12"
    describe "is a shape error in every other field" $
        mapM_
            ( \name ->
                it (B8.unpack name) $
                    decodeEstablishmentEvent (inceptionWith [(name, "7")]) `shouldBe` Left ErrValueShape
            )
            ["d", "i", "k", "n", "b", "c", "a", "t"]
