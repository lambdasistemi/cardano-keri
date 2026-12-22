{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : KERI.EventLog.IndexedSignaturesSpec
Description : The reader admits the indexed signature codes keripy writes for a partial rotation (#917)

The GLEIF Root's witness answer is the corpus: its inception carries controller signatures of the small code @A@,
its rotations s 1 to 4 carry the big code @2A@ (the current index and the prior-next index, which differ in a partial
rotation), the small code @A@, and on s 3 one @B@ (the current list only). The file is committed with its source and
fetch date beside it (@gleif-root-witness.md@) and is never fetched by a test.

Every example reads the committed bytes. The mutated copies change one code or one index of an event the file holds,
so a refusal is the reader's judgement of that one thing.
-}
module KERI.EventLog.IndexedSignaturesSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.List (isInfixOf)
import KERI.EventLog.GleifRootAnswer (answer, replaceFirst)
import KERI.EventLog.Stream (
    EventHeader (..),
    isAsciiWhitespace,
    splitMessage,
    streamEvents,
    streamHeader,
    streamReceipts,
    streamSignatures,
 )
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

-- | The messages of a stream, each with the bytes it spans (event and attachments), up to the first that is not wanted.
spans :: ByteString -> Either String [ByteString]
spans stream
    | BS.all isAsciiWhitespace stream = Right []
    | otherwise = do
        (_, _, remaining) <- splitMessage stream
        let used = BS.length stream - BS.length remaining
        (BS.take used stream :) <$> spans remaining

-- | The five messages of the key event log: the inception and the rotations s 1 to 4.
keyEventLog :: ByteString -> IO [ByteString]
keyEventLog bytes = either fail (pure . take 5) (spans bytes)

refusalOf :: Either String a -> Maybe String
refusalOf = either Just (const Nothing)

spec :: Spec
spec = describe "#917 the indexed signature codes of a partial rotation" $ do
    describe "the GLEIF Root's key event log, as one of its witnesses answers" $ do
        it "reads as the inception and the rotations s 1 to 4: the codes A, 2A and B are admitted" $ do
            events <- answer >>= keyEventLog >>= either fail pure . streamEvents . BS.concat
            map (headerType . streamHeader) events `shouldBe` ["icp", "rot", "rot", "rot", "rot"]
            map (headerSequence . streamHeader) events `shouldBe` [0 .. 4]
        it "holds the current indices the code table gives each signature: A the one index, 2A its current index, B its only one" $ do
            events <- answer >>= keyEventLog >>= either fail pure . streamEvents . BS.concat
            let current event = map fst (streamSignatures event)
            map current events `shouldBe` [[0, 1, 2], [1, 2, 0], [1, 2, 0], [1, 2, 0, 1], [1, 2, 0]]
            map (map fst . streamReceipts) events `shouldBe` replicate 5 [0 .. 4]
        it "reads whole, its reply messages after the key event log not being key events" $ do
            events <- answer >>= either fail pure . streamEvents
            map (headerSequence . streamHeader) events `shouldBe` [0 .. 4]
        it "refuses a key event that follows a reply message" $ do
            bytes <- answer
            messages <- either fail pure (spans bytes)
            let (keyEvents, rest) = splitAt 5 messages
            reply <- case rest of
                first' : _ -> pure first'
                [] -> fail "the answer holds no reply message"
            rotation <- case drop 1 keyEvents of
                first' : _ -> pure first'
                [] -> fail "the answer holds no rotation"
            refusalOf (streamEvents (BS.concat (keyEvents <> [reply, rotation])))
                `shouldSatisfy` maybe False ("follows a reply message" `isInfixOf`)
    describe "an indexed signature code the reader does not read is refused by name, with the event that carries it" $ do
        mapM_
            ( \(code, name, replacement) ->
                it ("code " <> code <> " (" <> name <> ") on the rotation s 1") $ do
                    bytes <- answer
                    mutated <- replaceFirst "-AAD2AABAF" ("-AAD" <> replacement) bytes
                    let refused = refusalOf (streamEvents mutated)
                    refused `shouldSatisfy` maybe False ("rot s 1" `isInfixOf`)
                    refused `shouldSatisfy` maybe False ((code <> " ") `isInfixOf`)
                    refused `shouldSatisfy` maybe False (name `isInfixOf`)
                    refused `shouldSatisfy` maybe False (gleifAid `isInfixOf`)
            )
            [ ("2C", "ECDSA secp256k1", "2CABAF")
            , ("D", "ECDSA secp256k1", "DABAAA")
            , ("0B", "Ed448", "0BAAAA")
            , ("3A", "Ed448", "3AAAAAAA")
            ]
        it "the same code on the inception names the inception" $ do
            bytes <- answer
            mutated <- replaceFirst "-AADAA" "-AADDA" bytes
            refusalOf (streamEvents mutated) `shouldSatisfy` maybe False ("icp s 0" `isInfixOf`)
    describe "an index field that is not base 64" $
        it "is refused, naming the event with its identifier, the code and the field" $ do
            bytes <- answer
            mutated <- replaceFirst "-AAD2AABAF" "-AAD2AAB!F" bytes
            let refused = refusalOf (streamEvents mutated)
            refused `shouldSatisfy` maybe False ("rot s 1" `isInfixOf`)
            refused `shouldSatisfy` maybe False (gleifAid `isInfixOf`)
            refused `shouldSatisfy` maybe False ("2A" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("!F" `isInfixOf`)
    describe "the other index of a signature the current list alone carries" $
        it "is zero for 2B: a 2B that names a prior-next index is refused, naming the event and the code" $ do
            bytes <- answer
            mutated <- replaceFirst "-AAD2AABAF" "-AAD2BABAF" bytes
            let refused = refusalOf (streamEvents mutated)
            refused `shouldSatisfy` maybe False ("rot s 1" `isInfixOf`)
            refused `shouldSatisfy` maybe False ("2B" `isInfixOf`)
    describe "the committed answer" $
        it "is the bytes fetched and written down beside it" $ do
            bytes <- answer
            BS.length bytes `shouldBe` 10_639
            B8.unpack (BS.take 16 bytes) `shouldBe` "{\"v\":\"KERI10JSON"

-- | The identifier of the GLEIF Root, which every refusal of one of its events names.
gleifAid :: String
gleifAid = "EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2"
