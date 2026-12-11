{- |
Module      : Cardano.KERI.AID.Checkpoint.EventBoundSpec
Description : The 2,048-byte size bound of the establishment-event decoder

Sizes 1 to 2,048 pass the size check; 0 and 2,049 are refused with 'ErrLengthBound'. The real 1,050-byte group inception and the
1,181-byte GLEIF Root inception decode. The padded events keep the honest event's fields and grow only the anchor.
-}
module Cardano.KERI.AID.Checkpoint.EventBoundSpec (spec) where

import Cardano.KERI.AID.Checkpoint.EventDecoder (
    DecodedEstablishmentEvent (..),
    EventDecodeError (..),
    decodeEstablishmentEvent,
    maxEventSize,
 )
import Cardano.KERI.AID.Checkpoint.PaddedEvent (padAnchor)
import Control.Monad (void)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

load :: FilePath -> IO ByteString
load name = getDataFileName ("test/keri-fixtures/fixtures/" <> name) >>= BS.readFile

isRight' :: Either a b -> Bool
isRight' = either (const False) (const True)

spec :: Spec
spec = describe "the establishment-event size bound" $ do
    it "is two chunks, 2,048 bytes" $
        maxEventSize `shouldBe` 2048
    it "passes sizes up to the bound" $ do
        group <- load "group-2of3-12-witnesses.icp"
        mapM_
            (\size -> decodeEstablishmentEvent (padAnchor size group) `shouldSatisfy` isRight')
            [1052, 1100, 1500, 2047, 2048]
    it "refuses 2,049 bytes with the length error" $ do
        group <- load "group-2of3-12-witnesses.icp"
        void (decodeEstablishmentEvent (padAnchor 2049 group))
            `shouldBe` Left ErrLengthBound
    it "refuses the empty event with the length error" $
        void (decodeEstablishmentEvent "") `shouldBe` Left ErrLengthBound
    it "refuses an event far over the bound with the length error" $
        void (decodeEstablishmentEvent (BS.replicate 5000 123))
            `shouldBe` Left ErrLengthBound
    it "decodes the 1,050-byte group inception" $ do
        group <- load "group-2of3-12-witnesses.icp"
        BS.length group `shouldBe` 1050
        fmap deeAid (decodeEstablishmentEvent group)
            `shouldBe` Right "EBT_97p1V4wph6vAWfZHW9Vny3UmSEVvR72EJjixs4Q5"
    it "decodes the 1,181-byte GLEIF Root inception" $ do
        gleif <- load "gleif-root.icp"
        BS.length gleif `shouldBe` 1181
        fmap deeAid (decodeEstablishmentEvent gleif)
            `shouldBe` Right "EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2"
