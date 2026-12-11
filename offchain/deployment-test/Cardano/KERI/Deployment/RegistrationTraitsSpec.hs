{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistrationTraitsSpec
Description : An inception that declares configuration traits registers; a malformed list does not

The registration binds an inception's configuration traits as signed. Three things are held here:

* the GLEIF Root's own inception (@"c":["EO"]@) goes through the binding, and so does every other list of strings;
* a list that is not a list of strings, a missing field and an extra field are refused with the same verdict as
  every other spelling that is not the canonical one;
* inceptions signed by keys the test holds, with traits, pass the whole registration predicate, and one with no
  trait binds exactly as before.
-}
module Cardano.KERI.Deployment.RegistrationTraitsSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (KeyStateView (..), identitySpelling)
import Cardano.KERI.AID.Checkpoint.Registration (
    DeploymentContext (..),
    RegistrationError (..),
    RegistrationEvidence (..),
    eventBinding,
    registrationPredicate,
 )
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    inceptionFromEvent,
    parseInceptionExport,
 )
import Cardano.KERI.Deployment.KelFixtures (
    Inception (..),
    Made (..),
    Rule (..),
    inception,
 )
import Cardano.KERI.Deployment.TraitCorpus (
    Sweep (..),
    TraitCase (..),
    TraitCorpus (..),
    sweepEvent,
    sweepOf,
    sweepOracle,
    traitCorpus,
 )
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Either (isLeft, isRight)
import Paths_cardano_keri (getDataFileName)
import Test.Hspec

rootInception :: IO ByteString
rootInception = BS.readFile =<< getDataFileName "test/keri-fixtures/fixtures/gleif-root.icp"

corpusOf :: ByteString -> IO TraitCorpus
corpusOf raw = either (fail . ("trait corpus: " <>)) pure (traitCorpus raw)

deployment :: DeploymentContext
deployment = DeploymentContext{dcMinAda = 2000000, dcDReg = 1000000000}

-- | A witnessed inception of two keys signed by keys the test holds, with the traits given.
signed :: [ByteString] -> InceptionExport
signed traits =
    either error id . parseInceptionExport . madeMessage $
        inception
            Inception
                { icpKeys = [0x10, 0x11]
                , icpThreshold = Count 2
                , icpNext = [0x20, 0x21]
                , icpNextThreshold = Count 2
                , icpWitnesses = [0x70, 0x71, 0x72]
                , icpToad = 2
                , icpTraits = traits
                }

wholePredicate :: InceptionExport -> Either RegistrationError ()
wholePredicate e =
    registrationPredicate
        deployment
        (inceptionDatum e)
        (identitySpelling (inceptionQualified e))
        (dcMinAda deployment + dcDReg deployment)
        (inceptionEvidence e)

spec :: Spec
spec = describe "an inception's configuration traits" $ do
    describe "the GLEIF Root's inception through the booking binding" $ do
        it "binds as signed, with the trait list it declares" $ do
            raw <- rootInception
            BS.length raw `shouldBe` 1181
            inception' <- either (fail . ("the Root does not read: " <>)) pure (inceptionFromEvent raw [] [])
            eventBinding
                (inceptionDatum inception')
                (identitySpelling (inceptionQualified inception'))
                (inceptionEvidence inception')
                `shouldBe` Right ()
        it "binds with its trait removed, which is the one thing that differs from the signed bytes" $ do
            raw <- rootInception
            corpus <- corpusOf raw
            let control = [c | c <- corpusCases corpus, tcLabel c == "no trait"]
            map (\c -> eventBinding (corpusDatum corpus) (corpusSpelling corpus) (RegistrationEvidence (tcEvent c) [] [])) control
                `shouldBe` [Right ()]
    describe "every spelling of the list, over the Root's own bytes" $ do
        it "gives each case the verdict the corpus declares" $ do
            raw <- rootInception
            corpus <- corpusOf raw
            let observed =
                    [ (tcLabel c, eventBinding (corpusDatum corpus) (corpusSpelling corpus) (RegistrationEvidence (tcEvent c) [] []))
                    | c <- corpusCases corpus
                    ]
                declared = [(tcLabel c, tcVerdict c) | c <- corpusCases corpus]
            observed `shouldBe` declared
        it "is not vacuous: many lists are admitted, many refused, and the refusals are the one verdict" $ do
            raw <- rootInception
            corpus <- corpusOf raw
            let verdicts = map tcVerdict (corpusCases corpus)
            length (filter isRight verdicts) `shouldSatisfy` (>= 10)
            length (filter isLeft verdicts) `shouldSatisfy` (>= 20)
            [v | Left v <- verdicts, v /= R6EventNotCanonical] `shouldBe` []
        it "admits some list that is not empty (the case the old binding refused)" $ do
            raw <- rootInception
            corpus <- corpusOf raw
            [tcLabel c | c <- corpusCases corpus, tcTraits c /= "[]", tcTraits c /= "", isRight (tcVerdict c)]
                `shouldSatisfy` (not . null)
    describe "inceptions signed by keys the test holds, through the whole registration predicate" $ do
        it "registers one that declares establishment only" $
            wholePredicate (signed ["EO"]) `shouldBe` Right ()
        it "registers one that declares establishment only and do not delegate" $
            wholePredicate (signed ["EO", "DND"]) `shouldBe` Right ()
        it "registers one that declares no backers" $
            wholePredicate (signed ["NB"]) `shouldBe` Right ()
        it "registers one that declares no trait, exactly as before" $
            wholePredicate (signed []) `shouldBe` Right ()
        it "does not put the trait into the datum: apart from the identifier, which is the event's own digest, the datum is the same with and without it" $
            (inceptionDatum (signed ["EO", "DND"])){cdCesrAid = mempty}
                `shouldBe` (inceptionDatum (signed [])){cdCesrAid = mempty}
    describe "every short value of the list field, over the Root's own bytes" $ do
        it "is admitted exactly when it is a list of strings" $ do
            raw <- rootInception
            corpus <- corpusOf raw
            sweep <- maybe (fail "the Root has no c field") pure (sweepOf raw)
            let admitted v =
                    isRight
                        ( eventBinding
                            (corpusDatum corpus)
                            (corpusSpelling corpus)
                            (RegistrationEvidence (sweepEvent sweep v) [] [])
                        )
            [v | v <- sweepValues sweep, admitted v /= sweepOracle v] `shouldBe` []
        it "is not vacuous: over a thousand values, a few admitted and nearly all refused" $ do
            raw <- rootInception
            sweep <- maybe (fail "the Root has no c field") pure (sweepOf raw)
            let oracle = map sweepOracle (sweepValues sweep)
            length oracle `shouldSatisfy` (> 1000)
            length (filter id oracle) `shouldSatisfy` (>= 3)
            length (filter not oracle) `shouldSatisfy` (>= 1000)
