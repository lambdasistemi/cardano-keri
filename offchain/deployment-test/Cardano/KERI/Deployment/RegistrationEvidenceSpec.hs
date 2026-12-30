{- |
Module      : Cardano.KERI.Deployment.RegistrationEvidenceSpec
Description : The offset-free registration evidence, built from signed bytes alone

Three inceptions of an independent structural reference (a key-derived prefix
whose digest differs from its identifier, a self-addressing prefix with a
three-signature quorum, and the two-key positive) and the keripy prefix cases
the model admits go through the production builder, the hash-proof redeemers,
the qualified live datum and the registration predicate. The controls change
one datum field, the spelling of the sequence number or the signed bytes, and
require the named refusal.
-}
module Cardano.KERI.Deployment.RegistrationEvidenceSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    DatumError (..),
    KeyMaterial (..),
    KeyStateView (..),
    QualifiedIdentity (..),
    checkpointDatumFromData,
    checkpointDatumToData,
    identitySpelling,
    liveOfInception,
 )
import Cardano.KERI.AID.Checkpoint.InceptionPrefix (PrefixKind (..))
import Cardano.KERI.AID.Checkpoint.Registration (
    DeploymentContext (..),
    InceptionError (..),
    RegistrationError (..),
    RegistrationEvidence (..),
    proofTokenName,
    registrationPredicate,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), ThresholdError (..), Weight (..))
import Cardano.KERI.AID.Checkpoint.Wire (
    hashProofBurnData,
    hashProofMintData,
    registrationEvidenceData,
 )
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.ReferenceInception (
    Reference (..),
    exportOf,
    futureCaseExport,
    loadReferences,
    pick,
    prefixCaseExport,
    respell,
 )
import Cardano.KERI.Deployment.Registry.Chain (exportKey)
import Control.Monad ((>=>))
import Data.ByteString qualified as BS
import Data.Either (isLeft)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import KERI.CESR (qb64Aid)
import PlutusCore.Data (Data (..))
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "offset-free registration evidence" $ do
    describe "the reference inceptions through the production builder" $ do
        it "builds the three-field evidence, the proof name and the redeemers the reference states" $ do
            refs <- loadReferences
            mapM_ checkReference refs
        it "keeps the identifier and the event's own digest apart for a key-derived prefix" $ do
            refs <- loadReferences
            export <- exportOf (pick "I01" refs)
            inceptionKind export `shouldBe` BasicPrefix True
            BS.length (inceptionDigest export) `shouldBe` 32
            (cdCesrAid (inceptionDatum export) == inceptionDigest export) `shouldBe` False
        it "binds a self-addressing prefix to the digest of its own event" $ do
            refs <- loadReferences
            export <- exportOf (pick "I02" refs)
            inceptionKind export `shouldBe` SelfAddressingPrefix
            cdCesrAid (inceptionDatum export) `shouldBe` inceptionDigest export
        it "accepts each reference inception under the registration predicate" $ do
            refs <- loadReferences
            mapM_ (exportOf >=> accepted) refs
    describe "the request key, the datum identity and the stored keys are the signed qualified spelling" $ do
        let spelled name expectedAid expectedKeys = it name $ do
                refs <- loadReferences
                export <- exportOf (pick (T.pack name) refs)
                exportKey export `shouldBe` TE.encodeUtf8 expectedAid
                case liveOfInception "refund" 7 (inceptionDatum export) (inceptionQualified export) of
                    CheckpointLive{lvAid, lvKeys} -> do
                        lvAid `shouldBe` TE.encodeUtf8 expectedAid
                        kmCurKeys lvKeys `shouldBe` map TE.encodeUtf8 expectedKeys
                    _ -> fail "a live datum was expected"
        spelled "I01" "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ" ["DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"]
        spelled
            "I02"
            "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
            [ "DNFWz8AsxHPcZFy7tIswi1cYEG96zmZQVkdz8gQIdzIL"
            , "DCtQH-bOQ4L7ywz_P_uuT_pSKAWce7H6PB_sKuy7b3_R"
            , "DHsjDyW82DiCth5DZhxzn_zJ7PeOPpTFW3zJ-FLXbD09"
            ]
        it "B empty keeps the B code of its key and its identifier, apart from its own SAID" $ do
            export <- prefixCaseExport "B empty"
            let aid = "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
            exportKey export `shouldBe` aid
            qiCurKeys (inceptionQualified export) `shouldBe` [aid]
            qb64Aid (inceptionDigest export) `shouldBe` "EIgvoqHwq-DpO8FStujY-u5MDe1JjChiQssTtgBG208B"
            inceptionKind export `shouldBe` BasicPrefix False
    describe "the model admits the empty and zero future declarations of the keripy cases" $
        mapM_
            ( \label -> it (T.unpack label <> " is accepted by the predicate") $ do
                export <- prefixCaseExport label
                accepted export
            )
            ["B empty", "D empty", "D next", "D seal", "E digest", "D zero next with digest"]
    describe "the weighted future declarations of draft #600, on keripy's signed inceptions " $ do
        let signed label = do
                export <- futureCaseExport label
                pure (export, reEventBytes (inceptionEvidence export))
        it "admits a signed literal 2/4 + 2/4 clause over two commitments, keeping the signed bytes and both commitments in order" $ do
            (export, bytes) <- signed "D next unreduced"
            accepted export
            ("\"nt\":[\"2/4\",\"2/4\"]" `BS.isInfixOf` bytes) `shouldBe` True
            length (cdNextKeys (inceptionDatum export)) `shouldBe` 2
        it "admits [[1],[1]] over three commitments, keeping all three in order" $ do
            (export, bytes) <- signed "D next partial coverage"
            accepted export
            ("\"nt\":[[\"1\"],[\"1\"]]" `BS.isInfixOf` bytes) `shouldBe` True
            length (cdNextKeys (inceptionDatum export)) `shouldBe` 3
        it "keeps admitting the reduced clause and the numeric zero" $ do
            futureCaseExport "D next exact one" >>= accepted
            prefixCaseExport "D zero next with digest" >>= accepted
        -- draft #600 at ce10e471, CardanoKeri.Application.InceptionPrefix.verify: the datum's key state
        -- must equal the signed event's key state (decide (keys = e.keyState)), and Fraction derives
        -- DecidableEq: the pairs are compared as pairs, so a signed 2/4 is not a datum 1/2.
        let withNext label next = do
                export <- futureCaseExport label
                pure
                    ( registrationPredicateOver
                        context
                        (inceptionQualified export)
                        ((inceptionDatum export){cdNextThreshold = Weighted next})
                        1_007_000_000
                        (inceptionEvidence export)
                    )
        it "refuses a datum that carries 1/2 + 1/2 for the signed 2/4 + 2/4, at the next threshold" $
            withNext "D next unreduced" [[Weight 1 2, Weight 1 2]] >>= (`shouldBe` Left R6EventNotCanonical)
        it "refuses a datum that carries 2/4 + 2/4 for the signed 1/2 + 1/2, at the next threshold" $
            withNext "D next exact one" [[Weight 2 4, Weight 2 4]] >>= (`shouldBe` Left R6EventNotCanonical)
        it "refuses a datum that carries 2/2 and 2/2 for the signed 1 and 1, at the next threshold" $
            withNext "D next partial coverage" [[Weight 2 2], [Weight 2 2]] >>= (`shouldBe` Left R6EventNotCanonical)
        it "keeps admitting the datum that carries the signed pairs literally" $ do
            withNext "D next unreduced" [[Weight 2 4, Weight 2 4]] >>= (`shouldBe` Right ())
            withNext "D next exact one" [[Weight 1 2, Weight 1 2]] >>= (`shouldBe` Right ())
            withNext "D next partial coverage" [[Weight 1 1], [Weight 1 1]] >>= (`shouldBe` Right ())
        let refusedAtR4 label = it ("refuses " <> T.unpack label <> " at the inception rule") $ do
                export <- futureCaseExport label
                case registrationPredicateOver
                    context
                    (inceptionQualified export)
                    (inceptionDatum export)
                    1_007_000_000
                    (inceptionEvidence export) of
                    Left (R4InceptionInvalid (InceptionIllFormed (NextIllFormed _))) -> pure ()
                    result -> fail ("a refusal of the next declaration was expected: " <> show result)
        mapM_ refusedAtR4 ["D next below one", "D weighted next without commitments", "D next second clause below one"]
    describe "the nested weights on keripy's signed inceptions, through the booking builder and the datum round trip" $ do
        let nestedLabel = "D next nested exact one"
            halfFraction = Constr 0 [I 1, I 2]
            -- the interface's Data for the signed ["1/2",{"1/2":["1/2","1/2"]}]: the flat weight, then the group
            expectedNext =
                Constr 1 [List [List [halfFraction, Constr 1 [halfFraction, List [halfFraction, halfFraction]]]]]
            nextWith next export =
                registrationPredicateOver
                    context
                    (inceptionQualified export)
                    ((inceptionDatum export){cdNextThreshold = Weighted next})
                    1_007_000_000
                    (inceptionEvidence export)
            contains needle tree
                | tree == needle = True
                | otherwise = case tree of
                    Constr _ xs -> any (contains needle) xs
                    List xs -> any (contains needle) xs
                    Map kvs -> any (\(k, v) -> contains needle k || contains needle v) kvs
                    _ -> False
        it "carries the literal signed bytes, the group in its signed place, and the commitments in their order" $ do
            export <- futureCaseExport nestedLabel
            let bytes = reEventBytes (inceptionEvidence export)
            ("\"nt\":[\"1/2\",{\"1/2\":[\"1/2\",\"1/2\"]}]" `BS.isInfixOf` bytes) `shouldBe` True
            cdNextThreshold (inceptionDatum export)
                `shouldBe` Weighted [[Weight 1 2, GroupWeight (1, 2) [(1, 2), (1, 2)]]]
            length (cdNextKeys (inceptionDatum export)) `shouldBe` 3
            -- the commitments are the signed n, in order: each appears in the signed bytes after the one before it
            let positions = [BS.length (fst (BS.breakSubstring (qb64Aid c) bytes)) | c <- cdNextKeys (inceptionDatum export)]
            zipWith (<) positions (drop 1 positions) `shouldBe` [True, True]
        it "is admitted by the registration predicate, which rebuilds the signed event from the datum's spellings" $
            futureCaseExport nestedLabel >>= accepted
        it "keeps that Data through the live datum's round trip" $ do
            export <- futureCaseExport nestedLabel
            case liveOfInception "refund" 7 (inceptionDatum export) (inceptionQualified export) of
                live@CheckpointLive{lvKeys} -> do
                    kmNextThreshold lvKeys `shouldBe` cdNextThreshold (inceptionDatum export)
                    let encoded = checkpointDatumToData (V2 live)
                    contains expectedNext encoded `shouldBe` True
                    checkpointDatumFromData encoded `shouldBe` Just (V2 live)
                _ -> fail "a live datum was expected"
        it "refuses a datum whose group is not where the event signed it, whose outer fraction is another, or whose members are fewer" $ do
            export <- futureCaseExport nestedLabel
            nextWith [[GroupWeight (1, 2) [(1, 2), (1, 2)], Weight 1 2]] export `shouldBe` Left R6EventNotCanonical
            nextWith [[Weight 1 2, GroupWeight (1, 1) [(1, 2), (1, 2)]]] export `shouldBe` Left R6EventNotCanonical
            nextWith [[Weight 1 2, GroupWeight (1, 2) [(1, 2)]]] export `shouldSatisfy` isLeft
            nextWith [[Weight 1 2, Weight 1 2, Weight 1 2]] export `shouldBe` Left R6EventNotCanonical
        it "keeps admitting the datum that carries the signed group literally (the control of the refusals)" $
            futureCaseExport nestedLabel >>= \export -> nextWith [[Weight 1 2, GroupWeight (1, 2) [(1, 2), (1, 2)]]] export `shouldBe` Right ()
        it "refuses keripy's D next inner below one at the inception rule, by the group that cannot earn its outer weight" $ do
            export <- futureCaseExport "D next inner below one"
            ("\"nt\":[\"1\",{\"1/2\":[\"1/3\",\"1/3\"]}]" `BS.isInfixOf` reEventBytes (inceptionEvidence export)) `shouldBe` True
            registrationPredicateOver
                context
                (inceptionQualified export)
                (inceptionDatum export)
                1_007_000_000
                (inceptionEvidence export)
                `shouldBe` Left (R4InceptionInvalid (InceptionIllFormed (NextIllFormed UnsatisfiableGroup)))
    describe "a datum that disagrees with the signed bytes in one field is refused by name" $ do
        let refused name what mutate expected =
                it (name <> ": " <> what) $ do
                    refs <- loadReferences
                    export <- exportOf (pick (T.pack name) refs)
                    let (q, d) = mutate (inceptionQualified export, inceptionDatum export)
                    registrationPredicateOver
                        context
                        q
                        d
                        1_007_000_000
                        (inceptionEvidence export)
                        `shouldBe` Left expected
        -- the reconstruction rebuilds the event from the datum's own spellings: the qualified identity and the
        -- datum move together, so a mutation changes both sides it reaches
        refused "pos_2key" "identifier" (\(q, d) -> (q{qiAid = flipFirst (qiAid q)}, d{cdCesrAid = BS.map (+ 1) (cdCesrAid d)})) R6EventNotCanonical
        refused "pos_2key" "current keys" (\(q, d) -> (q{qiCurKeys = reverse (qiCurKeys q)}, d{cdCurKeys = reverse (cdCurKeys d)})) R6EventNotCanonical
        refused "pos_2key" "current threshold" (\(q, d) -> (q, d{cdCurThreshold = other (cdCurThreshold d)})) R6EventNotCanonical
        refused "pos_2key" "next keys" (\(q, d) -> (q, d{cdNextKeys = map (BS.map (+ 1)) (cdNextKeys d)})) R6EventNotCanonical
        refused "pos_2key" "next threshold" (\(q, d) -> (q, d{cdNextThreshold = other (cdNextThreshold d)})) R6EventNotCanonical
        refused "pos_2key" "witnesses" (\(q, d) -> (q, d{cdWitnesses = [BS.replicate 32 7]})) R6EventNotCanonical
        refused "pos_2key" "witness threshold" (\(q, d) -> (q, d{cdToad = 1})) R6EventNotCanonical
        it "I01: a key spelled with another code than the signed one is refused as the current keys" $ do
            refs <- loadReferences
            export <- exportOf (pick "I01" refs)
            let q = inceptionQualified export
                bCoded = q{qiCurKeys = map (\k -> "B" <> BS.drop 1 k) (qiCurKeys q)}
            registrationPredicateOver
                context
                bCoded
                (inceptionDatum export)
                1_007_000_000
                (inceptionEvidence export)
                `shouldBe` Left R6EventNotCanonical
    describe "the sequence number is read as signed (A-011): any spelling of the datum's value, no other value" $ do
        -- a key-derived prefix is not a digest of the body, so the spelling is the only difference
        let spelledAs expected replacement =
                it ("s = " <> show replacement <> (if expected == Left R6EventNotCanonical then " is refused as a sequence mismatch" else " is a spelling of the value: it binds, and the signatures do not cover the respelled bytes")) $ do
                    refs <- loadReferences
                    let r = pick "I01" refs
                    export <- exportOf r
                    let evidence =
                            (inceptionEvidence export)
                                { reEventBytes = respell (refEvent r) "\"s\":\"0\"" ("\"s\":\"" <> replacement <> "\"")
                                }
                    registrationPredicateOver
                        context
                        (inceptionQualified export)
                        (inceptionDatum export)
                        1_007_000_000
                        evidence
                        `shouldBe` expected
        mapM_ (spelledAs (Left R6EventNotCanonical)) ["", "1", "A", "\\u0030", "\\u0030\\u0030"]
        mapM_ (spelledAs (Left R7QuorumUnsatisfied)) ["00", "0x0"]
        it "a respelled body of a self-addressing prefix binds as a spelling and is refused at the quorum" $ do
            refs <- loadReferences
            let r = pick "pos_2key" refs
            export <- exportOf r
            registrationPredicateOver
                context
                (inceptionQualified export)
                (inceptionDatum export)
                1_007_000_000
                (inceptionEvidence export){reEventBytes = respell (refEvent r) "\"s\":\"0\"" "\"s\":\"00\""}
                `shouldBe` Left R7QuorumUnsatisfied
    describe "the controller signatures bind the exact signed bytes" $
        it "a grammar-valid body with another own SAID is refused at the quorum, after every binding check" $ do
            refs <- loadReferences
            let r = pick "I01" refs
            export <- exportOf r
            let evidence =
                    (inceptionEvidence export)
                        { reEventBytes = respell (refEvent r) (TE.encodeUtf8 (refSaid r)) (swapSecond (TE.encodeUtf8 (refSaid r)))
                        }
            registrationPredicateOver
                context
                (inceptionQualified export)
                (inceptionDatum export)
                1_007_000_000
                evidence
                `shouldBe` Left R7QuorumUnsatisfied
  where
    context = DeploymentContext{dcMinAda = 2_000_000, dcDReg = 1_000_000_000}
    other (Unweighted n) = Unweighted (n + 1)
    other t = t
    flipFirst t = BS.take 1 t <> (if BS.index t 1 == 0x41 then "B" else "A") <> BS.drop 2 t
    -- another valid E-code digest: the second character of the payload changed
    swapSecond t = BS.take 2 t <> (if BS.index t 2 == 0x41 then "B" else "A") <> BS.drop 3 t

-- | The registration predicate over a qualified identity, as the importer carries it.
registrationPredicateOver ::
    DeploymentContext -> QualifiedIdentity -> KeyStateView -> Integer -> RegistrationEvidence -> Either RegistrationError ()
registrationPredicateOver ctx q d = registrationPredicate ctx d (identitySpelling q)

accepted :: InceptionExport -> IO ()
accepted export =
    registrationPredicateOver
        DeploymentContext{dcMinAda = 2_000_000, dcDReg = 1_000_000_000}
        (inceptionQualified export)
        (inceptionDatum export)
        1_007_000_000
        (inceptionEvidence export)
        `shouldBe` Right ()

checkReference :: Reference -> IO ()
checkReference r = do
    export <- exportOf r
    let evidence = inceptionEvidence export
        datum = inceptionDatum export
    reEventBytes evidence `shouldBe` refEvent r
    reCtrlSigs evidence `shouldBe` refCtrlSigs r
    reWitReceipts evidence `shouldBe` []
    inceptionAid export `shouldBe` refIdentifier r
    qb64Aid (inceptionDigest export) `shouldBe` TE.encodeUtf8 (refSaid r)
    proofTokenName (reEventBytes evidence) (cdCesrAid datum) `shouldBe` refProofName r
    hashProofMintData (reEventBytes evidence) (cdCesrAid datum)
        `shouldBe` Constr 0 [B (fst (refMint r)), B (snd (refMint r)), List []]
    hashProofBurnData `shouldBe` Constr 0 [B "", B "", List []]
    registrationEvidenceData evidence
        `shouldBe` Constr
            0
            [ B (refEvent r)
            , List [List [I (fromIntegral i), B s] | (i, s) <- refCtrlSigs r]
            , List []
            ]
