{- |
Module      : Cardano.KERI.AID.Freshness.ReplySpec
Description : The keripy reply codec on the real replies (#731)

The codec reads the CESR stream of witness-signed key-state replies (@rpy@, route @\/ksn\/\<witness\>@, one
non-transferable receipt couple each), splits every reply into what the replies of one transaction share and what
differs, and rebuilds the exact signed bytes from the parts. The real replies are the two files of
@test\/keri-fixtures\/fixtures@ (a public preprod test identifier with six witnesses). Malformed input is refused with
a named error, never read leniently.
-}
module Cardano.KERI.AID.Freshness.ReplySpec (spec) where

import Cardano.KERI.AID.Checkpoint.Registration (qb64WitnessVerkey)
import Cardano.KERI.AID.Ed25519 (verifyEd25519)
import Cardano.KERI.AID.Freshness.MintVectors (MintRow (..), RowBody (..), mintRows)
import Cardano.KERI.AID.Freshness.MintVectorsSpec (signedOf)
import Cardano.KERI.AID.Freshness.Reply (
    AssembleError (..),
    CodecError (..),
    ReplyParts (..),
    SignedReply (..),
    assemble,
    parseStream,
    rebuildBody,
    splitReply,
 )
import Cardano.KERI.AID.Freshness.VectorsSpec (hex)
import Control.Monad (void)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Either (isRight, rights)
import Data.List (nub)
import Paths_cardano_keri (getDataFileName)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

load :: FilePath -> IO ByteString
load name = BS.readFile =<< getDataFileName ("test/keri-fixtures/fixtures/" <> name)

realReplies :: FilePath -> IO [SignedReply]
realReplies name = either (fail . show) pure . parseStream =<< load name

realRow :: MintRow
realRow = case [r | r <- mintRows, mrId r == "real_sn1_all_six"] of
    (r : _) -> r
    [] -> error "no row real_sn1_all_six"

first :: [a] -> a
first (x : _) = x
first [] = error "no element"

-- | The replace of the first occurrence of a fragment, to damage a body in a chosen place.
replaceOnce :: ByteString -> ByteString -> ByteString -> ByteString
replaceOnce from to body =
    let (before, rest) = BS.breakSubstring from body
     in if BS.null rest then error "fragment not in body" else before <> to <> BS.drop (BS.length from) rest

spec :: Spec
spec = describe "Keripy reply codec" $ do
    describe "the real replies of the state at sequence number 1 (six witnesses)" $ do
        it "parses six replies with a 64-byte signature each, the witness of the route as the signer" $ do
            rs <- realReplies "ksn-sn1.cesr"
            length rs `shouldBe` 6
            mapM_ (\r -> BS.length (srSignature r) `shouldBe` 64) rs
            length (nub (map srWitness rs)) `shouldBe` 6
        it "verifies every signature with the key its witness text names" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let row = realRow
            map srBody rs `shouldBe` map srBody (signedOf row)
            mapM_
                ( \(r, b) -> do
                    qb64WitnessVerkey (hex (rbWitnessKey b)) `shouldBe` srWitness r
                    verifyEd25519 (hex (rbWitnessKey b)) (srBody r) (srSignature r) `shouldBe` True
                )
                (zip rs (mrBodies row))
        it "rebuilds every body byte for byte from the identifier, the shared facts and its own parts" $ do
            rs <- realReplies "ksn-sn1.cesr"
            mapM_
                ( \r -> case splitReply r of
                    Right (aid, carried, parts) -> rebuildBody aid carried parts `shouldBe` srBody r
                    Left e -> fail (show e)
                )
                rs
        it "finds the same facts in all six replies and different per-reply parts" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let split = rights (map splitReply rs)
            length split `shouldBe` 6
            length (nub [(aid, c) | (aid, c, _) <- split]) `shouldBe` 1
            length (nub [rpSaid p | (_, _, p) <- split]) `shouldBe` 6
    describe "the real replies of the earlier state (sequence number 0)" $
        it "parses and rebuilds, and carries other facts than the later state" $ do
            old <- realReplies "ksn-sn0.cesr"
            new <- realReplies "ksn-sn1.cesr"
            let facts = fmap (\(_, c, _) -> c) . splitReply . first
            facts old `shouldSatisfy` isRight
            facts old `shouldSatisfy` (/= facts new)
    describe "assembling a transaction's replies" $ do
        it "gives the redeemer parts of the real replies, in list position order" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let row = realRow
            fmap (\(_, _, ps) -> map rpPosition ps) (assemble (map hex (mrListed row)) rs) `shouldBe` Right [0 .. 5]
        it "refuses a reply whose witness the checkpoint does not list" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let row = realRow
            void (assemble (map hex (drop 1 (mrListed row))) rs) `shouldBe` Left WitnessNotListed
        it "refuses the same witness twice" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let row = realRow
            void (assemble (map hex (mrListed row)) (take 1 rs <> take 1 rs)) `shouldBe` Left SameWitnessTwice
        it "refuses replies that state different facts" $ do
            new <- realReplies "ksn-sn1.cesr"
            old <- realReplies "ksn-sn0.cesr"
            let row = realRow
            void (assemble (map hex (mrListed row)) (take 1 new <> drop 1 old)) `shouldBe` Left RepliesDisagree
        it "refuses no replies" $
            void (assemble [] []) `shouldBe` Left NoRepliesToAssemble
    describe "malformed input is refused with a named error" $ do
        it "a stream that does not start with a keripy version string" $
            parseStream "not a reply" `shouldBe` Left BadVersionString
        it "a body cut short" $ do
            raw <- load "ksn-sn1.cesr"
            parseStream (BS.take 400 raw) `shouldBe` Left TruncatedBody
        it "a receipt couple cut short" $ do
            raw <- load "ksn-sn1.cesr"
            parseStream (BS.take 1000 raw) `shouldBe` Left TruncatedReceipt
        it "a counter that is not one non-transferable receipt couple" $ do
            raw <- load "ksn-sn1.cesr"
            parseStream (replaceOnce "-CAB" "-CAC" raw) `shouldBe` Left BadReceiptCounter
        it "a signature that is not an Ed25519 signature text" $ do
            raw <- load "ksn-sn1.cesr"
            parseStream (replaceOnce "0BCz1QB" "0ACz1QB" raw) `shouldBe` Left BadSignature
        it "a witness text that is not a non-transferable key" $ do
            raw <- load "ksn-sn1.cesr"
            parseStream (replaceOnce "-CABBEvUx" "-CABDEvUx" raw) `shouldBe` Left BadVerfer
    describe "no byte of untrusted input reaches a partial operation" $ do
        it "refuses a one-character quoted field" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let r = first rs
                (before, afterOpen) = BS.breakSubstring "\"k\":[" (srBody r)
                (_, afterList) = BS.breakSubstring "],\"nt\"" afterOpen
            splitReply r{srBody = before <> "\"k\":[\"" <> afterList} `shouldBe` Left NotKeripyLayout
        it "refuses every truncation and every one-byte deletion of a real body, with an error and no exception" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let body = srBody (first rs)
                bad = [n | n <- [0 .. BS.length body - 1], isRight (splitReply (first rs){srBody = BS.take n body})]
                deleted = [i | i <- [0 .. BS.length body - 1], isRight (splitReply (first rs){srBody = BS.take i body <> BS.drop (i + 1) body})]
            bad `shouldBe` []
            deleted `shouldBe` []
        it "reads only whole replies of a truncated real stream (every other prefix is an error, never an exception)" $ do
            raw <- load "ksn-sn1.cesr"
            [n | n <- [1 .. BS.length raw - 1], isRight (parseStream (BS.take n raw))] `shouldBe` [1073, 2146 .. BS.length raw - 1]
    describe "a body that is not keripy's layout is not rebuilt" $ do
        it "fields in another order" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let r = first rs
                swapped = replaceOnce "\"kt\":\"1\",\"k\":[" "\"k\":[" (srBody r)
            splitReply r{srBody = swapped} `shouldBe` Left NotKeripyLayout
        it "white space between fields" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let r = first rs
            splitReply r{srBody = replaceOnce "\"t\":\"rpy\"," "\"t\":\"rpy\", " (srBody r)} `shouldBe` Left NotKeripyLayout
        it "a route that is not the key-state route" $ do
            rs <- realReplies "ksn-sn1.cesr"
            let r = first rs
            splitReply r{srBody = replaceOnce "\"r\":\"/ksn/" "\"r\":\"/ksx/" (srBody r)} `shouldBe` Left NotKeripyLayout
    describe "every row that keeps its signed replies" $
        it "rebuilds each body from the parts the codec finds in it" $
            sequence_
                [ case splitReply s of
                    Right (aid, carried, parts) -> rebuildBody aid carried parts `shouldBe` srBody s
                    Left e -> fail (mrId r <> ": " <> show e)
                | r <- mintRows
                , s <- signedOf r
                ]
